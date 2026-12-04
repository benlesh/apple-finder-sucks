// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation
import Testing
@testable import FilesCore

@Suite final class OpenRequests {
    let root: String
    init() throws {
        let p = realpath(NSTemporaryDirectory(), nil)!; defer { free(p) }
        root = String(cString: p) + "/open-tests-" + UUID().uuidString
        for d in ["/a b", "/c", "/Tool.app/Contents"] { try FileManager.default.createDirectory(atPath: root + d, withIntermediateDirectories: true) }
        try "x".write(toFile: root + "/c/note.txt", atomically: false, encoding: .utf8)
        try FileManager.default.createSymbolicLink(atPath: root + "/link", withDestinationPath: root + "/c")
    }
    deinit { try? FileManager.default.removeItem(atPath: root) }

    @Test func foldersAndFiles() {
        let f = OpenRequest(root + "/a b/")
        #expect(f.folder == root + "/a b" && f.select == nil)
        let n = OpenRequest(root + "/c/note.txt")
        #expect(n.folder == root + "/c" && n.select == root + "/c/note.txt")
        let app = OpenRequest(root + "/Tool.app")
        #expect(app.folder == root && app.select == root + "/Tool.app")
        #expect(OpenRequest(root + "/link").folder == root + "/link")
        #expect(OpenRequest("/").folder == "/" && OpenRequest("/").select == nil)
    }
    @Test func findsTheSameFolder() {
        let r = OpenRequest(root + "/c")
        #expect(r.match(in: [root + "/a b", root + "/c"]) == root + "/c")
        #expect(r.match(in: [root + "/link"]) == root + "/link")
        #expect(OpenRequest(root + "/link").match(in: [root + "/link", root + "/c"]) == root + "/link")
        #expect(r.match(in: [root, root + "/a b", root + "/gone"]) == nil)
        #expect(OpenRequest(root + "/gone/x").match(in: [root + "/also-gone"]) == nil)
    }
}
