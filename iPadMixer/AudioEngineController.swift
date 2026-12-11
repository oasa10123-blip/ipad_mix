import AVFoundation
import Combine
import MixerCore
import os.log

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

    private func configureAndStartEngine() throws {
        CrashReporter.log("audio configure begin")
        let session = AVAudioSession.sharedInstance()
        try session.setCategory(
            .playAndRecord,
            mode: .default,
            options: [.defaultToSpeaker, .allowBluetoothHFP, .allowBluetoothA2DP]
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

        guard let processor = RealtimeAudioProcessor(
            channelCount: inputChannelCount,
            capacityFrames: 8192,
            sampleRate: Float(inputFormat.sampleRate)
        ) else {
            throw AudioEngineError.processorUnavailable
        }
        self.processor = processor

        guard let outputFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: inputFormat.sampleRate,
            channels: 1,
            interleaved: false
        ) else {
            throw AudioEngineError.invalidFormat
        }

        let scratch = AudioScratchBuffer(frameCapacity: 8192)
        let source = AVAudioSourceNode(format: outputFormat) {
            [processor, scratch] _, _, frameCount, outputData in
            let buffers = UnsafeMutableAudioBufferListPointer(outputData)
            guard buffers.count >= 1,
                  let output = buffers[0].mData,
                  scratch.canRender(frameCount) else {
                return kAudio_ParamError
            }
            processor.render(
                left: scratch.left,
                right: scratch.right,
                frames: Int(frameCount)
            )
            let mono = output.assumingMemoryBound(to: Float.self)
            for frame in 0..<Int(frameCount) {
                mono[frame] = (scratch.left[frame] + scratch.right[frame]) * 0.5
            }
            return noErr
        }
        sourceNode = source
        engine.attach(source)
        engine.connect(source, to: engine.mainMixerNode, format: outputFormat)
        engine.mainMixerNode.outputVolume = masterMuted ? 0 : Float(masterGain)

        input.installTap(
            onBus: 0,
            bufferSize: AVAudioFrameCount(preferredBufferFrames),
            format: inputFormat
        ) { [processor] buffer, _ in
            guard let channelData = buffer.floatChannelData else { return }
            processor.appendInput(
                channelData: channelData,
                channelCount: Int(buffer.format.channelCount),
                frameCount: Int(buffer.frameLength)
            )
        }

        applyChannels(latestChannels)
        CrashReporter.log("audio graph ready")
        engine.prepare()
        try engine.start()
        updateSessionMetrics(session)
        CrashReporter.log("audio engine started")
    }

    private func applyChannels(_ channels: [MixerChannel]) {
        guard let processor else { return }
        let soloActive = channels.contains { $0.solo }

        for lane in 0..<32 {
            guard lane < channels.count else {
                processor.setChannel(
                    lane: lane,
                    inputChannel: -1,
                    gain: 1,
                    pan: 0,
                    muted: true,
                    soloActive: false,
                    soloed: false,
                    enabled: false
                )
                continue
            }

            let channel = channels[lane]
            let inputChannel: Int
            if case .interfaceInput(let index) = channel.input,
               index >= 0,
               index < inputChannelCount {
                inputChannel = index
            } else {
                inputChannel = -1
            }

            processor.setChannel(
                lane: lane,
                inputChannel: inputChannel,
                gain: Float(AudioGain.linear(fromDecibels: channel.gainDb)),
                pan: Float(channel.pan),
                muted: channel.mute,
                soloActive: soloActive,
                soloed: channel.solo,
                enabled: channel.output == .main
            )

            for (bandIndex, band) in channel.eq.bands.enumerated() {
                processor.setEQBand(lane: lane, band: bandIndex, eq: band)
            }
            processor.setEQEnabled(lane: lane, enabled: channel.eq.enabled)
        }
    }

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
        guard let processor else { return }
        for lane in 0..<peakLevels.count {
            let level = processor.getPeak(lane: lane)
            peakLevels[lane] = peakLevels[lane] * 0.6 + level * 0.4
        }
    }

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
        inputNode?.removeTap(onBus: 0)
        engine.stop()
        if let sourceNode {
            engine.detach(sourceNode)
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
    case noInput, invalidFormat, processorUnavailable

    var errorDescription: String? {
        switch self {
        case .noInput: "No audio input available"
        case .invalidFormat: "Could not create output format"
        case .processorUnavailable: "Could not allocate audio processor"
        }

        private final class AudioScratchBuffer: @unchecked Sendable {
            let left: UnsafeMutablePointer<Float>
            let right: UnsafeMutablePointer<Float>
            private let frameCapacity: UInt32

            init(frameCapacity: UInt32) {
                self.frameCapacity = frameCapacity
                left = .allocate(capacity: Int(frameCapacity))
                right = .allocate(capacity: Int(frameCapacity))
            }

            deinit {
                left.deallocate()
                right.deallocate()
            }

            func canRender(_ frameCount: UInt32) -> Bool {
                frameCount <= frameCapacity
            }
        }
    }
}
