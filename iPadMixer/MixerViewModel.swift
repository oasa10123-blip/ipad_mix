import Foundation
import Combine
import MixerCore

@MainActor
final class MixerViewModel: ObservableObject {
    @Published var mixer        = MixerState(channelCount: 6)
    @Published var audioEngine  = AudioEngineController()
    @Published var selectedChannelId: UUID?
    @Published var masterGainDb: Double = 0
    @Published var masterMuted = false

    private var cancellables = Set<AnyCancellable>()

    init() {
        CrashReporter.log("view model init begin")
        selectedChannelId = mixer.channels.first?.id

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

    var selectedChannel: MixerChannel? {
        guard let id = selectedChannelId else { return nil }
        return mixer.channels.first { $0.id == id }
    }

    // ── Channel parameter setters ──────────────────────────────────────────
    func setGain(_ value: Double) {
        guard let id = selectedChannelId else { return }
        mixer.apply(ControlChange(source: .touch, channelId: id,
                                  parameter: .gainDb, value: value))
    }

    func setPan(_ value: Double) {
        guard let id = selectedChannelId else { return }
        mixer.apply(ControlChange(source: .touch, channelId: id,
                                  parameter: .pan, value: value))
    }

    func toggleMute() {
        guard let id = selectedChannelId,
              let ch = selectedChannel else { return }
        mixer.setMute(channelId: id, muted: !ch.mute)
    }

    func toggleSolo() {
        guard let id = selectedChannelId,
              let ch = selectedChannel else { return }
        mixer.setSolo(channelId: id, soloed: !ch.solo)
    }

    func setInput(_ index: Int) {
        guard let id = selectedChannelId else { return }
        mixer.setInput(channelId: id,
                       input: index < 0 ? .none : .interfaceInput(index))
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
        updated.q = q
        mixer.setEQBand(channelId: id, band: band, eq: updated)
    }

    func toggleEQEnabled() {
        guard let id = selectedChannelId,
              let ch = selectedChannel else { return }
        mixer.setEQEnabled(channelId: id, enabled: !ch.eq.enabled)
    }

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
}
