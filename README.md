<p align="center">
  <img src="FoldPeekApp/Assets.xcassets/AppIcon.appiconset/icon_512x512@2x.png" alt="FoldPeek logo" width="120" height="120">
</p>

<h1 align="center">FoldPeek</h1>

<p align="center">
  <strong>Browse a folder as a read-only paper index directly inside Finder Quick Look.</strong>
</p>

<p align="center">
  <a href="https://github.com/ycl-2004/FoldPeek/releases/latest"><img src="https://img.shields.io/github/v/release/ycl-2004/FoldPeek?label=release&color=111111" alt="Latest release"></a>
  <a href="https://github.com/ycl-2004/FoldPeek/releases"><img src="https://img.shields.io/github/downloads/ycl-2004/FoldPeek/total?label=downloads&color=111111" alt="Total downloads"></a>
  <img src="https://img.shields.io/badge/macOS-13.0%2B-111111?logo=apple&logoColor=white" alt="macOS 13.0 or later">
  <img src="https://img.shields.io/badge/Mac-Universal%202-111111?logo=apple&logoColor=white" alt="Universal app for Apple Silicon and Intel">
  <img src="https://img.shields.io/badge/Swift-SwiftUI%20%C2%B7%20AppKit-F05138?logo=swift&logoColor=white" alt="Built with SwiftUI and AppKit">
  <a href="LICENSE"><img src="https://img.shields.io/badge/license-MIT-111111" alt="MIT License"></a>
</p>

<p align="center">
  <a href="https://github.com/ycl-2004/FoldPeek/releases/latest/download/FoldPeek.zip"><strong>⬇ Download for macOS</strong></a>
  ·
  <a href="https://github.com/ycl-2004/FoldPeek/releases">Releases</a>
  ·
  <a href="#features">Features</a>
  ·
  <a href="#privacy-and-security">Privacy &amp; security</a>
  ·
  <a href="#build-from-source">Build from source</a>
  ·
  <a href="#license">License</a>
  ·
  <a href="README.zh-TW.md">繁體中文</a>
</p>

Select a folder in Finder and press **Space**. FoldPeek replaces the
plain folder preview with a bounded, expandable index and an inspector for text,
code, Markdown, tables, PDF, Word documents, images, sound, and video. You can
sort and filter the index, walk into sub-folders and back, and copy or drag
files out. It all happens inside Quick Look—there is no separate file-manager
window to keep open.

FoldPeek changes nothing in the folders it shows. It performs no network
requests, runs no external tools, and has no command that deletes, renames, or
moves a file. The host app exists only to explain how to enable the Quick Look
extension.

> **Distribution status:** the public Universal 2 build is ad-hoc signed and not
> Apple-notarized. macOS therefore requires explicit trust on first launch. It
> supports Apple Silicon and Intel Macs; the complete source remains available
> for review and local builds.

## Quick start

1. **[Download `FoldPeek.zip`](https://github.com/ycl-2004/FoldPeek/releases/latest/download/FoldPeek.zip)**
   and unzip it.
2. Move `FoldPeek.app` to `/Applications`.
3. Clear the quarantine flag—the public build is ad-hoc signed, not notarized:

   ```bash
   xattr -dr com.apple.quarantine /Applications/FoldPeek.app
   ```

4. In System Settings, open the list of **Quick Look** extensions and enable
   **FoldPeek**. The FoldPeek app has a button that takes you to System Settings.

   | macOS | Where the list is |
   | --- | --- |
   | 15 and later | **System Settings → General → Login Items & Extensions → Quick Look** |
   | 13 and 14 | **System Settings → Privacy & Security → Extensions → Quick Look** |

5. In the same list, turn off any other extension that previews folders. With
   more than one enabled, macOS decides which of them draws a folder.
6. Select a folder in Finder and press **Space**.

### System requirements

- macOS 13.0 or later
- Apple Silicon (`arm64`) or Intel (`x86_64`) Mac
- No account, package dependency, or network connection required at runtime

## Why FoldPeek

- **Stay in Finder.** Inspect a directory without opening another window or
  losing the file you already selected.
- **Nothing destructive.** The extension has user-selected read-only file access
  and contains no rename, delete, move, or trash path. Copying a file or
  dragging it out leaves the original where it is.
- **Load only what you ask for.** The first level appears immediately;
  sub-folders are read only when you open them, and filtering never triggers a
  directory read.
- **Treat source as source.** Code uses a bounded, single-pass syntax scanner;
  Markdown uses an inert in-process renderer rather than HTML or a document
  engine.
- **Never guess a document reader.** Word, RTF, and OpenDocument files name the
  exact AppKit reader to use, so no file can steer itself into the HTML path.
  Formats FoldPeek cannot read are drawn by Apple's own thumbnail service, out
  of process, rather than parsed here.
- **Keep hostile inputs bounded.** Directory enumeration, tree size, preview
  bytes, inflated archives, decoded image memory, syntax coloring, and Markdown
  layout all have hard limits in code.

## Features

Labels are quoted as they appear in the interface, with a translation.

**Folder index**

- Groups the folder's own contents by kind — folders, symbolic links,
  documents, sheets, slides, images, video, audio, code, text, data, archives,
  and everything else — each under a headed rule in its own colour. Clicking a
  heading folds its group.
- Prints a legend of the groups present, with their counts, which doubles as a
  jump target for reaching a group without scrolling to it.
- Marks each row with an extension chip in its category's colour, and image rows
  with a thumbnail, followed by the modification date and size where there is
  room for them.
- Expands a sub-folder in place, or enters it so that it fills the index. A path
  bar shows where you are, down from the folder you previewed; back, forward,
  and up move along it and never leave that folder.
- Filters by name across everything already read, at any depth, and reveals the
  matching paths.
- Opens on the folder's readme if it has one, and otherwise on the first file
  FoldPeek can show.
- Shows symbolic links as entries and never follows them.

The options button (**显示选项**) beside the filter holds the rest:

| Setting | Choices |
| --- | --- |
| Sort by | name (**按名称**), modification date (**按修改日期**), size (**按大小**), or kind (**按种类**); ascending or descending |
| Folders first (**文件夹排在前面**) | on or off, within an expanded folder |
| Hidden files (**显示隐藏文件**) | off or on |
| Text size (**文字大小**) | 75 % to 200 % |
| Row height (**行高**) | compact, regular, or relaxed |
| Whole tree | expand all folders (**展开全部文件夹**), collapse all folders (**折叠全部文件夹**) |

**File inspector**

- Shows kind, size, modification date, and path, with the header badge carrying
  the item's category colour.
- **Text** in UTF-8, UTF-16, UTF-32, and common older encodings such as GB 18030
  and Big5; any encoding but UTF-8 is named beside the file's details. A `.log`
  file over the limit is shown from its end, any other from its beginning.
- **Code** with line numbers, indentation guides, syntax colors, and
  bracket-depth colors, for 35 languages and configuration formats. HTML is
  shown as source and never rendered.
- **Markdown** laid out from a safe subset: front matter, headings, lists and
  task lists, tables, quotes, emphasis, strikethrough, rules, and fenced or
  indented code. A link shows its label, an image a placeholder with its
  description, and an HTML tag stays as written; none of them loads anything.
- **CSV and TSV** as ruled tables, with a toggle to the source. The fields are
  shown as written; no number, date, or formula is interpreted.
- **Excel workbooks** (`.xlsx`, `.xlsm`) as ruled tables, with a tab per sheet
  and a toggle between the page image, when there is one, and the data. A formula
  shows the result the file saved, or else itself, and is never evaluated.
- **PDF** through PDFKit, all pages, with links disarmed so a click never opens a
  browser. A locked PDF is refused without asking for a password.
- **Word** (`.doc`, `.docx`), RTF, and OpenDocument text re-typed onto the paper
  surface, keeping structure and dropping the document's own fonts, links, and
  pictures.
- **Images** decoded through ImageIO to at most 2,048 px. An animation shows its
  first frame and says how many there are.
- **Sound and video** in Apple's inline player. Nothing plays until you press
  play, and choosing another file stops it.
- **Binary property lists** written out as XML.
- **Pages, Keynote, Numbers, and some Office files** as the first-page picture
  they already carry inside them, read in process and without a document parser.
- **Everything else** — PowerPoint, legacy Office, SVG, recordings macOS cannot
  play — as the picture Apple's thumbnail service draws of it, which needs one
  named sandbox exception, listed [below](#privacy-and-security). Without such a
  picture, an SVG is shown as its source, and for any other file the panel says
  why there is none.

**Actions**

- The context menu of a row offers **进入此文件夹** (enter this folder),
  **打开** (open), **打开方式** (open with), **在访达中显示** (reveal in Finder),
  **拷贝** (copy the file), **拷贝名称** (copy its name), and **拷贝路径** (copy
  its path).
- Dragging a row out of the panel copies the file to where you drop it. Nothing
  can be dropped into the panel.
- Double-click and **Return** open documents only. Scripts, installers, disk
  images, archives, Office files with macros, and unknown types are refused with
  an explanation, because an easy slip must not start a program; **打开** in the
  context menu still opens them. Links and Finder aliases are never opened.
- Opening and revealing are requests to macOS, which decides whether a sandboxed
  Quick Look panel may make them; a refusal is explained under the index, and
  the file can still be copied or dragged out.

**Paper interface**

- Fixed cream paper, wine identity accents, denim structure, serif prose, and
  monospaced technical details.
- Resizable index and content panes inside the Quick Look panel.
- A deliberately fixed light palette rather than automatic Dark Mode styling.

### Mouse and keyboard

| Input | Effect |
| --- | --- |
| Click a folder row | Expand or collapse it |
| Double-click a folder, or **Return** | Enter it |
| Double-click a document, or **Return** | Open it in its default application |
| **⌘[** · **⌘]** · **⌘↑** | Back · forward · up one folder |
| **⌘F** | Go to the filter |
| **Return** or **↓** in the filter | Move to the list |
| **Esc** | Clear the filter; in the list with no filter set, close the panel |
| **⌘C** in the list | Copy the selected file |

**Space** stays with Quick Look, which closes the panel.

## How it works

```text
Finder selection
      │
      ▼
Quick Look Extension
      │
      ├── bounded one-level directory enumeration
      ├── lazy expandable index + in-memory filter
      └── capped preview of the selected file + metadata
```

The extension registers only `public.folder`, `public.directory`, and
`public.volume`, so it previews folders and mounted volumes. It holds
security-scoped access while the preview panel is alive because file and
sub-folder reads happen after the initial preview request, then releases that
access when the panel goes away.

## Privacy and security

FoldPeek has no accounts, analytics, advertising, telemetry, update service, or
runtime network access. It does not store folder listings, file names, paths, or
previewed contents. It remembers seven display settings between panels: sort
key, sort direction, folders first, hidden files, text size, row height, and the
position of the divider. They are kept in the extension's own sandbox container.

The checked-in entitlements are intentionally small:

| Target | Entitlement | Why |
| --- | --- | --- |
| Host app | `com.apple.security.app-sandbox` | Runs in the App Sandbox |
| Quick Look extension | `com.apple.security.app-sandbox` | Runs in the App Sandbox |
| Quick Look extension | `com.apple.security.files.user-selected.read-only` | Reads what you preview; cannot write it |
| Quick Look extension | `com.apple.security.temporary-exception.mach-lookup.global-name` | Reaches one service, `com.apple.quicklook.ThumbnailsAgent`, which draws the pages FoldPeek cannot |

These are the limits you may notice. All are fixed and enforced in source:

| Bound | Limit |
| --- | ---: |
| Entries listed per folder | 2,000 |
| Entries read in all for the folder on show | 20,000 |
| Expansion depth below the folder on show | 8 levels |
| Text read per file | 256 KB |
| Table rows, columns, and characters per cell | 400 × 32 × 240 |
| Sheets per workbook | 64 |
| Image file accepted | 64 MB |
| Decoded image edge | 2,048 px |
| PDF file accepted | 512 MB |
| Word/RTF/OpenDocument file accepted | 32 MB |
| Characters laid out from a document | 400,000 |
| Binary property list accepted | 16 MB |
| Characters syntax-colored or laid out as Markdown | 200,000 |
| System page render | 512 MB, 8 s |

The entry and depth limits start afresh in each folder you enter. The index and
the inspector say when something was left out.
[`docs/DEVELOPMENT.md`](docs/DEVELOPMENT.md#bounds) has the full list, with the
constant behind each limit, and [`docs/SECURITY_AUDIT.md`](docs/SECURITY_AUDIT.md)
has the trust boundaries, enforced capabilities, verification checklist, and
residual risks.

## Downloads

The [latest release](https://github.com/ycl-2004/FoldPeek/releases/latest) carries two files:

| Artifact | Purpose |
| --- | --- |
| `FoldPeek.zip` | Ad-hoc signed Universal 2 app for macOS 13.0 or later |
| `FoldPeek.zip.sha256` | SHA-256 checksum for download verification |

Verify the download from the directory containing both files:

```bash
shasum -a 256 -c FoldPeek.zip.sha256
```

## FAQ

<details>
<summary>Why do I still see another folder preview?</summary>

Either FoldPeek is turned off, or another folder-preview extension is turned on
as well. Check both in the list of Quick Look extensions; see
[Quick start](#quick-start) for where it is.

</details>

<details>
<summary>Why does the filter ignore files inside a folder I have not opened?</summary>

The filter is deliberately limited to entries already read. A keystroke never
walks the directory tree, so filtering cannot bypass the depth and item budgets
or cause unexpected disk activity. **展开全部文件夹** (expand all folders) reads
the tree first, within those budgets.

</details>

<details>
<summary>Why do the arrow keys switch Finder selections instead of moving through the index?</summary>

Quick Look leaves the arrow keys to Finder, which changes its selection with
them. The index moves with them only while its list has the keyboard focus.

</details>

<details>
<summary>How do I uninstall FoldPeek?</summary>

Turn off **FoldPeek** in the list of Quick Look extensions, then move
`FoldPeek.app` to the Trash. FoldPeek installs no helper, LaunchAgent, or login
item. What remains is the pair of sandbox containers macOS keeps for the app and
its extension, the second of which holds the display settings. To remove them
too, move `com.yichenlin.foldpeek` and `com.yichenlin.foldpeek.preview` in
`~/Library/Containers` to the Trash; Finder may show them under the app's name.

</details>

<details>
<summary>Can I send someone a built copy?</summary>

Share the zip from the
[latest release](https://github.com/ycl-2004/FoldPeek/releases/latest) together
with [`INSTALL.md`](INSTALL.md), which is written in Simplified Chinese. The
build is ad-hoc signed and not notarized, so the recipient must explicitly trust
it and clear macOS quarantine before opening it.

</details>

## Build from source

<details>
<summary>Requirements, build verification, tests, and signing notes</summary>

Requirements:

- Xcode 16 or later, for the folder-based targets of the project
- macOS 14.0 or later to run the unit tests; the app itself runs on macOS 13.0
- No Swift Package Manager dependencies
- No configured Apple Developer Team in the shared project

Open `FoldPeek.xcodeproj`, choose the `FoldPeek` scheme and **My
Mac**, then build or run. If Xcode requests signing configuration, choose your
own Team or use the unsigned verification command below.

Verify a Release build without a signing identity:

```bash
xcodebuild -project FoldPeek.xcodeproj \
  -scheme FoldPeek \
  -configuration Release \
  -destination 'platform=macOS' \
  -derivedDataPath /tmp/FoldPeekDerivedData \
  SYMROOT=/tmp/FoldPeekBuild \
  OBJROOT=/tmp/FoldPeekIntermediates \
  CODE_SIGNING_ALLOWED=NO \
  build
```

Run the unit tests, which never launch the app:

```bash
xcodebuild test -project FoldPeek.xcodeproj \
  -scheme FoldPeekTests \
  -destination 'platform=macOS' \
  -derivedDataPath /tmp/FoldPeekDerivedData \
  SYMROOT=/tmp/FoldPeekBuild \
  OBJROOT=/tmp/FoldPeekIntermediates \
  CODE_SIGNING_ALLOWED=NO
```

`scripts/package.sh` is the manual packaging script. It makes a clean Universal 2
Release build, removes its debugging symbols, re-signs the host and extension
with the repository entitlements,
refuses to continue unless the result is exactly what this document describes,
and writes `dist/FoldPeek.zip` and `dist/FoldPeek.zip.sha256`.
[`docs/DEVELOPMENT.md`](docs/DEVELOPMENT.md#packaging) lists its checks.

</details>

## Project layout

- `FoldPeekApp/` — SwiftUI onboarding host, app entitlements, and visual assets.
- `FoldPeekPreviewExtension/` — Quick Look controller, index, actions, settings, and every preview surface.
- `Shared/` — file formats, bounded directory and file reading, and the ZIP, XML, CSV, property-list, and workbook readers.
- `FoldPeekTests/` — unit tests for the two folders above.
- `FoldPeek.xcodeproj/` — the three-target Xcode project.
- `docs/DEVELOPMENT.md` — architecture, invariants, bounds, verification, and packaging.
- `docs/SECURITY_AUDIT.md` — current trust boundaries, capabilities, and residual risks.
- `scripts/package.sh` — manual ad-hoc packaging for direct sharing.
- `artwork/` — source artwork used to generate the checked-in app icon set.

## Versioning and releases

`MARKETING_VERSION` and `CURRENT_PROJECT_VERSION` in
`FoldPeek.xcodeproj/project.pbxproj` are the version sources of truth for all
targets. The source is version `2.0 (build 2)`; the FoldPeek app shows the
version of an installed copy.

Public releases use three-part tags, `v2.0.0` for version 2.0, attach stable `FoldPeek.zip` and
`FoldPeek.zip.sha256` filenames, and state their signing and notarization status
explicitly.

## Known limitations

- Ad-hoc packages are not Apple-notarized and require manual trust on another Mac.
- The filter covers only entries already read into the current preview panel.
- The paper palette is intentionally light and does not follow Dark Mode.
- The interface is in Simplified Chinese only, whatever language the Mac uses.
  That includes the words macOS supplies, such as file types, dates, and sizes.
- Workbooks show values, dates, and percentages; other number formats, charts,
  and cell styling are not reproduced.
- Animated images show their first frame only.
- Archives are listed as files; their contents are not shown.
- All limits are fixed and cannot be changed in the interface.
- There is no CI workflow; the tests and the packaging script are run by hand.

## Future directions

Neither of these exists yet:

- **Previewing inside archives**, such as ZIP files, without unpacking them.
- **An icon or grid view** of the index, beside the list.

## License

FoldPeek is copyright © 2026 YC and available under the [MIT License](LICENSE).
