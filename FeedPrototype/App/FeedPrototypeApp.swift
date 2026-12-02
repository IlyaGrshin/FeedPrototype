import SwiftUI

@main
struct FeedPrototypeApp: App {
    var body: some Scene {
        WindowGroup {
            // The feed's bar is the system navigation bar.
            NavigationStack { FeedScreen() }
                // A prototype shown on a phone: controls keep their colors while the app is inactive,
                // instead of graying out as they do in an unfocused window.
                .environment(\.appearsActive, true)
                .background { KeepsTintColors().allowsHitTesting(false) }
                .task { KeyboardPrewarm.run() }
        }
    }
}
