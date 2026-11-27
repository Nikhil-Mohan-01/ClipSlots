# ClipSlots — App Design

A macOS menu bar app that adds 10 numbered clipboards on top of the normal clipboard.

- **⌘C + N** → copy the selection into slot N (and the system clipboard, like normal)
- **⌘V + N** → paste slot N
- **Plain ⌘C / ⌘V** → unchanged, normal behavior
- `1`–`9` map to slots 1–9, `0` maps to slot 10
- No window, no Dock icon — just a status item in the menu bar

---

## 1. Goals & Non-Goals

**Goals**
- Chorded copy/paste that feels instant and never breaks normal ⌘C/⌘V
- Preserve all clipboard types (plain text, rich text, images, files, URLs)
- Lightweight menu bar UI showing what's in each slot
- Optional persistence across restarts

**Non-Goals (v1)**
- Clipboard history beyond the 10 slots
- iCloud sync between Macs
- Mac App Store distribution (event taps need an unsandboxed app)

---

## 2. Core Technical Challenge

**⌘C is easy:** let it pass through untouched. If a digit follows quickly while ⌘ is still held, swallow the digit and save the freshly copied contents into that slot.

**⌘V is the hard part:** an app pastes the instant ⌘V goes down — before we know whether a digit is coming. So ClipSlots **holds ⌘V back** until it knows:

- **Digit arrives while ⌘ is held** → load slot N onto the clipboard, post a synthetic ⌘V, restore the previous clipboard.
- **V released / ~250 ms timeout / ⌘ released, with no digit** → post a normal ⌘V.

Trade-off: normal paste is delayed by about one key press (~80–120 ms). Acceptable, and far more reliable than "paste then undo".

---

## 3. Architecture

```
ClipSlots.app  (LSUIElement = YES → no Dock icon, no window)
├── App/
│   ├── ClipSlotsApp.swift        // SwiftUI MenuBarExtra (macOS 13+)
│   └── MenuView.swift            // 10 slot rows, previews, settings
├── Engine/
│   ├── HotkeyEngine.swift        // CGEventTap + chord state machine
│   ├── KeySynth.swift            // posts synthetic ⌘V, tagged so we ignore it
│   └── KeyCodes.swift            // digit keycodes → slot index
├── Clipboard/
│   ├── PasteboardSnapshot.swift  // capture/restore ALL types (rtf, png, files…)
│   ├── SlotStore.swift           // @Observable, 10 slots
│   └── Persistence.swift         // ~/Library/Application Support/ClipSlots/
└── System/
    ├── Permissions.swift         // AXIsProcessTrustedWithOptions + onboarding
    └── LoginItem.swift           // SMAppService.mainApp
```

### Module responsibilities

| Module | Responsibility |
|---|---|
| `HotkeyEngine` | Owns the `CGEventTap`, runs the chord state machine, decides pass / swallow / synthesize |
| `KeySynth` | Posts synthetic key events tagged with a marker in `eventSourceUserData` |
| `PasteboardSnapshot` | Deep-copies every item and every type on `NSPasteboard.general`; writes them back |
| `SlotStore` | 10 optional snapshots + metadata (preview text, thumbnail, timestamp); observable for UI |
| `Persistence` | Saves/loads slots to disk (opt-in), skips concealed content |
| `Permissions` | Checks Accessibility trust, drives onboarding, re-checks on app activation |
| `LoginItem` | Launch at login via `SMAppService.mainApp` |
| `MenuView` | Status menu UI |

---

## 4. Chord State Machine (`HotkeyEngine`)

| State | Event | Action |
|---|---|---|
| `idle` | ⌘ + C down | **pass through**, record `changeCount`, start 400 ms window → `copyArmed` |
| `copyArmed` | digit down, ⌘ held, in window | **swallow digit**, wait for `changeCount` to increase, snapshot → slot N, → `idle` |
| `copyArmed` | ⌘ up / timeout / other key | → `idle` (other key passes through) |
| `idle` | ⌘ + V down | **swallow**, start 250 ms timer → `pasteArmed` |
| `pasteArmed` | digit down, ⌘ held | swallow, perform slot paste, → `idle` |
| `pasteArmed` | V key-repeat | swallow |
| `pasteArmed` | V up / timeout / ⌘ up | post normal ⌘V, → `idle` |
| any | event tagged with our marker | pass through untouched |

Notes:
- ⌘1 (browser tab switching etc.) still works because digits are only captured inside the armed windows.
- If the slot is empty on ⌘V+N: do nothing (optional: system beep / brief icon flash).

### Event tap skeleton

```swift
let mask = (1 << CGEventType.keyDown.rawValue) | (1 << CGEventType.keyUp.rawValue)
         | (1 << CGEventType.flagsChanged.rawValue)

tap = CGEvent.tapCreate(tap: .cgSessionEventTap, place: .headInsertEventTap,
                        options: .defaultTap, eventsOfInterest: CGEventMask(mask),
                        callback: { _, type, event, ctx in
    let engine = Unmanaged<HotkeyEngine>.fromOpaque(ctx!).takeUnretainedValue()
    if type == .tapDisabledByTimeout || type == .tapDisabledByUserInput {
        engine.reenable(); return Unmanaged.passUnretained(event)
    }
    if event.getIntegerValueField(.eventSourceUserData) == KeySynth.marker {
        return Unmanaged.passUnretained(event)          // our own synthetic event
    }
    return engine.handle(type, event)                   // nil = swallow
}, userInfo: Unmanaged.passUnretained(self).toOpaque())
```

Keep the callback fast; dispatch pasteboard work to the main queue. Slow callbacks get the tap disabled by macOS.

---

## 5. Clipboard Handling

### Copy into slot N
1. ⌘C passes through; app performs its normal copy.
2. Digit detected → poll `NSPasteboard.general.changeCount` (every ~10 ms, max ~300 ms) until it increments.
3. `PasteboardSnapshot.capture()` → store in slot N.
4. Optional setting: restore the previous system clipboard so slot copies don't overwrite it.

### Paste from slot N
1. `saved = PasteboardSnapshot.capture()`
2. Write slot N to `NSPasteboard.general`
3. Post ⌘V down + up (tagged with marker)
4. After ~200 ms (configurable), restore `saved`

### Snapshot format
- For each `NSPasteboardItem`: dictionary of `NSPasteboard.PasteboardType → Data`
- Skip content marked `org.nspasteboard.ConcealedType` or `org.nspasteboard.TransientType` (password managers)
- Cap slot size (e.g. 50 MB) to avoid huge memory use

---

## 6. Menu Bar UI

- **Icon:** template image (adapts to light/dark). Start with SF Symbol `doc.on.clipboard`; later a custom icon, optionally badged with the last-used slot number.
- **Menu rows:** `⌘1 · "SELECT * FROM users…"` with thumbnails for images, file icons for files; empty slots shown dimmed.
- **Click a row** → put that slot on the system clipboard. **⌥-click** → clear slot.
- **Footer:** Clear all · Settings · Launch at login · Quit.

### Settings
- Copy window (default 400 ms)
- Paste hold timeout (default 250 ms)
- Clipboard restore delay (default 200 ms)
- Restore system clipboard after slot copy (on/off)
- Persist slots to disk (on/off)
- Launch at login (on/off)

---

## 7. Edge Cases

- **Keyboard layouts:** match C/V by character (layout-aware), match digits by keycode (18–29) since the number row is stable.
- **Secure Input** (password fields, some terminals): tap receives nothing; normal ⌘C/⌘V still work because nothing is intercepted.
- **Tap disabled by timeout:** re-enable immediately in the callback.
- **Slow apps** (Electron etc.) reading the pasteboard late: configurable restore delay.
- **Copy with no selection:** `changeCount` never increments → abort silently, leave slot unchanged.
- **Accessibility revoked while running:** detect, show warning state in menu icon, re-prompt.

---

## 8. Permissions & Distribution

- Requires **Accessibility** permission (`AXIsProcessTrustedWithOptions`) for an active event tap and synthetic events.
- App **not sandboxed** → distribute outside the Mac App Store with Developer ID signing + notarization.
- First-launch onboarding popover with a button that opens System Settings → Privacy & Security → Accessibility.
- `Info.plist`: `LSUIElement = YES`.

---

## 9. Progress Checkpoints

### Checkpoint 0 — Project setup
- [ ] Create Xcode project (macOS App, SwiftUI, macOS 13+ target)
- [ ] Set `LSUIElement = YES`
- [ ] Disable App Sandbox
- [ ] Add folder structure from §3

### Checkpoint 1 — Menu bar shell
- [ ] `MenuBarExtra` with template icon
- [ ] Static menu with 10 placeholder rows + Quit
- [ ] Confirm no Dock icon, no window

### Checkpoint 2 — Permissions
- [ ] `Permissions.swift` checks Accessibility trust
- [ ] Onboarding popover + "Open System Settings" button
- [ ] Re-check trust when app becomes active

### Checkpoint 3 — Event tap logging
- [ ] Create `CGEventTap`, log keyDown/keyUp/flagsChanged
- [ ] Handle `tapDisabledByTimeout` re-enable
- [ ] Verify the tap passes all events through with no lag

### Checkpoint 4 — Pasteboard snapshots
- [ ] `PasteboardSnapshot.capture()` / `.restore()` for all types
- [ ] Test round-trip: plain text, rich text, image, Finder files
- [ ] Skip concealed/transient types

### Checkpoint 5 — Copy chord (⌘C + N)
- [ ] `copyArmed` state + 400 ms window
- [ ] Swallow digit, wait for `changeCount`, save to slot
- [ ] Plain ⌘C still works identically
- [ ] ⌘1 tab switching still works outside the window

### Checkpoint 6 — Paste chord (⌘V + N)
- [ ] Swallow ⌘V, `pasteArmed` state + timeout
- [ ] `KeySynth` posts tagged ⌘V; tap ignores tagged events
- [ ] Slot paste with clipboard restore
- [ ] Plain ⌘V fallback on V-up / timeout / ⌘-up
- [ ] Swallow V key-repeat while armed
- [ ] Test in: TextEdit, Safari, Chrome, VS Code, Terminal, Slack/Electron app

### Checkpoint 7 — Live menu UI
- [ ] `SlotStore` observable, menu rows show previews/thumbnails
- [ ] Click row → load to system clipboard; ⌥-click → clear
- [ ] Clear all
- [ ] Empty-slot feedback (beep or icon flash)

### Checkpoint 8 — Settings & persistence
- [ ] Settings view with timings and toggles from §6
- [ ] Persist slots to Application Support (opt-in)
- [ ] Launch at login via `SMAppService`

### Checkpoint 9 — Polish & edge cases
- [ ] Layout-aware C/V detection (test Dvorak, AZERTY)
- [ ] Secure Input behavior verified
- [ ] Accessibility-revoked warning state
- [ ] Custom icon (+ optional slot badge)
- [ ] Memory cap per slot

### Checkpoint 10 — Ship
- [ ] Developer ID signing
- [ ] Notarization
- [ ] DMG or zip release
- [ ] README with install + permission instructions
