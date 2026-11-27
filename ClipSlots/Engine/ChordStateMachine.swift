import CoreGraphics

/// A key event, reduced to what the chord logic needs.
struct KeyEvent: Equatable {
    enum Kind: Equatable { case keyDown, keyUp, flagsChanged }

    var kind: Kind
    var keyCode: Int64
    var flags: CGEventFlags
    var isRepeat: Bool = false
    /// Monotonic time in nanoseconds.
    var time: UInt64
}

/// The chord state machine from design §4, kept free of CGEvent and pasteboard access so it
/// can be unit-tested. `HotkeyEngine` feeds it events (and timer ticks) and carries out the
/// effects it returns.
struct ChordStateMachine {
    enum State: Equatable {
        case idle
        /// ⌘C just passed through; a digit before `deadline` (with ⌘ still held) picks a slot.
        case copyArmed(deadline: UInt64)
        /// ⌘V is being held back; a digit before `deadline` (⌘ still held) pastes a slot.
        /// Releasing ⌘, any other key, or the deadline releases it as a normal paste.
        case pasteArmed(deadline: UInt64)
    }

    enum Effect: Equatable {
        /// ⌘C passed through. Record the pasteboard's changeCount *now*, before the app copies.
        case copyStarted
        /// Save whatever the app copies into this slot (1…10).
        case copyToSlot(Int)
        /// ⌘V was swallowed. Call `expire(at:)` once `deadline` passes, in case no key event comes.
        case pasteHeld(deadline: UInt64)
        /// No digit came: deliver the held-back ⌘V as an ordinary paste.
        case pasteNormal
        /// Paste this slot (1…10) instead of the clipboard.
        case pasteSlot(Int)
    }

    struct Output: Equatable {
        /// True: deliver the event. False: swallow it.
        var pass: Bool
        var effects: [Effect] = []

        static let pass = Output(pass: true)
        static let swallow = Output(pass: false)
    }

    /// How long after ⌘C a digit still counts (design default 400 ms).
    var copyWindow: UInt64
    /// How long ⌘V is held back waiting for a digit (design default 250 ms).
    var pasteHoldTimeout: UInt64
    /// Keycodes of the C and V keys in the current keyboard layout.
    var shortcutKeys: KeyboardLayout.ShortcutKeys = .ansi

    private(set) var state: State = .idle

    /// Keys whose keyDown we swallowed. Their auto-repeats and keyUp are swallowed too, so the
    /// frontmost app never sees half of a key press.
    private(set) var swallowedKeys: Set<Int64> = []

    init(copyWindow: UInt64 = 400_000_000, pasteHoldTimeout: UInt64 = 250_000_000) {
        self.copyWindow = copyWindow
        self.pasteHoldTimeout = pasteHoldTimeout
    }

    /// Timer tick: releases a held ⌘V once its deadline has passed. No-op otherwise.
    mutating func expire(at time: UInt64) -> [Effect] {
        if case .pasteArmed(let deadline) = state, time >= deadline {
            state = .idle
            return [.pasteNormal]
        }
        return []
    }

    mutating func handle(_ event: KeyEvent) -> Output {
        var effects: [Effect] = []

        // Lapsed windows. A late timer must not let a digit sneak in after the deadline.
        switch state {
        case .copyArmed(let deadline) where event.time > deadline:
            state = .idle
        case .pasteArmed(let deadline) where event.time > deadline:
            state = .idle
            effects.append(.pasteNormal)
        default:
            break
        }

        var output = route(event)
        output.effects.insert(contentsOf: effects, at: 0)
        return output
    }

    private mutating func route(_ event: KeyEvent) -> Output {
        switch event.kind {
        case .flagsChanged:
            if !event.flags.contains(.maskCommand) {
                let wasPasteArmed = isPasteArmed
                state = .idle
                if wasPasteArmed { return Output(pass: true, effects: [.pasteNormal]) }
            }
            return .pass

        case .keyUp:
            // Releasing V does NOT end a held paste: people tap V and then the digit while
            // still holding ⌘ (same as ⌘C + N). Releasing ⌘ or the timeout ends it instead.
            let wasSwallowed = swallowedKeys.remove(event.keyCode) != nil
            return wasSwallowed ? .swallow : .pass

        case .keyDown:
            if swallowedKeys.contains(event.keyCode) {
                if event.isRepeat { return .swallow }
                // A fresh press means we missed the keyUp; stop tracking the old one.
                swallowedKeys.remove(event.keyCode)
            }

            let commandOnly = KeyCodes.isCommandOnly(event.flags)
            let slot = KeyCodes.slot(forKeyCode: event.keyCode)

            switch state {
            case .copyArmed:
                if commandOnly, !event.isRepeat, let slot {
                    state = .idle
                    swallowedKeys.insert(event.keyCode)
                    return Output(pass: false, effects: [.copyToSlot(slot)])
                }
                // ⌘C repeats keep the original window; anything else ends it (and may re-arm below).
                if commandOnly && event.keyCode == shortcutKeys.copy && event.isRepeat { return .pass }
                state = .idle

            case .pasteArmed:
                if commandOnly, !event.isRepeat, let slot {
                    state = .idle
                    swallowedKeys.insert(event.keyCode)
                    return Output(pass: false, effects: [.pasteSlot(slot)])
                }
                // Any other key: release the held ⌘V first, then handle this key normally.
                state = .idle
                var output = route(event)
                output.effects.insert(.pasteNormal, at: 0)
                return output

            case .idle:
                break
            }

            guard commandOnly, !event.isRepeat else { return .pass }

            if event.keyCode == shortcutKeys.copy {
                state = .copyArmed(deadline: event.time + copyWindow)
                return Output(pass: true, effects: [.copyStarted])
            }
            if event.keyCode == shortcutKeys.paste {
                let deadline = event.time + pasteHoldTimeout
                state = .pasteArmed(deadline: deadline)
                swallowedKeys.insert(event.keyCode)
                return Output(pass: false, effects: [.pasteHeld(deadline: deadline)])
            }
            return .pass
        }
    }

    private var isPasteArmed: Bool {
        if case .pasteArmed = state { return true }
        return false
    }
}
