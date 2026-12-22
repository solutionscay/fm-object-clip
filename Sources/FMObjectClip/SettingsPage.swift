import AppKit
import FMClipCore
import SwiftUI

/// The settings page of the main window (fm-object-clip > Settings…, Cmd+,). It replaces the list and the detail
/// pane until you click History in the toolbar, or press Escape.
/// Each change applies at once and goes to `settings.json` in the history folder. The CLI uses the same file.
struct SettingsPage: View {
    @EnvironmentObject var model: AppModel
    @State private var section: Section = .general

    enum Section: String, CaseIterable, Identifiable {
        case general = "General"
        case history = "History"
        case archive = "Archive"
        case backup = "Backup"

        var id: String { rawValue }

        var icon: String {
            switch self {
            case .general: return "gearshape"
            case .history: return "clock.arrow.circlepath"
            case .archive: return "archivebox"
            case .backup: return "externaldrive"
            }
        }
    }

    var body: some View {
        HStack(spacing: 0) {
            sidebar
                .safeAreaInset(edge: .bottom, spacing: 0) {
                    // The settings are in the history folder: show which one, as under the list.
                    if let folder = model.historyOverride { HistoryOverrideNote(folder: folder) }
                }
                .frame(width: ContentView.listWidth * 0.65)
                .frame(maxHeight: .infinity)
                .background(SidebarBackground())
            Divider().opacity(0.4)
            Form {
                switch section {
                case .general: GeneralSettings()
                case .history: HistorySettings()
                case .archive: ArchiveSettings()
                case .backup: BackupSettings()
                }
            }
            .formStyle(.grouped)
            .frame(minWidth: 420, maxWidth: .infinity, maxHeight: .infinity)
        }
        .toolbar {
            ToolbarItem(placement: .navigation) {
                Button(action: model.showHistory) { Label("History", systemImage: "chevron.left") }
                    .help("Back to the history (Escape)")
            }
        }
    }

    private var sidebar: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("Settings")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.bottom, 4)
            ForEach(Section.allCases) { s in
                // A button, not a tap gesture, so that VoiceOver and the keyboard can select the section too.
                Button { section = s } label: { SectionRow(section: s, selected: s == section) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(s.rawValue)
                    .accessibilityAddTraits(s == section ? .isSelected : [])
            }
            Spacer()
        }
        .padding(10)
    }
}

private struct SectionRow: View {
    let section: SettingsPage.Section
    let selected: Bool
    @State private var hover = false

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: section.icon)
                .foregroundStyle(Color.accentColor.opacity(0.85))
                .frame(width: 18)
            Text(section.rawValue)
            Spacer()
        }
        .padding(.horizontal, 8)
        .frame(height: 28)
        .background(RowBackground(selected: selected, hover: hover, cornerRadius: 7))
        .contentShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
        .onHover { hover = $0 }
    }
}

/// The note under a setting.
private struct Note: View {
    let text: String
    init(_ text: String) { self.text = text }

    var body: some View {
        // Leading: a grouped form puts a section footer at the trailing edge.
        Text(text)
            .font(.caption)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - General

private struct GeneralSettings: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        SwiftUI.Section {
            Picker("Appearance", selection: Binding(get: { model.settings.appearance }, set: { model.setAppearance($0) })) {
                Text("System").tag("system")
                Text("Light").tag("light")
                Text("Dark").tag("dark")
            }
            .pickerStyle(.segmented)
        } header: {
            Text("Appearance")
        }

        SwiftUI.Section {
            VStack(alignment: .leading, spacing: 4) {
                Toggle("Ask before delete", isOn: $model.asksBeforeDelete)
                Note("Delete of entries or of a folder asks first. \"Don’t ask again\" in the question turns this off. Edit > Undo (Cmd+Z) puts deleted items back.")
            }
        } header: {
            Text("Delete")
        }

        UpdateSettings()
    }
}

/// The version and the updates: the state, Check for Updates… and the automatic check.
private struct UpdateSettings: View {
    @EnvironmentObject var updater: AppUpdater

    var body: some View {
        SwiftUI.Section {
            LabeledContent("Version") {
                HStack(spacing: 8) {
                    Text(updater.version).textSelection(.enabled)
                    Button("Check for Updates…") { updater.checkForUpdates() }
                        .disabled(updater.off != nil || !updater.canCheck)
                }
            }
            if let version = updater.available {
                LabeledContent("Update") {
                    HStack(spacing: 8) {
                        Text("\(version) is ready to install")
                        Button("Install Update…") { updater.checkForUpdates() }
                    }
                }
            }
            if updater.off == nil {
                Toggle("Check for updates automatically", isOn: Binding(get: { updater.automaticallyChecks },
                                                                         set: { updater.automaticallyChecks = $0 }))
            }
        } header: {
            Text("Updates")
        } footer: {
            Note(footer)
        }
    }

    private var footer: String {
        if let off = updater.off { return "Updates are off. \(off)" }
        var text = "The app checks for a new version at launch and once a day. It installs an update only when you click Install Update, then it relaunches."
        if let date = updater.lastCheck {
            text += " Last check: \(date.formatted(date: .abbreviated, time: .shortened))."
        }
        return text
    }
}

// MARK: - History

private struct HistorySettings: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        SwiftUI.Section {
            VStack(alignment: .leading, spacing: 4) {
                TextField("Group name", text: Binding(get: { model.settings.uncategorizedName },
                                                      set: { model.setUncategorizedName($0) }),
                          prompt: Text(ClipSettings.defaultUncategorizedName))
                Note("The name of the group for the entries in no folder. A blank name gives \"\(ClipSettings.defaultUncategorizedName)\".")
            }
            VStack(alignment: .leading, spacing: 4) {
                LimitField()
                Note("When there are more uncategorized entries, the app deletes the oldest ones. Entries in folders, archived entries and pinned entries do not count, and the app never deletes them. Now: \(model.uncategorizedCount) uncategorized.")
            }
        } header: {
            Text("Uncategorized entries")
        }

        SwiftUI.Section {
            LabeledContent("Entries", value: "\(model.entries.count)")
            LabeledContent("Folders", value: "\(model.folders.count)")
            if let store = model.store {
                LabeledContent("Folder") {
                    HStack(spacing: 8) {
                        Text(HistoryOverrideNote.shortPath(store.folder))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .textSelection(.enabled)
                            .help(store.folder.path)
                        Button("Show in Finder") { NSWorkspace.shared.activateFileViewerSelecting([store.folder]) }
                    }
                }
            }
            if model.historyOverride != nil {
                Note("The app uses another history folder (launch argument -HistoryFolder).")
            }
        } header: {
            Text("History")
        }
    }
}

/// The limit of the uncategorized entries. The text is proposed only when the user commits it (Return, or the field
/// loses focus), so that typing "1000" over 500 never asks about "1". A limit that deletes entries asks first.
private struct LimitField: View {
    @EnvironmentObject var model: AppModel
    @State private var limitText = String(ClipSettings.defaultUncategorizedLimit)
    @FocusState private var limitFocused: Bool
    /// The limit that waits for the confirmation, and the number of entries that it deletes.
    @State private var pendingLimit: Int?
    @State private var pendingExcess = 0
    @State private var askLimit = false

    var body: some View {
        LabeledContent("Limit") {
            HStack(spacing: 4) {
                TextField("Limit", text: $limitText)
                    .labelsHidden()
                    .multilineTextAlignment(.trailing)
                    .frame(width: 90)
                    .focused($limitFocused)
                    .onSubmit { commitLimitText() }
                Stepper("Limit", onIncrement: { step(10) }, onDecrement: { step(-10) })
                    .labelsHidden()
                Text("entries")
            }
        }
        .onAppear { limitText = String(model.settings.uncategorizedLimit) }
        // Focus loss commits the text, as Return does.
        .onChange(of: limitFocused) { focused in if !focused { commitLimitText() } }
        // A change by the CLI (or a Cancel) puts the saved limit back in the field.
        .onChange(of: model.settings.uncategorizedLimit) { value in if pendingLimit == nil { limitText = String(value) } }
        .alert("Delete the \(pendingExcess) oldest uncategorized entries?", isPresented: $askLimit) {
            Button("Cancel", role: .cancel) { cancelLimit() }
            Button("OK", role: .destructive) { confirmLimit() }
        } message: {
            Text("The new limit is lower than the number of uncategorized entries now. Entries in folders, archived entries and pinned entries stay.")
        }
    }

    /// Return or focus loss: propose the typed limit. Text that is not a number puts the saved limit back.
    private func commitLimitText() {
        guard let value = ClipSettings.limit(fromText: limitText) else {
            limitText = String(pendingLimit ?? model.settings.uncategorizedLimit)
            return
        }
        limitText = String(value)
        proposeLimit(value)
    }

    /// A stepper click: one step from the value in the field, proposed at once.
    private func step(_ delta: Int) {
        let base = ClipSettings.limit(fromText: limitText) ?? model.settings.uncategorizedLimit
        let value = ClipSettings.clampLimit(base + delta)
        limitText = String(value)
        proposeLimit(value)
    }

    /// A committed value: save it, or ask first if it deletes entries.
    private func proposeLimit(_ value: Int) {
        guard pendingLimit == nil, value != model.settings.uncategorizedLimit else { return }
        let excess = model.excess(forLimit: value)
        if excess > 0 {
            pendingExcess = excess
            pendingLimit = value
            askLimit = true
        } else {
            model.setUncategorizedLimit(value)
        }
    }

    private func confirmLimit() {
        guard let limit = pendingLimit else { return }
        pendingLimit = nil
        model.setUncategorizedLimit(limit)
    }

    /// Cancel: the old value comes back.
    private func cancelLimit() {
        guard pendingLimit != nil else { return }
        pendingLimit = nil
        limitText = String(model.settings.uncategorizedLimit)
    }
}

// MARK: - Archive

private struct ArchiveSettings: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        SwiftUI.Section {
            LabeledContent("Archived folders", value: "\(model.archivedFolders.count)")
            LabeledContent("Archived entries", value: "\(model.archivedEntryCount)")
            Button("Show the Archive") {
                model.showArchived = true
                model.showHistory()
            }
        } header: {
            Text("Archive")
        } footer: {
            Note("""
                Archive a finished folder or an entry to take it out of the main list. Right-click it and select \
                Archive, or select File > Archive (Control‑Command‑A). An archived entry keeps its folder, its name and \
                its XML, and the limit never deletes it. To see the archived items, select View > Show Archived \
                (Shift‑Command‑A). To unarchive, right-click the item in the archive and select Unarchive. Unarchive \
                of one entry in an archived folder moves the entry to \(model.uncategorizedName); the folder stays \
                archived. A new copy of an archived object in FileMaker Pro puts it back in the main list.
                """)
        }
    }
}

// MARK: - Backup

private struct BackupSettings: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        SwiftUI.Section {
            LabeledContent("Back up") {
                Button("Back Up History…", action: model.backUpHistory).disabled(model.store == nil)
            }
            LabeledContent("Restore") {
                Button("Restore from Backup…", action: model.restoreFromBackup).disabled(model.store == nil)
            }
            if let store = model.store {
                LabeledContent("Safety backups") {
                    HStack(spacing: 8) {
                        Text(HistoryOverrideNote.shortPath(store.backupsFolder))
                            .lineLimit(1)
                            .truncationMode(.middle)
                            .help(store.backupsFolder.path)
                        Button("Show in Finder") {
                            let url = store.backupsFolder
                            if FileManager.default.fileExists(atPath: url.path) {
                                NSWorkspace.shared.activateFileViewerSelecting([url])
                            } else {
                                NSWorkspace.shared.activateFileViewerSelecting([url.deletingLastPathComponent()])
                            }
                        }
                    }
                }
            }
        } header: {
            Text("Backup")
        } footer: {
            Note("A backup file has all the entries, the folders, the archive and the settings. Before a Replace, the app saves the current history to the safety backups folder.")
        }
    }
}
