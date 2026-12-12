import AVFoundation
import AudioToolbox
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
    private var channelEQs: [AVAudioUnitEQ] = []
    private var inputGainMixers: [AVAudioMixerNode] = []
    private var channelGates: [AVAudioUnitEffect] = []
    private var faderMixers: [AVAudioMixerNode] = []
    private var channelMixers: [AVAudioMixerNode] = []
    private var routeObserver: NSObjectProtocol?
    private var interruptionObserver: NSObjectProtocol?
    private var meterTimer: Timer?
    private var heartbeatTicks = 0
    private var latestChannels: [MixerChannel] = []
    private var activeChannelCount = 2
    private var inputRoutes = Array(repeating: Int?.none, count: 2)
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
        activeChannelCount = min(max(inputChannelCount, 1), 2)
        updateChannelBank()

        channelEQs.removeAll(keepingCapacity: true)
        inputGainMixers.removeAll(keepingCapacity: true)
        channelGates.removeAll(keepingCapacity: true)
        faderMixers.removeAll(keepingCapacity: true)
        channelMixers.removeAll(keepingCapacity: true)
        inputRoutes = Array(repeating: nil, count: activeChannelCount)
        for _ in 0..<activeChannelCount {
            let inputGainMixer = AVAudioMixerNode()
            let eq = AVAudioUnitEQ(numberOfBands: 4)
            for (index, band) in eq.bands.enumerated() {
                band.filterType = index == 0
                    ? .lowShelf
                    : index == 3 ? .highShelf : .parametric
                band.frequency = [80, 250, 2500, 10000][index]
                band.bandwidth = 10
                band.gain = 0
            }
            let gate = makeGate()
            let faderMixer = AVAudioMixerNode()
            engine.attach(inputGainMixer)
            engine.attach(eq)
            engine.attach(gate)
            engine.attach(faderMixer)
            engine.connect(inputGainMixer, to: eq, format: inputFormat)
            engine.connect(eq, to: gate, format: inputFormat)
            engine.connect(gate, to: faderMixer, format: inputFormat)
            engine.connect(faderMixer, to: engine.mainMixerNode, format: inputFormat)
            inputGainMixers.append(inputGainMixer)
            channelEQs.append(eq)
            channelGates.append(gate)
            faderMixers.append(faderMixer)
            channelMixers.append(faderMixer)
        }

        engine.mainMixerNode.outputVolume = masterMuted ? 0 : Float(masterGain)
        applyChannels(latestChannels)
        CrashReporter.log("audio graph ready")
        engine.prepare()
        try engine.start()
        updateSessionMetrics(session)
        CrashReporter.log("audio engine started")
    }

    private func applyChannels(_ channels: [MixerChannel]) {
        let soloActive = channels.contains { $0.solo }

        for lane in 0..<channelMixers.count {
            guard lane < channels.count else {
                channelMixers[lane].outputVolume = 0
                continue
            }
            let channel = channels[lane]
            let inputIndex: Int?
            if case .interfaceInput(let index) = channel.input,
               index >= 0,
               index < inputChannelCount {
                inputIndex = index
            } else {
                inputIndex = nil
            }
            routeInput(lane: lane, inputIndex: inputIndex)

            let audible = !channel.mute && (!soloActive || channel.solo)
            inputGainMixers[lane].outputVolume = Float(
                AudioGain.linear(fromDecibels: channel.inputGainDb)
            )
            faderMixers[lane].outputVolume = audible
                ? Float(AudioGain.linear(fromDecibels: channel.faderDb))
                : 0
            faderMixers[lane].pan = Float(channel.pan)

            let eq = channelEQs[lane]
            for (index, band) in channel.eq.bands.enumerated() {
                guard index < eq.bands.count else { continue }
                eq.bands[index].frequency = band.freqHz
                eq.bands[index].bandwidth = max(0.1, min(10, 1 / band.q))
                eq.bands[index].gain = band.gainDb
                eq.bands[index].bypass = !channel.eq.enabled
            }
            applyGate(channel.gate, to: channelGates[lane])
        }

    }

    private func routeInput(lane: Int, inputIndex: Int?) {
        guard lane < inputGainMixers.count,
              inputRoutes[lane] != inputIndex else { return }
        let wasRunning = engine.isRunning
        if wasRunning {
            engine.stop()
        }
        inputRoutes[lane] = inputIndex
        let mixer = inputGainMixers[lane]
        engine.disconnectNodeInput(mixer)

        guard let inputIndex,
              inputIndex < inputChannelCount,
              let input = inputNode,
              input.outputFormat(forBus: inputIndex).channelCount > 0,
              let monoFormat = AVAudioFormat(
                commonFormat: .pcmFormatFloat32,
                sampleRate: input.outputFormat(forBus: inputIndex).sampleRate,
                channels: 1,
                interleaved: false
              ) else {
            mixer.outputVolume = 0
            if wasRunning {
                try? engine.start()
            }
            CrashReporter.log("input route lane=\(lane) bus=\(inputIndex)")
            return
        }
        engine.connect(
            input,
            to: mixer,
            fromBus: inputIndex,
            toBus: 0,
            format: monoFormat
        )
        if wasRunning {
            try? engine.start()
        }
    }

    private func makeGate() -> AVAudioUnitEffect {
        var description = AudioComponentDescription()
        description.componentType = kAudioUnitType_Effect
        description.componentSubType = kAudioUnitSubType_DynamicsProcessor
        description.componentManufacturer = kAudioUnitManufacturer_Apple
        return AVAudioUnitEffect(audioComponentDescription: description)
    }

    private func applyGate(_ gate: ChannelGate, to unit: AVAudioUnitEffect) {
        unit.auAudioUnit.shouldBypassEffect = !gate.enabled
        let parameters = unit.auAudioUnit.parameterTree
        parameters?.parameter(withAddress: 0)?.value = Float(gate.thresholdDb)
        parameters?.parameter(withAddress: 1)?.value = 0
        parameters?.parameter(withAddress: 2)?.value = Float(
            max(1, min(40, abs(gate.rangeDb) / 3))
        )
        parameters?.parameter(withAddress: 3)?.value = Float(gate.thresholdDb)
        parameters?.parameter(withAddress: 4)?.value = Float(gate.attackMilliseconds / 1_000)
        parameters?.parameter(withAddress: 5)?.value = Float(gate.releaseMilliseconds / 1_000)
        parameters?.parameter(withAddress: 6)?.value = 0
    }

    private func updateChannelBank() {
        guard latestChannels.count != activeChannelCount else { return }
        let channels = (0..<activeChannelCount).map { index in
            if index < latestChannels.count {
                return latestChannels[index]
            }
            return MixerChannel(
                name: "CH \(index + 1)",
                input: .interfaceInput(index),
                output: .main
            )
        }
        latestChannels = channels
        NotificationCenter.default.post(
            name: .audioChannelCountChanged,
            object: channels
        )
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

        for lane in peakLevels.indices {
            peakLevels[lane] *= 0.78
        }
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
        engine.stop()
        for node in inputGainMixers + channelEQs + faderMixers {
            engine.detach(node)
        }
        channelEQs.removeAll()
        inputGainMixers.removeAll()
        channelGates.removeAll()
        faderMixers.removeAll()
        channelMixers.removeAll()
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

extension Notification.Name {
    static let audioChannelCountChanged = Notification.Name(
        "AudioChannelCountChanged"
    )
}
