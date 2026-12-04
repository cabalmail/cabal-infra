import XCTest

// The split's floating folder panel, as `SplitShell` wires it. The shell is
// `#if os(iOS)`, so nothing in this target compiles it; this reads the
// source, in the shape the other `*SourceScanTests` set.
//
// Two things the pure rules can't hold by themselves:
//
//   - the panel lives in `FolderPanelStack`, whose bars stay horizontal. A
//     bare `NavigationStack` there takes a side strip of its own wherever
//     the window's bars go vertical, iPhone Duo's inner display in a window
//     wider than tall, and the folder list loses the strip's 84 pt of the
//     panel's width (seen on the device, 2026-12-04). The Duo leg hosts the
//     stack itself (`FolderPanelStackTests`); this holds the shell to it.
//   - the width reads the window's division, never its fold
//     (`FolderPanelWidth`), so a fold leaves an open panel where it is.
final class FolderPanelWiringSourceScanTests: XCTestCase {
    private static let shellPath = "CabalmailUI/Shell/SplitShell.swift"
    private static let stackPath = "CabalmailUI/Shell/FolderPanelStack.swift"

    func testThePanelLivesInTheStackWhoseBarsStayHorizontal() throws {
        let block = Self.code(in: try Self.folderPanelBlock())
        XCTAssertTrue(block.contains("FolderPanelStack {"), "the folder panel has to be a FolderPanelStack")
        XCTAssertFalse(
            block.contains("NavigationStack {"),
            "a bare NavigationStack in the panel takes a side strip out of its width where the bars are vertical"
        )
    }

    func testTheStackKeepsItsBarsHorizontal() throws {
        let code = Self.code(in: try Self.source(at: Self.stackPath))
        let stack = try XCTUnwrap(code.range(of: "NavigationStack {"), "\(Self.stackPath): no NavigationStack")
        let held = try XCTUnwrap(
            code.range(of: ".barsStayHorizontal()", range: stack.upperBound..<code.endIndex),
            "the stack's root has to keep its bars horizontal: a stack takes the setting from its top-most view"
        )
        XCTAssertLessThan(stack.lowerBound, held.lowerBound)
    }

    func testThePanelsWidthReadsTheDivisionNotTheFold() throws {
        let code = Self.code(in: try Self.source(at: Self.shellPath))
        let start = try XCTUnwrap(
            code.range(of: "private var folderPanelWidth: CGFloat {"),
            "\(Self.shellPath): the panel's width is not where this expects it"
        )
        let end = try XCTUnwrap(
            code.range(of: "\n    }\n", range: start.upperBound..<code.endIndex), "\(Self.shellPath): no end"
        )
        let body = String(code[start.upperBound..<end.lowerBound])
        XCTAssertTrue(
            body.contains("FolderPanelWidth.width(split: splitFrame, division: foldDivision)"),
            "the panel's width comes from FolderPanelWidth, with the split's frame and the window's division"
        )
        XCTAssertFalse(body.contains("foldState"), "the fold would move an open panel on every fold")
    }

    /// The detector reads code, not prose: a comment naming the stack is not
    /// a use of it.
    func testTheScanReadsCodeNotProse() {
        let reverted = """
        // Was a FolderPanelStack { … } before.
        NavigationStack {
        """
        XCTAssertFalse(Self.code(in: reverted).contains("FolderPanelStack {"))
        XCTAssertTrue(Self.code(in: reverted).contains("NavigationStack {"))
    }

    /// Floor: a mis-rooted read finds nothing and passes the negative checks.
    func testTheBlocksAreReadable() throws {
        XCTAssertTrue(
            try Self.folderPanelBlock().contains("folderPanelWidth"),
            "the folder panel block did not load from \(Self.shellPath)"
        )
        XCTAssertTrue(
            try Self.source(at: Self.stackPath).contains("struct FolderPanelStack"),
            "\(Self.stackPath) did not load"
        )
    }

    // MARK: - Corpus

    /// `folderPanelOverlay`'s body, through the end of its extension.
    private static func folderPanelBlock() throws -> String {
        let source = try source(at: shellPath)
        guard let lower = source.range(of: "var folderPanelOverlay: some View {"),
              let upper = source.range(of: "// MARK: - Resizable list column") else {
            XCTFail("\(shellPath) no longer contains the landmarks this scan reads")
            return ""
        }
        return String(source[lower.lowerBound..<upper.lowerBound])
    }

    private static func code(in body: String) -> String {
        body.split(separator: "\n", omittingEmptySubsequences: false)
            .map { $0.split(separator: "//", maxSplits: 1, omittingEmptySubsequences: false)[0] }
            .joined(separator: "\n")
    }

    private static func source(at path: String) throws -> String {
        let apple = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
        return try String(contentsOf: apple.appendingPathComponent(path), encoding: .utf8)
    }
}
