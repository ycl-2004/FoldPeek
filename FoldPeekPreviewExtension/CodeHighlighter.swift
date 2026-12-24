import AppKit

/// How one language is coloured.
///
/// Nothing here parses the file as a document format. The highlighter is a
/// single-pass character scanner over text that has already been read and
/// capped: it recognises comments, strings, numbers, words, and brackets, and
/// assigns colours we choose. It never interprets markup, never resolves a
/// reference, and never reaches outside the string it was handed. Scanning is
/// deliberately hand-written rather than regular-expression based, so no input
/// can drive it into backtracking.
struct CodeGrammar {
    /// Where a comment opener counts. Anywhere else the same characters are code.
    enum Position {
        case anywhere
        /// At the start of the text, or right after one of these units.
        case after(Set<unichar>)
        /// With nothing but these units before it on its line.
        case leading(Set<unichar>)
    }

    /// Strings written between three quotes, which span lines.
    enum TripleQuotes {
        case escaped
        /// As `escaped`, but only the end of a line may follow the opening
        /// quotes, so Swift's `#"""#` stays a one-quote string.
        case block
        /// Every unit is literal, a backslash included.
        case raw
    }

    /// Strings written between backticks, which span lines.
    enum Backtick {
        /// A JavaScript template literal.
        case template
        /// A Go raw string: every unit is literal.
        case raw
    }

    var lineComments: [String] = []
    var lineCommentPosition = Position.anywhere
    var blockComment: (open: String, close: String)?
    var blockCommentPosition = Position.anywhere
    /// A block comment inside another one needs a close of its own.
    var nestsBlockComments = false
    /// Lua's `[[…]]` and `[==[…]==]`: a string, or a comment right after the
    /// opener of a line comment.
    var hasLongBrackets = false
    var stringDelimiters = Set("\"'".utf16)
    /// Takes the unit after it literally, inside a string or out. A backslash.
    var escape: unichar? = 92
    /// The delimiters of strings in which the escape is a character like any
    /// other, so `'C:\'` ends at its second quote.
    var literalDelimiters: Set<unichar> = []
    /// The letter that makes the string right after it literal, as in `r"C:\"`.
    var literalPrefix: unichar?
    /// Set where strings are often written over several lines. In the other
    /// languages that allow it, a quote still open at the end of its line is more
    /// likely part of a pattern or of plain text.
    var stringsSpanLines = false
    var tripleQuotes: TripleQuotes?
    var backtick: Backtick?
    /// Rust and Haskell also write lifetimes and primes with `'`, so it only
    /// opens a literal that closes at once.
    var singleQuoteIsCharacter = false
    /// A quote right after a word is an apostrophe, not the start of a string.
    var quoteAfterWordIsText = false
    /// `/…/` is stepped over, so nothing inside it opens a string or a comment.
    var hasRegexLiterals = false
    var keywords: Set<String> = []
    /// Keywords and line comment openers match in any case. Both are listed
    /// here in lower case.
    var ignoresCase = false
    var highlightsObjectKeys = false
    /// `a ? "b" : c` and `case "b":` put a colon after a string that is no key.
    var hasConditionals = false
    /// Set where a key needs no quotes: what follows it, `:` or `=`.
    var bareKeySeparator: unichar?
    /// What may stand between two digits of a number.
    var digitSeparator: unichar?
    /// In markup a quote is a string only inside a tag.
    var isMarkup = false
    /// Set where the bodies of `script` and `style` are code: the language of
    /// the latter.
    var styleLanguage: CodeLanguage?

    static func grammar(for language: CodeLanguage) -> CodeGrammar {
        switch language {
        case .swift:
            return cFamily.with {
                $0.nestsBlockComments = true
                $0.stringDelimiters = doubleQuote
                $0.tripleQuotes = .block
                $0.keywords = swiftKeywords
            }
        case .c:
            return cFamily.with { $0.digitSeparator = 39 } // C++ writes 10'000.
        case .java:
            return cFamily.with { $0.tripleQuotes = .block }
        case .groovy:
            return cFamily.with { $0.tripleQuotes = .escaped }
        case .kotlin:
            return cFamily.with {
                $0.nestsBlockComments = true
                $0.tripleQuotes = .raw
            }
        case .go:
            return cFamily.with { $0.backtick = .raw }
        case .rust:
            return cFamily.with {
                $0.nestsBlockComments = true
                $0.literalPrefix = 114 // r
                $0.singleQuoteIsCharacter = true
            }
        case .dart:
            return cFamily.with {
                $0.nestsBlockComments = true
                $0.literalPrefix = 114 // r
                $0.tripleQuotes = .escaped
                $0.keywords = dartKeywords
            }
        case .javascript:
            return cFamily.with {
                $0.backtick = .template
                $0.hasRegexLiterals = true
                $0.keywords = javaScriptKeywords
                $0.highlightsObjectKeys = true
                $0.hasConditionals = true
            }
        case .json:
            return CodeGrammar(
                lineComments: ["//"], stringDelimiters: doubleQuote,
                keywords: jsonKeywords, highlightsObjectKeys: true
            )
        case .python:
            return hashComments.with {
                $0.tripleQuotes = .escaped
                $0.keywords = pythonKeywords
            }
        case .ruby:
            return hashComments.with {
                $0.blockComment = ("=begin", "=end")
                $0.blockCommentPosition = .leading([])
                $0.hasRegexLiterals = true
                $0.keywords = rubyKeywords
            }
        case .perl:
            // `$#list` is a list's last index, not a comment.
            return hashComments.with {
                $0.lineCommentPosition = .after(Set(" \t\r\n;{}()".utf16))
                $0.hasRegexLiterals = true
                $0.keywords = perlKeywords
            }
        case .r:
            return hashComments.with {
                $0.stringsSpanLines = true
                $0.keywords = rKeywords
            }
        case .elixir:
            return hashComments.with {
                $0.tripleQuotes = .escaped
                $0.keywords = elixirKeywords
            }
        case .shell:
            return shell
        case .dockerfile:
            return shell.with { $0.keywords.formUnion(dockerfileKeywords) }
        case .makefile:
            return hashComments.with { $0.keywords = makefileKeywords }
        case .powershell:
            return CodeGrammar(
                lineComments: ["#"],
                lineCommentPosition: .after(Set(" \t\r\n;{}()|".utf16)),
                blockComment: ("<#", "#>"),
                escape: 96, // PowerShell escapes with a backtick.
                literalDelimiters: singleQuote, keywords: powerShellKeywords, ignoresCase: true
            )
        case .batch:
            return CodeGrammar(
                lineComments: ["::", "rem"], lineCommentPosition: .leading(Set(" \t@".utf16)),
                stringDelimiters: doubleQuote, escape: nil,
                keywords: batchKeywords, ignoresCase: true
            )
        case .yaml:
            return configuration.with { $0.bareKeySeparator = 58 } // :
        case .toml:
            return hashComments.with {
                $0.literalDelimiters = singleQuote
                $0.tripleQuotes = .escaped
                $0.highlightsObjectKeys = true
                $0.bareKeySeparator = 61 // =
            }
        case .ini:
            return configuration.with { $0.lineComments = ["#", ";"] }
        case .sql:
            // MySQL escapes a quote with a backslash, and its dumps are full of
            // them, so `'C:\'` in the other dialects has to come second.
            return CodeGrammar(
                lineComments: ["--"], blockComment: ("/*", "*/"), stringsSpanLines: true,
                keywords: sqlKeywords, ignoresCase: true
            )
        case .lua:
            return CodeGrammar(lineComments: ["--"], hasLongBrackets: true, keywords: luaKeywords)
        case .haskell:
            return CodeGrammar(
                lineComments: ["--"], blockComment: ("{-", "-}"), nestsBlockComments: true,
                singleQuoteIsCharacter: true, quoteAfterWordIsText: true,
                keywords: haskellKeywords
            )
        case .erlang:
            return CodeGrammar(lineComments: ["%"], keywords: erlangKeywords)
        case .clojure:
            // `'` quotes a form in the Lisps; it never closes.
            return CodeGrammar(
                lineComments: [";"], stringDelimiters: doubleQuote, stringsSpanLines: true,
                keywords: clojureKeywords
            )
        case .elisp:
            return CodeGrammar(
                lineComments: [";"], stringDelimiters: doubleQuote, stringsSpanLines: true,
                keywords: elispKeywords
            )
        case .vim:
            // A `"` that starts a line is a comment; later on it opens a string.
            return CodeGrammar(
                lineComments: ["\""], lineCommentPosition: .leading(Set(" \t".utf16)),
                literalDelimiters: singleQuote, keywords: vimKeywords
            )
        case .css:
            // Plain CSS has no line comments; `//` belongs to a URL.
            return CodeGrammar(blockComment: ("/*", "*/"))
        case .scss:
            return CodeGrammar(
                lineComments: ["//"], lineCommentPosition: .after(Set(" \t\r\n;{}".utf16)),
                blockComment: ("/*", "*/")
            )
        case .xml:
            // Coloured as text with brackets and strings — never rendered.
            return markup
        case .html:
            return markup.with { $0.styleLanguage = .css }
        case .vue:
            return markup.with { $0.styleLanguage = .scss }
        }
    }

    // MARK: - Shared shapes

    private func with(_ change: (inout CodeGrammar) -> Void) -> CodeGrammar {
        var grammar = self
        change(&grammar)
        return grammar
    }

    private static let singleQuote = Set("'".utf16)
    private static let doubleQuote = Set("\"".utf16)
    private static let cFamily = CodeGrammar(
        lineComments: ["//"], blockComment: ("/*", "*/"), keywords: cFamilyKeywords
    )
    private static let hashComments = CodeGrammar(lineComments: ["#"])
    /// `#` opens a comment only at the start of a word: `${#list[@]}` is code.
    private static let shell = hashComments.with {
        $0.lineCommentPosition = .after(Set(" \t\r\n;|&()<>".utf16))
        $0.literalDelimiters = singleQuote
        $0.stringsSpanLines = true
        $0.keywords = shellKeywords
    }
    /// A comment opens only after a blank, so a URL's fragment is not one.
    private static let configuration = hashComments.with {
        $0.lineCommentPosition = .after(Set(" \t\r\n".utf16))
        $0.literalDelimiters = singleQuote
        $0.quoteAfterWordIsText = true
        $0.highlightsObjectKeys = true
    }
    private static let markup = CodeGrammar(
        blockComment: ("<!--", "-->"), escape: nil, stringsSpanLines: true, isMarkup: true
    )

    // MARK: - Keywords

    private static let swiftKeywords: Set<String> = [
        "associatedtype", "class", "deinit", "enum", "extension", "fileprivate", "func", "import",
        "init", "inout", "internal", "let", "open", "operator", "private", "protocol", "public",
        "rethrows", "static", "struct", "subscript", "typealias", "var", "break", "case", "continue",
        "default", "defer", "do", "else", "fallthrough", "for", "guard", "if", "in", "repeat",
        "return", "switch", "where", "while", "as", "catch", "false", "is", "nil", "super", "self",
        "Self", "throw", "throws", "true", "try", "async", "await", "actor", "some", "any", "final",
        "lazy", "override", "required", "weak", "unowned", "mutating", "nonmutating", "indirect"
    ]
    private static let pythonKeywords: Set<String> = [
        "False", "None", "True", "and", "as", "assert", "async", "await", "break", "class",
        "continue", "def", "del", "elif", "else", "except", "finally", "for", "from", "global",
        "if", "import", "in", "is", "lambda", "nonlocal", "not", "or", "pass", "raise", "return",
        "try", "while", "with", "yield", "self", "match", "case"
    ]
    private static let javaScriptKeywords: Set<String> = [
        "async", "await", "break", "case", "catch", "class", "const", "continue", "debugger",
        "default", "delete", "do", "else", "export", "extends", "finally", "for", "function",
        "if", "import", "in", "instanceof", "let", "new", "of", "return", "static", "super",
        "switch", "this", "throw", "try", "typeof", "var", "void", "while", "with", "yield",
        "true", "false", "null", "undefined", "interface", "type", "enum", "implements", "readonly"
    ]
    private static let jsonKeywords: Set<String> = ["true", "false", "null"]
    private static let cFamilyKeywords: Set<String> = [
        "auto", "break", "case", "char", "const", "continue", "default", "do", "double", "else",
        "enum", "extern", "float", "for", "goto", "if", "inline", "int", "long", "register",
        "return", "short", "signed", "sizeof", "static", "struct", "switch", "typedef", "union",
        "unsigned", "void", "volatile", "while", "class", "public", "private", "protected",
        "namespace", "template", "typename", "virtual", "new", "delete", "this", "true", "false",
        "nullptr", "func", "package", "import", "type", "var", "let", "fn", "impl", "trait",
        "match", "pub", "mut", "use", "mod", "self", "null", "final", "abstract", "interface"
    ]
    private static let shellKeywords: Set<String> = [
        "if", "then", "else", "elif", "fi", "case", "esac", "for", "while", "until", "do", "done",
        "function", "in", "select", "time", "return", "export", "local", "readonly", "declare",
        "set", "unset", "source", "echo", "cd", "exit"
    ]
    private static let dockerfileKeywords: Set<String> = [
        "FROM", "RUN", "CMD", "LABEL", "MAINTAINER", "EXPOSE", "ENV", "ADD", "COPY", "ENTRYPOINT",
        "VOLUME", "USER", "WORKDIR", "ARG", "ONBUILD", "STOPSIGNAL", "HEALTHCHECK", "SHELL", "AS"
    ]
    private static let makefileKeywords: Set<String> = [
        "ifeq", "ifneq", "ifdef", "ifndef", "else", "endif", "include", "define", "endef",
        "export", "unexport", "override", "vpath"
    ]
    private static let dartKeywords: Set<String> = [
        "abstract", "as", "assert", "async", "await", "break", "case", "catch", "class", "const",
        "continue", "default", "deferred", "do", "dynamic", "else", "enum", "export", "extends",
        "extension", "external", "factory", "false", "final", "finally", "for", "get", "if",
        "implements", "import", "in", "interface", "is", "late", "library", "mixin", "new", "null",
        "on", "operator", "part", "required", "rethrow", "return", "set", "static", "super",
        "switch", "this", "throw", "true", "try", "typedef", "var", "void", "while", "with", "yield"
    ]
    private static let rubyKeywords: Set<String> = [
        "alias", "and", "begin", "break", "case", "class", "def", "defined", "do", "else", "elsif",
        "end", "ensure", "false", "for", "if", "in", "module", "next", "nil", "not", "or", "redo",
        "require", "require_relative", "rescue", "retry", "return", "self", "super", "then",
        "true", "undef", "unless", "until", "when", "while", "yield"
    ]
    private static let perlKeywords: Set<String> = [
        "do", "else", "elsif", "for", "foreach", "if", "last", "local", "my", "next", "our",
        "package", "redo", "require", "return", "sub", "unless", "until", "use", "while"
    ]
    private static let rKeywords: Set<String> = [
        "break", "else", "FALSE", "for", "function", "if", "in", "Inf", "library", "NA", "NaN",
        "next", "NULL", "repeat", "require", "return", "source", "TRUE", "while"
    ]
    private static let elixirKeywords: Set<String> = [
        "after", "alias", "and", "case", "catch", "cond", "def", "defmacro", "defmodule", "defp",
        "defstruct", "do", "else", "end", "false", "fn", "for", "if", "import", "in", "nil", "not",
        "or", "quote", "raise", "receive", "require", "rescue", "true", "try", "unless",
        "unquote", "use", "when", "with"
    ]
    private static let powerShellKeywords: Set<String> = [
        "begin", "break", "catch", "class", "continue", "data", "do", "dynamicparam", "else",
        "elseif", "end", "enum", "exit", "filter", "finally", "for", "foreach", "from",
        "function", "if", "in", "param", "process", "return", "switch", "throw", "trap", "try",
        "until", "using", "while"
    ]
    private static let batchKeywords: Set<String> = [
        "call", "cd", "chcp", "cls", "copy", "del", "dir", "echo", "else", "endlocal",
        "errorlevel", "exist", "exit", "for", "goto", "if", "in", "mkdir", "move", "not",
        "pause", "popd", "pushd", "ren", "set", "setlocal", "shift", "start", "title"
    ]
    private static let sqlKeywords: Set<String> = [
        "add", "all", "alter", "and", "as", "asc", "avg", "begin", "between", "by", "case",
        "column", "commit", "constraint", "count", "create", "cross", "default", "delete", "desc",
        "distinct", "drop", "else", "end", "exists", "foreign", "from", "full", "group", "having",
        "if", "in", "index", "inner", "insert", "into", "is", "join", "key", "left", "like",
        "limit", "max", "min", "not", "null", "offset", "on", "or", "order", "outer", "primary",
        "references", "right", "rollback", "select", "set", "sum", "table", "then", "transaction",
        "union", "unique", "update", "values", "view", "when", "where", "with"
    ]
    private static let luaKeywords: Set<String> = [
        "and", "break", "do", "else", "elseif", "end", "false", "for", "function", "goto", "if",
        "in", "local", "nil", "not", "or", "repeat", "return", "then", "true", "until", "while"
    ]
    private static let haskellKeywords: Set<String> = [
        "case", "class", "data", "default", "deriving", "do", "else", "if", "import", "in",
        "infix", "infixl", "infixr", "instance", "let", "module", "newtype", "of", "then",
        "type", "where"
    ]
    private static let erlangKeywords: Set<String> = [
        "after", "and", "andalso", "band", "begin", "bnot", "bor", "bxor", "case", "catch",
        "cond", "div", "end", "fun", "if", "let", "maybe", "not", "of", "or", "orelse",
        "receive", "rem", "try", "when", "xor"
    ]
    private static let clojureKeywords: Set<String> = [
        "case", "cond", "def", "defmacro", "defn", "do", "false", "fn", "if", "let", "loop",
        "nil", "ns", "quote", "recur", "require", "true", "var", "when"
    ]
    private static let elispKeywords: Set<String> = [
        "cond", "defconst", "defcustom", "defmacro", "defun", "defvar", "if", "lambda", "let",
        "nil", "progn", "provide", "require", "setq", "t", "unless", "when"
    ]
    private static let vimKeywords: Set<String> = [
        "augroup", "autocmd", "call", "command", "echo", "else", "elseif", "end", "endfor",
        "endfunction", "endif", "endwhile", "execute", "for", "function", "highlight", "if",
        "inoremap", "let", "map", "nmap", "nnoremap", "noremap", "return", "set", "syntax",
        "vnoremap", "while"
    ]
}

enum CodeHighlighter {
    /// Beyond this, colouring is skipped and the text is shown plain. Each
    /// coloured span is an attribute range to store, and a file can hold little
    /// else.
    static let maximumHighlightCharacters = 200_000

    /// How much of a file one opening quote or backtick can colour past its own
    /// line. It may be a stray one, which must not colour what follows it.
    private static let maximumSpanLength = 20_000
    /// How far along a line the closing slash of a `/…/` literal is looked for.
    private static let maximumRegexLength = 500

    /// Returns coloured text, or nil when there is no language to go by or the
    /// text is too large to colour.
    static func highlight(text: String, language: CodeLanguage?, font: NSFont) -> NSAttributedString? {
        guard let language else { return nil }
        let source = text as NSString
        guard source.length > 0, source.length <= maximumHighlightCharacters else { return nil }

        var units = [unichar](repeating: 0, count: source.length)
        source.getCharacters(&units, range: NSRange(location: 0, length: source.length))

        let result = NSMutableAttributedString(
            string: text,
            attributes: [.font: font, .foregroundColor: PaperTheme.Syntax.plain]
        )
        result.beginEditing()
        var bracketDepth = 0
        let spans = scan(units: units, grammar: .grammar(for: language), bracketDepth: &bracketDepth)
        for span in spans {
            result.addAttribute(.foregroundColor, value: span.color, range: span.range)
        }
        result.endEditing()
        return result
    }

    private struct Span {
        var range: NSRange
        let color: NSColor
    }

    /// Where a string ends, and whether it takes the colour of one.
    private struct Literal {
        let end: Int
        var isColored = true
    }

    // MARK: - Scanner

    private static func scan(units: [unichar], grammar: CodeGrammar, bracketDepth: inout Int) -> [Span] {
        var spans: [Span] = []
        var index = 0
        let length = units.count

        let lineComments = grammar.lineComments.map { Array($0.utf16) }
        let blockOpen = grammar.blockComment.map { Array($0.open.utf16) }
        let blockClose = grammar.blockComment.map { Array($0.close.utf16) }
        let nested = grammar.nestsBlockComments ? blockOpen : nil
        var isInTag = false
        // The element whose open tag is being read, when its body is code.
        var codeElementName: String?

        /// Colours from the current position up to `end` and moves there.
        func colour(to end: Int, _ color: NSColor) {
            if let last = spans.last, NSMaxRange(last.range) == index, last.color == color {
                spans[spans.count - 1].range.length += end - index
            } else {
                spans.append(Span(range: NSRange(location: index, length: end - index), color: color))
            }
            index = end
        }

        /// Where the code before the current position ends, blanks and comments
        /// left out.
        func codeEnd() -> Int {
            var end = index
            var last = spans.count - 1
            while true {
                while end > 0, isSpace(units[end - 1]) { end -= 1 }
                guard last >= 0, spans[last].color == PaperTheme.Syntax.comment,
                      NSMaxRange(spans[last].range) == end
                else { return end }
                end = spans[last].range.location
                last -= 1
            }
        }

        while index < length {
            let unit = units[index]

            if let separator = grammar.bareKeySeparator, index == 0 || isLineEnd(units[index - 1]),
               let key = bareKey(units, from: index, separator: separator) {
                index = key.lowerBound
                colour(to: key.upperBound, PaperTheme.Syntax.key)
                continue
            }

            if let open = blockOpen, let close = blockClose, matches(units, open, at: index),
               allows(grammar.blockCommentPosition, at: index, in: units) {
                let end = blockEnd(units, from: index + open.count, close: close, nested: nested)
                colour(to: end, PaperTheme.Syntax.comment)
                continue
            }

            // Before line comments: Lua's `--[[` begins with its line opener.
            if grammar.hasLongBrackets {
                let marker = lineComments.first { matches(units, $0, at: index) }
                if let end = longBracketEnd(units, from: index + (marker?.count ?? 0)) {
                    colour(to: end, marker == nil ? PaperTheme.Syntax.string : PaperTheme.Syntax.comment)
                    continue
                }
            }

            if let start = lineCommentEnd(units, at: index, tokens: lineComments, grammar: grammar) {
                colour(to: scanToLineEnd(units, from: start), PaperTheme.Syntax.comment)
                continue
            }

            if unit == grammar.escape {
                index += 2
                continue
            }

            if grammar.hasRegexLiterals, unit == slash, let end = regexEnd(units, from: index) {
                index = end
                continue
            }

            if grammar.isMarkup {
                if unit == lessThan, index + 1 < length, startsTag(units[index + 1]) {
                    isInTag = true
                    codeElementName = codeElement(units, at: index + 1)
                } else if unit == greaterThan, isInTag {
                    isInTag = false
                    if let name = codeElementName, let style = grammar.styleLanguage,
                       previous(units, index) != slash {
                        let inner = CodeGrammar.grammar(for: name == "script" ? .javascript : style)
                        let start = index + 1
                        let closing = Array("</\(name)".utf16)
                        let end = (start..<length).first {
                            matches(units, closing, at: $0, ignoringCase: true)
                        } ?? length
                        spans += scan(units: Array(units[start..<end]), grammar: inner, bracketDepth: &bracketDepth)
                            .map { Span(range: NSRange(location: start + $0.range.location, length: $0.range.length), color: $0.color) }
                        index = end
                        continue
                    }
                }
            }

            if unit == backquote, let backtick = grammar.backtick {
                if let string = backtickString(units, from: index, backtick) {
                    if string.isColored { colour(to: string.end, PaperTheme.Syntax.string) }
                    index = string.end
                } else {
                    index += 1
                }
                continue
            }

            if grammar.stringDelimiters.contains(unit) {
                if !grammar.isMarkup || isInTag,
                   let string = quotedString(units, from: index, grammar: grammar) {
                    let isKey = grammar.highlightsObjectKeys && colonFollows(units, from: string.end)
                        && !(grammar.hasConditionals && expectsOperand(units, at: codeEnd()))
                    if string.isColored {
                        colour(to: string.end, isKey ? PaperTheme.Syntax.key : PaperTheme.Syntax.string)
                    }
                    index = string.end
                } else {
                    index += 1
                }
                continue
            }

            if isDigit(unit) || (unit == dash && index + 1 < length && isDigit(units[index + 1]) && !isIdentifierBody(previous(units, index))) {
                let end = scanNumber(units, from: index, separator: grammar.digitSeparator)
                colour(to: end, PaperTheme.Syntax.number)
                continue
            }

            if isIdentifierStart(unit) {
                var end = index + 1
                while end < length, isIdentifierBody(units[end]) { end += 1 }
                if end - index <= 24, !grammar.keywords.isEmpty {
                    var word = String(utf16CodeUnits: Array(units[index..<end]), count: end - index)
                    if grammar.ignoresCase { word = word.lowercased() }
                    if grammar.keywords.contains(word) {
                        colour(to: end, PaperTheme.Syntax.keyword)
                    }
                }
                index = end
                continue
            }

            if isOpenBracket(unit) {
                colour(to: index + 1, bracketColor(bracketDepth))
                bracketDepth += 1
                continue
            }

            if isCloseBracket(unit) {
                bracketDepth = max(0, bracketDepth - 1)
                colour(to: index + 1, bracketColor(bracketDepth))
                continue
            }

            index += 1
        }

        return spans
    }

    private static func bracketColor(_ depth: Int) -> NSColor {
        let palette = PaperTheme.Syntax.bracketDepths
        return palette[depth % palette.count]
    }

    // MARK: - Token scanners

    private static func allows(_ position: CodeGrammar.Position, at index: Int, in units: [unichar]) -> Bool {
        switch position {
        case .anywhere:
            return true
        case let .after(boundaries):
            return index == 0 || boundaries.contains(units[index - 1])
        case let .leading(indent):
            var probe = index - 1
            while probe >= 0, !isLineEnd(units[probe]) {
                guard indent.contains(units[probe]) else { return false }
                probe -= 1
            }
            return true
        }
    }

    /// Where the text of a line comment begins, when one opens at `index`.
    private static func lineCommentEnd(
        _ units: [unichar],
        at index: Int,
        tokens: [[unichar]],
        grammar: CodeGrammar
    ) -> Int? {
        for token in tokens where matches(units, token, at: index, ignoringCase: grammar.ignoresCase) {
            let end = index + token.count
            // A word such as `rem` has to end there: `remove` is not a comment.
            if let last = token.last, isIdentifierBody(last), end < units.count, isIdentifierBody(units[end]) {
                continue
            }
            if allows(grammar.lineCommentPosition, at: index, in: units) { return end }
        }
        return nil
    }

    private static func scanToLineEnd(_ units: [unichar], from start: Int) -> Int {
        var index = start
        while index < units.count, !isLineEnd(units[index]) { index += 1 }
        return index
    }

    /// The end of a block whose text begins at `start`. With `nested`, that
    /// opener inside the block begins another one, which has to close first.
    private static func blockEnd(
        _ units: [unichar],
        from start: Int,
        close: [unichar],
        nested open: [unichar]? = nil
    ) -> Int {
        var depth = 1
        var index = start
        while index < units.count {
            if matches(units, close, at: index) {
                index += close.count
                depth -= 1
                if depth == 0 { return index }
            } else if let open, matches(units, open, at: index) {
                index += open.count
                depth += 1
            } else {
                index += 1
            }
        }
        return units.count
    }

    /// The end of the long bracket that opens at `start`, or nil when none does.
    /// `[==[` is closed only by as many equals signs, `]==]`.
    private static func longBracketEnd(_ units: [unichar], from start: Int) -> Int? {
        guard start < units.count, units[start] == openSquare else { return nil }
        var index = start + 1
        while index < units.count, units[index] == equals { index += 1 }
        guard index < units.count, units[index] == openSquare else { return nil }
        return blockEnd(units, from: index + 1, close: [closeSquare] + units[(start + 1)..<index] + [closeSquare])
    }

    /// The string that the quote at `start` opens, or nil when that quote is
    /// only a character of the text.
    private static func quotedString(_ units: [unichar], from start: Int, grammar: CodeGrammar) -> Literal? {
        let delimiter = units[start]
        let before = previous(units, start)
        if grammar.quoteAfterWordIsText, isIdentifierBody(before) { return nil }
        if grammar.singleQuoteIsCharacter, delimiter == apostrophe {
            return characterLiteralEnd(units, from: start).map { Literal(end: $0) }
        }

        let escape = isLiteral(units, from: start, grammar: grammar) ? nil : grammar.escape
        if let triple = grammar.tripleQuotes, matches(units, [delimiter, delimiter, delimiter], at: start),
           triple != .block || endsLine(units, from: start + 3) {
            return Literal(end: tripleQuotedEnd(units, from: start, escape: triple == .raw ? nil : escape))
        }

        var index = start + 1
        while index < units.count, units[index] != delimiter, !isLineEnd(units[index]) {
            index = units[index] == escape ? afterEscape(units, at: index) : index + 1
        }
        guard index < units.count else { return Literal(end: units.count) }
        if units[index] == delimiter { return Literal(end: index + 1) }

        // The string is still open where its line ends. It goes on where the
        // language lets it, unless that would pair the quotes of two different
        // strings: one opens where a value can stand, and none closes right
        // before a word.
        if grammar.stringsSpanLines, isSpace(before) || valuePrefixes.contains(before),
           let string = spanningString(units, from: start, escape: escape),
           string.end == units.count || !isIdentifierBody(units[string.end]) {
            return string
        }
        // Otherwise it stops there rather than swallowing the rest of the file.
        return Literal(end: index)
    }

    /// Whether nothing is escaped in the string that the quote at `start` opens.
    private static func isLiteral(_ units: [unichar], from start: Int, grammar: CodeGrammar) -> Bool {
        let before = previous(units, start)
        if let prefix = grammar.literalPrefix, before == prefix, !isIdentifierBody(previous(units, start - 1)) {
            return true
        }
        // The shell's `$'…'` is there to have escapes.
        return grammar.literalDelimiters.contains(units[start]) && before != dollar
    }

    /// The string from the quote at `start` to the next one like it, on
    /// whichever line that is. A long one is stepped over without a colour, and
    /// only where a string is due, or a stray quote would hide the code up to
    /// the next string. Nil when there is no such string.
    private static func spanningString(_ units: [unichar], from start: Int, escape: unichar?) -> Literal? {
        let isDue = !isSpace(previous(units, start)) || expectsValue(units, before: start)
        let limit = isDue ? units.count : min(units.count, start + maximumSpanLength)
        guard let end = closingQuote(units, from: start, limit: limit, escape: escape) else { return nil }
        return Literal(end: end, isColored: end - start <= maximumSpanLength)
    }

    /// The end of the string that the quote at `start` opens, if it closes
    /// before `limit`.
    private static func closingQuote(
        _ units: [unichar],
        from start: Int,
        limit: Int,
        escape: unichar?
    ) -> Int? {
        var index = start + 1
        while index < limit {
            if units[index] == units[start] { return index + 1 }
            index = units[index] == escape ? afterEscape(units, at: index) : index + 1
        }
        return nil
    }

    /// The position after an escape and what it escapes. A line end can be two
    /// units, and escaping it joins the lines.
    private static func afterEscape(_ units: [unichar], at index: Int) -> Int {
        let next = index + 2
        return next < units.count && units[next - 1] == carriageReturn && units[next] == newline ? next + 1 : next
    }

    private static func endsLine(_ units: [unichar], from start: Int) -> Bool {
        var index = start
        while index < units.count, isBlank(units[index]) { index += 1 }
        return index == units.count || isLineEnd(units[index])
    }

    private static func tripleQuotedEnd(_ units: [unichar], from start: Int, escape: unichar?) -> Int {
        let delimiter = units[start]
        let close = [delimiter, delimiter, delimiter]
        var index = start + close.count
        while index < units.count {
            if units[index] == escape {
                index += 2
                continue
            }
            if matches(units, close, at: index) {
                var end = index + close.count
                // A quoted word may sit right against the closing three.
                while end < units.count, units[end] == delimiter { end += 1 }
                return end
            }
            index += 1
        }
        return units.count
    }

    /// `'a'` and `'\n'` are literals; the `'` of `<'a>` or `x'` is not.
    private static func characterLiteralEnd(_ units: [unichar], from start: Int) -> Int? {
        guard start + 2 < units.count else { return nil }
        if units[start + 1] == backslash {
            // The longest escape is `'\u{10FFFF}'`, twelve units in all.
            var index = start + 3
            while index < min(units.count, start + 12), !isLineEnd(units[index]) {
                if units[index] == apostrophe { return index + 1 }
                index += 1
            }
            return nil
        }
        let width = UTF16.isLeadSurrogate(units[start + 1]) ? 2 : 1
        let close = start + 1 + width
        return close < units.count && units[close] == apostrophe ? close + 1 : nil
    }

    private static func backtickString(
        _ units: [unichar],
        from start: Int,
        _ backtick: CodeGrammar.Backtick
    ) -> Literal? {
        switch backtick {
        case .template:
            return spanningString(units, from: start, escape: backslash)
        case .raw:
            return closingQuote(units, from: start, limit: units.count, escape: nil).map { Literal(end: $0) }
        }
    }

    /// The end of the regular expression literal at `start`, or nil when that
    /// slash divides.
    private static func regexEnd(_ units: [unichar], from start: Int) -> Int? {
        guard expectsValue(units, before: start) else { return nil }

        var isInClass = false
        var index = start + 1
        let limit = min(units.count, start + maximumRegexLength)
        while index < limit, !isLineEnd(units[index]) {
            switch units[index] {
            case backslash: index += 1
            case openSquare: isInClass = true
            case closeSquare: isInClass = false
            case slash where !isInClass: return index + 1
            default: break
            }
            index += 1
        }
        return nil
    }

    /// Whether a value, rather than an operator, comes next at `index`: after
    /// an operator, an opening bracket, a separator, `=>`, or `return`.
    private static func expectsValue(_ units: [unichar], before index: Int) -> Bool {
        var last = index - 1
        while last >= 0, isSpace(units[last]) { last -= 1 }
        guard last >= 0 else { return true }

        let unit = units[last]
        let lead = previous(units, last)
        // `</tag>` is markup in JSX, so a bare `>` does not count.
        if unit == greaterThan { return lead == equals }
        // `i++` and TypeScript's `value!` end a value.
        if unit == plus || unit == dash, lead == unit { return false }
        if unit == exclamation, isIdentifierBody(lead) || lead == closeRound || lead == closeSquare { return false }
        return valuePrefixes.contains(unit) || endsWord(returnWord, units, at: last + 1)
    }

    /// Whether the code that ends at `end` is waiting for the other side of an
    /// operator, or for the value of a `case`.
    private static func expectsOperand(_ units: [unichar], at end: Int) -> Bool {
        end > 0 && operandPrefixes.contains(units[end - 1]) || endsWord(caseWord, units, at: end)
    }

    private static func endsWord(_ word: [unichar], _ units: [unichar], at end: Int) -> Bool {
        let start = end - word.count
        return start >= 0 && matches(units, word, at: start)
            && (start == 0 || !isIdentifierBody(units[start - 1]))
    }

    /// The unquoted key that opens a line: `name:` or `- name:` in YAML,
    /// `name =` in TOML.
    private static func bareKey(_ units: [unichar], from lineStart: Int, separator: unichar) -> Range<Int>? {
        var index = lineStart
        while index < units.count {
            if isBlank(units[index]) {
                index += 1
            } else if separator == colon, units[index] == dash, index + 1 < units.count, isBlank(units[index + 1]) {
                index += 2
            } else {
                break
            }
        }
        let start = index
        guard start < units.count, !keylessStarts.contains(units[start]) else { return nil }

        if separator != colon {
            while index < units.count, isIdentifierBody(units[index]) || units[index] == dash || units[index] == dot {
                index += 1
            }
            let end = index
            while index < units.count, isBlank(units[index]) { index += 1 }
            return end > start && index < units.count && units[index] == separator ? start..<end : nil
        }

        while index < units.count, !isLineEnd(units[index]) {
            let unit = units[index]
            if unit == colon, index + 1 == units.count || isSpace(units[index + 1]) { return start..<index }
            // A comment, or a quote after a space, makes the line a sentence or
            // a command, such as a script inside a block, rather than a key.
            if isSpace(previous(units, index)), unit == hash || unit == apostrophe || unit == quotationMark {
                return nil
            }
            index += 1
        }
        return nil
    }

    private static func startsTag(_ unit: unichar) -> Bool {
        isLetter(unit) || unit == slash || unit == exclamation || unit == question
    }

    /// `script` or `style` when the tag name at `index` is one of them.
    private static func codeElement(_ units: [unichar], at index: Int) -> String? {
        ["script", "style"].first { name in
            let end = index + name.utf16.count
            return matches(units, Array(name.utf16), at: index, ignoringCase: true)
                && end < units.count
                && (isSpace(units[end]) || units[end] == greaterThan || units[end] == slash)
        }
    }

    private static func scanNumber(_ units: [unichar], from start: Int, separator: unichar?) -> Int {
        var index = start
        if units[index] == dash { index += 1 }
        while index < units.count {
            let unit = units[index]
            if isHexDigit(unit) || unit == dot || unit == underscore {
                index += 1
            } else if (unit == plus || unit == dash),
                      index > start,
                      units[index - 1] == eLower || units[index - 1] == eUpper {
                index += 1
            } else if unit == separator, isHexDigit(previous(units, index)),
                      index + 1 < units.count, isHexDigit(units[index + 1]) {
                index += 1
            } else {
                break
            }
        }
        return index
    }

    private static func colonFollows(_ units: [unichar], from index: Int) -> Bool {
        var probe = index
        while probe < units.count, isSpace(units[probe]) { probe += 1 }
        return probe < units.count && units[probe] == colon
    }

    private static func previous(_ units: [unichar], _ index: Int) -> unichar {
        index > 0 ? units[index - 1] : space
    }

    /// With `ignoringCase`, `token` is given in lower case.
    private static func matches(
        _ units: [unichar],
        _ token: [unichar],
        at index: Int,
        ignoringCase: Bool = false
    ) -> Bool {
        guard !token.isEmpty, index + token.count <= units.count else { return false }
        for offset in 0..<token.count {
            var unit = units[index + offset]
            if ignoringCase, unit >= 65, unit <= 90 { unit += 32 }
            if unit != token[offset] { return false }
        }
        return true
    }

    // MARK: - Character classes

    private static let newline: unichar = 10
    private static let carriageReturn: unichar = 13
    private static let space: unichar = 32
    private static let exclamation: unichar = 33
    private static let quotationMark: unichar = 34
    private static let hash: unichar = 35
    private static let dollar: unichar = 36
    private static let apostrophe: unichar = 39
    private static let closeRound: unichar = 41
    private static let plus: unichar = 43
    private static let dash: unichar = 45
    private static let dot: unichar = 46
    private static let slash: unichar = 47
    private static let colon: unichar = 58
    private static let lessThan: unichar = 60
    private static let equals: unichar = 61
    private static let greaterThan: unichar = 62
    private static let question: unichar = 63
    private static let eUpper: unichar = 69
    private static let openSquare: unichar = 91
    private static let backslash: unichar = 92
    private static let closeSquare: unichar = 93
    private static let underscore: unichar = 95
    private static let backquote: unichar = 96
    private static let eLower: unichar = 101

    private static let returnWord = Array("return".utf16)
    private static let caseWord = Array("case".utf16)
    /// What may stand before a value, such as a string or a `/…/` literal. `<`
    /// and `}` are left out, since JSX writes `</tag>` and `{value} />`.
    private static let valuePrefixes = Set("(,=:[!&|?;{+-*%~^".utf16)
    /// The same without what comes before the key of an object.
    private static let operandPrefixes = valuePrefixes.subtracting("{,;".utf16)
    /// A line beginning with one of these has no unquoted key.
    private static let keylessStarts = Set("#\"'[]{}&*!|>%@`?:,\r\n".utf16)

    /// Files from the classic Mac end their lines with a carriage return alone.
    private static func isLineEnd(_ unit: unichar) -> Bool { unit == newline || unit == carriageReturn }
    private static func isDigit(_ unit: unichar) -> Bool { unit >= 48 && unit <= 57 }
    private static func isHexDigit(_ unit: unichar) -> Bool { isDigit(unit) || isHexLetter(unit) }
    private static func isBlank(_ unit: unichar) -> Bool { unit == 32 || unit == 9 }
    private static func isSpace(_ unit: unichar) -> Bool { unit == 32 || unit == 9 || unit == 10 || unit == 13 }
    private static func isLetter(_ unit: unichar) -> Bool {
        (unit >= 97 && unit <= 122) || (unit >= 65 && unit <= 90)
    }
    private static func isHexLetter(_ unit: unichar) -> Bool {
        (unit >= 97 && unit <= 102) || (unit >= 65 && unit <= 70) || unit == 120 || unit == 88
    }
    private static func isIdentifierStart(_ unit: unichar) -> Bool {
        isLetter(unit) || unit == underscore || unit == dollar
    }
    private static func isIdentifierBody(_ unit: unichar) -> Bool {
        isIdentifierStart(unit) || isDigit(unit)
    }
    private static func isOpenBracket(_ unit: unichar) -> Bool {
        unit == 40 || unit == 91 || unit == 123
    }
    private static func isCloseBracket(_ unit: unichar) -> Bool {
        unit == 41 || unit == 93 || unit == 125
    }
}
