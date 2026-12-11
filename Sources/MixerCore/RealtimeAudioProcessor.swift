import MixerCoreRealtime

// MARK: - EQ Band descriptor
public struct EQBand: Equatable, Sendable {
    public var gainDb: Float   // -15 … +15
    public var freqHz: Float   // Hz
    public var q: Float        // 0.1 … 10

    public init(gainDb: Float = 0, freqHz: Float, q: Float = 1.0) {
        self.gainDb = gainDb
        self.freqHz = freqHz
        self.q      = max(0.1, min(10, q))
    }
}

// MARK: - Default 4-band layout matching Midas M-series
public extension EQBand {
    static let defaultLowShelf  = EQBand(gainDb: 0, freqHz: 80,    q: 0.1)
    static let defaultLowMid    = EQBand(gainDb: 0, freqHz: 250,   q: 0.1)
    static let defaultHighMid   = EQBand(gainDb: 0, freqHz: 2500,  q: 0.1)
    static let defaultHighShelf = EQBand(gainDb: 0, freqHz: 10000, q: 0.1)

    static let defaults: [EQBand] = [
        .defaultLowShelf, .defaultLowMid, .defaultHighMid, .defaultHighShelf
    ]
}

// MARK: - RealtimeAudioProcessor
/// Thin Swift wrapper over the lock-free C mixer core.
///
/// Threading contract:
///  • `beginInputWrite` / `writeInputChannel` / `commitInputWrite` (or
///    `appendInput`) run on the AVAudioEngine input tap thread.
///  • `render` runs on the AVAudioSourceNode render thread.
///  • `setChannel`, `setEQBand`, `setEQEnabled`, `getPeak` run on the app's
///    main thread.  All cross-thread exchange is lock-free and atomic.
public final class RealtimeAudioProcessor: @unchecked Sendable {
    private let handle: OpaquePointer
    public let sampleRate: Float

    public init?(channelCount: Int = 32,
                 capacityFrames: Int = 8192,
                 sampleRate: Float = 48_000) {
        guard let h = mx_audio_processor_create(
            UInt32(channelCount),
            UInt32(capacityFrames)
        ) else { return nil }
        self.handle     = h
        self.sampleRate = sampleRate
    }

    deinit { mx_audio_processor_destroy(handle) }

    // MARK: Input write (called from tap thread)

    /// Begin a batched write of `frameCount` frames.  Returns false when the
    /// ring cannot accept the batch without overwriting unread audio.
    @discardableResult
    public func beginInputWrite(frameCount: Int) -> Bool {
        frameCount > 0
            && mx_audio_processor_begin_input_write(handle, UInt32(frameCount))
    }

    /// Write one hardware input channel of the current batch.
    public func writeInputChannel(channel: Int,
                                  samples: UnsafePointer<Float>,
                                  frameCount: Int) {
        guard channel >= 0 && channel < 32, frameCount > 0 else { return }
        mx_audio_processor_write_input_channel(
            handle,
            UInt32(channel),
            samples,
            UInt32(frameCount)
        )
    }

    /// Commit the batched write and publish the frames to the render thread.
    public func commitInputWrite(frameCount: Int) {
        mx_audio_processor_commit_input_write(handle, UInt32(frameCount))
    }

    /// Convenience whole-batch write used by unit tests.
    public func appendInput(
        channelData: UnsafePointer<UnsafeMutablePointer<Float>>,
        channelCount: Int,
        frameCount: Int
    ) {
        guard frameCount > 0,
              mx_audio_processor_begin_input_write(handle, UInt32(frameCount))
        else { return }

        for ch in 0..<min(channelCount, 32) {
            mx_audio_processor_write_input_channel(
                handle,
                UInt32(ch),
                UnsafePointer(channelData[ch]),
                UInt32(frameCount)
            )
        }
        mx_audio_processor_commit_input_write(handle, UInt32(frameCount))
    }

    // MARK: Channel parameters (called from main thread)
    public func setChannel(
        lane: Int,
        inputChannel: Int,
        gain: Float,
        pan: Float,
        muted: Bool,
        soloActive: Bool,
        soloed: Bool,
        enabled: Bool
    ) {
        guard lane >= 0 && lane < 32 else { return }
        mx_audio_processor_set_channel(
            handle,
            UInt32(lane),
            Int32(inputChannel),
            gain,
            pan,
            muted,
            soloActive,
            soloed,
            enabled
        )
    }

    // MARK: EQ (called from main thread)
    public func setEQBand(lane: Int, band: Int, eq: EQBand) {
        guard lane >= 0 && lane < 32, band >= 0 && band < 4 else { return }
        mx_audio_processor_set_eq_band(
            handle,
            UInt32(lane),
            UInt32(band),
            eq.gainDb,
            eq.freqHz,
            eq.q,
            sampleRate
        )
    }

    public func setEQEnabled(lane: Int, enabled: Bool) {
        guard lane >= 0 && lane < 32 else { return }
        mx_audio_processor_set_eq_enabled(handle, UInt32(lane), enabled)
    }

    // MARK: Metering (called from main thread, after render)
    public func getPeak(lane: Int) -> Float {
        guard lane >= 0 && lane < 32 else { return 0 }
        return mx_audio_processor_get_peak(handle, UInt32(lane))
    }

    // MARK: Render (called from AVAudioSourceNode callback)
    public func render(
        left: UnsafeMutablePointer<Float>,
        right: UnsafeMutablePointer<Float>,
        frames: Int
    ) {
        mx_audio_processor_render(handle, left, right, UInt32(frames))
    }
}
