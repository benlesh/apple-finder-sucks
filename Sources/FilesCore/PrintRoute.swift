// Copyright (c) 2026 Ben Lesh <ben@benlesh.com>
// SPDX-License-Identifier: CPAL-1.0 (terms and required attribution: see LICENSE)
import Foundation

/// How a file gets onto paper, if it can.
public enum PrintRoute: Sendable, Equatable {
    /// This app lays out the pages: PDFs, pictures and text.
    case here
    /// The app that opens the file prints it. Only that app knows how a spreadsheet or a Word document should look.
    case itsApp

    /// Files whose own app has to print them.
    static let appExtensions: Set<String> = ["docx", "doc", "pages", "odt", "xlsx", "xls", "numbers", "csv", "ods", "pptx", "ppt", "key", "odp"]
    /// A menu waits for the answer, and text is found by looking into each file, so big selections aren't offered.
    public static let mostFiles = 50

    /// Nil when the file can't be printed. `isText` is asked only when the name doesn't decide.
    public static func of(_ item: FileItem, isText: (FileItem) -> Bool) -> PrintRoute? {
        guard !item.isDirectory else { return nil }
        let ext = item.fileExtension.lowercased()
        if appExtensions.contains(ext) { return .itsApp }
        if item.kind == .pdf || item.kind == .image || ext == "rtf" { return .here }
        return isText(item) ? .here : nil
    }

    /// Whether Print is offered: every one of the files can be printed.
    public static func canPrint(_ items: [FileItem], isText: (FileItem) -> Bool) -> Bool {
        !items.isEmpty && items.count <= mostFiles && items.allSatisfy { of($0, isText: isText) != nil }
    }
}
