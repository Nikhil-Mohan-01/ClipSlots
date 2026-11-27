import SwiftUI

/// ClipSlots entry point.
///
/// The app runs as an agent (`LSUIElement = YES`): no Dock icon and no main window.
/// Its only UI is a status item in the menu bar.
@main
struct ClipSlotsApp: App {
    var body: some Scene {
        MenuBarExtra {
            MenuView()
        } label: {
            // SF Symbols render as template images, so the icon adapts to light/dark menu bars.
            Image(systemName: "doc.on.clipboard")
                .accessibilityLabel("ClipSlots")
        }
        .menuBarExtraStyle(.menu)
    }
}
