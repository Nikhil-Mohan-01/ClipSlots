import CoreGraphics

/// Posts synthetic key events tagged with a marker in `eventSourceUserData`,
/// so `HotkeyEngine`'s tap can recognise them and let them straight through.
enum KeySynth {
    /// Arbitrary tag ("CLIPSLOT" in ASCII) written into `eventSourceUserData` on every event we post.
    static let marker: Int64 = 0x434C_4950_534C_4F54

    /// The physical V key in the current layout (kept up to date by `HotkeyEngine`).
    /// Posting the ANSI keycode on, say, Dvorak would send ⌘. instead of ⌘V.
    static var pasteKeyCode: Int64 = KeyCodes.v

    /// Posts ⌘V down + up to the frontmost app.
    static func postCommandV() {
        postKeyPress(keyCode: CGKeyCode(pasteKeyCode), flags: .maskCommand)
    }

    /// Posts a key down + up with exactly `flags` held.
    static func postKeyPress(keyCode: CGKeyCode, flags: CGEventFlags) {
        // A private source keeps our modifier state separate from the physical keyboard's,
        // so the event carries exactly the flags we set (not, say, a stray Shift).
        let source = CGEventSource(stateID: .privateState)
        source?.userData = marker

        for keyDown in [true, false] {
            guard let event = CGEvent(keyboardEventSource: source, virtualKey: keyCode, keyDown: keyDown) else { continue }
            event.flags = flags
            event.setIntegerValueField(.eventSourceUserData, value: marker)
            event.post(tap: .cgSessionEventTap)
        }
    }
}
