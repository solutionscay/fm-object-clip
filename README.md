# fm-object-clip

fm-object-clip is a clipboard history for FileMaker Pro objects on macOS.

When you copy scripts, script steps, tables, fields or layout objects in FileMaker Pro, the app keeps a copy. You can give the copies names and sort them into folders. Later, you select a copy in the app, the app puts it on the clipboard again, and you paste it in FileMaker Pro with Cmd+V.

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="docs/screenshots/01-main-window-dark.png">
  <img src="docs/screenshots/01-main-window-light.png" width="860" alt="The fm-object-clip window. On the left, the Pinned section shows two pinned clips. Below it, the pinned folder Inventory and the open folders Invoicing and Customers list the captured objects, each with a colored type icon and a date. On the right, the selected script, Inventory - Adjust Stock, shows its steps. The bar above the steps shows the type, FileMaker file, folder and captured time. A card next to the row under the pointer shows the same details for that clip.">
</picture>

*This screenshot is from an earlier version. Version 1.2.13 and later do not have the card that shows next to the row under the pointer.*

fm-object-clip keeps only FileMaker objects. It never keeps plain text, and no setting changes this.

## Requirements

- macOS 13 or later. On macOS 26 and later, the window uses Liquid Glass.
- FileMaker Pro for macOS, to copy and paste the objects.
- To build the app: Xcode 15 or later, or the Xcode Command Line Tools.

## Install

### Download the app

1. Go to the [latest release](https://github.com/solutionscay/fm-object-clip/releases/latest) and download `FMObjectClip-<version>.zip`. The app is signed with a Developer ID and notarized by Apple.
2. Unzip the file.
3. Drag `FMObjectClip.app` to your `Applications` folder.
4. Open the app.

Later updates install from inside the app. Select **fm-object-clip > Check for Updates…**.

### Build from the source code

1. Install Xcode or the Xcode Command Line Tools (`xcode-select --install`).
2. Get the source code and build the app:

   ```bash
   git clone https://github.com/solutionscay/fm-object-clip.git
   cd fm-object-clip
   scripts/make-app.sh
   ```

3. Copy `build/FMObjectClip.app` to your `Applications` folder.
4. Open the app. If macOS refuses to open it the first time, right-click the app and select **Open**. See [FAQ and troubleshooting](https://github.com/solutionscay/fm-object-clip/wiki/FAQ-and-Troubleshooting#macos-does-not-open-the-app).

## Quick start

1. Keep the app open. In FileMaker Pro, copy scripts, script steps, tables, fields or layout objects (Cmd+C).
2. The copy shows in the app. Double-click it to put it on the clipboard again.
3. In FileMaker Pro, press Cmd+V.
4. Drag entries onto a folder or Uncategorized to move them. Drop above or below another entry to set their order. A drag includes all selected entries when it starts on a selected row. The default limit is 500 active, unpinned entries in no folder. The app deletes the oldest of those entries when there are more.

For whole scripts (`XMSC`), copy and paste in the Script Workspace script list. For script steps (`XMSS`), use the step editor.
In the sidebar, each type has its own icon. The top bar shows the type name: **Script** (**Scripts** for more than one) or **Script Steps**. Choose **View > Scripts** (Cmd+2) to show both.

## Pins

Choose **Pin** on a clip or **Pin Folder** on a folder. You can also use **File** > **Pin** (Shift-Cmd-P) or the pin button next to Copy Name. Use the same command again to unpin. Undo works for either change.

A pinned clip keeps its folder and number. The **Pinned** section shows it again in name order. Both rows select the same clip. **Delete** removes the clip from history. **Unpin** removes the shortcut and reapplies the Uncategorized limit. Undo restores any clips trimmed by that change. Search and type filters also apply to Pinned. The archive keeps the marks and hides the section.

Pinned folders appear first. Drag folders within each group. Unpinning a folder returns it to its place in the saved order. Pinned clips in Uncategorized are exempt from the limit.

```sh
fmclip pin ID1 ID2
fmclip unpin ID1
fmclip pin --folder Inventory 2
fmclip unpin --no-folder 1
fmclip folder pin Inventory
fmclip folder unpin Inventory
```

All clip selectors must exist for the command to change anything. Use `--archived` for archive numbers. The `--json` output includes a boolean `pinned` for clips and folders. `fmclip folders` shows pinned folders first. `fmclip list` keeps its order and numbers.

FMObjectClip 1.2.9 and older drop clip pins the first time they save the history. Folder pins are kept. Update every Mac that shares a history.

## Notes

Add a note to a clip, for example how to paste it or what it needs. Choose **Edit Info…** and write in **Note**. The note shows above the code. Clips with a note have a note icon in the sidebar. The search in the app also finds text in notes.

```sh
fmclip note ID "Paste after the layout is on Stock Movements."
fmclip note ID - < note.txt
fmclip note ID --clear
fmclip add steps.xml --class XMSS --note "Needs the Log table."
```

Only the `--json` output shows `note` (null if there is no note). Backups include notes. When you merge a backup, a clip that you already have gets the note from the backup only if it has no note.

FMObjectClip 1.2.10 and older drop clip notes on their first write. Update every Mac that shares a history.

## Documentation

Use **Edit Info…** to set a clip name and FileMaker file. Clear Name to restore the automatic title. Clear FileMaker file to show *Unknown*. Use **FileMaker File** in the context menu to update several clips together.

```sh
fmclip add steps.xml --class XMSS --fm-file "Northwind Inventory"
fmclip set-file ID "Northwind Inventory"
fmclip set-file ID -- "-Inventory"
fmclip set-file --folder Inventory 1 "Northwind Inventory"
fmclip set-file --no-folder 2 ""
```

Use an entry ID or a folder number as for `show`. Add `--archived` for an archived number. Names omit the .fmp12 extension. Adding the same XML again fills only a missing file name. With `--json`, `list`, `show`, `find-name` and `find-text` return `fmFile` (null if unknown). The `file` field remains the XML path.

For command-line help, run `/Applications/FMObjectClip.app/Contents/MacOS/fmclip --help`.

The old name `fm-object-clip-cli` remains available as an alias for existing scripts. It prints a warning to stderr and will be removed in a later release.

The full guide is in the [wiki](https://github.com/solutionscay/fm-object-clip/wiki):

- [Usage guide](https://github.com/solutionscay/fm-object-clip/wiki/Usage-Guide) · [Folders](https://github.com/solutionscay/fm-object-clip/wiki/Folders) · [Find and Show XML](https://github.com/solutionscay/fm-object-clip/wiki/Find-and-Show-XML)
- [Settings](https://github.com/solutionscay/fm-object-clip/wiki/Settings) · [Backup and restore](https://github.com/solutionscay/fm-object-clip/wiki/Backup-and-Restore) · [Menus and shortcuts](https://github.com/solutionscay/fm-object-clip/wiki/Menus-and-Shortcuts)
- [Command-line tool](https://github.com/solutionscay/fm-object-clip/wiki/Command-Line-Tool) · [History files](https://github.com/solutionscay/fm-object-clip/wiki/History-Files) · [Clipboard format for tool authors](https://github.com/solutionscay/fm-object-clip/wiki/Clipboard-Format)
- [FAQ and troubleshooting](https://github.com/solutionscay/fm-object-clip/wiki/FAQ-and-Troubleshooting), with the limits of the app

To build, test or change the code, see [docs/DEVELOPMENT.md](docs/DEVELOPMENT.md).

## License

fm-object-clip is open source under the [MIT License](LICENSE). Copyright (c) 2026 Solutions Cay LLC.
