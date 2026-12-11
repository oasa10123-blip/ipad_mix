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
    @Published private(set) var preferredBufferFrames = 512
    /// Peak levels for every mixer lane (0…1). Updated at ~24 Hz.
    @Published private(set) var peakLevels: [Float] = Array(repeating: 0, count: 32)

    // ── Private engine objects ─────────────────────────────────────────────
    private var lifecycle        = AudioEngineLifecycle()
    private var engine           = AVAudioEngine()
    private var inputNode: AVAudioInputNode?
    private var channelMixers: [AVAudioMixerNode] = []
    private var channelEQs: [AVAudioUnitEQ] = []
    private var meterValues = Array(repeating: Float(0), count: 6)

    private var routeObserver:       NSObjectProtocol?
    private var interruptionObserver: NSObjectProtocol?
    private var meterTimer:          Timer?
    private var latestChannels: [MixerChannel] = []
    private var masterGain = 1.0
    private var masterMuted = false
    private let meterDispatchLock = OSAllocatedUnfairLock(initialState: 0.0)

    // ── Init ───────────────────────────────────────────────────────────────
    init() {
        let storedBufferFrames = UserDefaults.standard.integer(forKey: "preferredBufferFrames")
        if Self.supportedBufferFrames.contains(storedBufferFrames) {
            preferredBufferFrames = storedBufferFrames
        }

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
        try session.setPreferredIOBufferDuration(
            Double(preferredBufferFrames) / 48_000.0
        )
        try session.setActive(true)

        let input       = engine.inputNode
        let inputFormat = input.outputFormat(forBus: 0)

        guard inputFormat.sampleRate > 0, inputFormat.channelCount > 0
        else { throw AudioEngineError.noInput }

        inputNode = input
        inputChannelCount = min(Int(inputFormat.channelCount), 32)

        channelMixers.removeAll(keepingCapacity: true)
        channelEQs.removeAll(keepingCapacity: true)

        for lane in 0..<6 {
            let eq = makeChannelEQ()
            let mixer = AVAudioMixerNode()
            engine.attach(eq)
            engine.attach(mixer)
            engine.connect(input, to: eq, format: inputFormat)
            engine.connect(eq, to: mixer, format: inputFormat)
            engine.connect(mixer, to: engine.mainMixerNode, format: inputFormat)
            channelEQs.append(eq)
            channelMixers.append(mixer)
        }

        input.installTap(onBus: 0,
                         bufferSize: AVAudioFrameCount(preferredBufferFrames),
                         format: inputFormat) {
            [weak self] buffer, _ in
            self?.updateMeter(buffer: buffer)
        }

        engine.mainMixerNode.outputVolume = masterMuted ? 0 : Float(masterGain)
        applyChannels(latestChannels)

        engine.prepare()
        try engine.start()
        updateSessionMetrics(session)
    }

    // ── Apply mixer state to the C processor ─────────────────────────────
    private func applyChannels(_ channels: [MixerChannel]) {
        let soloActive = channels.contains { $0.solo }

        for lane in 0..<channelMixers.count {
            guard lane < channels.count else {
                channelMixers[lane].outputVolume = 0
                continue
            }

            let channel = channels[lane]
            let audible = channel.output == .main &&
                !channel.mute &&
                (!soloActive || channel.solo)
            channelMixers[lane].outputVolume = audible
                ? Float(AudioGain.linear(fromDecibels: channel.gainDb))
                : 0
            channelMixers[lane].pan = Float(channel.pan)

            for (bandIndex, band) in channel.eq.bands.enumerated() {
                guard bandIndex < channelEQs[lane].bands.count else { continue }
                let filter = channelEQs[lane].bands[bandIndex]
                filter.filterType = bandIndex == 0
                    ? .lowShelf
                    : bandIndex == 3 ? .highShelf : .parametric
                filter.frequency = band.freqHz
                filter.bandwidth = band.q
                filter.gain = band.gainDb
                filter.bypass = !channel.eq.enabled
            }
        }
    }

    private func makeChannelEQ() -> AVAudioUnitEQ {
        let eq = AVAudioUnitEQ(numberOfBands: 4)
        let frequencies: [Float] = [80, 250, 2500, 10000]
        for (index, band) in eq.bands.enumerated() {
            band.filterType = index == 0
                ? .lowShelf
                : index == 3 ? .highShelf : .parametric
            band.frequency = frequencies[index]
            band.bandwidth = index == 0 || index == 3 ? 0.7 : 1
            band.gain = 0
        }
        return eq
    }

    nonisolated private func updateMeter(buffer: AVAudioPCMBuffer) {
        guard let channelData = buffer.floatChannelData else { return }
        var peak = Float(0)
        let channelCount = Int(buffer.format.channelCount)
        let frameCount = Int(buffer.frameLength)
        guard channelCount > 0, frameCount > 0 else { return }

        for channel in 0..<channelCount {
            let samples = channelData[channel]
            for frame in 0..<frameCount {
                peak = max(peak, abs(samples[frame]))
            }
        }

        let now = ProcessInfo.processInfo.systemUptime
        let shouldDispatch = meterDispatchLock.withLock { lastDispatch in
            guard now - lastDispatch >= 1.0 / 24.0 else { return false }
            lastDispatch = now
            return true
        }
        guard shouldDispatch else { return }

        Task { @MainActor [weak self] in
            self?.updateMeter(peak: peak)
        }
    }

    private func updateMeter(peak: Float) {
        for lane in 0..<meterValues.count {
            meterValues[lane] = max(meterValues[lane], peak)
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
        let levels = meterValues
        meterValues = Array(repeating: 0, count: 6)

        // Smooth: blend 40% new reading with 60% old (simple IIR decay)
        for i in 0..<peakLevels.count {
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
        inputNode?.removeTap(onBus: 0)
        engine.stop()
        for node in channelEQs + channelMixers {
            engine.detach(node)
        }
        channelEQs.removeAll()
        channelMixers.removeAll()
        inputNode = nil
        engine     = AVAudioEngine()
        sampleRate = 0
        bufferFrames = 0
        ioLatencyMilliseconds = 0
        meterValues = Array(repeating: 0, count: 6)
        if deactivateSession {
            try? AVAudioSession.sharedInstance()
                .setActive(false, options: .notifyOthersOnDeactivation)
        }
    }

    private func publishState() { connectionState = lifecycle.state }

    static let supportedBufferFrames = [32, 64, 128, 256, 512, 1024]
}

// MARK: - Errors
private enum AudioEngineError: LocalizedError {
    case noInput

    var errorDescription: String? {
        switch self {
        case .noInput: "No audio input available"
        }
    }
}
