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
/// can be unit-tested. `HotkeyEngine` feeds it events and carries out the effects it returns.
///
/// Checkpoint 5 implements the copy chord (⌘C + N). The paste chord is added in Checkpoint 6.
struct ChordStateMachine {
    enum State: Equatable {
        case idle
        /// ⌘C just passed through; a digit before `deadline` (with ⌘ still held) picks a slot.
        case copyArmed(deadline: UInt64)
    }

    enum Effect: Equatable {
        /// ⌘C passed through. Record the pasteboard's changeCount *now*, before the app copies.
        case copyStarted
        /// Save whatever the app copies into this slot (1…10).
        case copyToSlot(Int)
    }

    struct Output: Equatable {
        /// True: deliver the event. False: swallow it.
        var pass: Bool
        var effect: Effect?

        static let pass = Output(pass: true, effect: nil)
        static let swallow = Output(pass: false, effect: nil)
    }

    /// How long after ⌘C a digit still counts (design default 400 ms).
    var copyWindow: UInt64 = 400_000_000

    private(set) var state: State = .idle

    /// Keys whose keyDown we swallowed. Their auto-repeats and keyUp are swallowed too, so the
    /// frontmost app never sees half of a key press.
    private(set) var swallowedKeys: Set<Int64> = []

    init(copyWindow: UInt64 = 400_000_000) {
        self.copyWindow = copyWindow
    }

    mutating func handle(_ event: KeyEvent) -> Output {
        if case .copyArmed(let deadline) = state, event.time > deadline {
            state = .idle
        }

        switch event.kind {
        case .flagsChanged:
            if !event.flags.contains(.maskCommand) {
                state = .idle
            }
            return .pass

        case .keyUp:
            if swallowedKeys.remove(event.keyCode) != nil {
                return .swallow
            }
            return .pass

        case .keyDown:
            if swallowedKeys.contains(event.keyCode) {
                if event.isRepeat { return .swallow }
                // A fresh press means we missed the keyUp; stop tracking the old one.
                swallowedKeys.remove(event.keyCode)
            }

            let commandOnly = KeyCodes.isCommandOnly(event.flags)

            if commandOnly && event.keyCode == KeyCodes.c {
                // Holding ⌘C auto-repeats; keep the original window rather than restarting it.
                if event.isRepeat { return .pass }
                state = .copyArmed(deadline: event.time + copyWindow)
                return Output(pass: true, effect: .copyStarted)
            }

            if case .copyArmed = state {
                state = .idle
                if commandOnly, !event.isRepeat, let slot = KeyCodes.slot(forKeyCode: event.keyCode) {
                    swallowedKeys.insert(event.keyCode)
                    return Output(pass: false, effect: .copyToSlot(slot))
                }
            }
            return .pass
        }
    }
}
