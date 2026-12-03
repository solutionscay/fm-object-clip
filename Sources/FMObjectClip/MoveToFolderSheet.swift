import AppKit
import FMClipCore
import SwiftUI

/// File > Move to Folder… (Control-Command-M), as in Mail: a sheet with a search field (it has the focus), the
/// folders (the recent folders first), the uncategorized group and "New Folder…". Up and Down select a folder,
/// Return moves the entries, Escape cancels. A double-click on a folder moves the entries too.
struct MoveToFolderSheet: View {
    @EnvironmentObject var model: AppModel
    let request: MoveRequest
    @State private var query = ""
    @State private var selection: MoveTarget?
    @State private var keyMonitor: Any?
    @FocusState private var searchFocused: Bool

    private var items: (recent: [MoveTarget], others: [MoveTarget]) { model.moveSheetItems(query: query) }
    private var order: [MoveTarget] { items.recent + items.others }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(request.heading)
                .font(.headline)
                .lineLimit(1)
                .truncationMode(.middle)
            TextField("Search Folders", text: $query, prompt: Text("Search Folders"))
                .textFieldStyle(.roundedBorder)
                .focused($searchFocused)
                // Return in the field: the field takes the key, so it does not reach the Move button.
                .onSubmit(move)
            ScrollViewReader { proxy in
                List(selection: $selection) {
                    if !items.recent.isEmpty {
                        Section("Recent") { ForEach(items.recent) { row($0) } }
                    }
                    if !items.others.isEmpty {
                        Section(items.recent.isEmpty ? "Folders" : "Other Folders") { ForEach(items.others) { row($0) } }
                    }
                }
                .listStyle(.inset(alternatesRowBackgrounds: false))
                .overlay {
                    if order.isEmpty {
                        Text(query.isEmpty ? "No other folders." : "No folder matches “\(query)”.")
                            .foregroundStyle(.secondary)
                    }
                }
                .onChange(of: selection) { if let id = $0?.id { proxy.scrollTo(id) } }
            }
            .frame(minHeight: 220)
            HStack {
                Button("New Folder…") { model.moveToNewFolder(name: query.trimmingCharacters(in: .whitespaces)) }
                    .help("Make a folder and move the entries to it")
                Spacer()
                Button("Cancel", role: .cancel) { model.moveRequest = nil }
                    .keyboardShortcut(.cancelAction)
                Button("Move", action: move)
                    .keyboardShortcut(.defaultAction)
                    .disabled(selection == nil)
            }
        }
        .padding(16)
        .frame(width: 360, height: 420)
        .onAppear {
            selection = order.first
            searchFocused = true
            installKeyMonitor()
        }
        .onDisappear {
            removeKeyMonitor()
            // Give the keyboard focus back to the list, so that Cmd+A and Delete act on the entries again.
            DispatchQueue.main.async { model.focusList() }
        }
        // A new search selects the first match, so that Return moves to it.
        .onChange(of: query) { _ in
            if selection == nil || !order.contains(selection!) { selection = order.first }
        }
    }

    private func move() {
        if let selection { model.finishMove(to: selection) }
    }

    private func row(_ target: MoveTarget) -> some View {
        let name = target.folder ?? model.uncategorizedName
        let icon = target.folder == nil ? "tray" : (model.isFolderArchived(name) ? "archivebox" : "folder")
        return Label(name, systemImage: icon)
            .lineLimit(1)
            .tag(target)
            .id(target.id)
            .contentShape(Rectangle())
            .onTapGesture(count: 2) { model.finishMove(to: target) }
            .simultaneousGesture(TapGesture().onEnded { selection = target })
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { model.finishMove(to: target) }
    }

    /// Up and Down move the selection while the search field has the focus (macOS 13 has no onKeyPress).
    private func installKeyMonitor() {
        guard keyMonitor == nil else { return }
        keyMonitor = NSEvent.addLocalMonitorForEvents(matching: .keyDown) { event in
            guard event.window?.sheetParent != nil, event.keyCode == 125 || event.keyCode == 126,
                  event.modifierFlags.intersection([.command, .option, .control]).isEmpty else { return event }
            let list = order
            guard !list.isEmpty else { return nil }
            let i = selection.flatMap(list.firstIndex(of:)) ?? -1
            let next = event.keyCode == 125 ? min(i + 1, list.count - 1) : max(i - 1, 0)
            selection = list[next]
            return nil
        }
    }

    private func removeKeyMonitor() {
        if let keyMonitor { NSEvent.removeMonitor(keyMonitor) }
        keyMonitor = nil
    }
}
