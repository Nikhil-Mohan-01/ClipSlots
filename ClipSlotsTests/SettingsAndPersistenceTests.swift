import AppKit
import XCTest
@testable import ClipSlots

final class AppSettingsTests: XCTestCase {
    private var suiteName: String!
    private var defaults: UserDefaults!

    override func setUp() {
        super.setUp()
        suiteName = "ClipSlotsTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    func testDefaults() {
        let settings = AppSettings(defaults: defaults)
        XCTAssertEqual(settings.copyWindowMs, 400)
        XCTAssertEqual(settings.pasteHoldMs, 250)
        XCTAssertEqual(settings.restoreDelayMs, 200)
        XCTAssertFalse(settings.restoreClipboardAfterSlotCopy)
        XCTAssertFalse(settings.persistSlots)
    }

    func testValuesPersistAcrossInstances() {
        let settings = AppSettings(defaults: defaults)
        settings.copyWindowMs = 500
        settings.pasteHoldMs = 300
        settings.restoreDelayMs = 800
        settings.restoreClipboardAfterSlotCopy = true
        settings.persistSlots = true

        let reloaded = AppSettings(defaults: defaults)
        XCTAssertEqual(reloaded.copyWindowMs, 500)
        XCTAssertEqual(reloaded.pasteHoldMs, 300)
        XCTAssertEqual(reloaded.restoreDelayMs, 800)
        XCTAssertTrue(reloaded.restoreClipboardAfterSlotCopy)
        XCTAssertTrue(reloaded.persistSlots)

        reloaded.resetTimings()
        XCTAssertEqual(AppSettings(defaults: defaults).copyWindowMs, 400)
    }

    func testOutOfRangeStoredValuesAreClamped() {
        defaults.set(5, forKey: "pasteHoldMs")
        defaults.set(99_999, forKey: "restoreDelayMs")
        let settings = AppSettings(defaults: defaults)
        XCTAssertEqual(settings.pasteHoldMs, AppSettings.Range.pasteHoldMs.lowerBound)
        XCTAssertEqual(settings.restoreDelayMs, AppSettings.Range.restoreDelayMs.upperBound)
    }
}

final class PersistenceTests: XCTestCase {
    private var directory: URL!

    override func setUp() {
        super.setUp()
        directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("ClipSlotsTests-\(UUID().uuidString)", isDirectory: true)
    }

    override func tearDown() {
        try? FileManager.default.removeItem(at: directory)
        super.tearDown()
    }

    private func richSnapshot() -> PasteboardSnapshot {
        let custom = NSPasteboard.PasteboardType("com.example.private")
        return PasteboardSnapshot(items: [
            .init(types: [.rtf, .string, custom],
                  data: [.rtf: Data("{\\rtf1 Hi}".utf8), .string: Data("Hi".utf8), custom: Data([0, 255])]),
            .init(types: [.fileURL], data: [.fileURL: URL(fileURLWithPath: "/tmp/a.txt").dataRepresentation]),
        ])
    }

    func testSnapshotCodableRoundTripKeepsTypeOrder() throws {
        let snapshot = richSnapshot()
        let data = try PropertyListEncoder().encode(snapshot)
        XCTAssertEqual(try PropertyListDecoder().decode(PasteboardSnapshot.self, from: data), snapshot)
    }

    func testWritesOnlyFilledSlotsAndLoadsThemBack() throws {
        let persistence = Persistence(directory: directory)
        let store = SlotStore()
        store.save(richSnapshot(), toSlot: 1)
        store.save(PasteboardSnapshot(items: [.init(types: [.string], data: [.string: Data("ten".utf8)])]), toSlot: 10)

        persistence.sync(store.slots)
        persistence.flush()

        let files = try FileManager.default.contentsOfDirectory(atPath: directory.path).sorted()
        XCTAssertEqual(files, ["slot-1.plist", "slot-10.plist"])

        // Owner-only permissions.
        let dirPerms = try FileManager.default.attributesOfItem(atPath: directory.path)[.posixPermissions] as? Int
        let filePerms = try FileManager.default.attributesOfItem(atPath: persistence.fileURL(forSlot: 1).path)[.posixPermissions] as? Int
        XCTAssertEqual(dirPerms, 0o700)
        XCTAssertEqual(filePerms, 0o600)

        let loaded = Persistence(directory: directory).loadAll()
        XCTAssertEqual(Set(loaded.keys), [1, 10])
        XCTAssertEqual(loaded[1]?.snapshot, richSnapshot())
        XCTAssertEqual(loaded[1]?.savedAt.timeIntervalSinceReferenceDate ?? 0,
                       store[1]!.savedAt.timeIntervalSinceReferenceDate, accuracy: 0.001)
    }

    func testClearingASlotDeletesItsFile() {
        let persistence = Persistence(directory: directory)
        let store = SlotStore()
        store.save(richSnapshot(), toSlot: 3)
        persistence.sync(store.slots)
        persistence.flush()
        XCTAssertTrue(FileManager.default.fileExists(atPath: persistence.fileURL(forSlot: 3).path))

        store.clear(slot: 3)
        persistence.sync(store.slots)
        persistence.flush()
        XCTAssertFalse(FileManager.default.fileExists(atPath: persistence.fileURL(forSlot: 3).path))
    }

    func testDeleteAll() {
        let persistence = Persistence(directory: directory)
        let store = SlotStore()
        store.save(richSnapshot(), toSlot: 2)
        persistence.sync(store.slots)
        persistence.deleteAll()
        persistence.flush()
        XCTAssertTrue(persistence.loadAll().isEmpty)
    }

    func testCorruptFileIsSkipped() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let persistence = Persistence(directory: directory)
        try Data("not a plist".utf8).write(to: persistence.fileURL(forSlot: 4))
        XCTAssertTrue(persistence.loadAll().isEmpty)
    }
}
