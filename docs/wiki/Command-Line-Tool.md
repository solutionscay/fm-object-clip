`fm-object-clip-cli` reads and changes the same history as the app. You can also use it to write and validate FileMaker snippets. This page covers FMObjectClip 1.2.6.

## Run the tool

The tool is inside the app. If you installed the app in `/Applications`, run these commands in Terminal. They work even when the tool is outside your `PATH`.

```bash
CLI=/Applications/FMObjectClip.app/Contents/MacOS/fm-object-clip-cli
"$CLI" --help
"$CLI" list --limit 5
```

Set `CLI` again in each new terminal session. If you installed the app elsewhere, change the path. If you built it from source, the build script also puts the tool in `build/bin/fm-object-clip-cli` (see [Install](https://github.com/solutionscay/fm-object-clip/wiki/Install)).

## Write a FileMaker snippet

Use the same class for `skeleton`, `validate` and `add`. The class tells FileMaker what you want to paste.

| Class | JSON `type` | Contents |
|---|---|---|
| `XMSC` | `Scripts` | Whole scripts or script groups |
| `XMSS` | `Script Steps` | Steps to paste into a script |
| `XMTB` | `Tables` | Tables |
| `XMFD` | `Fields` | Fields |
| `XML2` | `Layout` | Layout objects |

To save a single Beep step, run the following commands in a folder where you can create `beep.xml`. The `>` operator overwrites an existing file.

```bash
"$CLI" steps --search Beep
"$CLI" example-step Beep --template > beep.xml
"$CLI" validate beep.xml --class XMSS &&
  "$CLI" add beep.xml --class XMSS --name "Beep step" --folder "Examples"
```

For a whole script, start with a script skeleton. Edit `script.xml` before validation if you want to change the script name or steps.

```bash
"$CLI" skeleton XMSC > script.xml
"$CLI" validate script.xml --class XMSC &&
  "$CLI" add script.xml --class XMSC --name "Example script" --folder "Examples"
```

`validate` checks the file without saving it. In these examples, `&&` runs `add` only if validation succeeds. `add` saves the entry in history. Use `restore` to put it on the clipboard.

## Safe while the app runs

The app and the tool can change the history at the same time. Each change locks the history (the file `.lock` in the history folder), reads the latest `index.json` and `folders.json`, and writes the files atomically. The app sees each change on disk and shows it at once.

## Select an entry

`show`, `xml` and `restore` take `CLIP`. `CLIP` is one of these:

- `ID`: the id of the entry, from `list`. The id of an entry does not change.
- `--folder NAME N`: clip `N` in the folder `NAME`. Clip 1 is the first entry of the folder.
- `--no-folder N`: clip `N` in the **Uncategorized** group.

The clip number is the number that the app shows on the row: the place of the entry in its folder now. A folder, a type or a search filter does not change it. The numbers are for the active entries. Add `--archived` to use the numbers of the archive view. The number of an entry changes when entries come into the folder, go out of it, or move in it. So in a script that must find the same entry later, use the id.

If `N` is not a positive integer, the tool stops with exit code 2. If the folder has no clip `N`, the tool stops with exit code 3.

The other commands that change an entry (`rename`, `move`, `delete`, `archive` and `unarchive`) take the id only.

## Commands

Use `--history DIR` to work with a separate history folder. The default is the history of the app. See [JSON](#json) for structured output.

| Command | What it does |
|---|---|
| `steps [--category C] [--search TEXT]` | Lists step names, IDs, categories and block pairs. Here `C` is a step category such as `miscellaneous`. |
| `skeleton CLASS` or `skeleton --class CLASS` | Writes starter XML for the selected [object class](#write-a-filemaker-snippet) to stdout. |
| `example-step NAME [--template]` | Writes XML for the newest clean example in history, or a built-in template if none is available. `--template` skips history. The source and guidance go to stderr so you can redirect the XML to a file. |
| `validate FILE.xml --class C` | Checks the snippet against the selected class and reports errors and warnings. Validation errors give exit code 1. |
| `list [--folder NAME \| --no-folder] [--active \| --archived] [--class C] [--search TEXT] [--limit N]` | The entries, in the order of the list in the app: the folders in their order, then the **Uncategorized** group. The default is the active entries. `--archived` gives the archived entries. `--search TEXT` looks in the name, the automatic title and the XML, the same as `find-text`. The filters do not change the clip numbers. `--limit N` gives the first `N` entries. |
| `find-name TEXT [--folder NAME \| --no-folder] [--active \| --archived] [--class C] [--limit N]` | The entries whose shown name contains `TEXT`: the name of the entry, or its automatic title if it has no name. The search is not case-sensitive and finds a part of the name. It is the same search as the search field in the app. It does not look in the XML. The output is the same as for `list`. |
| `find-text TEXT [--folder NAME \| --no-folder] [--active \| --archived] [--class C] [--limit N]` | The entries that contain `TEXT` in the name, the automatic title or the XML. The search is not case-sensitive. The output is the same as for `list`. |
| `show CLIP` | The data of one entry. |
| `xml CLIP` | The stored XML bytes, to stdout. |
| `folders` | The folders, in the order of the list, and the number of entries in each. An archived folder has the word `archived`. |
| `info` | The FileMaker objects on the clipboard now, with the name, the folder and the order from `FOPN`, `FOPF` and `FOPO` if the clipboard has them. |
| `add FILE.xml --class C [--name NAME] [--folder NAME] [--order N] [--force]` | Validates the snippet before saving it. Errors stop the add with exit code 1. `--force` skips both snippet validation and the XML2 portal check. If the class and the XML are the same as an entry, it updates the name, the folder and the order of that entry. `--order N` sets the sort order in the folder, the same as `FOPO` (see [What the order does](https://github.com/solutionscay/fm-object-clip/wiki/Clipboard-Format#what-the-order-does)). `N` must be a positive integer. For `XML2`, the tool does the [portal check](#portal-check) first. |
| `restore CLIP [--force]` | Puts the entry on the clipboard with its class. The entry keeps its time and its place. For `XML2`, the tool does the [portal check](#portal-check) first. |
| `rename ID NAME` | Gives the entry a name. `""` gives the automatic title again. |
| `move ID FOLDER` | Moves the entry to the folder. The tool makes the folder if necessary. A move to another folder clears the order of the entry. |
| `move ID --no-folder` | Takes the entry out of its folder. It goes to the uncategorized group. |
| `delete ID [ID ...]` | Deletes the entries. If an ID does not exist, the tool deletes nothing. |
| `archive ID [ID ...]` | Archives the entries. The app does not show them until you select **View** > **Show Archived**. The limit does not count them. If an ID does not exist, the tool changes nothing. |
| `unarchive ID [ID ...]` | Puts the entries back in the main list. An entry in an archived folder goes to the uncategorized group, and the folder stays archived. If an ID does not exist, the tool changes nothing. |
| `folder new NAME` | Makes a folder. |
| `folder rename OLD NEW` | Renames a folder. Its entries go with it. |
| `folder delete NAME` | Deletes a folder. Its entries go to the uncategorized group. The entries of an archived folder stay archived. |
| `folder move NAME POSITION` | Moves a folder to a position in the list. Position 1 is the first. A position after the end puts the folder last. Its entries stay in it. It shows the folders in the new order. |
| `folder archive NAME` | Archives a folder with all its entries. |
| `folder unarchive NAME` | Puts an archived folder back in the main list. |
| `settings` | Shows the settings. |
| `settings set KEY VALUE` | Sets one setting. `KEY` is `appearance` (`system`, `light` or `dark`), `uncategorized-name` (text), or `uncategorized-limit` (10 to 100000). A lower limit deletes the oldest uncategorized entries at once, with no question. The tool shows how many entries it deleted. A bad key or value gives exit code 2. |
| `backup FILE [--force]` | Writes the full history to one backup file (see [Backup](https://github.com/solutionscay/fm-object-clip/wiki/History-Files#backup-file-format)). The tool does not overwrite a file that exists, except with `--force`. |
| `import-backup FILE` | Merge: adds the entries of the backup that are not in the history, and the missing folders. The settings do not change. |
| `import-backup FILE --replace` | Replace: replaces the full history and the settings with the backup. First, the tool saves the current history to the `backups` folder next to the history folder. |
| `watch` | Adds each FileMaker object on the clipboard to the history, without the app. If a layout object fails the [portal check](#portal-check), the tool keeps it and writes a warning to stderr. Press Ctrl+C to stop. |
| `help`, `--help` | Shows the help. |

For `--class`, use `XMSC`, `XMSS`, `XMTB`, `XMFD` or `XML2`. `--order` is permitted with `add` only. Use `--active` or `--archived`, not the two together.

## Text output

`list`, `find-name` and `find-text` write one line for each entry. The fields have a tab between them:

1. the id
2. the class
3. the time
4. the folder, or `-` for no folder
5. the title
6. `archived`, for an archived entry only
7. the clip number

The clip number is always the last field. `add`, `rename` and `move` write the fields 1 to 5 for the entry. `archive` writes fields 1 to 6. `unarchive` writes fields 1 to 5.

## Portal check

FileMaker Pro pastes a portal child outside the first portal row as an object that you cannot select in Layout mode. So for layout objects (`XML2`), the tool and the app check each portal child before they use the XML:

- In the XML, the bounds of a portal child start at the top left of the portal, not of the layout. The bounds of an object in a group start at the top left of the group.
- The child must be in the portal and in the first row. The row height is the portal height divided by `numOfRows`.
- FileMaker Pro writes -1 for a child on the portal border, so the check allows 1 point outside.

What happens when the check fails:

| Where | Result |
|---|---|
| A copy in FileMaker Pro (the app, `watch`) | The entry is kept as FileMaker Pro wrote it. The app shows a warning. `watch` writes a warning to stderr. |
| `add` | Stops with exit code 1, and adds nothing. `--force` adds the entry anyway. |
| `restore` | Stops with exit code 1, and the clipboard does not change. `--force` puts the entry on the clipboard anyway. |
| **Copy Entry** in the app | The app asks first. **Cancel** leaves the clipboard as it was. **Copy Anyway** copies the entry. |

## JSON

Use `--json` for structured output. The `xml` command always writes the stored XML bytes, even with `--json`.

| Snippet command | JSON output |
|---|---|
| `steps` | A list of steps with `id`, `name`, `category`, `blockPair`, `fmMin`, `helpUrl` and `selfClosing` |
| `skeleton` | `class` and `xml` |
| `example-step` | `name`, `source`, `notes` and `xml` |
| `validate` | Counts in `errors` and `warnings`, plus a `findings` list with `level`, `rule` and `message` |

History commands can return one entry or a list of entries. `delete` gives the deleted entries. The field names are stable:

| Field | Value |
|---|---|
| `id` | The id of the entry |
| `class` | `XMSC`, `XMSS`, `XMTB`, `XMFD` or `XML2` |
| `type` | `Scripts`, `Script Steps`, `Tables`, `Fields` or `Layout` |
| `title` | The title that the app shows: the name, else the automatic title |
| `autoTitle` | The title from the XML |
| `name` | The name, or `null` |
| `folder` | The folder, or `null` |
| `order` | The sort order in the folder, from 1, or `null`. It is the `position` of the index plus 1. It is not the clip number. |
| `number` | The clip number: the place in the folder now, from 1. Returned by `list`, `find-name`, `find-text`, `show` and `restore`. |
| `archived` | `true` if the entry or its folder is archived |
| `time` | The time of the last capture, ISO 8601 |
| `sha256` | The hash of the XML |
| `source` | `clipboard`, or `cli` for `add` |
| `bytes` | The size of the XML file |
| `file` | The path of the XML file |
| `canonical` | The SHA-256 of the canonical XML. Two entries with the same class and the same value are the same object. |

`unarchive` also gives `movedFrom` for an entry that left an archived folder: the name of that folder.

A folder is `{"name", "count", "archived"}`. `folder rename` also gives `oldName`. `folder delete` gives `{"name", "movedEntries"}`. `settings` gives `{"appearance", "uncategorizedName", "uncategorizedLimit"}`. `settings set` also gives `deletedEntries`. `folder move` gives the list of folders in the new order. `info` gives `{"class", "bytes", "name", "folder", "order"}` for each object. `name`, `folder` and `order` are `null` when the clipboard has no `FOPN`, `FOPF` or `FOPO` (see [Name, folder and order from the clipboard](https://github.com/solutionscay/fm-object-clip/wiki/Clipboard-Format#name-folder-and-order-from-the-clipboard)). `backup` gives `{"file", "entries", "folders", "settings"}`. `import-backup` gives `{"mode": "merge", "added", "skippedDuplicates", "foldersAdded"}`, or `{"mode": "replace", "entries", "folders", "safetyBackup"}`.

## Exit codes

| Code | Meaning |
|---|---|
| 0 | OK |
| 1 | Error, for example a folder name that exists, or a file that is not a correct backup |
| 2 | Bad usage, for example an unknown command or class, or a clip number that is not a positive integer |
| 3 | Not found: an entry, a folder, a clip number or a file |

The tool writes errors to stderr.

## Examples

```bash
CLI=/Applications/FMObjectClip.app/Contents/MacOS/fm-object-clip-cli
"$CLI" list --folder "Project A" --json
"$CLI" list --archived
"$CLI" find-name "invoice"
"$CLI" find-text "Contacts::Email" --class XMSS
"$CLI" show --folder "Project A" 2
"$CLI" xml --no-folder 3 > fields.xml
"$CLI" restore --folder "Project A" 2
"$CLI" restore 20261120-180123-0f558176
"$CLI" move 20261120-180123-0f558176 "Project A"
"$CLI" folder new "Project B"
"$CLI" add contacts-fields.xml --class XMFD --name "Contact fields" --folder "Project A" --order 1
"$CLI" archive 20261120-180123-0f558176
"$CLI" folder archive "Project B"
"$CLI" settings set uncategorized-limit 1000
"$CLI" backup ~/Desktop/fm-object-clip-backup.json
"$CLI" import-backup ~/Desktop/fm-object-clip-backup.json --json
```
