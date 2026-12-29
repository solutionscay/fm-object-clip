import AppKit
import SwiftUI
import XCTest
@testable import FMClipCore
@testable import FMObjectClip

/// The work of the sidebar for one key press, as counts, and the scroll to the selected row.
@MainActor
final class SidebarWorkTests: XCTestCase {
    private var folder: URL!
    private var window: NSWindow?
    private var saved: [String: Any?] = [:]

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("fm-object-clip-tests-\(UUID().uuidString)")
        for key in ["expandedFolders", "noFolderCollapsed"] { saved[key] = UserDefaults.standard.object(forKey: key) }
    }

    override func tearDown() async throws {
        window?.contentView = nil
        window = nil
        for (key, value) in saved { UserDefaults.standard.set(value, forKey: key) }
        try? FileManager.default.removeItem(at: folder)
    }

    private func settle(_ seconds: Double = 0.05) {
        window?.contentView?.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(seconds))
        window?.contentView?.layoutSubtreeIfNeeded()
    }

    private func host<V: View>(_ view: V) {
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 600), styleMask: .borderless,
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = NSHostingView(rootView: view)
        self.window = window
        settle()
    }

    /// 20 open folders with 50 clips each. Clip n is in folder n / 50.
    private func makeModel(archived: Bool = false) throws -> AppModel {
        let store = try HistoryStore(folder: folder)
        store.folders = (0..<20).map { "Folder \($0)" }
        store.entries = (0..<1000).map { i in
            HistoryEntry(id: "clip-\(i)", cls: .XMSS, time: "2026-11-20T17:21:29.755Z", title: "Step", sha256: "\(i)",
                         source: "clipboard", name: String(format: "Clip %04d", i), folder: store.folders[i / 50])
        }
        if archived { store.archivedFolders = store.folders }
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "SidebarWorkTests"))
        defaults.removePersistentDomain(forName: "SidebarWorkTests")
        let model = AppModel(store: store, watch: false, defaults: defaults)
        model.expandedFolders = Set(store.folders)
        return model
    }

    private func sidebarScroll() throws -> NSScrollView {
        func find(_ view: NSView) -> [NSScrollView] { (view as? NSScrollView).map { [$0] } ?? view.subviews.flatMap(find) }
        return try XCTUnwrap(find(try XCTUnwrap(window?.contentView)).max {
            ($0.documentView?.frame.height ?? 0) < ($1.documentView?.frame.height ?? 0)
        })
    }

    // MARK: - Counts

    /// The guard: the work for one selection change must not grow with the library. Before, one arrow key made the
    /// rows 3 times, made each row above the target, and ran the body of each row on screen.
    func testOneSelectionChangeDoesLittleWork() throws {
        let model = try makeModel()
        host(ContentView().environmentObject(model).environmentObject(AppUpdater()))
        model.selection = "clip-900"  // far below: about 900 rows are above it
        settle()

        SidebarCounts.reset()
        model.moveSelection(by: 1, extend: false)
        settle()
        XCTAssertEqual(model.selection, "clip-901")
        XCTAssertEqual(SidebarCounts.rowRebuilds, 0)
        XCTAssertLessThan(SidebarCounts.rowBuilds, 200, "only the rows near the visible part")
        XCTAssertLessThanOrEqual(SidebarCounts.rowBodies, 6, "the two rows that change, and rows that scroll in")

        SidebarCounts.reset()
        model.click("clip-903", modifiers: [])
        settle()
        XCTAssertEqual(SidebarCounts.rowRebuilds, 0)
        XCTAssertLessThan(SidebarCounts.rowBuilds, 200)
        XCTAssertLessThanOrEqual(SidebarCounts.rowBodies, 6)

        // The reads of the menu bar.
        SidebarCounts.reset()
        _ = (model.selected, model.selectedEntries, model.pinMenuTitle, model.canArchiveSelection, model.deleteMenuTitle)
        XCTAssertEqual(SidebarCounts.rowRebuilds, 0)

        // A change of the list makes the rows once. The controls: the counters do count.
        SidebarCounts.reset()
        model.search = "Clip 09"
        settle()
        XCTAssertEqual(SidebarCounts.rowRebuilds, 1)
        XCTAssertGreaterThan(SidebarCounts.rowBodies, 0)
    }

    func testAModelChangeThatTheListDoesNotShowDoesNoWork() throws {
        let model = try makeModel()
        host(ContentView().environmentObject(model).environmentObject(AppUpdater()))
        SidebarCounts.reset()
        model.showXML.toggle()
        settle()
        XCTAssertEqual(SidebarCounts.rowRebuilds + SidebarCounts.rowBuilds + SidebarCounts.rowBodies, 0)
    }

    func testADropTargetDoesNotUpdateTheRows() throws {
        let model = try makeModel()
        let feedback = ListDropFeedback()
        host(SidebarList(state: SidebarState(model), model: model, feedback: feedback).equatable().environmentObject(model))
        SidebarCounts.reset()
        // No mouse button is down in a test, so the release timer clears the target soon. Look before that.
        feedback.enter(ListDropTarget(row: .clip("clip-3"), edge: .top))
        window?.contentView?.layoutSubtreeIfNeeded()
        feedback.update(ListDropTarget(row: .clip("clip-3"), edge: .bottom))
        window?.contentView?.layoutSubtreeIfNeeded()
        XCTAssertEqual(SidebarCounts.rowBuilds + SidebarCounts.rowBodies, 0)
        feedback.clear()
    }

    // MARK: - The cached rows

    /// Each input of the rows must drop the cache.
    func testTheRowsFollowEachInput() throws {
        let model = try makeModel()
        let store = try XCTUnwrap(model.store)
        func check(_ what: String, _ change: () -> Void) {
            let before = model.rows
            _ = model.filtered
            change()
            let fresh = HistoryTree.rows(
                entries: model.entries, folders: model.folders, expanded: model.expandedFolders,
                noFolderExpanded: model.noFolderExpanded, active: model.isFiltering,
                archivedFolders: Set(model.archivedFolders), showArchived: model.showArchived,
                pinnedFolders: Set(model.pinnedFolders), pinnedExpanded: model.pinnedExpanded, matches: model.matches)
            XCTAssertNotEqual(before, fresh, "\(what): the test must change the rows")
            XCTAssertEqual(model.rows, fresh, what)
            var seen = Set<String>()
            let clips = fresh.compactMap(\.entry).filter { seen.insert($0.id).inserted }
            XCTAssertEqual(model.filtered, clips, what)
            XCTAssertEqual(model.visibleIDs, clips.map(\.id), what)
            for (i, row) in fresh.enumerated() { XCTAssertEqual(model.rowIndex(row.id), i, what) }
            for id in Set(before.map(\.id)).subtracting(fresh.map(\.id)) {
                XCTAssertNil(model.rowIndex(id), "\(what): \(id) is not in the list")
            }
        }
        check("entries") {
            store.entries[0].folder = nil
            store.entries[1].pinned = true
            model.refresh()
        }
        // A pinned clip shows twice, is one entry, and its first row is in the Pinned section.
        XCTAssertEqual(model.rows.filter { $0.entry?.id == "clip-1" }.count, 2)
        XCTAssertEqual(model.filtered.filter { $0.id == "clip-1" }.count, 1)
        XCTAssertEqual(model.firstRowIndex(ofEntry: "clip-1"), 1)
        check("pinnedExpanded") { model.pinnedExpanded = false }
        XCTAssertEqual(model.firstRowIndex(ofEntry: "clip-1"), model.rowIndex("entry:clip-1"))
        check("noFolderExpanded") { model.noFolderExpanded.toggle() }
        check("folders") { store.folders.swapAt(3, 4); model.refresh() }
        check("pinnedFolders") { store.pinnedFolders = ["Folder 9"]; model.refresh() }
        check("archivedFolders") { store.archivedFolders = ["Folder 2"]; model.refresh() }
        check("expandedFolders") { model.expandedFolders.remove("Folder 5") }
        check("showArchived") { model.showArchived = true }
        check("showArchived off") { model.showArchived = false }
        check("search") { model.search = "Clip 001" }
        check("search off") { model.search = "" }
        check("filter") { model.filter = .XMTB }
    }

    /// A hidden clip leaves the selection at once: the cache goes before `dropHiddenSelection` reads the rows.
    func testAHiddenSelectionGoesAtOnce() throws {
        let model = try makeModel()
        model.selection = "clip-10"
        XCTAssertEqual(model.selected?.id, "clip-10")
        model.search = "Clip 0500"
        XCTAssertNil(model.selection)
        XCTAssertNil(model.selected)
        model.search = ""
        model.selectAll()
        model.expandedFolders = ["Folder 1"]
        XCTAssertEqual(model.selectedEntries.map(\.id), (50..<100).map { "clip-\($0)" })
    }

    /// The order by name and the search use the current locale. The model must see the change with no list on screen.
    /// A test cannot change the locale of its process, so this looks for new rows, a publish and a new selection check.
    func testALocaleChangeMakesTheRowsAgain() throws {
        let model = try makeModel()
        _ = model.rows
        let version = model.listVersion
        model.selection = "a clip that the list does not show"
        var published = 0
        let watch = model.objectWillChange.sink { published += 1 }
        defer { watch.cancel() }
        NotificationCenter.default.post(name: NSLocale.currentLocaleDidChangeNotification, object: nil)
        settle()
        XCTAssertGreaterThan(model.listVersion, version)
        XCTAssertGreaterThan(published, 0)
        XCTAssertNil(model.selection)

        // With no selection, nothing reads the rows before this. The counter is for all models, so start it after the post.
        _ = model.rows
        NotificationCenter.default.post(name: NSLocale.currentLocaleDidChangeNotification, object: nil)
        settle()
        SidebarCounts.reset()
        _ = model.rows
        XCTAssertEqual(SidebarCounts.rowRebuilds, 1)
    }

    /// The rows on screen show the time in the new form after a change of the region settings.
    func testARegionChangeUpdatesTheRowsOnScreen() throws {
        let model = try makeModel()
        host(ContentView().environmentObject(model).environmentObject(AppUpdater()))
        for name in [NSLocale.currentLocaleDidChangeNotification, .NSSystemTimeZoneDidChange, .NSCalendarDayChanged] {
            SidebarCounts.reset()
            NotificationCenter.default.post(name: name, object: nil)
            settle()
            XCTAssertGreaterThan(SidebarCounts.rowBodies, 5, name.rawValue)
        }
    }

    // MARK: - Scroll to the selected row

    private func top(_ model: AppModel, _ id: String) throws -> CGFloat {
        SidebarList.inset + SidebarList.rowTop(try XCTUnwrap(model.firstRowIndex(ofEntry: id)))
    }

    func testTheSelectedRowScrollsIntoView() throws {
        let model = try makeModel()
        host(ContentView().environmentObject(model).environmentObject(AppUpdater()))
        let clip = try sidebarScroll().contentView
        let start = clip.bounds.minY
        model.selection = "clip-3"
        settle()
        XCTAssertEqual(clip.bounds.minY, start, "a visible row does not scroll the list")

        model.selection = "clip-500"  // below: it stops at the bottom edge
        settle()
        XCTAssertEqual(clip.bounds.maxY, try top(model, "clip-500") + SidebarList.rowHeight, accuracy: 1)
        let still = clip.bounds.minY
        model.moveSelection(by: -1, extend: false)
        settle()
        XCTAssertEqual(clip.bounds.minY, still)

        model.selection = "clip-300"  // above: it stops at the top edge
        settle()
        XCTAssertEqual(clip.bounds.minY, try top(model, "clip-300"), accuracy: 1)
    }

    /// The archive banner and the footer note cover the edges of the list. The row must be between them.
    func testTheSelectedRowIsNotUnderTheBannerOrTheFooter() throws {
        struct Host: View {
            @ObservedObject var model: AppModel
            let feedback: ListDropFeedback
            var body: some View {
                SidebarList(state: SidebarState(model), model: model, feedback: feedback).equatable()
                    .safeAreaInset(edge: .top, spacing: 0) { ArchiveBanner() }
                    .safeAreaInset(edge: .bottom, spacing: 0) { HistoryOverrideNote(folder: URL(fileURLWithPath: "/tmp/history")) }
            }
        }
        let model = try makeModel(archived: true)
        model.showArchived = true
        host(Host(model: model, feedback: ListDropFeedback()).environmentObject(model))
        let scroll = try sidebarScroll()
        let clip = scroll.contentView
        let insets = scroll.contentInsets
        XCTAssertGreaterThan(insets.top, 15)
        XCTAssertGreaterThan(insets.bottom, 15)
        model.selection = "clip-500"
        settle()
        XCTAssertEqual(clip.bounds.maxY - insets.bottom, try top(model, "clip-500") + SidebarList.rowHeight, accuracy: 1)
        model.selection = "clip-300"
        settle()
        XCTAssertEqual(clip.bounds.minY + insets.top, try top(model, "clip-300"), accuracy: 1)
    }

    /// The rows and the focus can change together, for example in the Undo of a delete. The content is too short then.
    func testANewRowAtTheEndScrollsIntoView() throws {
        let model = try makeModel()
        model.expandedFolders = Set((0..<19).map { "Folder \($0)" })
        host(ContentView().environmentObject(model).environmentObject(AppUpdater()))
        let clip = try sidebarScroll().contentView
        model.animated {
            model.expandedFolders.insert("Folder 19")
            model.selection = "clip-999"
        }
        settle(0.5)
        let y = try top(model, "clip-999")
        XCTAssertGreaterThanOrEqual(y, clip.bounds.minY)
        XCTAssertLessThanOrEqual(y + SidebarList.rowHeight, clip.bounds.maxY + 1)
    }

    // MARK: - The selection and the size of the list change together

    /// The whole row is in the visible part: under the toolbar and the banner, above the footer.
    private func assertVisible(_ model: AppModel, _ id: String, _ what: String = "", line: UInt = #line) throws {
        let scroll = try sidebarScroll()
        let y = try top(model, id)
        let part = scroll.contentView.bounds
        XCTAssertGreaterThanOrEqual(y, part.minY + scroll.contentInsets.top - 1, what, line: line)
        XCTAssertLessThanOrEqual(y + SidebarList.rowHeight, part.maxY - scroll.contentInsets.bottom + 1, what, line: line)
    }

    private func hostWindow(_ model: AppModel) {
        host(ContentView().environmentObject(model).environmentObject(AppUpdater()))
    }

    /// With and without the animation of a user action.
    private func eachWay(_ model: AppModel, _ change: () -> Void, animated: Bool) {
        if animated { model.animated(change) } else { change() }
        settle(0.5)
    }

    func testTheSelectedRowIsVisibleWhenTheListShrinks() throws {
        for animated in [false, true] {
            let model = try makeModel()
            hostWindow(model)
            model.selection = "clip-990"
            settle()
            eachWay(model, {
                model.expandedFolders = ["Folder 3", "Folder 4", "Folder 5"]
                model.selection = "clip-299"
            }, animated: animated)
            try assertVisible(model, "clip-299", "animated: \(animated)")

            model.expandedFolders = Set(model.folders)
            model.selection = "clip-990"
            settle(0.5)
            eachWay(model, {
                model.search = "Clip 0"
                model.selection = "clip-500"
            }, animated: animated)
            try assertVisible(model, "clip-500", "search, animated: \(animated)")
        }
    }

    func testTheSelectedRowIsVisibleWhenAGroupAboveItOpensOrCloses() throws {
        for animated in [false, true] {
            let model = try makeModel()
            hostWindow(model)
            model.selection = "clip-700"
            settle()
            eachWay(model, {
                model.expandedFolders.subtract(["Folder 1", "Folder 2", "Folder 3"])
                model.selection = "clip-600"
            }, animated: animated)
            try assertVisible(model, "clip-600", "close, animated: \(animated)")
            eachWay(model, {
                model.expandedFolders.formUnion(["Folder 1", "Folder 2", "Folder 3"])
                model.selection = "clip-620"
            }, animated: animated)
            try assertVisible(model, "clip-620", "open, animated: \(animated)")
        }
    }

    /// "Show" in a notice opens the archive view and selects the clip in one change. The banner comes with it.
    func testTheSelectedRowIsVisibleWhenTheArchiveBannerAppears() throws {
        for (from, to) in [("clip-999", "clip-300"), ("clip-0", "clip-500")] {
            let model = try makeModel()
            let store = try XCTUnwrap(model.store)
            store.archivedFolders = (0..<15).map { "Folder \($0)" }
            model.refresh()
            hostWindow(model)
            model.selection = from == "clip-0" ? "clip-750" : from
            settle()
            let before = try sidebarScroll().contentInsets.top
            model.showArchived = true
            model.selection = to
            settle(0.5)
            XCTAssertGreaterThan(try sidebarScroll().contentInsets.top, before + 15, "the banner is there")
            try assertVisible(model, to)
        }
    }

    func testTheSelectedRowIsVisibleWhenTheWindowChangesSize() throws {
        let model = try makeModel()
        hostWindow(model)
        for (height, id) in [(400.0, "clip-500"), (900, "clip-300"), (350, "clip-320"), (700, "clip-999")] {
            window?.setContentSize(NSSize(width: 1000, height: height))
            model.selection = id
            settle(0.2)
            try assertVisible(model, id, "\(height)")
            model.selection = "clip-400"
            window?.setContentSize(NSSize(width: 900, height: height - 50))
            settle(0.2)
            try assertVisible(model, "clip-400", "\(height) - 50")
        }
    }

    // MARK: - A scroll that waits for the layout

    /// A scroll view that is too short for the target until `grow`.
    private final class Reveal {
        let scroll = NSScrollView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        let anchor = RevealAnchorView(frame: NSRect(x: 0, y: 0, width: 300, height: 200))
        let revealer = RowRevealer()
        var order: [String]
        var y: CGFloat { scroll.contentView.bounds.minY }

        init(_ order: [String], inScrollView: Bool = true) {
            self.order = order
            anchor.revealer = revealer
            revealer.anchor = anchor
            if inScrollView { scroll.documentView = anchor }
        }
        func reveal(_ id: String) { revealer.reveal(id) { [unowned self] in self.order.firstIndex(of: $0) } }
        func grow() { anchor.setFrameSize(NSSize(width: 300, height: 2 * SidebarList.inset + CGFloat(order.count) * SidebarList.rowHeight)) }
        /// The scroll place that shows this row at the bottom edge.
        func bottom(_ id: String) -> CGFloat {
            SidebarList.inset + SidebarList.rowTop(order.firstIndex(of: id)! + 1) - scroll.contentView.bounds.height
        }
    }

    func testAWaitingScrollUsesThePlaceOfTheRowAfterAReorder() throws {
        let list = Reveal((0..<100).map { "\($0)" })
        list.reveal("50")
        settle()
        XCTAssertEqual(list.y, 0, "the content is too short")
        list.order.removeAll { $0 == "50" }
        list.order.insert("50", at: 80)
        list.grow()
        settle()
        XCTAssertEqual(list.y, list.bottom("50"), accuracy: 1)
        list.scroll.contentView.scroll(to: .zero)
        list.order.append("100")
        list.grow()
        settle()
        XCTAssertEqual(list.y, 0, "a finished scroll does not come again")
    }

    func testAWaitingScrollStopsWhenTheFocusOrTheClipGoes() throws {
        let cleared = Reveal((0..<100).map { "\($0)" })
        cleared.reveal("50")
        cleared.revealer.cancel()
        cleared.grow()
        settle()
        XCTAssertEqual(cleared.y, 0)

        let gone = Reveal((0..<100).map { "\($0)" })
        gone.reveal("50")
        gone.order.removeAll { $0 == "50" }
        gone.grow()
        settle()
        XCTAssertEqual(gone.y, 0)
        gone.order.append("50")  // it comes back later, with no new selection
        gone.grow()
        settle()
        XCTAssertEqual(gone.y, 0)
    }

    func testAWaitingScrollRunsWhenTheAnchorGetsAWindow() throws {
        let list = Reveal((0..<100).map { "\($0)" }, inScrollView: false)
        list.grow()
        list.reveal("50")
        settle()
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 300, height: 200), styleMask: .borderless,
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = list.scroll
        list.scroll.documentView = list.anchor
        settle()
        XCTAssertEqual(list.y, list.bottom("50"), accuracy: 1)
    }

    /// In the window: a filter hides the selected clip in the same change, then the list grows again.
    func testAnInterruptedSelectionDoesNotScrollLater() throws {
        let model = try makeModel()
        model.expandedFolders = ["Folder 0"]
        hostWindow(model)
        let clip = try sidebarScroll().contentView
        let start = clip.bounds.minY
        model.expandedFolders = Set(model.folders)
        model.selection = "clip-900"
        model.expandedFolders = ["Folder 0"]
        XCTAssertNil(model.selection)
        settle()
        model.expandedFolders = Set(model.folders)
        settle(0.3)
        XCTAssertEqual(clip.bounds.minY, start)
    }
}
