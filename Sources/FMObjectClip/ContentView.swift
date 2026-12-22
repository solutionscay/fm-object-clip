import FMClipCore
import SwiftUI

struct ContentView: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var updater: AppUpdater
    @Environment(\.openWindow) private var openWindow
    @Environment(\.undoManager) private var undoManager
    @State private var dropFeedback = ListDropFeedback()
    @State private var hoverID: String?
    @State private var cardID: String?
    @State private var keyMonitor: Any?
    @State private var mouseMonitor: Any?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// The default and minimum width of the list. Drag the divider to make the list wider (see ListResizeHandle).
    /// The settings page uses this default width for its sidebar.
    static let listWidth: CGFloat = ListWidth.minimum

    /// The width the operator set with the divider. Only a drag or a double-click changes it: a window resize does not.
    @AppStorage("listWidth") private var storedListWidth: Double = Double(ListWidth.minimum)
    /// The live width during a drag. The stored width changes when the drag ends.
    @State private var dragListWidth: CGFloat?

    /// The width of the list on screen: the stored (or live) width, clamped to the window.
    private func listWidth(in total: CGFloat) -> CGFloat {
        ListWidth.shown(dragListWidth ?? CGFloat(storedListWidth), in: total)
    }

    var body: some View {
        Group {
            switch model.page {
            case .history: history
            case .settings: SettingsPage()
            }
        }
        .background(HiddenWindowTitle())
        .modifier(NoToolbarTitle())
        .onAppear {
            AppDelegate.openMainWindow = { [openWindow] in openWindow(id: "main") }
            // The environment can give nil here. ListKeyView sets the undo manager of the window when it joins it.
            if let undoManager { model.undoManager = undoManager }
            // At launch the list has the keyboard focus, not the search field.
            DispatchQueue.main.async { model.focusList() }
            installKeyMonitor()
        }
        .onDisappear {
            if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
            keyMonitor = nil
            if let mouseMonitor { NSEvent.removeMonitor(mouseMonitor) }
            mouseMonitor = nil
        }
        .sheet(isPresented: Binding(get: { model.prompt != nil }, set: { if !$0 { model.prompt = nil } })) {
            if let prompt = model.prompt {
                NamePrompt(prompt: prompt)
            }
        }
        .onChange(of: reduceMotion) { model.reduceMotion = $0 }
        .modifier(ChangeFeedback(trigger: model.changeTick))
        .alert("fm-object-clip", isPresented: Binding(get: { model.errorMessage != nil }, set: { if !$0 { model.errorMessage = nil } })) {
            Button("OK") { model.errorMessage = nil }
        } message: {
            Text(model.errorMessage ?? "")
        }
    }

    /// The history page: the list on the left, the detail pane on the right, and the filter, archive and search
    /// controls in the toolbar.
    private var history: some View {
        GeometryReader { geo in
            HStack(spacing: 0) {
                list
                    .environmentObject(dropFeedback)
                    .modifier(DragSessionCleanup(feedback: dropFeedback))
                    .onDisappear { dropFeedback.clear() }
                    .overlay(alignment: .bottom) {
                        // A short note about the last action, for example "Moved to Uncategorized" after an unarchive.
                        ZStack {
                            if let notice = model.notice {
                                NoticeView(text: notice, onShow: model.noticeEntryID == nil ? nil : model.showHiddenClip)
                                    .padding(.bottom, 14)
                                    .transition(.opacity.combined(with: .move(edge: .bottom)))
                            }
                        }
                        .animation(.easeOut(duration: 0.2), value: model.notice)
                    }
                    .safeAreaInset(edge: .top, spacing: 0) {
                        if model.showArchived { ArchiveBanner() }
                    }
                    .safeAreaInset(edge: .bottom, spacing: 0) {
                        if let folder = model.historyOverride { HistoryOverrideNote(folder: folder) }
                    }
                    .background(ListKeyResponder(model: model))
                    .frame(width: listWidth(in: geo.size.width))
                    .frame(maxHeight: .infinity)
                    .background(SidebarBackground())
                Divider().opacity(0.4)
                    .overlay {
                        ListResizeHandle(width: listWidth(in: geo.size.width),
                                         maxWidth: ListWidth.limit(in: geo.size.width),
                                         dragWidth: $dragListWidth,
                                         storedWidth: $storedListWidth)
                    }
                    // Above the detail pane, so that the right half of the handle gets the pointer.
                    .zIndex(1)
                detail
                    .frame(minWidth: ListWidth.minDetail, maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .task(id: hoverID) {
            cardID = nil
            guard let id = hoverID else { return }
            do { try await Task.sleep(for: .milliseconds(500)) } catch { return }
            if hoverID == id { cardID = id }
        }
        .overlayPreferenceValue(HoverAnchor.self) { anchor in
            GeometryReader { geo in
                if let anchor, let cardID, cardID == hoverID,
                   let id = model.hoveredEntry, let entry = model.store?.entry(id: id) {
                    let top = geo[anchor].minY - 8
                    ClipInfo(entry: entry, stacked: true)
                        .alignmentGuide(.top) { size in -max(0, min(top, geo.size.height - size.height)) }
                        .frame(maxHeight: .infinity, alignment: .top)
                        .offset(x: listWidth(in: geo.size.width) + 6)
                        .allowsHitTesting(false)
                        .accessibilityHidden(true)
                }
            }
        }
        // On their own views: SwiftUI shows only one of several dialogs that sit on the same view.
        .background { Color.clear.modifier(DeleteConfirmation()) }
        .background {
            Color.clear.sheet(item: $model.moveRequest) { request in
                MoveToFolderSheet(request: request).environmentObject(model)
            }
        }
        .searchable(text: $model.search, placement: .toolbar, prompt: model.showArchived ? "Search Archive" : "Search")
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Picker("Class", selection: $model.filter) {
                    ForEach(AppModel.filters, id: \.self) { Text($0?.label ?? "All").tag($0) }
                }
                .pickerStyle(.segmented)
                .help("Filter by class")
            }
            // A found update that is not installed: click to open Sparkle's window (Install Update).
            if let version = updater.available {
                ToolbarItem(placement: .primaryAction) {
                    Button { updater.checkForUpdates() } label: {
                        Label("Update \(version)", systemImage: "arrow.down.circle")
                            .labelStyle(.titleAndIcon)
                    }
                    .help("fm-object-clip \(version) is ready to install. Click to install it and relaunch the app.")
                }
            }
            ToolbarItem(placement: .primaryAction) {
                Toggle(isOn: $model.showArchived) {
                    Label("Show Archived", systemImage: model.showArchived ? "archivebox.fill" : "archivebox")
                        .modifier(ArchiveBounce(trigger: model.archiveBounce, reduceMotion: reduceMotion))
                }
                .help(model.showArchived ? "Show the active folders and entries" : "Show the archived folders and entries")
            }
            ToolbarItem(placement: .primaryAction) {
                Button(action: model.showSettings) { Label("Settings", systemImage: "gearshape") }
                    .help("Settings (Cmd+,)")
            }
        }
    }

    // MARK: - List

    /// One list (a tree): each folder is a row with a disclosure triangle, and its entries show indented under it
    /// when it is expanded. The entries in no folder come after the folders.
    /// Custom rows instead of List, so that the selection is a soft tint and not the accent fill.
    /// Click selects, double-click copies. The key monitor gives Up, Down, Return and Delete.
    private var list: some View {
        let rows = model.rows
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(rows) { row in
                        switch row.kind {
                        case .pinned(let count, let expanded):
                            GroupRow(folder: nil, count: count, expanded: expanded, filtering: model.isFiltering,
                                     first: true, pinnedSection: true)
                                .transition(rowTransition)
                        case .shortcut(let entry):
                            entryRow(entry, number: nil, indented: true, rowID: row.id)
                                .transition(rowTransition)
                        case .folder(let name, let count, let expanded):
                            GroupRow(folder: name, count: count, expanded: expanded, filtering: model.isFiltering,
                                     first: row.id == rows.first?.id)
                                .transition(rowTransition)
                        case .noFolder(let count, let expanded):
                            GroupRow(folder: nil, count: count, expanded: expanded, filtering: model.isFiltering,
                                     first: row.id == rows.first?.id)
                                .transition(rowTransition)
                        case .entry(let clip, let indented):
                            entryRow(clip.entry, number: clip.number, indented: indented, rowID: row.id)
                                .transition(rowTransition)
                        }
                    }
                }
                // A filter changes the visible rows immediately, even in an animated picker transaction.
                .animation(nil, value: model.filter)
                .animation(nil, value: model.search)
                .animation(nil, value: model.showArchived)
                .padding(.horizontal, 10)
                .padding(.vertical, 10)
            }
            .onChange(of: rows) { _ in dropFeedback.clear() }
            .onChange(of: model.listSelection.focus) { id in
                if let id, let first = rows.first(where: { $0.entry?.id == id }) { proxy.scrollTo(first.id) }
            }
            .overlay {
                if rows.isEmpty {
                    Text(model.showArchived
                         ? (model.isFiltering ? "No archived entries match." : "No archived folders or entries.\nTo archive, right-click a folder or an entry.")
                         : model.entries.isEmpty && model.folders.isEmpty
                         ? "No FileMaker objects yet.\nCopy scripts, script steps, tables, fields or layout objects in FileMaker Pro."
                         : "No entries match.")
                        .multilineTextAlignment(.center)
                        .foregroundStyle(.secondary)
                        .padding()
                }
            }
        }
    }

    /// Rows that come or go (archive, unarchive, delete, move, Undo) slide in from the leading edge and fade. With
    /// Reduce Motion they only fade.
    private var rowTransition: AnyTransition {
        reduceMotion ? .opacity : .move(edge: .leading).combined(with: .opacity)
    }

    private func entryRow(_ entry: HistoryEntry, number: Int?, indented: Bool, rowID: String) -> some View {
        EntryRow(entry: entry, number: number, selected: model.isSelected(entry.id), indented: indented, copied: model.copiedID == entry.id)
            .id(rowID)
            .anchorPreference(key: HoverAnchor.self, value: .bounds) { cardID == rowID ? $0 : nil }
            .onDisappear { if hoverID == rowID { hoverID = nil } }
            // A drag of a selected row takes all the selected entries (one id on each line).
            .onDrag { NSItemProvider(object: model.dragIDs(for: entry.id).joined(separator: "\n") as NSString) }
            .onTapGesture(count: 2) {
                // A double-click copies; not while Cmd or Shift is down (then the clicks change the selection).
                if NSEvent.modifierFlags.intersection([.command, .shift]).isEmpty { model.copy(entry) }
            }
            .simultaneousGesture(TapGesture().onEnded {
                model.click(entry.id, modifiers: NSEvent.modifierFlags)
                model.focusList()  // leave the search field or the XML view: Cmd+A and Delete now act on the list
            })
            .onHover { inside in
                if inside && NSEvent.pressedMouseButtons == 0 { hoverID = rowID }
                else if hoverID == rowID { hoverID = nil }
                // The key monitor reads this row on a right-click, before the context menu opens.
                if inside { model.hoveredEntry = entry.id } else if model.hoveredEntry == entry.id { model.hoveredEntry = nil }
            }
            // The Finder rule: if the row is in the selection, each item acts on all the selected entries.
            .contextMenu { EntryMenu(entry: entry) }
    }

    /// A right-click or a Control-click on an entry row, before the context menu opens (the Finder rule): if the row
    /// is not in the selection, only this row is selected. A selection that contains the row does not change.
    private func installMouseMonitor() {
        guard mouseMonitor == nil else { return }
        let model = model
        mouseMonitor = NSEvent.addLocalMonitorForEvents(matching: [.rightMouseDown, .leftMouseDown, .otherMouseDown,
                                                            .scrollWheel, .leftMouseDragged, .rightMouseDragged]) { event in
            hoverID = nil
            guard event.type == .rightMouseDown || event.type == .leftMouseDown else { return event }
            guard event.type == .rightMouseDown || event.modifierFlags.contains(.control) else { return event }
            guard let window = event.window, !(window is NSPanel), window.attachedSheet == nil,
                  let id = model.hoveredEntry else { return event }
            model.contextClick(id)
            model.focusList()
            return event
        }
    }

    /// Up and Down move the selection and Return copies the entry, also while you type in the search field.
    /// Left closes the group of the selected entry (or the selected group). Right opens the selected group.
    /// Delete deletes the entry when no text field has the keyboard focus.
    /// The monitor does nothing when the XML view has the focus, or when Command, Option or Control is down.
    private func installKeyMonitor() {
        installMouseMonitor()
        guard keyMonitor == nil else { return }
        let model = model
        let feedback = dropFeedback
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            hoverID = nil
            if event.keyCode == 53 { feedback.clear() }
            // The delete question: Escape always cancels. For a folder, Return is on Cancel (the default button),
            // so Cancel has no Escape key of its own.
            if event.keyCode == 53, model.deleteRequest != nil {
                model.cancelDelete()
                return nil
            }
            // Not in a dialog, a panel (alert, Save As) or a sheet, and not while the Rename dialog is open.
            guard let window = event.window, window.isKeyWindow, !(window is NSPanel), window.sheetParent == nil,
                  window.attachedSheet == nil, model.prompt == nil, model.deleteRequest == nil,
                  model.moveRequest == nil else { return event }
            // The settings page: Escape goes back to the list. The other keys go to the controls of the page.
            guard model.page == .history else {
                if event.keyCode == 53 { model.showHistory(); return nil }
                return event
            }
            let text = window.firstResponder as? NSTextView
            if let text, !text.isFieldEditor { return event }  // the XML view
            let mods = event.modifierFlags.intersection([.command, .option, .control, .shift])
            // Cmd+A in the list selects all the visible entries. In the search field it selects the text.
            if mods == .command, event.charactersIgnoringModifiers?.lowercased() == "a" {
                guard text == nil else { return event }
                model.selectAll()
                return nil
            }
            guard mods.intersection([.command, .option, .control]).isEmpty else { return event }
            let shift = mods.contains(.shift)
            switch event.keyCode {
            case 125, 126:
                model.moveSelection(by: event.keyCode == 125 ? 1 : -1, extend: shift)
                // From the search field, the arrows move into the list, so that Cmd+A and Delete act on the entries.
                if text != nil { model.focusList() }
            case 36, 76:
                guard model.selected != nil else { return event }
                model.copySelected()
            case 51, 117:
                // In the search field, Delete edits the text.
                guard text == nil, model.canDeleteSelection else { return event }
                model.deleteSelected()
            case 123:
                guard text == nil else { return event }  // in the search field, the arrows move the cursor
                model.collapseCurrentGroup()
            case 124:
                guard text == nil else { return event }
                model.expandCurrentGroup()
            default: return event
            }
            return nil
        }
    }


    // MARK: - Detail

    @ViewBuilder
    private var detail: some View {
        if model.listSelection.count > 1 {
            MultiSelectionSummary(entries: model.selectedEntries)
        } else if let entry = model.selected {
            GeometryReader { geo in
                VStack(alignment: .leading, spacing: 10) {
                    ClipInfo(entry: entry)

                    if let note = HistoryStore.cleanNote(entry.note) {
                        NoteBand(note: note, search: model.search, maxHeight: geo.size.height * 0.4)
                            .id(entry.id)
                    }

                    VStack(alignment: .leading, spacing: 0) {
                        if !model.showXML, let summary = model.summary(for: entry) {
                            CodeTextView(text: XMLHighlighter.plain(summary))
                        } else {
                            if !model.showXML {
                                Text("Cannot make a summary of this entry. This is the XML.")
                                    .font(.callout)
                                    .foregroundStyle(.secondary)
                                    .padding(10)
                            }
                            CodeTextView(text: model.formattedXML(for: entry))
                        }
                    }
                    .contentPanel(cornerRadius: 14)
                }
                .padding(12)
            }
        } else {
            Text("Select an entry.")
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// The short time for a row (see ShortTime in FMClipCore).
    static func shortTime(_ iso: String) -> String {
        ShortTime.parse(iso).map { ShortTime.format($0) } ?? iso
    }

    /// The full date and time, for the detail pane and the tooltip of a row.
    static func displayTime(_ iso: String) -> String {
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        guard let date = parser.date(from: iso) else { return iso }
        return date.formatted(date: .abbreviated, time: .standard)
    }
}

private struct NamePrompt: View {
    @EnvironmentObject var model: AppModel
    let prompt: AppModel.Prompt
    @FocusState private var nameFocused: Bool

    private var fileField: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("FileMaker file").font(.callout).foregroundStyle(.secondary)
            HStack {
                TextField("None", text: $model.promptFile).onSubmit(model.finishPrompt)
                Menu {
                    ForEach(model.fileNames, id: \.self) { file in
                        Button(file) { model.promptFile = file }
                    }
                } label: { Image(systemName: "chevron.down") }
                .menuIndicator(.hidden).fixedSize().disabled(model.fileNames.isEmpty)
                .accessibilityLabel("FileMaker files in history")
            }
        }
    }

    /// Return makes a new line here, so the sheet has a second shortcut for Save.
    private var noteField: some View {
        let shape = RoundedRectangle(cornerRadius: 5, style: .continuous)
        return VStack(alignment: .leading, spacing: 4) {
            Text("Note").font(.callout).foregroundStyle(.secondary)
            TextEditor(text: $model.promptNote)
                .font(.system(size: 13))
                .scrollContentBackground(.hidden)
                .padding(.horizontal, 2).padding(.vertical, 5)
                .frame(height: 96)
                .background(Color(nsColor: .textBackgroundColor), in: shape)
                .overlay(shape.strokeBorder(.separator, lineWidth: 0.5))
                .accessibilityLabel("Note")
            Text("Return makes a new line. Command-Return saves.").font(.caption).foregroundStyle(.secondary)
        }
        .background {
            Button("Save", action: model.finishPrompt).keyboardShortcut(.return, modifiers: .command)
                .opacity(0).accessibilityHidden(true)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(prompt.title).font(.headline)
            Text(prompt.message).fixedSize(horizontal: false, vertical: true)
            if case .files = prompt {
                fileField
            } else {
                VStack(alignment: .leading, spacing: 4) {
                    if case .renameEntry = prompt { Text("Name").font(.callout).foregroundStyle(.secondary) }
                    TextField("Name", text: $model.promptText)
                        .focused($nameFocused)
                        .onSubmit(model.finishPrompt)
                }
                if case .renameEntry = prompt { fileField; noteField }
            }
            HStack {
                Spacer()
                Button("Cancel", role: .cancel) { model.prompt = nil }
                    .keyboardShortcut(.cancelAction)
                Button(prompt.button, action: model.finishPrompt)
                    .keyboardShortcut(.defaultAction)
            }
        }
        .padding(16)
        .frame(width: 360)
        .onAppear { nameFocused = true }
    }
}

/// The hit area on the divider between the list and the detail pane. Drag it to change the width of the list.
/// Double-click it to set the default width again. The pointer is the left-right resize cursor on it and during a drag.
struct ListResizeHandle: View {
    /// The width of the list on screen now.
    let width: CGFloat
    /// The largest width for this window.
    let maxWidth: CGFloat
    @Binding var dragWidth: CGFloat?
    @Binding var storedWidth: Double

    /// The list width when the drag started. The new width is this width plus the translation, so it does not drift.
    @State private var startWidth: CGFloat?
    /// True while the drag gesture is active. SwiftUI resets it also when the gesture is cancelled, without onEnded.
    @GestureState private var dragging = false
    @State private var hover = false
    @State private var cursorPushed = false

    static let hitWidth: CGFloat = 8

    var body: some View {
        Color.clear
            .frame(width: Self.hitWidth)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .onHover { hover = $0; updateCursor() }
            .onTapGesture(count: 2) {
                storedWidth = Double(ListWidth.minimum)
                endDrag()
            }
            .gesture(
                // Global coordinates: the handle moves with the drag, so local coordinates would make the width jitter.
                DragGesture(minimumDistance: 1, coordinateSpace: .global)
                    .updating($dragging) { _, state, _ in state = true }
                    .onChanged { value in
                        let start = startWidth ?? width
                        if startWidth == nil { startWidth = start; updateCursor() }
                        let live = ListWidth.dragged(from: start, by: value.translation.width, limit: maxWidth)
                        // The live width replaces the shown width only after the width changes horizontally.
                        if dragWidth != nil || live != start { dragWidth = live }
                    }
                    .onEnded { _ in
                        if let start = startWidth, let width = ListWidth.committed(from: start, to: dragWidth) {
                            storedWidth = Double(width)
                        }
                        endDrag()
                    }
            )
            .onChange(of: dragging) { active in
                // A cancelled drag resets `dragging` but does not call onEnded. onEnded runs in the same event, so
                // look on the next turn of the run loop: if the drag is still open, drop it without storing it.
                guard !active else { return }
                DispatchQueue.main.async { if startWidth != nil { endDrag() } }
            }
            .onDisappear {
                // For example the settings page during a drag: the live width must not stay on the history page.
                endDrag()
                if cursorPushed { NSCursor.pop(); cursorPushed = false }
            }
            .accessibilityHidden(true)
    }

    /// Ends a drag without storing it: the shown width is the stored width again.
    private func endDrag() {
        dragWidth = nil
        startWidth = nil
        updateCursor()
    }

    /// Show the resize cursor while the pointer is on the handle or a drag is active. The pointer can leave the thin
    /// handle during a fast drag, so the cursor stays until the drag ends.
    private func updateCursor() {
        let want = hover || startWidth != nil
        if want, !cursorPushed {
            NSCursor.resizeLeftRight.push()
            cursorPushed = true
        } else if !want, cursorPushed {
            NSCursor.pop()
            cursorPushed = false
        }
    }
}

/// One compact entry row: a small type badge, the name, and a short time on the right.
/// An entry under a group row has an indent and a thin vertical guide line, so you can see the group it is in.
struct EntryRow: View {
    @EnvironmentObject var model: AppModel
    @EnvironmentObject var feedback: ListDropFeedback
    let entry: HistoryEntry
    let number: Int?
    let selected: Bool
    var indented = true
    /// True for about one second after a copy of this entry: the row shows "Copied" in place of the time.
    var copied = false
    @State private var hover = false

    static let height: CGFloat = 26
    static let guideX: CGFloat = 17
    static let indent: CGFloat = 30

    var body: some View {
        if number == nil {
            label
        } else {
            label
                .onDrop(of: [.plainText, .text], delegate: ListRowDropDelegate(
                    model: model, feedback: feedback, row: .clip(entry.id), middle: (Self.height + 2) / 2))
                .overlay {
                    InsertionLine(edge: feedback.target?.row == .clip(entry.id) ? feedback.target?.edge : nil)
                        .padding(.leading, (indented ? Self.indent : 0) + 8)
                        .padding(.trailing, 8)
                        .allowsHitTesting(false)
                }
                .onDisappear { feedback.exit(.clip(entry.id)) }
        }
    }

    private var label: some View {
        HStack(spacing: 8) {
            TypeIcon(cls: entry.cls)
            if let number {
                Text(verbatim: String(number))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .accessibilityLabel("Clip \(number)")
            }
            Text(entry.displayTitle)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 6) {
                if entry.hasNote { NoteMark(matched: entry.matchesNote(model.search)) }
                if number != nil && entry.isPinned { PinMark() }
                if copied {
                    Label("Copied", systemImage: "checkmark.circle.fill")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.green)
                        .lineLimit(1)
                        .fixedSize()
                        .transition(.opacity)
                } else {
                    Text(ContentView.shortTime(entry.time))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
        }
        .padding(.horizontal, 8)
        .frame(height: Self.height)
        .background {
            // A reused row can see a selection change on insertion. Only animate its highlight.
            RowBackground(selected: selected, hover: hover, cornerRadius: 7)
                .animation(.easeOut(duration: 0.12), value: selected)
        }
        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .padding(.leading, indented ? Self.indent : 0)
        .padding(.vertical, 1)
        .background(alignment: .leading) {
            if indented {
                Rectangle()
                    .fill(Color.secondary.opacity(0.25))
                    .frame(width: 1)
                    .padding(.leading, Self.guideX)
            }
        }
        .onHover { hover = $0 }
        .accessibilityElement(children: .combine)
        .accessibilityValue("\(model.typeLabel(entry)), \(entry.displayTitle), File \(entry.fmFile ?? "Unknown"), Folder \(entry.folder ?? model.uncategorizedName), Captured \(ContentView.displayTime(entry.time))\(entry.isPinned ? ", pinned" : "")\(entry.hasNote ? ", has note" : "")")
        .animation(.easeOut(duration: 0.15), value: copied)
    }
}

/// A group row, like a Finder or Mail sidebar section: triangle, icon, semibold name and number of entries.
/// It is a folder, or the uncategorized group (folder == nil, label from the settings) for the entries in no folder.
/// A click on the row opens or closes the group. A click on a folder row also selects it for the File menu.
/// Right-click a folder row to rename, delete or move it. Drop an entry on a group row to move it to that folder, or to
/// no folder. Drag a folder row to change the order of the folders (see FolderDrag.swift).
struct GroupRow: View {
    @EnvironmentObject var model: AppModel
    let folder: String?
    let count: Int
    let expanded: Bool
    /// While a filter or a search is active, the group shows expanded and a click does not collapse it.
    let filtering: Bool
    var canToggle: Bool { !filtering }
    var disclosureHelp: String {
        if !canToggle { return "Clear the filter or search to collapse folders" }
        return expanded ? "Click to collapse" : "Click to expand"
    }
    /// The first row of the list has less space above it.
    let first: Bool
    var pinnedSection = false
    @State private var hover = false
    @EnvironmentObject var feedback: ListDropFeedback

    private var archived: Bool { folder.map(model.isFolderArchived) ?? false }

    private var folderIcon: String {
        if pinnedSection { return "pin.fill" }
        guard folder != nil else { return model.showArchived ? "archivebox" : "tray" }
        if archived { return expanded ? "archivebox.fill" : "archivebox" }
        return expanded ? "folder.fill" : "folder"
    }

    var body: some View {
        if pinnedSection {
            header
                .padding(.bottom, 2)
                .contentShape(Rectangle())
                .onTapGesture {
                    if canToggle { model.pinnedExpanded.toggle() }
                }
                .help(disclosureHelp)
        } else {
            folderRow
        }
    }

    private var isPinned: Bool { folder.map(model.pinnedFolders.contains) ?? false }

    private var header: some View {
        HStack(spacing: 6) {
            Image(systemName: "chevron.right")
                .font(.caption2.weight(.bold))
                .foregroundStyle(.tertiary)
                .rotationEffect(.degrees(expanded ? 90 : 0))
                .frame(width: 12)
                .opacity(canToggle ? 1 : 0)
            Image(systemName: folderIcon)
                .foregroundStyle(pinnedSection ? Color.accentColor : (folder == nil ? Color.secondary : Color.accentColor.opacity(0.85)))
                .frame(width: 18)
            Text(pinnedSection ? "Pinned" : folder ?? model.uncategorizedName)
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(folder == nil && !pinnedSection ? .secondary : .primary)
                .lineLimit(1)
            Spacer()
            if isPinned { PinMark() }
            Text("\(count)")
                .contentTransition(.numericText())
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .monospacedDigit()
                .padding(.horizontal, 6)
                .padding(.vertical, 1)
                .background(Capsule().fill(Color.primary.opacity(0.06)))
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(RowBackground(selected: !pinnedSection && (folder != nil ? model.selectedFolder == folder : model.selectedNoFolder),
                                  hover: hover, cornerRadius: 7))
        .contentShape(Rectangle())
        .onHover { hover = $0 }
        .accessibilityValue(isPinned ? "pinned" : "")
    }

    private var folderRow: some View {
        header.overlay {
            if let target = feedback.target, target.row == .header(folder) {
                if let edge = target.edge {
                    InsertionLine(edge: edge)
                        .padding(.leading, 26)
                        .padding(.trailing, 8)
                } else {
                    RoundedRectangle(cornerRadius: 7)
                        .strokeBorder(Color.accentColor, lineWidth: 2)
                        .allowsHitTesting(false)
                }
            }
        }
        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .modifier(FolderDragSource(folder: folder))
        .padding(.top, first ? 0 : 10)
        .padding(.bottom, 2)
        .contentShape(Rectangle())
        .onTapGesture {
            model.toggleGroup(folder)
            model.focusList()
        }
        .contextMenu {
            if let folder {
                Button(model.folderPinTitle(folder)) { model.toggleFolderPin(folder) }
                Button("Rename Folder…") { model.startRenameFolder(folder) }
                Button(archived ? "Unarchive Folder" : "Archive Folder") { model.setFolderArchived(folder, !archived) }
                Button(model.deleteFolderTitle) { model.requestDeleteFolder(folder) }
                Divider()
                Button("Move Folder Up") { model.moveFolder(folder, by: -1) }.disabled(!model.canMoveFolder(folder, by: -1))
                Button("Move Folder Down") { model.moveFolder(folder, by: 1) }.disabled(!model.canMoveFolder(folder, by: 1))
                Divider()
            }
            Button("New Folder…") { model.startNewFolder() }
        }
        .onDrop(of: [.fmFolder, .plainText, .text], delegate: ListRowDropDelegate(
            model: model, feedback: feedback, row: .header(folder), middle: (first ? 0 : 10) + 14))
        .onDisappear { feedback.exit(.header(folder)) }
        .help(disclosureHelp)
    }
}

/// The context menu of an entry row. Its own view, so that SwiftUI makes the items when the menu opens, and not for
/// each row at each update of the list: each item looks through the whole list for the entries it acts on.
struct EntryMenu: View {
    @EnvironmentObject var model: AppModel
    let entry: HistoryEntry

    var body: some View {
        let many = model.contextActsOnMany(entry.id)
        Button("Copy \(entry.cls.objectName)") { model.contextCopy(entry.id) }.disabled(many)
        Button("Copy Name") { model.contextCopyName(entry.id) }.disabled(many)
        Divider()
        Button(entry.isPinned ? "Unpin" : "Pin") {
            model.setPins(model.contextTargets(for: entry.id).map(\.id), pinned: !entry.isPinned)
        }
        Button("Edit Info…") { model.contextRename(entry.id) }.disabled(many)
        Menu("FileMaker File") {
            let recent = model.menuFiles(for: entry)
            if !recent.isEmpty {
                ForEach(recent, id: \.self) { file in
                    Button { model.contextFile(entry.id, name: file) } label: {
                        if file == entry.fmFile { Label(file, systemImage: "checkmark") }
                        else { Text(file) }
                    }
                }
                Divider()
            }
            Button("Other…") { model.otherFile(entry.id) }
            Button { model.contextFile(entry.id, name: nil) } label: {
                if entry.fmFile == nil { Label("None", systemImage: "checkmark") }
                else { Text("None") }
            }
        }
        MoveToFolderMenu(entry: entry)
        Button("Save As…") { model.contextSave(entry.id) }.disabled(many)
        Divider()
        Button(model.contextArchiveTitle(for: entry.id)) { model.contextArchive(entry.id) }
            .disabled(!model.contextCanArchive(entry.id))
        Button(model.contextDeleteTitle(for: entry.id)) { model.contextDelete(entry.id) }
    }
}

/// Move to Folder in the context menu of an entry. With no recent folder it is one item that opens the sheet. With
/// recent folders it is a short menu: the 5 recent folders, then "Other…" for the sheet.
struct MoveToFolderMenu: View {
    @EnvironmentObject var model: AppModel
    let entry: HistoryEntry

    /// The menu moves all the selected entries if this entry is in the selection (the Finder rule).
    var body: some View {
        let recent = model.recentMoveTargets
        if recent.isEmpty {
            Button("Move to Folder…") { model.contextStartMove(entry.id) }
        } else {
            let targets = model.contextTargets(for: entry.id)
            Menu("Move to Folder") {
                ForEach(recent, id: \.self) { folder in
                    Button(folder) { model.contextMove(entry.id, to: folder) }
                        .disabled(targets.allSatisfy { $0.folder == folder })
                }
                Divider()
                Button("Other…") { model.contextStartMove(entry.id) }
            }
        }
    }
}

/// The copy icon after the name in the detail pane: puts the name on the clipboard as plain text.
/// For about one second it shows a green check mark.
struct CopyNameButton: View {
    @EnvironmentObject var model: AppModel
    let entry: HistoryEntry

    var body: some View {
        let done = model.nameCopiedID == entry.id
        Button { model.copyName(entry) } label: {
            Image(systemName: done ? "checkmark.circle.fill" : "doc.on.doc")
                .foregroundStyle(done ? Color.green : Color.secondary)
                .frame(width: 16, height: 16)
                .contentShape(Rectangle())
        }
        .buttonStyle(.borderless)
        .help("Copy Name")
        .accessibilityLabel("Copy Name")
        .animation(.easeOut(duration: 0.15), value: done)
    }
}

/// The bar at the top of the list in the archive view, so that the archive view is not mistaken for the main list.
struct ArchiveBanner: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(spacing: 6) {
            Image(systemName: "archivebox.fill")
            Text("Archive").font(.callout.weight(.semibold))
            Spacer(minLength: 0)
            Button("Done") { model.showArchived = false }
                .controlSize(.small)
                .help("Show the active folders and entries")
        }
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
        .overlay(Divider().opacity(0.5), alignment: .bottom)
    }
}

/// A short note at the bottom of the window, for example "Moved to Uncategorized" after an unarchive.
struct NoticeView: View {
    let text: String
    let onShow: (() -> Void)?

    var body: some View {
        HStack {
            Label(text, systemImage: "tray.and.arrow.down")
            if let onShow { Button("Show", action: onShow).buttonStyle(.link) }
        }
        .font(.callout.weight(.medium))
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: Capsule())
        .overlay(Capsule().strokeBorder(.separator.opacity(0.6)))
        .shadow(color: .black.opacity(0.15), radius: 8, y: 2)
        .allowsHitTesting(onShow != nil)
        .accessibilityAddTraits(.updatesFrequently)
    }
}

/// The detail pane when more than one entry is selected: the number of entries and the counts by type.
struct MultiSelectionSummary: View {
    let entries: [HistoryEntry]

    var body: some View {
        VStack(spacing: 14) {
            Image(systemName: "square.stack.3d.up")
                .font(.system(size: 34, weight: .light))
                .foregroundStyle(.secondary)
            Text("\(entries.count) entries selected").font(.title3.weight(.semibold))
                .contentTransition(.numericText())
            HStack(spacing: 10) {
                ForEach(FMClass.allCases, id: \.self) { cls in
                    let n = entries.filter { $0.cls == cls }.count
                    if n > 0 {
                        HStack(spacing: 4) {
                            TypeBadge(cls: cls)
                            Text("\(n)").monospacedDigit().foregroundStyle(.secondary)
                        }
                    }
                }
            }
            Text("Delete: press Delete, or select File > Delete.\nMove: select File > Move to Folder… (Control-Command-M).")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .padding(24)
        .glassPanel(cornerRadius: 18)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

// MARK: - Keyboard focus of the list

/// An invisible view behind the list that takes the keyboard focus for the list. With it as the first responder:
/// - Edit > Select All (Cmd+A) sends selectAll: here, and selects all the visible entries.
/// - Edit > Delete sends delete: here, and deletes the selected entries.
/// - The search field does not have the focus, so Cmd+A and Delete act on the entries, not on the search text.
final class ListKeyView: NSView, NSMenuItemValidation {
    weak var model: AppModel?

    override var acceptsFirstResponder: Bool { true }

    /// Edit > Undo uses the undo manager of the window. `@Environment(\.undoManager)` can be nil when the window
    /// appears, and then Delete, Move and Archive had no Undo: give the model the undo manager of the window.
    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        if let undo = window?.undoManager { model?.undoManager = undo }
    }

    override func selectAll(_ sender: Any?) {
        model?.selectAll()
    }

    @objc func delete(_ sender: Any?) {
        model?.deleteSelected()
    }

    func validateMenuItem(_ menuItem: NSMenuItem) -> Bool {
        switch menuItem.action {
        case #selector(selectAll(_:)): return !(model?.visibleIDs.isEmpty ?? true)
        case #selector(delete(_:)): return model?.canDeleteSelection ?? false
        default: return true
        }
    }
}

struct ListKeyResponder: NSViewRepresentable {
    let model: AppModel

    func makeNSView(context: Context) -> ListKeyView {
        let view = ListKeyView()
        view.model = model
        model.listKeyView = view
        return view
    }

    func updateNSView(_ view: ListKeyView, context: Context) {
        view.model = model
        model.listKeyView = view
    }
}

/// A small note under the list when the app uses another history folder (`-HistoryFolder PATH`), so that a test or
/// demo history is not mistaken for the real one. It shows in each screenshot of the window.
struct HistoryOverrideNote: View {
    let folder: URL

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: "externaldrive.badge.questionmark")
            Text("History: \(Self.shortPath(folder))").lineLimit(1).truncationMode(.middle)
            Spacer(minLength: 0)
        }
        .font(.caption)
        .foregroundStyle(.secondary)
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(.bar)
        .overlay(Divider().opacity(0.5), alignment: .top)
        .help("This window uses the history folder \(folder.path) (launch argument -HistoryFolder).")
        .accessibilityElement(children: .combine)
    }

    /// The path with the home folder as `~`, for example `~/Desktop/demo/history`.
    static func shortPath(_ folder: URL, home: String = NSHomeDirectory()) -> String {
        let path = folder.standardizedFileURL.path
        let home = (home as NSString).standardizingPath
        if path == home { return "~" }
        if path.hasPrefix(home + "/") { return "~" + path.dropFirst(home.count) }
        return path
    }
}

private struct PinMark: View {
    var body: some View {
        Image(systemName: "pin.fill")
            .font(.system(size: 9))
            .foregroundStyle(.secondary)
            .accessibilityHidden(true)
    }
}
