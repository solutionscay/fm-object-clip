import AppKit
import FMClipCore

// fmclip: read and manage the fm-object-clip history. Safe while the app runs: each change locks the
// history and reads the latest files first, and the app reloads when the files change.

let usage = """
fmclip: read and manage the fm-object-clip history of FileMaker objects.

Usage: fmclip [--history DIR] [--json] COMMAND [ARGS]

Write a FileMaker snippet:
  steps [--category C] [--search TEXT]   list step names, ids and block pairs
  skeleton CLASS or skeleton --class C  start a snippet (XMSC for scripts, XMSS for script steps)
  example-step NAME [--template]
                              newest clean history example or built-in template, XML to stdout
                              --template skips history. Source and template guidance go to stderr.
  validate FILE.xml --class C check the snippet before add (exit 1 for errors)
  add FILE.xml --class C      validate and save (see write commands below)

Read commands:
  list [--folder NAME | --no-folder] [--active | --archived] [--class C] [--search TEXT] [--limit N]
                              active entries in original folder order, once per clip; --archived selects the archive
                              last text column and JSON number: place in the full folder;
                              --search TEXT is the same as find-text
  find-name TEXT [--folder NAME | --no-folder] [--active | --archived] [--class C] [--limit N]
                              the entries whose shown name contains TEXT (the name, or the automatic
                              title if there is none; any case); output as list. The search in the
                              app looks in this name and in the note
  find-text TEXT [--folder NAME | --no-folder] [--active | --archived] [--class C] [--limit N]
                              the entries that contain TEXT in the name, the automatic title, the note or
                              the XML (any case); output as list
  show CLIP                   the data of one entry
  xml CLIP                    the stored XML bytes of the entry, to stdout
  folders                     pinned folders first, with counts and archive marks
  info                        the FileMaker objects on the clipboard now

Write commands:
  add FILE.xml --class C [--name NAME] [--fm-file NAME] [--note TEXT|-] [--folder NAME]
      [--order N] [--force]   add an entry from a file (same rules as a capture: the same class
                              and XML gives no new entry, it updates the name and the folder);
                              --note TEXT adds a note if the entry has none (- reads stdin);
                              --order N supplies a positive sort hint within the folder
                              --force skips validation and the XML2 first-row portal check
  restore CLIP [--force]      put the entry on the clipboard, with its class (then Cmd+V in FileMaker);
                              the same portal check as add, unless --force
  set-file CLIP [--] NAME     set the FileMaker file name without .fmp12 ("" clears it)
                              use -- before a name that starts with -
  note CLIP [--] TEXT         set the note of the entry, one or more lines ("" clears it);
                              use -- before a text that starts with -; only --json shows the note
  note CLIP -                 read the note from stdin
  note CLIP --clear           remove the note
  rename ID NAME              give the entry a name; NAME "" gives the automatic title again
  move ID FOLDER              move the entry to the folder (made if necessary)
  move ID --no-folder         take the entry out of its folder
  delete ID [ID ...]          delete the entries (all the IDs must exist, else nothing is deleted)
  pin CLIP [CLIP ...]         mark clips for the Pinned section (all must exist)
                              --json includes pinned on clips and folders
  unpin CLIP [CLIP ...]       remove clip pins without moving clips
  archive ID [ID ...]         archive the entries: the app hides them until View > Show Archived;
                              the limit does not count them (all the IDs must exist)
  unarchive ID [ID ...]       put the entries back in the main list; an entry in an archived folder
                              moves to the uncategorized group (the folder stays archived)
  folder new NAME             make a folder
  folder rename OLD NEW       rename a folder; its entries go with it
  folder delete NAME          delete a folder; its entries go to the uncategorized group
  folder move NAME POSITION   move a folder to a position in the list (1 is the first); its entries stay in it
  folder archive NAME         archive a folder with all its entries
  folder pin NAME             show the folder above unpinned folders
  folder unpin NAME           restore its place in the folder list
  folder unarchive NAME       put an archived folder back in the main list

Settings (settings.json in the history folder, shared with the app):
  settings                    show the settings
  settings set KEY VALUE      set one setting:
                                appearance           system, light or dark
                                uncategorized-name   the name of the group of entries in no folder
                                uncategorized-limit  \(ClipSettings.limitRange.lowerBound) to \(ClipSettings.limitRange.upperBound); a lower limit deletes the
                                                     oldest uncategorized entries at once

Backup:
  backup FILE [--force]       write the full history (entries, folders, settings) to one backup file;
                              --force overwrites an existing file
  import-backup FILE          add the entries of the backup that are not in the history (Merge)
  import-backup FILE --replace
                              replace the full history and the settings with the backup; the current
                              history is saved to the backups folder first

Other:
  watch                       add each FileMaker object on the clipboard to the history (Ctrl+C to stop)
  help, --help                this text

Options:
  CLIP            ID, --folder NAME NUMBER, or --no-folder NUMBER (1-based);
                  use --archived for a number in the archive view
  --history DIR   the history folder (default: \(HistoryStore.defaultFolder.path))
  --json          JSON output (snippet commands, an entry, a list of entries, a folder, a list of folders, or
                  the counts of a backup command)
  C               one of \(FMClass.allCases.map(\.rawValue).joined(separator: ", "))

Exit codes: 0 OK, 1 error, 2 bad usage, 3 not found. Errors go to stderr.
The app and the CLI can change the history at the same time. Nothing is lost.
"""

enum ExitCode: Int32 {
    case ok = 0, error = 1, usage = 2, notFound = 3
}

struct CLIError: Error {
    let code: ExitCode
    let message: String
}

func fail(_ code: ExitCode, _ message: String) -> CLIError {
    CLIError(code: code, message: message)
}

/// Stops add and restore for a layout clip with a portal child outside the first portal row (PortalCheck).
/// FileMaker pastes such a child as an object that the user cannot select. `--force` skips the check.
func refuseBadPortals(_ cls: FMClass, _ data: Data, _ args: Arguments) throws {
    guard !args.flags.contains("--force"), let message = PortalCheck.message(cls: cls, data: data) else { return }
    throw fail(.error, message + "\nTo go on anyway, add --force.")
}

// MARK: - Arguments

struct Arguments {
    var positional: [String] = []
    var values: [String: String] = [:]
    var flags: Set<String> = []

    static let valueOptions: Set<String> = ["--history", "--folder", "--class", "--search", "--limit", "--category", "--name", "--fm-file", "--note", "--order"]
    static let flagOptions: Set<String> = ["--json", "--no-folder", "--help", "-h", "--force", "--replace", "--active",
                                           "--archived", "--template", "--clear"]

    init(_ raw: [String]) throws {
        var i = 0
        while i < raw.count {
            let arg = raw[i]
            if arg == "--" {
                positional.append(contentsOf: raw.dropFirst(i + 1))
                break
            }
            if arg.hasPrefix("-") && arg.count > 1 && Double(arg) == nil {
                var key = arg
                var inline: String?
                if let eq = arg.firstIndex(of: "="), arg.hasPrefix("--") {
                    key = String(arg[..<eq])
                    inline = String(arg[arg.index(after: eq)...])
                }
                if key == "--clear", inline != nil {
                    // Not ignored as for the other flags: --clear=false must not delete a note.
                    throw fail(.usage, "--clear takes no value")
                } else if Self.flagOptions.contains(key) {
                    flags.insert(key)
                } else if Self.valueOptions.contains(key) {
                    if let inline {
                        values[key] = inline
                    } else {
                        guard i + 1 < raw.count else { throw fail(.usage, "\(key) needs a value") }
                        values[key] = raw[i + 1]
                        i += 1
                    }
                } else {
                    throw fail(.usage, "unknown option \(arg)")
                }
            } else {
                positional.append(arg)
            }
            i += 1
        }
    }

    var json: Bool { flags.contains("--json") }
}

// MARK: - Output

/// The JSON of an entry. These field names are stable (see the Command-Line Tool page of the wiki).
func entryJSON(_ e: HistoryEntry, _ store: HistoryStore, number: Int? = nil) -> [String: Any] {
    let url = store.fileURL(for: e)
    let size = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? Int) ?? 0
    var json: [String: Any] = [
        "id": e.id,
        "class": e.cls.rawValue,
        "type": e.cls.label,
        "title": e.displayTitle,
        "autoTitle": e.title,
        "name": e.name as Any? ?? NSNull(),
        "folder": e.folder as Any? ?? NSNull(),
        "order": e.sortHint as Any? ?? NSNull(),
        "time": e.time,
        "sha256": e.sha256,
        "source": e.source,
        "bytes": size,
        "file": url.path,
        "fmFile": e.fmFile as Any? ?? NSNull(),
        "note": e.note as Any? ?? NSNull(),
        "canonical": store.canonicalKey(for: e) as Any? ?? NSNull(),
        "archived": store.isArchived(e),
        "pinned": e.isPinned,
    ]
    if let number { json["number"] = number }
    return json
}

func folderJSON(_ name: String, _ store: HistoryStore) -> [String: Any] {
    ["name": name, "count": store.count(in: name), "archived": store.isFolderArchived(name),
     "pinned": store.pinnedFolders.contains(name)]
}

/// One line for a folder: the name, the number of entries, and "archived" for an archived folder.
func folderLine(_ name: String, _ store: HistoryStore) -> String {
    "\(name)\t\(store.count(in: name))" + (store.isFolderArchived(name) ? "\tarchived" : "")
}

func printJSON(_ value: Any, pretty: Bool = true) {
    var options: JSONSerialization.WritingOptions = [.sortedKeys, .withoutEscapingSlashes]
    if pretty { options.insert(.prettyPrinted) }
    let data = (try? JSONSerialization.data(withJSONObject: value, options: options)) ?? Data("null".utf8)
    FileHandle.standardOutput.write(data)
    FileHandle.standardOutput.write(Data("\n".utf8))
}

/// One line for each entry: tab-separated fields. Tabs and line breaks in a field become spaces, so that each entry
/// stays on one line.
func line(_ e: HistoryEntry, _ store: HistoryStore? = nil) -> String {
    var fields = [e.id, e.cls.rawValue, e.time, e.folder ?? "-", e.displayTitle].map(oneLine)
    if let store, store.isArchived(e) { fields.append("archived") }
    return fields.joined(separator: "\t")
}

func oneLine(_ s: String) -> String {
    s.components(separatedBy: CharacterSet(charactersIn: "\t\r\n")).joined(separator: " ")
}

// MARK: - Commands

/// The text of a note argument: `-` reads all of stdin, which must be UTF-8.
func noteText(_ value: String) throws -> String {
    guard value == "-" else { return value }
    guard let text = String(data: FileHandle.standardInput.readDataToEndOfFile(), encoding: .utf8) else {
        throw fail(.error, "the note on stdin is not UTF-8 text")
    }
    return text
}

func openStore(_ args: Arguments) throws -> HistoryStore {
    let folder = args.values["--history"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? HistoryStore.defaultFolder
    do { return try HistoryStore(folder: folder) } catch {
        throw fail(.error, "cannot open the history in \(folder.path): \(error.localizedDescription)")
    }
}

func parseClass(_ value: String?) throws -> FMClass? {
    guard let value else { return nil }
    guard let cls = FMClass(rawValue: value.uppercased()) else {
        throw fail(.usage, "unknown class \(value); use one of \(FMClass.allCases.map(\.rawValue).joined(separator: ", "))")
    }
    return cls
}

func need(_ args: Arguments, _ count: Int, _ form: String) throws {
    guard args.positional.count == count else { throw fail(.usage, "usage: fmclip \(form)") }
}

/// Use the expanded tree for both listing and lookup, including its folder order and archive rules.
func numberedEntries(_ store: HistoryStore, archived: Bool) -> [NumberedEntry] {
    HistoryTree.rows(entries: store.entries, folders: store.folders, expanded: Set(store.folders),
                     active: false, archivedFolders: Set(store.archivedFolders), showArchived: archived) { _ in true }
        .compactMap { row in
            if case .entry(let clip, _) = row.kind { return clip }
            return nil
        }
}

func folderScope(_ args: Arguments, store: HistoryStore) throws -> HistoryStore.FolderScope {
    if let name = args.values["--folder"] {
        guard !args.flags.contains("--no-folder") else { throw fail(.usage, "give --folder or --no-folder, not both") }
        guard let folder = store.existingFolder(name) else { throw fail(.notFound, "no folder with the name \(name)") }
        return .folder(folder)
    }
    return args.flags.contains("--no-folder") ? .none : .any
}

func resolveClip(_ store: HistoryStore, _ args: Arguments, selector: String? = nil) throws -> NumberedEntry {
    let value = selector ?? args.positional[1]
    let scope = try folderScope(args, store: store)
    if scope == .any {
        guard let entry = store.entry(id: value),
              let clip = numberedEntries(store, archived: store.isArchived(entry)).first(where: { $0.entry.id == value })
        else { throw fail(.notFound, "no entry with the id \(value)") }
        return clip
    }
    guard let number = FMPasteboard.parseOrder(value) else { throw fail(.usage, "clip number must be a positive integer") }
    let folder: String?
    if case .folder(let name) = scope { folder = name } else { folder = nil }
    let clips = numberedEntries(store, archived: args.flags.contains("--archived")).filter { $0.entry.folder == folder }
    guard let clip = clips.first(where: { $0.number == number }) else {
        throw fail(.notFound, "clip \(number) is out of range in \(folder ?? store.settings.displayName) (\(clips.count) clips)")
    }
    return clip
}

func run(_ args: Arguments, pasteboard: NSPasteboard? = nil) throws {
    let p = args.positional
    if args.flags.contains("--help") || args.flags.contains("-h") || p.first == "help" || p.isEmpty {
        print(usage)
        return
    }
    if p[0] != "add", args.values["--fm-file"] != nil { throw fail(.usage, "--fm-file is only valid with add") }
    if p[0] != "add", args.values["--note"] != nil { throw fail(.usage, "--note is only valid with add") }
    if p[0] != "note", args.flags.contains("--clear") { throw fail(.usage, "--clear is only valid with note") }
    if p[0] != "add", args.values["--order"] != nil { throw fail(.usage, "--order is only valid with add") }
    if args.flags.contains("--archived") && args.flags.contains("--active") { throw fail(.usage, "give --active or --archived, not both") }
    switch p[0] {
    case "steps":
        try need(args, 1, "steps [--category C] [--search TEXT]")
        var steps = StepCatalog.all
        if let category = args.values["--category"] {
            steps = steps.filter { $0.category.caseInsensitiveCompare(category) == .orderedSame }
        }
        if let text = args.values["--search"] {
            steps = steps.filter { $0.name.localizedCaseInsensitiveContains(text) }
        }
        if args.json {
            printJSON(steps.map { step -> [String: Any] in
                let block = step.blockPair.map { ["role": $0.role, "partners": $0.partners] as [String: Any] }
                return ["id": step.id, "name": step.name, "category": step.category, "selfClosing": step.selfClosing,
                        "blockPair": block as Any? ?? NSNull(), "fmMin": step.fmMin, "helpUrl": step.helpUrl as Any? ?? NSNull()]
            })
        } else {
            for step in steps {
                let block = step.blockPair.map { "\t\($0.role) → \($0.partners.joined(separator: ", "))" } ?? ""
                print("\(step.id)\t\(step.name)\t\(step.category)\(block)")
            }
        }

    case "skeleton":
        let option = args.values["--class"]
        try need(args, option == nil ? 2 : 1, "skeleton CLASS or skeleton --class C")
        guard let cls = try parseClass(option ?? p[1]) else { throw fail(.usage, "skeleton needs a class") }
        let xml = SnippetValidator.skeleton(cls)
        if args.json { printJSON(["class": cls.rawValue, "xml": xml]) } else { print(xml) }

    case "example-step":
        try need(args, 2, "example-step NAME [--template]")
        guard let step = StepCatalog.lookup(p[1]) else {
            throw fail(.notFound, "no step \"\(p[1])\", run steps")
        }
        let example = args.flags.contains("--template") ? nil : try step.example(in: openStore(args))
        let source = example?.source ?? StepCatalog.source
        let xml = example?.xml ?? step.template.xml
        let notes = example == nil ? step.template.notes : ""
        if args.json {
            printJSON(["source": source, "xml": xml, "notes": notes, "name": step.name])
        } else {
            print(xml)
            FileHandle.standardError.write(Data("source: \(source)\n".utf8))
            if !notes.isEmpty { FileHandle.standardError.write(Data("\(notes)\n".utf8)) }
        }

    case "validate":
        try need(args, 2, "validate FILE.xml --class C")
        guard let cls = try parseClass(args.values["--class"]) else { throw fail(.usage, "validate needs --class C") }
        guard let data = FileManager.default.contents(atPath: p[1]) else { throw fail(.notFound, "cannot read the file \(p[1])") }
        let findings = SnippetValidator.validate(data, cls: cls)
        let errors = findings.filter { $0.level == "error" }.count
        let warnings = findings.count - errors
        if args.json {
            let rows = try JSONSerialization.jsonObject(with: JSONEncoder().encode(findings))
            printJSON(["errors": errors, "warnings": warnings, "findings": rows])
        } else {
            for finding in findings { FileHandle.standardError.write(Data("\(finding.line)\n".utf8)) }
            print("\(count(errors, "error")), \(count(warnings, "warning"))")
        }
        if errors > 0 { exit(ExitCode.error.rawValue) }

    case "list", "find-name", "find-text":
        let filters = "[--folder NAME | --no-folder] [--active | --archived] [--class C]"
        let search: String?
        let searchIn: HistoryStore.SearchScope
        switch p[0] {
        case "list":
            try need(args, 1, "list \(filters) [--search TEXT] [--limit N]")
            search = args.values["--search"]
            searchIn = .fullText
        default:
            try need(args, 2, "\(p[0]) TEXT \(filters) [--limit N]")
            if args.values["--search"] != nil { throw fail(.usage, "\(p[0]) takes the text as its argument, not --search") }
            search = p[1]
            searchIn = p[0] == "find-name" ? .name : .fullText
        }
        let archived = args.flags.contains("--archived")
        var limit: Int?
        if let raw = args.values["--limit"] {
            guard let n = Int(raw), n >= 0 else { throw fail(.usage, "--limit needs a number of 0 or more") }
            limit = n
        }
        let store = try openStore(args)
        let scope = try folderScope(args, store: store)
        let matches = store.query(scope: scope, archive: archived ? .archived : .active,
                                  cls: try parseClass(args.values["--class"]), search: search, searchIn: searchIn)
        let ids = Set(matches.map(\.id))
        let result = numberedEntries(store, archived: archived).filter { ids.contains($0.entry.id) }.prefix(limit ?? Int.max)
        if args.json {
            printJSON(result.map { entryJSON($0.entry, store, number: $0.number) })
        } else {
            for clip in result { print(line(clip.entry, store) + "\t\(clip.number)") }
        }

    case "show":
        try need(args, 2, "show CLIP")
        let store = try openStore(args)
        let clip = try resolveClip(store, args)
        let e = clip.entry
        if args.json {
            printJSON(entryJSON(e, store, number: clip.number))
        } else {
            for (k, v) in entryJSON(e, store, number: clip.number).sorted(by: { $0.key < $1.key }) where !["fmFile", "note", "pinned"].contains(k) {
                print("\(k): \(v is NSNull ? "-" : "\(v)")")
            }
        }

    case "xml":
        try need(args, 2, "xml CLIP")
        let store = try openStore(args)
        let clip = try resolveClip(store, args)
        let e = clip.entry
        do { FileHandle.standardOutput.write(try store.data(for: e)) } catch {
            throw fail(.error, "cannot read \(store.fileURL(for: e).path): \(error.localizedDescription)")
        }

    case "folders":
        try need(args, 1, "folders")
        let store = try openStore(args)
        if args.json { printJSON(store.displayedFolders.map { folderJSON($0, store) }) } else {
            store.displayedFolders.forEach { print(folderLine($0, store)) }
        }

    case "info":
        try need(args, 1, "info")
        let objects = FMPasteboard.read()
        if args.json {
            printJSON(objects.map { o -> [String: Any] in
                ["class": o.cls.rawValue, "bytes": o.data.count, "name": o.name as Any? ?? NSNull(), "folder": o.folder as Any? ?? NSNull(),
                 "order": o.order as Any? ?? NSNull()]
            })
        } else {
            if objects.isEmpty { print("no FileMaker objects on the clipboard") }
            for o in objects {
                let order = o.order.map { "\torder: \($0)" } ?? ""
                print("\(o.cls.rawValue)\t\(o.data.count) bytes\(o.name.map { "\tname: \($0)" } ?? "")\(o.folder.map { "\tfolder: \($0)" } ?? "")\(order)")
            }
        }

    case "add":
        try need(args, 2, "add FILE.xml --class C [--name NAME] [--fm-file NAME] [--note TEXT|-] [--folder NAME] [--order N] [--force]")
        guard let cls = try parseClass(args.values["--class"]) else { throw fail(.usage, "add needs --class C") }
        let order = try args.values["--order"].map { text in
            guard let number = FMPasteboard.parseOrder(text) else { throw fail(.usage, "--order needs a positive integer") }
            return number
        }
        guard let data = FileManager.default.contents(atPath: p[1]) else { throw fail(.notFound, "cannot read the file \(p[1])") }
        guard !data.isEmpty else { throw fail(.error, "the file \(p[1]) is empty") }
        if !args.flags.contains("--force") {
            let findings = SnippetValidator.validate(data, cls: cls)
            for finding in findings { FileHandle.standardError.write(Data("\(finding.line)\n".utf8)) }
            if findings.contains(where: { $0.level == "error" }) { throw fail(.error, "To add it anyway, add --force.") }
        }
        try refuseBadPortals(cls, data, args)
        let store = try openStore(args)
        let e = try store.add(data, cls: cls, name: args.values["--name"], fmFile: args.values["--fm-file"],
                              note: try args.values["--note"].map(noteText), folder: args.values["--folder"],
                              order: order, source: "cli")
        if args.json { printJSON(entryJSON(e, store)) } else { print(line(e)) }

    case "restore":
        try need(args, 2, "restore CLIP [--force]")
        let store = try openStore(args)
        let clip = try resolveClip(store, args)
        let e = clip.entry
        try refuseBadPortals(e.cls, try store.data(for: e), args)
        guard try store.copy(e, to: pasteboard ?? .general) != nil else { throw fail(.error, "the clipboard refused the data") }
        if args.json { printJSON(entryJSON(e, store, number: clip.number)) } else { print("clipboard set: \(e.cls.rawValue), \(e.displayTitle)") }

    case "set-file":
        try need(args, 3, "set-file CLIP [--] NAME")
        let store = try openStore(args)
        let clip = try resolveClip(store, args)
        guard let e = try store.setFileName(ids: [clip.entry.id], name: p[2]) else {
            throw fail(.notFound, "no entry with the id \(clip.entry.id)")
        }
        if args.json { printJSON(entryJSON(e, store, number: clip.number)) } else { print(line(e)) }

    case "note":
        let clear = args.flags.contains("--clear")
        try need(args, clear ? 2 : 3, "note CLIP [--] TEXT | note CLIP - | note CLIP --clear")
        let store = try openStore(args)
        let clip = try resolveClip(store, args)
        guard let e = try store.updateInfo(id: clip.entry.id, note: clear ? "" : noteText(p[2])) else {
            throw fail(.notFound, "no entry with the id \(clip.entry.id)")
        }
        if args.json { printJSON(entryJSON(e, store, number: clip.number)) } else { print(line(e)) }

    case "rename":
        try need(args, 3, "rename ID NAME")
        let store = try openStore(args)
        guard let e = try store.rename(id: p[1], to: p[2]) else { throw fail(.notFound, "no entry with the id \(p[1])") }
        if args.json { printJSON(entryJSON(e, store)) } else { print(line(e)) }

    case "move":
        let noFolder = args.flags.contains("--no-folder")
        try need(args, noFolder ? 2 : 3, "move ID FOLDER | move ID --no-folder")
        let store = try openStore(args)
        guard let e = try store.move(id: p[1], to: noFolder ? nil : p[2]) else {
            throw fail(.notFound, "no entry with the id \(p[1])")
        }
        if args.json { printJSON(entryJSON(e, store)) } else { print(line(e)) }

    case "delete":
        guard p.count >= 2 else { throw fail(.usage, "usage: fmclip delete ID [ID ...]") }
        let store = try openStore(args)
        let ids = Array(p.dropFirst())
        let missing = ids.filter { store.entry(id: $0) == nil }
        guard missing.isEmpty else { throw fail(.notFound, "no entry with the id \(missing.joined(separator: ", ")); nothing deleted") }
        // The JSON is made before the delete, while the XML files (and their sizes) are still there.
        let before = ids.compactMap { store.entry(id: $0) }.map { entryJSON($0, store) }
        let gone = try store.delete(ids: ids)
        if args.json { printJSON(before) } else { gone.forEach { print("deleted\t\(line($0))") } }

    case "pin", "unpin":
        guard p.count >= 2 else { throw fail(.usage, "usage: fmclip \(p[0]) CLIP [CLIP ...]") }
        let store = try openStore(args)
        let ids: [String]
        if try folderScope(args, store: store) == .any {
            ids = Array(p.dropFirst())
        } else {
            ids = try p.dropFirst().map { try resolveClip(store, args, selector: $0).entry.id }
        }
        do { try store.setPinned(ids: ids, p[0] == "pin") }
        catch let missing as HistoryStore.MissingClip { throw fail(.notFound, missing.localizedDescription) }
        let result = ids.compactMap { store.entry(id: $0) }
        if args.json { printJSON(result.map { entryJSON($0, store) }) }
        else { result.forEach { print(line($0, store)) } }

    case "archive", "unarchive":
        guard p.count >= 2 else { throw fail(.usage, "usage: fmclip \(p[0]) ID [ID ...]") }
        let store = try openStore(args)
        let ids = Array(p.dropFirst())
        let missing = ids.filter { store.entry(id: $0) == nil }
        guard missing.isEmpty else { throw fail(.notFound, "no entry with the id \(missing.joined(separator: ", ")); nothing changed") }
        // An entry in an archived folder moves to the uncategorized group: say from which folder.
        var movedFrom: [String: String] = [:]
        if p[0] == "archive" {
            try store.setArchived(ids: ids, true)
        } else {
            for m in try store.unarchive(ids: ids).movedToUncategorized { movedFrom[m.entry.id] = m.from }
        }
        let result = ids.compactMap { store.entry(id: $0) }
        let label = store.settings.displayName
        if args.json {
            printJSON(result.map { e -> [String: Any] in
                var j = entryJSON(e, store)
                if let from = movedFrom[e.id] { j["movedFrom"] = from }
                return j
            })
        } else {
            for e in result {
                if let from = movedFrom[e.id] {
                    print(line(e, store) + "\tmoved to \(oneLine(label)) (the folder \(oneLine(from)) stays archived)")
                } else {
                    print(line(e, store))
                }
            }
        }

    case "folder":
        guard p.count >= 2 else { throw fail(.usage, "usage: fmclip folder new NAME | rename OLD NEW | delete NAME | move NAME POSITION | pin NAME | unpin NAME | archive NAME | unarchive NAME") }
        let store = try openStore(args)
        do {
            switch p[1] {
            case "new":
                try need(args, 3, "folder new NAME")
                let name = try store.makeFolder(p[2])
                if args.json { printJSON(folderJSON(name, store)) } else { print("\(name)\t\(store.count(in: name))") }
            case "rename":
                try need(args, 4, "folder rename OLD NEW")
                let name = try store.renameFolder(p[2], to: p[3])
                if args.json {
                    var j = folderJSON(name, store)
                    j["oldName"] = p[2]
                    printJSON(j)
                } else {
                    print("\(name)\t\(store.count(in: name))")
                }
            case "delete":
                try need(args, 3, "folder delete NAME")
                let existing = store.existingFolder(p[2]) ?? p[2]
                let moved = try store.deleteFolder(p[2])
                if args.json { printJSON(["name": existing, "movedEntries": moved]) } else {
                    print("deleted folder\t\(existing)\t\(count(moved, "entry", "entries")) to \(store.settings.displayName)")
                }
            case "move":
                try need(args, 4, "folder move NAME POSITION")
                guard let position = Int(p[3]), position >= 1 else { throw fail(.usage, "POSITION needs a number of 1 or more") }
                guard let current = store.existingFolder(p[2]) else { throw HistoryStore.FolderError.notFound(p[2]) }
                let target = store.displayedFolders[min(position, store.folders.count) - 1]
                guard store.pinnedFolders.contains(current) == store.pinnedFolders.contains(target),
                      let index = store.folders.firstIndex(of: target) else {
                    throw fail(.usage, "a folder can move only within its pin group")
                }
                try store.moveFolder(current, to: index)
                let order = store.displayedFolders
                if args.json { printJSON(order.map { folderJSON($0, store) }) } else {
                    order.forEach { print(folderLine($0, store)) }
                }
            case "pin", "unpin":
                try need(args, 3, "folder \(p[1]) NAME")
                let name = try store.setFolderPinned(p[2], p[1] == "pin")
                if args.json { printJSON(folderJSON(name, store)) } else { print(folderLine(name, store)) }
            case "archive", "unarchive":
                try need(args, 3, "folder \(p[1]) NAME")
                let name = try store.setFolderArchived(p[2], p[1] == "archive")
                if args.json { printJSON(folderJSON(name, store)) } else { print(folderLine(name, store)) }
            default:
                throw fail(.usage, "unknown folder command \(p[1]); use new, rename, delete, move, pin, unpin, archive or unarchive")
            }
        } catch let error as HistoryStore.FolderError {
            switch error {
            case .notFound: throw fail(.notFound, error.localizedDescription)
            case .emptyName: throw fail(.usage, error.localizedDescription)
            case .exists: throw fail(.error, error.localizedDescription)
            }
        }

    case "settings":
        try runSettings(args)

    case "backup":
        try need(args, 2, "backup FILE [--force]")
        let url = URL(fileURLWithPath: p[1])
        if FileManager.default.fileExists(atPath: url.path) && !args.flags.contains("--force") {
            throw fail(.error, "the file \(url.path) exists; use --force to overwrite it")
        }
        let store = try openStore(args)
        let backup = try store.writeBackup(to: url)
        if args.json {
            printJSON(["file": url.path, "entries": backup.items.count, "folders": backup.folders.count,
                       "settings": backup.settings != nil])
        } else {
            print("backup written\t\(url.path)\t\(count(backup.items.count, "entry", "entries"))\t\(count(backup.folders.count, "folder"))")
        }

    case "import-backup":
        try need(args, 2, "import-backup FILE [--replace]")
        guard FileManager.default.fileExists(atPath: p[1]) else { throw fail(.notFound, "cannot read the file \(p[1])") }
        let backup = try Backup.read(from: URL(fileURLWithPath: p[1]))
        let store = try openStore(args)
        if args.flags.contains("--replace") {
            let r = try store.replace(with: backup)
            if args.json {
                printJSON(["mode": "replace", "entries": r.entries, "folders": r.folders, "safetyBackup": r.safetyBackup.path])
            } else {
                print("history replaced\t\(count(r.entries, "entry", "entries"))\t\(count(r.folders, "folder"))\tsafety backup \(r.safetyBackup.path)")
            }
        } else {
            let r = try store.merge(backup)
            if args.json {
                printJSON(["mode": "merge", "added": r.added, "skippedDuplicates": r.skippedDuplicates,
                           "foldersAdded": r.foldersAdded])
            } else {
                print("merged\t\(r.added) added\t\(count(r.skippedDuplicates, "duplicate")) skipped\t\(count(r.foldersAdded, "folder")) added")
            }
        }

    case "watch":
        try need(args, 1, "watch")
        let store = try openStore(args)
        let json = args.json
        let watcher = ClipboardWatcher(onOther: { store.forgetRestore() }) { objects in
            for obj in objects {
                do {
                    let e = try store.add(obj.data, cls: obj.cls, name: obj.name, folder: obj.folder, order: obj.order)
                    if json { printJSON(entryJSON(e, store), pretty: false) } else { print(line(e)) }
                    // A copy from FileMaker Pro is kept as it is; restore needs --force for it.
                    if let message = PortalCheck.message(cls: obj.cls, data: obj.data) {
                        FileHandle.standardError.write(Data("warning: \(e.id): \(message)\n".utf8))
                    }
                } catch {
                    FileHandle.standardError.write(Data("error: \(error.localizedDescription)\n".utf8))
                }
            }
        }
        setvbuf(stdout, nil, _IOLBF, 0)
        if !json { print("watching the clipboard; history in \(store.folder.path); press Ctrl+C to stop") }
        watcher.start()
        RunLoop.main.run()

    default:
        throw fail(.usage, "unknown command \(p[0]); run fmclip help")
    }
}

/// `settings` and `settings set KEY VALUE`.
func runSettings(_ args: Arguments) throws {
    let p = args.positional
    if p.count == 1 {
        printSettings(try openStore(args).settings, json: args.json)
        return
    }
    guard p.count == 4, p[1] == "set" else { throw fail(.usage, "usage: fmclip settings [set KEY VALUE]") }
    var check = ClipSettings()
    do { try check.set(p[2], to: p[3]) } catch { throw fail(.usage, error.localizedDescription) }  // before the store opens
    let store = try openStore(args)
    let gone = try store.updateSettings { try? $0.set(p[2], to: p[3]) }
    let settings = store.settings
    if args.json {
        var j = settingsJSON(settings)
        j["deletedEntries"] = gone.count
        printJSON(j)
    } else {
        print("\(p[2])\t\(settings.value(of: p[2]) ?? "")")
        if !gone.isEmpty { print("deleted \(count(gone.count, "oldest uncategorized entry", "oldest uncategorized entries"))") }
    }
}

func settingsJSON(_ s: ClipSettings) -> [String: Any] {
    ["appearance": s.appearance, "uncategorizedName": s.displayName, "uncategorizedLimit": s.uncategorizedLimit]
}

/// "1 entry", "2 entries": a number and a noun, in the style of the count helper of the titles (Titles.count).
func count(_ n: Int, _ noun: String, _ plural: String? = nil) -> String {
    "\(n) \(n == 1 ? noun : plural ?? noun + "s")"
}

func printSettings(_ s: ClipSettings, json: Bool) {
    if json { printJSON(settingsJSON(s)) } else {
        for key in ClipSettings.keys { print("\(key)\t\(s.value(of: key) ?? "")") }
    }
}

if (CommandLine.arguments[0] as NSString).lastPathComponent == "fm-object-clip-cli" {
    let warning = "fm-object-clip-cli is now fmclip; the old name will be removed in a later release.\n"
    // A closed stderr or a missing pipe reader must not prevent command dispatch.
    var ignore = sigaction()
    ignore.__sigaction_u.__sa_handler = SIG_IGN
    var previous = sigaction()
    if sigaction(SIGPIPE, &ignore, &previous) == 0 {
        defer { sigaction(SIGPIPE, &previous, nil) }
        _ = warning.withCString { Darwin.write(STDERR_FILENO, $0, warning.utf8.count) }
    }
}

do {
    try run(try Arguments(Array(CommandLine.arguments.dropFirst())))
    exit(ExitCode.ok.rawValue)
} catch let error as CLIError {
    FileHandle.standardError.write(Data("error: \(error.message)\n".utf8))
    exit(error.code.rawValue)
} catch {
    FileHandle.standardError.write(Data("error: \(error.localizedDescription)\n".utf8))
    exit(ExitCode.error.rawValue)
}
