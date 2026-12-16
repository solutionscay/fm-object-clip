import AppKit
import FMClipCore
import SwiftUI

@main
struct FMObjectClipApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var model = AppModel()
    @StateObject private var updater = AppUpdater()

    var body: some Scene {
        Window("fm-object-clip", id: "main") {
            ContentView()
                .environmentObject(model)
                .environmentObject(updater)
                .frame(minWidth: 760, minHeight: 440)
        }
        .commands { ClipCommands(model: model, updater: updater) }
    }
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    /// Opens the main window. ContentView sets it when the window appears the first time.
    static var openMainWindow: (() -> Void)?

    func applicationWillFinishLaunching(_ notification: Notification) {
        // With `swift run` the app has no bundle: make it a normal app with a Dock icon. Do this before the launch
        // ends, so that SwiftUI installs its menu bar. FMObjectClip.app has a bundle and does not need it.
        if Bundle.main.bundleURL.pathExtension != "app" {
            NSApp.setActivationPolicy(.regular)
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.activate(ignoringOtherApps: true)
    }

    /// The app continues to watch the clipboard when you close the window. Click the Dock icon, or use the Window menu,
    /// to open the window again. Press Cmd+Q to quit.
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        false
    }

    /// A click on the Dock icon opens the window again.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        if !flag { Self.openMainWindow?() }
        return true
    }
}

/// The menu bar: the app menu (About, Check for Updates…, Settings…), File, Edit (standard), View (filter by type), Window (standard) and Help.
struct ClipCommands: Commands {
    @ObservedObject var model: AppModel
    @ObservedObject var updater: AppUpdater
    @Environment(\.openWindow) private var openWindow

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("About fm-object-clip") { model.showAbout() }
            Button("Check for Updates…") { updater.checkForUpdates() }
                .disabled(!updater.canCheck)
        }
        // Settings is a page of the main window, not a separate window.
        CommandGroup(replacing: .appSettings) {
            Button("Settings…") {
                openWindow(id: "main")
                model.showSettings()
            }
            .keyboardShortcut(",")
        }
        CommandGroup(replacing: .newItem) {
            Button("Copy Entry", action: model.copySelected)
                .keyboardShortcut("c")
                .disabled(model.selected == nil)
        }
        CommandGroup(replacing: .saveItem) {
            Button("Rename…", action: model.startRename)
                .keyboardShortcut("r")
                .disabled(model.selected == nil)
            Button("Move to Folder…", action: model.startMoveSelected)
                .keyboardShortcut("m", modifiers: [.command, .control])
                .disabled(model.selectedEntries.isEmpty)
            Button("Save As…", action: model.saveSelected)
                .keyboardShortcut("s", modifiers: [.command, .shift])
                .disabled(model.selected == nil)
            Button(model.archiveMenuTitle, action: model.archiveSelected)
                .keyboardShortcut("a", modifiers: [.command, .control])
                .disabled(!model.canArchiveSelection)
            Button(model.deleteMenuTitle, action: model.deleteSelected)
                .keyboardShortcut(.delete, modifiers: .command)
                .disabled(!model.canDeleteSelection)
            Divider()
            Button("New Folder…") { model.startNewFolder() }
                .keyboardShortcut("n", modifiers: [.command, .shift])
            Button("Rename Folder…") { if let f = model.selectedFolder { model.startRenameFolder(f) } }
                .disabled(model.selectedFolder == nil)
            Button(model.selectedFolder.map(model.isFolderArchived) == true ? "Unarchive Folder" : "Archive Folder") {
                if let f = model.selectedFolder { model.setFolderArchived(f, !model.isFolderArchived(f)) }
            }
            .disabled(model.selectedFolder == nil)
            Button(model.deleteFolderTitle) { if let f = model.selectedFolder { model.requestDeleteFolder(f) } }
                .disabled(model.selectedFolder == nil)
            Button("Move Folder Up") { model.moveSelectedFolder(by: -1) }
                .disabled(!model.canMoveSelectedFolder(by: -1))
            Button("Move Folder Down") { model.moveSelectedFolder(by: 1) }
                .disabled(!model.canMoveSelectedFolder(by: 1))
            Divider()
            BackupMenuItems(model: model)
            Divider()
            Button("Close Window") { NSApp.keyWindow?.performClose(nil) }
                .keyboardShortcut("w")
        }
        CommandGroup(before: .toolbar) {
            filterItem("All Types", nil, "1")
            filterItem(FMClass.XMSS.label, .XMSS, "2")
            filterItem(FMClass.XMTB.label, .XMTB, "3")
            filterItem(FMClass.XMFD.label, .XMFD, "4")
            filterItem(FMClass.XML2.label, .XML2, "5")
            filterItem(FMClass.XMSC.label, .XMSC, "6")
            Divider()
            Toggle("Show XML", isOn: $model.showXML)
                .keyboardShortcut("x", modifiers: [.command, .option])
            Toggle("Show Archived", isOn: $model.showArchived)
                .keyboardShortcut("a", modifiers: [.command, .shift])
            Divider()
        }
        CommandGroup(before: .windowArrangement) {
            Button("History Window") { openWindow(id: "main") }
                .keyboardShortcut("0")
            Divider()
        }
        CommandGroup(replacing: .help) {
            Button("fm-object-clip Help") { model.openHelp() }
        }
    }

    private func filterItem(_ title: String, _ cls: FMClass?, _ key: KeyEquivalent) -> some View {
        Toggle(title, isOn: Binding(get: { model.filter == cls }, set: { if $0 { model.filter = cls } }))
            .keyboardShortcut(key)
    }
}
