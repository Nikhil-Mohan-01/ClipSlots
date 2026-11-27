import SwiftUI

/// Status menu UI.
///
/// Static placeholder rows for now. Live previews from `SlotStore` arrive in Checkpoint 7.
struct MenuView: View {
    @ObservedObject var permissions: Permissions
    @ObservedObject var engine: HotkeyEngine = .shared

    /// Slots in display order: 1…9, then 10 (bound to the `0` key).
    private let slots = Array(1...10)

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

        ForEach(slots, id: \.self) { slot in
            Button("\(Self.shortcutLabel(for: slot))  ·  Empty") {}
                .disabled(true)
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
