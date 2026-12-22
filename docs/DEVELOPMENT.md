# Development

This page is for people who build, test or change fm-object-clip. For how to install and use the app, see the [wiki](https://github.com/solutionscay/fm-object-clip/wiki).

## Requirements

- macOS 13 or later.
- Xcode 15 or later (Swift 5.9 or later), or the Xcode Command Line Tools.

## Build and test

Clone the repository and run the commands in its root folder.

```bash
swift build          # debug build
swift test           # the tests
swift run FMObjectClip
```

The tests use a private pasteboard and a temporary folder. They do not change your clipboard or your history.

## The app bundle

```bash
scripts/make-app.sh
```

The script builds the release binaries. It puts the app in `build/FMObjectClip.app` (bundle ID `com.solutionscay.fm-object-clip`), with an `Info.plist` and the icon. It puts the command-line tool in `build/bin/fmclip` and in `build/FMObjectClip.app/Contents/MacOS/fmclip`. Git ignores `build/`.

The script also writes the SDK version into the binary, because SwiftPM writes the deployment target (13.0) there. Without the SDK version, macOS 26 shows the app without Liquid Glass.

The binary has an ad hoc signature, because Apple silicon runs only signed code. The bundle has no Developer ID signature and is not notarized. To open the app, double-click `build/FMObjectClip.app` in Finder, or run `open build/FMObjectClip.app`. If macOS does not open the app the first time, right-click the app and select **Open**. To install it, copy `build/FMObjectClip.app` to `/Applications`.

## Release builds

`.github/workflows/release.yml` builds the release. Push a tag such as `v1.2` (`git tag v1.2 && git push origin v1.2`). The workflow runs `swift test`, builds the app with version 1.2, signs it with the Developer ID, notarizes it, and attaches `FMObjectClip-1.2.zip` to a draft release. Check the draft and publish it. To try the workflow without a tag, run it from the **Actions** tab: the zip is then a workflow artifact only.

The workflow uses these repository secrets (the same names as in the skiff repository):

| Secret | Value |
|---|---|
| `APPLE_CERTIFICATE` | The Developer ID Application certificate and key (.p12), base64 |
| `APPLE_CERTIFICATE_PASSWORD` | The password of the .p12 |
| `APPLE_SIGNING_IDENTITY` | `Developer ID Application: SOLUTIONS CAY LLC (4HC359HY6W)` |
| `APPLE_ID` | The Apple ID for notarization |
| `APPLE_PASSWORD` | An app-specific password of that Apple ID |
| `APPLE_TEAM_ID` | `4HC359HY6W` |
| `SPARKLE_ED_PRIVATE_KEY` | The private EdDSA key of the in-app updater: base64 of the 32-byte Ed25519 seed (the format of Sparkle's `generate_keys -x`) |

Without `APPLE_CERTIFICATE`, the workflow shows a warning and makes a zip of the ad hoc app. Without `SPARKLE_ED_PRIVATE_KEY`, the workflow shows a warning and makes no `appcast.xml`.

### In-app updates

The app updates itself with [Sparkle 2](https://sparkle-project.org) (a SwiftPM dependency in `Package.swift`).

- `scripts/make-app.sh` copies `Sparkle.framework` into `Contents/Frameworks`, adds the rpath `@executable_path/../Frameworks` to the binary, and writes these keys into `Info.plist`: `SUFeedURL`, `SUPublicEDKey`, `SUEnableAutomaticChecks` (yes), `SUScheduledCheckInterval` (1 day) and `SUVerifyUpdateBeforeExtraction`. `SPARKLE_FEED_URL` and `SPARKLE_PUBLIC_ED_KEY` change the feed and the key.
- `scripts/sign-and-notarize.sh` signs Sparkle's code first, in the order of Sparkle's documentation: `Installer.xpc`, `Downloader.xpc` (it keeps its entitlements), `Autoupdate`, `Updater.app`, then the framework. Then it signs the CLI, the app binary and the bundle.
- The release workflow signs the notarized zip with `SPARKLE_ED_PRIVATE_KEY` (Sparkle's `sign_update`, from the Sparkle package that SwiftPM downloaded) and writes `appcast.xml` with `scripts/make-appcast.sh`. On a tag, it attaches `appcast.xml` to the draft release, next to the zip.
- The feed URL is `https://github.com/solutionscay/fm-object-clip/releases/latest/download/appcast.xml`. GitHub sends that URL to the `appcast.xml` of the latest published release (drafts and pre-releases do not count). So the app sees a new version only when you publish its release.
- The app checks the feed at launch and once a day, and **fm-object-clip > Check for Updates…** checks at once. When it finds a version with a higher `CFBundleVersion`, Sparkle shows its window: **Install Update** downloads the zip and checks its EdDSA signature, and **Install and Relaunch** replaces the app and opens the new version. If the app was not just launched, the window stays closed and an **Update** button shows in the toolbar. **Settings > General > Updates** shows the version, the automatic-check setting and a found update.
- The updater is off in `swift run` (there is no app bundle).

The public key is in `scripts/make-app.sh`. If you change the key pair, set the new private key with `gh secret set SPARKLE_ED_PRIVATE_KEY` and put the new public key in `scripts/make-app.sh`. A copy of the app with the old public key does not accept an update signed with the new key, so keep the private key in a password manager.

To try an update before a release, run the workflow from the **Actions** tab with a lower **version** (for example `1.1.0`). Install that build. Its updater then offers the latest published release, if that release has an `appcast.xml`. The **feed** input points a test build at another feed.

To sign on your Mac, with the Developer ID identity in your keychain:

```bash
scripts/make-app.sh
APPLE_SIGNING_IDENTITY="Developer ID Application: SOLUTIONS CAY LLC (4HC359HY6W)" scripts/sign-and-notarize.sh
```

`scripts/sign-and-notarize.sh` signs the CLI, the app binary and the bundle with the hardened runtime and a timestamp, and writes `build/FMObjectClip-<version>.zip`. To notarize too, also set `APPLE_ID`, `APPLE_PASSWORD` and `APPLE_TEAM_ID`. The app needs no entitlements. `VERSION=1.2 scripts/make-app.sh` sets the version.

## The icon

The icon is `Resources/AppIcon.icns`. `scripts/make-icon.swift` draws it, and `scripts/make-icon.sh` makes the `.icns` file with `sips` and `iconutil`. To change the icon, change `make-icon.swift` and run `scripts/make-icon.sh`.

## Package layout

One Swift package (`Package.swift`) with 3 targets and the test target `FMClipCoreTests`:

| Target | Type | What it does |
|---|---|---|
| `FMClipCore` | Library | Reads and writes the pasteboard classes. Keeps the history. |
| `fmclip` | Command-line tool | Reads and manages the history, for scripts and agents. |
| `FMObjectClip` | App (SwiftUI) | The main window and the menus |

The command-line tool has its own reference: [Command-Line Tool](https://github.com/solutionscay/fm-object-clip/wiki/Command-Line-Tool).

## Test and demo history: `-HistoryFolder`

To test or to make screenshots without your real history, start the app with `-HistoryFolder PATH`, for example `open -n build/FMObjectClip.app --args -HistoryFolder ~/Desktop/demo-history`. The app then uses that folder in place of the real history: it reads and writes the entries, the folders and the settings there, and the safety backups of a restore go to the `backups` folder next to it. A note under the list shows the path of the folder (`~` for your home folder), and **About fm-object-clip** shows the full path. A leading `~` is your home folder. With no argument, or an empty one, the app uses the real history. The CLI uses `--history DIR` for the same purpose.

## Pins

The index stores `"pinned": true` only on pinned clips. The optional `pinned-folders.json` file contains folder names. Pinning leaves `folders.json` unchanged. Backups include clip pins and `pinnedFolders`. Merge keeps existing folder settings and imports pins for new folders.

```sh
fmclip pin ID [ID ...]
fmclip unpin ID [ID ...]
fmclip pin --folder Invoicing 1 2
fmclip unpin --no-folder 3
fmclip folder pin Invoicing
fmclip folder unpin Invoicing
```

Use `--archived` for numbers in the archive. A missing selector cancels the entire operation. JSON entries and folders include `pinned` as a boolean. Pin metadata appears only in JSON. The CLI lists each clip once in its original order. Folder positions in `folder move` follow `folders`, with pinned folders first. A move must stay in its group.

## Notes

The index and the backups store the optional string `note` on an entry. The store removes white space at the two ends and keeps the line breaks inside the text. An empty note removes the field. Versions 1.2.10 and older drop clip notes on their first write.

```sh
fmclip note ID "One line"
fmclip note ID -- "- starts with a hyphen"
printf 'Line 1\nLine 2\n' | fmclip note ID -
fmclip note ID --clear
fmclip add steps.xml --class XMSS --note "Needs the Log table."
```

`note` takes the same clip selectors as `show`. `--note -` reads stdin too. If `add` finds a duplicate, the note fills only a missing one, as `--fm-file` does. A backup merge follows the same rule: the note of a skipped duplicate fills only a missing note. JSON entries include `note`, a string or null. The text output never shows it. `find-text`, `list --search` and the search in the app look in the note. `find-name` does not.

## Entry order

Every clip shows its current one-based place in its folder or in Uncategorized. The app numbers the full active folder before applying search or type filters. A clip shown as 2 keeps that number when a search hides clip 1. The archive view numbers its folders independently. Capture, deletion, archive, moves and drag operations can change which clip occupies a number. Use the entry ID when a reference must survive edits.

```sh
fmclip list --folder Invoicing
fmclip show --folder Invoicing 2
fmclip restore --folder Invoicing 2
fmclip xml --no-folder 3
fmclip set-file --folder Invoicing 2 "Northwind"
fmclip set-file --no-folder 3 ""
```

The toolbar and View menu share one **Scripts** filter (Cmd+2) for whole scripts and script steps. The CLI filters them separately with `--class XMSC` and `--class XMSS`.

CLI `list` follows the active app view by default. Pass `--archived` to list or address archived clips. Text listings append the folder number as the last tab-separated field. In JSON, `number` is the current place. Folder, class, search and limit filters preserve these numbers. With no folder selector, `show`, `xml` and `restore` take the entry ID as before.

An agent can supply a sort hint with `add --order 10` or the `FOPO` clipboard class (pasteboard type `CorePasteboardFlavorType 0x464F504F`). Declare it alongside the FileMaker XML and optional `FOPN` name and `FOPF` folder. Encode a positive integer using UTF-8 ASCII digits. Leading zeros and surrounding whitespace are accepted. Capture ignores invalid or overflowing values. The CLI rejects them.

A duplicate capture can update just the hint. Omitting it keeps the current hint in the same folder. Clips with hints sort first, lowest hint first. Ties and clips without hints in a mixed folder sort newest first. With no hints, named folders keep their existing natural-name or newest-first order. Uncategorized defaults to newest first. Dropping above or below a clip updates sort keys in the destination group. Moving to another folder by its header clears the old sort key.

The index and backups store the optional zero-based sort key `position`. Entry JSON exposes the corresponding one-based hint as `order`. The displayed `number` is calculated from the current folder contents. Copy Name returns the full name. Copy Entry and CLI restore use the captured XML bytes.

The wiki’s [Clipboard Format](https://github.com/solutionscay/fm-object-clip/wiki/Clipboard-Format) page needs the `FOPO` class and encoding above.

## Clipboard capture

The app checks the clipboard (`NSPasteboard.changeCount`) every 0.4 seconds, because macOS does not send an event when the clipboard changes. After a change, the app waits until two checks in a row read the same contents, or until 1.2 seconds have gone by. Then it captures the contents one time. So a copy is in the history 0.4 to 0.8 seconds after Cmd+C, when its contents do not change. If the clipboard changes again before the capture, the app drops the first contents and waits for the new ones. Contents with no FileMaker class (for example plain text) do not wait: at the first check, the app forgets the entry that **Copy Entry** or `restore` put on the clipboard. So the next FileMaker copy of that entry moves it to the top. Any program that puts one of the FileMaker classes (`XMSC`, `XMSS`, `XMTB`, `XMFD` or `XML2`) on the clipboard is captured the same way as FileMaker Pro.

The classes, the pasteboard type names, the `FOPN` and `FOPF` classes for the name and the folder, and how a tool must write them are on the wiki page [Clipboard Format](https://github.com/solutionscay/fm-object-clip/wiki/Clipboard-Format). The history and backup file formats are on [History Files](https://github.com/solutionscay/fm-object-clip/wiki/History-Files).

## Change the documentation

The user guide and the reference are on the [wiki](https://github.com/solutionscay/fm-object-clip/wiki). A pull request cannot change the wiki. If your change alters a CLI command, its JSON, a history or backup file, or the clipboard format, say so in the pull request, and paste the new text for the wiki page. The maintainer updates the wiki when the pull request is merged.

Change this file, and the README, in the pull request itself.

## Write a snippet with the CLI

1. Run `fmclip skeleton XMSS > steps.xml`.
2. Find the step name with `fmclip steps --category control`.
3. Run `fmclip example-step "Set Variable"`. The CLI writes XML to stdout and the source to stderr.
   It checks the newest matches first, including archived clips. It ignores missing block partners for single-step examples.
   If no match passes the other checks, the CLI uses the template.
   Use `--template` to skip history and get the template with guidance.
4. Replace the sample step in `steps.xml` with your steps. Include both ends of each block.
5. Run `fmclip validate steps.xml --class XMSS`. Use `--json` for a list of findings.
6. Correct the errors. Run `fmclip add steps.xml --class XMSS --fm-file Northwind`. Omit `--fm-file` if the file is unknown.

Warnings do not stop `add`. The `--force` option skips validation and the portal check.
Validation errors cover malformed XML, the wrong root or class content, and unbalanced If or Loop blocks.
The catalog can omit new steps or list optional parameters as required. These differences produce warnings.
The CLI does not evaluate calculations.

For whole scripts, run `fmclip skeleton XMSC > script.xml`. Use `--class XMSC` with `validate`, `add` and `list`.
The root must be `fmxmlsnippet` with type `FMObjectList`. Its children must be `Script` or `Group` elements.
Only `XMSS` checks individual steps and blocks. Only `XML2` checks portals.
For tables, fields and layout objects, use `XMTB`, `XMFD` and `XML2` respectively.

### Update the step templates

Run `scripts/update-step-templates.sh SHA` with the full commit ID from [agentic-fm](https://github.com/petrowsky/agentic-fm).
The script uses Git over SSH and Python 3. It checks the names and IDs, copies the upstream files and regenerates
`Sources/FMClipCore/StepData.generated.swift`. Review the diff and the licenses in `THIRD_PARTY_NOTICES.md`.
Run `swift test` and `scripts/make-app.sh`. Commit the upstream files, generated Swift and notices together.
