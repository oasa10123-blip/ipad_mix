import SwiftUI

struct ContentView: View {
    @StateObject private var hostEngine = HostAudioEngine()
    @StateObject private var viewModel = StudioViewModel()

    var body: some View {
        VStack(spacing: 0) {
            // Standalone iPad Transport & Audio I/O Bar
            HStack(spacing: 12) {
                Text("TempoSync AUv3")
                    .font(.headline.bold())
                    .foregroundStyle(.white)

                Picker("Source", selection: Binding(
                    get: { hostEngine.sourceMode },
                    set: { hostEngine.setSourceMode($0) }
                )) {
                    ForEach(HostSourceMode.allCases) { mode in
                        Text(mode.rawValue).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .frame(maxWidth: 320)

                Spacer()

                Text(hostEngine.statusMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                Button {
                    if hostEngine.isRunning {
                        hostEngine.stop()
                    } else {
                        hostEngine.start()
                    }
                } label: {
                    Label(
                        hostEngine.isRunning ? "Stop Audio" : "Start Audio",
                        systemImage: hostEngine.isRunning ? "stop.fill" : "play.fill"
                    )
                    .font(.caption.weight(.bold))
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(hostEngine.isRunning ? Color.red : Color.orange)
                    .foregroundStyle(.white)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Color(red: 18/255, green: 22/255, blue: 29/255))

            StudioView(vm: viewModel)
        }
        .onChange(of: hostEngine.audioUnit) { newAU in
            if let newAU {
                viewModel.attach(audioUnit: newAU)
            }
        }
        .onAppear {
            if let au = hostEngine.audioUnit {
                viewModel.attach(audioUnit: au)
            }
        }
    }
}
