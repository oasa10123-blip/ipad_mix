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
    private var channelPlayers: [AVAudioPlayerNode] = []
    private var meterValues = Array(repeating: Float(0), count: 6)
    private var inputRouter: InputRouter?

    private var routeObserver:       NSObjectProtocol?
    private var interruptionObserver: NSObjectProtocol?
    private var meterTimer:          Timer?
    private var heartbeatTicks = 0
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
        CrashReporter.log("audio start requested")
        lifecycle.requestStart()
        publishState()

        guard await requestMicPermission() else {
            CrashReporter.log("microphone permission denied")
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

    // ── Stop ───────────────────────────────────────────────────────────────
    func stop() {
        CrashReporter.log("audio stopped")
        stopMeterTimer()
        lifecycle.stop()
        tearDown(deactivateSession: true)
        peakLevels = Array(repeating: 0, count: 32)
        publishState()
    }

    // MARK: - Private

    private func requestMicPermission() async -> Bool {
        await withCheckedContinuation { cont in
            AVAudioApplication.requestRecordPermission { cont.resume(returning: $0) }
        }
    }

    // ── Core engine setup ─────────────────────────────────────────────────
    private func configureAndStartEngine() throws {
        let session = AVAudioSession.sharedInstance()

        try session.setCategory(.playAndRecord,
                                mode: .default,
                                options: [.defaultToSpeaker,
                                          .allowBluetoothHFP,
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
        channelPlayers.removeAll(keepingCapacity: true)
        var bufferPools: [InputBufferPool] = []
        let channelFormat = AVAudioFormat(
            commonFormat: .pcmFormatFloat32,
            sampleRate: inputFormat.sampleRate,
            channels: 1,
            interleaved: false
        )
        guard let channelFormat else {
            throw AudioEngineError.invalidFormat
        }

        for lane in 0..<6 {
            let eq = makeChannelEQ()
            let mixer = AVAudioMixerNode()
            let player = AVAudioPlayerNode()
            let pool = InputBufferPool(
                format: channelFormat,
                frameCapacity: AVAudioFrameCount(preferredBufferFrames)
            )
            engine.attach(player)
            engine.attach(eq)
            engine.attach(mixer)
            engine.connect(player, to: eq, format: channelFormat)
            engine.connect(eq, to: mixer, format: channelFormat)
            engine.connect(mixer, to: engine.mainMixerNode, format: channelFormat)
            channelPlayers.append(player)
            channelEQs.append(eq)
            channelMixers.append(mixer)
            bufferPools.append(pool)
            player.play()
        }

        inputRouter = InputRouter(
            players: channelPlayers,
            pools: bufferPools,
            onPeaks: { [weak self] peaks in
                self?.dispatchMeter(peaks)
            }
        )
        inputRouter?.setSelections(inputSelections(from: latestChannels))
        let router = inputRouter

        input.installTap(onBus: 0,
                         bufferSize: AVAudioFrameCount(preferredBufferFrames),
                         format: inputFormat) {
            buffer, _ in
            router?.routeInput(buffer)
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
        inputRouter?.setSelections(inputSelections(from: channels))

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

    private func inputSelections(from channels: [MixerChannel]) -> [Int?] {
        (0..<6).map { lane in
            guard lane < channels.count,
                  case .interfaceInput(let inputIndex) = channels[lane].input,
                  inputIndex >= 0,
                  inputIndex < inputChannelCount else {
                return nil
            }
            return inputIndex
        }
    }

    nonisolated private func dispatchMeter(_ peaks: [Float]) {
        let now = ProcessInfo.processInfo.systemUptime
        let shouldDispatch = meterDispatchLock.withLock { lastDispatch in
            guard now - lastDispatch >= 1.0 / 24.0 else { return false }
            lastDispatch = now
            return true
        }
        guard shouldDispatch else { return }

        Task { @MainActor [weak self] in
            self?.updateMeter(peaks: peaks)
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

    private func updateMeter(peaks: [Float]) {
        for lane in 0..<min(meterValues.count, peaks.count) {
            meterValues[lane] = max(meterValues[lane], peaks[lane])
        }
    }

    // ── Metering timer (~24 Hz, non-realtime) ────────────────────────────
    private func startMeterTimer() {
        heartbeatTicks = 0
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
        heartbeatTicks += 1
        if heartbeatTicks % 120 == 0 {
            CrashReporter.log(
                "audio heartbeat state=\(connectionState) buffer=\(bufferFrames)"
            )
        }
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
            CrashReporter.log("audio restart failed: \(error.localizedDescription)")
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
        channelPlayers.removeAll()
        inputRouter = nil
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

private final class InputBufferPool: @unchecked Sendable {
    private let lock = OSAllocatedUnfairLock(initialState: ())
    private let buffers: [InputBufferSlot]
    private var availableIndices: [Int]

    init(format: AVAudioFormat, frameCapacity: AVAudioFrameCount) {
        let poolSize = 4
        var buffers: [InputBufferSlot] = []
        buffers.reserveCapacity(poolSize)
        for _ in 0..<poolSize {
            guard let buffer = AVAudioPCMBuffer(
                pcmFormat: format,
                frameCapacity: frameCapacity
            ) else {
                continue
            }
            buffer.frameLength = 0
            buffers.append(InputBufferSlot(buffer: buffer))
        }
        self.buffers = buffers
        availableIndices = Array(buffers.indices)
    }

    func acquire() -> InputBufferSlot? {
        lock.withLock {
            guard !availableIndices.isEmpty else { return nil }
            return buffers[availableIndices.removeLast()]
        }
    }

    func release(_ slot: InputBufferSlot) {
        guard let index = buffers.firstIndex(where: { $0 === slot }) else { return }
        lock.withLock {
            guard !availableIndices.contains(index) else { return }
            availableIndices.append(index)
        }
    }
}

private final class InputBufferSlot: @unchecked Sendable {
    let buffer: AVAudioPCMBuffer

    init(buffer: AVAudioPCMBuffer) {
        self.buffer = buffer
    }
}

// MARK: - Errors
private enum AudioEngineError: LocalizedError {
    case noInput, invalidFormat

    var errorDescription: String? {
        switch self {
        case .noInput: "No audio input available"
        case .invalidFormat: "Could not create channel audio format"
        }
    }
}

private final class InputRouter: @unchecked Sendable {
    private let players: [AVAudioPlayerNode]
    private let pools: [InputBufferPool]
    private let selectionsLock = OSAllocatedUnfairLock(initialState: Array<Int?>(repeating: nil, count: 6))
    private let onPeaks: @Sendable ([Float]) -> Void

    init(players: [AVAudioPlayerNode],
         pools: [InputBufferPool],
         onPeaks: @escaping @Sendable ([Float]) -> Void) {
        self.players = players
        self.pools = pools
        self.onPeaks = onPeaks
    }

    func setSelections(_ selections: [Int?]) {
        selectionsLock.withLock { storedSelections in
            storedSelections = Array(selections.prefix(6))
            if storedSelections.count < 6 {
                storedSelections += Array(repeating: nil, count: 6 - storedSelections.count)
            }
        }
    }

    func routeInput(_ buffer: AVAudioPCMBuffer) {
        guard let channelData = buffer.floatChannelData else { return }
        let frameCount = Int(buffer.frameLength)
        let sourceChannelCount = Int(buffer.format.channelCount)
        guard frameCount > 0, sourceChannelCount > 0 else { return }

        let selections = selectionsLock.withLock { $0 }
        var peaks = Array(repeating: Float(0), count: 6)
        for lane in 0..<pools.count {
            guard let sourceChannel = selections[lane],
                  sourceChannel >= 0,
                  sourceChannel < sourceChannelCount,
                  let outputSlot = pools[lane].acquire() else {
                continue
            }

            let outputBuffer = outputSlot.buffer
            guard let outputData = outputBuffer.floatChannelData?[0],
                  outputBuffer.frameCapacity >= buffer.frameLength else {
                pools[lane].release(outputSlot)
                continue
            }

            let source = channelData[sourceChannel]
            var peak = Float(0)
            for frame in 0..<frameCount {
                let sample = source[frame]
                outputData[frame] = sample
                peak = max(peak, abs(sample))
            }
            outputBuffer.frameLength = buffer.frameLength
            peaks[lane] = peak

            players[lane].scheduleBuffer(outputBuffer) { [weak pool = pools[lane]] in
                pool?.release(outputSlot)
            }
        }

        onPeaks(peaks)
    }
}
