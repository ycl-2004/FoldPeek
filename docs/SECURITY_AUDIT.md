# FoldPeek security audit

Audit date: 2026-12-24, for version 2.0 (build 2)

## Scope

This audit covers the source, entitlements, Xcode project, and manual packaging
flow checked into this repository. It describes FoldPeek's current security
properties; it does not claim that an arbitrary binary was built from this
source.

FoldPeek consists of:

- A sandboxed SwiftUI host that explains how to enable the extension and, on a
  click, opens System Settings.
- A sandboxed Quick Look extension registered for folders and volumes.
- Apple frameworks only: AppKit, Foundation, Uniform Type Identifiers, ImageIO,
  PDFKit, AVFoundation, AVKit, QuickLookThumbnailing, and the system's
  compression libraries.
- No package-manager dependencies or vendored executables.

## Trust boundaries

Finder provides the selected directory URL to the Quick Look extension. The
extension obtains security-scoped, read-only access while its preview panel is
alive and releases that access from `deinit`.

Names, metadata, text bytes, image bytes, recordings, Markdown, PDF pages,
workbook cells, and document bodies are untrusted input. The UI displays them
but must not treat them as commands, URLs to follow, or paths to open.

A file's contents are read when it is selected. Two things are read without
being chosen one by one: opening a folder selects its readme, or else its first
previewable file, and image files whose rows are in view are decoded for their
thumbnails.

Several of the readers are Apple's rather than this project's. AppKit reads
Word, RTF, and OpenDocument files, ImageIO reads pictures, PDFKit reads PDF, and
AVFoundation reads recordings, all in this process. The system thumbnail service
renders every remaining format out of process, in Apple's own sandbox, and
returns a bitmap. No file is given a say in which reader it gets; see
[File preview handling](#file-preview-handling).

## Enforced capabilities

The host entitlement file contains only:

- `com.apple.security.app-sandbox`

The preview extension contains three:

- `com.apple.security.app-sandbox`
- `com.apple.security.files.user-selected.read-only`
- `com.apple.security.temporary-exception.mach-lookup.global-name`, naming the
  single service `com.apple.quicklook.ThumbnailsAgent`

The mach-lookup exception exists because an app extension's sandbox is stricter
than an app's and denies the XPC connection `QLThumbnailGenerator` requires:
every request fails with `NSXPCConnectionInvalid` (4099) before a file is ever
considered. It names one Apple service, grants no network access, and does not
widen the file access above.

The extension's `Info.plist` registers only `public.folder`,
`public.directory`, and `public.volume`.

Neither executable imports a networking, subprocess, AppleScript, WebKit, or
regular-expression interface, in either architecture. The check is in the
[verification checklist](#verification-checklist).

The repository and the Xcode project contain no network entitlement, Apple
Events, automation, accessibility, broad filesystem access, login item,
LaunchAgent, URL scheme, or shell-script build phase, and should remain free of
them.

## What leaves the panel

FoldPeek has no code that changes, moves, renames, or deletes a file, and the
extension's file access is read-only. Apart from what the thumbnail service is
asked to draw, a file or a fact about it leaves the panel in these ways only,
each of them on the reader's own action:

- **Copy.** **拷贝** and Command-C put the file's URL on the clipboard, **拷贝名称**
  and **拷贝路径** put text there. The clipboard is written, never read.
- **Drag.** An entry can be dragged out, with copying as the only operation
  offered. The panel accepts no drops.
- **Open and reveal.** `EntryActions` asks `NSWorkspace` to open an entry or to
  show it in Finder. macOS decides whether the extension's sandbox may do so; a
  refusal is reported in the panel, and nothing is opened.

Double-click and Return start a request to open only for what is known to be a
document. The list is an allowlist: plain text, RTF, PDF, HTML, data formats,
images, recordings, spreadsheets, presentations, and other composite documents.
Executables and scripts are ruled out before it is consulted, Office files with
macros among them. A file that names its own application through the
`com.apple.LaunchServices.OpenWith` attribute is refused as well, because an
archive can carry that attribute along with the file. **打开** in the context menu
opens whatever it is given, programs included, as Finder does.

Symbolic links and Finder aliases are never opened, and no application is looked
up for them. They can be copied, dragged, and revealed as themselves. An entry's
kind is checked again at the moment of the action, since the listing may be out
of date.

The host opens one fixed address, the Quick Look extension list in System
Settings, or the System Settings app if that fails. No other address is opened
anywhere, and none is ever taken from a file.

## What is stored

The extension stores seven settings in its own sandbox container: sort key, sort
direction, folders first, hidden files, text size, row height, and the divider's
position. It stores no path, file name, filter text, or history. Thumbnails are
held in memory only.

Failures are written to the unified log of this Mac under the subsystem
`com.yichenlin.foldpeek`. An entry holds the stage, the broad category of the
file, and the error's domain and code, and no name, extension, or contents.

## Directory handling

`DirectoryScanner` coordinates a read and scans one directory level at a
time. Enumeration skips package descendants and subdirectory descendants, and
hidden files unless the reader has chosen to see them. A sub-folder is read only
when the reader expands it, enters it, or asks for all folders to be expanded.
The last stops at the budgets below and passes over cloud folders whose contents
are not on this Mac.

Symbolic links are represented as entries but never treated as traversable
directories. The selected root is also rejected when it is a symbolic link.
Navigation cannot leave the previewed folder.

Hard bounds:

| Resource | Limit |
| --- | ---: |
| Entries listed per directory | 2,000 |
| Entries looked at per directory | 50,000 |
| Entries for the folder on show | 20,000 |
| Expansion depth below the folder on show | 8 levels |

The filter operates only on entries already in memory. Typing in it does not read
another directory. Its field has an editor of its own, whose menu offers cut,
copy, paste, and select all and nothing from the system's data detectors, and
which ignores a force click.

## File preview handling

Only regular files can enter the preview loaders. Symbolic links, directories,
sockets, FIFOs, and device nodes are refused. Every reader opens its file once
through `LocalFile`, which does not follow a link at the end of the path or wait
for the writer of a pipe, and checks the file it has open, so what was checked is
what is read. AVFoundation and the system thumbnail service open a path
themselves; for them the check comes right before.

**Text** is read through a bounded `FileHandle` operation, from the beginning or,
for a log, from the end. Its encoding is taken from a byte-order mark, tried as
UTF-8, or detected by Foundation. The text view is non-editable, imports no
graphics, and has automatic links, data detectors, and every other text check
turned off. HTML is shown as this kind of text.

**Images** are opened without following a link, checked on the open file, and
read whole, so the bytes that were checked are the bytes that are decoded. ImageIO
draws the first frame at a bounded edge length. Because it holds the frame at
full size while doing so, `PictureDecoder` works out that size from the header
first, and decodes large frames and camera RAW one at a time. The original
full-resolution image is not retained for display. Row thumbnails take the same
path.

**PDF** files are mapped from the checked file, up to the file-size cap, and
given to PDFKit as data. A
document that needs a password is refused: FoldPeek never prompts for one. The
view disables data detectors, and its delegate implements
`pdfViewWillClick(onLink:with:)` and `pdfViewOpenPDF(_:forRemoteGoToAction:)` as
empty methods, which is what prevents PDFKit from opening a link annotation's URL
or another PDF file — its default behaviour when no delegate claims the message.
The delegate is a dedicated object rather than the PDF view itself: PDFView
reading its own weak delegate during a scale change crashes on current macOS, so
FoldPeek never makes the view its own delegate.

**Word, RTF, and OpenDocument** files are read by `NSAttributedString` with
`.documentType` stated explicitly from the file extension. This is the security
control, not a convenience: without it, `NSAttributedString` infers the reader
from the bytes and can select the WebKit-backed HTML reader, which loads remote
resources. A DOCX or ODT is a ZIP package, and AppKit bounds none of what it
inflates, so its entries are added up first and the file is refused when they
come to too much. The result is stripped of links, tooltips, cursors,
attachments, outlines, and shadows, and re-typed into the project's own faces.

**Recordings** are opened by AVFoundation with every external media reference
forbidden, so a movie cannot send the player to another file or to a server. Text
is recognised before a recording is, which keeps a playlist of addresses away
from the player. A file must prove playable within a time limit; nothing plays by
itself, and the player offers no sharing, AirPlay, picture in picture, or Now
Playing entry.

**Binary property lists** are read whole under a size cap and written out as XML
under caps on text, string length, data length, and nesting, because a few
hundred bytes can describe a list that expands without end.

**Embedded page pictures.** Pages, Keynote, Numbers, and some Office files are ZIP
containers that already store a rendered picture of their first page. `ZipArchive`
reads the container's central directory once, capping its size, its entry count,
and every entry it records, and checks the length and CRC-32 of what it inflates.
`ContainerPreviewReader` then asks for that one picture by exact name and decodes
it as an image.

**Workbooks** are the one document kind the page image cannot serve: a
twenty-sheet file has nineteen sheets no picture of the first will ever show.
`WorkbookReader` therefore reads five kinds of entry — the workbook and its
relationships by fixed name, and the shared strings, styles, and worksheets those
relationships name inside the container — and turns cells into strings. All of
them draw on one budget for the whole workbook. No formula is evaluated, a
relationship to anything outside the container is ignored, and no cell's text is
ever treated as markup. CSV and TSV files become the same kind of table, within
the same limits.

Workbook XML is parsed with `XMLScanner`, a forward-only scanner written for this
purpose. It recognises elements, attributes, character data, CDATA, the five
predefined entities, and numeric references. It has no DTD support and defines no
entities, so a declared entity is never expanded and the expansion attacks a
general parser must defend against have nothing here to work on.

**Every remaining format** is handed to `QLThumbnailGenerator` as a URL. Only
`.thumbnail` is requested, never an icon representation, so a generic document
icon is never shown as though it were content. The request is cancelled after its
timeout, or when another file is selected, so a stuck service cannot hold the
pane.

| Resource | Limit |
| --- | ---: |
| Text bytes | 256 KB |
| Image file | 64 MB |
| Decoded image edge | 2,048 px |
| Image frame held while decoding | 256 MB |
| PDF file | 512 MB |
| Word/RTF/OpenDocument file | 32 MB |
| DOCX/ODT inflation beyond the file size | 16 MB |
| Characters laid out from a document | 400,000 |
| Binary property list file | 16 MB |
| Time for a recording to prove playable | 5 s |
| System page render file | 512 MB |
| System page render timeout | 8 s |
| Container entry inflated | 32 MB |
| Container central directory read | 8 MB |
| Container entries recorded | 8,192 |
| Workbook sheets | 64 |
| Workbook rows × columns per sheet | 400 × 32 |
| Workbook characters per cell | 240 |
| Whole workbook: inflated, XML read, cell text | 512, 64, 32 MB |
| Syntax-highlighted characters | 200,000 |
| Markdown-rendered characters | 200,000 |

[`DEVELOPMENT.md`](DEVELOPMENT.md#bounds) names the constant behind each limit.

## Inert rendering

`CodeHighlighter`, `MarkdownRenderer`, and `DelimitedTextReader` are forward-only
scanners over the already bounded string. They do not execute code, use a web
view, launch an application, or resolve a reference found in the file.

Rendered Markdown never emits a `.link` attribute or an `NSTextAttachment`. A
link shows its label, not its destination, and an image reference stays a
placeholder with its description. HTML is not interpreted; its tags are shown as
written.

The document and PDF surfaces hold the same line by a different means: they
inherit clickable content from Apple's readers and then take it away — link
attributes removed from the attributed string, link clicks swallowed in the PDF
view.

Text and PDF have context menus of FoldPeek's own, limited to copying, selecting,
and zooming, and ignore a force click. The system's menus and look-up lead to web
search, sharing, services, and contacts.

## Packaging

`scripts/package.sh` is manual and project-local. It builds a Universal 2
Release app, removes its debugging symbols, re-signs the host and extension with
the checked-in entitlements and the hardened runtime, and writes a ZIP plus
SHA-256 checksum. It refuses to do so if the signature, bundle identifiers,
architectures, entitlements, or registered content types differ from what this
document states, if `get-task-allow` is present, or if an executable names a
folder of the Mac that built it. [`DEVELOPMENT.md`](DEVELOPMENT.md#packaging) lists the checks.

The script does not install the app, modify `/Applications`, restart Finder,
register the extension, download a tool, or create a persistent hook. It
unregisters its own build copy from LaunchServices, so that Quick Look cannot
load that one in place of the installed extension.

The public build is ad-hoc signed and not notarized. Clearing quarantine is an
explicit trust decision, which `INSTALL.md` states before showing the command.

## Residual risks

- ImageIO, PDFKit, AVFoundation, AppKit's document readers, and macOS filesystem
  metadata parsing remain native parser surfaces, and all of them run in this
  process. An image is parsed as soon as its row is in view.
- The system thumbnail service runs out of process, but a file that reaches it
  is being parsed by whichever generator macOS has registered for that type,
  including third-party ones. What such a generator does with the file is outside
  FoldPeek's control.
- The mach-lookup exception is a hole in the sandbox, narrow but real: this
  extension may address one Apple service that a default app extension may not.
- `ZipArchive`, `XMLScanner`, `WorkbookReader`, `DelimitedTextReader`,
  `MarkdownRenderer`, and `CodeHighlighter` are hand-written parsers operating on
  untrusted input. Each is bounded on the dimensions the file controls, and the
  XML scanner cannot expand an entity by construction, but they are parser code
  and carry a parser's risk.
- AVFoundation and the thumbnail service are given a path that was checked a
  moment before. Something that swaps the file in between could have another one
  read, within the same sandbox and the same limits.
- A link that takes the place of a parent folder, rather than of the entry
  itself, is followed. A folder replaced by a named pipe after it was listed is
  read forever.
- The memory bound on pictures does not hold for every format: developing camera
  RAW, the extra channels of JPEG XL and OpenEXR, and a large XMP packet, which
  is parsed with the header before any limit applies, can each take more than the
  bound allows for.
- The check on how far a DOCX or ODT inflates walks the ZIP directory by its size
  field. A field that is too short hides a part from the check.
- A binary property list that refers to one wide container thousands of times
  takes seconds to minutes to convert, and that work cannot be interrupted.
- `.m3u`, `.m3u8`, and `.asx` playlists, which can hold nothing but server
  addresses, count as documents for double-click and Return.
- An opened document is in the hands of the application that opens it. The
  allowlist rests on the types macOS reports, which installed applications can
  add to.
- What is copied stays on the clipboard, where other applications can read it.
- FoldPeek refuses images and recordings that are in the cloud and not on this
  Mac. It does not check that for text, PDF, and documents, so selecting one can
  make macOS download it.
- A slow or remote volume can make an explicitly requested expansion pause.
  AppKit cannot be interrupted while it reads a document, so one document can
  delay the next.
- Adversarial names and text can still impose bounded layout and comparison work.
- The Markdown implementation is intentionally partial; unsupported syntax is
  displayed literally.
- An ad-hoc signature proves integrity after signing, not publisher identity.
- The project has no reproducible-build attestation, and its tests are run by
  hand rather than by CI. They run outside the sandbox, so they do not show what
  the sandbox permits.

## Verification checklist

- Parse the project with `xcodebuild -list -project FoldPeek.xcodeproj` and
  compare its internal workspace file with Xcode-generated project workspaces.
- Run the unit tests and build Release with signing disabled into temporary
  output directories. `README.md` has both commands.
- Run the manual packaging script and read the values it prints.
- Read the entitlements of an installed copy:

  ```bash
  codesign -d --entitlements - /Applications/FoldPeek.app
  codesign -d --entitlements - /Applications/FoldPeek.app/Contents/PlugIns/FoldPeekPreviewExtension.appex
  ```

- Look for interfaces the extension must not import. Nothing should be printed:

  ```bash
  nm -u -arch all /Applications/FoldPeek.app/Contents/PlugIns/FoldPeekPreviewExtension.appex/Contents/MacOS/FoldPeekPreviewExtension \
    | grep -E 'URLSession|URLConnection|CFNetwork|_socket$|_connect$|NSTask|posix_spawn|NSAppleScript|WebKit|WKWeb|RegularExpression'
  ```

- Scan tracked text for forbidden capabilities and stale project identities.
- Compare repository blobs and source blocks against any reference repository
  when provenance or source-independence is being assessed.
