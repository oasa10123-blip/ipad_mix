import SwiftUI

@main
struct iPadMixerApp: App {
    @StateObject private var mixer: MixerViewModel
    @Environment(\.scenePhase) private var scenePhase

    init() {
        CrashReporter.install()
        CrashReporter.log("app init begin")
        _mixer = StateObject(wrappedValue: MixerViewModel())
        CrashReporter.log("app init complete")
    }

    var body: some Scene {
        WindowGroup {
            MixerConsoleView()
                .environmentObject(mixer)
        }
        .onChange(of: scenePhase) { _, phase in
            switch phase {
            case .active:
                CrashReporter.log("scene active")
            case .inactive:
                CrashReporter.log("scene inactive")
            case .background:
                CrashReporter.log("scene background")
            @unknown default:
                CrashReporter.log("scene phase unknown")
            }
        }
    }
}
