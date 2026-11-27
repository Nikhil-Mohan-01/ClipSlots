import AppKit

/// A deep copy of everything on a pasteboard: every item, and every type within each item.
///
/// Copying raw `Data` per type (rather than reading NSString/NSImage/NSURL objects) keeps
/// rich text, images, Finder files, URLs and app-private types exactly as the source app wrote
/// them, so writing a snapshot back is indistinguishable from the original copy.
struct PasteboardSnapshot: Equatable {
    /// One pasteboard item: its types in the order the source app declared them, plus their data.
    struct Item: Equatable {
        var types: [NSPasteboard.PasteboardType]
        var data: [NSPasteboard.PasteboardType: Data]
    }

    let items: [Item]

    /// Total size of all stored data, in bytes.
    var byteCount: Int {
        items.reduce(0) { total, item in
            total + item.data.values.reduce(0) { $0 + $1.count }
        }
    }

    /// Union of all types across items, for previews and quick checks.
    var allTypes: Set<NSPasteboard.PasteboardType> {
        Set(items.flatMap(\.types))
    }

    // MARK: - Capture

    /// Default per-snapshot size cap (design §5): 50 MB.
    static let defaultMaxBytes = 50 * 1024 * 1024

    /// Markers from nspasteboard.org that apps (password managers, etc.) set on content that
    /// clipboard tools should not keep.
    static let skipMarkers: Set<NSPasteboard.PasteboardType> = [
        NSPasteboard.PasteboardType("org.nspasteboard.ConcealedType"),
        NSPasteboard.PasteboardType("org.nspasteboard.TransientType"),
    ]

    /// Types the pasteboard server derives from other types on its own. They're left out of
    /// snapshots because macOS regenerates them, and writing them back explicitly changes the
    /// item's type order.
    static let synthesizedTypes: Set<NSPasteboard.PasteboardType> = [
        NSPasteboard.PasteboardType("public.utf16-external-plain-text"),
    ]

    enum CaptureResult: Equatable {
        case captured(PasteboardSnapshot)
        /// Nothing on the pasteboard (or nothing readable).
        case empty
        /// Marked concealed or transient; deliberately not captured.
        case concealed
        /// Larger than the size cap; not captured.
        case tooLarge(bytes: Int)

        var snapshot: PasteboardSnapshot? {
            if case .captured(let snapshot) = self { return snapshot }
            return nil
        }
    }

    /// Reads every item and every type from `pasteboard`.
    ///
    /// - Parameter skipConcealed: refuse content marked concealed/transient. Pass false only for
    ///   short-lived in-memory copies, such as saving the user's clipboard during a slot paste.
    static func capture(
        from pasteboard: NSPasteboard = .general,
        maxBytes: Int = defaultMaxBytes,
        skipConcealed: Bool = true
    ) -> CaptureResult {
        guard let pbItems = pasteboard.pasteboardItems, !pbItems.isEmpty else { return .empty }

        if skipConcealed {
            let allTypes = Set(pbItems.flatMap(\.types)).union(pasteboard.types ?? [])
            if !allTypes.isDisjoint(with: skipMarkers) { return .concealed }
        }

        var items: [Item] = []
        var total = 0
        for pbItem in pbItems {
            var item = Item(types: [], data: [:])
            for type in pbItem.types where !synthesizedTypes.contains(type) {
                // data(forType:) also resolves promised (lazily provided) data.
                guard let data = pbItem.data(forType: type) else { continue }
                total += data.count
                if total > maxBytes { return .tooLarge(bytes: total) }
                item.types.append(type)
                item.data[type] = data
            }
            if !item.types.isEmpty { items.append(item) }
        }
        return items.isEmpty ? .empty : .captured(PasteboardSnapshot(items: items))
    }

    // MARK: - Restore

    /// Replaces the contents of `pasteboard` with this snapshot.
    /// Returns false if the pasteboard rejected the write.
    @discardableResult
    func restore(to pasteboard: NSPasteboard = .general) -> Bool {
        pasteboard.clearContents()
        let pbItems: [NSPasteboardItem] = items.map { item in
            let pbItem = NSPasteboardItem()
            for type in item.types {
                if let data = item.data[type] {
                    pbItem.setData(data, forType: type)
                }
            }
            return pbItem
        }
        return pasteboard.writeObjects(pbItems)
    }
}
