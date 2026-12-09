import XCTest

/// Every sheet the shared app layer presents takes the window's shape
/// (`windowShapedSheet()`, #2280): on the trailing side of a wide window
/// and below the fold in laptop pose, by the Duo spec's sheet rule.
///
/// The rule lives in the modifier, but each sheet has to ask for it, and
/// two built after #2280 did not: the Move sheets that ⌘M opens from the
/// Flagged view (`FlaggedItemCommands`) and from a search's sectioned
/// results (`SearchItemCommands`). Both came up where the system puts a
/// sheet, whatever the window's shape. This scan finds every `.sheet(` in
/// `CabalmailUI/` and fails, by file and line, on one whose content does
/// not apply the modifier, unless it is one of the known exceptions below,
/// each with its reason.
final class WindowShapedSheetSourceScanTests: XCTestCase {

    /// A sheet that keeps another placement, by its file and a piece of
    /// its `.sheet(` line.
    private struct Exception {
        let path: String
        let anchor: String
        let reason: String

        func excuses(_ sheet: Sheet) -> Bool {
            sheet.path == path && sheet.line.contains(anchor)
        }
    }

    /// Each must still match a sheet, so a stale entry fails rather than
    /// excusing whatever sheet takes its place.
    private static let exceptions = [
        Exception(
            path: "CabalmailUI/Compose/Windows/ComposeRequestRouter.swift", anchor: "$composeSeed",
            reason: "compose places its own sheet (sheetPlacement(trailing:)) and has its own laptop arrangement"
        ),
        Exception(
            path: "CabalmailUI/Mail/Reader/MessageDetailView.swift", anchor: "$contactEditorRequest",
            reason: "the system's contact editor keeps the system's placement"
        ),
        Exception(
            path: "CabalmailUI/Mail/Reader/CalendarEventSheet.swift", anchor: "$editingEvent",
            reason: "the system's event editor keeps the system's placement"
        ),
        Exception(
            path: "CabalmailUI/Shell/ContentView.swift", anchor: "recoveryPromptShown",
            reason: "presented outside SignedInRootView, which publishes the window's shape and fold"
        ),
    ]

    func testEverySheetTakesTheWindowsShape() throws {
        let sheets = try Self.sheets()
        XCTAssertGreaterThan(sheets.count, 15, "the scan found almost no sheets, so it is not reading the sources")

        for exception in Self.exceptions {
            XCTAssertTrue(
                sheets.contains { exception.excuses($0) },
                "\(exception.path): no sheet matches \"\(exception.anchor)\"; update or remove the exception"
            )
        }
        let offenders = sheets.filter { sheet in
            !sheet.span.contains("windowShapedSheet()") && !Self.exceptions.contains { $0.excuses(sheet) }
        }
        XCTAssertEqual(
            offenders.map { "\($0.path):\($0.lineNumber)" }, [],
            "apply windowShapedSheet() to the sheet's content, or add an exception with its reason (#2280)"
        )
    }

    /// The two Move sheets this scan was written for, by name, so a change
    /// to the scan cannot quietly stop reading them.
    func testTheFlaggedAndSearchMoveSheetsAreShaped() throws {
        let sheets = try Self.sheets()
        for (path, anchor) in [
            ("CabalmailUI/Flagged/FlaggedItemCommands.swift", "$moveCandidate"),
            ("CabalmailUI/Search/SearchItemCommands.swift", "$moving"),
        ] {
            let sheet = try XCTUnwrap(
                sheets.first { $0.path == path && $0.line.contains(anchor) },
                "\(path): its Move sheet was not found"
            )
            XCTAssertTrue(sheet.span.contains("windowShapedSheet()"), "\(path): its Move sheet is unshaped")
        }
    }

    /// The reader on synthetic snippets: a sheet's content runs to its
    /// closure's end, past nested braces, and a call after it is not in it.
    func testTheSpanIsTheSheetsOwnContent() {
        let nested = """
        .sheet(item: $x, onDismiss: done) { item in
            if let y { Sheet(y) { z in z }.windowShapedSheet() }
        }
        """
        XCTAssertEqual(Self.spans(in: nested).map(\.isShaped), [true])

        let after = """
        .sheet(isPresented: $x) {
            Sheet()
        }
        .windowShapedSheet()
        """
        XCTAssertEqual(Self.spans(in: after).map(\.isShaped), [false])

        let inline = ".sheet(isPresented: $x) { Sheet().windowShapedSheet() }\n.sheet(item: $y) { Other($0) }"
        XCTAssertEqual(Self.spans(in: inline).map(\.isShaped), [true, false])
        XCTAssertEqual(Self.spans(in: inline).map(\.lineNumber), [1, 2])

        // A comment naming the call is prose, not a sheet; a URL is code.
        XCTAssertEqual(Self.spans(in: Self.code(in: "    /// via `.sheet(item:)` below")).count, 0)
        XCTAssertEqual(Self.code(in: "let u = \"https://x\" // note"), "let u = \"https://x\" ")
    }

    // MARK: - Reading the sources

    private struct Sheet {
        let path: String
        let lineNumber: Int
        /// The source line the `.sheet(` is on.
        let line: String
        /// From `.sheet(` to the end of its content.
        let span: String

        var isShaped: Bool { span.contains("windowShapedSheet()") }
    }

    /// Every `.sheet(` under `CabalmailUI/`, read with comments cut, keyed
    /// by its file's path under `apple/`.
    private static func sheets() throws -> [Sheet] {
        let apple = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()   // CabalmailTests
            .deletingLastPathComponent()   // apple
        let root = apple.appendingPathComponent("CabalmailUI")
        guard let walker = FileManager.default.enumerator(at: root, includingPropertiesForKeys: nil) else {
            return []
        }
        var found: [Sheet] = []
        for case let url as URL in walker where url.pathExtension == "swift" {
            let path = url.standardizedFileURL.path
                .replacingOccurrences(of: apple.standardizedFileURL.path + "/", with: "")
            let source = Self.code(in: try String(contentsOf: url, encoding: .utf8))
            found += spans(in: source, path: path)
        }
        return found.sorted { ($0.path, $0.lineNumber) < ($1.path, $1.lineNumber) }
    }

    /// `source` with each line's comment cut: from a `//` at the line's
    /// start or after whitespace, which leaves a URL's `://` alone.
    private static func code(in source: String) -> String {
        source.split(separator: "\n", omittingEmptySubsequences: false)
            .map { String(withoutComment($0)) }
            .joined(separator: "\n")
    }

    private static func withoutComment(_ line: Substring) -> Substring {
        var previous: Character?
        var index = line.startIndex
        while index < line.endIndex {
            let next = line.index(after: index)
            let startsComment = line[index] == "/" && next < line.endIndex && line[next] == "/"
            if startsComment, previous?.isWhitespace ?? true { return line[..<index] }
            previous = line[index]
            index = next
        }
        return line
    }

    /// Each `.sheet(` in `code`, with its span to the end of the closure
    /// that follows its arguments, or to the end of the arguments where
    /// the content is one of them.
    private static func spans(in code: String, path: String = "") -> [Sheet] {
        let characters = Array(code)
        let lines = code.split(separator: "\n", omittingEmptySubsequences: false).map(String.init)
        let opener = Array(".sheet(")
        var found: [Sheet] = []
        for start in characters.indices where characters[start] == "." && characters[start...].starts(with: opener) {
            var end = closing(from: start + opener.count, opening: "(", in: characters)
            var next = end + 1
            while next < characters.count, characters[next].isWhitespace { next += 1 }
            if next < characters.count, characters[next] == "{" {
                end = closing(from: next + 1, opening: "{", in: characters)
            }
            let lineNumber = characters[..<start].filter { $0 == "\n" }.count + 1
            found.append(Sheet(
                path: path, lineNumber: lineNumber, line: lines[lineNumber - 1],
                span: String(characters[start...end])
            ))
        }
        return found
    }

    /// The index of the bracket that closes an `opening` one already
    /// passed, scanning from `start`; the last index when none does.
    private static func closing(from start: Int, opening: Character, in characters: [Character]) -> Int {
        let closer: Character = opening == "(" ? ")" : "}"
        var depth = 1
        for index in start..<characters.count {
            if characters[index] == opening { depth += 1 }
            if characters[index] == closer {
                depth -= 1
                if depth == 0 { return index }
            }
        }
        return characters.count - 1
    }
}
