import SwiftUI

@main
struct FoldPeekApp: App {
    var body: some Scene {
        WindowGroup {
            WelcomeView()
        }
        // Tall enough to show the whole page without scrolling.
        .defaultSize(width: 760, height: 720)
        .windowResizability(.contentMinSize)
    }
}
