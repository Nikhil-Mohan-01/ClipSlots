import AppKit
import Combine

/// The 10 numbered clipboards, plus what the menu shows for each.
///
/// Slots are numbered 1…10 (slot 10 is bound to the `0` key). Main-thread only.
/// Persistence arrives in Checkpoint 8.
final class SlotStore: ObservableObject {
    static let shared = SlotStore()
    static let slotNumbers = Array(1...10)

    struct Slot: Equatable {
        let snapshot: PasteboardSnapshot
        let savedAt: Date
        let summary: SlotSummary
    }

    /// Index 0 holds slot 1, …, index 9 holds slot 10.
    @Published private(set) var slots: [Slot?] = Array(repeating: nil, count: 10)

    init() {}

    var isEmpty: Bool { slots.allSatisfy { $0 == nil } }

    subscript(slot: Int) -> Slot? {
        guard Self.slotNumbers.contains(slot) else { return nil }
        return slots[slot - 1]
    }

    func save(_ snapshot: PasteboardSnapshot, toSlot slot: Int) {
        guard Self.slotNumbers.contains(slot) else { return }
        slots[slot - 1] = Slot(snapshot: snapshot, savedAt: Date(), summary: SlotSummary(snapshot))
    }

    /// Puts a slot back as it was saved earlier (used when loading from disk).
    func load(_ snapshot: PasteboardSnapshot, savedAt: Date, intoSlot slot: Int) {
        guard Self.slotNumbers.contains(slot) else { return }
        slots[slot - 1] = Slot(snapshot: snapshot, savedAt: savedAt, summary: SlotSummary(snapshot))
    }

    func clear(slot: Int) {
        guard Self.slotNumbers.contains(slot) else { return }
        slots[slot - 1] = nil
    }

    func clearAll() {
        slots = Array(repeating: nil, count: 10)
    }
}

/// What a slot holds, worked out once when it's saved: a one-line title and a small icon.
struct SlotSummary: Equatable {
    enum Kind: Equatable {
        case text
        case richText
        case image(pixelWidth: Int, pixelHeight: Int)
        case files(count: Int)
        case link
        case other
    }

    let kind: Kind
    /// Single line, at most ~40 characters of content.
    let title: String
    /// Image thumbnail or file icon (18 × 18 pt). nil for kinds that use an SF Symbol.
    let icon: NSImage?

    static let iconSize = NSSize(width: 18, height: 18)
    static let maxTitleLength = 40

    /// SF Symbol shown when there's no `icon`.
    var symbolName: String {
        switch kind {
        case .text: return "text.alignleft"
        case .richText: return "textformat"
        case .image: return "photo"
        case .files: return "doc"
        case .link: return "link"
        case .other: return "doc.on.clipboard"
        }
    }

    init(_ snapshot: PasteboardSnapshot) {
        let fileURLs = snapshot.items.compactMap { item -> URL? in
            guard let data = item.data[.fileURL] else { return nil }
            return URL(dataRepresentation: data, relativeTo: nil)
        }
        if let first = fileURLs.first {
            kind = .files(count: fileURLs.count)
            title = fileURLs.count == 1
                ? Self.truncate(first.lastPathComponent)
                : "\(Self.truncate(first.lastPathComponent, to: 28)) + \(fileURLs.count - 1) more"
            let workspaceIcon = fileURLs.count == 1
                ? NSWorkspace.shared.icon(forFile: first.path)
                : NSWorkspace.shared.icon(for: .item)
            icon = Self.resized(workspaceIcon)
            return
        }

        if let image = Self.image(in: snapshot) {
            let pixels = Self.pixelSize(of: image)
            kind = .image(pixelWidth: pixels.width, pixelHeight: pixels.height)
            title = pixels.width > 0 ? "Image  \(pixels.width) × \(pixels.height)" : "Image"
            icon = Self.resized(image)
            return
        }

        icon = nil
        if let line = Self.firstLine(of: snapshot) {
            let isLink = snapshot.allTypes.contains(.URL) || (line.hasPrefix("http") && URL(string: line)?.host != nil)
            let isRich = snapshot.allTypes.contains(.rtf) || snapshot.allTypes.contains(.rtfd)
                || snapshot.allTypes.contains(.html)
            kind = isLink ? .link : (isRich ? .richText : .text)
            title = "“\(Self.truncate(line))”"
        } else if snapshot.allTypes.contains(.rtf) || snapshot.allTypes.contains(.rtfd) {
            kind = .richText
            title = "Rich text"
        } else {
            kind = .other
            title = "Clipboard data"
        }
    }

    // MARK: - Helpers

    private static let imageTypes: [NSPasteboard.PasteboardType] = [
        .png, .tiff, .init("public.jpeg"), .init("public.heic"), .init("com.compuserve.gif"),
    ]

    private static func image(in snapshot: PasteboardSnapshot) -> NSImage? {
        for item in snapshot.items {
            for type in imageTypes {
                if let data = item.data[type], let image = NSImage(data: data) { return image }
            }
        }
        return nil
    }

    private static func pixelSize(of image: NSImage) -> (width: Int, height: Int) {
        guard let rep = image.representations.first else { return (0, 0) }
        return (rep.pixelsWide, rep.pixelsHigh)
    }

    private static func firstLine(of snapshot: PasteboardSnapshot) -> String? {
        for item in snapshot.items {
            guard let data = item.data[.string], let text = String(data: data, encoding: .utf8) else { continue }
            let line = text
                .split(whereSeparator: \.isNewline)
                .lazy
                .map { $0.trimmingCharacters(in: .whitespaces) }
                .first { !$0.isEmpty }
            if let line { return line.replacingOccurrences(of: "\t", with: " ") }
        }
        return nil
    }

    static func truncate(_ text: String, to length: Int = maxTitleLength) -> String {
        text.count > length ? "\(text.prefix(length))…" : text
    }

    /// Renders `image` aspect-fit into a small @2x bitmap, so thumbnails line up in the menu
    /// and don't keep the full-size image alive.
    private static func resized(_ image: NSImage) -> NSImage? {
        let target = iconSize
        let source = image.size
        guard source.width > 0, source.height > 0,
              let rep = NSBitmapImageRep(
                bitmapDataPlanes: nil,
                pixelsWide: Int(target.width * 2), pixelsHigh: Int(target.height * 2),
                bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false,
                colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0),
              let context = NSGraphicsContext(bitmapImageRep: rep)
        else { return nil }
        rep.size = target

        let scale = min(target.width / source.width, target.height / source.height)
        let drawn = NSSize(width: source.width * scale, height: source.height * scale)
        let rect = NSRect(x: (target.width - drawn.width) / 2, y: (target.height - drawn.height) / 2,
                          width: drawn.width, height: drawn.height)

        NSGraphicsContext.saveGraphicsState()
        NSGraphicsContext.current = context
        context.imageInterpolation = .high
        image.draw(in: rect, from: .zero, operation: .sourceOver, fraction: 1)
        NSGraphicsContext.restoreGraphicsState()

        let thumbnail = NSImage(size: target)
        thumbnail.addRepresentation(rep)
        return thumbnail
    }
}
