import AppKit
import CryptoKit
import Foundation

/// One entry of the history. `index.json` keeps these fields. `name` is optional: it is in the index only
/// when the user (Rename, or `fmclip add --name`) or the clipboard (class `FOPN`) gave the entry a name.
public struct HistoryEntry: Codable, Identifiable, Hashable, Sendable {
    public let id: String
    public let cls: FMClass
    public var time: String
    /// The automatic title, from the XML.
    public internal(set) var title: String
    /// The version of the title rules that made `title` (Titles.version). Nil for an entry from an earlier version.
    public var titleVersion: Int?
    public let sha256: String
    public let source: String
    public var fmFile: String? = nil
    /// Free text of the user, one or more lines. Nil for no note (see `HistoryStore.cleanNote`).
    public var note: String? = nil
    public var hasNote: Bool { HistoryStore.cleanNote(note) != nil }
    public var name: String?
    /// The folder of the entry, or nil for no folder. Folders are flat.
    public var folder: String? {
        didSet { if folder != oldValue { position = nil } }
    }
    /// Position within a manually arranged group. New arrivals follow its arranged entries.
    public var position: Int? = nil
    /// The one-based sort hint accepted by FOPO and CLI add.
    public var sortHint: Int? {
        guard let position, position >= 0, position < Int.max else { return nil }
        return position + 1
    }
    /// The canonical key of the XML (see Canonical). The duplicate check uses it. Nil for an entry from an earlier
    /// version: the store makes it when it needs it.
    public var canonical: String?
    /// True when the user archived the entry. Nil (not in the index) when the entry is not archived. An entry in an
    /// archived folder is also archived (see `HistoryStore.isArchived`), with no value here.
    public var archived: Bool? = nil
    public var pinned: Bool? = nil
    public var isPinned: Bool { pinned == true }

    /// The title to show: the name if the entry has one, else the automatic title.
    public var displayTitle: String { name ?? title }

    /// The name search of `fmclip find-name`, and a part of the app's toolbar search: true if the shown title
    /// (`displayTitle`) contains the text, in any case. Spaces at the start and at the end of the text do not count.
    /// An empty text matches every entry.
    public func matchesName(_ search: String) -> Bool {
        let text = search.trimmingCharacters(in: .whitespaces)
        return text.isEmpty || displayTitle.localizedCaseInsensitiveContains(text)
    }

    /// True if the note contains the text, in any case. An empty text matches no note.
    public func matchesNote(_ search: String) -> Bool {
        let text = search.trimmingCharacters(in: .whitespaces)
        return !text.isEmpty && note?.localizedCaseInsensitiveContains(text) == true
    }

    /// The search of the app's toolbar: the shown title or the note.
    public func matchesSearch(_ search: String) -> Bool { matchesName(search) || matchesNote(search) }

    /// True when the entry itself is archived (not only its folder).
    public var isArchivedEntry: Bool { archived == true }

    enum CodingKeys: String, CodingKey {
        case id, cls = "class", time, title, titleVersion, sha256, source, name, fmFile, note, folder, canonical, archived, pinned, position
    }
}

/// The record of the last Copy Entry (app) or `restore` (CLI): the file `.last-restore.json` in the history folder.
/// While the clipboard holds this content, a capture of the same content is not a new copy: FileMaker Pro writes the
/// clipboard again when you paste. Then the entry keeps its time and its place.
public struct RestoreRecord: Codable, Equatable, Sendable {
    public let id: String
    public let cls: FMClass
    public let sha256: String
    public let canonical: String?

    enum CodingKeys: String, CodingKey {
        case id, cls = "class", sha256, canonical
    }

    /// True for the same class and the same bytes, or the same canonical XML.
    public func matches(cls: FMClass, sha256: String, canonical: String?) -> Bool {
        guard cls == self.cls else { return false }
        return sha256 == self.sha256 || (canonical != nil && canonical == self.canonical)
    }
}

/// The history on disk: one `<id>.xml` file for each entry, one `index.json` (newest entry first), one
/// `folders.json` (the folder names, also the empty folders) and one `archived-folders.json` (the archived folders).
/// The files are plain, so scripts and agents can read them without the app.
///
/// More than one process can use the same history at the same time (the app and fmclip).
/// Each change takes an exclusive lock on the file `.lock` in the history folder, reads the latest
/// `index.json` and `folders.json`, makes the change, and writes the files atomically. Thus no change is lost.
public final class HistoryStore {
    /// The user default (and launch argument, `-HistoryFolder PATH`) that makes the app use another history folder,
    /// for tests and demos.
    public static let folderOverrideKey = "HistoryFolder"

    /// The history folder of an override value: nil for a missing or blank value (then the app uses `defaultFolder`).
    /// A leading `~` is the home folder. A relative path is relative to the current directory. A pure function.
    public static func folder(override value: String?, home: String = NSHomeDirectory(),
                              currentDirectory: String = FileManager.default.currentDirectoryPath) -> URL? {
        guard var path = value?.trimmingCharacters(in: .whitespacesAndNewlines), !path.isEmpty else { return nil }
        if path == "~" {
            path = home
        } else if path.hasPrefix("~/") {
            path = (home as NSString).appendingPathComponent(String(path.dropFirst(2)))
        }
        if !path.hasPrefix("/") { path = (currentDirectory as NSString).appendingPathComponent(path) }
        return URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL
    }

    public static var defaultFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("fm-object-clip/history", isDirectory: true)
    }

    public let folder: URL
    /// A fixed limit for the uncategorized entries (tests), or nil to use `uncategorizedLimit` from `settings.json`.
    var fixedLimit: Int?
    /// The limit applies to active, unpinned clips in no folder. The oldest eligible clips go first.
    public var limit: Int { fixedLimit ?? settings.uncategorizedLimit }
    public internal(set) var entries: [HistoryEntry] = []
    /// The folders, in the order of the user (new folders at the end). Folders are flat.
    public internal(set) var folders: [String] = []
    /// Separate lists keep the folders.json format compatible with earlier versions.
    public internal(set) var pinnedFolders: [String] = []
    public var displayedFolders: [String] { FolderOrder.pinnedFirst(folders, pinned: Set(pinnedFolders)) }

    public internal(set) var archivedFolders: [String] = []
    /// The messages of the repair at open, for example an `.xml` file with no index entry.
    public private(set) var repairLog: [String] = []

    private var indexURL: URL { folder.appendingPathComponent("index.json") }
    private var hasOrphanedPins = false
    private var pinnedFoldersURL: URL { folder.appendingPathComponent("pinned-folders.json") }
    private var foldersURL: URL { folder.appendingPathComponent("folders.json") }
    private var archivedFoldersURL: URL { folder.appendingPathComponent("archived-folders.json") }
    private var lockURL: URL { folder.appendingPathComponent(".lock") }
    var restoreURL: URL { folder.appendingPathComponent(".last-restore.json") }

    /// - Parameters:
    ///   - limit: a fixed limit for the uncategorized entries. Nil (the default) uses the limit in `settings.json`.
    public init(folder: URL = HistoryStore.defaultFolder, limit: Int? = nil) throws {
        self.folder = folder
        self.fixedLimit = limit
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try withLock { try repair() }
    }

    // MARK: - Lock and reload

    public enum StoreError: Error, LocalizedError {
        case lock(String)

        public var errorDescription: String? {
            switch self {
            case .lock(let path): return "Cannot lock the history (\(path))."
            }
        }
    }

    /// Runs body with the exclusive lock of the history, after a reload of the files on disk.
    /// Do not call a method that locks from inside body: a second lock in the same process waits for ever.
    func withLock<T>(_ body: () throws -> T) throws -> T {
        let fd = open(lockURL.path, O_CREAT | O_RDWR, 0o644)
        guard fd >= 0 else { throw StoreError.lock(lockURL.path) }
        defer { close(fd) }
        guard flock(fd, LOCK_EX) == 0 else { throw StoreError.lock(lockURL.path) }
        defer { flock(fd, LOCK_UN) }
        try reload()
        return try body()
    }

    /// Reads `index.json` and `folders.json` again. The app calls it when another process changed the history.
    /// The files are written atomically, so a read without the lock always gets a complete file.
    public func reload() throws {
        if let data = try? Data(contentsOf: indexURL), !data.isEmpty {
            entries = try JSONDecoder().decode([HistoryEntry].self, from: data)
        } else {
            entries = []
        }
        if let data = try? Data(contentsOf: foldersURL), !data.isEmpty {
            folders = try JSONDecoder().decode([String].self, from: data)
        } else {
            folders = []
        }
        if let data = try? Data(contentsOf: archivedFoldersURL), !data.isEmpty,
           let names = try? JSONDecoder().decode([String].self, from: data) {
            archivedFolders = names.filter { folders.contains($0) }
        } else {
            archivedFolders = []
        }
        hasOrphanedPins = false
        if let data = try? Data(contentsOf: pinnedFoldersURL), !data.isEmpty,
           let names = try? JSONDecoder().decode([String].self, from: data) {
            pinnedFolders = Self.unique(names).filter { folders.contains($0) }
            hasOrphanedPins = pinnedFolders.count != names.count
        } else {
            pinnedFolders = []
        }
    }

    /// Removes the index entries that have no `.xml` file. Logs each `.xml` file that has no index entry, and keeps it.
    private func repair() throws {
        let fm = FileManager.default
        let before = entries.count
        entries.removeAll { !fm.fileExists(atPath: fileURL(for: $0).path) }
        if entries.count != before {
            repairLog.append("removed \(before - entries.count) index entries with no .xml file")
            try saveIndex()
        }
        let known = Set(entries.map { "\($0.id).xml" })
        let files = (try? fm.contentsOfDirectory(atPath: folder.path)) ?? []
        for name in files.sorted() where name.hasSuffix(".xml") && !known.contains(name) {
            repairLog.append("ignored \(name): no index entry")
        }
        // A title from earlier title rules: make it again from the XML (one time for each entry).
        var retitled = false
        for k in entries.indices where (entries[k].titleVersion ?? 1) < Titles.version {
            if let data = try? Data(contentsOf: fileURL(for: entries[k])) {
                entries[k].title = Titles.title(for: entries[k].cls, data: data, time: entries[k].time)
            }
            entries[k].titleVersion = Titles.version
            retitled = true
        }
        if retitled { try saveIndex() }
        // A folder that an entry uses must be in the folder list.
        let missing = Self.unique(entries.compactMap(\.folder)).filter { f in !folders.contains(f) }
        if !missing.isEmpty {
            folders += missing
            try saveFolders()
        }
        for line in repairLog {
            FileHandle.standardError.write(Data("fm-object-clip: \(line)\n".utf8))
        }
    }

    public func fileURL(for entry: HistoryEntry) -> URL {
        folder.appendingPathComponent("\(entry.id).xml")
    }

    // MARK: - Entries

    /// Adds a capture to the history and returns its entry.
    /// If an entry has the same class and the same content, the store adds no file: it moves that entry to the top and
    /// sets its time to now. The same content is the same bytes (sha256), or the same canonical XML (see Canonical):
    /// FileMaker can put one object on the clipboard two times, compact and then pretty-printed. The entry keeps the
    /// bytes of the first capture.
    /// A new name replaces the name of that entry, and a new folder moves that entry to the folder. A capture with
    /// no name or no folder keeps the name or the folder of that entry. A file name or a note fills only a missing one,
    /// so a repeated add never overwrites a note. The store makes the folder if it does not exist.
    /// For a capture from the clipboard, a folder with the name of the uncategorized group is no folder (see
    /// `isUncategorizedLabel`).
    @discardableResult
    public func add(_ data: Data, cls: FMClass, name: String? = nil, fmFile: String? = nil, note: String? = nil,
                    folder: String? = nil, order: Int? = nil, source: String = "clipboard", now: Date = Date()) throws -> HistoryEntry {
        try addWithResult(data, cls: cls, name: name, fmFile: fmFile, note: note, folder: folder, order: order, source: source,
                          now: now).entry
    }

    /// A restore rewrite returns the existing entry without recording a capture.
    package func addWithResult(_ data: Data, cls: FMClass, name: String?, fmFile: String? = nil, note: String? = nil,
                               folder: String?, order: Int?, source: String = "clipboard", now: Date = Date()) throws -> (entry: HistoryEntry, recorded: Bool) {
        try withLock {
            let time = Self.isoTime(now)
            let hash = Self.sha256(data)
            let key = Canonical.key(for: data)
            let position = order.flatMap { $0 > 0 ? $0 - 1 : nil }
            let name = Self.cleanName(name)
            let fmFile = Self.cleanFile(fmFile)
            let note = Self.cleanNote(note)
            var folderName = Self.cleanName(folder)
            if source == "clipboard", let f = folderName, isUncategorizedLabel(f) { folderName = nil }
            if source == "clipboard", name == nil, fmFile == nil, folderName == nil, position == nil, let restore = lastRestore(),
               restore.matches(cls: cls, sha256: hash, canonical: key),
               let i = duplicateIndex(cls: cls, sha256: hash, canonical: key) {
                // The clipboard still holds an entry that the app or the CLI put there (Copy Entry, restore).
                // FileMaker Pro writes it again, for example when you paste. The entry keeps its time and its place.
                return (entries[i], false)
            }
            if source == "clipboard" { forgetRestore() }  // other contents are on the clipboard now
            let folder = try folderName.map(makeFolderUnlocked)
            if let i = duplicateIndex(cls: cls, sha256: hash, canonical: key) {
                var entry = entries.remove(at: i)
                entry.time = time
                if entry.fmFile == nil { entry.fmFile = fmFile }
                if entry.note == nil { entry.note = note }
                if let name { entry.name = name }
                if let folder { entry.folder = folder }
                if let position { entry.position = position }
                // A new capture always shows in the main list: the entry and its folder are not archived now.
                entry.archived = nil
                try unarchiveFolderUnlocked(entry.folder)
                entries.insert(entry, at: 0)
                trimToLimit()
                try saveIndex()
                return (entry, true)
            }
            try unarchiveFolderUnlocked(folder)
            let entry = HistoryEntry(id: Self.makeID(now), cls: cls, time: time,
                                     title: Titles.title(for: cls, data: data, time: time), titleVersion: Titles.version,
                                     sha256: hash, source: source, fmFile: fmFile, note: note, name: name, folder: folder,
                                     position: position, canonical: key)
            try data.write(to: fileURL(for: entry), options: .atomic)
            entries.insert(entry, at: 0)
            trimToLimit()
            try saveIndex()
            return (entry, true)
        }
    }

    /// The index of the entry with the same class and the same bytes or the same canonical XML. For an entry with no
    /// canonical key (from an earlier version), the store makes the key from its file. Call it under the lock.
    func duplicateIndex(cls: FMClass, sha256: String, canonical key: String?) -> Int? {
        if let i = entries.firstIndex(where: { $0.cls == cls && $0.sha256 == sha256 }) { return i }
        guard let key else { return nil }
        for i in entries.indices where entries[i].cls == cls {
            if entries[i].canonical == nil, let data = try? data(for: entries[i]) {
                entries[i].canonical = Canonical.key(for: data)  // saved with the next write of the index
            }
            if entries[i].canonical == key { return i }
        }
        return nil
    }

    /// The canonical key of an entry: from the index, else from its file.
    public func canonicalKey(for entry: HistoryEntry) -> String? {
        entry.canonical ?? (try? data(for: entry)).flatMap(Canonical.key)
    }

    /// Puts back an entry that was deleted (Undo), with its id, time, name, folder and bytes.
    /// It goes to its place by time. The store makes its folder again if necessary. Nothing happens if the id exists.
    @discardableResult
    public func insert(_ entry: HistoryEntry, data: Data) throws -> HistoryEntry {
        try insert([(entry, data)]).first ?? entry
    }

    /// Puts back many deleted entries in one change (Undo of a bulk delete).
    @discardableResult
    public func insert(_ items: [(HistoryEntry, Data)]) throws -> [HistoryEntry] {
        try withLock {
            var result: [HistoryEntry] = []
            var foldersChanged = false
            for (entry, data) in items {
                if let existing = entries.first(where: { $0.id == entry.id }) {
                    result.append(existing)
                    continue
                }
                if let f = entry.folder, existingFolder(f) == nil {
                    folders.append(f)
                    foldersChanged = true
                }
                try data.write(to: fileURL(for: entry), options: .atomic)
                let i = entries.firstIndex { $0.time < entry.time } ?? entries.count
                entries.insert(entry, at: i)
                result.append(entry)
            }
            if foldersChanged { try saveFolders() }
            try saveIndex()
            return result
        }
    }

    /// Deletes the oldest uncategorized entries over the limit, and returns them. The limit counts only the entries in
    /// no folder. Call it under the lock.
    /// The entries with an id in `keep` stay (for example the entries that an unarchive just put back).
    @discardableResult
    func trimToLimit(keep: Set<String> = []) -> [HistoryEntry] {
        let indices = trimIndices(keep: keep)
        let gone = indices.map { entries.remove(at: $0) }
        for old in gone { try? FileManager.default.removeItem(at: fileURL(for: old)) }
        return gone
    }

    /// Descending index order, so removal leaves the remaining indices valid.
    private func trimIndices(keep: Set<String>) -> [Int] {
        let excess = uncategorizedCount - limit
        guard excess > 0 else { return [] }
        // Duplicate records share a payload. Trimming one would delete the XML of the other.
        var seen = Set<String>()
        var protected = keep
        for entry in entries where !seen.insert(entry.id).inserted { protected.insert(entry.id) }
        return Array(entries.indices.reversed().lazy.filter { i in
            let entry = self.entries[i]
            return entry.folder == nil && !entry.isArchivedEntry && !entry.isPinned && !protected.contains(entry.id)
        }.prefix(excess))
    }

    /// True if a folder name from the clipboard means the uncategorized group: the name is the label of the group
    /// (Settings) or the default label "Uncategorized", in any case, and no folder has this name. A tool does not know
    /// the label of the user, so it can write "Uncategorized" for no folder. A folder that the user made with this name
    /// stays a folder. Call it under the lock.
    func isUncategorizedLabel(_ name: String) -> Bool {
        guard existingFolder(name) == nil else { return false }
        return [settings.displayName, ClipSettings.defaultUncategorizedName]
            .contains { $0.caseInsensitiveCompare(name) == .orderedSame }
    }

    /// Only active, unpinned entries in no folder count toward the limit.
    /// Archived entries do not count, and the store never deletes them.
    public var uncategorizedCount: Int {
        firstEntryIndices.reduce(0) { count, i in
            let entry = entries[i]
            return count + (entry.folder == nil && !entry.isArchivedEntry && !entry.isPinned ? 1 : 0)
        }
    }

    /// Gives the entry a name. An empty name removes the name, and the entry shows its automatic title again.
    /// The XML file does not change.
    @discardableResult
    public func rename(id: String, to name: String?) throws -> HistoryEntry? {
        let title = Self.cleanName(name)
        return try withLock {
            guard let i = entries.firstIndex(where: { $0.id == id }) else { return nil }
            entries[i].name = title
            try saveIndex()
            return entries[i]
        }
    }

    private static func cleanFile(_ name: String?) -> String? {
        name.flatMap { FMPasteboard.cleanLabel($0, removingSuffix: ".fmp12") }
    }

    /// Changes the name, the FileMaker file and the note of one entry in one write. Nil keeps a value and "" clears it.
    @discardableResult
    public func updateInfo(id: String, name: String? = nil, fmFile: String? = nil, note: String? = nil) throws -> HistoryEntry? {
        try withLock {
            guard let i = entries.firstIndex(where: { $0.id == id }) else { return nil }
            let before = entries[i]
            if let name { entries[i].name = Self.cleanName(name) }
            if let fmFile { entries[i].fmFile = Self.cleanFile(fmFile) }
            if let note { entries[i].note = Self.cleanNote(note) }
            if entries[i] != before { try saveIndex() }
            return entries[i]
        }
    }

    /// An empty file clears it. For a single clip, nil clipName preserves the name and "" clears it.
    @discardableResult
    public func setFileName(ids: Set<String>, name: String?, clipName: String? = nil) throws -> HistoryEntry? {
        guard !ids.isEmpty else { return nil }
        let file = Self.cleanFile(name)
        let title = Self.cleanName(clipName)
        return try withLock {
            var remaining = ids
            var updated: HistoryEntry?
            for i in entries.indices {
                guard remaining.remove(entries[i].id) != nil else { continue }
                entries[i].fmFile = file
                if clipName != nil, ids.count == 1 { entries[i].name = title }
                updated = entries[i]
                if remaining.isEmpty { break }
            }
            if updated != nil { try saveIndex() }
            return updated
        }
    }

    /// Moves an entry to a folder, or to no folder (nil or an empty name). The store makes the folder if it does not exist.
    @discardableResult
    public func move(id: String, to folder: String?) throws -> HistoryEntry? {
        try withLock {
            guard let i = entries.firstIndex(where: { $0.id == id }) else { return nil }
            entries[i].folder = try Self.cleanName(folder).map(makeFolderUnlocked)
            let entry = entries[i]
            trimToLimit(keep: [entry.id])  // a move to no folder never deletes the moved entry
            try saveIndex()
            return entry
        }
    }

    /// Moves many entries to a folder, or to no folder (nil), in one change. Returns the moved entries.
    @discardableResult
    public func move(ids: [String], to folder: String?) throws -> [HistoryEntry] {
        try withLock { try moveUnlocked(ids: ids, to: folder, captureUndo: false).moved }
    }

    /// Capture only placement metadata for surviving entries. Keep XML only for trim victims.
    public struct PlacementUndo {
        fileprivate var previous: [String: Placement] = [:]
        fileprivate var previousPins: [String: Bool] = [:]
        fileprivate var trimmed: [(entry: HistoryEntry, data: Data, index: Int)] = []
        fileprivate var generation: String?
        public var isEmpty: Bool { previous.isEmpty && previousPins.isEmpty && trimmed.isEmpty }
    }

    fileprivate struct Placement: Equatable {
        let folder: String?
        let position: Int?

        init(_ entry: HistoryEntry) {
            folder = entry.folder
            position = entry.position
        }
    }

    public func moveWithUndo(ids: [String], to folder: String?) throws -> PlacementUndo {
        try withLock { try moveUnlocked(ids: ids, to: folder, captureUndo: true).undo }
    }

    // The sidebar shows only the first record for each ID. Keep later records intact on drop and undo.
    private var firstEntryIndices: [Int] {
        var seen = Set<String>()
        return entries.indices.filter { seen.insert(entries[$0].id).inserted }
    }

    private func moveUnlocked(ids: [String], to folder: String?, captureUndo: Bool) throws
        -> (moved: [HistoryEntry], undo: PlacementUndo) {
        let target = try Self.cleanName(folder).map(makeFolderUnlocked)
        let wanted = Set(ids)
        var undo = PlacementUndo()
        var moved: [HistoryEntry] = []
        for i in firstEntryIndices where wanted.contains(entries[i].id) {
            if captureUndo, entries[i].folder != target { undo.previous[entries[i].id] = Placement(entries[i]) }
            entries[i].folder = target
            moved.append(entries[i])
        }
        guard !moved.isEmpty else { return ([], undo) }
        if captureUndo {
            try savePlacement(&undo, keep: wanted)
        } else {
            trimToLimit(keep: wanted)
            try saveIndex()
        }
        return (moved, undo)
    }

    /// Save the new index before unlinking any payload. Capture under the same lock as the edit.
    private func savePlacement(_ undo: inout PlacementUndo, keep: Set<String>, trim: Bool = true) throws {
        undo.generation = generation
        do {
            let indices = trim ? trimIndices(keep: keep) : []
            for i in indices {
                let entry = entries[i]
                undo.trimmed.append((entry, try data(for: entry), i))
            }
            for i in indices { entries.remove(at: i) }
            try saveIndex()
        } catch {
            try? reload()
            throw error
        }
        for item in undo.trimmed { try? FileManager.default.removeItem(at: fileURL(for: item.entry)) }
    }

    /// Apply Undo or Redo to the current history and capture its inverse. A later rename,
    /// recapture, archive, or deletion by another writer is not rolled back.
    public func restorePlacement(_ undo: PlacementUndo, keeping ids: Set<String>) throws -> PlacementUndo {
        try withLock {
            var inverse = PlacementUndo()
            guard undo.generation == generation else { return inverse }
            var written: [URL] = []
            do {
                for item in undo.trimmed.reversed() where entry(id: item.entry.id) == nil {
                    let url = fileURL(for: item.entry)
                    try item.data.write(to: url, options: [.atomic])
                    written.append(url)
                    // At equal timestamps keep the old index when possible.
                    let first = entries.firstIndex { $0.time <= item.entry.time } ?? entries.count
                    let end = entries.firstIndex { $0.time < item.entry.time } ?? entries.count
                    entries.insert(item.entry, at: min(max(first, item.index), end))
                }
                if !undo.previousPins.isEmpty {
                    let pins = try applyPins(undo.previousPins, requireAll: false)
                    // The changed clip may have disappeared while a different trim victim was restored.
                    if pins.isEmpty && !written.isEmpty { try savePlacement(&inverse, keep: []) }
                    return pins.isEmpty ? inverse : pins
                }
                for i in firstEntryIndices {
                    let entry = entries[i]
                    guard let state = undo.previous[entry.id], Placement(entry) != state else { continue }
                    inverse.previous[entry.id] = Placement(entry)
                    entries[i].folder = try state.folder.map(makeFolderUnlocked)
                    entries[i].position = state.position
                }
                try savePlacement(&inverse, keep: ids)
            } catch {
                for url in written { try? FileManager.default.removeItem(at: url) }
                try? reload()
                throw error
            }
            return inverse
        }
    }

    /// Places the dragged entries together at a row in its current folder. Resolve the anchor
    /// and assign positions under the same lock so other writers cannot invalidate an index.
    @discardableResult
    public func place(ids: [String], relativeTo anchorID: String, after: Bool) throws -> PlacementUndo {
        try withLock {
            var undo = PlacementUndo()
            guard !ids.contains(anchorID), let anchor = entry(id: anchorID) else { return undo }
            let indices = firstEntryIndices
            var indexByID: [String: Int] = [:]
            for i in indices { indexByID[entries[i].id] = i }
            var dragged = Set<String>()
            let moving = ids.filter { indexByID[$0] != nil && dragged.insert($0).inserted }
            guard !moving.isEmpty else { return undo }
            let archived = Set(archivedFolders)
            let archiveView = HistoryTree.isArchived(anchor, archivedFolders: archived)
            let group = indices.map { entries[$0] }.filter {
                $0.folder == anchor.folder && HistoryTree.isArchived($0, archivedFolders: archived) == archiveView
            }
            var order = HistoryTree.ordered(group, sortByName: anchor.folder != nil)
                .map(\.id).filter { !dragged.contains($0) }
            guard let target = order.firstIndex(of: anchorID) else { return undo }
            order.insert(contentsOf: moving, at: target + (after ? 1 : 0))
            for (position, id) in order.enumerated() {
                guard let i = indexByID[id] else { continue }
                guard entries[i].folder != anchor.folder || entries[i].position != position else { continue }
                undo.previous[entries[i].id] = Placement(entries[i])
                entries[i].folder = anchor.folder
                entries[i].position = position
            }
            try savePlacement(&undo, keep: dragged)
            return undo
        }
    }

    /// Deletes an entry and its XML file. Returns the deleted entry, or nil if the id does not exist.
    @discardableResult
    public func delete(id: String) throws -> HistoryEntry? {
        try delete(ids: [id]).first
    }

    /// Deletes the entries with these ids, in one change. Returns the deleted entries (ids that do not exist are skipped).
    @discardableResult
    public func delete(ids: [String]) throws -> [HistoryEntry] {
        try withLock {
            let wanted = Set(ids)
            let gone = entries.filter { wanted.contains($0.id) }
            guard !gone.isEmpty else { return [] }
            entries.removeAll { wanted.contains($0.id) }
            for entry in gone { try? FileManager.default.removeItem(at: fileURL(for: entry)) }
            try saveIndex()
            return gone
        }
    }

    // MARK: - Folders

    public enum FolderError: Error, LocalizedError, Equatable {
        case emptyName
        case exists(String)
        case notFound(String)

        public var errorDescription: String? {
            switch self {
            case .emptyName: return "The folder name is empty."
            case .exists(let name): return "A folder with the name \"\(name)\" exists."
            case .notFound(let name): return "There is no folder with the name \"\(name)\"."
            }
        }
    }

    /// The folder with this name (the case of the letters does not matter). Nil if it does not exist.
    public func existingFolder(_ name: String) -> String? {
        folders.first { $0.caseInsensitiveCompare(name) == .orderedSame }
    }

    /// Makes a folder and returns its name. If a folder with the same name exists, returns that folder.
    @discardableResult
    public func makeFolder(_ name: String) throws -> String {
        try withLock { try makeFolderUnlocked(name) }
    }

    private func makeFolderUnlocked(_ name: String) throws -> String {
        guard let clean = Self.cleanName(name) else { throw FolderError.emptyName }
        if let existing = existingFolder(clean) { return existing }
        folders.append(clean)
        try saveFolders()
        return clean
    }

    /// Renames a folder and returns the new name. The entries of the folder go with it.
    @discardableResult
    public func renameFolder(_ old: String, to new: String) throws -> String {
        try withLock {
            guard let current = existingFolder(old) else { throw FolderError.notFound(old) }
            guard let clean = Self.cleanName(new) else { throw FolderError.emptyName }
            if let other = existingFolder(clean), other != current { throw FolderError.exists(other) }
            folders[folders.firstIndex(of: current)!] = clean
            for i in entries.indices where entries[i].folder == current {
                let position = entries[i].position
                entries[i].folder = clean
                entries[i].position = position
            }
            if let i = pinnedFolders.firstIndex(of: current) {
                pinnedFolders[i] = clean
                try savePinnedFolders()
            }
            if let a = archivedFolders.firstIndex(of: current) {
                archivedFolders[a] = clean
                try saveArchivedFolders()
            }
            try saveFolders()
            try saveIndex()
            return clean
        }
    }

    /// Deletes a folder and returns the number of its entries. Its entries stay in the history, in no folder.
    /// The entries of an archived folder stay archived: they become archived entries in no folder.
    @discardableResult
    public func deleteFolder(_ name: String) throws -> Int {
        try withLock {
            guard let current = existingFolder(name) else { throw FolderError.notFound(name) }
            let wasArchived = archivedFolders.contains(current)
            folders.removeAll { $0 == current }
            var moved: Set<String> = []
            for i in entries.indices where entries[i].folder == current {
                entries[i].folder = nil
                if wasArchived { entries[i].archived = true }
                moved.insert(entries[i].id)
            }
            if wasArchived {
                archivedFolders.removeAll { $0 == current }
                try saveArchivedFolders()
            }
            if pinnedFolders.contains(current) {
                pinnedFolders.removeAll { $0 == current }
                try savePinnedFolders()
            }
            trimToLimit(keep: moved)  // a folder delete never deletes the entries of the folder
            try saveFolders()
            try saveIndex()
            return moved.count
        }
    }

    /// Moves a folder to a new position in the folder list (0 is the first) and returns the new list. An index out of
    /// range goes to the nearest end. The entries do not change: they stay in their folders.
    @discardableResult
    public func moveFolder(_ name: String, to index: Int, withinPinGroup: Bool = true) throws -> [String] {
        try withLock {
            guard let current = existingFolder(name) else { throw FolderError.notFound(name) }
            let order: [String]
            if withinPinGroup && !pinnedFolders.isEmpty {
                let group = FolderOrder.peers(folders, of: current, pinned: Set(pinnedFolders))
                guard folders.indices.contains(index), let to = group.firstIndex(of: folders[index]),
                      let moved = FolderOrder.moved(group, current, to: to) else { return folders }
                let members = Set(group)
                var result = folders
                let slots = folders.indices.filter { members.contains(folders[$0]) }
                for (slot, folder) in zip(slots, moved) { result[slot] = folder }
                order = result
            } else {
                guard let moved = FolderOrder.moved(folders, current, to: index) else { throw FolderError.notFound(name) }
                order = moved
            }
            if order != folders {
                folders = order
                try saveFolders()
            }
            return folders
        }
    }

    /// The number of entries in the folder.
    public func count(in folder: String) -> Int {
        entries.filter { $0.folder == folder }.count
    }

    /// Validate every ID against the locked snapshot before changing any of them.
    public struct MissingClip: LocalizedError {
        public let id: String
        public var errorDescription: String? { "no entry with the id \(id); nothing changed" }
    }

    @discardableResult
    public func setPinned(ids: [String], _ pinned: Bool) throws -> PlacementUndo {
        let targets = Dictionary(uniqueKeysWithValues: Set(ids).map { ($0, pinned) })
        guard !targets.isEmpty else { return PlacementUndo() }
        return try withLock { try applyPins(targets, requireAll: true) }
    }

    /// Under the existing lock, validate before mutating. Undo skips clips deleted by another writer.
    private func applyPins(_ targets: [String: Bool], requireAll: Bool) throws -> PlacementUndo {
        var remaining = targets
        var changes: [(Int, Bool)] = []
        for i in entries.indices {
            guard let pinned = remaining.removeValue(forKey: entries[i].id) else { continue }
            if entries[i].isPinned != pinned { changes.append((i, pinned)) }
            if remaining.isEmpty { break }
        }
        if requireAll, let missing = remaining.keys.first { throw MissingClip(id: missing) }
        var undo = PlacementUndo()
        guard !changes.isEmpty else { return undo }
        var lostExemption = false
        for (i, pinned) in changes {
            let entry = entries[i]
            undo.previousPins[entry.id] = entry.isPinned
            entries[i].pinned = pinned ? true : nil
            if !pinned && entry.folder == nil && !entry.isArchivedEntry { lostExemption = true }
        }
        try savePlacement(&undo, keep: [], trim: lostExemption && entries.count > limit)
        return undo
    }

    @discardableResult
    public func setFolderPinned(_ name: String, _ pinned: Bool) throws -> String {
        try withLock {
            guard let current = existingFolder(name) else { throw FolderError.notFound(name) }
            if pinnedFolders.contains(current) != pinned {
                if pinned { pinnedFolders.append(current) }
                else { pinnedFolders.removeAll { $0 == current } }
                try savePinnedFolders()
            }
            return current
        }
    }

    func savePinnedFolders() throws {
        if pinnedFolders.isEmpty {
            if FileManager.default.fileExists(atPath: pinnedFoldersURL.path) {
                try FileManager.default.removeItem(at: pinnedFoldersURL)
            }
        } else {
            try JSONEncoder().encode(pinnedFolders).write(to: pinnedFoldersURL, options: .atomic)
        }
    }

    // MARK: - Archive

    /// True when the folder is archived (the case of the letters does not matter).
    public func isFolderArchived(_ name: String) -> Bool {
        guard let current = existingFolder(name) else { return false }
        return archivedFolders.contains(current)
    }

    /// True when the entry is archived, or its folder is archived. The app hides archived entries until you select
    /// View > Show Archived.
    public func isArchived(_ entry: HistoryEntry) -> Bool {
        HistoryTree.isArchived(entry, archivedFolders: Set(archivedFolders))
    }

    /// Archives the entries (true) or puts them back in the main list (false), in one change. Returns the changed
    /// entries. An archived entry keeps its folder, its name and its bytes. Ids that do not exist are skipped.
    /// The limit does not count archived entries, so an unarchive can delete the oldest uncategorized entries.
    @discardableResult
    public func setArchived(ids: [String], _ archived: Bool) throws -> [HistoryEntry] {
        try withLock {
            let wanted = Set(ids)
            var changed: [HistoryEntry] = []
            for i in entries.indices where wanted.contains(entries[i].id) && entries[i].isArchivedEntry != archived {
                entries[i].archived = archived ? true : nil
                changed.append(entries[i])
            }
            guard !changed.isEmpty else { return [] }
            // An unarchive (also the Undo of Archive) never deletes the entries that it puts back.
            if !archived { trimToLimit(keep: Set(changed.map(\.id))) }
            try saveIndex()
            return changed
        }
    }

    /// The archive state of one entry before an unarchive, so that Undo can put it back.
    public struct ArchiveState: Equatable {
        public let id: String
        public let folder: String?
        public let archived: Bool?

        public init(id: String, folder: String?, archived: Bool?) {
            self.id = id
            self.folder = folder
            self.archived = archived
        }
    }

    /// What `unarchive(ids:)` changed.
    public struct UnarchiveResult {
        /// The entries now in the main list.
        public var changed: [HistoryEntry] = []
        /// The state of each changed entry before the unarchive, for `restoreArchiveState(_:)`.
        public var previous: [ArchiveState] = []
        /// The entries that were in an archived folder and are now in no folder (the uncategorized group), with the
        /// archived folder that they came from.
        public var movedToUncategorized: [(entry: HistoryEntry, from: String)] = []
    }

    /// Puts archived entries back in the main list, in one change:
    /// - An entry that is archived itself, in an active folder or in no folder, stays where it is.
    /// - An entry in an archived folder goes to no folder (the uncategorized group). The folder stays archived.
    /// Entries that are not archived and ids that do not exist are skipped. The limit can delete the oldest
    /// uncategorized entries, but not the entries that this call puts back.
    @discardableResult
    public func unarchive(ids: [String]) throws -> UnarchiveResult {
        try withLock {
            let wanted = Set(ids)
            let archivedSet = Set(archivedFolders)
            var result = UnarchiveResult()
            for i in entries.indices where wanted.contains(entries[i].id) {
                let e = entries[i]
                let inArchivedFolder = e.folder.map(archivedSet.contains) ?? false
                guard inArchivedFolder || e.isArchivedEntry else { continue }
                result.previous.append(ArchiveState(id: e.id, folder: e.folder, archived: e.archived))
                entries[i].archived = nil
                if inArchivedFolder, let from = e.folder {
                    entries[i].folder = nil
                    result.movedToUncategorized.append((entries[i], from))
                }
                result.changed.append(entries[i])
            }
            guard !result.changed.isEmpty else { return result }
            trimToLimit(keep: Set(result.changed.map(\.id)))
            try saveIndex()
            return result
        }
    }

    /// Puts back the folder and the archive mark of entries (the Undo of `unarchive(ids:)`). A folder that does not
    /// exist now is made again. Ids that do not exist are skipped. Returns the changed entries.
    @discardableResult
    public func restoreArchiveState(_ states: [ArchiveState]) throws -> [HistoryEntry] {
        try withLock {
            var changed: [HistoryEntry] = []
            for state in states {
                guard let i = entries.firstIndex(where: { $0.id == state.id }) else { continue }
                entries[i].folder = try state.folder.map(makeFolderUnlocked)
                entries[i].archived = state.archived == true ? true : nil
                changed.append(entries[i])
            }
            guard !changed.isEmpty else { return [] }
            try saveIndex()
            return changed
        }
    }

    /// Archives a folder (true) or puts it back in the main list (false), and returns its name. Its entries stay in it.
    @discardableResult
    public func setFolderArchived(_ name: String, _ archived: Bool) throws -> String {
        try withLock {
            guard let current = existingFolder(name) else { throw FolderError.notFound(name) }
            if archived, !archivedFolders.contains(current) {
                archivedFolders.append(current)
                try saveArchivedFolders()
            } else if !archived {
                try unarchiveFolderUnlocked(current)
            }
            return current
        }
    }

    /// Puts an archived folder back in the main list. Nothing happens for nil or a folder that is not archived.
    /// Call it under the lock.
    func unarchiveFolderUnlocked(_ name: String?) throws {
        guard let name, archivedFolders.contains(name) else { return }
        archivedFolders.removeAll { $0 == name }
        try saveArchivedFolders()
    }

    // MARK: - Read

    public func entry(id: String) -> HistoryEntry? {
        entries.first { $0.id == id }
    }

    public func data(for entry: HistoryEntry) throws -> Data {
        try Data(contentsOf: fileURL(for: entry))
    }

    /// Which entries a query keeps by folder.
    public enum FolderScope: Equatable {
        case any
        case folder(String)
        case none
    }

    /// Which entries a query keeps by archive state.
    public enum ArchiveScope: Equatable {
        case all
        case active
        case archived
    }

    /// What a search text looks in.
    public enum SearchScope: Equatable {
        /// The shown title only (`HistoryEntry.matchesName`).
        case name
        /// The name, the automatic title, the note and the XML.
        case fullText
    }

    /// The entries that match the folder, the archive state, the class and the search text, in any case. With
    /// `searchIn: .fullText` (the default) the text can be in the name, the automatic title, the note or the XML. With
    /// `.name` it must be in the shown title.
    public func query(scope: FolderScope = .any, archive: ArchiveScope = .all, cls: FMClass? = nil, search: String? = nil,
                      searchIn: SearchScope = .fullText, limit: Int? = nil) -> [HistoryEntry] {
        let text = (search ?? "").trimmingCharacters(in: .whitespaces)
        let archivedSet = Set(archivedFolders)
        var result = entries.filter { e in
            switch archive {
            case .all: break
            case .active: if HistoryTree.isArchived(e, archivedFolders: archivedSet) { return false }
            case .archived: if !HistoryTree.isArchived(e, archivedFolders: archivedSet) { return false }
            }
            switch scope {
            case .any: break
            case .folder(let f): if e.folder?.caseInsensitiveCompare(f) != .orderedSame { return false }
            case .none: if e.folder != nil { return false }
            }
            if let cls, e.cls != cls { return false }
            if text.isEmpty { return true }
            if searchIn == .name { return e.matchesName(text) }
            if e.displayTitle.localizedCaseInsensitiveContains(text) || e.title.localizedCaseInsensitiveContains(text)
                || e.matchesNote(text) {
                return true
            }
            let xml = (try? data(for: e)).map { String(decoding: $0, as: UTF8.self) } ?? ""
            return xml.localizedCaseInsensitiveContains(text)
        }
        if let limit, limit >= 0, result.count > limit { result = Array(result.prefix(limit)) }
        return result
    }

    /// Puts the entry on the pasteboard with its class, with the bytes as captured (never the formatted XML).
    /// Returns the new change count, or nil if the pasteboard refused the data.
    @discardableResult
    /// The store first writes the record `.last-restore.json` in the history folder (see `RestoreRecord`), so that the
    /// watcher of the app, or of another process, does not move the entry to the top when it sees the copy.
    public func copy(_ entry: HistoryEntry, to pasteboard: NSPasteboard = .general) throws -> Int? {
        copy(entry, data: try data(for: entry), to: pasteboard)
    }

    /// Puts `data` on the pasteboard as the entry, with the class of the entry, and writes the restore record.
    /// Use it to copy bytes that were read earlier (for example, the bytes that the user approved), with no new read.
    @discardableResult
    public func copy(_ entry: HistoryEntry, data: Data, to pasteboard: NSPasteboard = .general) -> Int? {
        let record = RestoreRecord(id: entry.id, cls: entry.cls, sha256: entry.sha256,
                                   canonical: entry.canonical ?? Canonical.key(for: data))
        try? JSONEncoder().encode(record).write(to: restoreURL, options: .atomic)
        return FMPasteboard.write(data, as: entry.cls, to: pasteboard)
    }

    /// The entry that the app or the CLI put on the clipboard last, while the clipboard has no other contents.
    public func lastRestore() -> RestoreRecord? {
        guard let data = try? Data(contentsOf: restoreURL) else { return nil }
        return try? JSONDecoder().decode(RestoreRecord.self, from: data)
    }

    /// Removes the restore record. Call it when the clipboard gets other contents (also contents with no FileMaker class).
    public func forgetRestore() {
        guard FileManager.default.fileExists(atPath: restoreURL.path) else { return }
        try? FileManager.default.removeItem(at: restoreURL)
    }

    // MARK: - Helpers

    /// The name without space at the two ends and on one line. Nil if nothing is left.
    public static func cleanName(_ name: String?) -> String? {
        let clean = (name ?? "").components(separatedBy: .newlines).joined(separator: " ")
            .trimmingCharacters(in: .whitespaces)
        return clean.isEmpty ? nil : clean
    }

    /// The note without white space at the two ends. The line breaks inside it stay. Nil if nothing is left.
    public static func cleanNote(_ note: String?) -> String? {
        let clean = (note ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        return clean.isEmpty ? nil : clean
    }

    /// Writes a temporary file, then moves it into place (Data.WritingOptions.atomic).
    func saveIndex() throws {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys, .withoutEscapingSlashes]
        try encoder.encode(entries).write(to: indexURL, options: .atomic)
    }

    func saveFolders() throws {
        // Persist the filtered pins before publishing a folder that reuses an orphan's name.
        if hasOrphanedPins { try savePinnedFolders() }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        try encoder.encode(folders).write(to: foldersURL, options: .atomic)
    }

    /// Writes `archived-folders.json`. With no archived folder, the file goes, so that a history with no archive has
    /// the same files as before.
    func saveArchivedFolders() throws {
        archivedFolders = Self.unique(archivedFolders.filter { folders.contains($0) })
        if archivedFolders.isEmpty {
            if FileManager.default.fileExists(atPath: archivedFoldersURL.path) {
                try FileManager.default.removeItem(at: archivedFoldersURL)
            }
            return
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .withoutEscapingSlashes]
        try encoder.encode(archivedFolders).write(to: archivedFoldersURL, options: .atomic)
    }

    static func unique(_ names: [String]) -> [String] {
        var seen = Set<String>()
        return names.filter { seen.insert($0).inserted }
    }

    /// The SHA-256 of the bytes, in lowercase hex.
    public static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    static func isoTime(_ date: Date) -> String {
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return f.string(from: date)
    }

    static func makeID(_ date: Date) -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "UTC")
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f.string(from: date) + "-" + UUID().uuidString.prefix(8).lowercased()
    }
}

/// Calls onChange (on the main queue) when a file in the history folder changes, for example when another
/// process writes `index.json`. Changes in a short time give one call.
public final class HistoryFolderWatcher {
    private let source: DispatchSourceFileSystemObject
    private var pending: DispatchWorkItem?

    public init?(folder: URL, delay: TimeInterval = 0.15, onChange: @escaping () -> Void) {
        let fd = open(folder.path, O_EVTONLY)
        guard fd >= 0 else { return nil }
        source = DispatchSource.makeFileSystemObjectSource(fileDescriptor: fd, eventMask: [.write, .rename, .delete], queue: .main)
        source.setEventHandler { [weak self] in
            guard let self else { return }
            self.pending?.cancel()
            let work = DispatchWorkItem(block: onChange)
            self.pending = work
            DispatchQueue.main.asyncAfter(deadline: .now() + delay, execute: work)
        }
        source.setCancelHandler { close(fd) }
        source.resume()
    }

    deinit {
        source.cancel()
    }
}
