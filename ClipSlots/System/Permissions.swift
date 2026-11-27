import AppKit
import ApplicationServices
import Combine

/// Tracks whether ClipSlots is trusted for Accessibility, which the event tap and
/// synthetic key events need.
///
/// Trust can change at any time from System Settings, so it is re-checked:
/// - when the app becomes active,
/// - when macOS broadcasts an accessibility-settings change,
/// - and on a light 1 s poll (the broadcast is undocumented and not always sent).
@MainActor
final class Permissions: ObservableObject {
    static let shared = Permissions()

    @Published private(set) var isTrusted: Bool = AXIsProcessTrusted()

    private var observers: [NSObjectProtocol] = []
    private var pollTimer: Timer?

    private init() {
        observers.append(NotificationCenter.default.addObserver(
            forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        })

        observers.append(DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("com.apple.accessibility.api"), object: nil, queue: .main
        ) { [weak self] _ in
            // The trust database updates slightly after the notification fires.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) {
                Task { @MainActor in self?.refresh() }
            }
        })

        pollTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.refresh() }
        }
    }

    /// Re-reads Accessibility trust and publishes it if it changed.
    func refresh() {
        let trusted = AXIsProcessTrusted()
        if trusted != isTrusted {
            isTrusted = trusted
        }
    }

    /// Adds ClipSlots to the Accessibility list (shows the system prompt the first time)
    /// and opens System Settings → Privacy & Security → Accessibility.
    func requestAccess() {
        let promptKey = kAXTrustedCheckOptionPrompt.takeUnretainedValue() as String
        _ = AXIsProcessTrustedWithOptions([promptKey: true] as CFDictionary)
        openAccessibilitySettings()
    }

    func openAccessibilitySettings() {
        let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!
        NSWorkspace.shared.open(url)
    }
}
