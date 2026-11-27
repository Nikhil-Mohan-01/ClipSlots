# ClipSlots

<img src="ClipSlots/Assets.xcassets/AppIcon.appiconset/icon_128x128@2x.png" width="128" align="right" alt="ClipSlots icon">

Ten numbered clipboards for macOS, on top of the normal one.

| Shortcut | What it does |
|---|---|
| **⌘C** then a number | Copy the selection into that slot (and the clipboard, as usual) |
| **⌘V** then a number | Paste that slot |
| **⌘C** / **⌘V** alone | Exactly what they always do |

Hold ⌘, tap C or V, then tap the number while ⌘ is still down. `1`–`9` are slots 1–9 and `0` is slot 10.

ClipSlots lives in the menu bar. It has no Dock icon and no window.

## Requirements

- macOS 13 Ventura or later (Apple silicon or Intel)
- Accessibility permission (see below)

## Install

1. Download `ClipSlots-<version>.dmg` from [Releases](https://github.com/Nikhil-Mohan-01/ClipSlots/releases).
2. Open it and drag **ClipSlots** into **Applications**.
3. Open ClipSlots from Applications. Its clipboard icon appears in the menu bar.
4. Grant Accessibility access when asked (next section).

To start it automatically, turn on **Launch at Login** in its menu.

## Accessibility permission

ClipSlots watches for ⌘C / ⌘V followed by a number, and sends the paste keystroke when you paste a slot. macOS only allows that for apps you approve under Accessibility.

On first launch a welcome window walks you through it:

1. Click **Open System Settings**.
2. In **Privacy & Security → Accessibility**, turn on **ClipSlots**.
3. The window closes on its own and the menu bar icon switches from ⚠️ to the clipboard.

If you later turn the permission off, ClipSlots stops listening, shows ⚠️ in the menu bar, and asks again. Plain ⌘C / ⌘V keep working either way.

ClipSlots only looks at key events to spot the chords: it doesn't record what you type, and it makes no network connections.

## Using it

The menu shows what's in each slot: text, an image thumbnail, or file icons.

- **Click** a slot to put it on the clipboard.
- **⌥-click** a slot to clear it.
- **Clear All Slots** empties every slot.

The menu bar icon briefly shows the slot number after a ⌘C + number, and beeps with ⓘ if you paste from an empty slot.

After **⌘V + number** your own clipboard comes back automatically, so a slot paste never replaces what you had copied.

### Settings

| Setting | Default | |
|---|---|---|
| Copy window | 400 ms | How long after ⌘C a number still picks a slot |
| Paste hold | 250 ms | How long ⌘V waits for a number. A plain ⌘V goes through as soon as you let go of ⌘ |
| Clipboard restore delay | 200 ms | How long after a slot paste your clipboard comes back |
| Keep my clipboard when copying to a slot | Off | ⌘C + number fills the slot, then puts back what was on the clipboard before |
| Show last used slot in the menu bar | Off | Icon shows the number of the slot you last used |
| Remember slots after quitting | Off | Saves slots to disk (see Privacy) |
| Launch at login | Off | |

## Privacy

- Slots are kept in memory and are cleared when ClipSlots quits, unless **Remember slots after quitting** is on.
- With it on, slots are saved **unencrypted** in `~/Library/Application Support/ClipSlots/` (readable only by your user). Turning it off deletes them.
- Content that password managers mark as concealed or transient ([nspasteboard.org](http://nspasteboard.org)) is never saved to a slot.
- Slots larger than 50 MB are refused (you'll hear a beep).

## Troubleshooting

**Chords do nothing in a password field or Terminal.**
Password fields, and Terminal with *Secure Keyboard Entry* on, hide keystrokes from every app. The ClipSlots menu says "Paused" while that's happening. Plain ⌘C / ⌘V still work.

**A slow app (Slack, other Electron apps) pastes my normal clipboard instead of the slot.**
Raise **Clipboard restore delay** in Settings (try 400–600 ms).

**A number pastes but also switches tabs, or a slot never fills.**
You may be pressing the number after the window closes. Raise **Copy window** or **Paste hold** a little.

**Dvorak, AZERTY and other layouts.**
⌘C / ⌘V follow your keyboard layout, including "Dvorak – QWERTY ⌘". The numbers are the number-row keys in their usual place on every layout.

**Microsoft Office pastes the wrong slot.**
Fixed: Office puts pointers to its own copy buffer on the clipboard, and ClipSlots leaves those out of slots.

## Building from source

Needs Xcode 16 or later.

```bash
git clone https://github.com/Nikhil-Mohan-01/ClipSlots.git
cd ClipSlots
open ClipSlots.xcodeproj
```

Set your team under *Signing & Capabilities*, then Run. Signing with a real certificate (not "Sign to Run Locally") keeps the Accessibility permission across rebuilds.

Run the tests with ⌘U, or:

```bash
xcodebuild -project ClipSlots.xcodeproj -scheme ClipSlots -destination 'platform=macOS' test
```

The design notes are in [docs/CLIPSLOTS_DESIGN.md](docs/CLIPSLOTS_DESIGN.md).

### Making a release

`scripts/release.sh` runs the tests, archives a universal build, signs it with your Developer ID, notarizes and staples it, and writes `dist/ClipSlots-<version>.dmg` and `.zip`.

One-time setup:

1. A **Developer ID Application** certificate (Xcode → Settings → Accounts → Manage Certificates), which needs an Apple Developer Program membership.
2. Notary credentials in the keychain:
   ```bash
   xcrun notarytool store-credentials ClipSlots --apple-id <Apple ID> --team-id <team ID> --password <app-specific password>
   ```

Then:

```bash
scripts/release.sh
```

`scripts/release.sh --dev` makes the same DMG signed with your development certificate and without notarization, for testing on your own Mac.

The app icon is generated by `swift scripts/make-app-icon.swift`.
