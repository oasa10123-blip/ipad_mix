import Foundation
import AudioToolbox

public enum NoteDivision: Int, CaseIterable, Identifiable, Codable {
    case whole = 0
    case half = 1
    case quarter = 2
    case eighth = 3
    case sixteenth = 4
    case thirtySecond = 5

    public var id: Int { rawValue }

    public var shortLabel: String {
        switch self {
        case .whole: return "1/1"
        case .half: return "1/2"
        case .quarter: return "1/4"
        case .eighth: return "1/8"
        case .sixteenth: return "1/16"
        case .thirtySecond: return "1/32"
        }
    }

    public var beats: Double {
        switch self {
        case .whole: return 4.0
        case .half: return 2.0
        case .quarter: return 1.0
        case .eighth: return 0.5
        case .sixteenth: return 0.25
        case .thirtySecond: return 0.125
        }
    }
}

public enum DotMode: Int, CaseIterable, Identifiable, Codable {
    case normal = 0
    case dotted = 1
    case triplet = 2

    public var id: Int { rawValue }

    public var label: String {
        switch self {
        case .normal: return "Normal"
        case .dotted: return "Dot 1.5×"
        case .triplet: return "Triplet"
        }
    }

    public var multiplier: Double {
        switch self {
        case .normal: return 1.0
        case .dotted: return 1.5
        case .triplet: return 2.0 / 3.0
        }
    }
}

public enum StereoMode: Int, CaseIterable, Identifiable, Codable {
    case stereo = 0
    case pingPong = 1

    public var id: Int { rawValue }

    public var label: String {
        self == .stereo ? "Stereo" : "Ping-Pong"
    }
}

public enum OutputMode: Int, CaseIterable, Identifiable, Codable {
    case splitLR = 0
    case panMix = 1

    public var id: Int { rawValue }

    public var label: String {
        self == .splitLR ? "Split L/R (CH1→L · CH2→R)" : "Pan Mix (อิสระ)"
    }
}

public enum HarmonyKey: Int, CaseIterable, Identifiable, Codable {
    case c = 0
    case cSharp = 1
    case d = 2
    case eb = 3
    case e = 4
    case f = 5
    case fSharp = 6
    case g = 7
    case ab = 8
    case a = 9
    case bb = 10
    case b = 11

    public var id: Int { rawValue }

    public var shortName: String {
        switch self {
        case .c: return "C"
        case .cSharp: return "C#"
        case .d: return "D"
        case .eb: return "Eb"
        case .e: return "E"
        case .f: return "F"
        case .fSharp: return "F#"
        case .g: return "G"
        case .ab: return "Ab"
        case .a: return "A"
        case .bb: return "Bb"
        case .b: return "B"
        }
    }

    public var displayLabel: String {
        switch self {
        case .c: return "0: C"
        case .cSharp: return "1: C# / Db"
        case .d: return "2: D"
        case .eb: return "3: Eb / D#"
        case .e: return "4: E"
        case .f: return "5: F"
        case .fSharp: return "6: F# / Gb"
        case .g: return "7: G"
        case .ab: return "8: Ab / G#"
        case .a: return "9: A"
        case .bb: return "10: Bb / A#"
        case .b: return "11: B"
        }
    }
}

public enum HarmonyScale: Int, CaseIterable, Identifiable, Codable {
    case major = 0
    case minor = 1

    public var id: Int { rawValue }

    public var label: String {
        self == .major ? "Major" : "Minor"
    }
}

public enum HarmonyInterval: Int, CaseIterable, Identifiable, Codable {
    case octDown = 0
    case fifthDown = 1
    case thirdDown = 2
    case thirdUp = 3
    case fifthUp = 4
    case octUp = 5

    public var id: Int { rawValue }

    public var label: String {
        switch self {
        case .octDown: return "-8ve"
        case .fifthDown: return "-5th"
        case .thirdDown: return "-3rd"
        case .thirdUp: return "+3rd"
        case .fifthUp: return "+5th"
        case .octUp: return "+8ve"
        }
    }
}

public enum DelayParamAddress: AUParameterAddress, CaseIterable {
    case noteDivision = 0
    case dotMode = 1
    case feedback = 2
    case lpfHz = 3
    case hpfHz = 4
    case stereoMode = 5
    case glideMs = 6
    case wsSync = 7
    case manualBpm = 8
    case inputMute = 9
    case ch1Dry = 10
    case ch1Level = 11
    case ch2Level = 12
    case ch1Pan = 13
    case ch2Pan = 14
    case ch1Mute = 15
    case ch2Mute = 16
    case outputMode = 17
    case ch2HarmonyEnabled = 18
    case ch2HarmonyKey = 19
    case ch2HarmonyScale = 20
    case ch2HarmonyInterval = 21
    case ch2Formant = 22
    case ch2HarmonyMix = 23
}

public struct DelayParametersState: Equatable, Codable {
    public var noteDivision: NoteDivision = .eighth
    public var dotMode: DotMode = .dotted
    public var feedback: Double = 48.0
    public var lpfHz: Double = 7200.0
    public var hpfHz: Double = 110.0
    public var stereoMode: StereoMode = .pingPong
    public var glideMs: Double = 45.0
    public var wsSync: Bool = true
    public var manualBpm: Double = 120.0
    public var inputMute: Bool = false
    public var ch1Dry: Double = 100.0
    public var ch1Level: Double = 100.0
    public var ch2Level: Double = 100.0
    public var ch1Pan: Double = -100.0
    public var ch2Pan: Double = 100.0
    public var ch1Mute: Bool = false
    public var ch2Mute: Bool = false
    public var outputMode: OutputMode = .splitLR
    public var ch2HarmonyEnabled: Bool = true
    public var ch2HarmonyKey: HarmonyKey = .c
    public var ch2HarmonyScale: HarmonyScale = .major
    public var ch2HarmonyInterval: HarmonyInterval = .thirdUp
    public var ch2Formant: Double = 0.0
    public var ch2HarmonyMix: Double = 50.0

    public init() {}

    public func computedDelayMs(bpm: Double) -> Double {
        let safeBpm = max(20.0, min(350.0, bpm))
        let ms = (60000.0 / safeBpm) * noteDivision.beats * dotMode.multiplier
        return max(1.0, min(4000.0, ms))
    }

    public func toCParams(effectiveBpm: Double) -> WsDelayCParams {
        WsDelayCParams(
            bpm: Float(max(20.0, min(350.0, effectiveBpm))),
            noteDivision: Int32(noteDivision.rawValue),
            dotMode: Int32(dotMode.rawValue),
            feedback: Float(max(0.0, min(0.95, feedback / 100.0))),
            lpfHz: Float(max(500.0, min(18000.0, lpfHz))),
            hpfHz: Float(max(20.0, min(1000.0, hpfHz))),
            stereoMode: Int32(stereoMode.rawValue),
            glideMs: Float(max(5.0, min(250.0, glideMs))),
            inputMute: inputMute,
            ch1Dry: Float(max(0.0, min(1.0, ch1Dry / 100.0))),
            ch1Level: Float(max(0.0, min(1.0, ch1Level / 100.0))),
            ch2Level: Float(max(0.0, min(1.0, ch2Level / 100.0))),
            ch1Pan: Float(max(-1.0, min(1.0, ch1Pan / 100.0))),
            ch2Pan: Float(max(-1.0, min(1.0, ch2Pan / 100.0))),
            ch1Mute: ch1Mute,
            ch2Mute: ch2Mute,
            outputMode: Int32(outputMode.rawValue),
            ch2HarmonyEnabled: ch2HarmonyEnabled,
            ch2HarmonyKey: Int32(ch2HarmonyKey.rawValue),
            ch2HarmonyScale: Int32(ch2HarmonyScale.rawValue),
            ch2HarmonyInterval: Int32(ch2HarmonyInterval.rawValue),
            ch2FormantSemitones: Float(max(-12.0, min(12.0, ch2Formant))),
            ch2HarmonyMix: Float(max(0.0, min(1.0, ch2HarmonyMix / 100.0)))
        )
    }
}

public enum SharedConfigStore {
    public static let appGroupID = "group.com.studiodsp.wssyncdelay"
    private static let wsURLKey = "ws_endpoint_url"
    public static let defaultWsURL = "ws://192.168.1.100:3000/ws/tempo"

    private static var defaults: UserDefaults {
        UserDefaults(suiteName: appGroupID) ?? .standard
    }

    public static var wsEndpointURL: String {
        get {
            let stored = defaults.string(forKey: wsURLKey)?.trimmingCharacters(in: .whitespacesAndNewlines)
            return (stored?.isEmpty == false) ? stored! : defaultWsURL
        }
        set {
            defaults.set(newValue.trimmingCharacters(in: .whitespacesAndNewlines), forKey: wsURLKey)
        }
    }
}
