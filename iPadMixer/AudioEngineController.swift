import AVFoundation
import Combine
import Darwin
import MixerCore
import os.log

/// Owns the AVAudioEngine lifecycle and bridges hardware I/O to the
/// lock-free `RealtimeAudioProcessor` mixer core.
///
/// Audio graph:
///
///     inputNode ──installTap──▶ C ring buffer ──AVAudioSourceNode──▶ mainMixer ──▶ output
///
/// Every hardware input channel of the active route is written into the ring
/// by the input tap; each mixer lane then selects its input channel via
/// `MixerChannel.input`.  Gain, pan, mute, solo, and the 4-band EQ all run
/// inside the C render path, so per-channel control is real, not cosmetic.
@MainActor
final class AudioEngineController: ObservableObject {
    private static let logger = Logger(
        subsystem: Bundle.main.bundleIdentifier ?? "com.example.iPadMixer",
        category: "AudioEngine"
    )

    @Published private(set) var connectionState: AudioEngineConnectionState = .stopped
    @Published private(set) var sampleRate = 0.0
    @Published private(set) var bufferFrames = 0
    @Published private(set) var ioLatencyMilliseconds = 0.0
    @Published private(set) var inputChannelCount = 0
    @Published private(set) var preferredBufferFrames = 512
    @Published private(set) var peakLevels = Array(repeating: Float(0), count: 32)

    private var lifecycle = AudioEngineLifecycle()
    private var engine = AVAudioEngine()
    private var inputNode: AVAudioInputNode?
    private var sourceNode: AVAudioSourceNode?
    private var processor: RealtimeAudioProcessor?
    private var routeObserver: NSObjectProtocol?
    private var interruptionObserver: NSObjectProtocol?
    private var meterTimer: Timer?
    private var heartbeatTicks = 0
    private var latestChannels: [MixerChannel] = []
    private var masterGain = 1.0
    private var masterMuted = false

    init() {
        let storedFrames = UserDefaults.standard.integer(forKey: "preferredBufferFrames")
        if Self.supportedBufferFrames.contains(storedFrames) {
            preferredBufferFrames = storedFrames
        }

        routeObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.routeChangeNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            let reason = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt
            Task { @MainActor [weak self] in
                await self?.handleRouteChange(reason: reason)
            }
        }

        interruptionObserver = NotificationCenter.default.addObserver(
            forName: AVAudioSession.interruptionNotification,
            object: AVAudioSession.sharedInstance(),
            queue: .main
        ) { [weak self] notification in
            let type = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt
            let options = notification.userInfo?[AVAudioSessionInterruptionOptionKey] as? UInt ?? 0
            Task { @MainActor [weak self] in
                await self?.handleInterruption(type: type, options: options)
            }
        }
    }

    var statusText: String {
        switch connectionState {
        case .stopped: "Stopped"
        case .starting: "Starting..."
        case .running: "Running"
        case .interrupted: "Interrupted"
        case .failed(let message): "Error: \(message)"
        }
    }

    func updateChannels(_ channels: [MixerChannel]) {
        latestChannels = channels
        applyChannels(channels)
    }

    func updateMasterGain(_ gainDb: Double) {
        masterGain = AudioGain.linear(fromDecibels: gainDb)
        engine.mainMixerNode.outputVolume = masterMuted ? 0 : Float(masterGain)
    }

    func updateMasterMute(_ muted: Bool) {
        masterMuted = muted
        engine.mainMixerNode.outputVolume = muted ? 0 : Float(masterGain)
    }

    func setPreferredBufferFrames(_ frames: Int) async {
        guard Self.supportedBufferFrames.contains(frames),
              frames != preferredBufferFrames else { return }
        let wasRunning = lifecycle.startRequested
        if wasRunning {
            stop()
        }
        preferredBufferFrames = frames
        UserDefaults.standard.set(frames, forKey: "preferredBufferFrames")
        if wasRunning {
            await start()
        }
    }

    func toggle() async {
        if lifecycle.startRequested {
            stop()
        } else {
            await start()
        }
    }

    func start() async {
        guard !lifecycle.startRequested else { return }
        CrashReporter.log("audio start requested")
        lifecycle.requestStart()
        publishState()

        guard await requestMicrophonePermission() else {
            CrashReporter.log("microphone permission denied")
            lifecycle.didFail("Microphone permission denied")
            publishState()
            return
        }

        do {
            try configureAndStartEngine()
            lifecycle.didStart()
            publishState()
            startMeterTimer()
            CrashReporter.log(
                "audio running sampleRate=\(sampleRate) buffer=\(bufferFrames) " +
                "inputs=\(inputChannelCount)"
            )
        } catch {
            CrashReporter.log("audio start failed: \(error.localizedDescription)")
            Self.logger.error("Audio engine failed to start: \(error.localizedDescription)")
            tearDown(deactivateSession: true)
            lifecycle.didFail(error.localizedDescription)
            publishState()
        }
    }

    func stop() {
        CrashReporter.log("audio stopped")
        stopMeterTimer()
        lifecycle.stop()
        tearDown(deactivateSession: true)
        peakLevels = Array(repeating: 0, count: 32)
        publishState()
    }

    private func requestMicrophonePermission() async -> Bool {
        await withCheckedContinuation { continuation in
            AVAudioApplication.requestRecordPermission {
                continuation.resume(returning: $0)
            }
        }
    }

    // MARK: - Graph construction

    private func configureAndStartEngine() throws {
        CrashReporter.log("audio configure begin")
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(
            .playAndRecord,
            mode: .default,
            options: [.defaultToSpeaker]
        )
        try session.setPreferredSampleRate(48_000)
        try session.setPreferredIOBufferDuration(
            Double(preferredBufferFrames) / 48_000.0
        )
        try session.setActive(true)

        let input = engine.inputNode
        let inputFormat = input.outputFormat(forBus: 0)
        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0 else {
            throw AudioEngineError.noInput
        }

        inputNode = input
        inputChannelCount = min(Int(inputFormat.channelCount), 32)

        // The mixer core owns every hardware input channel; lanes select
        // their channel through `setChannel(inputChannel:)`.
        guard let proc = RealtimeAudioProcessor(
            channelCount: 32,
            capacityFrames: 16_384,
            sampleRate: Float(inputFormat.sampleRate)
        ) else {
            throw AudioEngineError.processorUnavailable
        }
        processor = proc

        // Input side: tap writes each hardware channel into the ring buffer.
        let tapFrames = AVAudioFrameCount(max(256, preferredBufferFrames))
        input.installTap(onBus: 0, bufferSize: tapFrames, format: inputFormat) { buffer, _ in
            guard let channelData = buffer.floatChannelData else { return }
            let frames = Int(buffer.frameLength)
            let channels = min(Int(buffer.format.channelCount), 32)
            guard frames > 0,
                  proc.beginInputWrite(frameCount: frames) else { return }
            for channel in 0..<channels {
                proc.writeInputChannel(
                    channel: channel,
                    samples: channelData[channel],
                    frameCount: frames
                )
            }
            proc.commitInputWrite(frameCount: frames)
        }

        // Output side: the source node renders the mixed stereo bus.
        guard let stereoFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: inputFormat.sampleRate,
            channels: 2,
            interleaved: false
        ) else {
            throw AudioEngineError.processorUnavailable
        }

        let source = AVAudioSourceNode(format: stereoFormat) { _, _, frameCount, audioBufferList in
            let buffers = UnsafeMutableAudioBufferListPointer(
                UnsafeMutablePointer(mutating: audioBufferList)
            )
            guard buffers.count >= 2,
                  let left = buffers[0].mData?.assumingMemoryBound(to: Float.self),
                  let right = buffers[1].mData?.assumingMemoryBound(to: Float.self)
            else {
                for buffer in buffers {
                    if let data = buffer.mData {
                        memset(data, 0, Int(buffer.mDataByteSize))
                    }
                }
                return noErr
            }
            proc.render(left: left, right: right, frames: Int(frameCount))
            return noErr
        }

        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: stereoFormat)
        sourceNode = source

        engine.mainMixerNode.outputVolume = masterMuted ? 0 : Float(masterGain)
        applyChannels(latestChannels)
        CrashReporter.log("audio graph ready")
        engine.prepare()
        try engine.start()
        updateSessionMetrics(session)
        CrashReporter.log("audio engine started")
    }

    /// Push mixer state (routing, gain, pan, mute/solo, EQ) into the core.
    private func applyChannels(_ channels: [MixerChannel]) {
        guard let proc = processor else { return }
        let soloActive = channels.contains { $0.solo }

        for lane in 0..<32 {
            guard lane < channels.count else {
                proc.setChannel(lane: lane, inputChannel: -1, gain: 0, pan: 0,
                                muted: true, soloActive: false,
                                soloed: false, enabled: false)
                continue
            }
            let channel = channels[lane]

            let inputIndex: Int
            if case .interfaceInput(let index) = channel.input,
               index >= 0, index < inputChannelCount {
                inputIndex = index
            } else {
                inputIndex = -1
            }

            proc.setChannel(
                lane: lane,
                inputChannel: inputIndex,
                gain: Float(AudioGain.linear(fromDecibels: channel.gainDb)),
                pan: Float(channel.pan),
                muted: channel.mute,
                soloActive: soloActive,
                soloed: channel.solo,
                enabled: true
            )

            for (bandIndex, band) in channel.eq.bands.enumerated() {
                proc.setEQBand(lane: lane, band: bandIndex, eq: band)
            }
            proc.setEQEnabled(lane: lane, enabled: channel.eq.enabled)
        }
    }

    // MARK: - Metering

    private func startMeterTimer() {
        heartbeatTicks = 0
        meterTimer = Timer.scheduledTimer(withTimeInterval: 1.0 / 24.0,
                                          repeats: true) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.pollMeters()
            }
        }
    }

    private func stopMeterTimer() {
        meterTimer?.invalidate()
        meterTimer = nil
    }

    private func pollMeters() {
        heartbeatTicks += 1
        if heartbeatTicks % 120 == 0 {
            CrashReporter.log(
                "audio heartbeat state=\(connectionState) buffer=\(bufferFrames)"
            )
        }

        var levels = peakLevels
        for lane in levels.indices {
            levels[lane] *= 0.82
        }

        if let proc = processor {
            let activeLanes = min(32, max(latestChannels.count, 1))
            for lane in 0..<activeLanes {
                let peak = proc.getPeak(lane: lane)
                levels[lane] = max(levels[lane], peak)
            }
        }
        peakLevels = levels
    }

    // MARK: - Route / interruption handling

    private func handleRouteChange(reason: UInt?) async {
        guard lifecycle.startRequested, lifecycle.state == .running else { return }
        let changed =
            reason == AVAudioSession.RouteChangeReason.oldDeviceUnavailable.rawValue ||
            reason == AVAudioSession.RouteChangeReason.newDeviceAvailable.rawValue
        guard changed else { return }
        CrashReporter.log("audio route changed")
        stopMeterTimer()
        tearDown(deactivateSession: false)
        lifecycle.requestStart()
        publishState()
        await restart()
    }

    private func handleInterruption(type: UInt?, options: UInt) async {
        guard let raw = type,
              let kind = AVAudioSession.InterruptionType(rawValue: raw) else { return }
        switch kind {
        case .began:
            guard lifecycle.startRequested else { return }
            CrashReporter.log("audio interruption began")
            stopMeterTimer()
            tearDown(deactivateSession: false)
            lifecycle.interruptionBegan()
            publishState()
        case .ended:
            let shouldResume = AVAudioSession.InterruptionOptions(rawValue: options)
                .contains(.shouldResume)
            guard lifecycle.state == .interrupted else { return }
            CrashReporter.log("audio interruption ended resume=\(shouldResume)")
            lifecycle.interruptionEnded(shouldResume: shouldResume)
            publishState()
            if shouldResume {
                await restart()
            } else {
                lifecycle.stop()
                publishState()
            }
        @unknown default:
            break
        }
    }

    private func restart() async {
        do {
            try configureAndStartEngine()
            lifecycle.didStart()
            startMeterTimer()
        } catch {
            CrashReporter.log("audio restart failed: \(error.localizedDescription)")
            tearDown(deactivateSession: false)
            lifecycle.didFail(error.localizedDescription)
        }
        publishState()
    }

    private func updateSessionMetrics(_ session: AVAudioSession) {
        sampleRate = session.sampleRate
        bufferFrames = Int((session.ioBufferDuration * session.sampleRate).rounded())
        ioLatencyMilliseconds = (session.inputLatency + session.outputLatency) * 1_000
    }

    private func tearDown(deactivateSession: Bool) {
        if let input = inputNode {
            input.removeTap(onBus: 0)
        }
        engine.stop()
        if let source = sourceNode {
            engine.detach(source)
        }
        sourceNode = nil
        inputNode = nil
        processor = nil
        engine = AVAudioEngine()
        sampleRate = 0
        bufferFrames = 0
        ioLatencyMilliseconds = 0
        if deactivateSession {
            try? AVAudioSession.sharedInstance()
                .setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    private func publishState() {
        connectionState = lifecycle.state
    }

    static let supportedBufferFrames = [32, 64, 128, 256, 512, 1024]
}

private enum AudioEngineError: LocalizedError {
    case noInput
    case processorUnavailable

    var errorDescription: String? {
        switch self {
        case .noInput: "No audio input available"
        case .processorUnavailable: "Mixer DSP core unavailable"
        }
    }
}
