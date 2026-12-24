import AppKit
import Testing

struct CodeHighlighterTests {
    // MARK: - Strings over several lines

    @Test(arguments: [
        Sample(.swift, "let a = \"\"\"\n  // not (a comment\n  say \"hi\"\n  \"\"\"\nlet b = f(1) // yes",
               strings: ["\"\"\"\n  // not (a comment\n  say \"hi\"\n  \"\"\""], comments: ["// yes"]),
        Sample(.swift, "let a = \"\"\"\n\\\"\"\" still\n\"\"\" // c",
               strings: ["\"\"\"\n\\\"\"\" still\n\"\"\""], comments: ["// c"]),
        Sample(.swift, "let a = \"\"\"  \r\n x // y\r\n \"\"\"\r\n// c",
               strings: ["\"\"\"  \r\n x // y\r\n \"\"\""], comments: ["// c"]),
        Sample(.java, "String s = \"\"\"\n  { // x\n  \"\"\"; // c",
               strings: ["\"\"\"\n  { // x\n  \"\"\""], comments: ["// c"]),
        Sample(.dart, "var s = '''\n// x\n'''; // c", strings: ["'''\n// x\n'''"], comments: ["// c"]),
        Sample(.groovy, "def a = \"\"\"one\n// two\n\"\"\" // c",
               strings: ["\"\"\"one\n// two\n\"\"\""], comments: ["// c"]),
        Sample(.python, "x = \"\"\"\n# y\n\"\"\" # c", strings: ["\"\"\"\n# y\n\"\"\""], comments: ["# c"]),
        Sample(.toml, "a = '''\nk = 1 # in\n''' # c", strings: ["'''\nk = 1 # in\n'''"], comments: ["# c"]),
        Sample(.elixir, "  \"\"\"\n  # doc\n  \"\"\"\n# c", strings: ["\"\"\"\n  # doc\n  \"\"\""], comments: ["# c"]),
        // Kotlin's are raw: a backslash does not keep one open.
        Sample(.kotlin, "val p = \"\"\"C:\\\"\"\" // c", strings: ["\"\"\"C:\\\"\"\""], comments: ["// c"]),
        Sample(.kotlin, "val q = \"\"\"\"quoted\"\"\"\" // c", strings: ["\"\"\"\"quoted\"\"\"\""], comments: ["// c"])
    ])
    func endsATripleQuotedStringWhereItCloses(sample: Sample) throws {
        try sample.check()
    }

    @Test func opensNoMultiLineStringForSwiftsQuotedQuotes() throws {
        let painted = try Painted("let q = s.split(#\"\"\"#)\nreturn q // c", .swift)

        #expect(painted.keywords == ["let", "return"])
        #expect(painted.comments == ["// c"])
    }

    @Test(arguments: [
        Sample(.javascript, "const a = `\n  line // no (\n  ${x}\n`; // c",
               strings: ["`\n  line // no (\n  ${x}\n`"], comments: ["// c"]),
        Sample(.javascript, "const a = `\\`` + 'q' // c", strings: ["`\\``", "'q'"], comments: ["// c"]),
        // Go's are raw: a backslash does not keep one open.
        Sample(.go, "a := `x\n// y \\`\nreturn a // c", strings: ["`x\n// y \\`"], comments: ["// c"])
    ])
    func endsABacktickStringWhereItCloses(sample: Sample) throws {
        try sample.check()
    }

    @Test func coloursALongTemplateToItsEnd() throws {
        let template = "`\n" + String(repeating: "<li>item</li>\n", count: 1_000) + "`"

        #expect(try Painted("const h = \(template);\nreturn h", .javascript).strings == [template])
    }

    @Test(arguments: [
        ("<p>`</p>\nconst t = 'end' // c", ["'end'"]),
        // The next backtick is too far away to be its partner.
        ("x = a ` b\n" + String(repeating: "const n = 1;\n", count: 2_000) + "const t = `end` // c", ["`end`"])
    ])
    func leavesAStrayBacktickPlain(source: String, strings: [String]) throws {
        let painted = try Painted(source, .javascript)

        #expect(painted.strings == strings)
        #expect(painted.comments == ["// c"])
    }

    /// Its contents may be anything, so the colours go on after it as if it
    /// were not there.
    @Test(arguments: [
        ("const css = `", "`; const t = `end` // c", CodeLanguage.javascript, ["`end`"]),
        ("const css = styled.div`", "`; const t = `end` // c", .javascript, ["`end`"]),
        ("<svg><path d=\"M0 0", "\" fill=\"red\"/>it's <!-- c -->", .html, ["\"red\""])
    ])
    func stepsOverAStringTooLongToColour(
        opening: String, rest: String, language: CodeLanguage, strings: [String]
    ) throws {
        let painted = try Painted(opening + String(repeating: "\n  it's 1 2 3", count: 3_000) + rest, language)

        #expect(painted.strings == strings)
        #expect(painted.comments.count == 1)
    }

    @Test(arguments: [
        Sample(.shell, "awk '\n  { print $1 }\n' \"$file\" | sort # c\necho \"line 1\nline 2 $x\"",
               strings: ["'\n  { print $1 }\n'", "\"$file\"", "\"line 1\nline 2 $x\""], comments: ["# c"]),
        Sample(.dockerfile, "RUN sh -c '\n  ls\n' # c", strings: ["'\n  ls\n'"], comments: ["# c"]),
        Sample(.html, "<path d=\"M0 0\n  L10 10\" fill='red'/>it's",
               strings: ["\"M0 0\n  L10 10\"", "'red'"], comments: []),
        Sample(.xml, "<a b='1\r\n2'>it's</a>", strings: ["'1\r\n2'"], comments: []),
        Sample(.sql, "SELECT 'a\n-- b' -- c", strings: ["'a\n-- b'"], comments: ["-- c"]),
        Sample(.r, "q(\"\n  SELECT 1\n\") # c", strings: ["\"\n  SELECT 1\n\""], comments: ["# c"]),
        Sample(.clojure, "(defn f \"Adds.\n  Twice.\" []) ; c", strings: ["\"Adds.\n  Twice.\""], comments: ["; c"]),
        Sample(.elisp, "(defun f () \"Add.\nSay \\\"hi\\\".\") ; c",
               strings: ["\"Add.\nSay \\\"hi\\\".\""], comments: ["; c"])
    ])
    func continuesAStringOnTheNextLineWhereTheLanguageDoes(sample: Sample) throws {
        try sample.check()
    }

    @Test(arguments: [
        Sample(.c, "a = \"open\nreturn 'b'", strings: ["\"open", "'b'"]),
        Sample(.c, "a = \"open\rreturn 'b'", strings: ["\"open", "'b'"]),
        // The next quote opens a string of its own.
        Sample(.shell, "echo \"open\necho \"b\" # c", strings: ["\"open", "\"b\""], comments: ["# c"]),
        // A quote where no value can stand closes one that was missed.
        Sample(.shell, "a=$(b)\"\n# c\nd=\"\"", strings: ["\"", "\"\""], comments: ["# c"]),
        // An apostrophe in the text of a here-document.
        Sample(.shell, "cat <<E\nit's\nE\necho '-' # c", strings: ["'s", "'-'"], comments: ["# c"]),
        Sample(.html, "<a b=\"open>x</a>\n<a b=\"c\">it's</a>", strings: ["\"open>x</a>", "\"c\""])
    ])
    func endsAnUnclosedStringAtItsLine(sample: Sample) throws {
        try sample.check()
    }

    @Test func coloursNothingPastItsLineAfterAStrayQuote() throws {
        let painted = try Painted("echo \" x\n" + String(repeating: "n=1\n", count: 6_000) + "\" # c", .shell)

        #expect(painted.strings == ["\" x", "\" # c"])
    }

    // MARK: - Strings without escapes

    @Test(arguments: [
        Sample(.shell, "echo '\\'; fi # c", strings: ["'\\'"], comments: ["# c"]),
        Sample(.shell, "echo $'it\\'s' # c", strings: ["'it\\'s'"], comments: ["# c"]),
        Sample(.dockerfile, "RUN tr '\\' / # c", strings: ["'\\'"], comments: ["# c"]),
        Sample(.toml, "a = 'C:\\' # c", strings: ["'C:\\'"], comments: ["# c"]),
        Sample(.toml, "a = '''C:\\''' # c", strings: ["'''C:\\'''"], comments: ["# c"]),
        Sample(.yaml, "a: 'C:\\' # c", strings: ["'C:\\'"], comments: ["# c"]),
        Sample(.ini, "a = 'C:\\' # c", strings: ["'C:\\'"], comments: ["# c"]),
        Sample(.powershell, "$a = 'x`' # c", strings: ["'x`'"], comments: ["# c"]),
        Sample(.vim, "let a = '\\' | let b = \"\\\"\"", strings: ["'\\'", "\"\\\"\""]),
        Sample(.dart, "var a = r'\\'; // c", strings: ["'\\'"], comments: ["// c"]),
        Sample(.rust, "let a = r\"C:\\\"; // c", strings: ["\"C:\\\""], comments: ["// c"]),
        // Only a letter of its own makes a string literal.
        Sample(.dart, "var a = \"\\\"\"; for'\\''; // c", strings: ["\"\\\"\"", "'\\''"], comments: ["// c"]),
        // The dumps of MySQL are full of these.
        Sample(.sql, "VALUES ('it\\'s') -- c", strings: ["'it\\'s'"], comments: ["-- c"])
    ])
    func endsALiteralStringAtItsBackslash(sample: Sample) throws {
        try sample.check()
    }

    @Test(arguments: ["\n", "\r\n"])
    func joinsTheLinesOfAStringWithAnEscapedLineEnd(lineEnd: String) throws {
        let string = "\"a \\\(lineEnd)b\""

        #expect(try Painted("s = \(string); return // c", .c).strings == [string])
    }

    /// Their own brackets are cut off the strings below, see `runs(in:)`.
    @Test(arguments: [
        Sample(.lua, "s = [[ it's\n ]] return -- c", strings: [" it's\n "], comments: ["-- c"], keywords: ["return"]),
        Sample(.lua, "s = [==[ ]] ]=] \"]==] --[=[ it's\n]] ]=] return",
               strings: ["==[ ]] ]=] \"]=="], comments: ["--[=[ it's\n]] ]=]"], keywords: ["return"]),
        Sample(.lua, "t[t[1]] = 'a' --[x] c", strings: ["'a'"], comments: ["--[x] c"])
    ])
    func readsTheLongBracketsOfLua(sample: Sample) throws {
        try sample.check()
    }

    @Test func coloursTheBracketsOfALongStringAsPartOfIt() throws {
        #expect(try Painted("s = ([[ a ]])", .lua).color(at: "[[") == PaperTheme.Syntax.string)
    }

    // MARK: - Regular expressions

    @Test(arguments: [
        "s.replace(/`/g, x)", "const r = /`/", "t(a, /[`]/)", "return /`+/.test(s)", "v = [/[^`]*/]",
        "xs.filter(s => /`/.test(s))", "f(!/`/.test(s))", "/a'b/.test(s)",
        "s.replace(/\\/*$/, x)", "m = /[/*]/g", "m = /[//]/"
    ])
    func stepsOverARegularExpression(line: String) throws {
        let painted = try Painted(line + "\nconst x = `ok` // c", .javascript)

        #expect(painted.strings == ["`ok`"])
        #expect(painted.comments == ["// c"])
    }

    @Test(arguments: [
        ("a = b / c; d = \"x\" / 2 // c", ["\"x\""]),
        ("n = (a) / 2 + \"/\" // c", ["\"/\""]),
        ("i++ / 2; s = 'y' // c", ["'y'"]),
        ("i-- / 2; s = 'y' // c", ["'y'"]),
        ("r = total! / n; q = 'y' // c", ["'y'"]),
        ("x /= 2; y = \"/\" // c", ["\"/\""]),
        ("<b>{y} / {z}</b>; q = 'r' // c", ["'r'"]),
        ("<a><br /></a>; q = 'r' // c", ["'r'"])
    ])
    func readsOtherSlashesAsOperators(source: String, strings: [String]) throws {
        let painted = try Painted(source, .javascript)

        #expect(painted.strings == strings)
        #expect(painted.comments == ["// c"])
    }

    @Test(arguments: [
        (CodeLanguage.ruby, "x = y =~ /#{a}'/ ; z = 'b' # c"), (.perl, "s =~ /#'/; my $q = 'b'; # c")
    ])
    func stepsOverARegularExpressionInScripts(language: CodeLanguage, source: String) throws {
        let painted = try Painted(source, language)

        #expect(painted.strings == ["'b'"])
        #expect(painted.comments == ["# c"])
    }

    // MARK: - Quotes that open no string

    @Test func readsRustLifetimesAsCode() throws {
        let painted = try Painted("fn f<'a, 'b: 'a>(x: &'a str) -> &'static str { x } // c", .rust)

        #expect(painted.strings.isEmpty)
        #expect(painted.comments == ["// c"])
        // Swallowing a bracket would shift the colour of every one after it.
        for bracket in ["(", ")", "{", "}"] {
            #expect(try painted.color(at: bracket) == PaperTheme.Syntax.bracketDepths[0], "\(bracket)")
        }
    }

    @Test(arguments: [
        "'a'", "'\\n'", "'\\''", "'\\\\'", "'\\x41'", "'\\u{10FFFF}'", "'中'", "'😀'", "'('", "'\"'"
    ])
    func readsRustCharacterLiterals(literal: String) throws {
        #expect(try Painted("let c = \(literal); return c", .rust).strings == [literal])
    }

    @Test(arguments: [
        Sample(.haskell, "f' x' = g x' 'c' -- n", strings: ["'c'"], comments: ["-- n"]),
        Sample(.clojure, "(let [a 'sym] \"s\") 'other ; c", strings: ["\"s\""], comments: ["; c"]),
        Sample(.elisp, "(setq a 'sym) \"s\" ; c", strings: ["\"s\""], comments: ["; c"]),
        Sample(.yaml, "note: it's fine # c\nflow: [a,'e']", strings: ["'e'"], comments: ["# c"]),
        Sample(.ini, "size = 5\" pipe # c", strings: [], comments: ["# c"])
    ])
    func readsAnApostropheAsText(sample: Sample) throws {
        try sample.check()
    }

    // MARK: - Markup

    @Test(arguments: [CodeLanguage.html, .xml, .vue])
    func readsQuotesOnlyInsideTags(language: CodeLanguage) throws {
        let painted = try Painted("<p class=\"a\">Don't</p>\n<b c='d'>it's \"x\"</b> a < b<!-- don't -->", language)

        #expect(painted.strings == ["\"a\"", "'d'"])
        #expect(painted.comments == ["<!-- don't -->"])
    }

    @Test func takesABackslashInMarkupLiterally() throws {
        #expect(try Painted("<b a=\"C:\\\">isn't</b>", .html).strings == ["\"C:\\\""])
    }

    @Test(arguments: [
        Sample(.html, "<script>var s = 'x'; // note\n</script><p>Don't // plain</p>",
               strings: ["'x'"], comments: ["// note"]),
        Sample(.html, "<SCRIPT type=\"module\">a = `t`</SCRIPT> isn't", strings: ["\"module\"", "`t`"], comments: []),
        Sample(.html, "<style>a{b:'q'} /* c */ // not css</style><i>'</i>", strings: ["'q'"], comments: ["/* c */"]),
        Sample(.html, "<script src=\"a\"/>\ndon't", strings: ["\"a\""], comments: []),
        Sample(.html, "<scripts>'n'</scripts>", strings: [], comments: []),
        Sample(.vue, "<script setup>\na = 'b' // c\n</script>\n<style lang=\"scss\">\n.a { // d\n }</style>",
               strings: ["'b'", "\"scss\""], comments: ["// c", "// d"]),
        // Other markup may use the same names for elements of its own.
        Sample(.xml, "<style name=\"a\"><item>it's // text</item></style>", strings: ["\"a\""], comments: [])
    ])
    func coloursTheBodiesOfScriptAndStyleAsCode(sample: Sample) throws {
        try sample.check()
    }

    // MARK: - Comments

    @Test(arguments: [
        (CodeLanguage.shell, "echo ${#a[@]} $# ${x#pre} a#b \\# x"),
        (.perl, "my $n = $#{$r}; print $#a;"),
        (.powershell, "Write-Host a#b"),
        (.dockerfile, "RUN apk add curl#x"),
        (.yaml, "url: http://h/p#frag"),
        (.ini, "url = http://h/p#frag"),
        (.css, "a{background:url(https://x/y.png)}.b{} // not css"),
        (.scss, "a{b:url(https://x/y)} .c{d:url(//e)}"),
        (.vim, "set x = \"s\""),
        (.batch, "echo remove rem\n:label")
    ])
    func opensNoCommentInsideOtherCode(language: CodeLanguage, source: String) throws {
        #expect(try Painted(source, language).comments.isEmpty)
    }

    @Test(arguments: [
        Sample(.c, "int a; // c\n/* d\n e */ f", comments: ["// c", "/* d\n e */"]),
        Sample(.shell, "#!/bin/sh\nls;# one\na=1 # two\n(cd x)# three",
               comments: ["#!/bin/sh", "# one", "# two", "# three"]),
        Sample(.python, "x=1#c", comments: ["#c"]),
        Sample(.toml, "x=1#c", comments: ["#c"]),
        Sample(.css, "/* yes */ a{}", comments: ["/* yes */"]),
        Sample(.scss, "// top\na: b; // c\nd {// e\n}", comments: ["// top", "// c", "// e"]),
        Sample(.ruby, "x = 1 # c\n=begin\ndef (\n=end\na =begin_x", comments: ["# c", "=begin\ndef (\n=end"]),
        Sample(.lua, "local s -- c\n--[[ long\n still ]] local t", comments: ["-- c", "--[[ long\n still ]]"]),
        Sample(.sql, "SELECT 1 -- c\n/* d\n e */ x", comments: ["-- c", "/* d\n e */"]),
        Sample(.haskell, "{- a\n b -}\nx -- c", comments: ["{- a\n b -}", "-- c"]),
        Sample(.erlang, "% c\nfoo().", comments: ["% c"]),
        Sample(.powershell, "<# block\n # #>\nls # c", comments: ["<# block\n # #>", "# c"]),
        Sample(.batch, "REM one\n  rem two\n:: three\n@rem four",
               comments: ["REM one", "rem two", ":: three", "rem four"]),
        Sample(.vim, "\" one\nset x\n  \" two", comments: ["\" one", "\" two"]),
        Sample(.makefile, "all: # c\n\tcc", comments: ["# c"]),
        Sample(.ini, "; a [b] \"c\"\n[d]\ne = f;g ; h\n# i", comments: ["; a [b] \"c\"", "; h", "# i"])
    ])
    func readsCommentsAsEachLanguageWritesThem(sample: Sample) throws {
        try sample.check()
    }

    @Test(arguments: [
        Sample(.swift, "a /* b /* c */ d \"e */ return", strings: [], comments: ["/* b /* c */ d \"e */"]),
        Sample(.kotlin, "a /* b /* c */ d \"e */ return", strings: [], comments: ["/* b /* c */ d \"e */"]),
        Sample(.rust, "a /* /* b */ /* c */ \"d */ return", strings: [], comments: ["/* /* b */ /* c */ \"d */"]),
        Sample(.dart, "a /* b /* c */ d \"e */ return", strings: [], comments: ["/* b /* c */ d \"e */"]),
        Sample(.haskell, "a {- b {- c -} d \"e -} f", strings: [], comments: ["{- b {- c -} d \"e -}"]),
        // C ends the comment at the first close.
        Sample(.c, "/* a /* b */ return 'c' */", strings: ["'c'"], comments: ["/* a /* b */"])
    ])
    func closesNestedCommentsAsEachLanguageDoes(sample: Sample) throws {
        try sample.check()
    }

    /// The files of the classic Mac end their lines with a carriage return.
    @Test(arguments: [
        Sample(.c, "// a\rint b; /* c */\r// d", comments: ["// a", "/* c */", "// d"], keywords: ["int"]),
        Sample(.batch, "rem a\rrem b", comments: ["rem a", "rem b"]),
        Sample(.swift, "a = \"\"\"\r// b\r\"\"\"\r// c", strings: ["\"\"\"\r// b\r\"\"\""], comments: ["// c"]),
        Sample(.javascript, "a = /c\r'd' + /e/", strings: ["'d'"])
    ])
    func endsALineAtACarriageReturn(sample: Sample) throws {
        try sample.check()
    }

    // MARK: - Strings and keywords by language

    @Test(arguments: [
        Sample(.sql, "SELECT 'it''s' From t", strings: ["'it''s'"], keywords: ["SELECT", "From"]),
        Sample(.powershell, "if ($a) { \"q`\"r\" + 'C:\\' } ForEach",
               strings: ["\"q`\"r\"", "'C:\\'"], keywords: ["if", "ForEach"]),
        Sample(.batch, "@echo off\nset P=C:\\", strings: [], keywords: ["echo", "set"]),
        Sample(.erlang, "case X of 'a' -> \"b\" end.", strings: ["'a'", "\"b\""], keywords: ["case", "of", "end"]),
        Sample(.lua, "local s = \"a\"", strings: ["\"a\""], keywords: ["local"]),
        Sample(.r, "f <- function(x) 'a'", strings: ["'a'"], keywords: ["function"]),
        Sample(.dart, "late var x = 'b';", strings: ["'b'"], keywords: ["late", "var"]),
        Sample(.dockerfile, "FROM alpine\nCMD [\"sh\"]", strings: ["\"sh\""], keywords: ["FROM", "CMD"]),
        Sample(.makefile, "ifeq ($(A),1)\n\t@echo \"x\"\nendif", strings: ["\"x\""], keywords: ["ifeq", "endif"]),
        // A keyword counts only as a whole word, in the case it is written in.
        Sample(.swift, "letter = Return + return_value", strings: [], keywords: [])
    ])
    func coloursStringsAndKeywords(sample: Sample) throws {
        try sample.check()
    }

    // MARK: - Keys

    @Test func coloursTheBareKeysOfYAML() throws {
        let painted = try Painted("""
            name: sample
            items:
              - id: 1
                my key: v
              - - deep: 2
            中文键: 值
            url: http://x
            - http://y
            <<: *d
            # c: d
            "q": 1
            plain text
            Bob's car: red
            """, .yaml)

        #expect(painted.keys == [
            "name", "items", "id", "my key", "deep", "中文键", "url", "<<", "\"q\"", "Bob's car"
        ])
    }

    @Test func findsNoKeysInAScriptInsideYAML() throws {
        let painted = try Painted("run: |\n  echo \"Result: ok\"\n  curl -H 'A: b'\n  # note: x", .yaml)

        #expect(painted.keys == ["run"])
    }

    @Test(arguments: ["\r\n", "\r"])
    func coloursTheKeysOfFilesWithOtherLineEndings(lineEnd: String) throws {
        #expect(try Painted("a:\(lineEnd)b: 1\(lineEnd)", .yaml).keys == ["a", "b"])
    }

    @Test func coloursTheBareKeysOfTOML() throws {
        let painted = try Painted(
            "title = \"x\"\n[server]\n  a.b-c=1\nports = [\n  1,\n]\n# k = v\nnot a key\n1979 = 'y'", .toml
        )

        #expect(painted.keys == ["title", "a.b-c", "ports", "1979"])
    }

    @Test func tellsJSONKeysFromValues() throws {
        let painted = try Painted("{\"a\": \"b\", \"c\" : [1, true, null]} // d", .json)

        #expect(painted.keys == ["\"a\"", "\"c\""])
        #expect(painted.strings == ["\"b\""])
        #expect(painted.keywords == ["true", "null"])
    }

    @Test func tellsKeysFromOtherStringsBeforeAColon() throws {
        let painted = try Painted("""
            const a = ok ? "yes" : "no", b = ok ? c + "d" : `e`
            switch (a) { case "f": break }
            const g = { "h": 1, 'i' : 2, // j =
              "k": 3, /* l? */
              // ---
              "m": 4 }
            """, .javascript)

        #expect(painted.keys == ["\"h\"", "'i'", "\"k\"", "\"m\""])
        #expect(painted.strings == ["\"yes\"", "\"no\"", "\"d\"", "`e`", "\"f\""])
    }

    @Test func leavesTheKeysOfOtherSettingsFilesPlain() throws {
        #expect(try Painted("key: value\nk2 = v", .ini).keys.isEmpty)
    }

    // MARK: - Numbers

    @Test func readsTheDigitSeparatorsOfCPlusPlus() throws {
        let painted = try Painted("a = 10'000 + 0xFF'ff + 1'000'000; b = '1'; return // c", .c)

        #expect(painted.numbers == ["10'000", "0xFF'ff", "1'000'000"])
        #expect(painted.strings == ["'1'"])
        #expect(painted.comments == ["// c"])
    }

    // MARK: - Brackets and offsets

    @Test func coloursAPairOfBracketsAlike() throws {
        let palette = PaperTheme.Syntax.bracketDepths
        let painted = try Painted("a(b[c]) { d }", .c)

        #expect(try ["(", "[", "]", ")", "{", "}"].map(painted.color)
            == [palette[0], palette[1], palette[1], palette[0], palette[0], palette[0]])
    }

    @Test func staysAlignedPastEmojiAndChinese() throws {
        let painted = try Painted("let s = \"中😀👨‍👩‍👧\" // 注释 é\nreturn", .swift)

        #expect(painted.strings == ["\"中😀👨‍👩‍👧\""])
        #expect(painted.comments == ["// 注释 é"])
        #expect(painted.keywords == ["let", "return"])
    }

    // MARK: - Languages

    @Test(arguments: [
        "swift", "m", "mm", "h", "hpp", "c", "cc", "cpp", "cxx", "py", "rb", "js", "mjs", "cjs", "jsx", "ts", "tsx",
        "go", "rs", "java", "kt", "kts", "scala", "cs", "php", "pl", "lua", "r", "sh", "bash", "zsh", "fish", "ps1",
        "bat", "cmd", "html", "htm", "css", "scss", "sass", "less", "vue", "svelte", "sql", "dart", "ex", "exs",
        "erl", "hs", "clj", "vim", "el"
    ])
    func hasALanguageForEveryKindOfCode(pathExtension: String) {
        #expect(FileFormat.of(fileName: "file.\(pathExtension)")?.language != nil)
        #expect(FileFormat.of(fileName: "FILE.\(pathExtension.uppercased())")?.language != nil)
    }

    @Test(arguments: [
        ("Makefile", CodeLanguage.makefile), ("GNUmakefile", .makefile), ("Dockerfile", .dockerfile),
        ("Containerfile", .dockerfile), (".zshrc", .shell), (".bashrc", .shell), (".vimrc", .vim), ("Gemfile", .ruby),
        ("Podfile", .ruby), ("Jenkinsfile", .groovy), (".env", .ini), (".gitignore", .ini), ("a.b.py", .python)
    ])
    func knowsWellKnownFilesByTheirWholeName(fileName: String, language: CodeLanguage) {
        #expect(FileFormat.of(fileName: fileName)?.language == language)
    }

    @Test(arguments: ["README", "LICENSE", "notes.txt", "Makefile.md", "unknown.bin", ""])
    func coloursNoFileWithoutALanguage(fileName: String) {
        #expect(FileFormat.of(fileName: fileName)?.language == nil)
    }

    @Test(arguments: [
        ("c++", CodeLanguage.c), ("C#", .c), ("objective-c", .c), ("golang", .go), ("typescript", .javascript),
        ("pwsh", .powershell), ("make", .makefile), ("emacs-lisp", .elisp), ("py", .python), ("rust,ignore", .rust),
        ("js {1,3}", .javascript), ("Swift title=x", .swift)
    ])
    func knowsTheNamesUsedOnCodeFences(label: String, language: CodeLanguage) {
        #expect(CodeLanguage(fenceInfo: label) == language)
    }

    @Test(arguments: ["", "text", "mermaid", "{.numberLines}"])
    func knowsNoLanguageForOtherFences(label: String) {
        #expect(CodeLanguage(fenceInfo: label) == nil)
    }

    // MARK: - Bounds

    @Test func declinesTextItCannotColour() {
        let font = PaperTheme.mono(11)
        let limit = CodeHighlighter.maximumHighlightCharacters
        let longest = String(repeating: "a", count: limit)

        #expect(CodeHighlighter.highlight(text: longest, language: .c, font: font) != nil)
        #expect(CodeHighlighter.highlight(text: longest + "a", language: .c, font: font) == nil)
        #expect(CodeHighlighter.highlight(text: "", language: .c, font: font) == nil)
        #expect(CodeHighlighter.highlight(text: "int a;", language: nil, font: font) == nil)
    }

    /// A minified file is all on one line.
    @Test func coloursALongLineToItsEnd() throws {
        let line = "[" + String(repeating: "{\"id\":1,\"on\":true},", count: 8_000)

        #expect(try Painted(line, .json).keys.count == 16_000)
    }

    /// A span reaching past the end of the text would raise an exception.
    @Test(arguments: [
        "\"", "'", "`", "\\", "\"\\", "'\\", "\"\"\"", "\"\"\"\\", "'''", "/", "/[", "/\\", "/*", "//", "#", "<", "<!--",
        "<script>", "<style", "</script", "{-", "--[[", "=begin", "<#", "rem", "::", "-", "1e+", "a:", "- ", "k =", "\r\n",
        "\r", "\"\\\r\n", "'\n", "\"\n\"", "=\"\n", "r'", "r\"\\", "$'", "1'", "1'0", "[[", "[=", "[==[", "--[=", "--[=[\n]=",
        "/*/*", "/* /* */", "{-{-", "\"a\":", "case \"a\":", "? 'a' :", "; "
    ])
    func coloursTextThatStopsAnywhere(source: String) throws {
        for language in Self.everyLanguage {
            let painted = try Painted(source, language)
            #expect(painted.text.string == source)
        }
    }

    /// Each of these would make a scanner that starts over at every marker take
    /// time quadratic in the length of the text.
    @Test(arguments: [
        (CodeLanguage.javascript, "`"), (.javascript, "(/["), (.javascript, " /"), (.rust, "' "), (.html, "<script>"),
        (.html, "<a "), (.swift, "\"\"\"\n"), (.yaml, "a:"), (.yaml, " - "), (.yaml, " "), (.batch, "rem "), (.go, "`"),
        (.shell, "\"\n"), (.shell, " '\na"), (.shell, "\\\"\"\n"), (.html, "<a b=\"\nc"), (.lua, "[["), (.lua, "[="),
        (.lua, "[=[]"), (.swift, "/*"), (.swift, "/**/"), (.javascript, "//\n"), (.javascript, "\"a\": "), (.json, "\r")
    ])
    func staysLinearOnHostileInput(language: CodeLanguage, unit: String) {
        let count = CodeHighlighter.maximumHighlightCharacters / unit.utf16.count
        let source = String(repeating: unit, count: count)
        var text: NSAttributedString?
        let elapsed = SuspendingClock().measure {
            text = CodeHighlighter.highlight(text: source, language: language, font: PaperTheme.mono(11))
        }

        #expect(text != nil)
        #expect(elapsed < .seconds(20))
    }

    // MARK: - Helpers

    private static let everyLanguage: [CodeLanguage] = [
        .c, .swift, .java, .groovy, .kotlin, .go, .rust, .dart, .javascript, .python, .ruby, .perl, .r, .elixir, .lua,
        .haskell, .erlang, .clojure, .elisp, .vim, .shell, .powershell, .batch, .sql, .dockerfile, .makefile, .json,
        .yaml, .toml, .ini, .css, .scss, .xml, .html, .vue
    ]

    /// Source, and the parts of it that must come out in each colour. What is
    /// left nil is not checked.
    struct Sample: CustomTestStringConvertible {
        let language: CodeLanguage
        let source: String
        let strings: [String]?
        let comments: [String]?
        let keywords: [String]?

        init(
            _ language: CodeLanguage, _ source: String,
            strings: [String]? = nil, comments: [String]? = nil, keywords: [String]? = nil
        ) {
            self.language = language
            self.source = source
            self.strings = strings
            self.comments = comments
            self.keywords = keywords
        }

        var testDescription: String { "\(language.rawValue): \(source.debugDescription)" }

        func check(sourceLocation: SourceLocation = #_sourceLocation) throws {
            let painted = try Painted(source, language)
            if let strings { #expect(painted.strings == strings, sourceLocation: sourceLocation) }
            if let comments { #expect(painted.comments == comments, sourceLocation: sourceLocation) }
            if let keywords { #expect(painted.keywords == keywords, sourceLocation: sourceLocation) }
        }
    }

    /// Coloured source, read back by colour.
    struct Painted {
        let text: NSAttributedString

        init(_ source: String, _ language: CodeLanguage) throws {
            text = try #require(CodeHighlighter.highlight(text: source, language: language, font: PaperTheme.mono(11)))
        }

        var strings: [String] { runs(in: PaperTheme.Syntax.string) }
        var comments: [String] { runs(in: PaperTheme.Syntax.comment) }
        var keywords: [String] { runs(in: PaperTheme.Syntax.keyword) }
        var keys: [String] { runs(in: PaperTheme.Syntax.key) }
        var numbers: [String] { runs(in: PaperTheme.Syntax.number) }

        /// The colour of the first occurrence of `part`.
        func color(at part: String) throws -> NSColor {
            let range = (text.string as NSString).range(of: part)
            try #require(range.location != NSNotFound)
            return try #require(text.attribute(.foregroundColor, at: range.location, effectiveRange: nil) as? NSColor)
        }

        /// Nested brackets take turns in colours that keywords and strings use
        /// too, so brackets at the ends of such a run are not part of it.
        private func runs(in color: NSColor) -> [String] {
            let sharesColor = PaperTheme.Syntax.bracketDepths.contains(color)
            var runs: [String] = []
            text.enumerateAttribute(.foregroundColor, in: NSRange(location: 0, length: text.length)) { value, range, _ in
                guard value as? NSColor == color else { return }
                var run = (text.string as NSString).substring(with: range)
                if sharesColor { run = run.trimmingCharacters(in: CharacterSet(charactersIn: "()[]{}")) }
                if !run.isEmpty { runs.append(run) }
            }
            return runs
        }
    }
}
