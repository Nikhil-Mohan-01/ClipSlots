import AppKit
import Carbon
import XCTest
@testable import ClipSlots

/// Uses layouts that ship with macOS (installed even if not enabled by the user).
final class KeyboardLayoutTests: XCTestCase {
    private func keys(_ id: String, file: StaticString = #filePath, line: UInt = #line) throws -> KeyboardLayout.ShortcutKeys {
        let source = try XCTUnwrap(KeyboardLayout.inputSource(id: id), "layout \(id) not installed", file: file, line: line)
        return try XCTUnwrap(KeyboardLayout.shortcutKeys(for: source), file: file, line: line)
    }

    func testUSQwerty() throws {
        XCTAssertEqual(try keys("com.apple.keylayout.US"), .ansi)
    }

    func testDvorakMovesCAndV() throws {
        // Dvorak: C is typed by the QWERTY "I" key, V by the QWERTY "." key.
        XCTAssertEqual(try keys("com.apple.keylayout.Dvorak"),
                       .init(copy: Int64(kVK_ANSI_I), paste: Int64(kVK_ANSI_Period)))
    }

    func testDvorakQwertyCommandUsesQwertyWhileCommandHeld() throws {
        XCTAssertEqual(try keys("com.apple.keylayout.DVORAK-QWERTYCMD"), .ansi)
    }

    func testAzertyKeepsCAndV() throws {
        // AZERTY moves A/Q/Z/W/M, not C or V.
        XCTAssertEqual(try keys("com.apple.keylayout.French"), .ansi)
    }

    func testCurrentLayoutResolves() {
        let current = KeyboardLayout.currentShortcutKeys()
        XCTAssertNotEqual(current.copy, current.paste)
    }

    func testStateMachineUsesLayoutKeys() {
        var machine = ChordStateMachine()
        machine.shortcutKeys = .init(copy: Int64(kVK_ANSI_I), paste: Int64(kVK_ANSI_Period))
        let cmd = CGEventFlags.maskCommand

        // On Dvorak, the ANSI "C" key is not copy...
        XCTAssertEqual(machine.handle(KeyEvent(kind: .keyDown, keyCode: KeyCodes.c, flags: cmd, time: 0)), .pass)
        // ...the key that types C is.
        XCTAssertEqual(machine.handle(KeyEvent(kind: .keyDown, keyCode: Int64(kVK_ANSI_I), flags: cmd, time: 10)).effects,
                       [.copyStarted])
        XCTAssertFalse(machine.handle(KeyEvent(kind: .keyDown, keyCode: Int64(kVK_ANSI_Period), flags: cmd, time: 600_000_000)).pass,
                       "the key that types V holds back paste")
    }
}

final class StatusIconTests: XCTestCase {
    func testIconsAreTemplateAndMenuBarSized() {
        for content in [StatusIcon.Content.grid] + (1...10).map(StatusIcon.Content.slot) {
            let image = StatusIcon.image(content)
            XCTAssertTrue(image.isTemplate)
            XCTAssertEqual(image.size, NSSize(width: 18, height: 18))
            XCTAssertNotNil(image.cgImage(forProposedRect: nil, context: nil, hints: nil))
        }
        XCTAssertTrue(StatusIcon.image(.grid) === StatusIcon.image(.grid), "cached")
    }
}
