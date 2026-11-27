import AppKit
import Combine
import SwiftUI

/// First-launch onboarding that walks the user through granting Accessibility access.
///
/// A real window rather than a popover: the menu-style `MenuBarExtra` can't host a popover,
/// and a window can stay open beside System Settings while the user flips the switch.
/// It closes itself as soon as trust is granted.
@MainActor
final class OnboardingWindowController {
    static let shared = OnboardingWindowController()

    private var window: NSWindow?
    private var trustCancellable: AnyCancellable?

    private init() {
        trustCancellable = Permissions.shared.$isTrusted
            .removeDuplicates()
            .sink { [weak self] trusted in
                if trusted { self?.close() }
            }
    }

    func show() {
        if window == nil {
            let window = NSWindow(
                contentRect: .zero,
                styleMask: [.titled, .closable, .fullSizeContentView],
                backing: .buffered,
                defer: false
            )
            window.title = "Welcome to ClipSlots"
            window.titlebarAppearsTransparent = true
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: OnboardingView(permissions: .shared))
            window.center()
            self.window = window
        }
        // Agent apps aren't active by default; activate so the window comes to the front.
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }

    func close() {
        window?.close()
    }
}

struct OnboardingView: View {
    @ObservedObject var permissions: Permissions

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "doc.on.clipboard")
                .font(.system(size: 44, weight: .regular))
                .foregroundStyle(Color.accentColor)

            Text("ClipSlots needs Accessibility access")
                .font(.title2.weight(.semibold))

            Text("To watch for ⌘C + number and ⌘V + number, ClipSlots listens to keyboard shortcuts and sends the paste keystroke for you. macOS only allows that for apps you approve under Accessibility.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(alignment: .leading, spacing: 6) {
                Label("Click **Open System Settings** below.", systemImage: "1.circle")
                Label("Turn on **ClipSlots** in the Accessibility list.", systemImage: "2.circle")
                Label("Come back — this window closes on its own.", systemImage: "3.circle")
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            HStack {
                if permissions.isTrusted {
                    Label("Access granted", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(.green)
                } else {
                    Label("Waiting for access…", systemImage: "hourglass")
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("Open System Settings") {
                    permissions.requestAccess()
                }
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(24)
        .frame(width: 440)
    }
}
