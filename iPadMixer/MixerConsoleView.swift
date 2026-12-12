import SwiftUI
import MixerCore

// MARK: - Console palette

private enum MX {
    static let background = Color(red: 0.043, green: 0.051, blue: 0.067)
    static let panel = Color(red: 0.075, green: 0.086, blue: 0.109)
    static let panel2 = Color(red: 0.102, green: 0.118, blue: 0.149)
    static let raised = Color(red: 0.145, green: 0.165, blue: 0.204)
    static let line = Color(red: 0.17, green: 0.20, blue: 0.25)
    static let accent = Color(red: 0.96, green: 0.62, blue: 0.04)
    static let green = Color(red: 0.06, green: 0.72, blue: 0.51)
    static let red = Color(red: 0.94, green: 0.27, blue: 0.27)
    static let blue = Color(red: 0.24, green: 0.76, blue: 0.97)
    static let text = Color(red: 0.97, green: 0.98, blue: 0.99)
    static let secondary = Color(red: 0.58, green: 0.64, blue: 0.72)
    static let dim = Color(red: 0.39, green: 0.46, blue: 0.55)
    static let channelColors: [Color] = [
        Color(red: 0.31, green: 0.76, blue: 0.97),
        Color(red: 0.51, green: 0.78, blue: 0.52),
        Color(red: 1.00, green: 0.72, blue: 0.29),
        Color(red: 0.94, green: 0.39, blue: 0.57),
        Color(red: 0.66, green: 0.45, blue: 0.90),
        Color(red: 0.08, green: 0.64, blue: 0.65)
    ]

    static func dBLabel(_ value: Double) -> String {
        value <= -59.9 ? "-∞" : String(format: "%+.1f", value)
    }
}

private enum MixerTab: String, CaseIterable {
    case faders = "FADERS"
    case channel = "CHANNEL"
    case eq = "EQ"
    case gate = "GATE"
    case scenes = "SCENES"
}

struct MixerConsoleView: View {
    @EnvironmentObject private var vm: MixerViewModel
    @State private var tab: MixerTab = .faders
    @State private var showSettings = false

    var body: some View {
        ZStack {
            MX.background.ignoresSafeArea()
            VStack(spacing: 0) {
                HeaderView(vm: vm, showSettings: $showSettings)
                TabBar(tab: $tab)
                Group {
                    switch tab {
                    case .faders:
                        FaderConsole(vm: vm)
                    case .channel:
                        ChannelConsole(vm: vm)
                    case .eq:
                        EQConsole(vm: vm)
                    case .gate:
                        GateConsole(vm: vm)
                    case .scenes:
                        SceneConsole(vm: vm)
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showSettings) {
            SettingsView(vm: vm)
        }
    }
}

// MARK: - Header

private struct HeaderView: View {
    @ObservedObject var vm: MixerViewModel
    @Binding var showSettings: Bool

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: 7) {
                ZStack {
                    RoundedRectangle(cornerRadius: 5)
                        .fill(MX.accent)
                    Image(systemName: "slider.horizontal.3")
                        .font(.system(size: 16, weight: .black))
                        .foregroundStyle(.black)
                }
                .frame(width: 32, height: 32)

                VStack(alignment: .leading, spacing: 1) {
                    HStack(spacing: 5) {
                        Text("MIX DSP")
                            .font(.system(size: 15, weight: .black, design: .rounded))
                            .tracking(1.8)
                        Text("\(vm.channelCount)CH")
                            .font(.system(size: 8, weight: .black))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 5).padding(.vertical, 2)
                            .background(Capsule().fill(MX.accent))
                    }
                    Text("PRO AUDIO DIGITAL CONSOLE")
                        .font(.system(size: 8, weight: .bold))
                        .tracking(1.2)
                        .foregroundStyle(MX.secondary)
                }
            }

            Divider().frame(height: 28).overlay(MX.line)

            HStack(spacing: 6) {
                Circle()
                    .fill(vm.audioEngine.connectionState == .running ? MX.green : MX.red)
                    .frame(width: 8, height: 8)
                    .shadow(color: vm.audioEngine.connectionState == .running ? MX.green : MX.red,
                            radius: 5)
                Text(vm.audioEngine.statusText.uppercased())
                    .font(.system(size: 9, weight: .bold, design: .monospaced))
                    .foregroundStyle(MX.secondary)
            }

            PowerButton(
                isRunning: vm.audioEngine.connectionState == .running,
                isStarting: vm.audioEngine.connectionState == .starting
            ) {
                Task { await vm.toggleAudioEngine() }
            }

            Metric(title: "SR", value: vm.audioEngine.sampleRate > 0
                   ? String(format: "%.0f", vm.audioEngine.sampleRate) : "—")
            Metric(title: "BUF", value: vm.audioEngine.bufferFrames > 0
                   ? "\(vm.audioEngine.bufferFrames)" : "—")
            Metric(title: "LAT", value: vm.audioEngine.ioLatencyMilliseconds > 0
                   ? String(format: "%.1fms", vm.audioEngine.ioLatencyMilliseconds) : "—")
            Metric(title: "IN", value: vm.audioEngine.inputChannelCount > 0
                   ? "\(vm.audioEngine.inputChannelCount)" : "—")
            Text("VU EST.")
                .font(.system(size: 7, weight: .black, design: .monospaced))
                .foregroundStyle(MX.accent)

            Spacer()

            if let scene = vm.activeScene {
                Text("SCENE \(String(format: "%02d", scene))")
                    .font(.system(size: 9, weight: .black, design: .monospaced))
                    .foregroundStyle(MX.accent)
                    .padding(.horizontal, 8).padding(.vertical, 4)
                    .background(Capsule().fill(MX.panel2))
                    .overlay(Capsule().stroke(MX.accent.opacity(0.6)))
            }

            Button { showSettings = true } label: {
                Image(systemName: "gearshape.fill")
                    .font(.system(size: 16))
                    .foregroundStyle(MX.secondary)
                    .frame(width: 34, height: 34)
                    .background(RoundedRectangle(cornerRadius: 6).fill(MX.panel2))
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(MX.line))
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14).padding(.vertical, 8)
        .background(
            LinearGradient(colors: [MX.panel2, MX.background],
                           startPoint: .top, endPoint: .bottom)
        )
        .overlay(alignment: .bottom) {
            Rectangle().fill(MX.line).frame(height: 1)
        }
    }
}

private struct PowerButton: View {
    let isRunning: Bool
    let isStarting: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            ZStack {
                Circle().fill(isRunning ? MX.green.opacity(0.16) : MX.panel)
                Circle().stroke(isRunning ? MX.green : MX.dim, lineWidth: 1.5)
                if isStarting {
                    ProgressView().tint(MX.accent).scaleEffect(0.55)
                } else {
                    Image(systemName: "power")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(isRunning ? MX.green : MX.secondary)
                }
            }
            .frame(width: 36, height: 36)
        }
        .buttonStyle(.plain)
        .disabled(isStarting)
    }
}

private struct Metric: View {
    let title: String
    let value: String

    var body: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title)
                .font(.system(size: 7, weight: .bold))
                .foregroundStyle(MX.dim)
            Text(value)
                .font(.system(size: 10, weight: .bold, design: .monospaced))
                .foregroundStyle(MX.text)
        }
        .frame(minWidth: 38, alignment: .leading)
    }
}

private struct TabBar: View {
    @Binding var tab: MixerTab

    var body: some View {
        HStack(spacing: 4) {
            ForEach(MixerTab.allCases, id: \.self) { item in
                Button {
                    tab = item
                } label: {
                    Text(item.rawValue)
                        .font(.system(size: 10, weight: .black))
                        .tracking(0.7)
                        .foregroundStyle(tab == item ? MX.text : MX.dim)
                        .padding(.horizontal, 14).padding(.vertical, 8)
                        .background(
                            RoundedRectangle(cornerRadius: 6)
                                .fill(tab == item ? MX.panel2 : .clear)
                        )
                        .overlay(alignment: .top) {
                            if tab == item {
                                Rectangle().fill(MX.accent).frame(height: 2)
                            }
                        }
                }
                .buttonStyle(.plain)
            }
            Spacer()
            Text("USB-C ROUTING")
                .font(.system(size: 8, weight: .bold, design: .monospaced))
                .foregroundStyle(MX.dim)
                .padding(.trailing, 12)
        }
        .padding(.horizontal, 10).padding(.vertical, 5)
        .background(MX.background)
        .overlay(alignment: .bottom) {
            Rectangle().fill(MX.line).frame(height: 1)
        }
    }
}

// MARK: - Fader page

private struct FaderConsole: View {
    @ObservedObject var vm: MixerViewModel

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 8) {
                ForEach(Array(vm.mixer.channels.enumerated()), id: \.element.id) { index, channel in
                    ChannelStrip(
                        channel: channel,
                        index: index,
                        selected: vm.selectedChannelId == channel.id,
                        peak: vm.peakLevel(for: index),
                        inputCount: vm.audioEngine.inputChannelCount,
                        onSelect: { vm.selectedChannelId = channel.id },
                        onInputGain: { vm.setInputGain(channelId: channel.id, $0) },
                        onFader: { vm.setFader(channelId: channel.id, $0) },
                        onPan: { vm.setPan(channelId: channel.id, $0) },
                        onMute: { vm.toggleMute(channelId: channel.id) },
                        onSolo: { vm.toggleSolo(channelId: channel.id) },
                        onInput: { vm.setInput(channelId: channel.id, index: $0) }
                    )
                }
                Rectangle().fill(MX.line).frame(width: 1).padding(.vertical, 8)
                MasterStrip(vm: vm)
            }
            .padding(.horizontal, 10).padding(.vertical, 10)
        }
        .background(
            LinearGradient(colors: [MX.background, Color(red: 0.025, green: 0.03, blue: 0.04)],
                           startPoint: .top, endPoint: .bottom)
        )
    }
}

// MARK: - Channel strip

private struct ChannelStrip: View {
    let channel: MixerChannel
    let index: Int
    let selected: Bool
    let peak: Float
    let inputCount: Int
    let onSelect: () -> Void
    let onInputGain: (Double) -> Void
    let onFader: (Double) -> Void
    let onPan: (Double) -> Void
    let onMute: () -> Void
    let onSolo: () -> Void
    let onInput: (Int) -> Void

    private var color: Color { MX.channelColors[index % MX.channelColors.count] }

    private var inputLabel: String {
        if case .interfaceInput(let inputIndex) = channel.input {
            return "IN \(inputIndex + 1)"
        }
        return "NO INPUT"
    }

    var body: some View {
        VStack(spacing: 5) {
            // Scribble strip
            Text("CH \(index + 1)")
                .font(.system(size: 9, weight: .black, design: .monospaced))
                .foregroundStyle(color)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .background(Color.black.opacity(0.8))
                .overlay(alignment: .bottom) {
                    Rectangle().fill(color).frame(height: 2)
                }

            // Input routing selector
            Menu {
                Button("None") { onInput(-1) }
                ForEach(0..<max(inputCount, 1), id: \.self) { inputIndex in
                    Button("Input \(inputIndex + 1)") { onInput(inputIndex) }
                }
            } label: {
                HStack(spacing: 3) {
                    Text(inputLabel)
                        .font(.system(size: 8, weight: .bold, design: .monospaced))
                    Image(systemName: "chevron.down")
                        .font(.system(size: 7, weight: .bold))
                }
                .foregroundStyle(MX.text)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 4)
                .background(RoundedRectangle(cornerRadius: 4).fill(MX.panel))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(MX.line))
            }

            // Trim knob
            TrimKnob(value: channel.inputGainDb, color: color, onChange: onInputGain)

            HStack(alignment: .bottom, spacing: 5) {
                VUMeter(level: peak)
                    .frame(width: 16)
                VerticalFader(value: channel.faderDb, color: color, onChange: onFader)
                    .frame(width: 40)
            }
            .frame(height: 214)

            Text(MX.dBLabel(channel.faderDb) + " dB")
                .font(.system(size: 8, weight: .bold, design: .monospaced))
                .foregroundStyle(MX.text)
                .padding(.vertical, 3)
                .frame(maxWidth: .infinity)
                .background(Color.black.opacity(0.7))

            PanKnob(value: channel.pan, onChange: onPan)

            HStack(spacing: 4) {
                ConsoleButton(title: "M", active: channel.mute, color: MX.red, action: onMute)
                ConsoleButton(title: "S", active: channel.solo, color: MX.accent, action: onSolo)
            }
        }
        .padding(7)
        .frame(width: 96)
        .background(
            LinearGradient(colors: [MX.panel2, MX.panel, Color(red: 0.055, green: 0.063, blue: 0.078)],
                           startPoint: .top, endPoint: .bottom)
        )
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(
            RoundedRectangle(cornerRadius: 8)
                .stroke(selected ? MX.accent : MX.line, lineWidth: selected ? 2 : 1)
        )
        .shadow(color: selected ? MX.accent.opacity(0.25) : .clear, radius: 8)
        .onTapGesture { onSelect() }
    }
}

// MARK: - Master strip

private struct MasterStrip: View {
    @ObservedObject var vm: MixerViewModel

    var body: some View {
        VStack(spacing: 5) {
            Text("MASTER")
                .font(.system(size: 9, weight: .black, design: .monospaced))
                .foregroundStyle(MX.accent)
                .frame(maxWidth: .infinity).padding(.vertical, 5)
                .background(Color.black.opacity(0.8))
                .overlay(alignment: .bottom) {
                    Rectangle().fill(MX.accent).frame(height: 2)
                }

            Text("MAIN BUS LR")
                .font(.system(size: 7, weight: .bold, design: .monospaced))
                .foregroundStyle(MX.secondary)

            HStack(alignment: .bottom, spacing: 5) {
                VUMeter(level: vm.masterPeakLeft)
                    .frame(width: 16)
                VUMeter(level: vm.masterPeakRight)
                    .frame(width: 16)
                VerticalFader(value: vm.masterGainDb, color: MX.accent) {
                    vm.setMasterGain($0)
                }
                .frame(width: 40)
            }
            .frame(height: 214)

            Text(MX.dBLabel(vm.masterGainDb) + " dB")
                .font(.system(size: 8, weight: .bold, design: .monospaced))
                .foregroundStyle(MX.text)
                .padding(.vertical, 3).frame(maxWidth: .infinity)
                .background(Color.black.opacity(0.7))

            Text("L   /   R")
                .font(.system(size: 8, weight: .bold, design: .monospaced))
                .foregroundStyle(MX.secondary)
                .frame(height: 22)

            ConsoleButton(title: "MUTE", active: vm.masterMuted, color: MX.red) {
                vm.toggleMasterMute()
            }
        }
        .padding(7)
        .frame(width: 118)
        .background(LinearGradient(colors: [MX.panel2, MX.panel],
                                   startPoint: .top, endPoint: .bottom))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(MX.accent.opacity(0.65)))
    }
}

// MARK: - Strip widgets

private struct TrimKnob: View {
    let value: Double
    let color: Color
    let onChange: (Double) -> Void
    @State private var startValue = 0.0

    var body: some View {
        ZStack {
            Circle()
                .fill(Color.black.opacity(0.7))
                .frame(width: 52, height: 52)
            Circle()
                .trim(from: 0.08, to: 0.92)
                .stroke(MX.line, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(90))
                .frame(width: 52, height: 52)
            Circle()
                .trim(from: 0.08, to: 0.08 + 0.84 * normalizedValue)
                .stroke(color, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(90))
                .frame(width: 52, height: 52)
            Circle()
                .fill(LinearGradient(colors: [MX.raised, MX.panel],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 38, height: 38)
                .overlay(Circle().stroke(MX.line))
            RoundedRectangle(cornerRadius: 1)
                .fill(color)
                .frame(width: 3, height: 10)
                .offset(y: -12)
                .rotationEffect(.degrees(-135 + normalizedValue * 270))
        }
        .gesture(
            DragGesture(minimumDistance: 1)
                .onChanged { drag in
                    let next = max(-60, min(12, startValue - drag.translation.height / 3))
                    onChange(next)
                }
                .onEnded { _ in startValue = value }
        )
        .onAppear { startValue = value }
        .onChange(of: value) { _, next in startValue = next }
    }

    private var normalizedValue: Double {
        (max(-60, min(12, value)) + 60) / 72
    }
}

private struct PanKnob: View {
    let value: Double
    let onChange: (Double) -> Void
    @State private var startValue = 0.0

    private var angle: Double { value * 70 }

    var body: some View {
        VStack(spacing: 1) {
            ZStack {
                Circle()
                    .fill(Color.black.opacity(0.7))
                    .frame(width: 40, height: 40)
                Circle()
                    .stroke(MX.line, lineWidth: 3)
                    .frame(width: 40, height: 40)
                Rectangle().fill(MX.line).frame(width: 1, height: 8).offset(y: -14)
                Rectangle().fill(MX.blue).frame(width: 1, height: 8).offset(y: 14)
                Circle()
                    .fill(LinearGradient(colors: [MX.raised, MX.panel],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
                    .frame(width: 28, height: 28)
                    .overlay(Circle().stroke(MX.secondary.opacity(0.4)))
                RoundedRectangle(cornerRadius: 1)
                    .fill(MX.accent)
                    .frame(width: 2, height: 9)
                    .offset(y: -9)
                    .rotationEffect(.degrees(angle))
            }
            .gesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { drag in
                        let next = max(-1, min(1, startValue - drag.translation.width / 80))
                        onChange(next)
                    }
                    .onEnded { _ in startValue = value }
            )
            .onAppear { startValue = value }
            .onChange(of: value) { _, next in startValue = next }

            Text(value == 0 ? "C" : value < 0 ? "L\(Int(abs(value) * 100))" : "R\(Int(value * 100))")
                .font(.system(size: 7, weight: .bold, design: .monospaced))
                .foregroundStyle(MX.secondary)
        }
    }
}

private struct VerticalFader: View {
    let value: Double
    let color: Color
    let onChange: (Double) -> Void

    private static let scaleMarks: [(Double, Bool)] = [
        (12, true), (6, false), (0, true), (-6, false), (-12, false),
        (-24, false), (-36, false), (-48, false), (-60, true)
    ]

    private static var normalized: (Double) -> Double { { (max(-60, min(12, $0)) + 60) / 72 } }

    var body: some View {
        GeometryReader { geometry in
            let height = geometry.size.height
            let norm = Self.normalized(value)
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 5)
                    .fill(Color.black)
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(MX.line))

                // dB scale ticks
                ForEach(Self.scaleMarks, id: \.0) { mark in
                    let markNorm = Self.normalized(mark.0)
                    HStack(spacing: 2) {
                        Rectangle()
                            .fill(mark.1 ? MX.secondary : MX.dim)
                            .frame(width: mark.1 ? 8 : 5, height: 1)
                        if mark.1 {
                            Text(mark.0 >= 0 ? "+\(Int(mark.0))" : "\(Int(mark.0))")
                                .font(.system(size: 6, weight: .bold, design: .monospaced))
                                .foregroundStyle(MX.dim)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .position(x: geometry.size.width - 4,
                              y: height - 3 - (height - 12) * markNorm)
                }

                Rectangle()
                    .fill(color.opacity(0.6))
                    .frame(width: 4, height: max(0, height * norm))

                RoundedRectangle(cornerRadius: 3)
                    .fill(LinearGradient(colors: [MX.raised, MX.panel, MX.raised],
                                         startPoint: .top, endPoint: .bottom))
                    .frame(width: 40, height: 24)
                    .overlay(
                        RoundedRectangle(cornerRadius: 3)
                            .stroke(MX.secondary.opacity(0.45))
                    )
                    .overlay {
                        Rectangle()
                            .fill(Color.white.opacity(0.85))
                            .frame(width: 34, height: 2)
                    }
                    .position(x: geometry.size.width / 2,
                              y: max(12, height - 12 - (height - 24) * norm))
            }
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { drag in
                        let next = 1 - (drag.location.y / height)
                        onChange(-60 + max(0, min(1, next)) * 72)
                    }
            )
            .onTapGesture(count: 2) { onChange(0) }
        }
    }
}

private struct VUMeter: View {
    let level: Float
    @State private var hold: Float = 0

    var body: some View {
        GeometryReader { geometry in
            let height = geometry.size.height
            let levelNorm = CGFloat(min(1, max(0, level)))
            let holdNorm = CGFloat(min(1, max(0, hold)))
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 3).fill(Color.black)
                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(MX.line))

                RoundedRectangle(cornerRadius: 2)
                    .fill(
                        LinearGradient(colors: [MX.green, MX.green, MX.accent, MX.red],
                                       startPoint: .bottom, endPoint: .top)
                    )
                    .frame(height: max(0, height * levelNorm))
                    .opacity(level > 0 ? 1 : 0.15)

                // Peak-hold indicator
                Rectangle()
                    .fill(MX.text)
                    .frame(height: 1)
                    .offset(y: -height * holdNorm + 1)

                VStack(spacing: 3) {
                    ForEach(0..<19, id: \.self) { _ in
                        Rectangle().fill(Color.black.opacity(0.72)).frame(height: 1)
                    }
                }
            }
            .onChange(of: level) { _, next in
                hold = max(hold * 0.965, next)
            }
        }
    }
}

private struct ConsoleButton: View {
    let title: String
    let active: Bool
    let color: Color
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 8, weight: .black))
                .foregroundStyle(active ? .black : MX.secondary)
                .frame(maxWidth: .infinity, minHeight: 24)
                .background(RoundedRectangle(cornerRadius: 4).fill(active ? color : MX.panel))
                .overlay(RoundedRectangle(cornerRadius: 4).stroke(active ? color : MX.line))
        }
        .buttonStyle(.plain)
    }
}

// MARK: - Channel page

private struct ChannelConsole: View {
    @ObservedObject var vm: MixerViewModel

    var body: some View {
        VStack(spacing: 12) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(Array(vm.mixer.channels.enumerated()), id: \.element.id) { index, channel in
                        Button {
                            vm.selectedChannelId = channel.id
                        } label: {
                            Text("CH \(index + 1)")
                                .font(.system(size: 11, weight: .black))
                                .foregroundStyle(vm.selectedChannelId == channel.id ? .black : MX.secondary)
                                .padding(.horizontal, 18).padding(.vertical, 10)
                                .background(
                                    RoundedRectangle(cornerRadius: 6)
                                        .fill(vm.selectedChannelId == channel.id
                                              ? MX.channelColors[index]
                                              : MX.panel2)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal)
            }

            if let channel = vm.selectedChannel {
                ScrollView {
                    VStack(spacing: 16) {
                        Text(channel.name)
                            .font(.system(size: 22, weight: .bold))
                            .foregroundStyle(MX.text)

                        Picker("INPUT ROUTING", selection: Binding(
                            get: {
                                if case .interfaceInput(let inputIndex) = channel.input {
                                    return inputIndex
                                }
                                return -1
                            },
                            set: { vm.setInput(channelId: channel.id, index: $0) }
                        )) {
                            Text("None").tag(-1)
                            ForEach(0..<max(vm.audioEngine.inputChannelCount, 1), id: \.self) {
                                Text("Input \($0 + 1)").tag($0)
                            }
                        }
                        .pickerStyle(.segmented)
                        .frame(maxWidth: 560)

                        ParameterRow(title: "INPUT TRIM", value: channel.inputGainDb,
                                     range: -60...24) {
                            vm.setInputGain(channelId: channel.id, $0)
                        }
                        ParameterRow(title: "POST FADER", value: channel.faderDb,
                                     range: -60...12) {
                            vm.setFader(channelId: channel.id, $0)
                        }
                        ParameterRow(title: "PAN", value: channel.pan,
                                     range: -1...1) { vm.setPan(channelId: channel.id, $0) }

                        HStack(spacing: 10) {
                            ConsoleButton(title: "MUTE", active: channel.mute, color: MX.red,
                                          action: { vm.toggleMute(channelId: channel.id) })
                            ConsoleButton(title: "SOLO", active: channel.solo, color: MX.accent,
                                          action: { vm.toggleSolo(channelId: channel.id) })
                            ConsoleButton(title: channel.eq.enabled ? "EQ IN" : "EQ OUT",
                                          active: channel.eq.enabled, color: MX.green,
                                          action: { vm.toggleEQEnabled() })
                        }
                        .frame(maxWidth: 560)

                        HStack(spacing: 16) {
                            ForEach(Array(channel.eq.bands.enumerated()), id: \.offset) { bandIndex, band in
                                VStack(spacing: 2) {
                                    Text(["LF", "LM", "HM", "HF"][bandIndex])
                                        .font(.system(size: 10, weight: .black))
                                        .foregroundStyle(MX.channelColors[bandIndex])
                                    Text(String(format: "%+.0f dB", band.gainDb))
                                        .font(.system(size: 9, weight: .bold, design: .monospaced))
                                        .foregroundStyle(MX.text)
                                    Text(band.freqHz >= 1000
                                         ? String(format: "%.1fk", band.freqHz / 1000)
                                         : "\(Int(band.freqHz))")
                                        .font(.system(size: 8, design: .monospaced))
                                        .foregroundStyle(MX.secondary)
                                }
                            }
                        }
                        .padding(10)
                        .frame(maxWidth: 560)
                        .background(RoundedRectangle(cornerRadius: 8).fill(MX.panel))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(MX.line))
                    }
                    .padding()
                }
            }
        }
        .padding(.top, 12)
        .background(MX.background)
    }
}

private struct ParameterRow: View {
    let title: String
    let value: Double
    let range: ClosedRange<Double>
    let onChange: (Double) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(title)
                    .font(.system(size: 10, weight: .black))
                    .foregroundStyle(MX.secondary)
                Spacer()
                Text(String(format: "%.1f", value))
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .foregroundStyle(MX.accent)
            }
            Slider(value: Binding(
                get: { value },
                set: { onChange($0) }
            ), in: range)
            .tint(MX.accent)
        }
        .frame(maxWidth: 560)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 8).fill(MX.panel))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(MX.line))
    }
}

// MARK: - EQ page

private enum EQResponse {
    /// Approximate combined magnitude response (dB) of the 4-band EQ at a
    /// given frequency, used only to draw the console curve display.
    static func decibels(bands: [EQBand], enabled: Bool, frequencyHz: Double) -> Double {
        guard enabled, !bands.isEmpty else { return 0 }
        var total = 0.0
        for (index, band) in bands.enumerated() {
            let gain = Double(band.gainDb)
            if gain == 0 { continue }
            let corner = Double(max(20, band.freqHz))
            let frequency = max(20.0, frequencyHz)
            switch index {
            case 0:  // low shelf
                total += gain / (1.0 + pow(frequency / corner, 2))
            case bands.count - 1 where bands.count == 4:  // high shelf
                total += gain / (1.0 + pow(corner / frequency, 2))
            default:  // peaking band
                let width = 1.0 / Double(max(0.1, band.q))
                let octaves = log2(frequency / corner)
                total += gain * exp(-(octaves * octaves) / (2 * width * width))
            }
        }
        return min(15, max(-15, total))
    }
}

private struct EQConsole: View {
    @ObservedObject var vm: MixerViewModel

    var body: some View {
        if let channel = vm.selectedChannel {
            ScrollView(.vertical, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 14) {
                    EQCurveView(bands: channel.eq.bands, enabled: channel.eq.enabled)

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 10) {
                            ForEach(Array(channel.eq.bands.enumerated()), id: \.offset) { index, band in
                                EQBandCard(
                                    index: index,
                                    band: band,
                                    enabled: channel.eq.enabled,
                                    onGain: { vm.setEQBand(band: index, gainDb: Float($0)) },
                                    onFreq: { vm.setEQFreq(band: index, freqHz: $0) },
                                    onQ: { vm.setEQQ(band: index, q: Float($0)) }
                                )
                            }
                        }
                        .padding(.horizontal)
                    }
                }
                .padding(.vertical)
                .overlay(alignment: .topTrailing) {
                    Button {
                        vm.toggleEQEnabled()
                    } label: {
                        Text(channel.eq.enabled ? "EQ ON" : "EQ BYPASS")
                            .font(.system(size: 9, weight: .black))
                            .foregroundStyle(channel.eq.enabled ? MX.green : MX.red)
                            .padding(.horizontal, 12).padding(.vertical, 8)
                            .background(Capsule().fill(MX.panel2))
                            .overlay(Capsule().stroke(channel.eq.enabled ? MX.green : MX.red))
                    }
                    .buttonStyle(.plain)
                    .padding()
                }
            }
        } else {
            Text("Select a channel")
                .foregroundStyle(MX.secondary)
        }
    }
}

private struct EQCurveView: View {
    let bands: [EQBand]
    let enabled: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("COMBINED RESPONSE")
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(MX.secondary)
            GeometryReader { geometry in
                let width = geometry.size.width
                let height = geometry.size.height
                let mid = height / 2

                ZStack {
                    RoundedRectangle(cornerRadius: 8)
                        .fill(Color.black.opacity(0.55))
                        .overlay(RoundedRectangle(cornerRadius: 8).stroke(MX.line))

                    // Grid lines
                    ForEach([100.0, 1_000.0, 10_000.0], id: \.self) { gridHz in
                        Rectangle()
                            .fill(MX.dim.opacity(0.35))
                            .frame(width: 1)
                            .position(x: width * xPosition(frequencyHz: gridHz), y: mid)
                    }
                    Rectangle()
                        .fill(MX.dim.opacity(0.5))
                        .frame(height: 1)
                        .position(x: width / 2, y: mid)

                    // Curve
                    Path { path in
                        guard width > 2 else { return }
                        path.move(to: CGPoint(x: 0, y: mid))
                        for step in 1...Int(width / 2) {
                            let x = CGFloat(step) * 2
                            let fraction = Double(x / width)
                            let frequencyHz = 20.0 * pow(1000.0, fraction)
                            let decibels = EQResponse.decibels(bands: bands,
                                                               enabled: enabled,
                                                               frequencyHz: frequencyHz)
                            let y = mid - height / 2 * CGFloat(decibels / 15)
                            path.addLine(to: CGPoint(x: x, y: y))
                        }
                    }
                    .stroke(MX.accent, style: StrokeStyle(lineWidth: 2, lineCap: .round))

                    // Corner frequency markers
                    ForEach(Array(bands.enumerated()), id: \.offset) { index, band in
                        Circle()
                            .fill(MX.channelColors[index])
                            .frame(width: 6, height: 6)
                            .position(x: width * xPosition(frequencyHz: Double(band.freqHz)),
                                       y: mid - height / 2 * CGFloat(Double(band.gainDb) / 15))
                    }
                }
            }
            .frame(height: 150)

            HStack {
                ForEach(["20", "100", "1k", "10k", "20k"], id: \.self) { label in
                    Text(label)
                        .font(.system(size: 7, weight: .bold, design: .monospaced))
                        .foregroundStyle(MX.dim)
                    Spacer()
                }
                Text("+15 dB")
                    .font(.system(size: 7, weight: .bold))
                    .foregroundStyle(MX.dim)
            }
        }
        .padding(14)
        .frame(maxWidth: .infinity)
        .background(RoundedRectangle(cornerRadius: 10).fill(MX.panel))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(MX.line))
    }

    private func xPosition(frequencyHz: Double) -> CGFloat {
        let clamped = min(20_000.0, max(20.0, frequencyHz))
        return CGFloat(log2(clamped / 20.0) / log2(1_000.0))
    }
}

private struct EQBandCard: View {
    let index: Int
    let band: EQBand
    let enabled: Bool
    let onGain: (Double) -> Void
    let onFreq: (Float) -> Void
    let onQ: (Double) -> Void

    private let labels = ["LF", "LM", "HM", "HF"]
    private let names = ["LOW SHELF", "LOW MID", "HIGH MID", "HIGH SHELF"]

    var body: some View {
        VStack(spacing: 14) {
            Text(labels[index])
                .font(.system(size: 24, weight: .black, design: .rounded))
                .foregroundStyle(MX.channelColors[index])
            Text(names[index])
                .font(.system(size: 8, weight: .bold))
                .foregroundStyle(MX.secondary)

            ParameterRow(title: "GAIN", value: Double(band.gainDb),
                         range: -15...15) { onGain($0) }

            LogFrequencyRow(frequencyHz: band.freqHz, onChange: onFreq)

            ParameterRow(title: "Q", value: Double(band.q),
                         range: 0.1...10) { onQ($0) }
        }
        .opacity(enabled ? 1 : 0.45)
        .padding(14)
        .frame(width: 230)
        .background(RoundedRectangle(cornerRadius: 10).fill(MX.panel))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(MX.line))
    }
}

private struct LogFrequencyRow: View {
    let frequencyHz: Float
    let onChange: (Float) -> Void

    private var normalized: Double {
        log2(max(20, Double(frequencyHz)) / 20.0) / log2(1_000.0)
    }

    private var label: String {
        let frequency = max(20, frequencyHz)
        if frequency >= 1_000 {
            return String(format: "%.1f kHz", frequency / 1_000)
        }
        return "\(Int(frequency)) Hz"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text("FREQ")
                    .font(.system(size: 10, weight: .black))
                    .foregroundStyle(MX.secondary)
                Spacer()
                Text(label)
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .foregroundStyle(MX.accent)
            }
            Slider(value: Binding(
                get: { normalized },
                set: { onChange(Float(20.0 * pow(1_000.0, $0))) }
            ), in: 0...1)
            .tint(MX.accent)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 8).fill(MX.panel2))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(MX.line))
    }
}

// MARK: - Gate page

private struct GateConsole: View {
    @ObservedObject var vm: MixerViewModel

    var body: some View {
        if let channel = vm.selectedChannel {
            let gate = channel.gate
            ScrollView {
                VStack(spacing: 16) {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(channel.name)
                                .font(.system(size: 18, weight: .bold))
                                .foregroundStyle(MX.text)
                            Text("EXPANSION / NOISE GATE")
                                .font(.system(size: 8, weight: .black))
                                .tracking(1.5)
                                .foregroundStyle(MX.secondary)
                        }
                        Spacer()
                        ConsoleButton(
                            title: gate.enabled ? "GATE ON" : "GATE OFF",
                            active: gate.enabled,
                            color: MX.green
                        ) {
                            var updated = gate
                            updated.enabled.toggle()
                            vm.setGate(updated)
                        }
                        .frame(width: 110)
                    }

                    GateParameterRow(title: "THRESHOLD", value: gate.thresholdDb,
                                     range: -80...0, unit: "dB") {
                        var updated = gate
                        updated.thresholdDb = $0
                        vm.setGate(updated)
                    }
                    GateParameterRow(title: "ATTACK", value: gate.attackMilliseconds,
                                     range: 0.1...100, unit: "ms") {
                        var updated = gate
                        updated.attackMilliseconds = $0
                        vm.setGate(updated)
                    }
                    GateParameterRow(title: "RELEASE", value: gate.releaseMilliseconds,
                                     range: 10...3000, unit: "ms") {
                        var updated = gate
                        updated.releaseMilliseconds = $0
                        vm.setGate(updated)
                    }
                    GateParameterRow(title: "RANGE", value: gate.rangeDb,
                                     range: -80...0, unit: "dB") {
                        var updated = gate
                        updated.rangeDb = $0
                        vm.setGate(updated)
                    }
                }
                .padding(18)
                .frame(maxWidth: 620)
            }
            .frame(maxWidth: .infinity)
            .background(MX.background)
        } else {
            Text("Select a channel")
                .foregroundStyle(MX.secondary)
        }
    }
}

private struct GateParameterRow: View {
    let title: String
    let value: Double
    let range: ClosedRange<Double>
    let unit: String
    let onChange: (Double) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack {
                Text(title)
                    .font(.system(size: 10, weight: .black))
                    .foregroundStyle(MX.secondary)
                Spacer()
                Text(String(format: "%.1f %@", value, unit))
                    .font(.system(size: 12, weight: .bold, design: .monospaced))
                    .foregroundStyle(MX.accent)
            }
            Slider(value: Binding(
                get: { value },
                set: { onChange($0) }
            ), in: range)
            .tint(MX.accent)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 8).fill(MX.panel))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(MX.line))
    }
}

// MARK: - Scene page

private struct SceneConsole: View {
    @ObservedObject var vm: MixerViewModel

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("SCENE MEMORY")
                    .font(.system(size: 12, weight: .black))
                    .tracking(2)
                    .foregroundStyle(MX.secondary)
                Spacer()
                Text("TAP CARD TO RECALL • STORE SAVES THE CURRENT CONSOLE")
                    .font(.system(size: 8, weight: .bold, design: .monospaced))
                    .foregroundStyle(MX.dim)
            }

            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4),
                      spacing: 12) {
                ForEach(1...8, id: \.self) { slot in
                    let filled = vm.sceneFilled(slot)
                    let isActive = vm.activeScene == slot

                    VStack(spacing: 8) {
                        Button {
                            vm.recallScene(slot)
                        } label: {
                            VStack(spacing: 3) {
                                Text(String(format: "%02d", slot))
                                    .font(.system(size: 26, weight: .black, design: .monospaced))
                                    .foregroundStyle(isActive ? .black : filled ? MX.text : MX.dim)
                                Text(filled ? "SCENE" : "EMPTY")
                                    .font(.system(size: 8, weight: .bold))
                                    .foregroundStyle(isActive ? .black.opacity(0.7) : MX.dim)
                            }
                            .frame(maxWidth: .infinity, minHeight: 84)
                            .background(
                                RoundedRectangle(cornerRadius: 8)
                                    .fill(isActive ? MX.accent : MX.panel2)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 8)
                                    .stroke(isActive ? MX.accent : (filled ? MX.green.opacity(0.6) : MX.line))
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(!filled)

                        Button {
                            vm.storeScene(slot)
                        } label: {
                            Text("STORE")
                                .font(.system(size: 8, weight: .black))
                                .foregroundStyle(.black)
                                .frame(maxWidth: .infinity, minHeight: 24)
                                .background(RoundedRectangle(cornerRadius: 4).fill(MX.raised))
                                .overlay(RoundedRectangle(cornerRadius: 4).stroke(MX.line))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            Spacer()
        }
        .padding(16)
        .background(MX.background)
    }
}

// MARK: - Settings sheet

private struct SettingsView: View {
    @ObservedObject var vm: MixerViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var crashLog = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            HStack {
                Text("SYSTEM")
                    .font(.system(size: 16, weight: .black, design: .rounded))
                    .foregroundStyle(MX.text)
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(MX.secondary)
                }
                .buttonStyle(.plain)
            }

            VStack(alignment: .leading, spacing: 10) {
                Text("SESSION")
                    .font(.system(size: 9, weight: .black))
                    .foregroundStyle(MX.secondary)
                HStack(spacing: 22) {
                    Metric(title: "SR", value: vm.audioEngine.sampleRate > 0
                           ? String(format: "%.0f", vm.audioEngine.sampleRate) : "—")
                    Metric(title: "BUF", value: vm.audioEngine.bufferFrames > 0
                           ? "\(vm.audioEngine.bufferFrames)" : "—")
                    Metric(title: "LAT", value: vm.audioEngine.ioLatencyMilliseconds > 0
                           ? String(format: "%.1fms", vm.audioEngine.ioLatencyMilliseconds) : "—")
                    Metric(title: "IN", value: vm.audioEngine.inputChannelCount > 0
                           ? "\(vm.audioEngine.inputChannelCount)" : "—")
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(MX.panel))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(MX.line))

            VStack(alignment: .leading, spacing: 10) {
                Text("I/O BUFFER (FRAMES)")
                    .font(.system(size: 9, weight: .black))
                    .foregroundStyle(MX.secondary)
                HStack(spacing: 6) {
                    ForEach(AudioEngineController.supportedBufferFrames, id: \.self) { frames in
                        Button {
                            Task { await vm.setBufferFrames(frames) }
                        } label: {
                            Text("\(frames)")
                                .font(.system(size: 11, weight: .black, design: .monospaced))
                                .foregroundStyle(
                                    vm.audioEngine.preferredBufferFrames == frames ? .black : MX.secondary)
                                .padding(.horizontal, 14).padding(.vertical, 8)
                                .background(
                                    RoundedRectangle(cornerRadius: 6)
                                        .fill(vm.audioEngine.preferredBufferFrames == frames
                                              ? MX.accent : MX.panel)
                                )
                                .overlay(RoundedRectangle(cornerRadius: 6).stroke(MX.line))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(MX.panel))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(MX.line))

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("DIAGNOSTIC LOG")
                        .font(.system(size: 9, weight: .black))
                        .foregroundStyle(MX.secondary)
                    Spacer()
                    ShareLink(item: CrashReporter.fileURL) {
                        Label("Share", systemImage: "square.and.arrow.up")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(MX.accent)
                    }
                    Button {
                        crashLog = CrashReporter.contents()
                    } label: {
                        Image(systemName: "arrow.clockwise")
                            .font(.system(size: 11, weight: .bold))
                            .foregroundStyle(MX.secondary)
                    }
                    .buttonStyle(.plain)
                }
                ScrollView {
                    Text(crashLog.isEmpty ? CrashReporter.contents() : crashLog)
                        .font(.system(size: 9, design: .monospaced))
                        .foregroundStyle(MX.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: 160)
                .padding(8)
                .background(RoundedRectangle(cornerRadius: 8).fill(Color.black.opacity(0.5)))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(MX.line))
            }
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: 10).fill(MX.panel))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(MX.line))

            Spacer()
        }
        .padding(20)
        .background(MX.background.ignoresSafeArea())
        .preferredColorScheme(.dark)
        .onAppear { crashLog = CrashReporter.contents() }
    }
}
