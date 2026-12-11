import SwiftUI
import MixerCore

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
}

private enum MixerTab: String, CaseIterable {
    case faders = "FAD"
    case channel = "CH"
    case eq = "EQ"
    case scenes = "SCENE"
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
                    case .scenes:
                        SceneConsole()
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
                        Text("6CH")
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

            Spacer()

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
            Text("USB / INPUT")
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

private struct FaderConsole: View {
    @ObservedObject var vm: MixerViewModel

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(vm.mixer.channels.enumerated()), id: \.element.id) { index, channel in
                    ChannelStrip(
                        channel: channel,
                        index: index,
                        selected: vm.selectedChannelId == channel.id,
                        peak: vm.peakLevel(for: index),
                        vm: vm
                    )
                }
                MasterStrip(vm: vm)
            }
            .padding(.horizontal, 10).padding(.vertical, 8)
        }
        .background(
            LinearGradient(colors: [MX.background, Color(red: 0.025, green: 0.03, blue: 0.04)],
                           startPoint: .top, endPoint: .bottom)
        )
    }
}

private struct ChannelStrip: View {
    let channel: MixerChannel
    let index: Int
    let selected: Bool
    let peak: Float
    @ObservedObject var vm: MixerViewModel

    private var color: Color { MX.channelColors[index % MX.channelColors.count] }

    var body: some View {
        VStack(spacing: 5) {
            Text("CH \(index + 1)")
                .font(.system(size: 9, weight: .black, design: .monospaced))
                .foregroundStyle(color)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 5)
                .background(Color.black.opacity(0.8))
                .overlay(alignment: .bottom) {
                    Rectangle().fill(color).frame(height: 2)
                }

            GainKnob(value: channel.gainDb, color: color) {
                vm.selectedChannelId = channel.id
                vm.setGain($0)
            }

            HStack(alignment: .bottom, spacing: 5) {
                VUMeter(level: peak)
                    .frame(width: 18)
                VerticalFader(value: channel.gainDb, color: color) {
                    vm.selectedChannelId = channel.id
                    vm.setGain($0)
                }
                .frame(width: 38)
            }
            .frame(height: 210)

            Text(channel.gainDb <= -59.9 ? "-∞ dB" : String(format: "%+.1f dB", channel.gainDb))
                .font(.system(size: 8, weight: .bold, design: .monospaced))
                .foregroundStyle(MX.text)
                .padding(.vertical, 3)
                .frame(maxWidth: .infinity)
                .background(Color.black.opacity(0.7))

            PanControl(value: channel.pan) {
                vm.selectedChannelId = channel.id
                vm.setPan($0)
            }

            HStack(spacing: 4) {
                ConsoleButton(title: "M", active: channel.mute, color: MX.red) {
                    vm.selectedChannelId = channel.id
                    vm.toggleMute()
                }
                ConsoleButton(title: "S", active: channel.solo, color: MX.accent) {
                    vm.selectedChannelId = channel.id
                    vm.toggleSolo()
                }
            }
        }
        .padding(7)
        .frame(width: 92)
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
        .onTapGesture { vm.selectedChannelId = channel.id }
    }
}

private struct MasterStrip: View {
    @ObservedObject var vm: MixerViewModel

    var body: some View {
        VStack(spacing: 6) {
            Text("MASTER")
                .font(.system(size: 9, weight: .black, design: .monospaced))
                .foregroundStyle(MX.accent)
                .frame(maxWidth: .infinity).padding(.vertical, 5)
                .background(Color.black.opacity(0.8))
                .overlay(alignment: .bottom) {
                    Rectangle().fill(MX.accent).frame(height: 2)
                }

            HStack(alignment: .bottom, spacing: 6) {
                VUMeter(level: vm.peakLevel(for: 0))
                    .frame(width: 18)
                VUMeter(level: vm.peakLevel(for: 1))
                    .frame(width: 18)
                VerticalFader(value: vm.masterGainDb, color: MX.accent) {
                    vm.setMasterGain($0)
                }
                .frame(width: 38)
            }
            .frame(height: 210)

            Text(String(format: "%+.1f dB", vm.masterGainDb))
                .font(.system(size: 8, weight: .bold, design: .monospaced))
                .foregroundStyle(MX.text)
                .padding(.vertical, 3).frame(maxWidth: .infinity)
                .background(Color.black.opacity(0.7))

            Text("L / R")
                .font(.system(size: 8, weight: .bold, design: .monospaced))
                .foregroundStyle(MX.secondary)
                .frame(height: 28)

            ConsoleButton(title: "MUTE", active: vm.masterMuted, color: MX.red) {
                vm.toggleMasterMute()
            }
        }
        .padding(7)
        .frame(width: 112)
        .background(LinearGradient(colors: [MX.panel2, MX.panel],
                                   startPoint: .top, endPoint: .bottom))
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(MX.accent.opacity(0.65)))
    }
}

private struct GainKnob: View {
    let value: Double
    let color: Color
    let onChange: (Double) -> Void
    @State private var startValue = 0.0

    var body: some View {
        ZStack {
            Circle()
                .fill(Color.black.opacity(0.7))
                .frame(width: 54, height: 54)
            Circle()
                .trim(from: 0.08, to: 0.92)
                .stroke(MX.line, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(90))
                .frame(width: 54, height: 54)
            Circle()
                .trim(from: 0.08, to: 0.08 + 0.84 * normalizedValue)
                .stroke(color, style: StrokeStyle(lineWidth: 4, lineCap: .round))
                .rotationEffect(.degrees(90))
                .frame(width: 54, height: 54)
            Circle()
                .fill(LinearGradient(colors: [MX.raised, MX.panel],
                                     startPoint: .topLeading, endPoint: .bottomTrailing))
                .frame(width: 40, height: 40)
                .overlay(Circle().stroke(MX.line))
            RoundedRectangle(cornerRadius: 1)
                .fill(color)
                .frame(width: 3, height: 11)
                .offset(y: -13)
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

private struct VerticalFader: View {
    let value: Double
    let color: Color
    let onChange: (Double) -> Void

    var body: some View {
        GeometryReader { geometry in
            let height = geometry.size.height
            let normalized = CGFloat((max(-60, min(12, value)) + 60) / 72)
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 5)
                    .fill(Color.black)
                    .overlay(RoundedRectangle(cornerRadius: 5).stroke(MX.line))
                Rectangle()
                    .fill(color.opacity(0.65))
                    .frame(width: 4, height: max(0, height * normalized))
                    .overlay(alignment: .top) {
                        Rectangle().fill(MX.accent).frame(width: 14, height: 1)
                            .offset(y: height * (1 - CGFloat((0 + 60) / 72)))
                    }
                RoundedRectangle(cornerRadius: 3)
                    .fill(LinearGradient(colors: [MX.raised, MX.panel, MX.raised],
                                         startPoint: .top, endPoint: .bottom))
                    .frame(width: 38, height: 26)
                    .position(x: geometry.size.width / 2,
                              y: max(13, height - 13 - (height - 26) * normalized))
                    .overlay(
                        RoundedRectangle(cornerRadius: 3)
                            .stroke(MX.secondary.opacity(0.45))
                    )
                    .overlay {
                        Rectangle()
                            .fill(MX.text)
                            .frame(width: 36, height: 2)
                            .position(x: geometry.size.width / 2,
                                      y: max(13, height - 13 - (height - 26) * normalized))
                    }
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

    var body: some View {
        GeometryReader { geometry in
            ZStack(alignment: .bottom) {
                RoundedRectangle(cornerRadius: 3).fill(Color.black)
                    .overlay(RoundedRectangle(cornerRadius: 3).stroke(MX.line))
                RoundedRectangle(cornerRadius: 2)
                    .fill(
                        LinearGradient(colors: [MX.green, MX.green, MX.accent, MX.red],
                                       startPoint: .bottom, endPoint: .top)
                    )
                    .frame(height: geometry.size.height * CGFloat(min(1, max(0, level))))
                    .shadow(color: MX.green.opacity(0.45), radius: 4)
                VStack(spacing: 3) {
                    ForEach(0..<19, id: \.self) { _ in
                        Rectangle().fill(Color.black.opacity(0.72)).frame(height: 1)
                    }
                }
            }
        }
    }
}

private struct PanControl: View {
    let value: Double
    let onChange: (Double) -> Void

    var body: some View {
        VStack(spacing: 1) {
            ZStack {
                RoundedRectangle(cornerRadius: 8)
                    .fill(LinearGradient(colors: [MX.blue.opacity(0.55), MX.panel, MX.red.opacity(0.55)],
                                         startPoint: .leading, endPoint: .trailing))
                    .frame(height: 16)
                    .overlay(RoundedRectangle(cornerRadius: 8).stroke(MX.line))
                Rectangle().fill(MX.text.opacity(0.5)).frame(width: 1, height: 12)
                RoundedRectangle(cornerRadius: 2)
                    .fill(MX.raised)
                    .frame(width: 10, height: 14)
                    .offset(x: CGFloat(value) * 25)
                    .overlay(RoundedRectangle(cornerRadius: 2).stroke(MX.accent))
            }
            .gesture(
                DragGesture(minimumDistance: 1)
                    .onChanged { drag in
                        onChange(max(-1, min(1, Double(drag.location.x / 68) * 2 - 1)))
                    }
            )
            Text(value == 0 ? "C" : value < 0 ? "L\(Int(abs(value) * 100))" : "R\(Int(value * 100))")
                .font(.system(size: 7, weight: .bold, design: .monospaced))
                .foregroundStyle(MX.secondary)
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

                        Picker("INPUT", selection: Binding(
                            get: {
                                if case .interfaceInput(let inputIndex) = channel.input {
                                    return inputIndex
                                }
                                return -1
                            },
                            set: { vm.setInput($0) }
                        )) {
                            Text("None").tag(-1)
                            ForEach(0..<max(vm.audioEngine.inputChannelCount, 1), id: \.self) {
                                Text("Input \($0 + 1)").tag($0)
                            }
                        }
                        .pickerStyle(.menu)
                        .frame(maxWidth: 500)

                        ParameterRow(title: "GAIN", value: channel.gainDb,
                                     range: -60...12) { vm.setGain($0) }
                        ParameterRow(title: "PAN", value: channel.pan,
                                     range: -1...1) { vm.setPan($0) }

                        HStack(spacing: 10) {
                            ConsoleButton(title: "MUTE", active: channel.mute, color: MX.red,
                                          action: vm.toggleMute)
                            ConsoleButton(title: "SOLO", active: channel.solo, color: MX.accent,
                                          action: vm.toggleSolo)
                        }
                        .frame(maxWidth: 500)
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
        .frame(maxWidth: 500)
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 8).fill(MX.panel))
        .overlay(RoundedRectangle(cornerRadius: 8).stroke(MX.line))
    }
}

private struct EQConsole: View {
    @ObservedObject var vm: MixerViewModel

    var body: some View {
        if let channel = vm.selectedChannel {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(Array(channel.eq.bands.enumerated()), id: \.offset) { index, band in
                        EQBandCard(
                            index: index,
                            band: band,
                            enabled: channel.eq.enabled,
                            onGain: { vm.setEQBand(band: index, gainDb: Float($0)) },
                            onFreq: { vm.setEQFreq(band: index, freqHz: Float($0)) },
                            onQ: { vm.setEQQ(band: index, q: Float($0)) }
                        )
                    }
                }
                .padding()
            }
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
        } else {
            Text("Select a channel")
                .foregroundStyle(MX.secondary)
        }
    }
}

private struct EQBandCard: View {
    let index: Int
    let band: EQBand
    let enabled: Bool
    let onGain: (Double) -> Void
    let onFreq: (Double) -> Void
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
            ParameterRow(title: "FREQ", value: Double(band.freqHz),
                         range: 20...20000) { onFreq($0) }
            ParameterRow(title: "Q", value: Double(band.q),
                         range: 0.1...10) { onQ($0) }
        }
        .opacity(enabled ? 1 : 0.45)
        .padding(14)
        .frame(width: 220)
        .background(RoundedRectangle(cornerRadius: 10).fill(MX.panel))
        .overlay(RoundedRectangle(cornerRadius: 10).stroke(MX.line))
    }
}

private struct SceneConsole: View {
    @State private var activeScene: Int?

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("SCENES")
                .font(.system(size: 12, weight: .black))
                .tracking(2)
                .foregroundStyle(MX.secondary)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 4),
                      spacing: 10) {
                ForEach(1...8, id: \.self) { scene in
                    Button {
                        activeScene = scene
                    } label: {
                        VStack(spacing: 3) {
                            Text(String(format: "%02d", scene))
                                .font(.system(size: 22, weight: .black, design: .monospaced))
                            Text("SCENE")
                                .font(.system(size: 8, weight: .bold))
                        }
                        .foregroundStyle(activeScene == scene ? .black : MX.secondary)
                        .frame(maxWidth: .infinity, minHeight: 74)
                        .background(RoundedRectangle(cornerRadius: 8)
                            .fill(activeScene == scene ? MX.accent : MX.panel2))
                        .overlay(RoundedRectangle(cornerRadius: 8)
                            .stroke(activeScene == scene ? MX.accent : MX.line))
                    }
                    .buttonStyle(.plain)
                }
            }
            Spacer()
        }
        .padding(18)
        .background(MX.background)
    }
}

private struct SettingsView: View {
    @ObservedObject var vm: MixerViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var showShareSheet = false
    @State private var showCrashLog = false

    var body: some View {
        NavigationStack {
            List {
                Section("AUDIO") {
                    LabeledContent("Sample rate",
                                   value: vm.audioEngine.sampleRate > 0
                                   ? String(format: "%.0f Hz", vm.audioEngine.sampleRate)
                                   : "Not started")
                    LabeledContent("Buffer",
                                   value: vm.audioEngine.bufferFrames > 0
                                   ? "\(vm.audioEngine.bufferFrames) frames"
                                   : "Not started")
                    Picker("Buffer target",
                           selection: Binding(
                            get: { vm.audioEngine.preferredBufferFrames },
                            set: { frames in
                                Task { await vm.setBufferFrames(frames) }
                            }
                           )) {
                        ForEach([32, 64, 128, 256, 512, 1024], id: \.self) { frames in
                            Text("\(frames) frames").tag(frames)
                        }
                    }
                    LabeledContent("Input channels",
                                   value: "\(vm.audioEngine.inputChannelCount)")
                }
                Section("DSP") {
                    Text("Native AVAudioEngine EQ and mixer")
                    Text("Optimized for iPad mini 5")
                }
                Section("DIAGNOSTICS") {
                    Button("Share crash log") {
                        showShareSheet = true
                    }
                    Button("View crash log") {
                        showCrashLog = true
                    }
                }
            }
            .navigationTitle("Settings")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showShareSheet) {
            ShareSheet(items: [CrashReporter.fileURL])
        }
        .sheet(isPresented: $showCrashLog) {
            NavigationStack {
                ScrollView {
                    Text(CrashReporter.contents())
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(MX.text)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding()
                }
                .background(MX.background)
                .navigationTitle("Crash Log")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("Done") { showCrashLog = false }
                    }
                }
            }
            .preferredColorScheme(.dark)
        }
    }
}

private struct ShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ uiViewController: UIActivityViewController,
                                context: Context) {}
}
