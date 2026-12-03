import FMClipCore
import Foundation

/// The entries that the Move to Folder sheet moves.
struct MoveRequest: Identifiable, Equatable {
    let id = UUID()
    let ids: [HistoryEntry.ID]
    /// The name of the entry when there is only one, for the title of the sheet.
    let title: String

    var heading: String { ids.count == 1 ? "Move “\(title)” to:" : "Move \(ids.count) entries to:" }
}

/// One item of the Move to Folder sheet: a folder, or the group of the entries in no folder.
enum MoveTarget: Hashable, Identifiable {
    case folder(String)
    case uncategorized

    var id: String {
        switch self {
        case .folder(let name): return "folder:" + name
        case .uncategorized: return "uncategorized"
        }
    }

    /// The folder to give to `move`: nil for the uncategorized group.
    var folder: String? {
        if case .folder(let name) = self { return name }
        return nil
    }
}

/// The list of the Move to Folder sheet.
enum MoveTargets {
    /// The number of recent folders: at the top of the sheet, and in the context menu.
    static let recentCount = 5

    /// The items of the sheet, in this order: the recent folders (most recent first), the other folders in the order
    /// of the list, then the uncategorized group. The search text keeps only the items whose name contains it (the case
    /// of the letters does not matter). A folder that has all the entries already is not in the list, nor is the
    /// uncategorized group when all the entries are in no folder.
    static func items(folders: [String], recent: [String], query: String, uncategorized: String,
                      current: Set<String?>) -> (recent: [MoveTarget], others: [MoveTarget]) {
        let q = query.trimmingCharacters(in: .whitespaces)
        func keep(_ name: String) -> Bool { q.isEmpty || name.localizedCaseInsensitiveContains(q) }
        let already = current.count == 1 ? current.first! : .some("\u{0}")  // the one group of all the entries, if any
        let recentNames = recent.filter { folders.contains($0) && $0 != already }.prefix(recentCount)
        let recentItems = recentNames.filter(keep).map(MoveTarget.folder)
        var others = folders.filter { !recentNames.contains($0) && $0 != already && keep($0) }.map(MoveTarget.folder)
        if already != nil, keep(uncategorized) { others.append(.uncategorized) }
        return (Array(recentItems), others)
    }

    /// The recent folders after a move to `folder`: it goes first, and the list keeps at most `max` names.
    static func noting(_ folder: String, in recent: [String], max: Int = 10) -> [String] {
        Array(([folder] + recent.filter { $0 != folder }).prefix(max))
    }
}

extension AppModel {
    /// The recent folders that the list can offer now (active folders in the main list), at most 5.
    var recentMoveTargets: [String] {
        Array(recentFolders.filter(moveTargets.contains).prefix(MoveTargets.recentCount))
    }

    /// Puts the folder first in the recent folders. Nil (the uncategorized group) does not change the list.
    func noteRecentFolder(_ folder: String?) {
        guard let folder else { return }
        recentFolders = MoveTargets.noting(folder, in: recentFolders)
    }

    /// File > Move to Folder… (Control-Command-M): opens the sheet for the selected entries.
    func startMoveSelected() {
        startMove(ids: selectedEntries.map(\.id))
    }

    /// Move to Folder… in the context menu: the sheet moves the entries of the menu (the Finder rule).
    func contextStartMove(_ id: HistoryEntry.ID) {
        contextClick(id)
        startMoveSelected()
    }

    func startMove(ids: [HistoryEntry.ID]) {
        guard !ids.isEmpty else { return }
        let title = ids.count == 1 ? (entries.first { $0.id == ids[0] }?.displayTitle ?? "") : ""
        moveRequest = MoveRequest(ids: ids, title: title)
    }

    /// The items of the sheet for the open request and this search text.
    func moveSheetItems(query: String) -> (recent: [MoveTarget], others: [MoveTarget]) {
        let ids = Set(moveRequest?.ids ?? [])
        let current = Set(entries.filter { ids.contains($0.id) }.map(\.folder))
        return MoveTargets.items(folders: moveTargets, recent: recentFolders, query: query,
                                 uncategorized: uncategorizedName, current: current)
    }

    /// Return or "Move" in the sheet: moves the entries and closes the sheet.
    func finishMove(to target: MoveTarget) {
        guard let request = moveRequest else { return }
        moveRequest = nil
        moveAndSelect(request.ids, to: target.folder)
    }

    /// "New Folder…" in the sheet: closes the sheet and asks for the name. The entries go to the new folder.
    func moveToNewFolder(name: String) {
        guard let request = moveRequest else { return }
        moveRequest = nil
        // The text field opens after the sheet has gone: two dialogs at the same time do not show.
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            self?.promptText = name
            self?.prompt = .newFolder(moveEntries: request.ids)
        }
    }

    /// The entries that a drag of this row carries: the selection if the row is in it, else the row only.
    func dragIDs(for id: HistoryEntry.ID) -> [HistoryEntry.ID] {
        isSelected(id) ? selectedEntries.map(\.id) : [id]
    }

    /// The entry ids in the text of a drop: one id on each line. Empty lines are skipped.
    static func droppedIDs(_ text: String) -> [HistoryEntry.ID] {
        text.split(whereSeparator: \.isNewline).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
    }
}
