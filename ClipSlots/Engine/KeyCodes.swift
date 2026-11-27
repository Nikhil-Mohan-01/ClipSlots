import CoreGraphics

/// Virtual keycodes ClipSlots cares about (values from Carbon's `kVK_ANSI_*`).
///
/// Digits are matched by keycode because the number row is in the same physical place on
/// every layout. `c` / `v` are only the ANSI defaults: the real C/V keys come from
/// `KeyboardLayout`, which follows the user's layout (Dvorak, AZERTY…).
enum KeyCodes {
    static let c: Int64 = 8   // kVK_ANSI_C
    static let v: Int64 = 9   // kVK_ANSI_V

    /// Number-row keycodes → slot number. `1`–`9` are slots 1–9, `0` is slot 10.
    /// (Keycodes 18–29 aren't in numeric order: 5 is 23, 6 is 22, 9 is 25, 0 is 29.)
    private static let digitSlots: [Int64: Int] = [
        18: 1,  // kVK_ANSI_1
        19: 2,  // kVK_ANSI_2
        20: 3,  // kVK_ANSI_3
        21: 4,  // kVK_ANSI_4
        23: 5,  // kVK_ANSI_5
        22: 6,  // kVK_ANSI_6
        26: 7,  // kVK_ANSI_7
        28: 8,  // kVK_ANSI_8
        25: 9,  // kVK_ANSI_9
        29: 10, // kVK_ANSI_0
    ]

    /// The slot (1…10) for a number-row keycode, or nil if it isn't a digit key.
    static func slot(forKeyCode keyCode: Int64) -> Int? {
        digitSlots[keyCode]
    }

    /// Modifiers that make a shortcut distinct. Caps Lock, fn and device bits are ignored.
    static let shortcutModifiers: CGEventFlags = [.maskCommand, .maskShift, .maskAlternate, .maskControl]

    /// True when ⌘ is the only shortcut modifier held (so ⌘⇧C, ⌥⌘V etc. are left alone).
    static func isCommandOnly(_ flags: CGEventFlags) -> Bool {
        flags.intersection(shortcutModifiers) == .maskCommand
    }
}
