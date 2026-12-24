import AppKit
import UniformTypeIdentifiers

/// Everything FoldPeek knows about a file from its name alone.
///
/// This is the only place that lists extensions and well-known file names. The
/// index, the loader, the highlighter, and the Markdown renderer all ask here,
/// so adding a format means adding one row.
///
/// A row says what a file is taken for, not that it may be opened. Whether the
/// file is a regular one, how much of it is read, and whether its bytes are
/// text is decided by `FilePreviewLoader`, from the file itself.
struct FileFormat {
    /// The group the index files it under.
    let category: FileCategory
    /// The type's proper name, where macOS has none or a wrong one; see
    /// `kind(ofFileNamed:contentType:systemDescription:isText:)`.
    let typeName: String?
    /// How its source is coloured.
    let language: CodeLanguage?
    /// The exact reader AppKit must use for a word-processing document.
    ///
    /// The reader is always stated here and never inferred. Letting
    /// `NSAttributedString` sniff the bytes lets it fall into the HTML reader,
    /// which is WebKit-backed and would load remote resources.
    let documentType: NSAttributedString.DocumentType?
    /// A ZIP container that may carry a picture of its own first page.
    let embedsPreview: Bool
    /// A workbook whose sheets `WorkbookReader` can read.
    let isWorkbook: Bool
    /// Text laid out by `MarkdownRenderer`.
    let isMarkdown: Bool
    /// What stands between the fields of a file `DelimitedTextReader` can read.
    let separator: DelimitedTextReader.Separator?
    /// Text whose last lines matter most. Over the read limit it is shown from
    /// its end, where everything else is shown from its beginning.
    let showsEnd: Bool

    private init(
        _ category: FileCategory,
        _ typeName: String? = nil,
        language: CodeLanguage? = nil,
        documentType: NSAttributedString.DocumentType? = nil,
        embedsPreview: Bool = false,
        isWorkbook: Bool = false,
        isMarkdown: Bool = false,
        separator: DelimitedTextReader.Separator? = nil,
        showsEnd: Bool = false
    ) {
        self.category = category
        self.typeName = typeName
        self.language = language
        self.documentType = documentType
        self.embedsPreview = embedsPreview
        self.isWorkbook = isWorkbook
        self.isMarkdown = isMarkdown
        self.separator = separator
        self.showsEnd = showsEnd
    }

    // MARK: - Lookup

    /// The format of a file by its whole name, as for `Makefile` or `.zshrc`,
    /// and by its extension otherwise. Nil for a name the table does not list.
    static func of(fileName: String) -> FileFormat? {
        byName[fileName.lowercased()] ?? of(pathExtension: (fileName as NSString).pathExtension)
    }

    fileprivate static func of(pathExtension: String) -> FileFormat? {
        byExtension[pathExtension.lowercased()]
    }

    // MARK: - Kind

    /// What to call a file.
    ///
    /// The interface speaks Simplified Chinese, and so does macOS to a bundle
    /// that declares it, as FoldPeek's do. A type is therefore called what macOS
    /// calls it, and the table names a type only where macOS cannot: it does not
    /// declare one of the row's extensions, or takes it for something else, as
    /// `.ts` for a video stream. Such a name is the format's own, `Rust` or
    /// `SQLite`, never a description, so it needs no translation. It holds for
    /// the whole row and on every Mac, whatever an installed app says instead.
    ///
    /// Finder's description of the file comes last. It is worded by the app that
    /// opens the file, in the languages that app has: `Swift Source`.
    ///
    /// - Parameters:
    ///   - systemDescription: Finder's description.
    ///   - isText: whether the file's bytes are text, or nil when they have not
    ///     been looked at and only the name can speak for them.
    static func kind(
        ofFileNamed fileName: String,
        contentType: UTType?,
        systemDescription: String?,
        isText: Bool? = nil
    ) -> String {
        // The name of a folder or a link says nothing about what it is.
        let isFile = contentType?.conforms(to: .data) ?? true
        let format = isFile ? of(fileName: fileName) : nil

        // A source file's name does not hold for bytes that are no text.
        if let format, let typeName = format.typeName, format.language == nil || isText != false {
            return typeName
        }

        // The executable bit is all macOS knows of a file without an extension.
        let isUnknown = contentType.map {
            $0.isDynamic || $0 == .data || ($0 == .unixExecutable && format != nil)
        } ?? true
        let isPlainText = isUnknown && (isText ?? (format?.category == .text))
        let type = isPlainText ? .plainText : isUnknown ? nil : contentType
        return type?.localizedDescription ?? systemDescription ?? "项目"
    }

    // MARK: - Table

    /// The names, in lower case, that share one format.
    private typealias Row = (names: [String], format: FileFormat)

    /// A name listed twice is a mistake in the table, and traps on first use.
    private static func index(_ rows: [Row]) -> [String: FileFormat] {
        Dictionary(uniqueKeysWithValues: rows.flatMap { row in row.names.map { ($0, row.format) } })
    }

    /// Well-known files that carry no extension.
    private static let byName = index([
        (["readme", "license", "licence", "copying", "notice", "authors", "contributors",
          "changelog", "changes", "news", "install", "todo"], FileFormat(.text)),
        (["makefile", "gnumakefile"], FileFormat(.code, "Makefile", language: .makefile)),
        (["justfile"], FileFormat(.code, "Justfile", language: .makefile)),
        (["dockerfile", "containerfile"], FileFormat(.code, "Dockerfile", language: .dockerfile)),
        (["rakefile", "gemfile", "podfile", "brewfile", "vagrantfile"],
         FileFormat(.code, "Ruby", language: .ruby)),
        (["jenkinsfile"], FileFormat(.code, "Groovy", language: .groovy)),
        (["procfile"], FileFormat(.code, "Procfile", language: .yaml)),
        ([".zshrc", ".zshenv", ".zprofile", ".zlogin", ".bashrc", ".bash_profile", ".profile"],
         FileFormat(.code, "Shell", language: .shell)),
        ([".vimrc"], FileFormat(.code, "Vim Script", language: .vim)),
        ([".env", ".gitignore", ".gitconfig", ".editorconfig", ".npmrc"],
         FileFormat(.data, language: .ini))
    ])

    private static let byExtension = index([
        // Documents
        (["pdf", "rtfd", "epub"], FileFormat(.document)),
        (["mobi"], FileFormat(.document, "MOBI")),
        (["azw3"], FileFormat(.document, "AZW3")),
        (["wpd"], FileFormat(.document, "WordPerfect")),
        (["djvu"], FileFormat(.document, "DjVu")),
        (["rtf"], FileFormat(.document, documentType: .rtf)),
        (["doc"], FileFormat(.document, documentType: .docFormat)),
        (["docx"], FileFormat(.document, documentType: .officeOpenXML, embedsPreview: true)),
        (["odt"], FileFormat(.document, documentType: .openDocument, embedsPreview: true)),
        (["pages"], FileFormat(.document, embedsPreview: true)),
        (["tex"], FileFormat(.document, "TeX")),

        // Spreadsheets
        (["xls"], FileFormat(.spreadsheet)),
        (["xlsx", "xlsm"], FileFormat(.spreadsheet, embedsPreview: true, isWorkbook: true)),
        (["numbers", "ods"], FileFormat(.spreadsheet, embedsPreview: true)),
        (["csv"], FileFormat(.spreadsheet, separator: .comma)),
        (["tsv", "tab"], FileFormat(.spreadsheet, "TSV", separator: .tab)),

        // Presentations
        (["ppt"], FileFormat(.presentation)),
        (["pptx", "ppsx", "key", "odp"], FileFormat(.presentation, embedsPreview: true)),

        // Pictures, video, and sound
        (["png", "jpg", "jpeg", "gif", "heic", "heif", "webp", "tif", "tiff", "bmp", "ico", "icns",
          "psd", "ai", "raw", "cr2", "nef", "dng", "arw", "avif"], FileFormat(.image)),
        (["jfif"], FileFormat(.image, "JPEG")),
        (["svg"], FileFormat(.image, language: .html)),
        (["mp4", "mov", "m4v", "avi", "webm", "flv", "wmv", "mpg", "mpeg", "3gp"], FileFormat(.video)),
        (["mkv"], FileFormat(.video, "Matroska")),
        (["prores"], FileFormat(.video, "Apple ProRes")),
        (["mp3", "wav", "aiff", "aif", "flac", "aac", "m4a", "ogg", "opus", "wma", "mid", "midi", "caf"],
         FileFormat(.audio)),

        // Code
        (["swift"], FileFormat(.code, language: .swift)),
        (["c", "h", "cc", "cpp", "cxx", "hpp", "m", "mm", "php"], FileFormat(.code, language: .c)),
        (["cs"], FileFormat(.code, "C#", language: .c)),
        (["java"], FileFormat(.code, language: .java)),
        (["groovy"], FileFormat(.code, "Groovy", language: .groovy)),
        (["kt", "kts"], FileFormat(.code, "Kotlin", language: .kotlin)),
        (["scala"], FileFormat(.code, "Scala", language: .kotlin)),
        (["go"], FileFormat(.code, "Go", language: .go)),
        (["rs"], FileFormat(.code, "Rust", language: .rust)),
        (["dart"], FileFormat(.code, "Dart", language: .dart)),
        (["js", "mjs", "cjs", "jsx"], FileFormat(.code, "JavaScript", language: .javascript)),
        (["ts", "tsx"], FileFormat(.code, "TypeScript", language: .javascript)),
        (["py", "pyw"], FileFormat(.code, "Python", language: .python)),
        (["rb"], FileFormat(.code, language: .ruby)),
        (["pl"], FileFormat(.code, language: .perl)),
        (["lua"], FileFormat(.code, "Lua", language: .lua)),
        (["r"], FileFormat(.code, "R", language: .r)),
        (["ex", "exs"], FileFormat(.code, "Elixir", language: .elixir)),
        (["erl"], FileFormat(.code, "Erlang", language: .erlang)),
        (["hs"], FileFormat(.code, "Haskell", language: .haskell)),
        (["clj"], FileFormat(.code, "Clojure", language: .clojure)),
        (["el"], FileFormat(.code, "Emacs Lisp", language: .elisp)),
        (["vim"], FileFormat(.code, "Vim Script", language: .vim)),
        (["sh", "bash", "zsh", "fish", "command"], FileFormat(.code, "Shell", language: .shell)),
        (["ps1"], FileFormat(.code, "PowerShell", language: .powershell)),
        (["bat", "cmd"], FileFormat(.code, "Batch", language: .batch)),
        (["sql"], FileFormat(.code, "SQL", language: .sql)),
        (["html", "htm"], FileFormat(.code, language: .html)),
        (["vue"], FileFormat(.code, "Vue", language: .vue)),
        (["svelte"], FileFormat(.code, "Svelte", language: .vue)),
        (["css"], FileFormat(.code, language: .css)),
        (["scss", "sass"], FileFormat(.code, "Sass", language: .scss)),
        (["less"], FileFormat(.code, "Less", language: .scss)),

        // Text
        (["md", "markdown", "mdown", "mkd", "mdx"], FileFormat(.text, "Markdown", isMarkdown: true)),
        (["txt", "text", "nfo", "readme", "license"], FileFormat(.text)),
        (["rst"], FileFormat(.text, "reStructuredText")),
        (["org"], FileFormat(.text, "Org")),
        (["log"], FileFormat(.text, showsEnd: true)),

        // Data
        (["json", "geojson"], FileFormat(.data, language: .json)),
        (["jsonc", "json5"], FileFormat(.data, "JSON", language: .json)),
        (["ipynb"], FileFormat(.data, "Jupyter Notebook", language: .json)),
        (["yaml", "yml"], FileFormat(.data, language: .yaml)),
        (["toml"], FileFormat(.data, "TOML", language: .toml)),
        (["xml", "plist"], FileFormat(.data, language: .xml)),
        (["ini", "cfg"], FileFormat(.data, "INI", language: .ini)),
        (["conf", "env"], FileFormat(.data, language: .ini)),
        (["properties"], FileFormat(.data, "Java Properties")),
        (["proto"], FileFormat(.data, "Protocol Buffers")),
        (["graphql"], FileFormat(.data, "GraphQL")),
        (["sqlite", "sqlite3"], FileFormat(.data, "SQLite")),
        (["parquet"], FileFormat(.data, "Apache Parquet")),
        (["lock", "db"], FileFormat(.data)),

        // Archives
        (["zip", "tar", "gz", "tgz", "bz2", "xz", "7z", "dmg", "pkg", "iso", "jar", "war"],
         FileFormat(.archive)),
        (["rar"], FileFormat(.archive, "RAR")),
        (["zst"], FileFormat(.archive, "Zstandard")),
        (["rpm"], FileFormat(.archive, "RPM")),
        (["deb"], FileFormat(.archive, "DEB"))
    ])
}

/// The languages the highlighter tells apart, by the way they write comments,
/// strings, and keywords. `CodeGrammar` holds the rules for each. A language
/// that reads the same as another shares its case, as C++ does with C.
enum CodeLanguage: String {
    case c, swift, java, groovy, kotlin, go, rust, dart, javascript
    case python, ruby, perl, r, elixir, lua, haskell, erlang, clojure, elisp, vim
    case shell, powershell, batch, sql, dockerfile, makefile
    case json, yaml, toml, ini
    case css, scss, xml, html, vue

    /// The language named after the marker of a Markdown code fence: its own
    /// name, a nickname, or a file extension. Anything after the first word,
    /// as in `rust,ignore` or `js {1,3}`, is an option rather than a name.
    init?(fenceInfo: String) {
        let word = fenceInfo.prefix { !$0.isWhitespace && $0 != "," && $0 != "{" }.lowercased()
        guard let language = CodeLanguage(rawValue: word)
                ?? Self.nicknames[word]
                ?? FileFormat.of(pathExtension: word)?.language
        else { return nil }
        self = language
    }

    /// Names used for fences that are neither a case above nor an extension.
    private static let nicknames: [String: CodeLanguage] = [
        "c++": .c, "objc": .c, "objective-c": .c, "csharp": .c, "c#": .c,
        "golang": .go, "typescript": .javascript, "make": .makefile, "pwsh": .powershell,
        "emacs-lisp": .elisp
    ]
}
