import AVFoundation
import Combine
import Foundation

public enum HostSourceMode: String, CaseIterable, Identifiable {
    case vocalPhrase = "Vocal Phrase Loop"
    case liveInput = "Live Mic / USB Audio"

    public var id: String { rawValue }
}

public final class HostAudioEngine: ObservableObject {
    @Published public private(set) var isRunning = false
    @Published public private(set) var sourceMode: HostSourceMode = .vocalPhrase
    @Published public private(set) var statusMessage = "Stopped"
    @Published public private(set) var audioUnit: WsSyncDelayAudioUnit?

    private let engine = AVAudioEngine()
    private var avAudioUnit: AVAudioUnit?
    private var synthNode: AVAudioSourceNode?
    private var inputMixerNode: AVAudioMixerNode?

    public init() {
        AUAudioUnit.registerSubclass(
            WsSyncDelayAudioUnit.self,
            as: WsSyncDelayAudioUnit.componentDescription,
            name: "StudioDSP: TempoSync VST/AUv3",
            version: 1
        )
        loadAudioUnit()
    }

    private func loadAudioUnit() {
        AVAudioUnit.instantiate(with: WsSyncDelayAudioUnit.componentDescription, options: []) { [weak self] unit, error in
            guard let self else { return }
            if let error {
                DispatchQueue.main.async {
                    self.statusMessage = "AU Init Error: \(error.localizedDescription)"
                }
                return
            }
            guard let unit, let au = unit.auAudioUnit as? WsSyncDelayAudioUnit else { return }
            DispatchQueue.main.async {
                self.avAudioUnit = unit
                self.audioUnit = au
                self.statusMessage = "AUv3 Ready"
            }
        }
    }

    public func setSourceMode(_ mode: HostSourceMode) {
        let wasRunning = isRunning
        if wasRunning { stop() }
        sourceMode = mode
        if wasRunning { start() }
    }

    public func start() {
        guard let avAudioUnit else {
            statusMessage = "Loading AudioUnit..."
            return
        }

        let session = AVAudioSession.sharedInstance()
        do {
            let category: AVAudioSession.Category = (sourceMode == .liveInput) ? .playAndRecord : .playback
            let options: AVAudioSession.CategoryOptions = (sourceMode == .liveInput)
                ? [.defaultToSpeaker, .allowBluetoothA2DP, .mixWithOthers]
                : [.mixWithOthers]
            try session.setCategory(category, mode: .measurement, options: options)
            try session.setPreferredIOBufferDuration(0.0058)
            try session.setActive(true)
            if sourceMode == .liveInput, session.maximumInputNumberOfChannels >= 2 {
                try? session.setPreferredInputNumberOfChannels(2)
            }
        } catch {
            statusMessage = "AudioSession error: \(error.localizedDescription)"
            return
        }

        engine.stop()
        engine.reset()
        if let synthNode {
            engine.detach(synthNode)
            self.synthNode = nil
        }
        if let inputMixerNode {
            engine.detach(inputMixerNode)
            self.inputMixerNode = nil
        }

        let outFormat = engine.outputNode.outputFormat(forBus: 0)
        let stereoFormat = AVAudioFormat(standardFormatWithSampleRate: outFormat.sampleRate, channels: 2)!

        if !engine.attachedNodes.contains(avAudioUnit) {
            engine.attach(avAudioUnit)
        }
        engine.connect(avAudioUnit, to: engine.mainMixerNode, format: stereoFormat)

        if sourceMode == .liveInput {
            let hwFormat = engine.inputNode.outputFormat(forBus: 0)
            let mixer = AVAudioMixerNode()
            self.inputMixerNode = mixer
            engine.attach(mixer)
            engine.connect(engine.inputNode, to: mixer, format: hwFormat)
            engine.connect(mixer, to: avAudioUnit, format: stereoFormat)
        } else {
            let sr = stereoFormat.sampleRate
            let notes: [Double] = [261.63, 293.66, 329.63, 392.0, 329.63, 293.66, 261.63, 220.0]
            var localPhase = 0.0
            var localSample = 0
            let node = AVAudioSourceNode(format: stereoFormat) { [weak self] _, _, frameCount, audioBufferList -> OSStatus in
                let bpm = self?.audioUnit?.effectiveBpmSnapshot ?? 120.0
                let stepSamples = max(2048, Int((60.0 / max(20.0, bpm)) * 0.5 * sr))
                let abl = UnsafeMutableAudioBufferListPointer(audioBufferList)
                guard abl.count >= 2,
                      let bufL = abl[0].mData?.assumingMemoryBound(to: Float.self),
                      let bufR = abl[1].mData?.assumingMemoryBound(to: Float.self) else { return noErr }

                for i in 0..<Int(frameCount) {
                    let noteIdx = (localSample / stepSamples) % notes.count
                    let posInStep = localSample % stepSamples
                    let env = min(1.0, Double(posInStep) / (0.02 * sr)) * max(0.0, 1.0 - Double(posInStep) / Double(stepSamples))
                    let freq = notes[noteIdx]
                    localPhase += freq / sr
                    if localPhase >= 1.0 { localPhase -= 1.0 }
                    // Warm harmonic vocal-like waveform for auditioning CH1 Delay & CH2 Harmony
                    let sig = Float((sin(2 * .pi * localPhase) * 0.65 + sin(4 * .pi * localPhase) * 0.25 + sin(6 * .pi * localPhase) * 0.1) * env * 0.45)
                    bufL[i] = sig
                    bufR[i] = sig
                    localSample += 1
                }
                return noErr
            }
            self.synthNode = node
            engine.attach(node)
            engine.connect(node, to: avAudioUnit, format: stereoFormat)
        }

        do {
            try engine.start()
            isRunning = true
            statusMessage = sourceMode == .liveInput ? "Live Hardware I/O Running" : "Vocal Phrase Audition Running"
        } catch {
            statusMessage = "Engine Start Error: \(error.localizedDescription)"
        }
    }

    public func stop() {
        engine.stop()
        isRunning = false
        statusMessage = "Stopped"
    }
}
