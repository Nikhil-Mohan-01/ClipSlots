import SwiftUI

/// ClipSlots entry point.
///
/// The app runs as an agent (`LSUIElement = YES`): no Dock icon and no main window.
/// Its only UI is a status item in the menu bar.
@main
struct ClipSlotsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var permissions = Permissions.shared

    var body: some Scene {
        MenuBarExtra {
            MenuView(permissions: permissions)
        } label: {
            // SF Symbols render as template images, so the icon adapts to light/dark menu bars.
            Image(systemName: permissions.isTrusted ? "doc.on.clipboard" : "exclamationmark.triangle")
                .accessibilityLabel(permissions.isTrusted ? "ClipSlots" : "ClipSlots: Accessibility access needed")
        }
        .menuBarExtraStyle(.menu)
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        Task { @MainActor in
            if !Permissions.shared.isTrusted {
                OnboardingWindowController.shared.show()
            }
        }
    }
}
