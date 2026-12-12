import AVFoundation
import Combine
import MixerCore

/// A captured snapshot of all recallable console state.
struct SceneSnapshot: Equatable {
    let channels: [MixerChannel]
    let masterGainDb: Double
    let masterMuted: Bool
}

@MainActor
final class MixerViewModel: ObservableObject {
    @Published var mixer        = MixerState(channelCount: 1)
    @Published var audioEngine  = AudioEngineController()
    @Published var selectedChannelId: UUID?
    @Published var masterGainDb: Double = 0
    @Published var masterMuted = false
    @Published private(set) var scenes: [Int: SceneSnapshot] = [:]
    @Published private(set) var activeScene: Int?

    private var cancellables = Set<AnyCancellable>()

    init() {
        CrashReporter.log("view model init begin")
        selectedChannelId = mixer.channels.first?.id

        NotificationCenter.default.addObserver(
            forName: .audioChannelCountChanged,
            object: nil,
            queue: .main
        ) { [weak self] notification in
            guard let channels = notification.object as? [MixerChannel] else { return }
            Task { @MainActor [weak self] in
                self?.mixer.replaceChannels(channels)
                self?.selectedChannelId = channels.first?.id
            }
        }

        // Whenever mixer state changes → push to audio engine
        mixer.$channels
            .sink { [weak self] channels in
                guard let self else { return }
                self.audioEngine.updateChannels(channels)
                self.objectWillChange.send()
            }
            .store(in: &cancellables)

        // Propagate audio engine changes to any observer of the ViewModel
        audioEngine.objectWillChange
            .sink { [weak self] in self?.objectWillChange.send() }
            .store(in: &cancellables)
        CrashReporter.log("view model init complete")
    }

    // ── Convenience accessors ──────────────────────────────────────────────
    var status: String { audioEngine.statusText }

    var channelCount: Int { mixer.channels.count }

    var selectedChannel: MixerChannel? {
        guard let id = selectedChannelId else { return nil }
        return mixer.channels.first { $0.id == id }
    }

    // ── Channel parameter setters ──────────────────────────────────────────
    func setGain(channelId: UUID, _ value: Double) {
        mixer.apply(ControlChange(source: .touch, channelId: channelId,
                                  parameter: .faderDb, value: value))
    }

    func setGain(_ value: Double) {
        guard let id = selectedChannelId else { return }
        setGain(channelId: id, value)
    }

    func setPan(channelId: UUID, _ value: Double) {
        mixer.apply(ControlChange(source: .touch, channelId: channelId,
                                  parameter: .pan, value: value))
    }

    func setInputGain(channelId: UUID, _ value: Double) {
        mixer.apply(ControlChange(source: .touch, channelId: channelId,
                                  parameter: .inputGainDb, value: value))
    }

    func setFader(channelId: UUID, _ value: Double) {
        mixer.apply(ControlChange(source: .touch, channelId: channelId,
                                  parameter: .faderDb, value: value))
    }

    func setPan(_ value: Double) {
        guard let id = selectedChannelId else { return }
        setPan(channelId: id, value)
    }

    func toggleMute(channelId: UUID) {
        guard let channel = mixer.channels.first(where: { $0.id == channelId }) else { return }
        mixer.setMute(channelId: channelId, muted: !channel.mute)
    }

    func toggleMute() {
        guard let id = selectedChannelId else { return }
        toggleMute(channelId: id)
    }

    func toggleSolo(channelId: UUID) {
        guard let channel = mixer.channels.first(where: { $0.id == channelId }) else { return }
        mixer.setSolo(channelId: channelId, soloed: !channel.solo)
    }

    func toggleSolo() {
        guard let id = selectedChannelId else { return }
        toggleSolo(channelId: id)
    }

    /// Route a lane to a hardware input channel (index), or disconnect it.
    func setInput(channelId: UUID, index: Int) {
        mixer.setInput(channelId: channelId,
                       input: index < 0 ? .none : .interfaceInput(index))
    }

    func setInput(_ index: Int) {
        guard let id = selectedChannelId else { return }
        setInput(channelId: id, index: index)
    }

    // ── EQ setters ─────────────────────────────────────────────────────────
    func setEQBand(band: Int, gainDb: Float) {
        guard let id = selectedChannelId,
              let ch = selectedChannel,
              band >= 0 && band < ch.eq.bands.count else { return }
        var updated = ch.eq.bands[band]
        updated.gainDb = gainDb
        mixer.setEQBand(channelId: id, band: band, eq: updated)
    }

    func setEQFreq(band: Int, freqHz: Float) {
        guard let id = selectedChannelId,
              let ch = selectedChannel,
              band >= 0 && band < ch.eq.bands.count else { return }
        var updated = ch.eq.bands[band]
        updated.freqHz = freqHz
        mixer.setEQBand(channelId: id, band: band, eq: updated)
    }

    func setEQQ(band: Int, q: Float) {
        guard let id = selectedChannelId,
              let ch = selectedChannel,
              band >= 0 && band < ch.eq.bands.count else { return }
        var updated = ch.eq.bands[band]
        updated.q = max(0.1, min(10, q))
        mixer.setEQBand(channelId: id, band: band, eq: updated)
    }

    func toggleEQEnabled() {
        guard let id = selectedChannelId,
              let ch = selectedChannel else { return }
        mixer.setEQEnabled(channelId: id, enabled: !ch.eq.enabled)
    }

    func setGate(_ gate: ChannelGate) {
        guard let id = selectedChannelId else { return }
        mixer.setGate(channelId: id, gate: gate)
    }

    // ── Scene memory ───────────────────────────────────────────────────────
    func storeScene(_ slot: Int) {
        CrashReporter.log("scene stored slot=\(slot)")
        scenes[slot] = SceneSnapshot(
            channels: mixer.channels,
            masterGainDb: masterGainDb,
            masterMuted: masterMuted
        )
    }

    func recallScene(_ slot: Int) {
        guard let snapshot = scenes[slot] else { return }
        CrashReporter.log("scene recalled slot=\(slot)")
        mixer.replaceChannels(snapshot.channels)
        masterGainDb = snapshot.masterGainDb
        masterMuted = snapshot.masterMuted
        audioEngine.updateMasterGain(snapshot.masterGainDb)
        audioEngine.updateMasterMute(snapshot.masterMuted)
        activeScene = slot
    }

    var sceneFilled: (Int) -> Bool { { [self] in scenes[$0] != nil } }

    // ── Engine control ──────────────────────────────────────────────────────
    func toggleAudioEngine() async { await audioEngine.toggle() }

    func setMasterGain(_ value: Double) {
        masterGainDb = min(12, max(-60, value))
        audioEngine.updateMasterGain(masterGainDb)
    }

    func toggleMasterMute() {
        masterMuted.toggle()
        audioEngine.updateMasterMute(masterMuted)
    }

    func setBufferFrames(_ frames: Int) async {
        await audioEngine.setPreferredBufferFrames(frames)
    }

    // ── Peak levels passthrough ─────────────────────────────────────────────
    func peakLevel(for channelIndex: Int) -> Float {
        guard channelIndex < audioEngine.peakLevels.count else { return 0 }
        return audioEngine.peakLevels[channelIndex]
    }

    /// Aggregate master bus meters derived from live lane peaks.
    var masterPeakLeft: Float {
        var peak: Float = 0
        for (index, channel) in mixer.channels.enumerated()
        where channel.pan <= 0 {
            peak = max(peak, audioEngine.peakLevels[index])
        }
        return peak
    }

    var masterPeakRight: Float {
        var peak: Float = 0
        for (index, channel) in mixer.channels.enumerated()
        where channel.pan >= 0 {
            peak = max(peak, audioEngine.peakLevels[index])
        }
        return peak
    }
}
