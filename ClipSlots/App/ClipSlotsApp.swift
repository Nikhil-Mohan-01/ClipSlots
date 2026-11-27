import SwiftUI

/// ClipSlots entry point.
///
/// The app runs as an agent (`LSUIElement = YES`): no Dock icon and no main window.
/// The menu bar UI (`MenuBarExtra`) arrives in Checkpoint 1.
@main
struct ClipSlotsApp: App {
    var body: some Scene {
        Settings {
            EmptyView()
        }
    }
}
