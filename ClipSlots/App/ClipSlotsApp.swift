import Combine
import SwiftUI

/// ClipSlots entry point.
///
/// The app runs as an agent (`LSUIElement = YES`): no Dock icon and no main window.
/// Its only UI is a status item in the menu bar.
@main
struct ClipSlotsApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var permissions = Permissions.shared
    @StateObject private var feedback = MenuBarFeedback.shared

    var body: some Scene {
        MenuBarExtra {
            MenuView(permissions: permissions)
        } label: {
            // SF Symbols render as template images, so the icon adapts to light/dark menu bars.
            Image(systemName: menuBarSymbol)
                .accessibilityLabel(permissions.isTrusted ? "ClipSlots" : "ClipSlots: Accessibility access needed")
        }
        .menuBarExtraStyle(.menu)
    }

    private var menuBarSymbol: String {
        if !permissions.isTrusted { return "exclamationmark.triangle" }
        return feedback.flashSymbol ?? "doc.on.clipboard"
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var trustCancellable: AnyCancellable?
    private var retryTimer: Timer?

    /// True when the app was launched as the host for unit tests.
    static let isRunningTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Under XCTest, don't show onboarding or install a system-wide keyboard tap.
        guard !Self.isRunningTests else { return }
        Persistence.shared.start()

        Task { @MainActor in
            let permissions = Permissions.shared
            if !permissions.isTrusted {
                OnboardingWindowController.shared.show()
            }
            // Run the event tap exactly while we're trusted: start on grant, stop on revoke.
            trustCancellable = permissions.$isTrusted
                .removeDuplicates()
                .sink { [weak self] trusted in
                    self?.updateEngine(trusted: trusted)
                }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        HotkeyEngine.shared.stop()
        // Slot changes are saved after a short debounce; write anything still pending.
        if AppSettings.shared.persistSlots {
            Persistence.shared.sync(SlotStore.shared.slots)
            Persistence.shared.flush()
        }
    }

    private func updateEngine(trusted: Bool) {
        retryTimer?.invalidate()
        retryTimer = nil
        guard trusted else {
            HotkeyEngine.shared.stop()
            return
        }
        if !HotkeyEngine.shared.start() {
            // Right after a grant, tap creation can briefly still fail. Retry until it works.
            retryTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
                Task { @MainActor in
                    guard let self, Permissions.shared.isTrusted else { return }
                    if HotkeyEngine.shared.start() {
                        self.retryTimer?.invalidate()
                        self.retryTimer = nil
                    }
                }
            }
        }
    }
}
