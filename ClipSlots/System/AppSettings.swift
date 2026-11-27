import Combine
import Foundation

/// User preferences (design §6), stored in UserDefaults. Main-thread only.
///
/// Launch at login isn't stored here: macOS owns that state (see `LoginItem`).
final class AppSettings: ObservableObject {
    static let shared = AppSettings()

    enum Defaults {
        static let copyWindowMs = 400
        static let pasteHoldMs = 250
        static let restoreDelayMs = 200
    }

    /// Allowed ranges for the timing settings, in milliseconds.
    enum Range {
        static let copyWindowMs = 150...1000
        static let pasteHoldMs = 100...600
        static let restoreDelayMs = 50...2000
    }

    /// How long after ⌘C a digit still picks a slot.
    @Published var copyWindowMs: Int { didSet { store(copyWindowMs, Keys.copyWindowMs) } }
    /// How long ⌘V is held back waiting for a digit.
    @Published var pasteHoldMs: Int { didSet { store(pasteHoldMs, Keys.pasteHoldMs) } }
    /// How long after a slot paste the user's own clipboard is put back.
    @Published var restoreDelayMs: Int { didSet { store(restoreDelayMs, Keys.restoreDelayMs) } }
    /// After ⌘C + N, put back what was on the clipboard before, so slot copies don't replace it.
    @Published var restoreClipboardAfterSlotCopy: Bool {
        didSet { defaults.set(restoreClipboardAfterSlotCopy, forKey: Keys.restoreAfterSlotCopy) }
    }
    /// Show the last slot copied to / pasted from on the menu bar icon.
    @Published var showLastUsedSlot: Bool {
        didSet { defaults.set(showLastUsedSlot, forKey: Keys.showLastUsedSlot) }
    }
    /// Keep slots on disk across restarts.
    @Published var persistSlots: Bool {
        didSet { defaults.set(persistSlots, forKey: Keys.persistSlots) }
    }

    private enum Keys {
        static let copyWindowMs = "copyWindowMs"
        static let pasteHoldMs = "pasteHoldMs"
        static let restoreDelayMs = "restoreDelayMs"
        static let restoreAfterSlotCopy = "restoreClipboardAfterSlotCopy"
        static let persistSlots = "persistSlots"
        static let showLastUsedSlot = "showLastUsedSlot"
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        func int(_ key: String, _ fallback: Int, _ range: ClosedRange<Int>) -> Int {
            guard defaults.object(forKey: key) != nil else { return fallback }
            return min(max(defaults.integer(forKey: key), range.lowerBound), range.upperBound)
        }
        copyWindowMs = int(Keys.copyWindowMs, Defaults.copyWindowMs, Range.copyWindowMs)
        pasteHoldMs = int(Keys.pasteHoldMs, Defaults.pasteHoldMs, Range.pasteHoldMs)
        restoreDelayMs = int(Keys.restoreDelayMs, Defaults.restoreDelayMs, Range.restoreDelayMs)
        restoreClipboardAfterSlotCopy = defaults.bool(forKey: Keys.restoreAfterSlotCopy)
        persistSlots = defaults.bool(forKey: Keys.persistSlots)
        showLastUsedSlot = defaults.bool(forKey: Keys.showLastUsedSlot)
    }

    func resetTimings() {
        copyWindowMs = Defaults.copyWindowMs
        pasteHoldMs = Defaults.pasteHoldMs
        restoreDelayMs = Defaults.restoreDelayMs
    }

    private func store(_ value: Int, _ key: String) {
        defaults.set(value, forKey: key)
    }
}
