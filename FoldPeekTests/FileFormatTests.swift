import AppKit
import Testing
import UniformTypeIdentifiers

struct FileFormatTests {
    // MARK: - Groups

    /// Every extension the table lists.
    private static let extensionsByGroup = [
        (FileCategory.document, "pdf doc docx rtf rtfd odt pages epub mobi azw3 djvu tex wpd"),
        (.spreadsheet, "xls xlsx xlsm csv tsv tab numbers ods"),
        (.presentation, "ppt pptx ppsx key odp"),
        (.image, """
            png jpg jpeg gif heic heif webp tif tiff bmp svg ico icns psd ai raw cr2 nef dng arw avif jfif
            """),
        (.video, "mp4 mov m4v avi mkv webm flv wmv mpg mpeg 3gp prores"),
        (.audio, "mp3 wav aiff aif flac aac m4a ogg opus wma mid midi caf"),
        (.code, """
            swift m mm h hpp c cc cpp cxx py pyw rb js mjs cjs jsx ts tsx go rs java groovy kt kts scala cs php \
            pl lua r sh bash zsh fish command ps1 bat cmd html htm css scss sass less vue svelte sql dart ex exs \
            erl hs clj vim el
            """),
        (.text, "txt text md markdown mdown mkd mdx rst org log nfo readme license"),
        (.data, """
            json jsonc json5 geojson ipynb yaml yml toml xml plist ini cfg conf env properties db sqlite sqlite3 \
            parquet proto graphql lock
            """),
        (.archive, "zip tar gz tgz bz2 xz 7z rar dmg pkg iso jar war deb rpm zst")
    ]

    /// Every whole name the table lists.
    private static let namesByGroup = [
        (FileCategory.text, "README LICENSE LICENCE COPYING NOTICE AUTHORS CONTRIBUTORS CHANGELOG CHANGES NEWS INSTALL TODO"),
        (.code, """
            Makefile GNUmakefile Justfile Dockerfile Containerfile Rakefile Gemfile Podfile Brewfile Vagrantfile \
            Jenkinsfile Procfile .zshrc .zshenv .zprofile .zlogin .bashrc .bash_profile .profile .vimrc
            """),
        (.data, ".env .gitignore .gitconfig .editorconfig .npmrc")
    ]

    @Test(arguments: extensionsByGroup)
    func groupsFilesByExtension(category: FileCategory, extensions: String) {
        for pathExtension in extensions.split(separator: " ") {
            #expect(FileFormat.of(fileName: "file.\(pathExtension)")?.category == category, "\(pathExtension)")
        }
    }

    @Test(arguments: namesByGroup)
    func groupsWellKnownFilesByName(category: FileCategory, names: String) {
        for name in names.split(separator: " ").map(String.init) {
            #expect(FileFormat.of(fileName: name)?.category == category, "\(name)")
        }
    }

    @Test func ignoresCase() {
        #expect(FileFormat.of(fileName: "Report.DOCX")?.documentType == .officeOpenXML)
        #expect(FileFormat.of(fileName: "MAKEFILE")?.language == .makefile)
        #expect(FileFormat.of(fileName: "ReadMe.MD")?.isMarkdown == true)
        #expect(FileFormat.of(fileName: "IMG_0001.HEIC")?.category == .image)
    }

    @Test func goesByTheExtensionOfALongerName() {
        #expect(FileFormat.of(fileName: "Makefile.txt")?.category == .text)
        #expect(FileFormat.of(fileName: "README.html")?.language == .html)
        #expect(FileFormat.of(fileName: "archive.tar.gz")?.category == .archive)
        #expect(FileFormat.of(fileName: "production.env")?.language == .ini)
    }

    @Test(arguments: ["", "notes", "notes.", ".hidden", "file.unheardof", "my makefile", "zshrc"])
    func knowsNothingOfOtherNames(name: String) {
        #expect(FileFormat.of(fileName: name) == nil)
    }

    // MARK: - What a file is taken for

    /// A reader that is not named here would be chosen from the file's bytes.
    @Test func namesTheReaderOfEveryWordProcessingFormat() {
        let readers: [String: NSAttributedString.DocumentType] = [
            "rtf": .rtf, "doc": .docFormat, "docx": .officeOpenXML, "odt": .openDocument
        ]
        for (pathExtension, type) in readers {
            #expect(FileFormat.of(fileName: "file.\(pathExtension)")?.documentType == type, "\(pathExtension)")
        }
        for name in ["a.html", "a.htm", "a.webarchive", "a.txt", "a.md", "a.pdf", "a.rtfd", "a.pages", "a.xlsx"] {
            #expect(FileFormat.of(fileName: name)?.documentType == nil, "\(name)")
        }
    }

    @Test func looksForAPictureOnlyInsideContainers() {
        for pathExtension in ["pages", "key", "numbers", "docx", "xlsx", "xlsm", "pptx", "ppsx", "odt", "ods", "odp"] {
            #expect(FileFormat.of(fileName: "file.\(pathExtension)")?.embedsPreview == true, "\(pathExtension)")
        }
        for pathExtension in ["doc", "xls", "ppt", "rtf", "pdf", "zip", "jar", "csv", "png"] {
            #expect(FileFormat.of(fileName: "file.\(pathExtension)")?.embedsPreview == false, "\(pathExtension)")
        }
    }

    @Test func readsSheetsOnlyFromOfficeOpenXMLWorkbooks() {
        for pathExtension in ["xlsx", "xlsm"] {
            #expect(FileFormat.of(fileName: "file.\(pathExtension)")?.isWorkbook == true, "\(pathExtension)")
        }
        for pathExtension in ["xls", "numbers", "ods", "csv", "tsv", "docx"] {
            #expect(FileFormat.of(fileName: "file.\(pathExtension)")?.isWorkbook == false, "\(pathExtension)")
        }
    }

    @Test func laysOutMarkdownAndNoOtherText() {
        for pathExtension in ["md", "markdown", "mdown", "mkd", "mdx"] {
            #expect(FileFormat.of(fileName: "file.\(pathExtension)")?.isMarkdown == true, "\(pathExtension)")
        }
        for name in ["README", "file.txt", "file.rst", "file.org", "file.html"] {
            #expect(FileFormat.of(fileName: name)?.isMarkdown == false, "\(name)")
        }
    }

    @Test func readsFieldsOnlyFromDelimitedText() {
        #expect(FileFormat.of(fileName: "a.csv")?.separator == .comma)
        #expect(FileFormat.of(fileName: "a.tsv")?.separator == .tab)
        #expect(FileFormat.of(fileName: "a.TAB")?.separator == .tab)
        for name in ["a.txt", "a.log", "a.xlsx", "README"] {
            #expect(FileFormat.of(fileName: name)?.separator == nil, "\(name)")
        }
    }

    @Test func showsTheEndOfLogsAndOfNothingElse() {
        #expect(FileFormat.of(fileName: "system.log")?.showsEnd == true)
        for name in ["a.txt", "a.csv", "a.swift", "a.json", "README"] {
            #expect(FileFormat.of(fileName: name)?.showsEnd == false, "\(name)")
        }
    }

    // MARK: - What a file is called

    /// A type macOS makes up for an extension nothing declares.
    private static let undeclared = UTType(filenameExtension: "foldpeek-undeclared")

    /// Every description is macOS's own, in the language the bundle declares.
    /// Finder's, given last here, is worded by whichever app opens the file.
    @Test func callsATypeWhatMacOSCallsIt() throws {
        for (name, type) in [("photo.png", UTType.png), ("icon.svg", .svg), ("main.swift", .swiftSource),
                             ("unlisted.pbm", .image), ("tool", .unixExecutable)] {
            let description = try #require(type.localizedDescription)
            #expect(kind(name, type, "MyDocumentType", isText: true) == description, "\(name)")
        }
    }

    @Test func namesATypeMacOSDoesNotKnow() throws {
        let undeclared = try #require(Self.undeclared)
        try #require(undeclared.isDynamic)

        #expect(kind("main.rs", undeclared, "文稿") == "Rust")
        #expect(kind("grid.tab", undeclared, "文稿") == "TSV")
        #expect(kind("data.sqlite", undeclared, "文稿", isText: false) == "SQLite")
        #expect(kind("Dockerfile", .data, "文稿") == "Dockerfile")
    }

    /// The same name on every Mac: an app may declare the extension as anything.
    @Test func namesAFormatTheSameWhicheverAppDeclaresIt() {
        for type in [UTType.data, .text, .sourceCode, .json] {
            #expect(kind("main.lua", type, "Lua script") == "Lua")
            #expect(kind("setup.cfg", type, "TOML/Configuration file") == "INI")
        }
    }

    /// macOS declares `.ts` as a video stream. The bytes decide, and until they
    /// have been read the name is taken for source.
    @Test func correctsATypeMacOSMistakes() {
        let stream = UTType.mpeg2TransportStream
        #expect(kind("index.ts", stream, "Video File") == "TypeScript")
        #expect(kind("index.ts", stream, "Video File", isText: true) == "TypeScript")
        #expect(kind("clip.ts", stream, "Video File", isText: false) == stream.localizedDescription)
    }

    @Test func namesAScriptByItsLanguageRatherThanItsPermission() {
        #expect(kind("Makefile", .unixExecutable, "Unix 可执行文件", isText: true) == "Makefile")
        #expect(kind("Makefile", .unixExecutable, "Unix 可执行文件", isText: false) == "Unix 可执行文件")
        #expect(kind("README", .unixExecutable, "Unix 可执行文件", isText: true) == UTType.plainText.localizedDescription)
    }

    @Test func callsTextOfNoKnownTypePlainText() {
        let plainText = UTType.plainText.localizedDescription
        #expect(kind("notes.unheardof", Self.undeclared, "文稿", isText: true) == plainText)
        #expect(kind(".gitignore", .data, "文稿", isText: true) == plainText)
        #expect(kind("README", .data, "文稿") == plainText)
        #expect(kind("notes.unheardof", Self.undeclared, "文稿") == "文稿")
        #expect(kind("README", .data, "文稿", isText: false) == "文稿")
        #expect(kind("file.unheardof", nil, nil) == "项目")
    }

    @Test func callsALinkAndAFolderWhatTheyAreWhateverTheirName() {
        #expect(kind("main.rs", .symbolicLink, "替身") == UTType.symbolicLink.localizedDescription)
        #expect(kind("Dockerfile", .folder, "文件夹") == UTType.folder.localizedDescription)
    }

    /// The table's names stand among Chinese descriptions untranslated, so they
    /// have to be proper names. Describing a file is left to macOS.
    @Test func givesFormatsProperNamesOnly() {
        let descriptive: Set = ["file", "document", "text", "source", "package", "config", "image", "archive"]
        for listed in Self.listedFileNames {
            guard let typeName = FileFormat.of(fileName: listed)?.typeName else { continue }
            let words = typeName.lowercased().split(separator: " ").map(String.init)
            #expect(typeName.allSatisfy { $0.isASCII }, "\(listed): \(typeName)")
            #expect(descriptive.isDisjoint(with: words), "\(listed): \(typeName)")
        }
    }

    /// Finder's description is left for what could be anything: a type neither
    /// macOS nor the table can name has to say so here.
    @Test func leavesHardlyAFormatForFinderToDescribe() {
        let left = Self.listedFileNames.filter { name in
            let pathExtension = (name as NSString).pathExtension
            let type = pathExtension.isEmpty ? .data : UTType(filenameExtension: pathExtension)
            return kind(name, type, "Finder") == "Finder"
        }
        // An installed app may declare some of these, so there can be fewer.
        let nameless: Set = [
            "a.rtfd", "a.conf", "a.env", "a.lock", "a.db", ".env", ".gitignore", ".gitconfig", ".editorconfig", ".npmrc"
        ]
        #expect(Set(left).subtracting(nameless).isEmpty)
    }

    private static let listedFileNames =
        extensionsByGroup.flatMap { $0.1.split(separator: " ").map { "a.\($0)" } }
        + namesByGroup.flatMap { $0.1.split(separator: " ").map(String.init) }

    private func kind(_ name: String, _ type: UTType?, _ description: String?, isText: Bool? = nil) -> String {
        FileFormat.kind(ofFileNamed: name, contentType: type, systemDescription: description, isText: isText)
    }

    // MARK: - Languages

    @Test(arguments: [
        (CodeLanguage.swift, "a.swift"),
        (.c, "a.c a.h a.cc a.cpp a.cxx a.hpp a.m a.mm a.cs a.php"),
        (.java, "a.java"),
        (.groovy, "a.groovy Jenkinsfile"),
        (.kotlin, "a.kt a.kts a.scala"),
        (.go, "a.go"),
        (.rust, "a.rs"),
        (.dart, "a.dart"),
        (.javascript, "a.js a.mjs a.cjs a.jsx a.ts a.tsx"),
        (.python, "a.py a.pyw"),
        (.ruby, "a.rb Rakefile Gemfile Podfile Brewfile Vagrantfile"),
        (.perl, "a.pl"),
        (.r, "a.r"),
        (.elixir, "a.ex a.exs"),
        (.lua, "a.lua"),
        (.haskell, "a.hs"),
        (.erlang, "a.erl"),
        (.clojure, "a.clj"),
        (.elisp, "a.el"),
        (.vim, "a.vim .vimrc"),
        (.shell, """
            a.sh a.bash a.zsh a.fish a.command .zshrc .zshenv .zprofile .zlogin .bashrc .bash_profile .profile
            """),
        (.powershell, "a.ps1"),
        (.batch, "a.bat a.cmd"),
        (.sql, "a.sql"),
        (.dockerfile, "Dockerfile Containerfile"),
        (.makefile, "Makefile GNUmakefile Justfile"),
        (.json, "a.json a.jsonc a.json5 a.geojson a.ipynb"),
        (.yaml, "a.yaml a.yml"),
        (.toml, "a.toml"),
        (.ini, "a.ini a.cfg a.conf a.env .env .gitignore .gitconfig .editorconfig .npmrc"),
        (.css, "a.css"),
        (.scss, "a.scss a.sass a.less"),
        (.xml, "a.xml a.plist"),
        (.html, "a.html a.htm a.svg"),
        (.vue, "a.vue a.svelte")
    ])
    func coloursSourceByItsLanguage(language: CodeLanguage, names: String) {
        for name in names.split(separator: " ").map(String.init) {
            #expect(FileFormat.of(fileName: name)?.language == language, "\(name)")
        }
    }

    @Test func leavesPlainTextUncoloured() {
        for name in ["a.txt", "a.md", "a.rst", "a.log", "a.csv", "README", "LICENSE"] {
            #expect(FileFormat.of(fileName: name)?.language == nil, "\(name)")
        }
    }

    @Test(arguments: [
        ("swift", CodeLanguage.swift), ("Rust", .rust), ("makefile", .makefile),
        ("py", .python), ("ts", .javascript), ("yml", .yaml), ("h", .c), ("zsh", .shell),
        ("c++", .c), ("C#", .c), ("csharp", .c), ("objc", .c), ("objective-c", .c), ("golang", .go),
        ("typescript", .javascript), ("make", .makefile), ("pwsh", .powershell), ("emacs-lisp", .elisp),
        ("rust,ignore", .rust), ("js {1,3}", .javascript), ("js{1,3}", .javascript), ("python title=\"a.py\"", .python)
    ])
    func readsTheLanguageOfACodeFence(info: String, language: CodeLanguage) {
        #expect(CodeLanguage(fenceInfo: info) == language)
    }

    @Test(arguments: ["", " ", "text", "md", "png", "mermaid", "{.swift}", ",js"])
    func findsNoLanguageInOtherFences(info: String) {
        #expect(CodeLanguage(fenceInfo: info) == nil)
    }

    // MARK: - The index's groups

    @Test(arguments: [
        ("scan.jp2", FileCategory.image), ("clip.mpv", .video), ("clip.m2v", .video), ("sound.au", .audio),
        ("solver.f90", .code), ("app.cpio", .archive), ("feed.rss", .text),
        ("file.unheardof", .other), ("notes", .other), ("", .other)
    ])
    func asksTheTypeSystemAboutUnlistedFormats(name: String, category: FileCategory) {
        #expect(FileFormat.of(fileName: name) == nil)
        #expect(FileCategory.of(fileName: name) == category)
    }

    @Test func groupsAnEntryByWhatItIsBeforeItsName() throws {
        try withTemporaryDirectory { root in
            let folder = root.appendingPathComponent("folder.swift", isDirectory: true)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
            let link = root.appendingPathComponent("link.swift")
            try FileManager.default.createSymbolicLink(at: link, withDestinationURL: folder)
            let file = root.appendingPathComponent("file.swift")
            try Data("let a = 1".utf8).write(to: file)

            for (url, category) in [(folder, FileCategory.folder), (link, .symbolicLink), (file, .code)] {
                let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
                #expect(FileCategory.of(IndexedEntry(url: url, values: values)) == category, "\(url.lastPathComponent)")
            }
        }
    }
}
