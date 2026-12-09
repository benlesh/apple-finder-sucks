// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation
import Testing
@testable import FilesCore

private func values(_ vars: [EnvVariable]) -> [String: String] {
    Dictionary(vars.map { ($0.name, $0.value) }, uniquingKeysWith: { _, last in last })
}

@Suite struct EnvFileTests {
    @Test func filesByName() {
        for name in [".env", ".env.local", ".ENV.production", ".env.example", "web.env"] { #expect(EnvFile.style(forFile: name) == .dotenv, "\(name)") }
        for name in [".envrc", ".zshrc", ".zshenv", ".zprofile", ".bashrc", ".bash_profile", ".profile"] { #expect(EnvFile.style(forFile: name) == .shell, "\(name)") }
        for name in ["env", "environment.swift", "notes.txt", ".gitignore", "envelope.md"] { #expect(EnvFile.style(forFile: name) == nil, "\(name)") }
        #expect(Language.forFile(".env.local")?.name == "Shell")
        #expect(Language.forFile("web.env")?.name == "Shell")
    }

    @Test func dotenvBasics() {
        let text = """
        # A comment
        PLAIN=hello world
        export EXPORTED=yes
          SPACED = around
        EMPTY=
        INLINE=value # a comment
        HASH=abc#def
        SINGLE='it''s $HOME \\n'
        DOUBLE="line one\\nline two \\"quoted\\" \\$HOME"
        BACKTICK=`tick`
        DOTTED.NAME-1=ok
        not an assignment
        =nameless
        """
        let vars = EnvFile.parse(text, style: .dotenv)
        #expect(vars.map(\.name) == ["PLAIN", "EXPORTED", "SPACED", "EMPTY", "INLINE", "HASH", "SINGLE", "DOUBLE", "BACKTICK", "DOTTED.NAME-1"])
        let v = values(vars)
        #expect(v["PLAIN"] == "hello world")
        #expect(v["EXPORTED"] == "yes")
        #expect(v["SPACED"] == "around")
        #expect(v["EMPTY"] == "")
        #expect(v["INLINE"] == "value")
        #expect(v["HASH"] == "abc#def")
        #expect(v["SINGLE"] == "it")
        #expect(v["DOUBLE"] == "line one\nline two \"quoted\" $HOME")
        #expect(v["BACKTICK"] == "tick")
        #expect(vars.map(\.line) == [2, 3, 4, 5, 6, 7, 8, 9, 10, 11])
    }

    @Test func multilineQuotedValuesKeepTheirLines() {
        let text = "KEY=\"-----BEGIN KEY-----\nabc\n-----END KEY-----\"\nNEXT=1\n"
        let vars = EnvFile.parse(text, style: .dotenv)
        #expect(vars.map(\.name) == ["KEY", "NEXT"])
        #expect(vars[0].value == "-----BEGIN KEY-----\nabc\n-----END KEY-----")
        #expect(vars[1].line == 4)
    }

    @Test func unclosedQuoteIsReadAsWritten() {
        let vars = EnvFile.parse("A=\"open\nB=2", style: .dotenv)
        #expect(values(vars) == ["A": "\"open", "B": "2"])
    }

    @Test func trailingSpaces() {
        // Unquoted: dotenv drops them, and the view warns. Quoted: they are kept, and copied.
        let vars = EnvFile.parse("BARE=abc  \nQUOTED=\"abc \"\nCOMMENT=abc   # note\nWINDOWS=abc \r\nTAB=abc\t\n", style: .dotenv)
        let byName = Dictionary(uniqueKeysWithValues: vars.map { ($0.name, $0) })
        #expect(byName["BARE"]?.value == "abc")
        #expect(byName["BARE"]?.written == "abc")
        #expect(byName["BARE"]?.droppedTrailingSpace == true)
        #expect(byName["QUOTED"]?.value == "abc ")
        #expect(byName["QUOTED"]?.written == "\"abc \"")
        #expect(byName["QUOTED"]?.droppedTrailingSpace == false)
        #expect(byName["QUOTED"]?.hasEdgeSpace == true)
        #expect(byName["QUOTED"]?.assignment == "QUOTED=\"abc \"")
        #expect(byName["COMMENT"]?.value == "abc")
        #expect(byName["COMMENT"]?.droppedTrailingSpace == false)
        #expect(byName["WINDOWS"]?.value == "abc")
        #expect(byName["WINDOWS"]?.droppedTrailingSpace == true)
        #expect(byName["TAB"]?.droppedTrailingSpace == true)
    }

    @Test func laterLinesOverride() {
        let vars = EnvFile.parse("A=1\nB=2\nA=3\n", style: .dotenv)
        #expect(vars.map(\.isOverridden) == [true, false, false])
    }

    @Test func shellFilesOnlyCountExports() {
        let text = """
        # ~/.zshrc
        alias ll='ls -la'
        PLAIN=not exported
        export EDITOR=vim
        export PATH="$HOME/bin:$PATH"
        export BREW=$(brew --prefix) # where Homebrew is
        export A=1 B='two words' C
        export QUOTED="say \\"hi\\""; echo done
        if true; then
          export INDENTED=yes
        fi
        export LONG="first \\
        second"
        exported_function() { export INSIDE=1; }
        """
        let vars = EnvFile.parse(text, style: .shell)
        #expect(vars.map(\.name) == ["EDITOR", "PATH", "BREW", "A", "B", "QUOTED", "INDENTED", "LONG"])
        let v = values(vars)
        #expect(v["EDITOR"] == "vim")
        #expect(v["PATH"] == "$HOME/bin:$PATH")
        #expect(v["BREW"] == "$(brew --prefix)")
        #expect(v["A"] == "1")
        #expect(v["B"] == "two words")
        #expect(v["QUOTED"] == "say \"hi\"")
        #expect(v["INDENTED"] == "yes")
        #expect(v["LONG"] == "first second")
        #expect(vars.first { $0.name == "PATH" }?.assignment == "PATH=\"$HOME/bin:$PATH\"")
        #expect(vars.first { $0.name == "INDENTED" }?.line == 10)
    }

    @Test func secretsAreGuessedFromNameAndValue() {
        for name in ["API_KEY", "STRIPE_SECRET_KEY", "GITHUB_TOKEN", "DB_PASSWORD", "githubToken", "AWS_SECRET_ACCESS_KEY", "SESSION_SECRET", "SENTRY_DSN"] {
            #expect(EnvFile.looksSecret(name: name, value: "x"), "\(name)")
        }
        for name in ["PORT", "NODE_ENV", "EDITOR", "KEYBOARD_LAYOUT", "PATH", "PWD", "LOG_LEVEL"] {
            #expect(!EnvFile.looksSecret(name: name, value: "x"), "\(name)")
        }
        #expect(EnvFile.looksSecret(name: "DATABASE_URL", value: "postgres://me:hunter2@db/app"))
        #expect(!EnvFile.looksSecret(name: "DATABASE_URL", value: "postgres://db/app"))
        #expect(EnvFile.looksSecret(name: "OPENAI", value: "sk-abc123"))
        #expect(!EnvFile.looksSecret(name: "API_KEY", value: ""))
    }
}
