import Combine
import ServiceManagement
import os

/// Launch at login via `SMAppService.mainApp` (macOS 13+).
///
/// macOS owns the real state (the user can also change it in System Settings → General →
/// Login Items), so `isEnabled` is re-read from the system rather than stored by us.
final class LoginItem: ObservableObject {
    static let shared = LoginItem()

    @Published private(set) var isEnabled = false
    /// Registered, but the user has to allow it in System Settings → Login Items.
    @Published private(set) var needsApproval = false

    private let log = Logger(subsystem: "com.clipslots.ClipSlots", category: "LoginItem")

    private init() {
        refresh()
    }

    func refresh() {
        let status = SMAppService.mainApp.status
        isEnabled = status == .enabled
        needsApproval = status == .requiresApproval
    }

    func setEnabled(_ enabled: Bool) {
        do {
            if enabled {
                try SMAppService.mainApp.register()
            } else {
                try SMAppService.mainApp.unregister()
            }
        } catch {
            log.error("Launch at login \(enabled ? "register" : "unregister", privacy: .public) failed: \(error.localizedDescription, privacy: .public)")
        }
        refresh()
        if needsApproval {
            SMAppService.openSystemSettingsLoginItems()
        }
    }
}
