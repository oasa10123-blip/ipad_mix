import SwiftUI
import MixerCore

// MARK: - Design tokens
private enum MX {
    static let panelDark     = Color(red: 0.08, green: 0.08, blue: 0.10)
    static let panelMid      = Color(red: 0.12, green: 0.12, blue: 0.15)
    static let stripBg       = Color(red: 0.10, green: 0.10, blue: 0.13)
    static let stripSel      = Color(red: 0.14, green: 0.14, blue: 0.20)
    static let gold          = Color(red: 1.00, green: 0.72, blue: 0.10)
    static let blue          = Color(red: 0.18, green: 0.55, blue: 1.00)
    static let mGreen        = Color(red: 0.14, green: 0.90, blue: 0.30)
    static let mYellow       = Color(red: 0.98, green: 0.90, blue: 0.08)
    static let mRed          = Color(red: 1.00, green: 0.18, blue: 0.18)
    static let muteRed       = Color(red: 0.95, green: 0.18, blue: 0.18)
    static let soloAmber     = Color(red: 0.98, green: 0.62, blue: 0.08)
    static let textPri       = Color(red: 0.92, green: 0.92, blue: 0.95)
    static let textSec       = Color(red: 0.55, green: 0.55, blue: 0.60)
    static let textDim       = Color(red: 0.35, green: 0.35, blue: 0.40)
    static let knobBg        = Color(red: 0.22, green: 0.22, blue: 0.26)
    static let faderTrack    = Color(red: 0.14, green: 0.14, blue: 0.18)
    static let faderCap      = Color(red: 0.30, green: 0.30, blue: 0.35)
    static let sep           = Color(red: 0.22, green: 0.22, blue: 0.28)
    static let background    = Color(red: 0.035, green: 0.04, blue: 0.055)

    static let eqColors: [Color] = [
        Color(red: 0.5, green: 0.4, blue: 1.0),
        Color(red: 0.2, green: 0.7, blue: 0.9),
        Color(red: 0.6, green: 0.8, blue: 0.2),
        Color(red: 0.9, green: 0.5, blue: 0.1)
    ]
    static let eqLabels  = ["LF", "LM", "HM", "HF"]
    static let eqFreqs: [Float] = [80, 250, 2500, 10000]
}

// MARK: - Root view
struct MixerConsoleView: View {
    @EnvironmentObject private var vm: MixerViewModel
    @State private var showSettings = false
    @State private var showEQPanel  = false

    var body: some View {
        ZStack {
            MX.background.ignoresSafeArea()
            VStack(spacing: 0) {
                HeaderBar(vm: vm, showSettings: $showSettings)
                Divider().overlay(MX.sep)
                HStack(spacing: 0) {
                    ChannelBankView(vm: vm, showEQPanel: $showEQPanel)
                    Divider().overlay(MX.sep)
                    MasterPanel(vm: vm, showEQPanel: $showEQPanel)
                }
            }
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showSettings) { SettingsSheet(vm: vm) }
        .sheet(isPresented: $showEQPanel)  {
            if let ch = vm.selectedChannel {
                EQDetailSheet(channel: ch, vm: vm)
            }
        }
    }
}

// MARK: - Header bar
private struct HeaderBar: View {
    @ObservedObject var vm: MixerViewModel
    @Binding var showSettings: Bool

    var body: some View {
        HStack(spacing: 18) {
            // Logo
            HStack(spacing: 8) {
                ZStack {
                    RoundedRectangle(cornerRadius: 7)
                        .fill(MX.gold)
                        .frame(width: 34, height: 34)
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(.black)
                }
                VStack(alignment: .leading, spacing: 1) {
                    Text("MIXING STATION")
                        .font(.system(size: 14, weight: .black, design: .rounded))
                        .tracking(2).foregroundStyle(MX.gold)
                    Text("iPAD DIGITAL CONSOLE")
                        .font(.system(size: 8, weight: .semibold))
                        .tracking(1.8).foregroundStyle(MX.textSec)
                }
            }

            divLine()

            HStack(spacing: 6) {
                Circle()
                    .fill(vm.audioEngine.connectionState == .running ? MX.mGreen : MX.textDim)
                    .frame(width: 7, height: 7)
                Text(vm.audioEngine.connectionState == .running ? "LIVE SESSION" : "STANDBY")
                    .font(.system(size: 9, weight: .bold))
                    .tracking(1.2)
                    .foregroundStyle(MX.gold)
            }

            // Power + metrics
            PowerButton(
                isRunning: vm.audioEngine.connectionState == .running,
                isStarting: vm.audioEngine.connectionState == .starting
            ) { Task { await vm.toggleAudioEngine() } }

            HStack(spacing: 14) {
                MetricBox(title: "SR",
                          value: vm.audioEngine.sampleRate > 0
                          ? String(format: "%.0fHz", vm.audioEngine.sampleRate) : "—")
                MetricBox(title: "BUF",
                          value: vm.audioEngine.bufferFrames > 0
                          ? "\(vm.audioEngine.bufferFrames)fr" : "—")
                MetricBox(title: "LAT",
                          value: vm.audioEngine.ioLatencyMilliseconds > 0
                          ? String(format: "%.1fms", vm.audioEngine.ioLatencyMilliseconds) : "—")
            }

            Spacer()
            StatusPill(engine: vm.audioEngine)
            divLine()

            Button { showSettings = true } label: {
                Image(systemName: "gear")
                    .font(.system(size: 16, weight: .medium))
                    .foregroundStyle(MX.textSec)
            }
        }
        .padding(.horizontal, 20).padding(.vertical, 10)
        .background(MX.panelMid)
    }

    private func divLine() -> some View {
        Divider().frame(height: 32).overlay(MX.sep)
    }
}

private struct PowerButton: View {
    let isRunning: Bool
    let isStarting: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().fill(isRunning ? MX.mGreen.opacity(0.15) : Color.white.opacity(0.04))
                    .frame(width: 40, height: 40)
                Circle().strokeBorder(isRunning ? MX.mGreen : MX.textDim, lineWidth: 1.5)
                    .frame(width: 40, height: 40)
                if isStarting {
                    ProgressView().scaleEffect(0.55).tint(MX.gold)
                } else {
                    Image(systemName: "power")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(isRunning ? MX.mGreen : MX.textSec)
                }
            }
        }.buttonStyle(.plain).disabled(isStarting)
    }
}

private struct MetricBox: View {
    let title: String; let value: String
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.system(size: 7, weight: .semibold))
                .tracking(1.5).foregroundStyle(MX.textDim)
            Text(value).font(.system(size: 11, weight: .semibold, design: .monospaced))
                .foregroundStyle(MX.textPri)
        }
    }
}

private struct StatusPill: View {
    @ObservedObject var engine: AudioEngineController
    var body: some View {
        let running = engine.connectionState == .running
        HStack(spacing: 6) {
            Circle().fill(running ? MX.mGreen : MX.textDim)
                .frame(width: 7, height: 7)
                .shadow(color: running ? MX.mGreen : .clear, radius: 4)
            Text(engine.statusText.uppercased())
                .font(.system(size: 10, weight: .bold)).tracking(1.5)
                .foregroundStyle(running ? MX.mGreen : MX.textSec)
        }
        .padding(.horizontal, 12).padding(.vertical, 7)
        .background(Capsule().fill(running ? MX.mGreen.opacity(0.1) : Color.white.opacity(0.04)))
        .overlay(Capsule().strokeBorder(running ? MX.mGreen.opacity(0.4) : MX.sep, lineWidth: 1))
    }
}

// MARK: - Channel bank
private struct ChannelBankView: View {
    @ObservedObject var vm: MixerViewModel
    @Binding var showEQPanel: Bool
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 2) {
                ForEach(Array(vm.mixer.channels.enumerated()), id: \.element.id) { idx, ch in
                    ChannelStrip(
                        channel: ch,
                        index: idx,
                        isSelected: vm.selectedChannelId == ch.id,
                        peakLevel: vm.peakLevel(for: idx),
                        vm: vm,
                        showEQPanel: $showEQPanel
                    )
                    .onTapGesture { vm.selectedChannelId = ch.id }
                }
            }
            .padding(.horizontal, 8).padding(.vertical, 8)
        }
        .background(MX.panelDark)
    }
}

// MARK: - Channel strip
private struct ChannelStrip: View {
    let channel: MixerChannel
    let index: Int
    let isSelected: Bool
    let peakLevel: Float
    @ObservedObject var vm: MixerViewModel
    @Binding var showEQPanel: Bool

    var body: some View {
        VStack(spacing: 0) {
            // Number badge
            Text("\(index + 1)")
                .font(.system(size: 9, weight: .black)).tracking(1)
                .foregroundStyle(isSelected ? MX.gold : MX.textDim)
                .frame(maxWidth: .infinity).padding(.vertical, 4)
                .background(isSelected ? MX.gold.opacity(0.12) : MX.panelMid)

            // Name
            Text(channel.name)
                .font(.system(size: 9, weight: .bold)).tracking(0.5).lineLimit(1)
                .foregroundStyle(isSelected ? MX.textPri : MX.textSec)
                .frame(maxWidth: .infinity).padding(.vertical, 3)
                .background(MX.stripBg)

            Divider().overlay(MX.sep)

            // EQ knobs — tap opens detail sheet
            EQMiniKnobs(channel: channel, isSelected: isSelected)
                .onTapGesture {
                    vm.selectedChannelId = channel.id
                    showEQPanel = true
                }

            Divider().overlay(MX.sep)

            // Pan knob
            PanKnob(pan: channel.pan, isSelected: isSelected) {
                vm.selectedChannelId = channel.id
                vm.setPan($0)
            }
            .frame(height: 56).padding(.vertical, 4)

            // VU meter + fader
            HStack(spacing: 4) {
                // Real VU meter from DSP peak
                LiveVUMeter(level: peakLevel)
                    .frame(width: 12)
                FaderView(gainDb: channel.gainDb, isSelected: isSelected) {
                    vm.selectedChannelId = channel.id
                    vm.setGain($0)
                }
                .frame(width: 20)
            }
            .frame(height: 180).padding(.horizontal, 8).padding(.vertical, 6)

            Divider().overlay(MX.sep)

            // dB readout
            Text(channel.gainDb <= -59.9 ? "−∞"
                 : String(format: "%+.1f", channel.gainDb))
                .font(.system(size: 9, weight: .semibold, design: .monospaced))
                .foregroundStyle(isSelected ? MX.gold : MX.textDim)
                .frame(maxWidth: .infinity).padding(.vertical, 3)
                .background(MX.stripBg)

            Divider().overlay(MX.sep)

            // Mute / Solo
            HStack(spacing: 4) {
                MuteSoloBtn(label: "M", isActive: channel.mute, color: MX.muteRed) {
                    vm.selectedChannelId = channel.id; vm.toggleMute()
                }
                MuteSoloBtn(label: "S", isActive: channel.solo, color: MX.soloAmber) {
                    vm.selectedChannelId = channel.id; vm.toggleSolo()
                }
            }
            .padding(.vertical, 6).padding(.horizontal, 4)
            .background(MX.panelMid)
        }
        .frame(width: 68)
        .background(isSelected ? MX.stripSel : MX.stripBg)
        .clipShape(RoundedRectangle(cornerRadius: 4))
        .overlay(
            RoundedRectangle(cornerRadius: 4)
                .strokeBorder(isSelected ? MX.gold.opacity(0.6) : MX.sep,
                              lineWidth: isSelected ? 1.5 : 0.5)
        )
    }
}

// MARK: - EQ mini knobs on strip (gain-only, visual; tap → sheet)
private struct EQMiniKnobs: View {
    let channel: MixerChannel
    let isSelected: Bool

    var body: some View {
        VStack(spacing: 2) {
            ForEach(0..<4, id: \.self) { b in
                let gain = Double(channel.eq.bands[b].gainDb)
                MiniKnob(
                    label: MX.eqLabels[b],
                    color: MX.eqColors[b],
                    value: (gain + 15) / 30,   // map -15…+15 → 0…1
                    interactive: false           // drag is handled by EQDetailSheet
                ) { _ in }
            }
        }
        .padding(.vertical, 6)
        .frame(maxWidth: .infinity)
        .background(MX.panelDark)
        .contentShape(Rectangle())             // make whole area tappable
    }
}

// MARK: - Generic mini knob (strip EQ + detail sheet)
private struct MiniKnob: View {
    let label: String
    let color: Color
    var value: Double                 // 0…1
    var interactive: Bool = true
    let onChange: (Double) -> Void

    @State private var dragBase: Double = 0

    private var angle: Double { (value - 0.5) * 270 }

    var body: some View {
        VStack(spacing: 2) {
            Text(label).font(.system(size: 7, weight: .bold))
                .foregroundStyle(MX.textDim)
            ZStack {
                Circle().fill(MX.knobBg).frame(width: 28, height: 28)
                    .shadow(color: .black.opacity(0.6), radius: 3, x: 1, y: 2)
                // Background arc
                Circle().trim(from: 0.1, to: 0.9)
                    .stroke(color.opacity(0.18),
                            style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                    .rotationEffect(.degrees(135)).frame(width: 22, height: 22)
                // Boost arc (value > 0.5)
                if value > 0.52 {
                    Circle()
                        .trim(from: 0.5,
                              to: min(0.9, 0.1 + value * 0.8))
                        .stroke(color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(135)).frame(width: 22, height: 22)
                }
                // Cut arc (value < 0.5)
                if value < 0.48 {
                    Circle()
                        .trim(from: max(0.1, 0.1 + value * 0.8), to: 0.5)
                        .stroke(color, style: StrokeStyle(lineWidth: 2.5, lineCap: .round))
                        .rotationEffect(.degrees(135)).frame(width: 22, height: 22)
                }
                // Pointer dot
                Circle().fill(color).frame(width: 3, height: 3)
                    .offset(y: -9)
                    .rotationEffect(.degrees(angle))
            }
            .gesture(interactive ? DragGesture(minimumDistance: 1)
                .onChanged { d in
                    let delta = -d.translation.height / 80
                    let newVal = max(0, min(1, dragBase + delta))
                    onChange(newVal)
                }
                .onEnded { _ in dragBase = value }
                     : nil)
            .onAppear { dragBase = value }
            .onChange(of: value) { _, v in dragBase = v }
        }
    }
}

// MARK: - Pan knob
private struct PanKnob: View {
    let pan: Double
    let isSelected: Bool
    let onChange: (Double) -> Void

    @State private var panAtDragStart: Double = 0
    private var angle: Double { pan * 135 }

    var label: String {
        if abs(pan) < 0.03 { return "C" }
        return pan < 0 ? String(format: "L%d", Int(abs(pan) * 100))
                       : String(format: "R%d", Int(pan * 100))
    }

    var body: some View {
        VStack(spacing: 3) {
            Text("PAN").font(.system(size: 7, weight: .bold))
                .tracking(1).foregroundStyle(MX.textDim)
            ZStack {
                Circle().fill(MX.knobBg).frame(width: 36, height: 36)
                    .shadow(color: .black.opacity(0.7), radius: 4, x: 1, y: 3)
                Circle().trim(from: 0.1, to: 0.9)
                    .stroke(MX.sep, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(135)).frame(width: 29, height: 29)
                if abs(pan) > 0.02 {
                    Circle()
                        .trim(from: pan > 0 ? 0.5 : max(0.1, 0.5 + pan * 0.4),
                              to:   pan > 0 ? min(0.9, 0.5 + pan * 0.4) : 0.5)
                        .stroke(isSelected ? MX.gold : MX.blue,
                                style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(135)).frame(width: 29, height: 29)
                }
                Circle().fill(pan == 0 ? MX.gold.opacity(0.5) : MX.textDim)
                    .frame(width: 3, height: 3)
                Capsule().fill(isSelected ? MX.gold : MX.textSec)
                    .frame(width: 2, height: 10).offset(y: -11)
                    .rotationEffect(.degrees(angle))
            }
            .gesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { d in
                        let newPan = max(-1, min(1, panAtDragStart + d.translation.width / 100))
                        onChange(newPan)
                    }
                    .onEnded { _ in panAtDragStart = pan }
            )
            .onAppear { panAtDragStart = pan }
            .onChange(of: pan) { _, v in panAtDragStart = v }
            .onTapGesture(count: 2) { onChange(0) }
            Text(label).font(.system(size: 8, weight: .bold, design: .monospaced))
                .foregroundStyle(MX.textSec)
        }
    }
}

// MARK: - Live VU meter (real DSP peak)
struct LiveVUMeter: View {
    var level: Float        // 0…1 from DSP getPeak

    private let segCount = 20

    private func segColor(_ i: Int) -> Color {
        let frac = Double(i) / Double(segCount)
        if frac > 0.88 { return MX.mRed }
        if frac > 0.70 { return MX.mYellow }
        return MX.mGreen
    }

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 1) {
                ForEach((0..<segCount).reversed(), id: \.self) { i in
                    let lit = Double(level) > Double(i) / Double(segCount)
                    RoundedRectangle(cornerRadius: 1)
                        .fill(lit ? segColor(i) : segColor(i).opacity(0.1))
                        .frame(height: (geo.size.height - CGFloat(segCount - 1))
                               / CGFloat(segCount))
                        .shadow(color: lit ? segColor(i).opacity(0.5) : .clear, radius: 2)
                }
            }
        }
    }
}

// MARK: - Fader
private struct FaderView: View {
    let gainDb: Double
    let isSelected: Bool
    let onChange: (Double) -> Void

    private let minDb = -60.0, maxDb = 12.0

    private func pos(_ db: Double) -> Double {
        (max(minDb, min(maxDb, db)) - minDb) / (maxDb - minDb)
    }
    private func db(_ pos: Double) -> Double { pos * (maxDb - minDb) + minDb }

    var body: some View {
        GeometryReader { geo in
            let h      = geo.size.height
            let capH: CGFloat = 24
            let p      = CGFloat(pos(gainDb))
            let capY   = h - capH / 2 - (h - capH) * p
            let unityY = h - capH / 2 - (h - capH) * CGFloat(pos(0))

            ZStack {
                RoundedRectangle(cornerRadius: 3).fill(MX.faderTrack)
                    .frame(width: 6).frame(maxHeight: .infinity)
                // Unity tick
                Rectangle().fill(MX.gold.opacity(0.5)).frame(width: 14, height: 1)
                    .offset(y: unityY - h / 2)
                // Fill below cap
                RoundedRectangle(cornerRadius: 3)
                    .fill(LinearGradient(
                        colors: [(isSelected ? MX.gold : MX.blue).opacity(0.6),
                                 (isSelected ? MX.gold : MX.blue).opacity(0.12)],
                        startPoint: .top, endPoint: .bottom))
                    .frame(width: 6, height: (h - capH) * p + capH / 2)
                    .frame(maxHeight: .infinity, alignment: .bottom)
                // Fader cap
                FaderCap(isSelected: isSelected)
                    .frame(width: 20, height: capH)
                    .position(x: geo.size.width / 2, y: capY)
            }
            .gesture(DragGesture(minimumDistance: 1).onChanged { d in
                let newPos = 1 - (d.location.y - capH / 2) / (h - capH)
                onChange(db(Double(max(0, min(1, newPos)))))
            })
            .onTapGesture(count: 2) { onChange(0) }
        }
    }
}

private struct FaderCap: View {
    let isSelected: Bool
    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 3)
                .fill(LinearGradient(
                    colors: [MX.faderCap.opacity(0.9), MX.panelDark],
                    startPoint: .top, endPoint: .bottom))
                .shadow(color: .black.opacity(0.7), radius: 3, x: 0, y: 2)
            RoundedRectangle(cornerRadius: 3)
                .strokeBorder(isSelected ? MX.gold.opacity(0.8) : MX.textDim.opacity(0.4),
                              lineWidth: 1)
            VStack(spacing: 3) {
                ForEach(0..<3, id: \.self) { _ in
                    Rectangle()
                        .fill(isSelected ? MX.gold.opacity(0.5) : MX.textDim.opacity(0.4))
                        .frame(width: 12, height: 0.75)
                }
            }
        }
    }
}

// MARK: - Mute / Solo strip button
private struct MuteSoloBtn: View {
    let label: String; let isActive: Bool; let color: Color; let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(label).font(.system(size: 9, weight: .black))
                .foregroundStyle(isActive ? .black : MX.textDim)
                .frame(maxWidth: .infinity).frame(height: 20)
                .background(RoundedRectangle(cornerRadius: 3)
                    .fill(isActive ? color : MX.panelDark)
                    .shadow(color: isActive ? color.opacity(0.6) : .clear, radius: 4))
                .overlay(RoundedRectangle(cornerRadius: 3)
                    .strokeBorder(isActive ? color : MX.sep, lineWidth: 1))
        }.buttonStyle(.plain)
    }
}

// MARK: - Master panel (right side)
private struct MasterPanel: View {
    @ObservedObject var vm: MixerViewModel
    @Binding var showEQPanel: Bool

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Text("MASTER").font(.system(size: 10, weight: .black))
                    .tracking(3).foregroundStyle(MX.gold)
                Spacer()
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
            .background(MX.panelMid)
            Divider().overlay(MX.sep)

            ScrollView {
                VStack(spacing: 16) {
                    if let ch = vm.selectedChannel {
                        SelectedChannelCard(channel: ch, vm: vm, showEQPanel: $showEQPanel)
                    } else {
                        Text("Tap a channel strip to edit")
                            .font(.system(size: 13, weight: .medium))
                            .multilineTextAlignment(.center)
                            .foregroundStyle(MX.textDim).padding(32)
                    }
                    Divider().overlay(MX.sep).padding(.horizontal)
                    MasterBusSection(vm: vm)
                    Divider().overlay(MX.sep).padding(.horizontal)
                    ScenePad()
                }
                .padding(.vertical, 16)
            }
        }
        .frame(width: 280).background(MX.panelMid)
    }
}

// MARK: - Selected channel detail card
private struct SelectedChannelCard: View {
    let channel: MixerChannel
    @ObservedObject var vm: MixerViewModel
    @Binding var showEQPanel: Bool

    private var inputBinding: Binding<Int> {
        Binding(
            get: { if case .interfaceInput(let i) = channel.input { return i }; return -1 },
            set: { vm.setInput($0) }
        )
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Header row
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("SELECTED CHANNEL")
                        .font(.system(size: 8, weight: .semibold)).tracking(2)
                        .foregroundStyle(MX.textDim)
                    Text(channel.name)
                        .font(.system(size: 17, weight: .bold)).foregroundStyle(MX.gold)
                }
                Spacer()
                Circle().fill(channel.mute ? MX.muteRed : MX.mGreen)
                    .frame(width: 10, height: 10)
                    .shadow(color: (channel.mute ? MX.muteRed : MX.mGreen).opacity(0.8), radius: 5)
            }

            Divider().overlay(MX.sep)

            // Input source picker
            VStack(alignment: .leading, spacing: 4) {
                Label("INPUT", systemImage: "arrow.right.to.line")
                    .font(.system(size: 9, weight: .semibold)).tracking(1)
                    .foregroundStyle(MX.textDim)
                Picker("", selection: inputBinding) {
                    Text("— None —").tag(-1)
                    ForEach(0..<max(vm.audioEngine.inputChannelCount, 1), id: \.self) { i in
                        Text("Input \(i + 1)").tag(i)
                    }
                }
                .pickerStyle(.menu).tint(MX.blue)
            }

            // Gain
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("GAIN", systemImage: "dial.medium")
                        .font(.system(size: 9, weight: .semibold)).tracking(1)
                        .foregroundStyle(MX.textDim)
                    Spacer()
                    Text(channel.gainDb <= -59.9 ? "−∞ dB"
                         : String(format: "%+.1f dB", channel.gainDb))
                        .font(.system(size: 14, weight: .bold, design: .monospaced))
                        .foregroundStyle(MX.gold)
                }
                TouchSlider(value: channel.gainDb, range: -60...12,
                            onChange: vm.setGain)
            }

            // Pan
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("PAN", systemImage: "arrow.left.and.right")
                        .font(.system(size: 9, weight: .semibold)).tracking(1)
                        .foregroundStyle(MX.textDim)
                    Spacer()
                    Text(abs(channel.pan) < 0.03 ? "CENTER"
                         : channel.pan < 0
                         ? String(format: "L %.0f%%", abs(channel.pan) * 100)
                         : String(format: "R %.0f%%", channel.pan * 100))
                        .font(.system(size: 11, weight: .bold, design: .monospaced))
                        .foregroundStyle(MX.textPri)
                }
                TouchSlider(value: channel.pan, range: -1...1,
                            centerMark: true, onChange: vm.setPan)
            }

            // EQ quick view + open button
            VStack(alignment: .leading, spacing: 6) {
                HStack {
                    Label("4-BAND EQ", systemImage: "slider.vertical.3")
                        .font(.system(size: 9, weight: .semibold)).tracking(1)
                        .foregroundStyle(MX.textDim)
                    Spacer()
                    Button { showEQPanel = true } label: {
                        Text("EDIT")
                            .font(.system(size: 9, weight: .black)).tracking(1)
                            .foregroundStyle(MX.gold)
                            .padding(.horizontal, 10).padding(.vertical, 4)
                            .background(Capsule().fill(MX.gold.opacity(0.12)))
                            .overlay(Capsule().strokeBorder(MX.gold.opacity(0.4), lineWidth: 1))
                    }.buttonStyle(.plain)
                }
                // Mini EQ bar display
                EQBarDisplay(channel: channel)
            }

            // Mute / Solo
            HStack(spacing: 10) {
                LargeToggleBtn(title: "MUTE", icon: "speaker.slash.fill",
                               isActive: channel.mute, color: MX.muteRed,
                               action: vm.toggleMute)
                LargeToggleBtn(title: "SOLO", icon: "headphones",
                               isActive: channel.solo, color: MX.soloAmber,
                               action: vm.toggleSolo)
            }
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 10).fill(MX.stripBg))
        .overlay(RoundedRectangle(cornerRadius: 10)
            .strokeBorder(MX.gold.opacity(0.3), lineWidth: 1))
        .padding(.horizontal, 12)
    }
}

// MARK: - EQ bar display (compact, master panel)
private struct EQBarDisplay: View {
    let channel: MixerChannel
    var body: some View {
        HStack(spacing: 6) {
            ForEach(0..<4, id: \.self) { b in
                let gain = channel.eq.bands[b].gainDb
                VStack(spacing: 2) {
                    Text(String(format: "%+.0f", gain))
                        .font(.system(size: 8, weight: .bold, design: .monospaced))
                        .foregroundStyle(gain == 0 ? MX.textDim : MX.eqColors[b])
                    RoundedRectangle(cornerRadius: 2)
                        .fill(MX.eqColors[b].opacity(channel.eq.enabled ? 0.8 : 0.3))
                        .frame(width: 24,
                               height: max(2, CGFloat(abs(gain) / 15 * 20)))
                    Text(MX.eqLabels[b]).font(.system(size: 7, weight: .medium))
                        .foregroundStyle(MX.textDim)
                }
            }
            if !channel.eq.enabled {
                Text("BYPASSED").font(.system(size: 8, weight: .black))
                    .foregroundStyle(MX.muteRed).padding(.leading, 4)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Touch slider
private struct TouchSlider: View {
    let value: Double
    let range: ClosedRange<Double>
    var centerMark = false
    let onChange: (Double) -> Void
    @State private var draft: Double = 0

    var body: some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 3).fill(MX.faderTrack).frame(height: 6)
            GeometryReader { geo in
                let pos = CGFloat((draft - range.lowerBound) / (range.upperBound - range.lowerBound))
                RoundedRectangle(cornerRadius: 3)
                    .fill(LinearGradient(colors: [MX.blue, MX.gold],
                                        startPoint: .leading, endPoint: .trailing))
                    .frame(width: geo.size.width * pos, height: 6)
                if centerMark {
                    Rectangle().fill(MX.gold.opacity(0.6)).frame(width: 2, height: 10)
                        .offset(x: geo.size.width / 2 - 1, y: -2)
                }
                Circle().fill(MX.textPri).frame(width: 16, height: 16)
                    .shadow(color: .black.opacity(0.5), radius: 3)
                    .overlay(Circle().strokeBorder(MX.gold.opacity(0.5), lineWidth: 1.5))
                    .offset(x: geo.size.width * pos - 8, y: -5)
                Color.clear.contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 1).onChanged { d in
                        let p = max(0, min(1, d.location.x / geo.size.width))
                        let v = range.lowerBound + p * (range.upperBound - range.lowerBound)
                        draft = v; onChange(v)
                    })
                    .onTapGesture(count: 2) {
                        let c = centerMark ? 0.0 : (range.lowerBound + range.upperBound) / 2
                        draft = c; onChange(c)
                    }
            }
            .frame(height: 16)
        }
        .frame(height: 16)
        .onAppear { draft = value }
        .onChange(of: value) { _, v in draft = v }
    }
}

private struct LargeToggleBtn: View {
    let title: String; let icon: String
    let isActive: Bool; let color: Color; let action: () -> Void
    var body: some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: icon).font(.system(size: 13, weight: .semibold))
                Text(title).font(.system(size: 11, weight: .black)).tracking(1.5)
            }
            .foregroundStyle(isActive ? .black : MX.textSec)
            .frame(maxWidth: .infinity).frame(height: 36)
            .background(RoundedRectangle(cornerRadius: 6)
                .fill(isActive ? color : MX.panelDark)
                .shadow(color: isActive ? color.opacity(0.5) : .clear, radius: 6))
            .overlay(RoundedRectangle(cornerRadius: 6)
                .strokeBorder(isActive ? color.opacity(0.8) : MX.sep, lineWidth: 1))
        }.buttonStyle(.plain)
    }
}

// MARK: - Master bus meters
private struct MasterBusSection: View {
    @ObservedObject var vm: MixerViewModel

    // Sum left channels (even) and right (odd) for master L/R metering
    private var masterLeft: Float {
        let chans = vm.mixer.channels.filter { $0.output == .main && !$0.mute }
        guard !chans.isEmpty else { return 0 }
        return chans.enumerated().filter { $0.offset % 2 == 0 }
            .map { vm.peakLevel(for: $0.offset) }.max() ?? 0
    }
    private var masterRight: Float {
        let chans = vm.mixer.channels.filter { $0.output == .main && !$0.mute }
        guard !chans.isEmpty else { return 0 }
        return chans.enumerated().filter { $0.offset % 2 == 1 }
            .map { vm.peakLevel(for: $0.offset) }.max() ?? 0
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("MASTER BUS")
                .font(.system(size: 9, weight: .black)).tracking(2.5)
                .foregroundStyle(MX.textDim).padding(.horizontal, 16)
            HStack(alignment: .bottom, spacing: 8) {
                Spacer()
                ForEach(["L", "R"], id: \.self) { side in
                    VStack(spacing: 4) {
                        LiveVUMeter(level: side == "L" ? masterLeft : masterRight)
                            .frame(width: 18, height: 100)
                        Text(side).font(.system(size: 9, weight: .bold))
                            .foregroundStyle(MX.textDim)
                    }
                }
                // dB scale
                VStack(alignment: .leading, spacing: 0) {
                    ForEach(["+6", " 0", "-6", "-12", "-20", "-40"], id: \.self) { l in
                        Text(l).font(.system(size: 7, weight: .medium, design: .monospaced))
                            .foregroundStyle(MX.textDim).frame(height: 16)
                    }
                }
                Spacer()
            }
        }
    }
}

// MARK: - Scene pad
private struct ScenePad: View {
    @State private var active: Int? = nil
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("SCENES").font(.system(size: 9, weight: .black))
                .tracking(2.5).foregroundStyle(MX.textDim).padding(.horizontal, 16)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 4),
                      spacing: 6) {
                ForEach(1...8, id: \.self) { i in
                    Button { active = i } label: {
                        VStack(spacing: 2) {
                            Text("\(i)").font(.system(size: 13, weight: .black))
                            Text("Scene").font(.system(size: 7, weight: .medium))
                        }
                        .foregroundStyle(active == i ? .black : MX.textSec)
                        .frame(maxWidth: .infinity).frame(height: 44)
                        .background(RoundedRectangle(cornerRadius: 6)
                            .fill(active == i ? MX.gold : MX.panelDark))
                        .overlay(RoundedRectangle(cornerRadius: 6)
                            .strokeBorder(active == i ? MX.gold : MX.sep, lineWidth: 1))
                    }.buttonStyle(.plain)
                }
            }.padding(.horizontal, 16)
        }
    }
}

// MARK: - EQ Detail Sheet (fully functional, wired to DSP)
struct EQDetailSheet: View {
    let channel: MixerChannel
    @ObservedObject var vm: MixerViewModel
    @Environment(\.dismiss) var dismiss

    // Band labels / default frequencies
    private let bandInfo: [(String, String, Float, Float)] = [
        ("LF", "Low Shelf",  80,     0.7),
        ("LM", "Low Mid",    250,    1.0),
        ("HM", "High Mid",   2500,   1.0),
        ("HF", "High Shelf", 10000,  0.7)
    ]

    var body: some View {
        NavigationStack {
            ZStack {
                MX.panelDark.ignoresSafeArea()
                VStack(spacing: 24) {

                    // EQ bypass toggle
                    HStack {
                        Text(channel.name).font(.system(size: 17, weight: .bold))
                            .foregroundStyle(MX.gold)
                        Spacer()
                        Button {
                            vm.selectedChannelId = channel.id
                            vm.toggleEQEnabled()
                        } label: {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(channel.eq.enabled ? MX.mGreen : MX.textDim)
                                    .frame(width: 8, height: 8)
                                Text(channel.eq.enabled ? "EQ ON" : "BYPASSED")
                                    .font(.system(size: 11, weight: .black)).tracking(1)
                                    .foregroundStyle(channel.eq.enabled ? MX.mGreen : MX.textDim)
                            }
                            .padding(.horizontal, 12).padding(.vertical, 6)
                            .background(Capsule().fill(channel.eq.enabled
                                                       ? MX.mGreen.opacity(0.1)
                                                       : Color.white.opacity(0.04)))
                            .overlay(Capsule().strokeBorder(
                                channel.eq.enabled ? MX.mGreen.opacity(0.4) : MX.sep,
                                lineWidth: 1))
                        }.buttonStyle(.plain)
                    }
                    .padding(.horizontal)

                    // EQ curve visualiser
                    EQCurveView(bands: channel.eq.bands)
                        .frame(height: 140)
                        .padding(.horizontal)
                        .opacity(channel.eq.enabled ? 1 : 0.3)

                    // Per-band controls
                    HStack(spacing: 0) {
                        ForEach(0..<4, id: \.self) { b in
                            EQBandControl(
                                label:       bandInfo[b].0,
                                typeName:    bandInfo[b].1,
                                band:        channel.eq.bands[b],
                                color:       MX.eqColors[b],
                                enabled:     channel.eq.enabled,
                                onGain:      { vm.setEQBand(band: b, gainDb: $0) },
                                onFreq:      { vm.setEQFreq(band: b, freqHz: $0) },
                                onQ:         { vm.setEQQ(band: b, q: $0) }
                            )
                            if b < 3 { Divider().overlay(MX.sep) }
                        }
                    }
                    .padding(.horizontal)
                    .background(RoundedRectangle(cornerRadius: 10).fill(MX.stripBg))
                    .padding(.horizontal)

                    Spacer()
                }
                .padding(.top, 20)
            }
            .navigationTitle("4-Band Parametric EQ")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                        .foregroundStyle(MX.gold)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}

// MARK: - EQ curve visualiser
private struct EQCurveView: View {
    let bands: [EQBand]

    // Rough magnitude response at a grid of log-spaced frequencies
    private func response(at hz: Float) -> Float {
        var mag: Float = 1
        let sr: Float = 48000
        for (i, b) in bands.enumerated() {
            let gain  = b.gainDb
            let freq  = b.freqHz
            let q     = b.q
            let w0    = 2 * Float.pi * freq / sr
            let w     = 2 * Float.pi * hz   / sr
            // Simplified peak/shelf magnitude approximation
            if i == 0 || i == 3 {   // shelves
                let isLow = i == 0
                let A = powf(10, gain / 40)
                let dw = w - w0
                // very rough shelf curve: blend between +gain and 0 around corner
                let blend = isLow ? (1 / (1 + powf(hz / freq, 2)))
                                  : (1 / (1 + powf(freq / hz, 2)))
                mag *= powf(10, gain / 20 * blend)
                let _ = A   // suppress unused warning
            } else {
                // Peak: Lorentzian approximation
                let peak = powf(10, gain / 20)
                let bw   = freq / q
                let dw2  = (hz - freq) * (hz - freq)
                let bw2  = bw * bw / 4
                let blend = bw2 / (dw2 + bw2)
                mag *= 1 + (peak - 1) * blend
            }
        }
        return mag
    }

    var body: some View {
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            let freqMin: Float = 20, freqMax: Float = 20000
            let dbMin: Float = -16, dbMax: Float = 16
            let steps = Int(w)

            Path { path in
                for i in 0...steps {
                    let t    = Float(i) / Float(steps)
                    let hz   = freqMin * powf(freqMax / freqMin, t)
                    let db   = 20 * log10f(max(0.001, response(at: hz)))
                    let x    = CGFloat(i)
                    let norm = CGFloat((db - dbMin) / (dbMax - dbMin))
                    let y    = h - norm * h
                    if i == 0 { path.move(to: CGPoint(x: x, y: y)) }
                    else       { path.addLine(to: CGPoint(x: x, y: y)) }
                }
            }
            .stroke(MX.gold, style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))

            // 0 dB reference line
            let zeroY = h - CGFloat((0 - dbMin) / (dbMax - dbMin)) * h
            Path { p in p.move(to: CGPoint(x: 0, y: zeroY))
                         p.addLine(to: CGPoint(x: w, y: zeroY)) }
                .stroke(MX.textDim.opacity(0.3), style: StrokeStyle(lineWidth: 1, dash: [4, 4]))

            // Fill under curve
            Path { path in
                path.move(to: CGPoint(x: 0, y: zeroY))
                for i in 0...steps {
                    let t    = Float(i) / Float(steps)
                    let hz   = freqMin * powf(freqMax / freqMin, t)
                    let db   = 20 * log10f(max(0.001, response(at: hz)))
                    let x    = CGFloat(i)
                    let norm = CGFloat((db - dbMin) / (dbMax - dbMin))
                    let y    = h - norm * h
                    path.addLine(to: CGPoint(x: x, y: y))
                }
                path.addLine(to: CGPoint(x: w, y: zeroY))
                path.closeSubpath()
            }
            .fill(MX.gold.opacity(0.08))
        }
        .background(RoundedRectangle(cornerRadius: 8).fill(MX.panelDark))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(MX.sep, lineWidth: 1))
    }
}

// MARK: - Per-band EQ control (gain knob + freq slider + Q slider)
private struct EQBandControl: View {
    let label: String
    let typeName: String
    let band: EQBand
    let color: Color
    let enabled: Bool
    let onGain: (Float) -> Void
    let onFreq: (Float) -> Void
    let onQ:    (Float) -> Void

    var body: some View {
        VStack(spacing: 12) {
            Text(label).font(.system(size: 11, weight: .black)).tracking(1)
                .foregroundStyle(color)
            Text(typeName).font(.system(size: 8, weight: .medium))
                .foregroundStyle(MX.textDim)

            // Gain knob — interactive
            MiniKnob(
                label: String(format: "%+.1f dB", band.gainDb),
                color: color,
                value: Double((band.gainDb + 15) / 30),
                interactive: enabled
            ) { v in onGain(Float(v * 30 - 15)) }

            // Frequency
            VStack(spacing: 3) {
                Text("FREQ").font(.system(size: 7, weight: .bold))
                    .tracking(1).foregroundStyle(MX.textDim)
                Text(band.freqHz >= 1000
                     ? String(format: "%.1fk", band.freqHz / 1000)
                     : String(format: "%.0fHz", band.freqHz))
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(color)
                VerticalSlider(
                    value: Double(logf(band.freqHz / 20) / logf(20000 / 20)),
                    enabled: enabled
                ) { v in
                    let hz = 20 * powf(1000, Float(v))
                    onFreq(hz)
                }
                .frame(width: 20, height: 60)
            }

            // Q (not shown for shelves)
            if typeName.contains("Mid") {
                VStack(spacing: 3) {
                    Text("Q").font(.system(size: 7, weight: .bold))
                        .tracking(1).foregroundStyle(MX.textDim)
                    Text(String(format: "%.2f", band.q))
                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                        .foregroundStyle(color)
                    VerticalSlider(
                        value: Double((band.q - 0.1) / 9.9),
                        enabled: enabled
                    ) { v in onQ(Float(v * 9.9 + 0.1)) }
                    .frame(width: 20, height: 50)
                }
            }
        }
        .padding(.vertical, 14).frame(maxWidth: .infinity)
        .opacity(enabled ? 1 : 0.4)
    }
}

// MARK: - Vertical slider (freq / Q)
private struct VerticalSlider: View {
    var value: Double   // 0…1
    let enabled: Bool
    let onChange: (Double) -> Void
    @State private var base: Double = 0

    var body: some View {
        GeometryReader { geo in
            ZStack {
                RoundedRectangle(cornerRadius: 3).fill(MX.faderTrack)
                    .frame(width: 4).frame(maxHeight: .infinity)
                Circle().fill(MX.textSec).frame(width: 12, height: 12)
                    .position(x: geo.size.width / 2,
                              y: geo.size.height - CGFloat(value) * geo.size.height)
            }
            .gesture(enabled ? DragGesture(minimumDistance: 1).onChanged { d in
                let newVal = max(0, min(1, base + Double(-d.translation.height) / geo.size.height))
                onChange(newVal)
            }.onEnded { _ in base = value } : nil)
        }
        .onAppear { base = value }
        .onChange(of: value) { _, v in base = v }
    }
}

// MARK: - Settings sheet
private struct SettingsSheet: View {
    @ObservedObject var vm: MixerViewModel
    @Environment(\.dismiss) var dismiss
    var body: some View {
        NavigationStack {
            List {
                Section("Audio Engine") {
                    LabeledContent("Status", value: vm.audioEngine.statusText)
                    LabeledContent("Sample Rate",
                                   value: vm.audioEngine.sampleRate > 0
                                   ? String(format: "%.0f Hz", vm.audioEngine.sampleRate) : "—")
                    LabeledContent("Buffer",
                                   value: vm.audioEngine.bufferFrames > 0
                                   ? "\(vm.audioEngine.bufferFrames) frames" : "—")
                    LabeledContent("Latency",
                                   value: vm.audioEngine.ioLatencyMilliseconds > 0
                                   ? String(format: "%.2f ms", vm.audioEngine.ioLatencyMilliseconds) : "—")
                    LabeledContent("Inputs", value: "\(vm.audioEngine.inputChannelCount)")
                }
                Section("Mixer") {
                    LabeledContent("Channels", value: "\(vm.mixer.channels.count)")
                    LabeledContent("Solo active", value: vm.mixer.anySoloed ? "Yes" : "No")
                }
                Section("About") {
                    LabeledContent("Engine", value: "AVAudioEngine + C lock-free DSP")
                    LabeledContent("EQ", value: "4-band RBJ parametric biquad")
                    LabeledContent("Metering", value: "Per-lane peak, 24 Hz refresh")
                }
            }
            .scrollContentBackground(.hidden).background(MX.panelDark)
            .navigationTitle("Settings").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }.foregroundStyle(MX.gold)
                }
            }
        }
        .preferredColorScheme(.dark)
    }
}
