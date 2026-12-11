import SwiftUI

@main
struct iPadMixerApp: App {
    @StateObject private var mixer = MixerViewModel()

    init() {
        CrashReporter.install()
    }

    var body: some Scene {
        WindowGroup {
            MixerConsoleView()
                .environmentObject(mixer)
        }
    }
}
