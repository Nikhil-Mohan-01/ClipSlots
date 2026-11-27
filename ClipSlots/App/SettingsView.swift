import AppKit
import SwiftUI

/// The Settings window.
///
/// A plain AppKit window rather than SwiftUI's `Settings` scene: an agent app (no Dock icon,
/// no app menu) has no reliable way to open that scene across macOS 13–15.
final class SettingsWindowController {
    static let shared = SettingsWindowController()

    private var window: NSWindow?

    private init() {}

    func show() {
        if window == nil {
            let window = NSWindow(
                contentRect: .zero,
                styleMask: [.titled, .closable],
                backing: .buffered,
                defer: false
            )
            window.title = "ClipSlots Settings"
            window.isReleasedWhenClosed = false
            window.contentView = NSHostingView(rootView: SettingsView())
            window.center()
            self.window = window
        }
        LoginItem.shared.refresh()
        NSApp.activate(ignoringOtherApps: true)
        window?.makeKeyAndOrderFront(nil)
    }
}

struct SettingsView: View {
    @ObservedObject var settings: AppSettings = .shared
    @ObservedObject var loginItem: LoginItem = .shared

    var body: some View {
        Form {
            Section {
                TimingSlider(
                    title: "Copy window",
                    help: "How long after ⌘C a number key still picks a slot.",
                    value: $settings.copyWindowMs,
                    range: AppSettings.Range.copyWindowMs, step: 25
                )
                TimingSlider(
                    title: "Paste hold",
                    help: "How long ⌘V waits for a number key. A plain ⌘V pastes as soon as you let go of ⌘.",
                    value: $settings.pasteHoldMs,
                    range: AppSettings.Range.pasteHoldMs, step: 25
                )
                TimingSlider(
                    title: "Clipboard restore delay",
                    help: "After ⌘V + number, how long before your own clipboard comes back. Raise it if a slow app pastes the wrong thing.",
                    value: $settings.restoreDelayMs,
                    range: AppSettings.Range.restoreDelayMs, step: 50
                )
                HStack {
                    Spacer()
                    Button("Reset Timings") { settings.resetTimings() }
                }
            } header: {
                Text("Timing")
            }

            Section {
                Toggle(isOn: $settings.restoreClipboardAfterSlotCopy) {
                    Text("Keep my clipboard when copying to a slot")
                    Text("⌘C + number fills the slot, then puts back what was on the clipboard before.")
                }
                Toggle(isOn: $settings.showLastUsedSlot) {
                    Text("Show last used slot in the menu bar")
                    Text("The icon shows the number of the slot you last copied to or pasted from.")
                }
                Toggle(isOn: $settings.persistSlots) {
                    Text("Remember slots after quitting")
                    Text("Saved unencrypted in ~/Library/Application Support/ClipSlots. Content that password managers mark as concealed is never saved.")
                }
                Toggle(isOn: Binding(
                    get: { loginItem.isEnabled || loginItem.needsApproval },
                    set: { loginItem.setEnabled($0) }
                )) {
                    Text("Launch at login")
                    if loginItem.needsApproval {
                        Text("Allow ClipSlots in System Settings → General → Login Items.")
                    }
                }
            } header: {
                Text("Behavior")
            }
        }
        .formStyle(.grouped)
        .frame(width: 480)
        .fixedSize()
    }
}

private struct TimingSlider: View {
    let title: String
    let help: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    let step: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(title)
                Spacer()
                Text("\(value) ms")
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
            Slider(
                value: Binding(
                    get: { Double(value) },
                    set: { value = Int(($0 / Double(step)).rounded()) * step }
                ),
                in: Double(range.lowerBound)...Double(range.upperBound)
            )
            .labelsHidden()
            Text(help)
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }
}
