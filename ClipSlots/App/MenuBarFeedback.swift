import AppKit
import Combine

/// What the menu bar icon shows besides the default: brief flashes that confirm (or reject) a
/// chord, and the last slot used, for the optional badge. Main-thread only.
final class MenuBarFeedback: ObservableObject {
    static let shared = MenuBarFeedback()

    enum Flash: Equatable {
        /// Slot N was just filled.
        case slotSaved(Int)
        /// SF Symbol, e.g. for an empty-slot paste.
        case symbol(String)
    }

    /// Shown instead of the normal icon while a flash is running.
    @Published private(set) var flash: Flash?
    /// The slot most recently copied to or pasted from.
    @Published private(set) var lastUsedSlot: Int?

    private var resetWork: DispatchWorkItem?

    private init() {}

    func slotSaved(_ slot: Int) {
        lastUsedSlot = slot
        show(.slotSaved(slot))
    }

    func slotPasted(_ slot: Int) {
        lastUsedSlot = slot
    }

    /// ⌘V + N on an empty slot.
    func slotEmpty() {
        NSSound.beep()
        show(.symbol("exclamationmark.circle"))
    }

    func slotCleared(_ slot: Int) {
        if lastUsedSlot == slot { lastUsedSlot = nil }
    }

    func allSlotsCleared() {
        lastUsedSlot = nil
    }

    private func show(_ flash: Flash, for duration: TimeInterval = 0.8) {
        resetWork?.cancel()
        self.flash = flash
        let work = DispatchWorkItem { [weak self] in self?.flash = nil }
        resetWork = work
        DispatchQueue.main.asyncAfter(deadline: .now() + duration, execute: work)
    }
}
