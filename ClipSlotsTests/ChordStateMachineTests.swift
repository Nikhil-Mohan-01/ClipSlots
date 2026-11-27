import CoreGraphics
import XCTest
@testable import ClipSlots

final class ChordStateMachineTests: XCTestCase {
    private var machine = ChordStateMachine()
    private let ms: UInt64 = 1_000_000

    override func setUp() {
        super.setUp()
        machine = ChordStateMachine()
    }

    // MARK: - Event helpers

    private let cmd = CGEventFlags.maskCommand
    private let key2: Int64 = 19
    private let key0: Int64 = 29

    private func down(_ key: Int64, _ flags: CGEventFlags, at t: UInt64, repeat isRepeat: Bool = false) -> ChordStateMachine.Output {
        machine.handle(KeyEvent(kind: .keyDown, keyCode: key, flags: flags, isRepeat: isRepeat, time: t * ms))
    }

    private func up(_ key: Int64, _ flags: CGEventFlags, at t: UInt64) -> ChordStateMachine.Output {
        machine.handle(KeyEvent(kind: .keyUp, keyCode: key, flags: flags, time: t * ms))
    }

    private func flags(_ flags: CGEventFlags, at t: UInt64) -> ChordStateMachine.Output {
        machine.handle(KeyEvent(kind: .flagsChanged, keyCode: 55, flags: flags, time: t * ms))
    }

    // MARK: - KeyCodes

    func testDigitKeycodesMapToSlots() {
        let expected: [Int64: Int] = [18: 1, 19: 2, 20: 3, 21: 4, 23: 5, 22: 6, 26: 7, 28: 8, 25: 9, 29: 10]
        for (code, slot) in expected {
            XCTAssertEqual(KeyCodes.slot(forKeyCode: code), slot)
        }
        XCTAssertNil(KeyCodes.slot(forKeyCode: KeyCodes.c))
        XCTAssertNil(KeyCodes.slot(forKeyCode: 24)) // "=" sits between the digits but isn't one
    }

    // MARK: - Copy chord

    func testCopyChordSwallowsDigitAndSavesSlot() {
        XCTAssertEqual(down(KeyCodes.c, cmd, at: 0), .init(pass: true, effect: .copyStarted))
        XCTAssertEqual(up(KeyCodes.c, cmd, at: 50), .pass)
        XCTAssertEqual(down(key2, cmd, at: 120), .init(pass: false, effect: .copyToSlot(2)))
        XCTAssertEqual(up(key2, cmd, at: 180), .swallow, "keyUp of a swallowed digit is swallowed too")
        XCTAssertEqual(machine.state, .idle)
    }

    func testZeroIsSlotTen() {
        _ = down(KeyCodes.c, cmd, at: 0)
        XCTAssertEqual(down(key0, cmd, at: 100).effect, .copyToSlot(10))
    }

    func testPlainCommandCIsUntouched() {
        XCTAssertTrue(down(KeyCodes.c, cmd, at: 0).pass)
        XCTAssertTrue(up(KeyCodes.c, cmd, at: 60).pass)
        XCTAssertTrue(flags([], at: 100).pass)
        XCTAssertEqual(machine.state, .idle)
    }

    func testCommandDigitOutsideWindowPassesThrough() {
        // ⌘2 with no ⌘C before it: browser tab switching must still work.
        XCTAssertEqual(down(key2, cmd, at: 0), .pass)

        // ⌘C, then a digit after the 400 ms window.
        _ = down(KeyCodes.c, cmd, at: 1000)
        XCTAssertEqual(down(key2, cmd, at: 1401), .pass)
        XCTAssertEqual(up(key2, cmd, at: 1450), .pass)
    }

    func testDigitAtEdgeOfWindowStillCounts() {
        _ = down(KeyCodes.c, cmd, at: 0)
        XCTAssertEqual(down(key2, cmd, at: 400).effect, .copyToSlot(2))
    }

    func testReleasingCommandDisarms() {
        _ = down(KeyCodes.c, cmd, at: 0)
        _ = flags([], at: 50)
        XCTAssertEqual(down(key2, [], at: 100), .pass)
        _ = flags(cmd, at: 150)
        XCTAssertEqual(down(key2, cmd, at: 200), .pass, "⌘ was released, so this is a plain ⌘2")
    }

    func testOtherKeyDisarmsAndPasses() {
        _ = down(KeyCodes.c, cmd, at: 0)
        XCTAssertEqual(down(KeyCodes.v, cmd, at: 50), .pass)
        XCTAssertEqual(down(key2, cmd, at: 100), .pass)
    }

    func testExtraModifiersAreIgnored() {
        // ⌘⇧C is a different shortcut.
        XCTAssertEqual(down(KeyCodes.c, [.maskCommand, .maskShift], at: 0), .pass)
        XCTAssertEqual(down(key2, cmd, at: 50), .pass)

        // ⌘C then ⌥⌘2 is not a slot chord.
        _ = down(KeyCodes.c, cmd, at: 100)
        XCTAssertEqual(down(key2, [.maskCommand, .maskAlternate], at: 150), .pass)
    }

    func testCapsLockDoesNotBreakTheChord() {
        let cmdCaps: CGEventFlags = [.maskCommand, .maskAlphaShift]
        XCTAssertEqual(down(KeyCodes.c, cmdCaps, at: 0).effect, .copyStarted)
        XCTAssertEqual(down(key2, cmdCaps, at: 100).effect, .copyToSlot(2))
    }

    func testHeldDigitRepeatsAreSwallowed() {
        _ = down(KeyCodes.c, cmd, at: 0)
        _ = down(key2, cmd, at: 100)
        XCTAssertEqual(down(key2, cmd, at: 600, repeat: true), .swallow)
        XCTAssertEqual(down(key2, cmd, at: 650, repeat: true), .swallow)
        XCTAssertEqual(up(key2, cmd, at: 700), .swallow)
        XCTAssertEqual(down(key2, cmd, at: 800), .pass, "after release, ⌘2 is ordinary again")
    }

    func testCommandCRepeatDoesNotExtendWindow() {
        _ = down(KeyCodes.c, cmd, at: 0)
        XCTAssertEqual(down(KeyCodes.c, cmd, at: 300, repeat: true), .pass)
        XCTAssertEqual(down(key2, cmd, at: 450), .pass, "window still counts from the first ⌘C")
    }

    func testSecondCommandCRearms() {
        _ = down(KeyCodes.c, cmd, at: 0)
        _ = up(KeyCodes.c, cmd, at: 50)
        XCTAssertEqual(down(KeyCodes.c, cmd, at: 380).effect, .copyStarted)
        XCTAssertEqual(down(key2, cmd, at: 700).effect, .copyToSlot(2))
    }

    func testMissedKeyUpDoesNotSwallowNextPress() {
        _ = down(KeyCodes.c, cmd, at: 0)
        _ = down(key2, cmd, at: 100)
        // keyUp never arrives (e.g. tap briefly disabled). A fresh press must not be eaten.
        XCTAssertEqual(down(key2, cmd, at: 2000), .pass)
    }
}
