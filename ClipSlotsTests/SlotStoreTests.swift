import AppKit
import XCTest
@testable import ClipSlots

final class SlotStoreTests: XCTestCase {
    private func snapshot(_ types: [NSPasteboard.PasteboardType: Data], order: [NSPasteboard.PasteboardType]? = nil) -> PasteboardSnapshot {
        PasteboardSnapshot(items: [.init(types: order ?? Array(types.keys), data: types)])
    }

    private func text(_ string: String) -> PasteboardSnapshot {
        snapshot([.string: Data(string.utf8)])
    }

    // MARK: - Store

    func testSaveClearAndClearAll() {
        let store = SlotStore()
        XCTAssertTrue(store.isEmpty)
        store.save(text("one"), toSlot: 1)
        store.save(text("ten"), toSlot: 10)
        XCTAssertEqual(store[1]?.summary.title, "“one”")
        XCTAssertEqual(store[10]?.summary.title, "“ten”")
        XCTAssertNil(store[2])

        store.clear(slot: 1)
        XCTAssertNil(store[1])
        XCTAssertFalse(store.isEmpty)

        store.clearAll()
        XCTAssertTrue(store.isEmpty)
    }

    func testOutOfRangeSlotsAreIgnored() {
        let store = SlotStore()
        store.save(text("x"), toSlot: 0)
        store.save(text("x"), toSlot: 11)
        XCTAssertTrue(store.isEmpty)
        XCTAssertNil(store[0])
        XCTAssertNil(store[11])
    }

    // MARK: - Summaries

    func testTextTitleUsesFirstNonEmptyLineAndTruncates() {
        let summary = SlotSummary(text("\n   \n  SELECT * FROM users WHERE id IN (1, 2, 3) ORDER BY name\nsecond line"))
        XCTAssertEqual(summary.kind, .text)
        XCTAssertEqual(summary.title, "“SELECT * FROM users WHERE id IN (1, 2, 3…”")
        XCTAssertNil(summary.icon)
        XCTAssertEqual(summary.symbolName, "text.alignleft")
    }

    func testRichText() {
        let summary = SlotSummary(snapshot([.rtf: Data("{\\rtf1 x}".utf8), .string: Data("Bold".utf8)], order: [.rtf, .string]))
        XCTAssertEqual(summary.kind, .richText)
        XCTAssertEqual(summary.title, "“Bold”")
    }

    func testLink() {
        XCTAssertEqual(SlotSummary(text("https://example.com/page")).kind, .link)
        XCTAssertEqual(SlotSummary(text("httpd is a server")).kind, .text)
    }

    func testImageGetsThumbnailAndPixelSize() throws {
        let rep = try XCTUnwrap(NSBitmapImageRep(
            bitmapDataPlanes: nil, pixelsWide: 120, pixelsHigh: 60, bitsPerSample: 8,
            samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
            bytesPerRow: 0, bitsPerPixel: 0))
        let png = try XCTUnwrap(rep.representation(using: .png, properties: [:]))

        let summary = SlotSummary(snapshot([.png: png]))
        XCTAssertEqual(summary.kind, .image(pixelWidth: 120, pixelHeight: 60))
        XCTAssertEqual(summary.title, "Image  120 × 60")
        let icon = try XCTUnwrap(summary.icon)
        XCTAssertEqual(icon.size, SlotSummary.iconSize)
        XCTAssertEqual(icon.representations.first?.pixelsWide, 36, "@2x bitmap, not the original")
    }

    func testFiles() throws {
        let urls = [URL(fileURLWithPath: "/tmp/report.pdf"), URL(fileURLWithPath: "/tmp/notes.txt")]
        let one = SlotSummary(PasteboardSnapshot(items: [
            .init(types: [.fileURL], data: [.fileURL: urls[0].dataRepresentation]),
        ]))
        XCTAssertEqual(one.kind, .files(count: 1))
        XCTAssertEqual(one.title, "report.pdf")
        XCTAssertNotNil(one.icon)

        let two = SlotSummary(PasteboardSnapshot(items: urls.map {
            .init(types: [.fileURL], data: [.fileURL: $0.dataRepresentation])
        }))
        XCTAssertEqual(two.kind, .files(count: 2))
        XCTAssertEqual(two.title, "report.pdf + 1 more")
    }

    func testUnknownData() {
        let summary = SlotSummary(snapshot([.init("com.example.private"): Data([1, 2, 3])]))
        XCTAssertEqual(summary.kind, .other)
        XCTAssertEqual(summary.title, "Clipboard data")
    }
}
