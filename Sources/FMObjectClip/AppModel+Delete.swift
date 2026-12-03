import FMClipCore
import Foundation

/// The question before a delete. ContentView shows it as a confirmation dialog with "Delete" and "Cancel", and a
/// "Don’t ask again" check box (see `DeleteConfirmation` in Effects.swift).
enum DeleteRequest: Equatable {
    /// One or more entries. `title` is the name of the entry when there is only one.
    case entries(ids: [HistoryEntry.ID], title: String)
    /// A folder, the number of its entries, its archive mark, and the number of its entries that are archived on
    /// their own (in an active folder). Its entries stay in the history, in no folder. Archived entries, and all the
    /// entries of an archived folder, stay in the archive. The others move to the uncategorized group.
    case folder(name: String, count: Int, archived: Bool, archivedEntries: Int)

    /// True when "Delete" is the default button (Return deletes): for entries, because Edit > Undo puts them back.
    /// For a folder, "Cancel" is the default button.
    var deleteIsDefault: Bool {
        if case .entries = self { return true }
        return false
    }

    /// The title of the dialog: it names the item or gives the count.
    var title: String {
        switch self {
        case .entries(let ids, let title): return ids.count == 1 ? "Delete “\(title)”?" : "Delete \(ids.count) entries?"
        case .folder(let name, _, _, _): return "Delete the folder “\(name)”?"
        }
    }

    /// The text under the title. `uncategorized` is the name of the group of the entries in no folder.
    func message(uncategorized: String) -> String {
        switch self {
        case .entries(let ids, _):
            return ids.count == 1 ? "To put it back, select Edit > Undo (Cmd+Z)."
                : "To put them back, select Edit > Undo (Cmd+Z)."
        case .folder(_, let count, let archived, let archivedEntries):
            let undo = "To put the folder back, select Edit > Undo (Cmd+Z)."
            let staying = archived ? count : min(archivedEntries, count)
            let moving = count - staying
            switch (moving, staying) {
            case (0, 0): return "The folder is empty. " + undo
            case (1, 0): return "Its entry moves to \(uncategorized). " + undo
            case (_, 0): return "Its \(moving) entries move to \(uncategorized). " + undo
            case (0, 1): return "Its entry stays in the archive, in no folder. " + undo
            case (0, _): return "Its \(staying) entries stay in the archive, in no folder. " + undo
            default:
                let move = moving == 1 ? "1 entry moves to \(uncategorized)." : "\(moving) entries move to \(uncategorized)."
                let stay = staying == 1 ? "1 archived entry stays in the archive, in no folder."
                    : "\(staying) archived entries stay in the archive, in no folder."
                return move + " " + stay + " " + undo
            }
        }
    }
}

extension AppModel {
    /// Asks before the entries are deleted, or deletes them at once when the user turned the question off.
    func requestDelete(ids: [HistoryEntry.ID]) {
        guard !ids.isEmpty else { return }
        guard asksBeforeDelete else { return delete(ids: ids) }
        let title = ids.count == 1 ? (entries.first { $0.id == ids[0] }?.displayTitle ?? "") : ""
        deleteRequest = .entries(ids: ids, title: title)
    }

    /// Delete Folder (the File menu and the context menu of a folder row): asks first, or deletes at once.
    func requestDeleteFolder(_ name: String) {
        guard let store, let current = store.existingFolder(name) else { return }
        guard asksBeforeDelete else { return deleteFolder(current) }
        let archived = isFolderArchived(current)
        let archivedEntries = archived ? 0 : store.entries.filter { $0.folder == current && $0.isArchivedEntry }.count
        deleteRequest = .folder(name: current, count: count(in: current), archived: archived,
                                archivedEntries: archivedEntries)
    }

    /// "Delete" in the dialog. With `dontAskAgain` (the check box), the next delete does not ask.
    func confirmDelete(dontAskAgain: Bool = false) {
        guard let request = deleteRequest else { return }
        deleteRequest = nil
        if dontAskAgain { asksBeforeDelete = false }
        switch request {
        case .entries(let ids, _): delete(ids: ids)
        case .folder(let name, _, _, _): deleteFolder(name)
        }
    }

    /// "Cancel" in the dialog, or Escape: nothing changes.
    func cancelDelete() {
        deleteRequest = nil
    }
}
