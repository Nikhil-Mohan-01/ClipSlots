import AppKit
import CoreGraphics
import os

/// Owns the `CGEventTap` that sees every key event in the login session.
///
/// Checkpoint 3: the tap only observes. Every event is passed through unchanged, and in Debug
/// builds each one is logged with how long the callback took. The chord state machine
/// (pass / swallow / synthesize) is added in Checkpoints 5 and 6.
///
/// Threading: the tap's run loop source is on the main run loop, so the callback and all
/// state here are main-thread only. The callback must stay fast: macOS disables a tap whose
/// callback stalls, and every keystroke on the system waits for it.
final class HotkeyEngine: ObservableObject {
    static let shared = HotkeyEngine()

    /// True while the tap exists and is enabled.
    @Published private(set) var isRunning = false

    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    private let log = Logger(subsystem: "com.clipslots.ClipSlots", category: "HotkeyEngine")

    /// Callbacks slower than this are reported even in Release builds.
    private static let slowCallbackThreshold: UInt64 = 5_000_000 // 5 ms, in ns

    private init() {}

    // MARK: - Lifecycle

    /// Creates and enables the tap. Fails (returns false) without Accessibility trust.
    @discardableResult
    func start() -> Bool {
        if tap != nil { return true }

        let mask: CGEventMask =
            (1 << CGEventType.keyDown.rawValue) |
            (1 << CGEventType.keyUp.rawValue) |
            (1 << CGEventType.flagsChanged.rawValue)

        guard let tap = CGEvent.tapCreate(
            tap: .cgSessionEventTap,
            place: .headInsertEventTap,
            options: .defaultTap,
            eventsOfInterest: mask,
            callback: hotkeyEngineTapCallback,
            userInfo: Unmanaged.passUnretained(self).toOpaque()
        ) else {
            log.error("CGEvent.tapCreate failed — is Accessibility access granted?")
            return false
        }

        let source = CFMachPortCreateRunLoopSource(kCFAllocatorDefault, tap, 0)
        CFRunLoopAddSource(CFRunLoopGetMain(), source, .commonModes)
        CGEvent.tapEnable(tap: tap, enable: true)

        self.tap = tap
        self.runLoopSource = source
        isRunning = true
        log.info("Event tap started")
        return true
    }

    func stop() {
        guard let tap else { return }
        CGEvent.tapEnable(tap: tap, enable: false)
        if let runLoopSource {
            CFRunLoopRemoveSource(CFRunLoopGetMain(), runLoopSource, .commonModes)
        }
        CFMachPortInvalidate(tap)
        self.tap = nil
        self.runLoopSource = nil
        isRunning = false
        log.info("Event tap stopped")
    }

    // MARK: - Callback handling

    /// macOS disabled the tap (callback too slow, or a user-input disable). Turn it straight back on.
    fileprivate func reenable(after type: CGEventType) {
        guard let tap else { return }
        log.warning("Event tap disabled by \(type == .tapDisabledByTimeout ? "timeout" : "user input", privacy: .public); re-enabling")
        CGEvent.tapEnable(tap: tap, enable: true)
    }

    /// Decides what happens to one event. Return the event to pass it on, or nil to swallow it.
    fileprivate func handle(_ type: CGEventType, _ event: CGEvent) -> Unmanaged<CGEvent>? {
        let start = DispatchTime.now().uptimeNanoseconds

        #if DEBUG
        logEvent(type, event)
        #endif

        let elapsed = DispatchTime.now().uptimeNanoseconds - start
        if elapsed > Self.slowCallbackThreshold {
            log.warning("Slow tap callback: \(Double(elapsed) / 1_000_000, format: .fixed(precision: 2), privacy: .public) ms")
        }
        return Unmanaged.passUnretained(event)
    }

    #if DEBUG
    /// Debug-only event log. Shows keycodes and modifiers, never characters.
    /// Read it in Xcode's console or with:
    /// `log stream --level debug --predicate 'subsystem == "com.clipslots.ClipSlots"'`
    private func logEvent(_ type: CGEventType, _ event: CGEvent) {
        let keyCode = event.getIntegerValueField(.keyboardEventKeycode)
        let isRepeat = event.getIntegerValueField(.keyboardEventAutorepeat) != 0
        let name: String
        switch type {
        case .keyDown: name = "keyDown"
        case .keyUp: name = "keyUp"
        case .flagsChanged: name = "flagsChanged"
        default: name = "type(\(type.rawValue))"
        }
        log.debug("\(name, privacy: .public) keyCode=\(keyCode, privacy: .public) flags=\(Self.describe(event.flags), privacy: .public)\(isRepeat ? " repeat" : "", privacy: .public)")
    }

    private static func describe(_ flags: CGEventFlags) -> String {
        var parts: [String] = []
        if flags.contains(.maskCommand) { parts.append("⌘") }
        if flags.contains(.maskShift) { parts.append("⇧") }
        if flags.contains(.maskAlternate) { parts.append("⌥") }
        if flags.contains(.maskControl) { parts.append("⌃") }
        if flags.contains(.maskSecondaryFn) { parts.append("fn") }
        return parts.isEmpty ? "-" : parts.joined()
    }
    #endif
}

/// C callback for the tap. `userInfo` is an unretained `HotkeyEngine`.
private func hotkeyEngineTapCallback(
    proxy: CGEventTapProxy,
    type: CGEventType,
    event: CGEvent,
    userInfo: UnsafeMutableRawPointer?
) -> Unmanaged<CGEvent>? {
    guard let userInfo else { return Unmanaged.passUnretained(event) }
    let engine = Unmanaged<HotkeyEngine>.fromOpaque(userInfo).takeUnretainedValue()

    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        engine.reenable(after: type)
        return Unmanaged.passUnretained(event)
    }

    // Our own synthetic events (KeySynth) always pass straight through.
    if event.getIntegerValueField(.eventSourceUserData) == KeySynth.marker {
        return Unmanaged.passUnretained(event)
    }

    return engine.handle(type, event)
}
