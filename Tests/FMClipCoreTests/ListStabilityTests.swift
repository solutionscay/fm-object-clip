import AppKit
import SwiftUI
import XCTest
@testable import FMClipCore
@testable import FMObjectClip

/// Issue #50: SwiftUI stayed in a layout loop after another process changed the history. A reload from disk must not
/// animate the list, and the list must follow repeated outside writes.
@MainActor
final class ListStabilityTests: XCTestCase {
    private var folder: URL!
    private var window: NSWindow?

    override func setUp() async throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("fm-object-clip-tests-\(UUID().uuidString)")
    }

    override func tearDown() async throws {
        window?.contentView = nil
        window = nil
        try? FileManager.default.removeItem(at: folder)
    }

    private func step(_ name: String) -> Data { Data("<fmxmlsnippet><Step name=\"\(name)\"/></fmxmlsnippet>".utf8) }

    private func host<V: View>(_ view: V) {
        let host = NSHostingView(rootView: view)
        let window = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 1000, height: 600), styleMask: .borderless,
                              backing: .buffered, defer: false)
        window.isReleasedWhenClosed = false
        window.contentView = host
        self.window = window
        settle()
    }

    private func settle() {
        window?.contentView?.layoutSubtreeIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.05))
        window?.contentView?.layoutSubtreeIfNeeded()
    }

    /// Records the transaction of each update of a view that shows the entries.
    private final class Log { var seen: [Transaction] = [] }
    private struct Probe: View {
        @ObservedObject var model: AppModel
        let log: Log
        var body: some View {
            Text("\(model.entries.count)").transaction { log.seen.append($0) }
        }
    }

    func testReloadFromDiskTurnsAnimationsOff() throws {
        let model = AppModel(store: try HistoryStore(folder: folder), watch: false)
        let log = Log()
        host(Probe(model: model, log: log))
        let other = try HistoryStore(folder: folder)

        // The control: a change by the user in this app does animate, so the probe can see an animation.
        log.seen = []
        try model.store?.add(step("Mine"), cls: .XMSS)
        model.animated { model.refresh() }
        settle()
        XCTAssertTrue(log.seen.contains { $0.animation != nil })

        log.seen = []
        try other.reload()
        try other.add(step("Outside"), cls: .XMSS)
        // Also when the reload runs inside an animated change.
        withAnimation { _ = model.reloadFromDisk() }
        settle()
        XCTAssertEqual(model.entries.count, 2)
        // SwiftUI can add a later update of its own, with the default transaction. That one has no animation either.
        let seen = log.seen.map { "animation: \($0.animation != nil), disabled: \($0.disablesAnimations)" }
        XCTAssertFalse(log.seen.contains { $0.animation != nil }, "\(seen)")
        XCTAssertTrue(log.seen.contains { $0.animation == nil && $0.disablesAnimations }, "\(seen)")
    }

    /// The real window contents, with rows that come and go above the others. A layout loop would hang this test.
    func testTheListFollowsRepeatedOutsideWrites() throws {
        let store = try HistoryStore(folder: folder)
        for i in 1...30 { try store.add(step("Row \(i)"), cls: .XMSS, name: "Row \(i)", folder: "Invoicing") }
        let model = AppModel(store: store, watch: false)
        model.expandedFolders = ["Invoicing"]
        host(ContentView().environmentObject(model).environmentObject(AppUpdater()))
        let other = try HistoryStore(folder: folder)
        for i in 1...10 {
            let ids = try ["A", "B"].map { try other.add(step("\($0) \(i)"), cls: .XMSS, name: "\($0) \(i)", folder: "Invoicing").id }
            XCTAssertTrue(model.reloadFromDisk())
            model.click(ids[0], modifiers: [])
            settle()
            XCTAssertEqual(model.entries.count, 32)
            try other.delete(ids: ids)
            XCTAssertTrue(model.reloadFromDisk())
            settle()
            XCTAssertEqual(model.entries.count, 30)
        }
    }

    func testScrollLargeLibrary() throws {
        let store = try HistoryStore(folder: folder)
        let suffix = String(repeating: " long title", count: 12)
        store.folders = (0..<64).map { "Folder \($0)" + suffix }
        store.pinnedFolders = Array(store.folders.prefix(5))
        store.entries = (0..<2048).map { i in
            HistoryEntry(id: "clip-\(i)", cls: .XMSS, time: "T", title: "Step", sha256: "\(i)", source: "clipboard",
                         note: i % 3 == 0 ? "Note\n" + suffix : nil, name: "Clip \(i)" + suffix,
                         folder: store.folders[i % 64], pinned: i % 31 == 0)
        }
        let previous = UserDefaults.standard.object(forKey: "expandedFolders")
        defer { UserDefaults.standard.set(previous, forKey: "expandedFolders") }
        let model = AppModel(store: store, watch: false)
        model.expandedFolders = Set(store.folders)
        host(ContentView().environmentObject(model).environmentObject(AppUpdater()))
        func scrollViews(_ view: NSView) -> [NSScrollView] {
            if let scroll = view as? NSScrollView { return [scroll] }
            return view.subviews.flatMap(scrollViews)
        }
        let scroll = try XCTUnwrap(scrollViews(try XCTUnwrap(window?.contentView)).first {
            ($0.documentView?.frame.height ?? 0) > 40000
        })
        let clip = scroll.contentView
        let document = try XCTUnwrap(scroll.documentView)
        let height = document.frame.height
        let end = height - clip.bounds.height
        for i in Array(0...40) + Array((0..<40).reversed()) {
            let y = end * CGFloat(i) / 40
            clip.scroll(to: NSPoint(x: 0, y: y))
            scroll.reflectScrolledClipView(clip)
            settle()
            XCTAssertEqual(document.frame.height, height, accuracy: 1)
            XCTAssertEqual(clip.bounds.minY, y, accuracy: 1)
        }

        // Focus still scrolls to the ForEach ID of an offscreen, unpinned clip.
        model.selection = "clip-2047"
        settle()
        XCTAssertGreaterThan(clip.bounds.minY, end * 0.95)
    }
}
