import FMClipCore
import Foundation

extension AppModel {
    func folderPeers(_ name: String) -> [String] {
        showArchived ? orderedFolders : FolderOrder.peers(orderedFolders, of: name, pinned: Set(pinnedFolders))
    }

    func pinTitle(_ clips: [HistoryEntry]) -> String {
        clips.isEmpty || clips.contains(where: { !$0.isPinned }) ? "Pin" : "Unpin"
    }

    func folderPinTitle(_ folder: String) -> String {
        pinnedFolders.contains(folder) ? "Unpin Folder" : "Pin Folder"
    }

    var pinMenuTitle: String {
        selectedFolder.map(folderPinTitle) ?? pinTitle(selectedEntries)
    }

    func toggleSelectionPin() {
        if let folder = selectedFolder { toggleFolderPin(folder) }
        else { togglePins(selectedEntries) }
    }

    func togglePins(_ clips: [HistoryEntry]) {
        setPins(clips.map(\.id), pinned: clips.contains { !$0.isPinned })
    }

    private func setPins(_ ids: [String], pinned: Bool) {
        guard let store, !ids.isEmpty else { return }
        do {
            let changed = try store.setPinned(ids: ids, pinned).map(\.id)
            refresh()
            guard !changed.isEmpty else { return }
            undoManager?.registerUndo(withTarget: self) { $0.setPins(changed, pinned: !pinned) }
            undoManager?.setActionName(pinned ? "Pin" : "Unpin")
        } catch { errorMessage = error.localizedDescription }
    }

    func toggleFolderPin(_ folder: String) {
        setFolderPin(folder, pinned: !pinnedFolders.contains(folder))
    }

    private func setFolderPin(_ folder: String, pinned: Bool) {
        guard let store else { return }
        do {
            try store.setFolderPinned(folder, pinned)
            refresh()
            undoManager?.registerUndo(withTarget: self) { $0.setFolderPin(folder, pinned: !pinned) }
            undoManager?.setActionName(pinned ? "Pin Folder" : "Unpin Folder")
        } catch { errorMessage = error.localizedDescription }
    }
}
