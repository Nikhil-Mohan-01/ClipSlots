import SwiftUI

/// Status menu UI: one row per slot, then Clear All, Settings, Launch at Login and Quit.
///
/// Click a filled row to put that slot on the system clipboard; ⌥-click it to clear the slot.
struct MenuView: View {
    @ObservedObject var permissions: Permissions
    @ObservedObject var engine: HotkeyEngine = .shared
    @ObservedObject var store: SlotStore = .shared
    @ObservedObject var loginItem: LoginItem = .shared

    var body: some View {
        if !permissions.isTrusted {
            Button("⚠️ Accessibility Access Needed…") {
                OnboardingWindowController.shared.show()
            }
            Divider()
        } else if engine.isSecureInputActive {
            Text("⏸ Paused: a password field or secure app has keyboard focus")
            Text("Plain ⌘C / ⌘V still work")
            Divider()
        } else {
            Text(engine.isRunning ? "Keyboard listener: On" : "Keyboard listener: Starting…")
            Divider()
        }

        // Display order: 1…9, then 10 (bound to the `0` key).
        ForEach(SlotStore.slotNumbers, id: \.self) { slot in
            SlotRow(slot: slot, filled: store[slot], store: store)
        }

        Divider()

        Text("Click to copy  ·  ⌥-click to clear")
        Button("Clear All Slots") {
            store.clearAll()
            MenuBarFeedback.shared.allSlotsCleared()
        }
        .disabled(store.isEmpty)

        Divider()

        Button("Settings…") {
            SettingsWindowController.shared.show()
        }
        .keyboardShortcut(",")
        Toggle("Launch at Login", isOn: Binding(
            get: { loginItem.isEnabled || loginItem.needsApproval },
            set: { loginItem.setEnabled($0) }
        ))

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

private struct SlotRow: View {
    let slot: Int
    let filled: SlotStore.Slot?
    let store: SlotStore

    var body: some View {
        if let filled {
            Button {
                // Menu actions run on mouse-up; the ⌥ key state is read at that moment.
                if NSEvent.modifierFlags.contains(.option) {
                    store.clear(slot: slot)
                    MenuBarFeedback.shared.slotCleared(slot)
                } else {
                    filled.snapshot.restore()
                }
            } label: {
                Label {
                    Text("\(MenuView.shortcutLabel(for: slot))   \(filled.summary.title)")
                } icon: {
                    if let icon = filled.summary.icon {
                        Image(nsImage: icon)
                    } else {
                        Image(systemName: filled.summary.symbolName)
                    }
                }
            }
        } else {
            // Disabled, so it's drawn dimmed.
            Button {} label: {
                Label("\(MenuView.shortcutLabel(for: slot))   Empty", systemImage: "circle.dashed")
            }
            .disabled(true)
        }
    }
}
