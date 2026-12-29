import Foundation

/// A clip and its current one-based place in the full folder for this archive view.
public struct NumberedEntry: Equatable, Sendable {
    public let entry: HistoryEntry
    public let number: Int
}

/// One row of the history list: a folder row (with a disclosure triangle) or an entry row.
public struct TreeRow: Identifiable, Equatable, Sendable {
    public enum Kind: Equatable, Sendable {
        /// A folder. `count` is the number of entries that the row stands for: all its entries, or only the matches
        /// while a filter or a search is active.
        case folder(name: String, count: Int, expanded: Bool)
        /// The group "No Folder" for the entries that are in no folder. It comes after the folders.
        case noFolder(count: Int, expanded: Bool)
        case pinned(count: Int, expanded: Bool)
        case shortcut(HistoryEntry)
        /// An entry. `indented` is true for an entry under a group row (a folder or "No Folder").
        case entry(NumberedEntry, indented: Bool)
    }

    public let kind: Kind

    public let id: String

    init(kind: Kind) {
        self.kind = kind
        switch kind {
        case .folder(let name, _, _): id = Self.groupID(name)
        case .pinned: id = "section:pinned"
        case .shortcut(let e): id = Self.shortcutID(e.id)
        case .noFolder: id = Self.groupID(nil)
        case .entry(let e, _): id = Self.entryID(e.entry.id)
        }
    }

    public static func shortcutID(_ entry: HistoryEntry.ID) -> String { "pin:" + entry }
    public static func entryID(_ entry: HistoryEntry.ID) -> String { "entry:" + entry }
    /// The row of a folder, or of the group "No Folder" (nil).
    public static func groupID(_ folder: String?) -> String { folder.map { "folder:" + $0 } ?? "section:no-folder" }

    public var entry: HistoryEntry? {
        if case .shortcut(let e) = kind { return e }
        if case .entry(let e, _) = kind { return e.entry }
        return nil
    }
}

/// Makes the rows of the history list: the folders first (in the order of the folder list), each with its entries
/// under it when it is expanded (in the order of `ordered`), then the group "No Folder" with the entries in no folder. Each entry is under a group row.
public enum HistoryTree {
    /// The order of the entries in a folder. When each entry has a name, the order is by name, in the natural order
    /// of the Finder ("2" before "10"), so that a numbered set ("01 …" to "17 …") stays in order. Else the order is
    /// newest first. Entries with the same name stay newest first.
    public static func ordered(_ inFolder: [HistoryEntry], sortByName: Bool = true) -> [HistoryEntry] {
        if inFolder.contains(where: { $0.position != nil }) {
            return inFolder.sorted { ($0.position ?? .max) < ($1.position ?? .max) }
        }
        guard sortByName, !inFolder.isEmpty, inFolder.allSatisfy({ $0.name != nil }) else { return inFolder }
        return inFolder.enumerated().sorted { a, b in
            let order = a.element.name!.localizedStandardCompare(b.element.name!)
            return order == .orderedSame ? a.offset < b.offset : order == .orderedAscending
        }.map(\.element)
    }


    /// Assign numbers after sorting the full group and before applying any display filters.
    public static func numbered(_ entries: [HistoryEntry], sortByName: Bool) -> [NumberedEntry] {
        ordered(entries, sortByName: sortByName).enumerated().map {
            NumberedEntry(entry: $0.element, number: $0.offset + 1)
        }
    }

    /// True when the entry is archived, or its folder is archived.
    public static func isArchived(_ entry: HistoryEntry, archivedFolders: Set<String>) -> Bool {
        entry.isArchivedEntry || (entry.folder.map { archivedFolders.contains($0) } ?? false)
    }

    /// - Parameters:
    ///   - entries: all the entries, newest first.
    ///   - folders: all the folders, also the empty folders.
    ///   - expanded: the folders that the user expanded.
    ///   - noFolderExpanded: true when the group "No Folder" is expanded.
    ///   - active: true while a type filter or a search is active. Then only the folders with a match show, expanded.
    ///   - archivedFolders: the archived folders.
    ///   - showArchived: false for the main list: no archived folder and no archived entry. True for the archive
    ///     view: the archived folders with all their entries, then the other folders that have archived entries (with
    ///     only those entries), then the archived entries in no folder. Each entry shows in one of the two views.
    ///   - pinnedFolders: folders to show first in the active view, preserving their relative order.
    ///   - pinnedExpanded: whether shortcuts are visible when there is no filter.
    ///   - matches: true for an entry that matches the type filter and the search.
    public static func rows(entries: [HistoryEntry], folders: [String], expanded: Set<String>,
                            noFolderExpanded: Bool = true, active: Bool,
                            archivedFolders: Set<String> = [], showArchived: Bool = false,
                            pinnedFolders: Set<String> = [], pinnedExpanded: Bool = true,
                            matches: (HistoryEntry) -> Bool) -> [TreeRow] {
        // Keep the first occurrence before numbering or building shortcuts, even for a malformed index.
        var known = Set<String>()
        let folders = folders.filter { known.insert($0).inserted }
        var seen = Set<String>()
        let inView = entries.filter {
            seen.insert($0.id).inserted && isArchived($0, archivedFolders: archivedFolders) == showArchived
        }
        let groups = Dictionary(grouping: inView) { entry in
            entry.folder.flatMap { known.contains($0) ? $0 : nil }
        }
        var rows: [TreeRow] = []
        if !showArchived {
            let pins = inView.filter { $0.isPinned && (!active || matches($0)) }
                .sorted { $0.displayTitle.localizedStandardCompare($1.displayTitle) == .orderedAscending }
            if !pins.isEmpty {
                let open = active || pinnedExpanded
                rows.append(TreeRow(kind: .pinned(count: pins.count, expanded: open)))
                if open { rows += pins.map { TreeRow(kind: .shortcut($0)) } }
            }
        }
        // In the archive view, the archived folders come first, then the other folders with archived entries.
        let order = showArchived ? folders.filter { archivedFolders.contains($0) } + folders.filter { !archivedFolders.contains($0) }
                                 : FolderOrder.pinnedFirst(folders.filter { !archivedFolders.contains($0) }, pinned: pinnedFolders)
        for folder in order {
            let inFolder = numbered(groups[folder] ?? [], sortByName: true)
            let shown = active ? inFolder.filter { matches($0.entry) } : inFolder
            if active && shown.isEmpty { continue }
            // In the archive view, a folder that is not archived shows only when it has archived entries.
            if showArchived && !archivedFolders.contains(folder) && inFolder.isEmpty { continue }
            let open = active || expanded.contains(folder)
            rows.append(TreeRow(kind: .folder(name: folder, count: shown.count, expanded: open)))
            if open { rows += shown.map { TreeRow(kind: .entry($0, indented: true)) } }
        }
        let loose = numbered(groups[nil] ?? [], sortByName: false)
        let shownLoose = active ? loose.filter { matches($0.entry) } : loose
        if !shownLoose.isEmpty || (!active && !showArchived && !inView.isEmpty) {
            let open = active || noFolderExpanded
            rows.append(TreeRow(kind: .noFolder(count: shownLoose.count, expanded: open)))
            if open { rows += shownLoose.map { TreeRow(kind: .entry($0, indented: true)) } }
        }
        return rows
    }
}
