import AppKit
import FMClipCore
import SwiftUI
import UniformTypeIdentifiers

/// Drag and drop of group rows (issue #5).
/// - Drag a folder row up or down to change the order of the folders. The drag has its own type
///   (`FolderOrder.dragType`), only for this app, so a folder drop never moves entries.
/// - Drop a folder on the upper half of a folder row: the folder goes before that row. Drop it on the lower half:
///   the folder goes after that row. Drop it on "No Folder": the folder goes last. A line shows the new position.
/// - Drop entries (plain text: the entry ids, one on each line) on a group row: the entries go to that folder, or to
///   no folder. A drag of a selected row takes all the selected entries.
/// - "No Folder" cannot be dragged. It stays after the folders.
extension UTType {
    static let fmFolder = UTType(exportedAs: FolderOrder.dragType)
}

/// Makes a folder row a drag source. The group "No Folder" (folder == nil) is not a drag source.
struct FolderDragSource: ViewModifier {
    @EnvironmentObject var feedback: ListDropFeedback
    let folder: String?

    func body(content: Content) -> some View {
        if let folder {
            content.onDrag {
                feedback.draggedFolder = folder
                let provider = NSItemProvider()
                provider.registerDataRepresentation(forTypeIdentifier: FolderOrder.dragType, visibility: .ownProcess) { done in
                    done(Data(folder.utf8), nil)
                    return nil
                }
                return provider
            }
        } else {
            content
        }
    }
}

/// A header accepts a clip anywhere in its hit area (including its top padding).
/// Only a drop within a clip row places clips relative to that clip.
enum DropRow: Equatable {
    case clip(String)
    case header(String?)
}

struct ListDropTarget: Equatable {
    let row: DropRow
    /// A nil edge highlights the whole folder as a move destination.
    let edge: VerticalEdge?

    static func resolve(row: DropRow, folderDrag: Bool, y: CGFloat, middle: CGFloat,
                        previous: ListDropTarget?) -> Self? {
        switch row {
        case .clip where folderDrag: return nil
        case .header where !folderDrag: return Self(row: row, edge: nil)
        case .header(nil): return Self(row: row, edge: .top)
        default:
            // Keep the current edge through small pointer movements around the midpoint.
            if previous?.row == row, let edge = previous?.edge, abs(y - middle) <= 2 {
                return Self(row: row, edge: edge)
            }
            return Self(row: row, edge: y < middle ? .top : .bottom)
        }
    }
}

/// Only an enter can transfer ownership. A delayed update or exit from the old row
/// cannot replace the new target, and a late update after a drop cannot revive it.
final class ListDropFeedback: ObservableObject {
    @Published private(set) var target: ListDropTarget?
    var draggedFolder: String?
    private var releaseTimer: Timer?

    func enter(_ next: ListDropTarget) {
        setTarget(next)
        guard releaseTimer == nil else { return }
        // SwiftUI's DropDelegate has no cancellation callback. A release outside the
        // window can bypass the destination callbacks. Check only while showing feedback.
        let timer = Timer(timeInterval: 0.05, repeats: true) { [weak self] timer in
            guard let self else { timer.invalidate(); return }
            if NSEvent.pressedMouseButtons & 1 == 0 { self.clear() }
        }
        RunLoop.main.add(timer, forMode: .common)
        releaseTimer = timer
    }

    func update(_ next: ListDropTarget) {
        guard target?.row == next.row else { return }
        setTarget(next)
    }

    func exit(_ row: DropRow) {
        if target?.row == row { clear() }
    }

    func clear() {
        releaseTimer?.invalidate()
        releaseTimer = nil
        setTarget(nil)
    }

    private func setTarget(_ next: ListDropTarget?) {
        guard next != target else { return }
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) { target = next }
    }
}

/// SwiftUI reports the drag source's session end on macOS 26, including Escape.
struct DragSessionCleanup: ViewModifier {
    let feedback: ListDropFeedback

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(macOS 26, *) {
            content.onDragSessionUpdated { session in
                if case .ended = session.phase { feedback.clear() }
            }
        } else {
            content
        }
        #else
        content
        #endif
    }
}

struct ListRowDropDelegate: DropDelegate {
    let model: AppModel
    let feedback: ListDropFeedback
    let row: DropRow
    let middle: CGFloat

    private func resolved(_ info: DropInfo) -> ListDropTarget? {
        if !model.showArchived, info.hasItemsConforming(to: [.fmFolder]),
           case .header(let target) = row, let dragged = feedback.draggedFolder,
           model.pinnedFolders.contains(dragged) != (target.map(model.pinnedFolders.contains) ?? false) {
            return nil
        }
        return ListDropTarget.resolve(row: row, folderDrag: info.hasItemsConforming(to: [.fmFolder]),
                               y: info.location.y, middle: middle, previous: feedback.target)
    }

    func validateDrop(info: DropInfo) -> Bool {
        info.hasItemsConforming(to: [.fmFolder, .plainText, .text]) && resolved(info) != nil
    }

    func dropEntered(info: DropInfo) {
        if let next = resolved(info) { feedback.enter(next) }
    }

    func dropUpdated(info: DropInfo) -> DropProposal? {
        if let next = resolved(info) { feedback.update(next) }
        return DropProposal(operation: .move)
    }

    func dropExited(info: DropInfo) { feedback.exit(row) }

    func performDrop(info: DropInfo) -> Bool {
        // AppKit can deliver mouse-up before performDrop. Resolve from the actual drop
        // location even when session cleanup has already dismissed its indicator.
        guard let target = resolved(info) else { return false }
        feedback.clear()
        let after = target.edge == .bottom
        switch target.row {
        case .clip(let anchor):
            return loadDraggedEntries(info) { ids in model.place(ids: ids, relativeTo: anchor, after: after) }
        case .header(let folder):
            if target.edge == nil {
                return loadDraggedEntries(info) { ids in model.move(ids: ids, to: folder) }
            }
            guard let provider = info.itemProviders(for: [.fmFolder]).first else { return false }
            provider.loadDataRepresentation(forTypeIdentifier: FolderOrder.dragType) { data, _ in
                guard let data, let name = String(data: data, encoding: .utf8) else { return }
                DispatchQueue.main.async {
                    guard let index = FolderOrder.dropIndex(folders: model.folders, dragged: name, target: folder, after: after,
                                                           pinned: model.showArchived ? [] : Set(model.pinnedFolders))
                    else { return }
                    withAnimation(.easeOut(duration: 0.15)) { model.moveFolder(name, to: index) }
                }
            }
            return true
        }
    }
}

/// Entry rows share the same payload reader with folder headers.
private func loadDraggedEntries(_ info: DropInfo, perform: @escaping ([String]) -> Void) -> Bool {
    guard let provider = info.itemProviders(for: [.plainText, .text]).first,
          let type = [UTType.utf8PlainText, .plainText, .text].first(where: {
              provider.hasItemConformingToTypeIdentifier($0.identifier) })
    else { return false }
    provider.loadDataRepresentation(forTypeIdentifier: type.identifier) { data, _ in
        guard let data, let text = String(data: data, encoding: .utf8) else { return }
        let ids = AppModel.droppedIDs(text)
        guard !ids.isEmpty else { return }
        DispatchQueue.main.async { perform(ids) }
    }
    return true
}

struct InsertionLine: View {
    let edge: VerticalEdge?

    var body: some View {
        if let edge {
            Capsule()
                .fill(Color.accentColor)
                .frame(height: 2)
                .transition(.identity)
                .frame(maxHeight: .infinity, alignment: edge == .top ? .top : .bottom)
                .allowsHitTesting(false)
        }
    }
}
