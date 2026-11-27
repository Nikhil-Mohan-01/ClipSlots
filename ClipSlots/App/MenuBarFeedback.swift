import AppKit
import Combine

/// Briefly swaps the menu bar icon to confirm (or reject) a chord, since slot copies and
/// empty-slot pastes otherwise give no visible feedback. Main-thread only.
final class MenuBarFeedback: ObservableObject {
    static let shared = MenuBarFeedback()

    /// SF Symbol to show instead of the normal icon, while a flash is running.
    @Published private(set) var flashSymbol: String?

    private var resetWork: DispatchWorkItem?

    private init() {}

    /// Slot N was filled: shows the slot's digit (slot 10 shows 0).
    func slotSaved(_ slot: Int) {
        flash("\(slot == 10 ? 0 : slot).circle.fill")
    }

    /// ⌘V + N on an empty slot.
    func slotEmpty() {
        NSSound.beep()
        flash("exclamationmark.circle")
    }

    func flash(_ symbol: String, for duration: TimeInterval = 0.8) {
        resetWork?.cancel()
        flashSymbol = symbol
        let work = DispatchWorkItem { [weak self] in self?.flashSymbol = nil }
        resetWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }
}
