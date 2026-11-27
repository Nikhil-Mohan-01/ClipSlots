import AppKit
import Carbon
import Combine
import CoreGraphics
import os

/// Owns the `CGEventTap` that sees every key event in the login session.
///
/// Each event goes through `ChordStateMachine`, which decides pass or swallow; this class
/// carries out the resulting effects (pasteboard work happens off the callback, on the main
/// queue): ⌘C + N saves the copy into slot N; ⌘V + N pastes slot N.
///
/// Threading: the tap's run loop source is on the main run loop, so the callback and all
/// state here are main-thread only. The callback must stay fast: macOS disables a tap whose
/// callback stalls, and every keystroke on the system waits for it.
final class HotkeyEngine: ObservableObject {
    static let shared = HotkeyEngine()

    /// True while the tap exists and is enabled.
    @Published private(set) var isRunning = false

    /// True while some app has Secure Event Input on (a password field, Terminal's Secure
    /// Keyboard Entry…). macOS then hides keystrokes from the tap, so chords can't work —
    /// plain ⌘C / ⌘V are unaffected because nothing is intercepted.
    @Published private(set) var isSecureInputActive = false
    private var secureInputTimer: Timer?

    private var tap: CFMachPort?
    private var runLoopSource: CFRunLoopSource?

    private var machine = ChordStateMachine()
    private let store: SlotStore = .shared
    private let settings: AppSettings = .shared
    private var settingsCancellable: AnyCancellable?
    private var layoutObserver: NSObjectProtocol?

    /// `NSPasteboard.general.changeCount` when the latest ⌘C passed through.
    private var copyBaselineChangeCount = 0
    /// Bumped for every slot copy so an older, still-polling copy gives up.
    private var copyGeneration = 0

    /// How long to wait for the app to put its copy on the pasteboard (design: ~300 ms).
    private static let copyWaitLimit: TimeInterval = 0.3
    private static let copyPollInterval: TimeInterval = 0.01
    /// After changeCount moves, wait this long for it to stop moving: some apps clear the
    /// pasteboard and write their data in separate steps.
    private static let copySettleTime: TimeInterval = 0.03

    /// How long after a slot paste to put the user's own clipboard back (setting, default 200 ms).
    /// The app has to have read the pasteboard by then; slow (e.g. Electron) apps may need more.
    private var clipboardRestoreDelay: TimeInterval { Double(settings.restoreDelayMs) / 1000 }

    /// For "restore clipboard after slot copy": the clipboard as last seen, refreshed in the
    /// background. ⌘C + N can't read the old clipboard itself, because reading a large clipboard
    /// inside the key callback would stall typing, and after the callback the app has already
    /// replaced it.
    private struct ClipboardCache {
        let changeCount: Int
        /// nil if the clipboard was empty.
        let snapshot: PasteboardSnapshot?
        /// False if the clipboard couldn't be kept (over the size cap): don't restore anything.
        var isKnown = true
    }
    private var clipboardCache: ClipboardCache?
    private var clipboardWatchTimer: Timer?
    private static let clipboardWatchInterval: TimeInterval = 0.25

    /// The user's clipboard, waiting to be put back after a slot paste.
    private struct PendingRestore {
        /// nil if the clipboard was empty.
        let snapshot: PasteboardSnapshot?
        /// changeCount right after we wrote the slot. If it moved, someone else wrote since.
        let changeCountAfterSlotWrite: Int
        let work: DispatchWorkItem
    }
    private var pendingRestore: PendingRestore?

    private let log = Logger(subsystem: "com.clipslots.ClipSlots", category: "HotkeyEngine")

    /// Callbacks slower than this are reported even in Release builds.
    private static let slowCallbackThreshold: UInt64 = 5_000_000 // 5 ms, in ns

    private init() {
        updateShortcutKeys()
        machine = makeMachine()
        layoutObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name(kTISNotifySelectedKeyboardInputSourceChanged as String),
            object: nil, queue: .main
        ) { [weak self] _ in
            self?.updateShortcutKeys()
        }
        settingsCancellable = settings.objectWillChange
            .receive(on: DispatchQueue.main) // objectWillChange fires before the new value is set
            .sink { [weak self] in self?.applySettings() }
    }

    private func makeMachine() -> ChordStateMachine {
        var machine = ChordStateMachine(copyWindow: UInt64(settings.copyWindowMs) * 1_000_000,
                                        pasteHoldTimeout: UInt64(settings.pasteHoldMs) * 1_000_000)
        machine.shortcutKeys = shortcutKeys
        return machine
    }

    private func refreshSecureInput() {
        let active = IsSecureEventInputEnabled()
        guard active != isSecureInputActive else { return }
        isSecureInputActive = active
        log.info("Secure input \(active ? "on: chords paused" : "off", privacy: .public)")
        if active {
            // Key events stop arriving, so a held ⌘V would otherwise wait for its timer and a
            // chord could be left half-done. Start clean when input comes back.
            let output = machine.expire(at: .max)
            output.forEach(perform)
        }
    }

    // MARK: - Keyboard layout

    private var shortcutKeys = KeyboardLayout.ShortcutKeys.ansi

    /// Re-reads which keys type C and V. Called at start and whenever the layout changes.
    private func updateShortcutKeys() {
        let keys = KeyboardLayout.currentShortcutKeys()
        shortcutKeys = keys
        machine.shortcutKeys = keys
        KeySynth.pasteKeyCode = keys.paste
        log.info("Shortcut keys: C=\(keys.copy, privacy: .public) V=\(keys.paste, privacy: .public)")
    }

    private func applySettings() {
        machine.copyWindow = UInt64(settings.copyWindowMs) * 1_000_000
        machine.pasteHoldTimeout = UInt64(settings.pasteHoldMs) * 1_000_000
        if !settings.restoreClipboardAfterSlotCopy {
            clipboardCache = nil
        }
    }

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
        clipboardWatchTimer = Timer.scheduledTimer(withTimeInterval: Self.clipboardWatchInterval, repeats: true) { [weak self] _ in
            self?.refreshClipboardCache()
        }
        secureInputTimer = Timer.scheduledTimer(withTimeInterval: 1.0, repeats: true) { [weak self] _ in
            self?.refreshSecureInput()
        }
        refreshSecureInput()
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
        machine = makeMachine()
        clipboardWatchTimer?.invalidate()
        clipboardWatchTimer = nil
        clipboardCache = nil
        secureInputTimer?.invalidate()
        secureInputTimer = nil
        isSecureInputActive = false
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

        let output = machine.handle(Self.keyEvent(type, event, time: start))
        output.effects.forEach(perform)

        let elapsed = DispatchTime.now().uptimeNanoseconds - start
        if elapsed > Self.slowCallbackThreshold {
            log.warning("Slow tap callback: \(Double(elapsed) / 1_000_000, format: .fixed(precision: 2), privacy: .public) ms")
        }
        return output.pass ? Unmanaged.passUnretained(event) : nil
    }

    private static func keyEvent(_ type: CGEventType, _ event: CGEvent, time: UInt64) -> KeyEvent {
        let kind: KeyEvent.Kind
        switch type {
        case .keyUp: kind = .keyUp
        case .flagsChanged: kind = .flagsChanged
        default: kind = .keyDown
        }
        return KeyEvent(
            kind: kind,
            keyCode: event.getIntegerValueField(.keyboardEventKeycode),
            flags: event.flags,
            isRepeat: event.getIntegerValueField(.keyboardEventAutorepeat) != 0,
            time: time
        )
    }

    // MARK: - Effects

    private func perform(_ effect: ChordStateMachine.Effect) {
        switch effect {
        case .copyStarted:
            // A slot paste's clipboard restore must land before the baseline is taken, or the
            // copy-wait below would mistake the restore for the app's copy.
            restorePendingClipboard()
            // Read synchronously: the app only sees ⌘C after this callback returns, so this is
            // guaranteed to be the value from before its copy.
            copyBaselineChangeCount = NSPasteboard.general.changeCount
        case .copyToSlot(let slot):
            copyGeneration += 1
            let generation = copyGeneration
            let baseline = copyBaselineChangeCount
            DispatchQueue.main.async { [weak self] in
                self?.waitForCopy(intoSlot: slot, baseline: baseline, generation: generation,
                                  deadline: Date().addingTimeInterval(Self.copyWaitLimit))
            }

        case .pasteHeld(let deadline):
            // If no key event arrives, this timer releases the held ⌘V. 1 ms of slack so the
            // machine sees the deadline as passed.
            DispatchQueue.main.asyncAfter(deadline: DispatchTime(uptimeNanoseconds: deadline + 1_000_000)) { [weak self] in
                guard let self else { return }
                self.machine.expire(at: DispatchTime.now().uptimeNanoseconds).forEach(self.perform)
            }

        case .pasteNormal:
            // Posted right away (even from inside the callback) so it stays ahead of later keys.
            restorePendingClipboard()
            KeySynth.postCommandV()

        case .pasteSlot(let slot):
            DispatchQueue.main.async { [weak self] in
                self?.paste(slot: slot)
            }
        }
    }

    // MARK: - Slot paste

    /// Puts slot N on the clipboard, posts ⌘V, then restores the user's clipboard shortly after.
    private func paste(slot: Int) {
        guard let slotSnapshot = store[slot]?.snapshot else {
            log.info("Slot \(slot, privacy: .public) is empty; nothing to paste")
            MenuBarFeedback.shared.slotEmpty()
            return
        }

        let userClipboard: PasteboardSnapshot?
        if let pending = pendingRestore {
            // Back-to-back slot pastes: the clipboard currently holds the previous slot, so keep
            // the user's clipboard that we already saved instead of capturing that.
            pending.work.cancel()
            pendingRestore = nil
            userClipboard = pending.snapshot
        } else {
            // Saved only in memory for a moment, so concealed content and big items are kept too.
            userClipboard = PasteboardSnapshot.capture(maxBytes: .max, skipConcealed: false,
                                                       keepProcessBoundTypes: true).snapshot
        }

        guard slotSnapshot.restore() else {
            log.error("Couldn't write slot \(slot, privacy: .public) to the clipboard")
            userClipboard?.restore()
            return
        }
        let changeCount = NSPasteboard.general.changeCount
        KeySynth.postCommandV()
        MenuBarFeedback.shared.slotPasted(slot)
        log.info("Pasted slot \(slot, privacy: .public)")

        let work = DispatchWorkItem { [weak self] in self?.restorePendingClipboard() }
        pendingRestore = PendingRestore(snapshot: userClipboard, changeCountAfterSlotWrite: changeCount, work: work)
        DispatchQueue.main.asyncAfter(deadline: .now() + clipboardRestoreDelay, execute: work)
    }

    /// Puts the user's clipboard back now, if a slot paste left one waiting.
    private func restorePendingClipboard() {
        guard let pending = pendingRestore else { return }
        pending.work.cancel()
        pendingRestore = nil
        // If something else wrote to the clipboard since our slot write, leave it be.
        guard NSPasteboard.general.changeCount == pending.changeCountAfterSlotWrite else { return }
        if let snapshot = pending.snapshot {
            snapshot.restore()
        } else {
            NSPasteboard.general.clearContents()
        }
        if settings.restoreClipboardAfterSlotCopy {
            clipboardCache = ClipboardCache(changeCount: NSPasteboard.general.changeCount, snapshot: pending.snapshot)
        }
    }

    // MARK: - Restore after slot copy

    /// Background tick: re-snapshot the clipboard when it changes, if the setting is on.
    private func refreshClipboardCache() {
        guard settings.restoreClipboardAfterSlotCopy,
              pendingRestore == nil // the clipboard holds a slot right now, not the user's content
        else { return }
        let changeCount = NSPasteboard.general.changeCount
        guard clipboardCache?.changeCount != changeCount else { return }
        // Pointers into the source app are dropped: by the time this is put back, that app's
        // latest copy is the slot copy, so they'd point at the wrong thing.
        switch PasteboardSnapshot.capture(skipConcealed: false) {
        case .captured(let snapshot):
            clipboardCache = ClipboardCache(changeCount: changeCount, snapshot: snapshot)
        case .empty, .concealed:
            clipboardCache = ClipboardCache(changeCount: changeCount, snapshot: nil)
        case .tooLarge:
            clipboardCache = ClipboardCache(changeCount: changeCount, snapshot: nil, isKnown: false)
        }
    }

    /// After ⌘C + N saved the copy: put back what was on the clipboard before that ⌘C.
    private func restoreClipboardFromBeforeCopy() {
        guard let cache = clipboardCache, cache.isKnown, cache.changeCount == copyBaselineChangeCount else {
            // The clipboard changed in the moment before ⌘C and the background copy is stale.
            log.info("Previous clipboard not known; leaving the new copy on the clipboard")
            return
        }
        if let snapshot = cache.snapshot {
            snapshot.restore()
        } else {
            NSPasteboard.general.clearContents()
        }
        clipboardCache = ClipboardCache(changeCount: NSPasteboard.general.changeCount, snapshot: cache.snapshot)
    }

    /// Polls until the app's ⌘C lands on the pasteboard, then snapshots it into `slot`.
    /// If nothing new arrives in time (e.g. nothing was selected), the slot is left unchanged.
    private func waitForCopy(intoSlot slot: Int, baseline: Int, generation: Int,
                             deadline: Date, lastSeen: Int? = nil) {
        guard generation == copyGeneration else { return }
        let current = NSPasteboard.general.changeCount

        if current != baseline, current == lastSeen {
            // Changed, and stable since the last check: the copy is complete.
            saveClipboard(toSlot: slot)
            return
        }
        guard Date() < deadline else {
            if current != baseline {
                saveClipboard(toSlot: slot) // still settling at the deadline; take what's there
            } else {
                log.info("Slot \(slot, privacy: .public) copy: clipboard never changed; slot left unchanged")
            }
            return
        }
        let delay = current != baseline ? Self.copySettleTime : Self.copyPollInterval
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.waitForCopy(intoSlot: slot, baseline: baseline, generation: generation,
                              deadline: deadline, lastSeen: current)
        }
    }

    private func saveClipboard(toSlot slot: Int) {
        switch PasteboardSnapshot.capture() {
        case .captured(let snapshot):
            store.save(snapshot, toSlot: slot)
            MenuBarFeedback.shared.slotSaved(slot)
            if settings.restoreClipboardAfterSlotCopy {
                restoreClipboardFromBeforeCopy()
            }
            log.info("Saved \(snapshot.byteCount, privacy: .public) bytes to slot \(slot, privacy: .public)")
        case .concealed:
            log.info("Slot \(slot, privacy: .public) copy skipped: content is marked concealed/transient")
        case .empty:
            log.info("Slot \(slot, privacy: .public) copy skipped: clipboard is empty")
        case .tooLarge(let bytes):
            log.warning("Slot \(slot, privacy: .public) copy skipped: \(bytes, privacy: .public)+ bytes is over the size cap")
            NSSound.beep()
        }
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
