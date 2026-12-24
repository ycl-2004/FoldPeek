# Development notes

## Scope

FoldPeek is a folder browser inside a Quick Look panel. It lists a directory, expands or enters its sub-folders, shows a bounded preview of the selected file, and hands a file on when the reader copies it, drags it out, or opens it. It never changes what it shows.

Features that need the network, subprocesses, background execution, active-content rendering, or a write to the reader's files are out of scope, and so is anything destructive: there is no trash, rename, or move. Archive parsing is limited to the bounded ZIP and XML readers behind Office previews and workbooks.

## Project layout

```text
FoldPeekApp/                             The host app: one page that explains how to enable the extension
  FoldPeekApp.swift                      Entry point
  WelcomeView.swift                      The page, its version line, and the button to System Settings
  FoldPeekApp.entitlements               App Sandbox only
  Assets.xcassets                        App icon, mark, and accent colour
FoldPeekPreviewExtension/                The Quick Look extension
  FoldPeekPreviewController.swift        Quick Look entry point: folder access, split layout, preview task
  IndexModel.swift                       What the index lists: every directory read, navigation, filter, figures
  FolderNode.swift                       Tree nodes, groups, and the entry budget; arranges, never reads
  IndexPaneView.swift                    The left column: the list, its clicks, and its keys
  IndexHeaderView.swift                  Wordmark, path bar, navigation, filter field, options button
  IndexLegendView.swift                  The groups present, as jump targets
  IndexRowViews.swift                    Row metrics, outline view, entry cells, group headings
  IndexFooterView.swift                  Figures and notices under the list
  IndexOptionsMenu.swift                 Sorting, hidden files, text size, row height, expand and collapse all
  EntryActions.swift                     Copy, drag, open, reveal, and the context menu
  Preferences.swift                      The seven remembered settings
  ThumbnailProvider.swift                Cached thumbnails for image rows
  PreviewPaneView.swift                  The right column: title, facts, preview card, location
  PreviewSurface.swift                   What a preview surface is; the placeholder and image surfaces
  TextSurface.swift                      Source, prose, and tables, at the reader's text size
  CodeTextView.swift                     Indent guides, line-number gutter, block decorations
  CodeHighlighter.swift                  Language grammars and the single-pass token scanner
  MarkdownRenderer.swift                 Markdown block and inline scanner, and its typography
  TableLayout.swift                      Column layout for every ruled table
  WorkbookRenderer.swift                 A sheet as a ruled table
  WorkbookBarView.swift                  Page/table/source toggle and sheet tabs
  MediaPaneView.swift                    Recording facts and the inline player
  DocumentPaneViews.swift                PDF view and system-rendered page
  MetadataGridView.swift                 Where the selected item is
  PaperTheme.swift                       Colour and type tokens for the paper design
  PaperViews.swift                       Card grain, diamond divider, sideways strip, badge
  ProcessLanguage.m                      Sets the process language as the binary loads
  FoldPeekPreviewExtension.entitlements  Sandboxed read-only access and one Apple service
  Info.plist                             The content types the extension previews
Shared/                                  Reading, without views
  IndexedEntry.swift                     One entry's metadata and the sort order
  DirectoryScanner.swift                 Bounded single-level enumeration
  FileFormat.swift                       The one table of extensions and well-known names
  FileCategory.swift                     The groups of the index
  FilePreviewLoader.swift                Chooses a reader for a file; reads text and PDF
  LocalFile.swift                        The one way a previewed file is opened
  PictureDecoder.swift                   The one way a picture is decoded, within a memory bound
  RichDocumentReader.swift               Word, RTF, and OpenDocument text through AppKit
  PropertyListReader.swift               Binary property lists as XML
  DelimitedTextReader.swift              CSV and TSV fields
  WorkbookReader.swift                   XLSX/XLSM sheets
  ContainerPreviewReader.swift           The page picture a document container carries
  SystemPageRenderer.swift               The page picture Apple's thumbnail service draws
  ZipArchive.swift                       Bounded ZIP directory and entry reader
  XMLScanner.swift                       Forward-only XML token scanner
  PreviewLog.swift                       Failure stages in the unified log
FoldPeekTests/                           Unit tests, one suite per subject
```

The project has three targets: `FoldPeek`, `FoldPeekPreviewExtension`, and `FoldPeekTests`. Their source folders are file-system-synchronized groups, which need Xcode 16 or later: every file put into a folder is compiled, with no edit to the project. The extension compiles `FoldPeekPreviewExtension/` and `Shared/`; the test bundle compiles both of those and `FoldPeekTests/`. The project has no shell-script build phases and no Swift Package dependencies.

The version and build number are set once for all targets, at project level in each build configuration.

## Extending it

- **A format** is one row in `FileFormat`. The index, the loader, the highlighter, and the Markdown renderer all ask that table, so no extension or file name is listed anywhere else.
- **A preview surface** conforms to `PreviewSurface` and joins the list in `PreviewPaneView`, which then places, hides, and unloads it.
- **A setting** is a key in `Preferences` with a default. A stored value that makes no sense must read as that default.
- **An action on an entry** goes into `EntryActions`; the views only report what it answers.

## Security invariants

**Capabilities**

- Keep both targets sandboxed.
- Do not add network, automation, accessibility, Apple Events, executable-file, or broad-folder entitlements. The extension's one exception names one Apple service; see [`SECURITY_AUDIT.md`](SECURITY_AUDIT.md#enforced-capabilities).
- Do not run a subprocess or download runtime dependencies.
- Do not register login items, LaunchAgents, URL schemes, or persistent helpers.
- Change nothing on disk except the settings. No trash, rename, move, or edit.

**What leaves the panel**

- Write to the clipboard only when the reader chooses a copy command, and never read it. An action that cannot copy anything leaves the clipboard as it was.
- Offer dragged entries as copies only. A move would let a drag out of a preview take the file from its folder. Accept no drops.
- Hand an entry to another application only through `EntryOpener`, and only when the reader asks. Double-click and Return open what `EntryActions` knows to be a document, by an allowlist that leaves everything unknown to the menu; the menu's **打开** opens whatever it is given. A symbolic link or a Finder alias is never opened.
- `EntryActions(isOpeningAvailable:)` is the single switch for opening and revealing, and it is on. Switched off, the menu leaves out **打开**, **打开方式**, and **在访达中显示**, and activation says that the panel cannot open files.
- The host opens one thing, on a click: the Quick Look extension list in System Settings, or System Settings itself when that address fails.

**What is remembered**

- `Preferences` stores the sort key, sort direction, folders first, hidden files, text scale, row density, and divider position, in the extension's own container. Never store a path, a name, a filter, or a history: what the reader looked at is not a setting.
- `PreviewLog` records the stage, the broad category, and the error of a failure in the unified log. Never log a name, an extension, or contents.

**Reading**

- Keep every directory read single-level and in `IndexModel`, within the depth and entry budgets, and only when the reader opens a folder or asks for all of them. Expanding all passes over cloud folders that are not on this Mac, because looking into one downloads its listing.
- Keep the filter in memory. It may narrow and expand entries that are already read, but it must never read a directory to answer a query; otherwise a keystroke could walk the whole tree and defeat the budgets.
- Do not follow symbolic links or resolve aliases, in the index, the preview, or an action.
- Preview only regular files, so directories, FIFOs, sockets, and device nodes are refused.
- Bound every read before allocating for it. Text is read up to its cap. Pictures, documents, and binary property lists are read whole, after their size has been checked. PDFKit maps a PDF of up to 512 MB, and AVFoundation reads a recording as it plays, whatever its size.
- Bound what a file expands to, not only its size: inflated entries, decoded frames, workbook cells, property-list text.
- Hold security-scoped access exactly as long as the panel lives, and release it in `deinit`.

**Rendering**

- Render only inert content. Text goes to an `NSTextView` that is not editable, imports no graphics, and has every text check off. Text and PDF have a context menu of their own, because the system's leads to look-up, sharing, and the web.
- State the reader of a word-processing document in `FileFormat` and pass it to AppKit. Never let `NSAttributedString` infer it: that can select the HTML reader, which is WebKit-backed and loads remote resources.
- Keep the highlighter, the Markdown renderer, and the CSV, XML, and ZIP readers scanners. They classify characters or bytes we already hold. They must never hand the file to a document engine — including `NSAttributedString(markdown:)` — resolve anything they find, or use regular expressions, whose backtracking a hostile file could drive.
- Never emit a `.link` attribute or an `NSTextAttachment`. A rendered link must stay inert text, and an image reference must stay a placeholder; loading either would mean following a path the file chose.
- Refuse recordings that keep their media elsewhere, and start none by itself. The player offers no sharing, AirPlay, or picture in picture.

Another renderer means another parser, so treat it as a new threat model. If a feature conflicts with one of these invariants, document the threat model and create a separate target or fork instead of expanding this extension.

## Interface rules

- Keep the palette fixed. `PaperTheme` is a design, not a set of semantic
  system colours, and the two must not be mixed within one surface. Its values
  track the YC brand tokens; colour carries a role, not a decoration — wine is
  identity and judgement, denim is structure and anything technical, ink is
  body. Never use wine to signal an error.
- Draw block decorations, do not colour them. A `.backgroundColor` attribute
  paints per glyph run and leaves a ragged edge on short lines, so fenced code
  panels, table rules, and quote bars are drawn by `CodeTextView` from range
  attributes.
- Expand a marked span to its longest effective range before drawing it. AppKit
  redraws in horizontal bands and visits a tall span once per band with a
  clipped range; drawing those directly produces one shape per band instead of
  one per span.
- Prose and source get opposite treatments. Source keeps the gutter, indent
  guides, and the ruled grain; prose drops all three and is held to
  `PaperTheme.readingWidth`. A table uses the full width of the card.
- Keep the items of the outline view `NSObject`s. It hashes and compares them on
  every layout pass.
- Set the divider through `DiamondSplitView.holdDivider(atShare:)`, which is a
  constraint. `setPosition` simulates a drag, and so depends on how the views
  around the panel are laid out.
- Say what was left out. A shortened listing, a truncated file, an unread sheet,
  and a refused action each have a sentence in the panel.
- The interface text is Simplified Chinese, written in the code. The bundles
  declare `zh-Hans` as their development region and carry no localizations, which
  gives the names of file types and dates in Chinese. `ProcessLanguage.m` sets
  the process language as the binary loads, so that sizes, error reasons, menus,
  and the player follow, whatever the reader's language list says. It is the one
  Objective-C file: Swift has no hook that runs that early. File names keep the
  reader's own sort order.

## Bounds

All limits live next to the code that enforces them. These are the ones that decide what a reader sees or what a file can cost; a few smaller working limits stand beside them in the same files.

**Index**

| Constant | Limit |
| --- | --- |
| `DirectoryScanner.maximumItemCount` | 2,000 entries listed per directory, the first ones in the chosen order |
| `DirectoryScanner.maximumEnumeratedCount` | 50,000 entries looked at to find them |
| `FolderTreeBudget.maximumTotalItems` | 20,000 entries for the folder on show; each folder entered starts a new budget |
| `FolderNode.maximumDepth` | 8 levels below the folder on show |
| `IndexModel.readsAtOnce` | 4 folders at a time when expanding all |
| `ThumbnailProvider.maximumConcurrentDecodes` | 2 row thumbnails at a time |
| `ThumbnailProvider.maximumCachedThumbnails`, `maximumCachedBytes` | 1,000 thumbnails and 16 MB, in memory only |

**Text, code, and Markdown**

| Constant | Limit |
| --- | --- |
| `FilePreviewLoader.maximumTextBytes` | 256 KB of text |
| `CodeHighlighter.maximumHighlightCharacters` | 200,000 characters coloured; a longer text is plain |
| `maximumLineCost` in `TextSurface.swift` | 4,000 costly characters, tabs, and style changes in one line; a longer line is broken for display only |
| `CodeHighlighter.maximumSpanLength`, `maximumRegexLength` | 20,000 characters past its line for one opening quote; 500 for a `/…/` literal |
| `MarkdownRenderer.maximumRenderCharacters` | 200,000 characters laid out; a longer text is shown as source |
| `MarkdownRenderer.maximumTableColumns`, `maximumTableRows`, `maximumTableCells` | 32 columns, 400 rows, and 4,000 cells of tables |
| `MarkdownRenderer.maximumQuoteDepth`, `maximumListDepth` | 6 nested quotes, 8 nested lists |
| `TableLayout.maximumCellWidth` | 360 pt per column |
| `PropertyListReader.maximumFileBytes` | 16 MB binary property list |
| `PropertyListReader.maximumStringLength`, `maximumDataBytes`, `maximumDepth` | 4,000 characters, 1,024 bytes, and 32 levels |

**Workbooks and CSV**

| Constant | Limit |
| --- | --- |
| `WorkbookReader.maximumSheets` | 64 sheets |
| `WorkbookReader.maximumRows`, `maximumColumns` | 400 rows and 32 columns per sheet, for CSV as well |
| `WorkbookReader.maximumCellLength` | 240 characters per cell, for CSV as well |
| `WorkbookReader.maximumSharedStrings`, `maximumStyles` | 200,000 shared strings, 65,536 entries per style table |
| `WorkbookReader.Budget` | 512 MB inflated, 64 MB of XML read, and 32 MB of cell text per workbook |

**Containers**

| Constant | Limit |
| --- | --- |
| `ZipArchive.maximumEntryBytes` | 32 MB per inflated entry |
| `ZipArchive.maximumDirectoryBytes` | 8 MB of central directory |
| `ZipArchive.maximumEntryCount` | 8,192 recorded entries |
| `XMLScanner.maximumTextLength`, `maximumAttributes` | 1 MB per run of text, 64 attributes per element |

**Documents, pictures, and recordings**

| Constant | Limit |
| --- | --- |
| `RichDocumentReader.maximumFileBytes` | 32 MB document |
| `RichDocumentReader.maximumExpansion` | 16 MB that a DOCX or ODT may inflate to beyond its file size |
| `RichDocumentReader.maximumCharacters` | 400,000 characters laid out |
| `FilePreviewLoader.maximumPDFFileBytes` | 512 MB PDF |
| `FilePreviewLoader.maximumImageFileBytes` | 64 MB image file, for row thumbnails as well |
| `FilePreviewLoader.maximumImagePixelSize` | 2,048 px on the longer side as shown |
| `PictureDecoder.maximumFrameBytes`, `maximumPixelCount` | 256 MB of frame held in memory while decoding, 256 million pixels |
| `PictureDecoder.maximumSharedFrameBytes` | 64 MB; larger frames and camera RAW are decoded one at a time |
| `MediaInfo.timeoutSeconds` | 5 s for a recording to prove it can be played |
| `SystemPageRenderer.maximumFileBytes`, `timeoutSeconds` | 512 MB and 8 s |

## Verification

Run the unit tests. The bundle has no host application, so nothing is launched; it needs macOS 14 or later.

```bash
xcodebuild test -project FoldPeek.xcodeproj \
  -scheme FoldPeekTests \
  -destination 'platform=macOS' \
  -derivedDataPath /tmp/FoldPeekDerivedData \
  SYMROOT=/tmp/FoldPeekBuild \
  OBJROOT=/tmp/FoldPeekIntermediates \
  CODE_SIGNING_ALLOWED=NO
```

No test opens a file in another application or touches the clipboard; both have stand-ins. The host app is not covered. Errors about the Contacts database in the output do not fail the run.

`README.md` has the command for an unsigned Release build. With `analyze` in place of `build` it runs Xcode's static analysis.

Static checks should confirm:

- Only `public.folder`, `public.directory`, and `public.volume` are registered.
- The host has only `com.apple.security.app-sandbox`.
- The extension has that, `com.apple.security.files.user-selected.read-only`, and the lookup of `com.apple.quicklook.ThumbnailsAgent`, and nothing else.
- No network, subprocess, or executable-script APIs are present. `NSWorkspace` appears only in `EntryActions.swift` and the host's `WelcomeView.swift`, `UserDefaults` only in `Preferences.swift` and, for the launch arguments alone, which are never written to disk, in `ProcessLanguage.m`.
- `WKWebView`, regular expressions, `NSAttributedString(markdown:)`, and `NSAttributedString(url:)` stay absent. `RichDocumentReader` gives AppKit the bytes of a file that `LocalFile` opened, with the document type stated.

What only a real panel shows has to be tried in Finder, with the built app in `/Applications` and FoldPeek as the only folder-preview extension enabled: opening and revealing, dragging out, keyboard focus, and playback. Both processes should show as sandboxed in Activity Monitor.

`pluginkit -e ignore -i <identifier>` turns another folder-preview extension off, `-e default` gives it back, and `-e use` turns one on; `qlmanage -r` makes Quick Look read the list again.

A second copy of the extension on the same Mac can be the one Quick Look loads. `pluginkit -mAv -p com.apple.quicklook.preview` lists every registered copy with its path; delete the build folders that are not needed.

## Packaging

`./scripts/package.sh` builds a clean Universal 2 Release, removes the debugging symbols, which name the folders it was built in, signs it ad hoc with the hardened runtime and the repository entitlements, and unregisters the build copy from LaunchServices. Ad-hoc builds carry `com.apple.security.get-task-allow` until that second signing, so only its output is fit to hand on. It then stops without a package unless:

- the signature of the whole bundle verifies,
- the bundle identifiers are `com.yichenlin.foldpeek` and `com.yichenlin.foldpeek.preview`,
- both executables contain `arm64` and `x86_64`, and neither names a folder of the Mac that built it,
- the host has one entitlement and the extension three, the sandbox and read-only flags are on, and the lookup names the thumbnail service alone,
- the extension registers exactly the three content types above, and
- neither signature carries `get-task-allow`.

It writes `dist/FoldPeek.zip` and `dist/FoldPeek.zip.sha256`, replacing the last ones, and prints the version and the checksum. The build log is `foldpeek-package.log` in `$TMPDIR`.

The script deletes the `Build` folder before it builds, so every package is built from nothing. It does not use `xcodebuild clean`, which refuses a folder that an earlier build did not mark as the build system's.

## Current state

As of 2026-12-24: version 2.0 (build 2), built with Xcode 27.3 on macOS 27.2.

**Verified**

- The Release build has no errors or warnings, and the 663 unit tests in 27 suites pass.
- `scripts/package.sh` passes every check it makes.
- In the real Quick Look panel, with the packaged app in `/Applications`: the index with its groups and footer, selecting a row, and the previews of plain text, CSV, PNG, SVG, PDF, MP4, XLSX, and a folder. Type names, dates, and sizes are in Simplified Chinese on a Mac whose first language is English. The options menu opens, and a setting it changes is kept in the extension's own container.
- The extension takes about 40 MB with one preview open and 52 to 57 MB after a dozen, with a peak of 173 MB, and uses no processor time when idle.

**Not verified**

- In the real panel: opening and revealing, the context menu, copying, double-click, Return and the arrow keys, dragging a row out, dragging the divider, playback, and a volume. They need a hand on the pointer and the keyboard. If the sandbox refuses to open a file, `EntryActions(isOpeningAvailable:)` should be passed `false`.
- macOS 13 to 26, a file in iCloud that is not downloaded, and whether the extension needs `com.apple.security.files.user-selected.read-only` at all.

**Known defects**

| Where | What |
| --- | --- |
| `PictureDecoder` | Nikon and Sony camera RAW is taken for plain TIFF: the preview is a tiny embedded thumbnail with a wrong size, or nothing. |
| `PictureDecoder` | The memory bound does not hold for developing camera RAW, for the extra channels of JPEG XL and OpenEXR, or for a large XMP packet, which is parsed with the header before any limit applies. |
| `ZipArchive` | The check on how far a DOCX or ODT inflates walks the directory by its size field. A field that is too short hides a part from the check. |
| `PropertyListReader` | A binary property list that refers to one wide container thousands of times takes seconds to minutes, and cancelling does not stop it. |
| `RichDocumentReader` | Type enlarged to 9 points keeps the line height set for its original size, so lines of fine print overlap. |
| `DirectoryScanner` | In a folder of more than 50,000 entries the 2,000 rows shown are not the first 2,000 in the chosen order, though the footer says so. |
| `DirectoryScanner` | A Finder alias named like a document gives other files of that extension the wrong kind, which shows when sorting by kind. |
| `DirectoryScanner` | On a volume that tells precomposed from decomposed names apart, such as NFS, a file with a precomposed accent, kana, or Hangul in its name is listed but cannot be found. |
| `DirectoryScanner` | A folder replaced by a named pipe after it was listed is read forever. |
| `IndexModel` | A link that takes the place of a parent folder, not of the folder itself, is followed. |
| `IndexModel` | `loadAllChildren` stops only after every read under way returns. Folders opened one by one are shut after hidden files are switched. |
| `EntryActions` | `.m3u`, `.m3u8`, and `.asx` playlists count as documents for double-click. |
| `FoldPeekTests` | `IndexModelTests` and `ThumbnailProviderTests` wait on timing and fail on a heavily loaded Mac. |

**Not done**

- No pass for weight: what loading AVFoundation and PDFKit costs before a recording or a PDF is selected is not measured.
- No sweep for unused code beyond what each change removed, and no fuzzing for hangs or crashes.

## Future directions

Neither of these is built:

- **Previewing inside archives**, ZIP first. `ZipArchive` reads entries by name for document containers only; listing an arbitrary archive, and other formats, need bounds and a threat model of their own.
- **An icon or grid view** of the index beside the list, drawing on the same `IndexModel`.
