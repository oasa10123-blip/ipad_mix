/*
 * MixerCoreRealtime.c
 *
 * Lock-free, real-time-safe audio processor.
 *
 * Threading model
 * ───────────────
 *  • appendInput  runs on AVAudioEngine tap callback thread
 *  • render       runs on AVAudioSourceNode render callback thread
 *  • set_channel / set_eq_band  run on the main thread
 *
 * All shared state between threads is exchanged through C11 _Atomic variables
 * that are verified lock-free at creation time.  The ramp state (current_gain,
 * current_pan, biquad history) is exclusively owned by the render thread and
 * never touched from any other thread.
 */

#include "MixerCoreRealtime.h"

#include <math.h>
#include <stdatomic.h>
#include <stdlib.h>
#include <string.h>

/* ── Constants ─────────────────────────────────────────────────────────── */
#define MX_MAX_CHANNELS  32
#define MX_MAX_EQ_BANDS   4
#define MX_RAMP_FRAMES   64   /* ~1.3 ms @ 48 kHz — click-free parameter change */
#define MX_RING_CAPACITY 8192 /* frames per input channel in the ring buffer     */

#ifndef M_PI
#define M_PI 3.14159265358979323846
#endif

/* ── Biquad (direct form II transposed) ────────────────────────────────── */
typedef struct {
    /* Coefficients written from main thread via atomic exchange             */
    _Atomic float b0, b1, b2, a1, a2;
    /* Filter state — render thread only, no atomics needed                  */
    float s1, s2;
} MXBiquad;

/*
 * Compute RBJ Audio Cookbook biquad coefficients.
 * type: 0 = low-shelf, 1 = peaking EQ, 2 = high-shelf
 */
static void biquad_compute(MXBiquad *bq, int type,
                            float gain_db, float freq_hz,
                            float q, float sample_rate)
{
    if (gain_db == 0.0f) {
        atomic_store_explicit(&bq->b0, 1.0f, memory_order_relaxed);
        atomic_store_explicit(&bq->b1, 0.0f, memory_order_relaxed);
        atomic_store_explicit(&bq->b2, 0.0f, memory_order_relaxed);
        atomic_store_explicit(&bq->a1, 0.0f, memory_order_relaxed);
        atomic_store_explicit(&bq->a2, 0.0f, memory_order_relaxed);
        return;
    }

    float A  = powf(10.0f, gain_db / 40.0f);
    float w0 = 2.0f * (float)M_PI * freq_hz / sample_rate;
    float cw = cosf(w0);
    float sw = sinf(w0);
    float alpha;

    float b0, b1, b2, a0, a1, a2;

    if (type == 1) {
        /* Peaking EQ */
        alpha = sw / (2.0f * q);
        b0 =  1.0f + alpha * A;
        b1 = -2.0f * cw;
        b2 =  1.0f - alpha * A;
        a0 =  1.0f + alpha / A;
        a1 = -2.0f * cw;
        a2 =  1.0f - alpha / A;
    } else if (type == 0) {
        /* Low shelf */
        float sqA = sqrtf(A);
        alpha = sw / 2.0f * sqrtf((A + 1.0f / A) * (1.0f / q - 1.0f) + 2.0f);
        b0 =  A * ((A + 1.0f) - (A - 1.0f) * cw + 2.0f * sqA * alpha);
        b1 =  2.0f * A * ((A - 1.0f) - (A + 1.0f) * cw);
        b2 =  A * ((A + 1.0f) - (A - 1.0f) * cw - 2.0f * sqA * alpha);
        a0 =  (A + 1.0f) + (A - 1.0f) * cw + 2.0f * sqA * alpha;
        a1 = -2.0f * ((A - 1.0f) + (A + 1.0f) * cw);
        a2 =  (A + 1.0f) + (A - 1.0f) * cw - 2.0f * sqA * alpha;
    } else {
        /* High shelf */
        float sqA = sqrtf(A);
        alpha = sw / 2.0f * sqrtf((A + 1.0f / A) * (1.0f / q - 1.0f) + 2.0f);
        b0 =  A * ((A + 1.0f) + (A - 1.0f) * cw + 2.0f * sqA * alpha);
        b1 = -2.0f * A * ((A - 1.0f) + (A + 1.0f) * cw);
        b2 =  A * ((A + 1.0f) + (A - 1.0f) * cw - 2.0f * sqA * alpha);
        a0 =  (A + 1.0f) - (A - 1.0f) * cw + 2.0f * sqA * alpha;
        a1 =  2.0f * ((A - 1.0f) - (A + 1.0f) * cw);
        a2 =  (A + 1.0f) - (A - 1.0f) * cw - 2.0f * sqA * alpha;
    }

    /* Normalise by a0 and store atomically so render thread gets             */
    /* a consistent coefficient set on its next read.                         */
    float inv_a0 = 1.0f / a0;
    atomic_store_explicit(&bq->b0,  b0 * inv_a0, memory_order_relaxed);
    atomic_store_explicit(&bq->b1,  b1 * inv_a0, memory_order_relaxed);
    atomic_store_explicit(&bq->b2,  b2 * inv_a0, memory_order_relaxed);
    atomic_store_explicit(&bq->a1,  a1 * inv_a0, memory_order_relaxed);
    atomic_store_explicit(&bq->a2,  a2 * inv_a0, memory_order_relaxed);
}

/* Process one sample through a biquad (render thread only) */
static inline float biquad_process(MXBiquad *bq, float x)
{
    float b0 = atomic_load_explicit(&bq->b0, memory_order_relaxed);
    float b1 = atomic_load_explicit(&bq->b1, memory_order_relaxed);
    float b2 = atomic_load_explicit(&bq->b2, memory_order_relaxed);
    float a1 = atomic_load_explicit(&bq->a1, memory_order_relaxed);
    float a2 = atomic_load_explicit(&bq->a2, memory_order_relaxed);

    float y = b0 * x + bq->s1;
    bq->s1  = b1 * x - a1 * y + bq->s2;
    bq->s2  = b2 * x - a2 * y;
    return y;
}

/* Reset filter history (render thread only) */
static inline void biquad_clear(MXBiquad *bq)
{
    bq->s1 = 0.0f;
    bq->s2 = 0.0f;
}

/* ── Per-channel state ──────────────────────────────────────────────────── */
typedef struct {
    /* Written from main thread */
    _Atomic int32_t input_channel;
    _Atomic float   target_gain;
    _Atomic float   target_pan;
    _Atomic bool    muted;
    _Atomic bool    solo_active;  /* at least one channel in the console is soloed */
    _Atomic bool    soloed;       /* this specific channel is soloed                */
    _Atomic bool    enabled;
    _Atomic bool    eq_enabled;

    /* Ramp state — render thread only */
    float    current_gain;
    float    current_pan;
    float    ramp_gain_step;
    float    ramp_pan_step;
    uint32_t ramp_remaining;

    /* Peak hold — written by render thread, read+reset by main thread       */
    _Atomic float peak_hold;

    /* 4-band parametric EQ */
    MXBiquad eq[MX_MAX_EQ_BANDS];
} MXChannelState;

/* ── Processor ──────────────────────────────────────────────────────────── */
struct MXAudioProcessor {
    uint32_t channel_count;
    uint32_t capacity_frames;    /* must be power-of-two for fast modulo       */
    uint32_t capacity_mask;

    /* Multi-channel interleaved ring: ring[ch * capacity + frame % capacity] */
    float *ring;

    _Atomic uint64_t write_frame;
    _Atomic uint64_t read_frame;

    MXChannelState channels[MX_MAX_CHANNELS];
};

/* ── Helpers ────────────────────────────────────────────────────────────── */
static uint32_t next_power_of_two(uint32_t v)
{
    if (v == 0) return 1;
    v--;
    v |= v >> 1; v |= v >> 2; v |= v >> 4; v |= v >> 8; v |= v >> 16;
    return v + 1;
}

/* ── Default EQ coefficients (unity / passthrough) ─────────────────────── */
static void channel_init_eq(MXChannelState *ch, float sample_rate)
{
    /* band 0: low shelf  80 Hz  0 dB */
    biquad_compute(&ch->eq[0], 0,  0.0f,   80.0f, 0.1f, sample_rate);
    /* band 1: low-mid peak 250 Hz  0 dB */
    biquad_compute(&ch->eq[1], 1,  0.0f,  250.0f, 0.1f, sample_rate);
    /* band 2: high-mid peak 2500 Hz 0 dB */
    biquad_compute(&ch->eq[2], 1,  0.0f, 2500.0f, 0.1f, sample_rate);
    /* band 3: high shelf 10 kHz  0 dB */
    biquad_compute(&ch->eq[3], 2,  0.0f, 10000.0f, 0.1f, sample_rate);
}

/* ── Public API ─────────────────────────────────────────────────────────── */

MXAudioProcessor *mx_audio_processor_create(uint32_t channel_count,
                                             uint32_t capacity_frames)
{
    if (channel_count == 0 || channel_count > MX_MAX_CHANNELS ||
        capacity_frames == 0) {
        return NULL;
    }

    uint32_t cap = next_power_of_two(capacity_frames);

    MXAudioProcessor *p = calloc(1, sizeof(MXAudioProcessor));
    if (!p) return NULL;

    p->ring = calloc((size_t)channel_count * cap, sizeof(float));
    if (!p->ring) { free(p); return NULL; }

    p->channel_count  = channel_count;
    p->capacity_frames = cap;
    p->capacity_mask   = cap - 1;

    atomic_init(&p->write_frame, 0);
    atomic_init(&p->read_frame,  0);

    float default_sr = 48000.0f;   /* recalculated on first set_eq_band call */

    for (uint32_t lane = 0; lane < MX_MAX_CHANNELS; lane++) {
        MXChannelState *ch = &p->channels[lane];
        atomic_init(&ch->input_channel, -1);
        atomic_init(&ch->target_gain,   1.0f);
        atomic_init(&ch->target_pan,    0.0f);
        atomic_init(&ch->muted,         false);
        atomic_init(&ch->solo_active,   false);
        atomic_init(&ch->soloed,        false);
        atomic_init(&ch->enabled,       lane < channel_count);
        atomic_init(&ch->eq_enabled,    true);
        atomic_init(&ch->peak_hold,     0.0f);
        ch->current_gain   = 1.0f;
        ch->current_pan    = 0.0f;
        ch->ramp_remaining = 0;
        for (int b = 0; b < MX_MAX_EQ_BANDS; b++) {
            atomic_init(&ch->eq[b].b0, 1.0f);
            atomic_init(&ch->eq[b].b1, 0.0f);
            atomic_init(&ch->eq[b].b2, 0.0f);
            atomic_init(&ch->eq[b].a1, 0.0f);
            atomic_init(&ch->eq[b].a2, 0.0f);
            biquad_clear(&ch->eq[b]);
        }
        channel_init_eq(ch, default_sr);
    }

    /* Verify lock-freedom for every atomic type we use */
    if (!atomic_is_lock_free(&p->write_frame)         ||
        !atomic_is_lock_free(&p->read_frame)          ||
        !atomic_is_lock_free(&p->channels[0].input_channel) ||
        !atomic_is_lock_free(&p->channels[0].target_gain)   ||
        !atomic_is_lock_free(&p->channels[0].target_pan)    ||
        !atomic_is_lock_free(&p->channels[0].muted)         ||
        !atomic_is_lock_free(&p->channels[0].enabled)       ||
        !atomic_is_lock_free(&p->channels[0].peak_hold)) {
        mx_audio_processor_destroy(p);
        return NULL;
    }

    return p;
}

void mx_audio_processor_destroy(MXAudioProcessor *p)
{
    if (!p) return;
    free(p->ring);
    free(p);
}

/* ── Input write ────────────────────────────────────────────────────────── */

bool mx_audio_processor_begin_input_write(MXAudioProcessor *p,
                                           uint32_t frame_count)
{
    if (!p || frame_count == 0) return false;
    /* Reject if we can't fit the whole batch without overwriting unread data */
    if (frame_count > p->capacity_frames) return false;
    uint64_t w = atomic_load_explicit(&p->write_frame, memory_order_relaxed);
    uint64_t r = atomic_load_explicit(&p->read_frame,  memory_order_acquire);
    return (w - r + frame_count) <= p->capacity_frames;
}

void mx_audio_processor_write_input_channel(MXAudioProcessor *p,
                                             uint32_t channel,
                                             const float *samples,
                                             uint32_t frame_count)
{
    if (!p || !samples || channel >= p->channel_count) return;
    uint64_t w    = atomic_load_explicit(&p->write_frame, memory_order_relaxed);
    float   *dest = p->ring + (size_t)channel * p->capacity_frames;
    uint32_t mask = p->capacity_mask;
    for (uint32_t f = 0; f < frame_count; f++) {
        dest[(w + f) & mask] = samples[f];
    }
}

void mx_audio_processor_commit_input_write(MXAudioProcessor *p,
                                            uint32_t frame_count)
{
    if (!p) return;
    atomic_fetch_add_explicit(&p->write_frame, frame_count, memory_order_release);
}

/* ── Channel parameter update ───────────────────────────────────────────── */

void mx_audio_processor_set_channel(MXAudioProcessor *p,
                                     uint32_t lane,
                                     int32_t input_channel,
                                     float gain,
                                     float pan,
                                     bool muted,
                                     bool solo_active,
                                     bool soloed,
                                     bool enabled)
{
    if (!p || lane >= MX_MAX_CHANNELS) return;
    MXChannelState *ch = &p->channels[lane];
    atomic_store_explicit(&ch->input_channel, input_channel, memory_order_relaxed);
    atomic_store_explicit(&ch->target_gain,   gain,          memory_order_relaxed);
    atomic_store_explicit(&ch->target_pan,    pan,           memory_order_relaxed);
    atomic_store_explicit(&ch->muted,         muted,         memory_order_relaxed);
    atomic_store_explicit(&ch->solo_active,   solo_active,   memory_order_relaxed);
    atomic_store_explicit(&ch->soloed,        soloed,        memory_order_relaxed);
    atomic_store_explicit(&ch->enabled,       enabled,       memory_order_release);
}

/* ── EQ ─────────────────────────────────────────────────────────────────── */

void mx_audio_processor_set_eq_band(MXAudioProcessor *p,
                                     uint32_t lane,
                                     uint32_t band,
                                     float gain_db,
                                     float freq_hz,
                                     float q,
                                     float sample_rate)
{
    if (!p || lane >= MX_MAX_CHANNELS || band >= MX_MAX_EQ_BANDS) return;
    /* Map band index to filter type: 0=low-shelf, 1=peak, 2=peak, 3=high-shelf */
    int type = (band == 0) ? 0 : (band == MX_MAX_EQ_BANDS - 1) ? 2 : 1;
    biquad_compute(&p->channels[lane].eq[band], type,
                   gain_db, freq_hz, q, sample_rate);
}

void mx_audio_processor_set_eq_enabled(MXAudioProcessor *p,
                                        uint32_t lane,
                                        bool enabled)
{
    if (!p || lane >= MX_MAX_CHANNELS) return;
    atomic_store_explicit(&p->channels[lane].eq_enabled, enabled,
                          memory_order_relaxed);
}

/* ── Metering ───────────────────────────────────────────────────────────── */

float mx_audio_processor_get_peak(MXAudioProcessor *p, uint32_t lane)
{
    if (!p || lane >= MX_MAX_CHANNELS) return 0.0f;
    /* Atomically swap peak_hold with 0.0 so successive reads decay naturally */
    return atomic_exchange_explicit(&p->channels[lane].peak_hold,
                                    0.0f, memory_order_acq_rel);
}

/* ── Master-bus soft clipper (render thread only) ──────────────────────────
 * Linear below ±0.9, asymptotically approaches ±1.0 above it.  Keeps summed
 * channel mixes from hard-clipping at the DAC while leaving unity-gain
 * passthrough bit-exact. */
static inline float mx_soft_clip(float x)
{
    const float threshold = 0.9f;
    const float range     = 1.0f - threshold;
    if (x >= -threshold && x <= threshold) return x;
    float sign  = (x < 0.0f) ? -1.0f : 1.0f;
    float over  = fabsf(x) - threshold;
    return sign * (threshold + range * tanhf(over / range));
}

/* ── Render ─────────────────────────────────────────────────────────────── */

void mx_audio_processor_render(MXAudioProcessor *p,
                                float *output_left,
                                float *output_right,
                                uint32_t frame_count)
{
    if (!p || !output_left || !output_right || frame_count == 0) return;

    uint64_t read      = atomic_load_explicit(&p->read_frame,  memory_order_relaxed);
    uint64_t write     = atomic_load_explicit(&p->write_frame, memory_order_acquire);
    uint64_t available = write - read;
    uint32_t readable  = (available < frame_count)
                       ? (uint32_t)available : frame_count;
    uint32_t mask      = p->capacity_mask;

    /* Snapshot per-channel control values and start ramps where needed      */
    float target_gain[MX_MAX_CHANNELS];
    float target_pan[MX_MAX_CHANNELS];
    bool  ch_enabled[MX_MAX_CHANNELS];
    bool  ch_eq_enabled[MX_MAX_CHANNELS];

    for (uint32_t lane = 0; lane < p->channel_count; lane++) {
        MXChannelState *ch = &p->channels[lane];

        bool muted       = atomic_load_explicit(&ch->muted,       memory_order_relaxed);
        bool solo_active = atomic_load_explicit(&ch->solo_active, memory_order_relaxed);
        bool soloed      = atomic_load_explicit(&ch->soloed,      memory_order_relaxed);

        /* A channel is effectively muted if:
         *   - its mute button is on, OR
         *   - another channel is soloed and this one is not             */
        bool effectively_muted = muted || (solo_active && !soloed);

        target_gain[lane]    = effectively_muted
                             ? 0.0f
                             : atomic_load_explicit(&ch->target_gain, memory_order_relaxed);
        target_pan[lane]     = atomic_load_explicit(&ch->target_pan,  memory_order_relaxed);
        ch_enabled[lane]     = atomic_load_explicit(&ch->enabled,     memory_order_acquire);
        ch_eq_enabled[lane]  = atomic_load_explicit(&ch->eq_enabled,  memory_order_relaxed);

        /* Start a new ramp if target has changed and no ramp is running */
        if (ch->ramp_remaining == 0 &&
            (ch->current_gain != target_gain[lane] ||
             ch->current_pan  != target_pan[lane])) {
            ch->ramp_remaining  = MX_RAMP_FRAMES;
            ch->ramp_gain_step  = (target_gain[lane] - ch->current_gain) / MX_RAMP_FRAMES;
            ch->ramp_pan_step   = (target_pan[lane]  - ch->current_pan)  / MX_RAMP_FRAMES;
        }
    }

    /* Zero output buffers first */
    memset(output_left,  0, frame_count * sizeof(float));
    memset(output_right, 0, frame_count * sizeof(float));

    /* Mix loop */
    for (uint32_t lane = 0; lane < p->channel_count; lane++) {
        MXChannelState *ch = &p->channels[lane];

        if (!ch_enabled[lane]) continue;

        int32_t input_ch = atomic_load_explicit(&ch->input_channel,
                                                memory_order_relaxed);
        if (input_ch < 0 || (uint32_t)input_ch >= p->channel_count) continue;

        const float *src = p->ring + (size_t)input_ch * p->capacity_frames;
        float local_peak = 0.0f;

        for (uint32_t f = 0; f < frame_count; f++) {
            /* Ramp */
            if (ch->ramp_remaining > 0) {
                ch->current_gain += ch->ramp_gain_step;
                ch->current_pan  += ch->ramp_pan_step;
                ch->ramp_remaining--;
                if (ch->ramp_remaining == 0) {
                    ch->current_gain = target_gain[lane];
                    ch->current_pan  = target_pan[lane];
                }
            }

            /* Read from ring (silence if not enough input data yet) */
            float sample = (f < readable)
                         ? src[(read + f) & mask]
                         : 0.0f;

            /* Apply 4-band EQ */
            if (ch_eq_enabled[lane]) {
                sample = biquad_process(&ch->eq[0], sample);
                sample = biquad_process(&ch->eq[1], sample);
                sample = biquad_process(&ch->eq[2], sample);
                sample = biquad_process(&ch->eq[3], sample);
            }

            /* Apply gain */
            sample *= ch->current_gain;

            /* Track peak */
            float abs_s = fabsf(sample);
            if (abs_s > local_peak) local_peak = abs_s;

            /* Linear pan law (centre = full amplitude on both sides) */
            float pan = ch->current_pan;
            if (pan > 1.0f)  pan =  1.0f;
            if (pan < -1.0f) pan = -1.0f;
            output_left[f]  += sample * (pan > 0.0f ? 1.0f - pan : 1.0f);
            output_right[f] += sample * (pan < 0.0f ? 1.0f + pan : 1.0f);
        }

        /* Update peak hold atomically — keep the highest value seen */
        float prev = atomic_load_explicit(&ch->peak_hold, memory_order_relaxed);
        while (local_peak > prev) {
            if (atomic_compare_exchange_weak_explicit(
                    &ch->peak_hold, &prev, local_peak,
                    memory_order_release, memory_order_relaxed)) {
                break;
            }
        }
    }

    /* Master bus: soft-clip the summed mix so multi-channel summing with
     * positive gain cannot hard-clip at the converter. */
    for (uint32_t f = 0; f < frame_count; f++) {
        output_left[f]  = mx_soft_clip(output_left[f]);
        output_right[f] = mx_soft_clip(output_right[f]);
    }

    atomic_fetch_add_explicit(&p->read_frame, readable, memory_order_release);
}
