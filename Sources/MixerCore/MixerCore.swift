import Foundation
import Combine

// MARK: - EQ state stored per channel
public struct ChannelEQ: Equatable, Sendable {
    public var bands: [EQBand]   // always 4 elements
    public var enabled: Bool

    public init(bands: [EQBand] = EQBand.defaults, enabled: Bool = true) {
        self.bands   = bands
        self.enabled = enabled
    }
}

public struct ChannelGate: Equatable, Sendable {
    public var enabled: Bool
    public var thresholdDb: Double
    public var attackMilliseconds: Double
    public var holdMilliseconds: Double
    public var releaseMilliseconds: Double
    public var rangeDb: Double

    public init(
        enabled: Bool = false,
        thresholdDb: Double = -40,
        attackMilliseconds: Double = 5,
        holdMilliseconds: Double = 50,
        releaseMilliseconds: Double = 250,
        rangeDb: Double = -60
    ) {
        self.enabled = enabled
        self.thresholdDb = thresholdDb
        self.attackMilliseconds = attackMilliseconds
        self.holdMilliseconds = holdMilliseconds
        self.releaseMilliseconds = releaseMilliseconds
        self.rangeDb = rangeDb
    }
}

// MARK: - Channel model
public struct MixerChannel: Identifiable, Equatable, Sendable {
    public let id: UUID
    public var name: String
    public var input: AudioEndpoint
    public var output: AudioEndpoint
    public var inputGainDb: Double
    public var faderDb: Double
    public var pan: Double
    public var mute: Bool
    public var solo: Bool
    public var eq: ChannelEQ
    public var gate: ChannelGate

    public init(
        id: UUID = UUID(),
        name: String,
        input: AudioEndpoint = .none,
        output: AudioEndpoint = .main,
        inputGainDb: Double = 0,
        faderDb: Double = 0,
        pan: Double = 0,
        mute: Bool = false,
        solo: Bool = false,
        eq: ChannelEQ = ChannelEQ(),
        gate: ChannelGate = ChannelGate()
    ) {
        self.id     = id
        self.name   = name
        self.input  = input
        self.output = output
        self.inputGainDb = inputGainDb
        self.faderDb = faderDb
        self.pan    = pan
        self.mute   = mute
        self.solo   = solo
        self.eq     = eq
        self.gate = gate
    }
}

// MARK: - Audio routing endpoints
public enum AudioEndpoint: Equatable, Sendable {
    case none
    case main
    case bus(Int)
    case interfaceInput(Int)
    case interfaceOutput(Int)
    case websocket(String)
}

// MARK: - Engine lifecycle
public enum AudioEngineConnectionState: Equatable, Sendable {
    case stopped
    case starting
    case running
    case interrupted
    case failed(String)
}

public struct AudioEngineLifecycle: Equatable, Sendable {
    public private(set) var state: AudioEngineConnectionState = .stopped
    public private(set) var startRequested = false

    public init() {}

    public mutating func requestStart() { startRequested = true; state = .starting }
    public mutating func didStart()     { startRequested = true; state = .running  }

    public mutating func didFail(_ message: String) {
        startRequested = false; state = .failed(message)
    }
    public mutating func stop() { startRequested = false; state = .stopped }

    public mutating func interruptionBegan() {
        if startRequested { state = .interrupted }
    }
    public mutating func interruptionEnded(shouldResume: Bool) {
        guard startRequested && shouldResume else { stop(); return }
        state = .starting
    }
}

// MARK: - Gain conversion
public enum AudioGain {
    public static func linear(fromDecibels decibels: Double) -> Double {
        pow(10, decibels / 20)
    }
}

// MARK: - Control change
public enum ControlSource: String, Equatable, Sendable {
    case touch, midi, websocket, lan
}

public struct ControlChange: Equatable, Sendable {
    public let source: ControlSource
    public let channelId: UUID
    public let parameter: MixerParameter
    public let value: Double

    public init(source: ControlSource, channelId: UUID,
                parameter: MixerParameter, value: Double) {
        self.source    = source
        self.channelId = channelId
        self.parameter = parameter
        self.value     = value
    }
}

public enum MixerParameter: Equatable, Sendable {
    case gainDb
    case inputGainDb
    case faderDb
    case pan
    case mute
    case solo
    case send(bus: Int)
}

// MARK: - Mixer state
@MainActor
public final class MixerState: ObservableObject {
    @Published public private(set) var channels: [MixerChannel]

    public init(channelCount: Int = 2) {
        channels = (0..<channelCount).map { i in
            MixerChannel(
                name: "CH \(i + 1)",
                input: .interfaceInput(i),
                output: .main
            )
        }
    }

    // MARK: Generic parameter apply
    public func apply(_ control: ControlChange) {
        guard let idx = channels.firstIndex(where: { $0.id == control.channelId })
        else { return }

        switch control.parameter {
        case .gainDb, .faderDb:
            channels[idx].faderDb = min(12, max(-60, control.value))
        case .inputGainDb:
            channels[idx].inputGainDb = min(24, max(-60, control.value))
        case .pan:    channels[idx].pan    = min(1,  max(-1,  control.value))
        case .mute:   channels[idx].mute   = control.value >= 0.5
        case .solo:   channels[idx].solo   = control.value >= 0.5
        case .send(let bus): channels[idx].output = .bus(bus)
        }
    }

    // MARK: Convenience setters
    public func setMute(channelId: UUID, muted: Bool) {
        apply(ControlChange(source: .touch, channelId: channelId,
                            parameter: .mute, value: muted ? 1 : 0))
    }

    public func setSolo(channelId: UUID, soloed: Bool) {
        apply(ControlChange(source: .touch, channelId: channelId,
                            parameter: .solo, value: soloed ? 1 : 0))
    }

    public func setInput(channelId: UUID, input: AudioEndpoint) {
        guard let idx = channels.firstIndex(where: { $0.id == channelId })
        else { return }
        channels[idx].input = input
    }

    public func setEQBand(channelId: UUID, band: Int, eq: EQBand) {
        guard let idx = channels.firstIndex(where: { $0.id == channelId }),
              band >= 0 && band < 4
        else { return }
        var clamped = eq
        clamped.q = max(0.1, min(10, eq.q))
        channels[idx].eq.bands[band] = clamped
    }

    public func setEQEnabled(channelId: UUID, enabled: Bool) {
        guard let idx = channels.firstIndex(where: { $0.id == channelId })
        else { return }
        channels[idx].eq.enabled = enabled
    }

    public func setGate(channelId: UUID, gate: ChannelGate) {
        guard let idx = channels.firstIndex(where: { $0.id == channelId })
        else { return }
        var clamped = gate
        clamped.thresholdDb = min(0, max(-80, gate.thresholdDb))
        clamped.attackMilliseconds = min(100, max(0.1, gate.attackMilliseconds))
        clamped.holdMilliseconds = min(1000, max(0, gate.holdMilliseconds))
        clamped.releaseMilliseconds = min(3000, max(10, gate.releaseMilliseconds))
        clamped.rangeDb = min(0, max(-80, gate.rangeDb))
        channels[idx].gate = clamped
    }

    // MARK: Derived
    public var anySoloed: Bool { channels.contains { $0.solo } }

    /// Replace the whole channel bank (scene recall / bulk restore).
    public func replaceChannels(_ newChannels: [MixerChannel]) {
        channels = newChannels
    }
}
