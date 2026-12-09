// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation

/// What a piece of source code is, for colouring it.
public enum TokenKind: String, Sendable, CaseIterable {
    case keyword, literal, type, function, string, number, comment, attribute, variable, tag, key, heading
}

public struct Token: Equatable, Sendable {
    /// In UTF-16 code units, as `NSString` counts.
    public var start: Int
    public var length: Int
    public var kind: TokenKind
    public init(start: Int, length: Int, kind: TokenKind) { self.start = start; self.length = length; self.kind = kind }
}

/// How one language looks, as much as colouring it needs. Not a parser: it is quick, and wrong only in odd corners.
public struct Language: Sendable {
    public enum Mode: Sendable { case code, markup, markdown }
    public let name: String
    public let mode: Mode
    let lineComments: [[UInt16]]
    let blockComment: (open: [UInt16], close: [UInt16])?
    let quotes: Set<UInt16>
    /// Quotes whose strings can go on past the end of the line, like JavaScript's backticks.
    let longQuotes: Set<UInt16>
    /// Strings in three quotes, like Python's and Swift's, which can go on for lines.
    let tripleQuotes: Bool
    let escapes: Bool
    let keywords: Set<String>
    let literals: Set<String>
    let types: Set<String>
    let capitalizedTypes: Bool
    let attributes: Set<UInt16>
    let variables: Set<UInt16>
    /// What follows a key that needs no quotes, like ":" in YAML.
    let bareKey: UInt16?
    /// Whether a string followed by ":" is a key, as in JSON.
    let quotedKeys: Bool
    /// Whether "-" can be inside a name, as in CSS and YAML.
    let dashes: Bool
    let caseless: Bool

    init(_ name: String, mode: Mode = .code, line: [String] = [], block: (String, String)? = nil, quotes: String = "\"'", long: String = "",
         triple: Bool = false, escapes: Bool = true, keywords: String = "", literals: String = "", types: String = "", capitalizedTypes: Bool = false,
         attributes: String = "", variables: String = "", bareKey: Character? = nil, quotedKeys: Bool = false, dashes: Bool = false, caseless: Bool = false) {
        func u(_ s: String) -> Set<UInt16> { Set(s.utf16) }
        func words(_ s: String) -> Set<String> { Set(s.split(separator: " ").map { caseless ? $0.lowercased() : String($0) }) }
        self.name = name; self.mode = mode
        lineComments = line.map { Array($0.utf16) }
        blockComment = block.map { (Array($0.0.utf16), Array($0.1.utf16)) }
        self.quotes = u(quotes); longQuotes = u(long); tripleQuotes = triple; self.escapes = escapes
        self.caseless = caseless
        self.keywords = words(keywords); self.literals = words(literals); self.types = words(types); self.capitalizedTypes = capitalizedTypes
        self.attributes = u(attributes); self.variables = u(variables)
        self.bareKey = bareKey.flatMap { $0.utf16.first }
        self.quotedKeys = quotedKeys; self.dashes = dashes
    }

    // MARK: The languages

    private static let cWords = "auto break case const continue default do else enum extern for goto if inline register restrict return sizeof static struct switch typedef union volatile while"
    private static let cTypes = "void char short int long float double signed unsigned bool size_t ssize_t int8_t int16_t int32_t int64_t uint8_t uint16_t uint32_t uint64_t uintptr_t intptr_t FILE BOOL id instancetype"
    private static let cppWords = "alignas alignof and asm catch class constexpr const_cast consteval constinit co_await co_return co_yield decltype delete dynamic_cast explicit export friend mutable namespace new noexcept not operator or override final private protected public reinterpret_cast requires static_assert static_cast template this thread_local throw try typeid typename using virtual xor concept"
    private static let jsWords = "async await break case catch class const continue debugger default delete do else export extends finally for from function get if import in instanceof let new of return set static super switch throw try typeof var void while with yield as"
    private static let tsWords = "abstract declare enum implements interface keyof namespace private protected public readonly type infer is satisfies override module"

    public static let swift = Language("Swift", line: ["//"], block: ("/*", "*/"), quotes: "\"", triple: true,
        keywords: "actor any as associatedtype async await break case catch class consume continue convenience default defer deinit didSet do dynamic else enum extension fallthrough fileprivate final for func get guard if import in indirect infix init inout internal is isolated lazy let macro mutating nonisolated nonmutating open operator optional override package postfix precedencegroup prefix private protocol public repeat required rethrows return set some static struct subscript super switch throw throws try typealias unowned var weak where while willSet borrowing consuming sending",
        literals: "true false nil self Self", capitalizedTypes: true, attributes: "@#")
    public static let javaScript = Language("JavaScript", line: ["//"], block: ("/*", "*/"), long: "`", keywords: jsWords,
        literals: "true false null undefined this NaN Infinity", capitalizedTypes: true, attributes: "@")
    public static let typeScript = Language("TypeScript", line: ["//"], block: ("/*", "*/"), long: "`", keywords: jsWords + " " + tsWords,
        literals: "true false null undefined this NaN Infinity", types: "string number boolean any unknown never object symbol bigint void", capitalizedTypes: true, attributes: "@")
    public static let json = Language("JSON", line: ["//"], block: ("/*", "*/"), quotes: "\"", literals: "true false null", quotedKeys: true)
    public static let python = Language("Python", line: ["#"], triple: true,
        keywords: "and as assert async await break class continue def del elif else except finally for from global if import in is lambda match case nonlocal not or pass raise return try while with yield",
        literals: "True False None self cls", types: "int float str bytes bool list dict set tuple object", capitalizedTypes: true, attributes: "@")
    public static let rust = Language("Rust", line: ["//"], block: ("/*", "*/"), quotes: "\"",
        keywords: "as async await break const continue crate dyn else enum extern fn for if impl in let loop match mod move mut pub ref return static struct super trait type union unsafe use where while",
        literals: "true false self Self", types: "i8 i16 i32 i64 i128 isize u8 u16 u32 u64 u128 usize f32 f64 bool char str String", capitalizedTypes: true, attributes: "#")
    public static let go = Language("Go", line: ["//"], block: ("/*", "*/"), long: "`",
        keywords: "break case chan const continue default defer else fallthrough for func go goto if import interface map package range return select struct switch type var",
        literals: "true false nil iota", types: "bool byte complex64 complex128 error float32 float64 int int8 int16 int32 int64 rune string uint uint8 uint16 uint32 uint64 uintptr any")
    public static let c = Language("C", line: ["//"], block: ("/*", "*/"), keywords: cWords, literals: "true false NULL nullptr", types: cTypes, attributes: "#")
    public static let cpp = Language("C++", line: ["//"], block: ("/*", "*/"), keywords: cWords + " " + cppWords, literals: "true false NULL nullptr this",
        types: cTypes + " string vector map set unique_ptr shared_ptr std auto", attributes: "#")
    public static let objectiveC = Language("Objective-C", line: ["//"], block: ("/*", "*/"), keywords: cWords + " self super",
        literals: "YES NO nil Nil NULL true false", types: cTypes, capitalizedTypes: true, attributes: "#@")
    public static let java = Language("Java", line: ["//"], block: ("/*", "*/"), triple: true,
        keywords: "abstract assert break case catch class const continue default do else enum extends final finally for goto if implements import instanceof interface native new package private protected public return static strictfp super switch synchronized throw throws transient try var void volatile while record sealed permits yield",
        literals: "true false null this", types: "boolean byte char short int long float double", capitalizedTypes: true, attributes: "@")
    public static let kotlin = Language("Kotlin", line: ["//"], block: ("/*", "*/"), quotes: "\"'", triple: true,
        keywords: "as break class continue do else for fun if in interface is object package return super throw try typealias typeof val var when while by catch constructor delegate dynamic field file finally get import init param property receiver set setparam where actual abstract annotation companion const crossinline data enum expect external final infix inline inner internal lateinit noinline open operator out override private protected public reified sealed suspend tailrec vararg",
        literals: "true false null this", capitalizedTypes: true, attributes: "@")
    public static let cSharp = Language("C#", line: ["//"], block: ("/*", "*/"),
        keywords: "abstract as base break case catch checked class const continue default delegate do else enum event explicit extern finally fixed for foreach goto if implicit in interface internal is lock namespace new operator out override params private protected public readonly ref return sealed sizeof stackalloc static struct switch throw try typeof unchecked unsafe using virtual volatile while async await var get set init record when where yield",
        literals: "true false null this", types: "bool byte char decimal double float int long object sbyte short string uint ulong ushort void dynamic", capitalizedTypes: true, attributes: "#")
    public static let ruby = Language("Ruby", line: ["#"],
        keywords: "alias and begin break case class def defined? do else elsif end ensure for if in module next not or redo rescue retry return super then undef unless until when while yield require require_relative attr_accessor attr_reader attr_writer private protected public lambda proc",
        literals: "true false nil self", capitalizedTypes: true, variables: "@$")
    public static let php = Language("PHP", line: ["//", "#"], block: ("/*", "*/"),
        keywords: "abstract and as break callable case catch class clone const continue declare default do echo else elseif empty enddeclare endfor endforeach endif endswitch endwhile extends final finally fn for foreach function global goto if implements include include_once instanceof insteadof interface isset list match namespace new or print private protected public readonly require require_once return static switch throw trait try unset use var while xor yield",
        literals: "true false null TRUE FALSE NULL", capitalizedTypes: true, variables: "$")
    public static let shell = Language("Shell", line: ["#"], escapes: true,
        keywords: "if then else elif fi for while until do done case esac in function select return break continue exit export local readonly declare typeset unset shift source alias set echo printf read cd eval exec trap test",
        literals: "true false", variables: "$")
    public static let css = Language("CSS", line: [], block: ("/*", "*/"), keywords: "important", attributes: "@", variables: "$", dashes: true)
    public static let scss = Language("SCSS", line: ["//"], block: ("/*", "*/"), keywords: "important", attributes: "@", variables: "$", dashes: true)
    public static let markup = Language("HTML", mode: .markup, dashes: true)
    public static let yaml = Language("YAML", line: ["#"], literals: "true false null yes no on off True False Null", bareKey: ":", quotedKeys: true, dashes: true)
    public static let toml = Language("TOML", line: ["#", ";"], triple: true, literals: "true false", bareKey: "=", dashes: true)
    public static let sql = Language("SQL", line: ["--"], block: ("/*", "*/"),
        keywords: "select from where and or not insert into values update set delete create table drop alter add column index view primary key foreign references join inner left right outer full on as group by order having limit offset union all distinct case when then else end is null like in between exists begin commit rollback transaction default unique constraint check if with returning asc desc",
        literals: "true false", types: "int integer bigint smallint text varchar char boolean date timestamp real float double numeric decimal blob serial", caseless: true)
    public static let lua = Language("Lua", line: ["--"], block: ("--[[", "]]"),
        keywords: "and break do else elseif end for function goto if in local not or repeat return then until while", literals: "true false nil self")
    public static let dart = Language("Dart", line: ["//"], block: ("/*", "*/"), triple: true,
        keywords: "abstract as assert async await break case catch class const continue covariant default deferred do dynamic else enum export extends extension external factory final finally for get hide if implements import in interface is late library mixin new on operator part required rethrow return set show static super switch sync throw try typedef var void while with yield",
        literals: "true false null this", capitalizedTypes: true, attributes: "@")
    public static let scala = Language("Scala", line: ["//"], block: ("/*", "*/"), triple: true,
        keywords: "abstract case catch class def do else enum extends final finally for forSome given if implicit import lazy match new object override package private protected return sealed super then throw trait try type val var while with yield using",
        literals: "true false null this", capitalizedTypes: true, attributes: "@")
    public static let makefile = Language("Makefile", line: ["#"], keywords: "ifeq ifneq ifdef ifndef else endif include define endef export override", variables: "$")
    public static let dockerfile = Language("Dockerfile", line: ["#"],
        keywords: "FROM RUN CMD LABEL MAINTAINER EXPOSE ENV ADD COPY ENTRYPOINT VOLUME USER WORKDIR ARG ONBUILD STOPSIGNAL HEALTHCHECK SHELL AS", variables: "$")
    public static let markdown = Language("Markdown", mode: .markdown)
    public static let diff = Language("Diff", line: [], quotes: "")

    /// The language for a file, from its name, or nil for plain text.
    public static func forFile(_ name: String) -> Language? {
        let lower = name.lowercased()
        switch lower {
        case "makefile", "gnumakefile": return makefile
        case "dockerfile", "containerfile": return dockerfile
        case "gemfile", "rakefile", "podfile", "fastfile", "brewfile": return ruby
        case ".zshrc", ".bashrc", ".bash_profile", ".profile", ".zprofile", ".zshenv", ".envrc", ".env": return shell
        case ".gitignore", ".gitattributes", ".gitconfig", ".editorconfig", ".npmrc": return toml
        case "package.resolved", ".swiftlint.yml": return lower.hasSuffix("yml") ? yaml : json
        default: break
        }
        if lower.hasPrefix("dockerfile.") { return dockerfile }
        // .env.local, .env.production, and Docker's web.env.
        if EnvFile.style(forFile: lower) == .dotenv { return shell }
        let ext = (lower as NSString).pathExtension
        return ext.isEmpty ? nil : named(ext)
    }

    /// The language for an extension or for the name after a Markdown code fence, like "swift" or "js".
    public static func named(_ hint: String) -> Language? {
        switch hint.lowercased() {
        case "swift": swift
        case "js", "mjs", "cjs", "jsx", "javascript", "node": javaScript
        case "ts", "mts", "cts", "tsx", "typescript": typeScript
        case "json", "jsonc", "json5", "geojson", "webmanifest", "resolved": json
        case "py", "pyw", "pyi", "python", "gyp": python
        case "rs", "rust": rust
        case "go", "golang": go
        case "c", "h": c
        case "cpp", "cc", "cxx", "c++", "hpp", "hh", "hxx", "ipp", "ino": cpp
        case "m", "mm", "objc", "objective-c", "objectivec": objectiveC
        case "java": java
        case "kt", "kts", "kotlin": kotlin
        case "cs", "csharp", "c#": cSharp
        case "rb", "ruby", "gemspec", "rake": ruby
        case "php", "phtml": php
        case "sh", "bash", "zsh", "fish", "ksh", "command", "shell", "console", "shellsession": shell
        case "css", "less": css
        case "scss", "sass": scss
        case "html", "htm", "xhtml", "xml", "svg", "plist", "xib", "storyboard", "vue", "svelte", "xsl", "xslt", "rss", "atom", "csproj", "entitlements": markup
        case "yml", "yaml": yaml
        case "toml", "ini", "cfg", "conf", "properties", "editorconfig": toml
        case "sql", "psql", "mysql", "sqlite": sql
        case "lua": lua
        case "dart": dart
        case "scala", "sc", "sbt": scala
        case "mk", "make", "makefile": makefile
        case "dockerfile", "docker": dockerfile
        case "md", "markdown", "mdown", "mkd", "mdx": markdown
        case "diff", "patch": diff
        default: nil
        }
    }
}

/// Finds the parts of source code worth colouring.
public enum Syntax {
    /// Where a piece of text left off, for colouring the next piece: a long file shown a block at a time.
    public struct State: Equatable, Sendable {
        enum Inside: Equatable, Sendable { case nothing, comment, string(UInt16, triple: Bool), fence }
        var inside = Inside.nothing
        var inTag = false
        public init() {}
    }

    public static func tokens(_ text: String, _ language: Language) -> [Token] {
        var s = State()
        return tokens(Array(text.utf16), language, &s)
    }

    public static func tokens(_ u: [UInt16], _ language: Language, _ state: inout State) -> [Token] {
        var out: [Token] = []
        switch language.mode {
        case .code: Code(u: u, l: language).run(&state, &out)
        case .markup: Markup(u: u, l: language).run(&state, &out)
        case .markdown: MarkdownSource(u: u).run(&state, &out)
        }
        if language.name == "Diff" { diffLines(u, &out) }
        return out
    }

    // MARK: Characters

    static let newline: UInt16 = 10, space: UInt16 = 32, tab: UInt16 = 9, backslash: UInt16 = 92
    static func isLetter(_ c: UInt16) -> Bool { (c >= 65 && c <= 90) || (c >= 97 && c <= 122) || c == 95 || c >= 0x80 }
    static func isDigit(_ c: UInt16) -> Bool { c >= 48 && c <= 57 }
    static func isName(_ c: UInt16, dashes: Bool = false) -> Bool { isLetter(c) || isDigit(c) || (dashes && c == 45) }
    static func matches(_ u: [UInt16], _ i: Int, _ p: [UInt16]) -> Bool {
        guard !p.isEmpty, i + p.count <= u.count else { return false }
        for k in 0..<p.count where u[i + k] != p[k] { return false }
        return true
    }
    static func lineEnd(_ u: [UInt16], _ i: Int) -> Int {
        var j = i
        while j < u.count, u[j] != newline { j += 1 }
        return j
    }
    /// The next character that isn't a space or a tab, on the same line.
    static func next(_ u: [UInt16], _ i: Int) -> UInt16? {
        var j = i
        while j < u.count, u[j] == space || u[j] == tab { j += 1 }
        return j < u.count ? u[j] : nil
    }
    static func find(_ u: [UInt16], _ p: [UInt16], from i: Int) -> Int? {
        var j = i
        while j + p.count <= u.count { if matches(u, j, p) { return j }; j += 1 }
        return nil
    }

    // MARK: Code

    private struct Code {
        let u: [UInt16], l: Language

        func run(_ state: inout State, _ out: inout [Token]) {
            let n = u.count
            var i = 0
            func emit(_ a: Int, _ b: Int, _ k: TokenKind) { if b > a { out.append(Token(start: a, length: b - a, kind: k)) } }
            switch state.inside {
            case .comment: let e = comment(from: 0, &state); emit(0, e, .comment); i = e
            case .string(let q, let triple): let e = string(from: 0, quote: q, triple: triple, &state); emit(0, e, .string); i = e
            default: state.inside = .nothing
            }
            while i < n {
                let c = u[i]
                if let p = l.lineComments.first(where: { matches(u, i, $0) }), p.first != 35 || i == 0 || !isName(u[i - 1]) && u[i - 1] != 36 {
                    let e = lineEnd(u, i); emit(i, e, .comment); i = e; continue
                }
                if let b = l.blockComment, matches(u, i, b.open) {
                    let e = comment(from: i + b.open.count, &state); emit(i, e, .comment); i = e; continue
                }
                if l.quotes.contains(c) || l.longQuotes.contains(c) {
                    let triple = l.tripleQuotes && i + 2 < n && u[i + 1] == c && u[i + 2] == c
                    let e = string(from: i + (triple ? 3 : 1), quote: c, triple: triple, &state)
                    emit(i, e, l.quotedKeys && state.inside == .nothing && next(u, e) == 58 ? .key : .string)
                    i = e; continue
                }
                if isDigit(c), i == 0 || !isName(u[i - 1]) {
                    var j = i + 1
                    while j < n, isName(u[j]) || (u[j] == 46 && j + 1 < n && isDigit(u[j + 1])) { j += 1 }
                    emit(i, j, .number); i = j; continue
                }
                if (l.attributes.contains(c) || l.variables.contains(c)), i + 1 < n, isLetter(u[i + 1]) || (l.variables.contains(c) && u[i + 1] == 123) {
                    var j = i + 1
                    if u[j] == 123 { while j < n, u[j] != 125, u[j] != newline { j += 1 }; if j < n, u[j] == 125 { j += 1 } }
                    else { while j < n, isName(u[j], dashes: l.dashes) { j += 1 } }
                    emit(i, j, l.attributes.contains(c) ? .attribute : .variable); i = j; continue
                }
                if l.variables.contains(c), i + 1 < n, isDigit(u[i + 1]) || [64, 35, 63, 42, 33].contains(u[i + 1]) {
                    emit(i, i + 2, .variable); i += 2; continue
                }
                if isLetter(c), i == 0 || !isName(u[i - 1]) {
                    var j = i + 1
                    while j < n, isName(u[j], dashes: l.dashes) { j += 1 }
                    // Ruby's `defined?` and Rust's `println!`.
                    if j < n, u[j] == 63 || u[j] == 33, l.keywords.contains(String(decoding: u[i...j], as: UTF16.self)) { j += 1 }
                    if let k = kind(i, j) { emit(i, j, k) }
                    i = j; continue
                }
                i += 1
            }
        }

        private func kind(_ a: Int, _ b: Int) -> TokenKind? {
            let raw = String(decoding: u[a..<b], as: UTF16.self), word = l.caseless ? raw.lowercased() : raw
            let after = next(u, b)
            if let k = l.bareKey, after == k, a == 0 || isKeyStart(a) { return .key }
            if l.keywords.contains(word) { return .keyword }
            if l.literals.contains(word) { return .literal }
            if l.types.contains(word) { return .type }
            if after == 40 { return .function }
            if l.capitalizedTypes, u[a] >= 65, u[a] <= 90 { return .type }
            return nil
        }

        /// Whether a bare key starts here: first on its line, after a list dash, or after "{" or ",".
        private func isKeyStart(_ a: Int) -> Bool {
            var j = a - 1
            while j >= 0, u[j] == space || u[j] == tab { j -= 1 }
            if j < 0 { return true }
            if u[j] == 45, j == 0 || u[j - 1] == space || u[j - 1] == tab || u[j - 1] == newline { return true }
            return u[j] == newline || u[j] == 123 || u[j] == 44
        }

        private func comment(from i: Int, _ state: inout State) -> Int {
            guard let close = l.blockComment?.close else { return i }
            if let e = find(u, close, from: i) { state.inside = .nothing; return e + close.count }
            state.inside = .comment
            return u.count
        }

        private func string(from i: Int, quote q: UInt16, triple: Bool, _ state: inout State) -> Int {
            let long = triple || l.longQuotes.contains(q)
            var j = i
            while j < u.count {
                let c = u[j]
                if c == backslash, l.escapes { j += 2; continue }
                if c == q {
                    if !triple { state.inside = .nothing; return j + 1 }
                    if j + 2 < u.count, u[j + 1] == q, u[j + 2] == q { state.inside = .nothing; return j + 3 }
                }
                if c == newline, !long { state.inside = .nothing; return j }
                j += 1
            }
            state.inside = long ? .string(q, triple: triple) : .nothing
            return u.count
        }
    }

    // MARK: HTML and XML

    private struct Markup {
        let u: [UInt16], l: Language
        static let open = Array("<!--".utf16), close = Array("-->".utf16)

        func run(_ state: inout State, _ out: inout [Token]) {
            let n = u.count
            var i = 0
            func emit(_ a: Int, _ b: Int, _ k: TokenKind) { if b > a { out.append(Token(start: a, length: b - a, kind: k)) } }
            func quoted(_ from: Int, _ q: UInt16) -> Int {
                var j = from
                while j < n, u[j] != q { j += 1 }
                if j < n { state.inside = .nothing; return j + 1 }
                state.inside = .string(q, triple: false); return n
            }
            switch state.inside {
            case .comment:
                if let e = find(u, Self.close, from: 0) { emit(0, e + 3, .comment); i = e + 3; state.inside = .nothing } else { emit(0, n, .comment); i = n }
            case .string(let q, _): let e = quoted(0, q); emit(0, e, .string); i = e
            default: state.inside = .nothing
            }
            while i < n {
                let c = u[i]
                if state.inTag {
                    if c == 62 { emit(i, i + 1, .tag); state.inTag = false; i += 1; continue }
                    if c == 47 || c == 63, i + 1 < n, u[i + 1] == 62 { emit(i, i + 2, .tag); state.inTag = false; i += 2; continue }
                    if c == 34 || c == 39 { let e = quoted(i + 1, c); emit(i, e, .string); i = e; continue }
                    if isLetter(c) {
                        var j = i + 1
                        while j < n, isName(u[j], dashes: true) || u[j] == 58 || u[j] == 46 { j += 1 }
                        emit(i, j, .attribute); i = j; continue
                    }
                    i += 1; continue
                }
                if matches(u, i, Self.open) {
                    if let e = find(u, Self.close, from: i + 4) { emit(i, e + 3, .comment); i = e + 3 } else { emit(i, n, .comment); state.inside = .comment; i = n }
                    continue
                }
                if c == 60, i + 1 < n, isLetter(u[i + 1]) || [47, 33, 63].contains(u[i + 1]) {
                    var j = i + 1
                    if [47, 33, 63].contains(u[j]) { j += 1 }
                    while j < n, isName(u[j], dashes: true) || u[j] == 58 || u[j] == 46 { j += 1 }
                    emit(i, j, .tag); state.inTag = true; i = j; continue
                }
                if c == 38 {
                    var j = i + 1
                    while j < n, j - i < 12, isName(u[j]) || u[j] == 35 { j += 1 }
                    if j < n, u[j] == 59, j > i + 1 { emit(i, j + 1, .literal); i = j + 1; continue }
                }
                i += 1
            }
        }
    }

    // MARK: Markdown, as written

    private struct MarkdownSource {
        let u: [UInt16]
        static let fence = Array("```".utf16), tildes = Array("~~~".utf16)

        func run(_ state: inout State, _ out: inout [Token]) {
            let n = u.count
            var i = 0
            func emit(_ a: Int, _ b: Int, _ k: TokenKind) { if b > a { out.append(Token(start: a, length: b - a, kind: k)) } }
            while i < n {
                let e = lineEnd(u, i)
                var s = i
                while s < e, u[s] == space || u[s] == tab { s += 1 }
                let isFence = matches(u, s, Self.fence) || matches(u, s, Self.tildes)
                if state.inside == .fence || isFence {
                    emit(i, e, .string)
                    if isFence { state.inside = state.inside == .fence ? .nothing : .fence }
                } else if s < e, u[s] == 35 {
                    emit(s, e, .heading)
                } else {
                    if s < e, u[s] == 62 { emit(s, s + 1, .comment) }
                    if s < e, [45, 42, 43].contains(u[s]), s + 1 < e, u[s + 1] == space { emit(s, s + 1, .keyword) }
                    inline(s, e, &out)
                }
                i = e + 1
            }
        }

        private func inline(_ a: Int, _ b: Int, _ out: inout [Token]) {
            var i = a
            while i < b {
                if u[i] == 96, let close = (i + 1..<b).first(where: { u[$0] == 96 }) {
                    out.append(Token(start: i, length: close + 1 - i, kind: .string)); i = close + 1; continue
                }
                if u[i] == 93, i + 1 < b, u[i + 1] == 40, let close = (i + 2..<b).first(where: { u[$0] == 41 }) {
                    out.append(Token(start: i + 1, length: close - i, kind: .attribute)); i = close + 1; continue
                }
                i += 1
            }
        }
    }

    // MARK: Diffs

    private static func diffLines(_ u: [UInt16], _ out: inout [Token]) {
        var i = 0
        while i < u.count {
            let e = lineEnd(u, i)
            if i < e {
                switch u[i] {
                case 43: out.append(Token(start: i, length: e - i, kind: .string))
                case 45: out.append(Token(start: i, length: e - i, kind: .keyword))
                case 64: out.append(Token(start: i, length: e - i, kind: .attribute))
                default: break
                }
            }
            i = e + 1
        }
    }
}
