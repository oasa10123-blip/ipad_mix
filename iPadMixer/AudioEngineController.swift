import AVFoundation
import Combine
import MixerCore
import os.log

// MARK: - AudioEngineController
@MainActor
final class AudioEngineController: ObservableObject {
    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "com.example.iPadMixer",
        category: "AudioEngine"
    )

    // ── Published state ────────────────────────────────────────────────────
    @Published private(set) var connectionState: AudioEngineConnectionState = .stopped
    @Published private(set) var sampleRate         = 0.0
    @Published private(set) var bufferFrames        = 0
    @Published private(set) var ioLatencyMilliseconds = 0.0
    @Published private(set) var inputChannelCount   = 0
    /// Peak levels for every mixer lane (0…1). Updated at ~24 Hz.
    @Published private(set) var peakLevels: [Float] = Array(repeating: 0, count: 32)

    // ── Private engine objects ─────────────────────────────────────────────
    private var lifecycle        = AudioEngineLifecycle()
    private var engine           = AVAudioEngine()
    private var inputNode: AVAudioInputNode?
    private var sourceNode: AVAudioSourceNode?
    private var processor: RealtimeAudioProcessor?

    private var routeObserver:       NSObjectProtocol?
    private var interruptionObserver: NSObjectProtocol?
    private var meterTimer:          Timer?
    private var latestChannels: [MixerChannel] = []

    // ── Init ───────────────────────────────────────────────────────────────
    init() {
        routeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] note in
            let reason = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            Task { @MainActor [weak self] in await self?.handleRouteChange(reason: reason) }
        }

        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] note in
            let type    = note.userInfo?[AVAudioSessionInterruptionTypeKey]    as? UInt
            let options = note.userInfo?[AVAudioSessionInterruptionOptionKey]  as? UInt ?? 0
            Task { @MainActor [weak self] in await self?.handleInterruption(type: type, options: options) }
        }
    }

    // ── Status text ────────────────────────────────────────────────────────
    var statusText: String {
        switch connectionState {
        case .stopped:        "Stopped"
        case .starting:       "Starting…"
        case .running:        "Running"
        case .interrupted:    "Interrupted"
        case .failed(let m):  "Error: \(m)"
        }
    }

    // ── Channel update (called when mixer state changes) ───────────────────
    func updateChannels(_ channels: [MixerChannel]) {
        latestChannels = channels
        guard let proc = processor else { return }
        applyChannels(channels, to: proc)
    }

    // ── Toggle ─────────────────────────────────────────────────────────────
    func toggle() async {
        if lifecycle.startRequested { stop() } else { await start() }
    }

    // ── Start ──────────────────────────────────────────────────────────────
    func start() async {
        guard !lifecycle.startRequested else { return }
        lifecycle.requestStart()
        publishState()

        guard await requestMicPermission() else {
            Self.logger.error("Microphone permission denied")
            lifecycle.didFail("Microphone permission denied")
            publishState()
            return
        }

        do {
            try configureAndStartEngine()
            lifecycle.didStart()
            publishState()
            startMeterTimer()
        } catch {
            Self.logger.error("Audio engine failed to start: \(error.localizedDescription)")
            tearDown(deactivateSession: true)
            lifecycle.didFail(error.localizedDescription)
            publishState()
        }
    }

    // ── Stop ───────────────────────────────────────────────────────────────
    func stop() {
        stopMeterTimer()
        lifecycle.stop()
        tearDown(deactivateSession: true)
        peakLevels = Array(repeating: 0, count: 32)
        publishState()
    }

    // MARK: - Private

    private func requestMicPermission() async -> Bool {
        await withCheckedContinuation { cont in
            AVAudioSession.sharedInstance()
                .requestRecordPermission { cont.resume(returning: $0) }
        }
    }

    // ── Core engine setup ─────────────────────────────────────────────────
    private func configureAndStartEngine() throws {
        let session = AVAudioSession.sharedInstance()

        try session.setCategory(.playAndRecord,
                                mode: .default,
                                options: [.defaultToSpeaker,
                                          .allowBluetooth,
                                          .allowBluetoothA2DP])
        try session.setPreferredSampleRate(48_000)
        // 256 frames is a safer target for older iPad hardware. iOS may use a
        // larger buffer, and the processor has enough headroom for that.
        try session.setPreferredIOBufferDuration(256.0 / 48_000.0)
        try session.setActive(true)

        let input       = engine.inputNode
        let inputFormat = input.outputFormat(forBus: 0)

        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0
        else { throw AudioEngineError.noInput }

        let availableInputs = min(Int(inputFormat.channelCount), 32)
        let sr = Float(inputFormat.sampleRate)

        // Ring buffer capacity: 8192 frames gives ~170 ms headroom at 48 kHz.
        // This is well above the largest tap buffer iOS may deliver (~4096 fr).
        guard let proc = RealtimeAudioProcessor(
            channelCount: availableInputs,
            capacityFrames: 8192,
            sampleRate: sr
        ) else { throw AudioEngineError.processorUnavailable }

        processor         = proc
        inputNode         = input
        inputChannelCount = availableInputs

        // Push initial EQ to processor before first audio arrives
        applyChannels(latestChannels, to: proc)

        // Output format: 32-bit float non-interleaved stereo
        guard let outputFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: inputFormat.sampleRate,
            channels: 2,
            interleaved: false
        ) else { throw AudioEngineError.invalidOutputFormat }

        // SourceNode: drives the render callback on the real-time audio thread
        let realtimeSource = AVAudioSourceNode(format: outputFormat) {
            [proc] _, _, frameCount, outputData in
            let bufs = UnsafeMutableAudioBufferListPointer(outputData)
            guard bufs.count >= 2,
                  let L = bufs[0].mData,
                  let R = bufs[1].mData else { return kAudio_ParamError }
            proc.render(
                left:   L.assumingMemoryBound(to: Float.self),
                right:  R.assumingMemoryBound(to: Float.self),
                frames: Int(frameCount)
            )
            return noErr
        }
        sourceNode = realtimeSource
        engine.attach(realtimeSource)
        engine.connect(realtimeSource, to: engine.mainMixerNode, format: outputFormat)
        engine.mainMixerNode.outputVolume = 1

        // Tap on the input node — feeds ring buffer from the tap callback thread
        // bufferSize hint is ignored by iOS, actual size can be up to ~4096 fr;
        // our 8192-frame ring handles the worst case.
        input.installTap(onBus: 0,
                         bufferSize: 256,
                         format: inputFormat) { [proc] buffer, _ in
            guard let data = buffer.floatChannelData else { return }
            proc.appendInput(
                channelData: data,
                channelCount: Int(buffer.format.channelCount),
                frameCount:   Int(buffer.frameLength)
            )
        }

        engine.prepare()
        try engine.start()
        updateSessionMetrics(session)
    }

    // ── Apply mixer state to the C processor ─────────────────────────────
    private func applyChannels(_ channels: [MixerChannel],
                               to proc: RealtimeAudioProcessor) {
        let soloActive = channels.contains { $0.solo }

        for lane in 0..<32 {
            if lane >= channels.count {
                proc.setChannel(lane: lane, inputChannel: -1,
                                gain: 1, pan: 0,
                                muted: true, soloActive: false,
                                soloed: false, enabled: false)
                continue
            }

            let ch = channels[lane]

            let inputIndex: Int = {
                if case .interfaceInput(let i) = ch.input,
                   i >= 0, i < inputChannelCount { return i }
                return -1
            }()

            let gain = Float(AudioGain.linear(fromDecibels: ch.gainDb))

            proc.setChannel(
                lane:        lane,
                inputChannel: inputIndex,
                gain:         gain,
                pan:          Float(ch.pan),
                muted:        ch.mute,
                soloActive:   soloActive,
                soloed:       ch.solo,
                enabled:      ch.output == .main
            )

            // EQ per band
            for (bandIdx, band) in ch.eq.bands.enumerated() {
                proc.setEQBand(lane: lane, band: bandIdx, eq: band)
            }
            proc.setEQEnabled(lane: lane, enabled: ch.eq.enabled)
        }
    }

    // ── Metering timer (~24 Hz, non-realtime) ────────────────────────────
    private func startMeterTimer() {
        meterTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 24.0,
                                          repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in self?.pollMeters() }
        }
    }

    private func stopMeterTimer() {
        meterTimer?.invalidate()
        meterTimer = nil
    }

    private func pollMeters() {
        guard let proc = processor else { return }
        var levels = [Float](repeating: 0, count: 32)
        for lane in 0..<32 {
            levels[lane] = proc.getPeak(lane: lane)
        }
        // Smooth: blend 40% new reading with 60% old (simple IIR decay)
        for i in 0..<32 {
            peakLevels[i] = peakLevels[i] * 0.6 + levels[i] * 0.4
        }
    }

    // ── Route change ─────────────────────────────────────────────────────
    private func handleRouteChange(reason: UInt?) async {
        guard lifecycle.startRequested, lifecycle.state == .running else { return }
        let deviceChanged =
            reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue ||
            reason == AVAudioSession.RouteChangeReason.newDeviceAvailable.rawValue
        guard deviceChanged else { return }
        stopMeterTimer()
        tearDown(deactivateSession: false)
        lifecycle.requestStart()
        publishState()
        await restart()
    }

    // ── Interruption ─────────────────────────────────────────────────────
    private func handleInterruption(type: UInt?, options: UInt) async {
        guard let raw = type,
              let kind = AVAudioSession.InterruptionType(rawValue: raw)
        else { return }

        switch kind {
        case .began:
            guard lifecycle.startRequested else { return }
            stopMeterTimer()
            tearDown(deactivateSession: false)
            lifecycle.interruptionBegan()
            publishState()

        case .ended:
            let shouldResume = AVAudioSession.InterruptionOptions(rawValue: options)
                .contains(.shouldResume)
            guard lifecycle.state == .interrupted else { return }
            lifecycle.interruptionEnded(shouldResume: shouldResume)
            publishState()
            if shouldResume {
                await restart()
            } else {
                lifecycle.stop()
                publishState()
            }

        @unknown default: break
        }
    }

    private func restart() async {
        do {
            try configureAndStartEngine()
            lifecycle.didStart()
            startMeterTimer()
        } catch {
            Self.logger.error("Audio engine failed to restart: \(error.localizedDescription)")
            tearDown(deactivateSession: false)
            lifecycle.didFail(error.localizedDescription)
        }
        publishState()
    }

    // ── Session metrics ───────────────────────────────────────────────────
    private func updateSessionMetrics(_ session: AVAudioSession) {
        sampleRate            = session.sampleRate
        bufferFrames          = Int((session.ioBufferDuration * session.sampleRate).rounded())
        ioLatencyMilliseconds = (session.inputLatency + session.outputLatency) * 1_000
    }

    // ── Tear down ─────────────────────────────────────────────────────────
    private func tearDown(deactivateSession: Bool) {
        if let inputNode {
            inputNode.removeTap(onBus: 0)
        }
        engine.stop()
        if let sn = sourceNode { engine.detach(sn) }
        sourceNode = nil
        inputNode  = nil
        processor  = nil
        engine     = AVAudioEngine()
        sampleRate = 0
        bufferFrames = 0
        ioLatencyMilliseconds = 0
        if deactivateSession {
            try? AVAudioSession.sharedInstance()
                .setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    private func publishState() { connectionState = lifecycle.state }
}

// MARK: - Errors
private enum AudioEngineError: LocalizedError {
    case noInput, processorUnavailable, invalidOutputFormat

    var errorDescription: String? {
        switch self {
        case .noInput:              "No audio input available"
        case .processorUnavailable: "Could not allocate audio processor"
        case .invalidOutputFormat:  "Could not create output format"
        }
    }
}
