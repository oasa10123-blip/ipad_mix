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
    private var channelEQ: AVAudioUnitEQ?
    private var routeObserver: NSObjectProtocol?
    private var interruptionObserver: NSObjectProtocol?
    private var meterTimer: Timer?
    private var heartbeatTicks = 0
    private let meterPeakLock = OSAllocatedUnfairLock(initialState: Float(0))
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

        let eq = AVAudioUnitEQ(numberOfBands: 4)
        for (index, band) in eq.bands.enumerated() {
            band.filterType = index == 0
                ? .lowShelf
                : index == 3 ? .highShelf : .parametric
            band.frequency = [80, 250, 2500, 10000][index]
            band.bandwidth = index == 0 || index == 3 ? 0.7 : 1
            band.gain = 0
        }
        channelEQ = eq
        engine.attach(eq)
        engine.connect(input, to: eq, format: inputFormat)
        engine.connect(eq, to: engine.mainMixerNode, format: inputFormat)
        engine.mainMixerNode.outputVolume = masterMuted ? 0 : Float(masterGain)
        input.installTap(onBus: 0, bufferSize: 1024, format: inputFormat) {
            [weak self] buffer, _ in
            self?.updateMeter(buffer)
        }
        applyChannels(latestChannels)
        CrashReporter.log("audio graph ready")
        engine.prepare()
        try engine.start()
        updateSessionMetrics(session)
        CrashReporter.log("audio engine started")
    }

    private func applyChannels(_ channels: [MixerChannel]) {
        guard let channel = channels.first,
              let eq = channelEQ else { return }
        engine.mainMixerNode.outputVolume = channel.mute
            ? 0
            : Float(AudioGain.linear(fromDecibels: channel.gainDb))
        engine.mainMixerNode.pan = Float(channel.pan)
        for (index, band) in channel.eq.bands.enumerated() {
            guard index < eq.bands.count else { continue }
            eq.bands[index].frequency = band.freqHz
            eq.bands[index].bandwidth = band.q
            eq.bands[index].gain = band.gainDb
            eq.bands[index].bypass = !channel.eq.enabled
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
        let peak = meterPeakLock.withLock { value in
            let current = value
            value = 0
            return current
        }
        for lane in 0..<peakLevels.count {
            peakLevels[lane] = peakLevels[lane] * 0.6 + peak * 0.4
        }
    }

    nonisolated private func updateMeter(_ buffer: AVAudioPCMBuffer) {
        guard let channelData = buffer.floatChannelData else { return }
        let frameCount = Int(buffer.frameLength)
        guard frameCount > 0 else { return }
        var peak = Float(0)
        for channel in 0..<Int(buffer.format.channelCount) {
            let samples = channelData[channel]
            for frame in 0..<frameCount {
                peak = max(peak, abs(samples[frame]))
            }
        }
        let capturedPeak = peak
        meterPeakLock.withLock { currentPeak in
            currentPeak = max(currentPeak, capturedPeak)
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
        if let channelEQ {
            engine.detach(channelEQ)
        }
        channelEQ = nil
        inputNode = nil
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

    var errorDescription: String? {
        switch self {
        case .noInput: "No audio input available"
        }
    }
}
