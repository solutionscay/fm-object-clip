import AppKit
import Combine
import FMClipCore
import SwiftUI
import UniformTypeIdentifiers

/// The state of the main window. All calls come on the main thread (the watcher timer runs on the main run loop).
final class AppModel: ObservableObject {
    @Published private(set) var entries: [HistoryEntry] = [] { didSet { invalidateList() } }
    @Published private(set) var folders: [String] = [] { didSet { invalidateList() } }
    /// The pinned folders (a subset of `folders`).
    @Published private(set) var pinnedFolders: [String] = [] { didSet { invalidateList() } }
    @Published var pinnedExpanded: Bool {
        didSet {
            invalidateList()
            defaults.set(!pinnedExpanded, forKey: "pinnedCollapsed")
            dropHiddenSelection()
        }
    }
    /// The archived folders (a subset of `folders`).
    @Published private(set) var archivedFolders: [String] = [] { didSet { invalidateList() } }
    /// False: the list shows the active folders and entries. True (View > Show Archived): the list shows only the
    /// archived folders and entries. Each entry shows in one of the two views.
    @Published var showArchived = false {
        didSet {
            guard showArchived != oldValue else { return }
            invalidateList()
            selectedFolder = nil
            selectedNoFolder = false
            dropHiddenSelection()
        }
    }
    /// The page of the main window: the history (the list and the detail pane) or the settings.
    enum Page { case history, settings }
    @Published var page: Page = .history
    /// The folders that show their entries. The app keeps this set between launches.
    @Published var expandedFolders: Set<String> {
        didSet {
            invalidateList()
            UserDefaults.standard.set(Array(expandedFolders).sorted(), forKey: Self.expandedKey)
            dropHiddenSelection()
        }
    }
    /// The folder row that the user clicked last: Rename Folder and Delete Folder in the File menu act on it.
    @Published var selectedFolder: String? { didSet { if selectedFolder != nil { selectedNoFolder = false } } }
    /// True when the user clicked the group row "No Folder" last.
    @Published var selectedNoFolder = false
    /// Toolbar and View menu order. Scripts includes both whole scripts and script steps.
    static let filters: [FMClass?] = [nil, .XMSC, .XMTB, .XMFD, .XML2]
    @Published var filter: FMClass? { didSet { invalidateList(); dropHiddenSelection() } }
    @Published var search = "" { didSet { invalidateList(); dropHiddenSelection() } }
    /// The selected entries (one or more). An entry selection clears the folder selection, so that only entry rows show
    /// as selected.
    @Published private(set) var listSelection = ListSelection() {
        didSet {
            if !listSelection.isEmpty {
                collapsedClip = nil
                selectedFolder = nil
                selectedNoFolder = false
            }
        }
    }

    /// The one selected entry id: nil when no entry or more than one entry is selected. Set it to select one entry.
    var selection: HistoryEntry.ID? {
        get { listSelection.single }
        set { if let id = newValue { listSelection.select(id) } else { listSelection.clear() } }
    }

    /// The ids of the visible entries, in the order of the tree.
    var visibleIDs: [HistoryEntry.ID] { listCache.ids }

    /// The selected entries that the list shows, in the order of the tree.
    var selectedEntries: [HistoryEntry] {
        let list = listCache
        return listSelection.ids.compactMap { list.clipIndex[$0] }.sorted().map { list.clips[$0] }
    }

    func isSelected(_ id: HistoryEntry.ID) -> Bool { listSelection.ids.contains(id) }

    /// A click on an entry row: Cmd toggles the entry, Shift selects a range, else only this entry.
    func click(_ id: HistoryEntry.ID, modifiers: NSEvent.ModifierFlags) {
        if modifiers.contains(.command) {
            listSelection.toggle(id, order: visibleIDs)
        } else if modifiers.contains(.shift) {
            listSelection.extend(to: id, order: visibleIDs)
        } else {
            listSelection.select(id)
        }
    }

    // MARK: - Context menu of an entry row (the Finder rule)

    /// The entry row under the mouse pointer. The mouse monitor in ContentView reads it on a right-click.
    var hoveredEntry: HistoryEntry.ID?

    /// A right-click (or Control-click) on an entry row. If the row is in the selection, the selection does not
    /// change, and the context menu acts on all the selected entries. If not, only this row is selected first.
    func contextClick(_ id: HistoryEntry.ID) {
        if !listSelection.ids.contains(id) { listSelection.select(id) }
    }

    /// The entries that the context menu of this row acts on: the selection if the row is in it, else the row only.
    func contextTargets(for id: HistoryEntry.ID) -> [HistoryEntry] {
        isSelected(id) ? selectedEntries : visibleEntry(id).map { [$0] } ?? []
    }

    /// True when the context menu of this row acts on more than one entry. Then Copy, Rename and Save As are disabled.
    func contextActsOnMany(_ id: HistoryEntry.ID) -> Bool { contextTargets(for: id).count > 1 }

    /// The title of Delete in the context menu of this row: "Delete…" for one entry, "Delete 6 Entries…" for more.
    func contextDeleteTitle(for id: HistoryEntry.ID) -> String {
        deleteTitle(count: contextTargets(for: id).count)
    }

    /// "Delete…" or "Delete 6 Entries…". The ellipsis says that a question comes first: no ellipsis when the user
    /// turned the question off.
    func deleteTitle(count n: Int) -> String {
        (n > 1 ? "Delete \(n) Entries" : "Delete") + (asksBeforeDelete ? "…" : "")
    }

    /// "Delete Folder…", or "Delete Folder" when the question is off.
    var deleteFolderTitle: String { "Delete Folder" + (asksBeforeDelete ? "…" : "") }

    /// Delete in the context menu: deletes the entries of the menu, after the question.
    func contextDelete(_ id: HistoryEntry.ID) {
        contextClick(id)
        deleteSelected()
    }

    /// Move to Folder in the context menu: moves all the entries of the menu.
    func contextMove(_ id: HistoryEntry.ID, to folder: String?) {
        contextClick(id)
        moveSelected(to: folder)
    }

    /// New Folder in the Move to Folder menu: the entries of the menu go to the new folder.
    func contextNewFolder(_ id: HistoryEntry.ID) {
        contextClick(id)
        startNewFolder(moveSelected: true)
    }

    /// Copy, Rename and Save As in the context menu act on one entry only.
    func contextCopy(_ id: HistoryEntry.ID) {
        contextClick(id)
        guard !contextActsOnMany(id) else { return }
        copySelected()
    }

    func contextRename(_ id: HistoryEntry.ID) {
        contextClick(id)
        guard !contextActsOnMany(id) else { return }
        startRename()
    }

    func contextSave(_ id: HistoryEntry.ID) {
        contextClick(id)
        guard !contextActsOnMany(id) else { return }
        saveSelected()
    }

    /// Up or Down; with Shift the selection grows or shrinks.
    func moveSelection(by step: Int, extend: Bool) {
        listSelection.move(by: step, extend: extend, order: visibleIDs)
    }

    /// The view that takes the keyboard focus for the list (ListKeyView in ContentView).
    weak var listKeyView: NSView?

    /// Gives the keyboard focus to the list (not to the search field), so that Cmd+A, Edit > Select All, Delete and
    /// Edit > Delete act on the entries.
    func focusList() {
        guard let view = listKeyView, let window = view.window else { return }
        if window.firstResponder !== view { window.makeFirstResponder(view) }
    }

    /// Cmd+A in the list: selects all the visible entries (not the folder rows).
    func selectAll() {
        listSelection.selectAll(order: visibleIDs)
    }

    /// The undo manager of the window (ContentView sets it). Delete registers an Undo with it.
    weak var undoManager: UndoManager?

    /// The group "No Folder" is open (the default) or closed. The app keeps it between launches.
    @Published var noFolderExpanded: Bool {
        didSet {
            invalidateList()
            UserDefaults.standard.set(!noFolderExpanded, forKey: Self.noFolderCollapsedKey)
            dropHiddenSelection()
        }
    }

    private static let expandedKey = "expandedFolders"
    static let asksBeforeDeleteKey = "askBeforeDelete"
    static let recentFoldersKey = "recentFolders"

    /// True (the default): Delete of entries or of a folder asks first. The "Don’t ask again" check box of the
    /// question and the toggle on the Settings page set it to false.
    @Published var asksBeforeDelete: Bool { didSet { defaults.set(asksBeforeDelete, forKey: Self.asksBeforeDeleteKey) } }
    /// The open delete question, or nil (see AppModel+Delete.swift).
    @Published var deleteRequest: DeleteRequest?
    /// The folders that entries went to last, the most recent first (see AppModel+Move.swift).
    @Published var recentFolders: [String] { didSet { defaults.set(recentFolders, forKey: Self.recentFoldersKey) } }
    /// The entries that the Move to Folder sheet moves, or nil when the sheet is closed.
    @Published var moveRequest: MoveRequest?
    /// It goes up at each archive: the archive button in the toolbar bounces once.
    @Published private(set) var archiveBounce = 0
    /// It goes up at each change of the list (archive, unarchive, delete, move): the trackpad gives a light tap.
    @Published private(set) var changeTick = 0

    /// A change of the list: the toolbar bounce (for an archive) and the haptic tap.
    func noteChange(archived: Bool = false) {
        if archived { archiveBounce += 1 }
        changeTick += 1
    }

    /// True when the user turned on System Settings > Accessibility > Display > Reduce motion. Tests can set it.
    var reduceMotion: Bool = NSWorkspace.shared.accessibilityDisplayShouldReduceMotion

    /// Runs a change of the list in a standard animation, so that the other rows move to their new places. The
    /// rows that come or go have no transition (see SidebarList). Only for actions of the user in this app:
    /// a reload from disk has no animation (see `reloadFromDisk`).
    func animated(_ change: () -> Void) {
        withAnimation(reduceMotion ? .easeInOut(duration: 0.15) : .easeInOut(duration: 0.22), change)
    }
    private static let noFolderCollapsedKey = "noFolderCollapsed"
    @Published var errorMessage: String?
    @Published var showXML = false
    /// The settings from `settings.json` (see AppSettings.swift). The app reloads them when the file changes.
    @Published var settings = ClipSettings() { didSet { if settings.appearance != oldValue.appearance { applyAppearance() } } }
    /// True for the real app. Tests do not change the appearance of the process.
    private(set) var appliesAppearance = false

    private(set) var store: HistoryStore?
    private var watcher: ClipboardWatcher?
    private var textCache: [String: String] = [:]
    private var summaryCache: [String: String?] = [:]
    private var xmlCache: [String: NSAttributedString] = [:]
    /// The generation of the history that this model loaded (`HistoryStore.generation`). A Replace, also by the CLI,
    /// writes a new one: then the Undo actions and the caches belong to the old history.
    private var loadedGeneration: String?

    /// - Parameters:
    ///   - store: the history; nil opens the history of the app. Tests give a store in a temporary folder.
    ///   - watch: watch the clipboard and the history folder. Tests use false.
    /// The history folder of the `-HistoryFolder PATH` launch argument (the `HistoryFolder` user default), or nil.
    /// Tests and demos use it, so that the app does not open the real history. The window shows it in a footer note.
    static let historyFolderOverride = HistoryStore.folder(
        override: UserDefaults.standard.string(forKey: HistoryStore.folderOverrideKey))

    /// The history folder that the app opens: the override, else the default folder.
    static var appHistoryFolder: URL { historyFolderOverride ?? HistoryStore.defaultFolder }

    /// The override folder when this model uses it (the app), for the footer note and the About panel. Nil in tests.
    private(set) var historyOverride: URL?

    /// The preferences of the window that are not in `settings.json` (ask before delete, recent folders).
    /// Tests give their own suite, so that they do not change the preferences of the app.
    let defaults: UserDefaults

    init(store: HistoryStore? = nil, watch: Bool = true, defaults: UserDefaults = .standard) {
        self.defaults = defaults
        pinnedExpanded = !defaults.bool(forKey: "pinnedCollapsed")
        asksBeforeDelete = defaults.object(forKey: Self.asksBeforeDeleteKey) as? Bool ?? true
        recentFolders = defaults.stringArray(forKey: Self.recentFoldersKey) ?? []
        expandedFolders = Set(UserDefaults.standard.stringArray(forKey: Self.expandedKey) ?? [])
        noFolderExpanded = !UserDefaults.standard.bool(forKey: Self.noFolderCollapsedKey)
        // The model has the observer, not the list: the menu bar reads the rows also when no list is on screen.
        localeObserver = NotificationCenter.default.publisher(for: NSLocale.currentLocaleDidChangeNotification)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in self?.localeDidChange() }
        do {
            if store == nil { historyOverride = Self.historyFolderOverride }
            let store = try store ?? HistoryStore(folder: Self.appHistoryFolder)
            self.store = store
            entries = store.entries
            folders = store.folders
            archivedFolders = store.archivedFolders
            pinnedFolders = store.pinnedFolders
            settings = store.settings
            loadedGeneration = store.generation
        } catch {
            errorMessage = "Cannot open the history in \((store?.folder ?? Self.appHistoryFolder).path): \(error.localizedDescription)"
            return
        }
        guard watch else { return }
        appliesAppearance = true
        applyAppearance()
        let watcher = ClipboardWatcher(onOther: { [weak self] in self?.store?.forgetRestore() }) { [weak self] objects in
            self?.capture(objects)
        }
        watcher.start()
        self.watcher = watcher
        // Another process (fmclip, or a second app) can change the history. Then reload it.
        folderWatcher = HistoryFolderWatcher(folder: self.store?.folder ?? Self.appHistoryFolder) { [weak self] in self?.reloadFromDisk() }
    }

    private var folderWatcher: HistoryFolderWatcher?
    private var localeObserver: AnyCancellable?

    /// The order by name and the search use the current locale, so the rows can change with no change of the history.
    /// No animation, as for a write by another process (#50).
    private func localeDidChange() {
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            objectWillChange.send()
            invalidateList()
            dropHiddenSelection()
        }
    }

    /// Reads the history again after a change on disk. The selection stays if its entry is still in the list.
    /// A folder that another process made starts expanded.
    /// The list changes with all animations off: a write by another process must not start an animated layout (#50).
    @discardableResult
    func reloadFromDisk() -> Bool {
        guard let store else { return false }
        let before = Set(folders)
        do { try store.reload() } catch { return false }  // a half-written file can not occur (atomic writes); try at the next change
        let generation = store.generation
        if generation != loadedGeneration {
            // The history was replaced (by this app or by the CLI). An Undo of an earlier change must not act on the
            // new history, and an id can have other XML now.
            loadedGeneration = generation
            undoManager?.removeAllActions()
            clearCaches()
        }
        var transaction = Transaction(animation: nil)
        transaction.disablesAnimations = true
        withTransaction(transaction) {
            let newSettings = store.settings
            if newSettings != settings { settings = newSettings }
            guard store.entries != entries || store.folders != folders || store.archivedFolders != archivedFolders || store.pinnedFolders != pinnedFolders else { return }
            refresh()
            expandNewFolders(since: before)
        }
        return true
    }

    /// True while a type filter or a search is active. Then the tree shows only the folders with a match, expanded.
    var isFiltering: Bool {
        filter != nil || !search.trimmingCharacters(in: .whitespaces).isEmpty
    }

    /// True if the entry matches the class filter and the search text. The search looks in the shown title and
    /// the note (`HistoryEntry.matchesSearch`).
    func matches(_ e: HistoryEntry) -> Bool {
        (filter == nil || e.cls == filter || (filter == .XMSC && e.cls == .XMSS)) && e.matchesSearch(search)
    }

    /// The rows of the list: folders with their entries, then the entries in no folder.
    var rows: [TreeRow] { listCache.rows }

    /// The rows and their lookups, made once for each change of the list. The window and the menus read them many
    /// times for each key press, and a selection change does not change them.
    private struct ListCache {
        let rows: [TreeRow]
        /// The place of each row, by `TreeRow.id`.
        let rowIndex: [TreeRow.ID: Int]
        /// The entries that the list shows. A pinned entry has two rows, but it is here once.
        let clips: [HistoryEntry]
        let ids: [HistoryEntry.ID]
        let clipIndex: [HistoryEntry.ID: Int]

        init(rows: [TreeRow]) {
            var clips: [HistoryEntry] = [], clipIndex: [HistoryEntry.ID: Int] = [:]
            for entry in rows.compactMap(\.entry) where clipIndex[entry.id] == nil {
                clipIndex[entry.id] = clips.count
                clips.append(entry)
            }
            self.rows = rows
            self.clips = clips
            self.clipIndex = clipIndex
            ids = clips.map(\.id)
            rowIndex = Dictionary(rows.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        }
    }

    private var cachedList: ListCache?
    /// It goes up each time the rows can change, so the list view does not compare all the rows.
    private(set) var listVersion = 0

    private var listCache: ListCache {
        if let cachedList { return cachedList }
        #if DEBUG
        SidebarCounts.rowRebuilds += 1
        #endif
        let list = ListCache(rows: HistoryTree.rows(
            entries: entries, folders: folders, expanded: expandedFolders, noFolderExpanded: noFolderExpanded,
            active: isFiltering, archivedFolders: Set(archivedFolders), showArchived: showArchived,
            pinnedFolders: Set(pinnedFolders), pinnedExpanded: pinnedExpanded, matches: matches))
        cachedList = list
        return list
    }

    /// Each property that `rows` reads calls this in its `didSet`, before anything there reads the rows. The current
    /// locale is an input too (see `localeDidChange`).
    private func invalidateList() {
        cachedList = nil
        listVersion += 1
    }

    /// The place of a row in `rows`.
    func rowIndex(_ id: TreeRow.ID) -> Int? { listCache.rowIndex[id] }

    /// The place of the first row of an entry: a pinned entry is in the Pinned section too, above its folder.
    func firstRowIndex(ofEntry id: HistoryEntry.ID) -> Int? {
        rowIndex(TreeRow.shortcutID(id)) ?? rowIndex(TreeRow.entryID(id))
    }

    /// The entry, only if the list shows it.
    private func visibleEntry(_ id: HistoryEntry.ID) -> HistoryEntry? {
        let list = listCache
        return list.clipIndex[id].map { list.clips[$0] }
    }

    /// The entries that the list shows now, in the order of the list.
    var filtered: [HistoryEntry] { listCache.clips }

    /// Removes the selected entries that the list does not show, for example after a search or a collapse.
    private func dropHiddenSelection() {
        guard !listSelection.isEmpty else { return }
        var pruned = listSelection
        pruned.prune(visible: visibleIDs)
        if pruned != listSelection { listSelection = pruned }
    }

    // A hidden clip must not be a target for Copy or Delete. Remember it only while its group is selected.
    private var collapsedClip: HistoryEntry.ID?

    func toggleGroup(_ folder: String?) {
        let expanded = folder.map(expandedFolders.contains) ?? noFolderExpanded
        let sameGroup = folder.map { selectedFolder == $0 } ?? selectedNoFolder
        let restore = sameGroup ? collapsedClip : nil
        collapsedClip = expanded && !isFiltering && selected?.folder == folder ? selection : nil
        selection = nil
        selectedFolder = folder
        selectedNoFolder = folder == nil
        guard !isFiltering else { return }

        if expanded {
            if let folder { expandedFolders.remove(folder) } else { noFolderExpanded = false }
        } else {
            if let folder { expandedFolders.insert(folder) } else { noFolderExpanded = true }
            if let restore, let entry = visibleEntry(restore), entry.folder == folder {
                selection = restore
            }
        }
    }

    /// The selected entry, only if the list shows it.
    var selected: HistoryEntry? {
        selection.flatMap(visibleEntry)
    }

    func text(for entry: HistoryEntry) -> String {
        if let t = textCache[entry.id] { return t }
        let t = (try? store?.data(for: entry)).flatMap { $0 }.map { String(decoding: $0, as: UTF8.self) } ?? ""
        textCache[entry.id] = t
        return t
    }

    /// The readable summary, or nil if the XML does not parse.
    func summary(for entry: HistoryEntry) -> String? {
        if let s = summaryCache[entry.id] { return s }
        let s = data(for: entry).flatMap { Summary.summary(for: entry.cls, data: $0) }
        summaryCache[entry.id] = s
        return s
    }

    /// The XML, indented and colored, for display only. Copy and Save As use the bytes as captured.
    func formattedXML(for entry: HistoryEntry) -> NSAttributedString {
        if let x = xmlCache[entry.id] { return x }
        let x = XMLHighlighter.attributed(XMLFormat.pretty(text(for: entry)))
        xmlCache[entry.id] = x
        return x
    }

    func data(for entry: HistoryEntry) -> Data? {
        try? store?.data(for: entry)
    }

    func capture(_ objects: [FMObject]) {
        guard let store else { return }
        let before = Set(store.folders)
        defer { expandNewFolders(since: before) }
        for obj in objects {
            do {
                let (entry, recorded) = try store.addWithResult(obj.data, cls: obj.cls, name: obj.name,
                                                                folder: obj.folder, order: obj.order)
                if recorded && isFiltering && !matches(entry) {
                    showNotice("New clip hidden by filter", seconds: 6, entryID: entry.id)
                }
                // A copy from FileMaker Pro is kept as it is. If the portal check finds a problem, say so now,
                // because Copy Entry asks before it copies this entry.
                if let message = PortalCheck.message(cls: obj.cls, data: obj.data) {
                    errorMessage = "The app kept the capture, but Copy Entry will ask before it copies it.\n" + message
                }
            } catch { errorMessage = "Cannot keep the capture: \(error.localizedDescription)" }
        }
        refresh()
    }

    /// The entry that shows the "Copied" mark now, for about one second after a copy.
    @Published var copiedID: HistoryEntry.ID?
    private var copiedClear: DispatchWorkItem?

    /// Puts the entry on the clipboard with its class. The watcher ignores this change, so it makes no new entry.
    /// The entry keeps its time and its place, also when FileMaker Pro writes the clipboard again (see RestoreRecord).
    /// For a layout entry with a portal child outside the first portal row (PortalCheck), the app asks first.
    /// The app reads the bytes once. After "Copy Anyway", it copies those bytes with the class of that entry, and
    /// does not read the file again. If the history changed while the question was open (a Replace, a delete, or
    /// other XML for the id), it does not copy, and it says so.
    func copy(_ entry: HistoryEntry, to pasteboard: NSPasteboard = .general) {
        guard let store else { return }
        let data: Data
        do { data = try store.data(for: entry) } catch {
            errorMessage = "Cannot read the entry \(entry.id): \(error.localizedDescription)"
            return
        }
        guard let message = PortalCheck.message(cls: entry.cls, data: data) else { return write(entry, data, to: pasteboard) }
        let generation = store.generation
        askPortalCopy(message) { [weak self] ok in
            guard ok, let self, let store = self.store else { return }
            self.reloadFromDisk()
            guard store.generation == generation, let now = store.entry(id: entry.id),
                  now.cls == entry.cls, now.sha256 == HistoryStore.sha256(data)
            else {
                self.errorMessage = "The history changed while the question was open, so the app did not copy the entry."
                return
            }
            self.write(entry, data, to: pasteboard)
        }
    }

    /// Puts the bytes on the clipboard as the entry. The watcher ignores this change.
    private func write(_ entry: HistoryEntry, _ data: Data, to pasteboard: NSPasteboard) {
        guard let store else { return }
        guard let count = store.copy(entry, data: data, to: pasteboard) else { errorMessage = "The clipboard refused the data."; return }
        watcher?.ignore(changeCount: count)
        showCopied(entry.id)
    }

    /// Asks before a copy of an entry that the portal check refuses, and calls the answer (true: copy).
    /// Nil shows the sheet on the window. Tests set it, because a test can not click a sheet.
    var confirmPortalCopy: ((_ message: String, _ answer: @escaping (Bool) -> Void) -> Void)?

    private func askPortalCopy(_ message: String, answer: @escaping (Bool) -> Void) {
        if let confirmPortalCopy { return confirmPortalCopy(message, answer) }
        let alert = Self.portalCopyAlert(message: message)
        let done = { (response: NSApplication.ModalResponse) in answer(response == .alertSecondButtonReturn) }
        // A sheet, not runModal: a modal loop that starts in the key monitor does not get the keyboard.
        if let window = NSApp.keyWindow ?? NSApp.mainWindow {
            alert.beginSheetModal(for: window, completionHandler: done)
        } else {
            done(alert.runModal())
        }
    }

    /// The question before a copy that the portal check refuses. Cancel is the default button, so Return does not
    /// copy. The second button copies anyway.
    static func portalCopyAlert(message: String) -> NSAlert {
        let alert = NSAlert()
        alert.messageText = "Copy this layout entry anyway?"
        alert.informativeText = message
        alert.addButton(withTitle: "Cancel")
        alert.addButton(withTitle: "Copy Anyway")
        return alert
    }

    private func showCopied(_ id: HistoryEntry.ID) {
        copiedClear?.cancel()
        copiedID = id
        let clear = DispatchWorkItem { [weak self] in
            if self?.copiedID == id { self?.copiedID = nil }
        }
        copiedClear = clear
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.1, execute: clear)
    }

    /// Reads the history again after a restore from a backup. The caches go: an id can have other XML now.
    func reloadAfterRestore() {
        clearCaches()
        reloadFromDisk()
    }

    private func clearCaches() {
        textCache = [:]
        summaryCache = [:]
        xmlCache = [:]
        scriptLabels = [:]
    }

    /// Forgets the cached text, summary and XML of the entries that are gone or whose bytes changed (another sha256),
    /// so that the window never shows other XML than Copy Entry copies.
    private func dropStaleCaches(old: [HistoryEntry], new: [HistoryEntry]) {
        let now = Dictionary(new.map { ($0.id, $0.sha256) }, uniquingKeysWith: { a, _ in a })
        for e in old where now[e.id] != e.sha256 {
            textCache[e.id] = nil
            summaryCache[e.id] = nil
            xmlCache[e.id] = nil
            scriptLabels[e.sha256] = nil
        }
    }

    func refresh() {
        guard let store else { return }
        dropStaleCaches(old: entries, new: store.entries)
        entries = store.entries
        folders = store.folders
        archivedFolders = store.archivedFolders
        pinnedFolders = store.pinnedFolders
        if let f = selectedFolder, !visibleFolderRows.contains(f) { selectedFolder = nil }
        // Forget the open state of folders that do not exist now (deleted or renamed, also by another process).
        let known = expandedFolders.intersection(folders)
        if known != expandedFolders { expandedFolders = known }
        dropHiddenSelection()
    }

    /// A new folder starts expanded (from --folder, New Folder or Move to Folder).
    private func expandNewFolders(since before: Set<String>) {
        let new = folders.filter { !before.contains($0) }
        if !new.isEmpty { expandedFolders.formUnion(new) }
    }

    private var scriptLabels: [String: String] = [:]

    func typeLabel(_ entry: HistoryEntry) -> String {
        guard entry.cls == .XMSC else { return entry.cls.label }
        if let label = scriptLabels[entry.sha256] { return label }
        let label = data(for: entry).map(Titles.isSingleScript) == true ? "Script" : entry.cls.label
        scriptLabels[entry.sha256] = label
        return label
    }

    var fileNames: [String] {
        var seen = Set<String>()
        return entries.compactMap(\.fmFile).filter { seen.insert($0).inserted }
    }

    /// Keep the current file visible even if it is older than the ten most recent names.
    func menuFiles(for entry: HistoryEntry) -> [String] {
        var recent = Array(fileNames.prefix(10))
        if let current = entry.fmFile, !recent.contains(current) { recent.append(current) }
        return recent
    }

    func contextFile(_ id: String, name: String?) {
        let ids = Set(contextTargets(for: id).map(\.id))
        do {
            try store?.setFileName(ids: ids, name: name)
            refresh()
        } catch { errorMessage = error.localizedDescription }
    }

    func otherFile(_ id: String) {
        contextClick(id)
        if selectedEntries.count == 1 { startRename() }
        else {
            promptFile = ""
            prompt = .files(Set(selectedEntries.map(\.id)))
        }
    }

    enum Prompt {
        case renameEntry(HistoryEntry)
        case files(Set<String>)
        case newFolder(moveEntries: [HistoryEntry.ID])
        case renameFolder(String)

        var title: String {
            switch self {
            case .renameEntry, .files: return "Edit Info"
            case .newFolder: return "New Folder"
            case .renameFolder: return "Rename Folder"
            }
        }

        var button: String {
            switch self {
            case .renameEntry, .files: return "Save"
            case .newFolder: return "Make Folder"
            default: return "Rename"
            }
        }

        var message: String {
            switch self {
            case .files(let ids): return "Set the FileMaker file for \(ids.count) clips. Leave it empty to clear it."
            case .renameEntry(let e): return "Leave the name empty to show the automatic title: \(e.title). Leave the FileMaker file empty to clear it."
            case .newFolder(let ids):
                switch ids.count {
                case 0: return "Give the folder a name."
                case 1: return "The app moves the selected entry to the new folder."
                default: return "The app moves the \(ids.count) selected entries to the new folder."
                }
            case .renameFolder(let f): return "The entries in \"\(f)\" stay in the folder."
            }
        }
    }

    @Published var prompt: Prompt?
    @Published var promptText = ""

    @Published var promptFile = ""
    @Published var promptNote = ""

    func startRename() {
        guard let entry = selected else { return }
        promptFile = entry.fmFile ?? ""
        promptText = entry.name ?? ""
        promptNote = entry.note ?? ""
        prompt = .renameEntry(entry)
    }

    /// Opens the New Folder dialog. With moveSelected, the selected entry goes to the new folder.
    func startNewFolder(moveSelected: Bool = false) {
        promptText = ""
        prompt = .newFolder(moveEntries: moveSelected ? selectedEntries.map(\.id) : [])
    }

    func startRenameFolder(_ name: String) {
        promptText = name
        prompt = .renameFolder(name)
    }

    /// Does the action of the dialog with the text in its field.
    func finishPrompt() {
        guard let store, let prompt else { return }
        self.prompt = nil
        let before = Set(store.folders)
        defer { expandNewFolders(since: before) }
        do {
            switch prompt {
            case .renameEntry(let entry):
                // Compare with the sheet snapshot. A different writer may have changed a field since then.
                func changed(_ text: String, _ old: String?) -> String? { text == (old ?? "") ? nil : text }
                try store.updateInfo(id: entry.id, name: changed(promptText, entry.name),
                                     fmFile: changed(promptFile, entry.fmFile), note: changed(promptNote, entry.note))
            case .files(let ids):
                try store.setFileName(ids: ids, name: promptFile)
            case .newFolder(let ids):
                let folder = try store.makeFolder(promptText)
                if !ids.isEmpty {
                    moveAndSelect(ids, to: folder)
                    return
                }
            case .renameFolder(let old):
                try store.renameFolder(old, to: promptText)
                let new = store.existingFolder(promptText) ?? old
                if expandedFolders.contains(old) { expandedFolders.remove(old); expandedFolders.insert(new) }
                if selectedFolder == old { selectedFolder = new }
                recentFolders = recentFolders.map { $0 == old ? new : $0 }
                refresh()
                return
            }
        } catch {
            errorMessage = error.localizedDescription
        }
        refresh()
    }

    /// Deletes the folder. Its entries stay in the history, in no folder (the entries of an archived folder stay
    /// archived). Edit > Undo (Cmd+Z) puts the folder back at its place, with its entries and its archive mark.
    func deleteFolder(_ name: String) {
        guard let store, let current = store.existingFolder(name), let index = store.folders.firstIndex(of: current) else { return }
        let wasPinned = store.pinnedFolders.contains(current)
        let wasArchived = store.isFolderArchived(current)
        // The bytes too: the limit can delete the oldest entries that go to no folder, and Undo puts them back.
        let items: [(HistoryEntry, Data)] = store.entries.filter { $0.folder == current }.compactMap { e in
            (try? store.data(for: e)).map { (e, $0) }
        }
        let wasExpanded = expandedFolders.contains(current)
        do { try store.deleteFolder(current) } catch {
            errorMessage = error.localizedDescription
            return
        }
        animated {
            expandedFolders.remove(current)
            if selectedFolder == current { selectedFolder = nil }
            refresh()
        }
        noteChange()
        undoManager?.registerUndo(withTarget: self) { model in
            model.restoreFolder(current, at: index, archived: wasArchived, pinned: wasPinned, items: items, expanded: wasExpanded)
        }
        undoManager?.setActionName("Delete Folder “\(current)”")
    }

    /// The Undo of `deleteFolder(_:)`: the folder comes back at its old place, with its entries and its archive mark.
    /// Redo deletes it again.
    func restoreFolder(_ name: String, at index: Int, archived: Bool, pinned: Bool = false, items: [(HistoryEntry, Data)], expanded: Bool) {
        guard let store else { return }
        animated {
            do {
                try store.makeFolder(name)
                try store.insert(items.filter { store.entry(id: $0.0.id) == nil })  // the entries that the limit deleted
                try store.restoreArchiveState(items.map { HistoryStore.ArchiveState(id: $0.0.id, folder: name, archived: $0.0.archived) })
                try store.moveFolder(name, to: index, withinPinGroup: false)
                if pinned { try store.setFolderPinned(name, true) }
                if archived { try store.setFolderArchived(name, true) }
            } catch { errorMessage = "Cannot put the folder back: \(error.localizedDescription)" }
            refresh()
            if expanded { expandedFolders.insert(name) }
        }
        undoManager?.registerUndo(withTarget: self) { model in model.deleteFolder(name) }
        undoManager?.setActionName("Delete Folder “\(name)”")
    }

    /// Moves a folder to a new position in the list (0 is the first). Its entries stay in it.
    /// Edit > Undo (Cmd+Z) puts the folder back at its old position.
    func moveFolder(_ name: String, to index: Int) {
        guard let store, let from = store.folders.firstIndex(of: name) else { return }
        do { try store.moveFolder(name, to: index) } catch { errorMessage = error.localizedDescription }
        refresh()
        guard let to = folders.firstIndex(of: name), to != from else { return }
        undoManager?.registerUndo(withTarget: self) { model in model.moveFolder(name, to: from) }
        undoManager?.setActionName("Move Folder")
    }

    /// True when the selected folder can move one place up (offset -1) or down (offset 1): File > Move Folder Up/Down.
    func canMoveSelectedFolder(by offset: Int) -> Bool {
        guard let f = selectedFolder else { return false }
        return canMoveFolder(f, by: offset)
    }

    /// Moves the selected folder one place up (offset -1) or down (offset 1), with Undo.
    func moveSelectedFolder(by offset: Int) {
        guard let f = selectedFolder else { return }
        moveFolder(f, by: offset)
    }

    /// The folders that Move Folder Up and Move Folder Down step through: the active folders in the main list, the
    /// archived folders in the archive view. A step over a hidden folder goes to the next folder of the same view.
    var orderedFolders: [String] {
        folders.filter { archivedFolders.contains($0) == showArchived }
    }

    func canMoveFolder(_ name: String, by offset: Int) -> Bool {
        let order = folderPeers(name)
        guard let i = order.firstIndex(of: name) else { return false }
        return order.indices.contains(i + offset)
    }

    /// Moves a folder one place up or down among the folders of this view, with Undo.
    func moveFolder(_ name: String, by offset: Int) {
        let order = folderPeers(name)
        guard let i = order.firstIndex(of: name), order.indices.contains(i + offset),
              let to = folders.firstIndex(of: order[i + offset]) else { return }
        moveFolder(name, to: to)
    }

    /// The folder rows that the list can show now (for the selection of a folder row).
    var visibleFolderRows: [String] {
        rows.compactMap { if case .folder(let name, _, _) = $0.kind { return name } else { return nil } }
    }

    /// Moves an entry to a folder, or to no folder (nil).
    func move(_ id: HistoryEntry.ID, to folder: String?) {
        move(ids: [id], to: folder)
    }

    /// Moves entries to a folder, or to no folder (nil): a drop of one or more entries on a group row.
    func move(ids: [HistoryEntry.ID], to folder: String?) {
        moveEntries(ids, to: folder, select: false)
    }

    private func moveEntries(_ ids: [String], to folder: String?, select: Bool) {
        guard let store, !ids.isEmpty else { return }
        let before = Set(store.folders)
        do {
            let undo = try store.moveWithUndo(ids: ids, to: folder)
            let target = store.existingFolder(folder ?? "")
            let moving = Set(ids)
            animated {
                refresh()
                expandNewFolders(since: before)
                if select { revealEntries(moving) }
            }
            noteRecentFolder(target)
            let verb = moving.count == 1 ? "Move" : "Move \(moving.count) Entries"
            registerPlacementUndo(undo, ids: moving, name: "\(verb) to \(target == nil ? "Uncategorized" : "Folder")")
            if !undo.isEmpty { noteChange() }
        } catch { errorMessage = error.localizedDescription }
    }

    func place(ids: [String], relativeTo anchor: String, after: Bool) {
        guard let store else { return }
        do {
            let undo = try store.place(ids: ids, relativeTo: anchor, after: after)
            refresh()
            let dragged = Set(ids)
            let name = dragged.count == 1 ? "Reorder" : "Reorder \(dragged.count) Entries"
            registerPlacementUndo(undo, ids: dragged, name: name)
        } catch { errorMessage = error.localizedDescription }
    }

    func registerPlacementUndo(_ undo: HistoryStore.PlacementUndo, ids: Set<String>, name: String) {
        guard !undo.isEmpty, let undoManager else { return }
        undoManager.registerUndo(withTarget: self) { model in
            guard let store = model.store else { return }
            do {
                let inverse = try store.restorePlacement(undo, keeping: ids)
                model.animated {
                    model.refresh()
                    if !ids.isEmpty { model.revealEntries(ids) }
                }
                model.registerPlacementUndo(inverse, ids: ids, name: name)
            } catch { model.errorMessage = error.localizedDescription }
        }
        undoManager.setActionName(name)
    }

    /// Reveal the moved clips in their current groups, respecting the active search and archive view.
    private func revealEntries(_ ids: Set<String>) {
        let affected = entries.filter { ids.contains($0.id) && isArchived($0) == showArchived }
        expandedFolders.formUnion(affected.compactMap(\.folder))
        if affected.contains(where: { $0.folder == nil }) { noFolderExpanded = true }
        listSelection.selectAll(order: visibleIDs.filter(ids.contains))
    }

    func count(in folder: String) -> Int {
        entries.filter { $0.folder == folder }.count
    }

    /// The folders of the Move to Folder menus: the active folders, and in the archive view also the archived folders.
    /// The main list never offers an archived folder, because an entry that goes there leaves the list.
    var moveTargets: [String] {
        showArchived ? folders : folders.filter { !archivedFolders.contains($0) }
    }

    // MARK: - Archive

    func isFolderArchived(_ name: String) -> Bool { archivedFolders.contains(name) }

    /// True when the entry is archived, or its folder is archived.
    func isArchived(_ entry: HistoryEntry) -> Bool {
        HistoryTree.isArchived(entry, archivedFolders: Set(archivedFolders))
    }

    /// The number of archived entries (the entry or its folder) and of archived folders, for the Settings page.
    var archivedEntryCount: Int { entries.filter(isArchived).count }

    /// File > Archive in the main list, File > Unarchive in the archive view.
    var archiveMenuTitle: String {
        let n = selectedEntries.count
        let verb = showArchived ? "Unarchive" : "Archive"
        return n > 1 ? "\(verb) \(n) Entries" : verb
    }

    /// True when File > Archive (or Unarchive) can act. Unarchive of an entry in an archived folder moves the entry to
    /// the uncategorized group; the folder stays archived.
    var canArchiveSelection: Bool {
        archiveTargets(selectedEntries).isEmpty == false
    }

    /// The entries that Archive (main list) or Unarchive (archive view) changes.
    func archiveTargets(_ list: [HistoryEntry]) -> [HistoryEntry] {
        showArchived ? list.filter(isArchived) : list.filter { !isArchived($0) }
    }

    /// Archives the selected entries (main list) or puts them back (archive view). Edit > Undo reverses it.
    func archiveSelected() {
        let ids = archiveTargets(selectedEntries).map(\.id)
        if showArchived { unarchive(ids: ids) } else { setArchived(ids: ids, true) }
    }

    func contextArchive(_ id: HistoryEntry.ID) {
        contextClick(id)
        archiveSelected()
    }

    /// The title of Archive in the context menu of this row.
    func contextArchiveTitle(for id: HistoryEntry.ID) -> String {
        let n = contextTargets(for: id).count
        let verb = showArchived ? "Unarchive" : "Archive"
        return n > 1 ? "\(verb) \(n) Entries" : verb
    }

    func contextCanArchive(_ id: HistoryEntry.ID) -> Bool {
        !archiveTargets(contextTargets(for: id)).isEmpty
    }

    /// Archives (true) or unarchives (false) the entries, with Undo.
    func setArchived(ids: [HistoryEntry.ID], _ archived: Bool) {
        guard let store, !ids.isEmpty else { return }
        let changed: [HistoryEntry]
        do { changed = try store.setArchived(ids: ids, archived) } catch {
            errorMessage = error.localizedDescription
            return
        }
        animated { refresh() }
        guard !changed.isEmpty else { return }
        noteChange(archived: archived)
        let changedIDs = changed.map(\.id)
        undoManager?.registerUndo(withTarget: self) { model in model.setArchived(ids: changedIDs, !archived) }
        let what = changed.count == 1 ? "“\(changed[0].displayTitle)”" : "\(changed.count) Entries"
        undoManager?.setActionName("\(archived ? "Archive" : "Unarchive") \(what)")
    }

    /// Puts archived entries back in the main list, with Undo. An entry in an archived folder goes to the uncategorized
    /// group (the folder stays archived), and a short note says so. Undo puts each entry back in its folder.
    func unarchive(ids: [HistoryEntry.ID]) {
        guard let store, !ids.isEmpty else { return }
        let result: HistoryStore.UnarchiveResult
        do { result = try store.unarchive(ids: ids) } catch {
            errorMessage = error.localizedDescription
            return
        }
        animated { refresh() }
        guard !result.changed.isEmpty else { return }
        noteChange()
        if !result.movedToUncategorized.isEmpty {
            let n = result.movedToUncategorized.count
            showNotice(n == 1 ? "Moved to \(uncategorizedName)" : "Moved \(n) entries to \(uncategorizedName)")
        }
        let previous = result.previous
        undoManager?.registerUndo(withTarget: self) { model in model.restoreArchiveState(previous) }
        let what = result.changed.count == 1 ? "“\(result.changed[0].displayTitle)”" : "\(result.changed.count) Entries"
        undoManager?.setActionName("Unarchive \(what)")
    }

    /// The Undo of `unarchive(ids:)`: each entry goes back to its folder and its archive mark. Redo unarchives again.
    func restoreArchiveState(_ states: [HistoryStore.ArchiveState]) {
        guard let store, !states.isEmpty else { return }
        let changed: [HistoryEntry]
        do { changed = try store.restoreArchiveState(states) } catch {
            errorMessage = error.localizedDescription
            return
        }
        animated { refresh() }
        guard !changed.isEmpty else { return }
        let ids = changed.map(\.id)
        undoManager?.registerUndo(withTarget: self) { model in model.unarchive(ids: ids) }
        let what = changed.count == 1 ? "“\(changed[0].displayTitle)”" : "\(changed.count) Entries"
        undoManager?.setActionName("Unarchive \(what)")
    }

    // MARK: - Notice

    /// A short note at the bottom of the window (for example "Moved to Uncategorized"). It goes after a few seconds.
    @Published private(set) var notice: String?
    private(set) var noticeEntryID: HistoryEntry.ID?
    private var noticeClear: DispatchWorkItem?

    func showNotice(_ text: String, seconds: Double = 3, entryID: HistoryEntry.ID? = nil) {
        noticeClear?.cancel()
        noticeEntryID = entryID
        notice = text
        let clear = DispatchWorkItem { [weak self] in
            self?.clearNotice()
        }
        noticeClear = clear
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: clear)
    }

    private func clearNotice() {
        noticeEntryID = nil
        notice = nil
    }

    func showHiddenClip() {
        guard let id = noticeEntryID else { return }
        clearNotice()
        guard reloadFromDisk(), let entry = store?.entry(id: id) else { return }
        filter = nil
        search = ""
        showArchived = isArchived(entry)
        revealEntries([id])
        focusList()
    }

    /// Archives (true) or unarchives (false) a folder with all its entries, with Undo.
    func setFolderArchived(_ name: String, _ archived: Bool) {
        guard let store, isFolderArchived(name) != archived else { return }
        do { try store.setFolderArchived(name, archived) } catch {
            errorMessage = error.localizedDescription
            return
        }
        animated {
            if selectedFolder == name { selectedFolder = nil }
            refresh()
        }
        noteChange(archived: archived)
        undoManager?.registerUndo(withTarget: self) { model in model.setFolderArchived(name, !archived) }
        undoManager?.setActionName("\(archived ? "Archive" : "Unarchive") Folder")
    }

    // MARK: - Copy Name

    /// Puts the title of the entry (the name, else the automatic title) on the clipboard as plain text. The app does
    /// not keep plain text, so this makes no entry.
    func copyName(_ entry: HistoryEntry, to pasteboard: NSPasteboard = .general) {
        pasteboard.clearContents()
        pasteboard.setString(entry.displayTitle, forType: .string)
        showNameCopied(entry.id)
    }

    func contextCopyName(_ id: HistoryEntry.ID) {
        contextClick(id)
        guard !contextActsOnMany(id), let e = selected else { return }
        copyName(e)
    }

    /// The entry whose name the app copied last, for about one second (the copy icon in the detail pane shows a check).
    @Published var nameCopiedID: HistoryEntry.ID?
    private var nameCopiedClear: DispatchWorkItem?

    private func showNameCopied(_ id: HistoryEntry.ID) {
        nameCopiedClear?.cancel()
        nameCopiedID = id
        let clear = DispatchWorkItem { [weak self] in
            if self?.nameCopiedID == id { self?.nameCopiedID = nil }
        }
        nameCopiedClear = clear
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.1, execute: clear)
    }

    // MARK: - Settings page

    /// Fm-object-clip > Settings… (Cmd+,): shows the settings page in the main window.
    func showSettings() { page = .settings }

    /// Back to the list (the History button, or Escape).
    func showHistory() {
        page = .history
        DispatchQueue.main.async { [weak self] in self?.focusList() }
    }

    func copySelected() {
        if let e = selected { copy(e) }
    }

    /// Deletes one entry. Edit > Undo (Cmd+Z) puts it back.
    func delete(_ id: HistoryEntry.ID) {
        delete(ids: [id])
    }

    /// Deletes the entries in one change. Edit > Undo (Cmd+Z) puts them all back in one step, with their names,
    /// folders and bytes.
    func delete(ids: [HistoryEntry.ID]) {
        guard let store, !ids.isEmpty else { return }
        let items: [(HistoryEntry, Data)] = ids.compactMap { id in
            guard let e = store.entry(id: id), let data = try? store.data(for: e) else { return nil }
            return (e, data)
        }
        do { try store.delete(ids: ids) } catch { errorMessage = "Cannot delete: \(error.localizedDescription)" }
        for id in ids {
            textCache[id] = nil
            summaryCache[id] = nil
            xmlCache[id] = nil
        }
        animated { refresh() }
        noteChange()
        if !items.isEmpty, let undoManager {
            undoManager.registerUndo(withTarget: self) { model in model.undelete(items) }
            undoManager.setActionName(Self.deleteActionName(items.map(\.0)))
        }
    }

    /// Puts deleted entries back (Undo of Delete) and selects them. Redo deletes them again.
    func undelete(_ items: [(HistoryEntry, Data)]) {
        guard let store else { return }
        do { try store.insert(items) } catch { errorMessage = "Cannot put the entries back: \(error.localizedDescription)" }
        animated {
            refresh()
            for (entry, _) in items {
                if let folder = entry.folder { expandedFolders.insert(folder) } else { noFolderExpanded = true }
            }
            let ids = Set(items.map(\.0.id))
            listSelection.selectAll(order: visibleIDs.filter { ids.contains($0) })
        }
        let entries = items.map(\.0)
        undoManager?.registerUndo(withTarget: self) { model in model.delete(ids: entries.map(\.id)) }
        undoManager?.setActionName(Self.deleteActionName(entries))
    }

    static func deleteActionName(_ entries: [HistoryEntry]) -> String {
        entries.count == 1 ? "Delete “\(entries[0].displayTitle)”" : "Delete \(entries.count) Entries"
    }

    /// Left Arrow: closes the group of the selected entry (and selects the group row), or the selected group.
    func collapseCurrentGroup() {
        guard !isFiltering else { return }
        if let entry = selected {
            toggleGroup(entry.folder.flatMap { folders.contains($0) ? $0 : nil })
        } else if let f = selectedFolder {
            expandedFolders.remove(f)
        } else if selectedNoFolder {
            noFolderExpanded = false
        }
    }

    /// Right Arrow: opens the selected group.
    func expandCurrentGroup() {
        guard !isFiltering else { return }
        if let f = selectedFolder, !expandedFolders.contains(f) { toggleGroup(f) }
        else if selectedNoFolder && !noFolderExpanded { toggleGroup(nil) }
    }

    /// True when the File menu Delete and the Delete key can delete: at least one selected entry is in the list.
    var canDeleteSelection: Bool { !selectedEntries.isEmpty }

    /// The title of File > Delete: "Delete…" for one entry, "Delete 6 Entries…" for more.
    var deleteMenuTitle: String { deleteTitle(count: selectedEntries.count) }

    /// Deletes the selected entries: File > Delete, the Delete key, Edit > Delete. The app asks first (see
    /// `requestDelete(ids:)`).
    func deleteSelected() {
        requestDelete(ids: selectedEntries.map(\.id))
    }

    /// Moves the selected entries to a folder, or to no folder (nil). The entries stay selected.
    func moveSelected(to folder: String?) {
        moveAndSelect(selectedEntries.map(\.id), to: folder)
    }

    /// Moves the entries to a folder, or to no folder (nil), opens that group and selects the entries.
    func moveAndSelect(_ ids: [HistoryEntry.ID], to folder: String?) {
        moveEntries(ids, to: folder, select: true)
    }

    /// Saves the XML of the entry to a file that the user selects.
    func saveSelected() {
        guard let entry = selected, let data = data(for: entry) else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.xml]
        let name = entry.displayTitle.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        panel.nameFieldStringValue = String(name.prefix(80)) + ".xml"
        guard panel.runModal() == .OK, let url = panel.url else { return }
        do { try data.write(to: url, options: .atomic) } catch { errorMessage = "Cannot save the file: \(error.localizedDescription)" }
    }

    func showAbout() {
        var credits = "A history of the FileMaker Pro objects on the clipboard."
        if let historyOverride { credits += "\n\nHistory folder (-HistoryFolder): \(historyOverride.path)" }
        NSApp.orderFrontStandardAboutPanel(options: [
            .applicationName: "fm-object-clip",
            .credits: NSAttributedString(string: credits,
                                         attributes: [.font: NSFont.systemFont(ofSize: 11), .foregroundColor: NSColor.secondaryLabelColor]),
        ])
        NSApp.activate(ignoringOtherApps: true)
    }

    func openHelp() {
        NSWorkspace.shared.open(URL(string: "https://github.com/solutionscay/fm-object-clip/wiki")!)
    }
}
