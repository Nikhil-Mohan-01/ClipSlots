import AppKit
import Combine
import os

/// Saves slots to disk and loads them back at launch (opt-in, see `AppSettings.persistSlots`).
///
/// Layout: one binary property list per filled slot, `slot-1.plist` … `slot-10.plist`, in
/// `~/Library/Application Support/ClipSlots/`. The folder is owner-only (0700) and files 0600.
/// Concealed/transient clipboard content (password managers) never reaches a slot, so it's
/// never written here.
///
/// Only slots that changed are rewritten, on a background queue.
final class Persistence {
    static let shared = Persistence(directory: Persistence.defaultDirectory)

    static var defaultDirectory: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ClipSlots", isDirectory: true)
    }

    let directory: URL

    private let log = Logger(subsystem: "com.clipslots.ClipSlots", category: "Persistence")
    private let ioQueue = DispatchQueue(label: "com.clipslots.persistence", qos: .utility)
    /// `savedAt` of the version of each slot that's on disk (nil = no file).
    private var written: [Int: Date] = [:]
    private var cancellables: Set<AnyCancellable> = []

    init(directory: URL) {
        self.directory = directory
    }

    /// Loads saved slots into `store` if persistence is on, then keeps disk in sync with
    /// `store` and with the setting (turning it off deletes the files).
    func start(store: SlotStore = .shared, settings: AppSettings = .shared) {
        if settings.persistSlots {
            for (slot, stored) in loadAll() {
                store.load(stored.snapshot, savedAt: stored.savedAt, intoSlot: slot)
                written[slot] = stored.savedAt
            }
        }

        settings.$persistSlots
            .removeDuplicates()
            .dropFirst()
            .sink { [weak self] enabled in
                guard let self else { return }
                if enabled {
                    self.sync(store.slots)
                } else {
                    self.deleteAll()
                }
            }
            .store(in: &cancellables)

        store.$slots
            .dropFirst()
            .debounce(for: .milliseconds(300), scheduler: DispatchQueue.main)
            .sink { [weak self] slots in
                guard settings.persistSlots else { return }
                self?.sync(slots)
            }
            .store(in: &cancellables)
    }

    // MARK: - File format

    struct StoredSlot: Codable {
        static let currentVersion = 1
        var version = currentVersion
        var savedAt: Date
        var snapshot: PasteboardSnapshot
    }

    func fileURL(forSlot slot: Int) -> URL {
        directory.appendingPathComponent("slot-\(slot).plist")
    }

    // MARK: - Writing

    /// Writes slots whose content changed since the last write and deletes files for empty slots.
    func sync(_ slots: [SlotStore.Slot?]) {
        for (index, slot) in slots.enumerated() {
            let number = index + 1
            if let slot {
                guard written[number] != slot.savedAt else { continue }
                written[number] = slot.savedAt
                let stored = StoredSlot(savedAt: slot.savedAt, snapshot: slot.snapshot)
                ioQueue.async { [weak self] in self?.write(stored, slot: number) }
            } else if written[number] != nil {
                written[number] = nil
                let url = fileURL(forSlot: number)
                ioQueue.async { try? FileManager.default.removeItem(at: url) }
            }
        }
    }

    /// Blocks until queued writes and deletes have finished. For tests and app exit.
    func flush() {
        ioQueue.sync {}
    }

    private func write(_ stored: StoredSlot, slot: Int) {
        do {
            try FileManager.default.createDirectory(
                at: directory, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            let encoder = PropertyListEncoder()
            encoder.outputFormat = .binary
            let data = try encoder.encode(stored)
            let url = fileURL(forSlot: slot)
            try data.write(to: url, options: [.atomic])
            try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
        } catch {
            log.error("Couldn't save slot \(slot, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }

    func deleteAll() {
        written.removeAll()
        let directory = directory
        ioQueue.async {
            for slot in SlotStore.slotNumbers {
                try? FileManager.default.removeItem(at: directory.appendingPathComponent("slot-\(slot).plist"))
            }
        }
    }

    // MARK: - Reading

    func loadAll() -> [Int: StoredSlot] {
        var result: [Int: StoredSlot] = [:]
        let decoder = PropertyListDecoder()
        for slot in SlotStore.slotNumbers {
            let url = fileURL(forSlot: slot)
            guard let data = try? Data(contentsOf: url) else { continue }
            do {
                let stored = try decoder.decode(StoredSlot.self, from: data)
                guard stored.version <= StoredSlot.currentVersion else { continue }
                result[slot] = stored
            } catch {
                log.error("Couldn't read slot \(slot, privacy: .public): \(error.localizedDescription, privacy: .public)")
            }
        }
        return result
    }
}

// MARK: - Codable snapshots

extension PasteboardSnapshot: Codable {
    private enum CodingKeys: String, CodingKey { case items }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        items = try container.decode([Item].self, forKey: .items)
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(items, forKey: .items)
    }
}

extension PasteboardSnapshot.Item: Codable {
    private enum CodingKeys: String, CodingKey { case types, data }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        let typeNames = try container.decode([String].self, forKey: .types)
        let dataByName = try container.decode([String: Data].self, forKey: .data)
        types = typeNames.map { NSPasteboard.PasteboardType(rawValue: $0) }
        data = Dictionary(uniqueKeysWithValues: dataByName.map { (NSPasteboard.PasteboardType($0.key), $0.value) })
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(types.map(\.rawValue), forKey: .types)
        try container.encode(Dictionary(uniqueKeysWithValues: data.map { ($0.key.rawValue, $0.value) }), forKey: .data)
    }
}
