import AppKit
import FMClipCore
import SwiftUI

#if DEBUG
/// The work of the list, for the tests. Counts do not depend on the speed of the computer.
enum SidebarCounts {
    /// The times that the model made the rows from the history.
    static var rowRebuilds = 0
    /// The times that the list made one row (the closure of its ForEach).
    static var rowBuilds = 0
    /// The times that a clip row or a group row ran its body.
    static var rowBodies = 0

    static func reset() { rowRebuilds = 0; rowBuilds = 0; rowBodies = 0 }
}
#endif

/// The values of the model that the list shows. The list updates only when one of them changes, not at each change
/// of the model. On macOS 13 there is no tracking of single properties (`@Observable` needs macOS 14).
struct SidebarState: Equatable {
    /// `AppModel.listVersion`: it stands for the rows, the folders, their pins and their archive marks.
    let version: Int
    let selection: ListSelection
    let selectedFolder: String?
    let selectedNoFolder: Bool
    let copiedID: HistoryEntry.ID?
    let filter: FMClass?
    let search: String
    let filtering: Bool
    let showArchived: Bool
    let uncategorized: String

    init(_ model: AppModel) {
        version = model.listVersion
        selection = model.listSelection
        selectedFolder = model.selectedFolder
        selectedNoFolder = model.selectedNoFolder
        copiedID = model.copiedID
        filter = model.filter
        search = model.search
        filtering = model.isFiltering
        showArchived = model.showArchived
        uncategorized = model.uncategorizedName
    }
}

/// One list (a tree): each folder is a row with a disclosure triangle, and its entries show indented under it
/// when it is expanded. The entries in no folder come after the folders.
/// Custom rows instead of List, so that the selection is a soft tint and not the accent fill.
/// Click selects, double-click copies. The key monitor gives Up, Down, Return and Delete.
/// Rows come and go with no transition: a transition in the lazy stack can keep SwiftUI in a layout loop (#50).
/// `.identity` is necessary, because a row with no transition modifier fades in an animated change.
struct SidebarList: View, Equatable {
    let state: SidebarState
    /// Not observed: `state` has the values that the list shows. Actions and menus use the model.
    let model: AppModel
    let feedback: ListDropFeedback

    /// It goes up when the day, the time zone or the locale changes, so that the rows show their times again.
    @State private var timeVersion = 0
    @State private var revealer = RowRevealer()

    static let rowHeight: CGFloat = 28
    /// The space around the rows in the scroll view.
    static let inset: CGFloat = 10

    static func == (a: Self, b: Self) -> Bool { a.state == b.state && a.model === b.model && a.feedback === b.feedback }

    /// The top of a row, from the top of the first row.
    static func rowTop(_ index: Int) -> CGFloat { CGFloat(index) * rowHeight }

    var body: some View {
        let rows = model.rows
        // The row closure must capture the value itself: a change of the @State alone does not make the rows again.
        let times = timeVersion
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(rows) { row in
                    // Give the lazy stack one fixed-size child per ID, independent of the switch branch.
                    VStack(spacing: 0) { content(row, first: row.id == rows.first?.id, timeVersion: times) }
                        .frame(height: Self.rowHeight)
                        .transition(.identity)
                }
            }
            // One view follows the drag, so that a pointer move does not update the rows.
            .overlay(alignment: .top) { DropIndicator(model: model, feedback: feedback) }
            // A filter changes the visible rows immediately, even in an animated picker transaction.
            .animation(nil, value: state.filter)
            .animation(nil, value: state.search)
            .animation(nil, value: state.showArchived)
            .padding(Self.inset)
            .background(RevealAnchor(revealer: revealer))
        }
        .onChange(of: rows) { _ in feedback.clear() }
        .onChange(of: state.selection.focus) { id in
            // Not ScrollViewProxy.scrollTo: it makes each row above the target to find its place.
            if let id {
                revealer.reveal(id) { [weak model] in model?.firstRowIndex(ofEntry: $0) }
            } else {
                revealer.cancel()
            }
        }
        .onAppear { ShortTime.resetFormatters() }
        // ShortTime makes new formatters by itself. The rows on screen must show their times again.
        .onReceive(Self.timeChanges) { _ in timeVersion += 1 }
        .overlay {
            if rows.isEmpty {
                Text(state.showArchived
                     ? (state.filtering ? "No archived entries match." : "No archived folders or entries.\nTo archive, right-click a folder or an entry.")
                     : model.entries.isEmpty && model.folders.isEmpty
                     ? "No FileMaker objects yet.\nCopy scripts, script steps, tables, fields or layout objects in FileMaker Pro."
                     : "No entries match.")
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.secondary)
                    .padding()
            }
        }
    }

    private static let timeChanges = NotificationCenter.default.publisher(for: .NSCalendarDayChanged)
        .merge(with: NotificationCenter.default.publisher(for: .NSSystemTimeZoneDidChange),
               NotificationCenter.default.publisher(for: NSLocale.currentLocaleDidChangeNotification))
        .receive(on: DispatchQueue.main)

    @ViewBuilder private func content(_ row: TreeRow, first: Bool, timeVersion: Int) -> some View {
        #if DEBUG
        let _ = (SidebarCounts.rowBuilds += 1)
        #endif
        switch row.kind {
        case .pinned(let count, let expanded):
            GroupRow(model: model, feedback: feedback, folder: nil, count: count, expanded: expanded,
                     filtering: state.filtering, pinnedSection: true).equatable()
        case .shortcut(let entry):
            entryRow(entry, number: nil, indented: true, timeVersion: timeVersion)
        case .folder(let name, let count, let expanded):
            GroupRow(model: model, feedback: feedback, folder: name, count: count, expanded: expanded,
                     filtering: state.filtering, showsSeparator: !first, selected: state.selectedFolder == name,
                     pinned: model.pinnedFolders.contains(name), archived: model.isFolderArchived(name),
                     archiveView: state.showArchived, uncategorized: state.uncategorized).equatable()
        case .noFolder(let count, let expanded):
            GroupRow(model: model, feedback: feedback, folder: nil, count: count, expanded: expanded,
                     filtering: state.filtering, showsSeparator: !first, selected: state.selectedNoFolder,
                     archiveView: state.showArchived, uncategorized: state.uncategorized).equatable()
        case .entry(let clip, let indented):
            entryRow(clip.entry, number: clip.number, indented: indented, timeVersion: timeVersion)
        }
    }

    private func entryRow(_ entry: HistoryEntry, number: Int?, indented: Bool, timeVersion: Int) -> some View {
        EntryRow(model: model, feedback: feedback, entry: entry, number: number,
                 selected: state.selection.ids.contains(entry.id), indented: indented,
                 copied: state.copiedID == entry.id, noteMatched: entry.matchesNote(state.search),
                 uncategorized: state.uncategorized, timeVersion: timeVersion).equatable()
    }
}

/// The mark of a drop: a line at the edge of a row, or a frame around the folder that gets the entries.
struct DropIndicator: View {
    let model: AppModel
    @ObservedObject var feedback: ListDropFeedback

    var body: some View {
        if let target = feedback.target, let (id, leading) = row(target.row), let index = model.rowIndex(id) {
            ZStack {
                if let edge = target.edge {
                    InsertionLine(edge: edge)
                        .padding(.leading, leading)
                        .padding(.trailing, 8)
                } else {
                    RoundedRectangle(cornerRadius: 7).strokeBorder(Color.accentColor, lineWidth: 2)
                }
            }
            .frame(height: SidebarList.rowHeight)
            .padding(.top, SidebarList.rowTop(index))
            .allowsHitTesting(false)
        }
    }

    private func row(_ row: DropRow) -> (id: TreeRow.ID, leading: CGFloat)? {
        switch row {
        case .clip(let id): return (TreeRow.entryID(id), EntryRow.indent + 8)
        case .header(let folder): return (TreeRow.groupID(folder), 26)
        }
    }
}

// MARK: - Scroll to a row

/// Scrolls the list the least that shows the row of an entry. The rows have a fixed height, so the place of a row is
/// known and no row above it must be made first.
final class RowRevealer {
    weak var anchor: RevealAnchorView?
    /// The entry, not its place: the rows can change before the scroll.
    private var pending: HistoryEntry.ID?
    /// The place of the row of an entry now, or nil if the list does not show it.
    private var index: (HistoryEntry.ID) -> Int? = { _ in nil }

    /// New rows, the archive banner or a new window size can come in the same change as the new focus. Then the layout
    /// is not ready here. So scroll now, and look one time more after the layout.
    func reveal(_ id: HistoryEntry.ID, index: @escaping (HistoryEntry.ID) -> Int?) {
        pending = id
        self.index = index
        scroll()
        scrollAfterLayout()
    }

    func cancel() { pending = nil }

    /// The content has a new height, or the anchor is in a window now.
    fileprivate func scrollAfterLayout() {
        guard pending != nil else { return }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.scroll() else { return }
            self.pending = nil
        }
    }

    /// False if the content is too short for the row until the next layout.
    @discardableResult
    private func scroll() -> Bool {
        guard let pending else { return false }
        guard let index = index(pending) else {
            cancel()
            return false
        }
        let row = NSRect(x: 0, y: SidebarList.inset + SidebarList.rowTop(index), width: 1, height: SidebarList.rowHeight)
        guard let anchor, anchor.enclosingScrollView != nil, row.maxY <= anchor.bounds.maxY + 0.5 else { return false }
        // AppKit scrolls the least that is necessary, and not at all for a visible row. The toolbar, the archive banner
        // and the footer note are content insets of the scroll view, and AppKit keeps the row clear of them.
        anchor.scrollToVisible(row)
        return true
    }
}

/// An empty view behind all the rows. It finds the scroll view, and its height is the height of the content.
final class RevealAnchorView: NSView {
    var revealer: RowRevealer?
    override var isFlipped: Bool { true }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if window != nil { revealer?.scrollAfterLayout() }
    }

    override func setFrameSize(_ size: NSSize) {
        super.setFrameSize(size)
        revealer?.scrollAfterLayout()
    }
}

struct RevealAnchor: NSViewRepresentable {
    let revealer: RowRevealer

    func makeNSView(context: Context) -> RevealAnchorView {
        let view = RevealAnchorView()
        updateNSView(view, context: context)
        return view
    }

    func updateNSView(_ view: RevealAnchorView, context: Context) {
        view.revealer = revealer
        revealer.anchor = view
    }
}
