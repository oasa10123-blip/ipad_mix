import SwiftUI

@main
struct iPadMixerApp: App {
    @StateObject private var mixer = MixerViewModel()

    var body: some Scene {
        WindowGroup {
            MixerConsoleView()
                .environmentObject(mixer)
        }
    }
}
