import SwiftUI

/// Status menu UI.
///
/// Slot rows show a one-line preview; thumbnails, file icons and clearing arrive in Checkpoint 7.
struct MenuView: View {
    @ObservedObject var permissions: Permissions
    @ObservedObject var engine: HotkeyEngine = .shared
    @ObservedObject var store: SlotStore = .shared

    var body: some View {
        if !permissions.isTrusted {
            Button("⚠️ Accessibility Access Needed…") {
                OnboardingWindowController.shared.show()
            }
            Divider()
        } else {
            Text(engine.isRunning ? "Keyboard listener: On" : "Keyboard listener: Starting…")
            Divider()
        }

        // Display order: 1…9, then 10 (bound to the `0` key).
        ForEach(SlotStore.slotNumbers, id: \.self) { slot in
            if let filled = store[slot] {
                // Clicking puts the slot on the system clipboard.
                Button("\(Self.shortcutLabel(for: slot))  ·  \(filled.preview)") {
                    filled.snapshot.restore()
                }
            } else {
                Button("\(Self.shortcutLabel(for: slot))  ·  Empty") {}
                    .disabled(true)
            }
        }

        Divider()

        Button("Quit ClipSlots") {
            NSApplication.shared.terminate(nil)
        }
        .keyboardShortcut("q")
    }

    /// The chord digit for a slot: slots 1–9 use their own digit, slot 10 uses `0`.
    static func shortcutLabel(for slot: Int) -> String {
        "⌘\(slot == 10 ? 0 : slot)"
    }
}
