#ifndef MIXER_CORE_REALTIME_H
#define MIXER_CORE_REALTIME_H

#include <stdbool.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct MXAudioProcessor MXAudioProcessor;

/* ── Lifecycle ─────────────────────────────────────────────────────────── */
MXAudioProcessor *mx_audio_processor_create(uint32_t channel_count,
                                             uint32_t capacity_frames);
void mx_audio_processor_destroy(MXAudioProcessor *processor);

/* ── Input write (from tap callback thread) ────────────────────────────── */
bool mx_audio_processor_begin_input_write(MXAudioProcessor *processor,
                                           uint32_t frame_count);
void mx_audio_processor_write_input_channel(MXAudioProcessor *processor,
                                             uint32_t channel,
                                             const float *samples,
                                             uint32_t frame_count);
void mx_audio_processor_commit_input_write(MXAudioProcessor *processor,
                                            uint32_t frame_count);

/* ── Channel parameters (from main thread, lock-free) ─────────────────── */
void mx_audio_processor_set_channel(MXAudioProcessor *processor,
                                     uint32_t lane,
                                     int32_t input_channel,
                                     float gain,
                                     float pan,
                                     bool muted,
                                     bool solo_active,  /* any channel soloed */
                                     bool soloed,       /* this channel is soloed */
                                     bool enabled);

/* ── 4-band parametric EQ per lane (from main thread) ─────────────────── */
/* band: 0=LF shelf, 1=LM peak, 2=HM peak, 3=HF shelf                     */
void mx_audio_processor_set_eq_band(MXAudioProcessor *processor,
                                     uint32_t lane,
                                     uint32_t band,
                                     float gain_db,      /* -15 … +15          */
                                     float freq_hz,      /* centre / corner Hz */
                                     float q,            /* 0.1 … 10           */
                                     float sample_rate); /* e.g. 48000         */

void mx_audio_processor_set_eq_enabled(MXAudioProcessor *processor,
                                        uint32_t lane,
                                        bool enabled);

/* ── Render (from AVAudioSourceNode render callback) ──────────────────── */
void mx_audio_processor_render(MXAudioProcessor *processor,
                                float *output_left,
                                float *output_right,
                                uint32_t frame_count);

/* ── Metering (from main thread, after render) ────────────────────────── */
/* Returns peak level 0..1 and resets the hold register.                   */
float mx_audio_processor_get_peak(MXAudioProcessor *processor, uint32_t lane);

#ifdef __cplusplus
}
#endif

#endif /* MIXER_CORE_REALTIME_H */
