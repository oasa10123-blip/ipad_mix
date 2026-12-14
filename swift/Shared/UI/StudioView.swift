import Combine
import SwiftUI

public final class StudioViewModel: ObservableObject {
    @Published public var state = DelayParametersState()
    @Published public var activeBpm: Double = 120.0
    @Published public var computedDelayMs: Double = 375.0
    @Published public var bypass: Bool = false
    @Published public var wsStatus: WsConnectionStatus = .disconnected
    @Published public var wsEndpointInput: String = SharedConfigStore.wsEndpointURL
    @Published public var wsSource: String = "Default Studio Clock"
    @Published public var lastPacket: String = "—"

    private weak var audioUnit: WsSyncDelayAudioUnit?
    private var cancellables = Set<AnyCancellable>()

    public init(audioUnit: WsSyncDelayAudioUnit? = nil) {
        if let au = audioUnit {
            attach(audioUnit: au)
        }
    }

    public func attach(audioUnit: WsSyncDelayAudioUnit) {
        self.audioUnit = audioUnit
        self.wsEndpointInput = audioUnit.wsClient.endpointURL
        syncFromAudioUnit()

        cancellables.removeAll()
        audioUnit.onStateDidChange = { [weak self] in
            self?.syncFromAudioUnit()
        }

        audioUnit.wsClient.$status
            .receive(on: DispatchQueue.main)
            .assign(to: \.wsStatus, on: self)
            .store(in: &cancellables)

        audioUnit.wsClient.$lastSource
            .receive(on: DispatchQueue.main)
            .assign(to: \.wsSource, on: self)
            .store(in: &cancellables)

        audioUnit.wsClient.$lastPacketText
            .receive(on: DispatchQueue.main)
            .assign(to: \.lastPacket, on: self)
            .store(in: &cancellables)
    }

    public func syncFromAudioUnit() {
        guard let au = audioUnit else { return }
        let snap = au.currentStateSnapshot
        let bpm = au.effectiveBpmSnapshot
        self.state = snap
        self.activeBpm = bpm
        self.computedDelayMs = snap.computedDelayMs(bpm: bpm)
        self.bypass = au.shouldBypassEffect
    }

    public func mutate(_ change: (inout DelayParametersState) -> Void) {
        guard let au = audioUnit else {
            change(&state)
            computedDelayMs = state.computedDelayMs(bpm: activeBpm)
            return
        }
        au.updateState(change)
    }

    public func toggleBypass() {
        guard let au = audioUnit else {
            bypass.toggle()
            return
        }
        au.shouldBypassEffect.toggle()
        bypass = au.shouldBypassEffect
    }

    public func applyWsEndpoint() {
        audioUnit?.wsClient.updateEndpoint(wsEndpointInput)
    }

    public func sendWs(_ payload: [String: Any]) {
        audioUnit?.wsClient.sendJSON(payload)
    }
}

public struct StudioView: View {
    @ObservedObject public var vm: StudioViewModel

    private let bgMain = Color(red: 14/255, green: 17/255, blue: 22/255)
    private let bgCard = Color(red: 22/255, green: 27/255, blue: 34/255)
    private let bgWell = Color(red: 11/255, green: 14/255, blue: 19/255)
    private let accentOrange = Color(red: 234/255, green: 88/255, blue: 12/255)
    private let accentCyan = Color(red: 56/255, green: 189/255, blue: 248/255)
    private let borderColor = Color(red: 39/255, green: 46/255, blue: 58/255)

    public init(vm: StudioViewModel) {
        self.vm = vm
    }

    public var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                headerBar
                timingSection
                mixerSection
                dspSlidersSection
                webSocketSection
            }
            .padding(16)
        }
        .background(bgMain.ignoresSafeArea())
        .preferredColorScheme(.dark)
    }

    private var headerBar: some View {
        HStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 2) {
                Text("TEMPO")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(String(format: "%.1f BPM", vm.activeBpm))
                    .font(.title2.monospacedDigit().bold())
                    .foregroundStyle(.white)
            }

            Divider().frame(height: 32)

            VStack(alignment: .leading, spacing: 2) {
                Text("DELAY")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(String(format: "%.1f ms", vm.computedDelayMs))
                    .font(.title2.monospacedDigit().bold())
                    .foregroundStyle(accentOrange)
            }

            Spacer()

            Button {
                vm.mutate { $0.inputMute.toggle() }
            } label: {
                Text(vm.state.inputMute ? "Input: Muted" : "Input: Open")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(vm.state.inputMute ? Color.red.opacity(0.25) : bgWell)
                    .foregroundStyle(vm.state.inputMute ? Color.red : Color.white)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(borderColor, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            Button {
                vm.toggleBypass()
            } label: {
                Text(vm.bypass ? "Bypassed" : "Active")
                    .font(.caption.weight(.semibold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(vm.bypass ? Color.red.opacity(0.25) : Color.green.opacity(0.22))
                    .foregroundStyle(vm.bypass ? Color.red : Color.green)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
            }
        }
        .padding(14)
        .background(bgCard)
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(borderColor, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var timingSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("NOTE DIVISION & ROUTING")
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)

            HStack(spacing: 6) {
                ForEach(NoteDivision.allCases) { note in
                    Button {
                        vm.mutate { $0.noteDivision = note }
                    } label: {
                        Text(note.shortLabel)
                            .font(.caption.monospaced().weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 9)
                            .background(vm.state.noteDivision == note ? accentOrange : bgWell)
                            .foregroundStyle(vm.state.noteDivision == note ? Color.white : Color.gray)
                            .clipShape(RoundedRectangle(cornerRadius: 7))
                    }
                }
            }

            HStack(spacing: 10) {
                HStack(spacing: 6) {
                    ForEach(DotMode.allCases) { dot in
                        Button {
                            vm.mutate { $0.dotMode = dot }
                        } label: {
                            Text(dot.label)
                                .font(.caption.weight(.medium))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(vm.state.dotMode == dot ? accentOrange : bgWell)
                                .foregroundStyle(vm.state.dotMode == dot ? Color.white : Color.gray)
                                .clipShape(RoundedRectangle(cornerRadius: 7))
                        }
                    }
                }

                HStack(spacing: 6) {
                    ForEach(StereoMode.allCases) { st in
                        Button {
                            vm.mutate { $0.stereoMode = st }
                        } label: {
                            Text(st.label)
                                .font(.caption.weight(.medium))
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 8)
                                .background(vm.state.stereoMode == st ? Color.white.opacity(0.16) : bgWell)
                                .foregroundStyle(vm.state.stereoMode == st ? Color.white : Color.gray)
                                .clipShape(RoundedRectangle(cornerRadius: 7))
                        }
                    }
                }
            }
        }
        .padding(14)
        .background(bgCard)
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(borderColor, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var mixerSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("2-CHANNEL MIXER (CH1 DELAY · CH2 HARMONY)")
                    .font(.caption.weight(.bold))
                    .foregroundStyle(.secondary)
                Spacer()
                Picker("Output Mode", selection: Binding(
                    get: { vm.state.outputMode },
                    set: { mode in
                        vm.mutate {
                            $0.outputMode = mode
                            if mode == .splitLR {
                                $0.ch1Pan = -100
                                $0.ch2Pan = 100
                            }
                        }
                    }
                )) {
                    ForEach(OutputMode.allCases) { mode in
                        Text(mode == .splitLR ? "Split L/R" : "Pan Mix").tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 210)
            }

            HStack(alignment: .top, spacing: 12) {
                // CH1 Card
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("CH1 · Delay")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(accentOrange)
                        Spacer()
                        Button {
                            vm.mutate { $0.ch1Mute.toggle() }
                        } label: {
                            Text(vm.state.ch1Mute ? "Muted" : "Active")
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(vm.state.ch1Mute ? Color.red.opacity(0.25) : Color.green.opacity(0.2))
                                .foregroundStyle(vm.state.ch1Mute ? Color.red : Color.green)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                    }

                    sliderRow("CH1 Dry", value: Binding(
                        get: { vm.state.ch1Dry },
                        set: { v in vm.mutate { $0.ch1Dry = v } }
                    ), range: 0...100, format: "%.0f%%")

                    sliderRow("CH1 Level", value: Binding(
                        get: { vm.state.ch1Level },
                        set: { v in vm.mutate { $0.ch1Level = v } }
                    ), range: 0...100, format: "%.0f%%")

                    sliderRow("CH1 Pan", value: Binding(
                        get: { vm.state.ch1Pan },
                        set: { v in vm.mutate { $0.ch1Pan = v; $0.outputMode = .panMix } }
                    ), range: -100...100, format: "%.0f")
                }
                .padding(12)
                .frame(maxWidth: .infinity)
                .background(bgWell)
                .clipShape(RoundedRectangle(cornerRadius: 10))

                // CH2 Card (Pass-Thru + Key-Tracked Vocal Harmony & Formant)
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("CH2 · Vocal Harmony")
                            .font(.subheadline.weight(.bold))
                            .foregroundStyle(accentCyan)
                        Spacer()
                        Button {
                            vm.mutate { $0.ch2Mute.toggle() }
                        } label: {
                            Text(vm.state.ch2Mute ? "Muted" : "Active")
                                .font(.caption2.weight(.bold))
                                .padding(.horizontal, 10)
                                .padding(.vertical, 5)
                                .background(vm.state.ch2Mute ? Color.red.opacity(0.25) : Color.green.opacity(0.2))
                                .foregroundStyle(vm.state.ch2Mute ? Color.red : Color.green)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                        }
                    }

                    sliderRow("CH2 Level", value: Binding(
                        get: { vm.state.ch2Level },
                        set: { v in vm.mutate { $0.ch2Level = v } }
                    ), range: 0...100, format: "%.0f%%")

                    sliderRow("CH2 Pan", value: Binding(
                        get: { vm.state.ch2Pan },
                        set: { v in vm.mutate { $0.ch2Pan = v; $0.outputMode = .panMix } }
                    ), range: -100...100, format: "%.0f")

                    Divider()

                    HStack {
                        Toggle("Harmony ON", isOn: Binding(
                            get: { vm.state.ch2HarmonyEnabled },
                            set: { on in vm.mutate { $0.ch2HarmonyEnabled = on } }
                        ))
                        .font(.caption.weight(.semibold))
                        .tint(accentCyan)
                    }

                    HStack(spacing: 8) {
                        Picker("Song Key", selection: Binding(
                            get: { vm.state.ch2HarmonyKey },
                            set: { k in vm.mutate { $0.ch2HarmonyKey = k } }
                        )) {
                            ForEach(HarmonyKey.allCases) { k in
                                Text(k.displayLabel).tag(k)
                            }
                        }
                        .pickerStyle(.menu)
                        .tint(accentCyan)

                        Picker("Scale", selection: Binding(
                            get: { vm.state.ch2HarmonyScale },
                            set: { s in vm.mutate { $0.ch2HarmonyScale = s } }
                        )) {
                            ForEach(HarmonyScale.allCases) { s in
                                Text(s.label).tag(s)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 140)
                    }

                    HStack(spacing: 4) {
                        ForEach(HarmonyInterval.allCases) { iv in
                            Button {
                                vm.mutate {
                                    $0.ch2HarmonyInterval = iv
                                    $0.ch2HarmonyEnabled = true
                                }
                            } label: {
                                Text(iv.label)
                                    .font(.caption2.monospaced().weight(.semibold))
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 6)
                                    .background(
                                        vm.state.ch2HarmonyInterval == iv && vm.state.ch2HarmonyEnabled
                                            ? accentCyan
                                            : bgCard
                                    )
                                    .foregroundStyle(
                                        vm.state.ch2HarmonyInterval == iv && vm.state.ch2HarmonyEnabled
                                            ? Color.black
                                            : Color.gray
                                    )
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                            }
                        }
                    }

                    sliderRow("Formant", value: Binding(
                        get: { vm.state.ch2Formant },
                        set: { v in vm.mutate { $0.ch2Formant = v } }
                    ), range: -12...12, format: "%+.1f st")

                    sliderRow("Harm Mix", value: Binding(
                        get: { vm.state.ch2HarmonyMix },
                        set: { v in vm.mutate { $0.ch2HarmonyMix = v } }
                    ), range: 0...100, format: "%.0f%%")
                }
                .padding(12)
                .frame(maxWidth: .infinity)
                .background(bgWell)
                .clipShape(RoundedRectangle(cornerRadius: 10))
            }
        }
        .padding(14)
        .background(bgCard)
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(borderColor, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var dspSlidersSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("DELAY DSP PARAMETERS")
                .font(.caption.weight(.bold))
                .foregroundStyle(.secondary)

            HStack(spacing: 16) {
                sliderRow("Feedback", value: Binding(
                    get: { vm.state.feedback },
                    set: { v in vm.mutate { $0.feedback = v } }
                ), range: 0...95, format: "%.1f%%")

                sliderRow("LPF Damp", value: Binding(
                    get: { vm.state.lpfHz },
                    set: { v in vm.mutate { $0.lpfHz = v } }
                ), range: 500...18000, format: "%.0f Hz")
            }

            HStack(spacing: 16) {
                sliderRow("HPF Cut", value: Binding(
                    get: { vm.state.hpfHz },
                    set: { v in vm.mutate { $0.hpfHz = v } }
                ), range: 20...1000, format: "%.0f Hz")

                sliderRow("Tempo Glide", value: Binding(
                    get: { vm.state.glideMs },
                    set: { v in vm.mutate { $0.glideMs = v } }
                ), range: 5...250, format: "%.0f ms")
            }

            sliderRow("Manual BPM", value: Binding(
                get: { vm.state.manualBpm },
                set: { v in vm.mutate { $0.manualBpm = v; $0.wsSync = false } }
            ), range: 40...300, format: "%.1f BPM")
        }
        .padding(14)
        .background(bgCard)
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(borderColor, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private var webSocketSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("WEBSOCKET SYNC (BPM · GATE · MUTES · KEY 0-11)")
                        .font(.caption.weight(.bold))
                        .foregroundStyle(.secondary)
                    Text("Status: \(vm.wsStatus.rawValue) · \(vm.wsSource)")
                        .font(.caption2)
                        .foregroundStyle(vm.wsStatus == .connected ? Color.green : Color.orange)
                }
                Spacer()
                Toggle("WS Sync", isOn: Binding(
                    get: { vm.state.wsSync },
                    set: { on in vm.mutate { $0.wsSync = on } }
                ))
                .labelsHidden()
                .tint(.green)
            }

            HStack(spacing: 8) {
                TextField("ws://192.168.1.x:3000/ws/tempo", text: $vm.wsEndpointInput)
                    .font(.caption.monospaced())
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(9)
                    .background(bgWell)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(borderColor, lineWidth: 1))
                    .clipShape(RoundedRectangle(cornerRadius: 8))

                Button("Connect") {
                    vm.applyWsEndpoint()
                }
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 14)
                .padding(.vertical, 9)
                .background(accentOrange)
                .foregroundStyle(.white)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            }

            Text("Last Packet: \(vm.lastPacket)")
                .font(.caption2.monospaced())
                .lineLimit(1)
                .foregroundStyle(.secondary)
        }
        .padding(14)
        .background(bgCard)
        .overlay(RoundedRectangle(cornerRadius: 12).stroke(borderColor, lineWidth: 1))
        .clipShape(RoundedRectangle(cornerRadius: 12))
    }

    private func sliderRow(
        _ title: String,
        value: Binding<Double>,
        range: ClosedRange<Double>,
        format: String
    ) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(title)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                Spacer()
                Text(String(format: format, value.wrappedValue))
                    .font(.caption2.monospacedDigit().weight(.semibold))
                    .foregroundStyle(.white)
            }
            Slider(value: value, in: range)
                .tint(accentOrange)
        }
    }
}
