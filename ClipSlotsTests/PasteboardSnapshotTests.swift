import AppKit
import XCTest
@testable import ClipSlots

/// Round-trip tests for `PasteboardSnapshot`.
///
/// They use a private, uniquely named pasteboard so running tests never touches the real clipboard.
final class PasteboardSnapshotTests: XCTestCase {
    private var source: NSPasteboard!
    private var target: NSPasteboard!

    override func setUp() {
        super.setUp()
        source = NSPasteboard(name: .init("ClipSlotsTests.source.\(UUID().uuidString)"))
        target = NSPasteboard(name: .init("ClipSlotsTests.target.\(UUID().uuidString)"))
        source.clearContents()
        target.clearContents()
    }

    override func tearDown() {
        source.releaseGlobally()
        target.releaseGlobally()
        super.tearDown()
    }

    /// Captures `source`, restores into `target`, captures `target`, and checks both snapshots match.
    @discardableResult
    private func roundTrip(file: StaticString = #filePath, line: UInt = #line) throws -> PasteboardSnapshot {
        let snapshot = try XCTUnwrap(PasteboardSnapshot.capture(from: source).snapshot, file: file, line: line)
        XCTAssertTrue(snapshot.restore(to: target), file: file, line: line)
        let again = try XCTUnwrap(PasteboardSnapshot.capture(from: target).snapshot, file: file, line: line)
        XCTAssertEqual(snapshot, again, file: file, line: line)
        return snapshot
    }

    // MARK: - Round trips

    func testPlainText() throws {
        source.setString("SELECT * FROM users;", forType: .string)
        try roundTrip()
        XCTAssertEqual(target.string(forType: .string), "SELECT * FROM users;")
    }

    func testRichTextKeepsAllRepresentations() throws {
        let attributed = NSAttributedString(
            string: "Bold text",
            attributes: [.font: NSFont.boldSystemFont(ofSize: 14)]
        )
        let rtf = try attributed.data(
            from: NSRange(location: 0, length: attributed.length),
            documentAttributes: [.documentType: NSAttributedString.DocumentType.rtf]
        )
        source.declareTypes([.rtf, .string], owner: nil)
        source.setData(rtf, forType: .rtf)
        source.setString("Bold text", forType: .string)

        let snapshot = try roundTrip()
        XCTAssertEqual(snapshot.items.count, 1)
        XCTAssertEqual(target.data(forType: .rtf), rtf)
        XCTAssertEqual(target.string(forType: .string), "Bold text")
        // Restored attributed string still carries the bold font.
        let restored = try XCTUnwrap(NSAttributedString(rtf: XCTUnwrap(target.data(forType: .rtf)), documentAttributes: nil))
        let font = restored.attribute(.font, at: 0, effectiveRange: nil) as? NSFont
        XCTAssertTrue(font?.fontDescriptor.symbolicTraits.contains(.bold) ?? false)
    }

    func testImage() throws {
        let png = try Self.makePNG(width: 8, height: 8)
        source.setData(png, forType: .png)

        try roundTrip()
        XCTAssertEqual(target.data(forType: .png), png)
        XCTAssertNotNil(NSImage(pasteboard: target))
    }

    func testMultipleFinderFiles() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let urls = try ["a.txt", "b.txt"].map { name -> URL in
            let url = dir.appendingPathComponent(name)
            try Data(name.utf8).write(to: url)
            return url
        }
        source.writeObjects(urls as [NSURL])

        let snapshot = try roundTrip()
        XCTAssertEqual(snapshot.items.count, 2, "each file is its own pasteboard item")
        let restored = target.readObjects(forClasses: [NSURL.self], options: [.urlReadingFileURLsOnly: true]) as? [URL]
        XCTAssertEqual(restored?.map(\.standardizedFileURL), urls.map(\.standardizedFileURL))
    }

    func testCustomAppTypeIsPreserved() throws {
        let custom = NSPasteboard.PasteboardType("com.example.private-format")
        let payload = Data([0x00, 0xFF, 0x10, 0x20])
        source.declareTypes([custom, .string], owner: nil)
        source.setData(payload, forType: custom)
        source.setString("fallback", forType: .string)

        let snapshot = try roundTrip()
        XCTAssertEqual(snapshot.items.first?.types, [custom, .string], "type order is preserved")
        XCTAssertEqual(target.data(forType: custom), payload)
    }

    func testRestoreReplacesExistingContents() throws {
        source.setString("from slot", forType: .string)
        let snapshot = try XCTUnwrap(PasteboardSnapshot.capture(from: source).snapshot)

        target.setData(try Self.makePNG(width: 2, height: 2), forType: .png)
        snapshot.restore(to: target)
        XCTAssertNil(target.data(forType: .png))
        XCTAssertEqual(target.string(forType: .string), "from slot")
    }

    // MARK: - Things that must not be captured

    func testOfficeInMemoryPointersAreDropped() throws {
        // What Microsoft Word puts on the clipboard (trimmed).
        let dataObject = NSPasteboard.PasteboardType("com.microsoft.DataObject")
        let oleSource = NSPasteboard.PasteboardType("com.microsoft.ole.source.87739.0x105dea5a8")
        let descriptor = NSPasteboard.PasteboardType("com.microsoft.Object-Descriptor")
        let appID = NSPasteboard.PasteboardType("com.microsoft.appbundleid")
        source.declareTypes([descriptor, .rtf, .string, oleSource, dataObject, appID], owner: nil)
        source.setData(Data(count: 148), forType: descriptor)
        source.setData(Data("{\\rtf1 First}".utf8), forType: .rtf)
        source.setString("First", forType: .string)
        source.setData(Data(), forType: oleSource)
        source.setData(Data(count: 16), forType: dataObject)
        source.setString("com.microsoft.Word", forType: appID)

        let slot = try XCTUnwrap(PasteboardSnapshot.capture(from: source).snapshot)
        XCTAssertEqual(slot.items.first?.types, [.rtf, .string, appID])

        // The short-lived copy of the user's clipboard keeps them (still valid at that point).
        let userCopy = try XCTUnwrap(PasteboardSnapshot.capture(from: source, keepProcessBoundTypes: true).snapshot)
        XCTAssertEqual(userCopy.items.first?.types, [descriptor, .rtf, .string, oleSource, dataObject, appID])
    }

    func testEmptyPasteboard() {
        XCTAssertEqual(PasteboardSnapshot.capture(from: source), .empty)
    }

    func testConcealedContentIsSkipped() {
        source.declareTypes([.string, .init("org.nspasteboard.ConcealedType")], owner: nil)
        source.setString("hunter2", forType: .string)
        source.setData(Data(), forType: .init("org.nspasteboard.ConcealedType"))
        XCTAssertEqual(PasteboardSnapshot.capture(from: source), .concealed)
    }

    func testTransientContentIsSkipped() {
        source.declareTypes([.string, .init("org.nspasteboard.TransientType")], owner: nil)
        source.setString("temp", forType: .string)
        source.setData(Data(), forType: .init("org.nspasteboard.TransientType"))
        XCTAssertEqual(PasteboardSnapshot.capture(from: source), .concealed)
    }

    func testSizeCap() {
        source.setData(Data(count: 2_000), forType: .init("com.example.blob"))
        guard case .tooLarge = PasteboardSnapshot.capture(from: source, maxBytes: 1_000) else {
            return XCTFail("expected .tooLarge")
        }
        XCTAssertNotNil(PasteboardSnapshot.capture(from: source, maxBytes: 10_000).snapshot)
    }

    // MARK: - Helpers

    private static func makePNG(width: Int, height: Int) throws -> Data {
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: width, pixelsHigh: height,
            bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
            colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0
        ))
        rep.setColor(.systemRed, atX: 0, y: 0)
        return try XCTUnwrap(rep.representation(using: .png, properties: [:]))
    }
}
