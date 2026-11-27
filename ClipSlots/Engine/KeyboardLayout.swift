import Carbon
import os

/// Finds which physical keys type C and V in the user's keyboard layout, so ⌘C / ⌘V chords
/// follow the layout (design §7). Digits stay keycode-based: the number row doesn't move.
///
/// Keys are translated *with ⌘ held*, which is what shortcuts use. That handles both plain
/// layouts (Dvorak: C is on the QWERTY "I" key) and "⌘-QWERTY" layouts such as
/// "Dvorak – QWERTY ⌘", which switch back to QWERTY while ⌘ is down.
enum KeyboardLayout {
    struct ShortcutKeys: Equatable {
        var copy: Int64
        var paste: Int64

        static let ansi = ShortcutKeys(copy: KeyCodes.c, paste: KeyCodes.v)
    }

    private static let log = Logger(subsystem: "com.clipslots.ClipSlots", category: "KeyboardLayout")

    /// C / V keys for the current keyboard layout, falling back to ANSI positions.
    static func currentShortcutKeys() -> ShortcutKeys {
        // The *keyboard layout* source, not the input source: input methods (Japanese,
        // Chinese…) have no key layout data of their own.
        guard let source = TISCopyCurrentKeyboardLayoutInputSource()?.takeRetainedValue() else {
            return .ansi
        }
        let keys = shortcutKeys(for: source)
        if keys == nil { log.warning("No key layout data for the current layout; using ANSI C/V") }
        return keys ?? .ansi
    }

    /// C / V keys for a specific layout, or nil if it has no usable key layout data.
    static func shortcutKeys(for source: TISInputSource) -> ShortcutKeys? {
        guard let copy = keyCode(typing: "c", in: source),
              let paste = keyCode(typing: "v", in: source)
        else { return nil }
        return ShortcutKeys(copy: copy, paste: paste)
    }

    /// Looks up an installed keyboard layout by its ID, e.g. `com.apple.keylayout.Dvorak`.
    static func inputSource(id: String) -> TISInputSource? {
        let filter = [kTISPropertyInputSourceID as String: id] as CFDictionary
        guard let list = TISCreateInputSourceList(filter, true)?.takeRetainedValue() as? [TISInputSource] else {
            return nil
        }
        return list.first
    }

    /// The keycode that types `character` (case-insensitive) with ⌘ held.
    /// The ANSI keycode for the same letter wins ties, so QWERTY-like layouts keep it.
    static func keyCode(typing character: Character, in source: TISInputSource) -> Int64? {
        guard let rawData = TISGetInputSourceProperty(source, kTISPropertyUnicodeKeyLayoutData) else {
            return nil
        }
        let layoutData = Unmanaged<CFData>.fromOpaque(rawData).takeUnretainedValue() as Data
        let target = String(character).lowercased()

        let preferred: [Int64] = target == "c" ? [KeyCodes.c] : target == "v" ? [KeyCodes.v] : []
        let candidates = preferred + (0..<128).map(Int64.init).filter { !preferred.contains($0) }

        return layoutData.withUnsafeBytes { buffer -> Int64? in
            guard let layout = buffer.bindMemory(to: UCKeyboardLayout.self).baseAddress else { return nil }
            for keyCode in candidates where translate(keyCode, layout: layout)?.lowercased() == target {
                return keyCode
            }
            return nil
        }
    }

    private static func translate(_ keyCode: Int64, layout: UnsafePointer<UCKeyboardLayout>) -> String? {
        let commandModifier = UInt32((cmdKey >> 8) & 0xFF)
        var deadKeyState: UInt32 = 0
        var length = 0
        var chars = [UniChar](repeating: 0, count: 4)
        let status = UCKeyTranslate(
            layout,
            UInt16(keyCode),
            UInt16(kUCKeyActionDown),
            commandModifier,
            UInt32(LMGetKbdType()),
            OptionBits(kUCKeyTranslateNoDeadKeysBit),
            &deadKeyState,
            chars.count,
            &length,
            &chars
        )
        guard status == noErr, length > 0 else { return nil }
        return String(utf16CodeUnits: chars, count: length)
    }
}
