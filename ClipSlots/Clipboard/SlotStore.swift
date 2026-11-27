import AppKit
import Combine

/// The 10 numbered clipboards.
///
/// Slots are numbered 1…10 (slot 10 is bound to the `0` key). Main-thread only.
/// Checkpoint 5 keeps it minimal: snapshot + timestamp + a text preview. Thumbnails, file
/// icons and clearing come in Checkpoint 7; persistence in Checkpoint 8.
final class SlotStore: ObservableObject {
    static let shared = SlotStore()
    static let slotNumbers = Array(1...10)

    struct Slot: Equatable {
        let snapshot: PasteboardSnapshot
        let savedAt: Date
        let preview: String
    }

    /// Index 0 holds slot 1, …, index 9 holds slot 10.
    @Published private(set) var slots: [Slot?] = Array(repeating: nil, count: 10)

    init() {}

    subscript(slot: Int) -> Slot? {
        guard Self.slotNumbers.contains(slot) else { return nil }
        return slots[slot - 1]
    }

    func save(_ snapshot: PasteboardSnapshot, toSlot slot: Int) {
        guard Self.slotNumbers.contains(slot) else { return }
        slots[slot - 1] = Slot(snapshot: snapshot, savedAt: Date(), preview: snapshot.previewText)
    }

    func clear(slot: Int) {
        guard Self.slotNumbers.contains(slot) else { return }
        slots[slot - 1] = nil
    }
}

extension PasteboardSnapshot {
    /// A short, single-line description of the contents for the menu.
    var previewText: String {
        let fileURLs = items.compactMap { item -> URL? in
            guard let data = item.data[.fileURL] else { return nil }
            return URL(dataRepresentation: data, relativeTo: nil)
        }
        if fileURLs.count == 1 { return "📄 \(fileURLs[0].lastPathComponent)" }
        if fileURLs.count > 1 { return "📄 \(fileURLs.count) files" }

        if let data = items.first?.data[.string], let text = String(data: data, encoding: .utf8) {
            let line = text
                .split(whereSeparator: \.isNewline)
                .first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                .map { $0.trimmingCharacters(in: .whitespaces) } ?? ""
            if !line.isEmpty {
                return line.count > 40 ? "\"\(line.prefix(40))…\"" : "\"\(line)\""
            }
        }

        let imageTypes: Set<NSPasteboard.PasteboardType> = [.png, .tiff, .init("public.jpeg"), .init("public.heic")]
        if !allTypes.isDisjoint(with: imageTypes) { return "🖼 Image" }
        if allTypes.contains(.rtf) || allTypes.contains(.rtfd) { return "Rich text" }
        if allTypes.contains(.URL) { return "🔗 Link" }
        return "Clipboard data"
    }
}
