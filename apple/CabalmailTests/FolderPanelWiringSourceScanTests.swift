import XCTest

// The split's floating folder panel, as `SplitShell` wires it. The shell is
// `#if os(iOS)`, so nothing in this target compiles it; this reads the
// source, in the shape the other `*SourceScanTests` set.
//
// Four things the pure rules can't hold by themselves:
//
//   - the panel lives in `FolderPanelStack`, whose bars stay horizontal. On
//     iPhone Duo's inner display, in a window wider than tall, a bare
//     `NavigationStack` there takes a side strip of its own, and the folder
//     list loses the strip's 84 pt of the panel's width (seen on the device,
//     2026-12-04). The closed display, where CI's Duo leg sits, gives a
//     floating stack no strip, so `FolderPanelStackTests` shows there only
//     that the setting stays in the panel's stack, and no CI leg would see
//     the strip come back: this scan is what holds the shell and the stack.
//   - the width reads the window's division, never its fold
//     (`FolderPanelWidth`), so a fold leaves an open panel where it is.
//   - closed, the panel slides by `FolderPanelWidth.closedOffset`
//     (`folderPanelOffset`), off the window's leading edge rather than the
//     split's, so a side strip on the leading side has none of it over it.
//   - a swipe from the list's leading edge drags it in (`FolderPanelEdgeBand`)
//     from the list column and from the laptop panel, and only while closed.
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
        XCTAssertTrue(
            Self.rootKeepsBarsHorizontal(code),
            "the setting goes on the stack's root, inside the stack: a stack takes it from its top-most view"
        )
    }

    /// The setting has to sit on the root inside the stack's braces. On the
    /// stack itself the stack doesn't read it, and no CI leg would notice:
    /// the Duo leg's closed display gives a floating stack no strip of its
    /// own, so only the device or an opened Duo simulator would show the
    /// strip come back.
    func testTheStackDetectorWantsTheSettingInsideTheStack() {
        XCTAssertTrue(Self.rootKeepsBarsHorizontal("NavigationStack {\n    root()\n        .barsStayHorizontal()\n}"))
        XCTAssertFalse(Self.rootKeepsBarsHorizontal("NavigationStack { root() }.barsStayHorizontal()"))
        XCTAssertFalse(Self.rootKeepsBarsHorizontal("NavigationStack {\n    root()\n}\n.barsStayHorizontal()"))
        XCTAssertFalse(Self.rootKeepsBarsHorizontal("NavigationStack {\n    root()\n}"))
    }

    /// Closed, the panel slides by the rule that clears a side strip on the
    /// leading side (`FolderPanelWidth.closedOffset`), not by its own width.
    func testTheClosedPanelSlidesByTheRule() throws {
        let block = Self.code(in: try Self.folderPanelBlock())
        XCTAssertTrue(block.contains(".offset(x: folderPanelOffset)"), "the panel's offset is folderPanelOffset")
        let body = try Self.propertyBody("private var folderPanelOffset: CGFloat {")
        XCTAssertTrue(
            body.contains("FolderPanelWidth.closedOffset(split: splitFrame, width: folderPanelWidth)"),
            "closed, the panel slides by FolderPanelWidth.closedOffset, from the split's frame"
        )
    }

    /// A swipe from the list's leading edge drags the panel in, from the
    /// list column and from the laptop panel alike, and from neither while
    /// the panel is open (`FolderPanelEdgeBand`). The column's band goes
    /// quiet as well while the column is put away in a tall window or
    /// hidden below a laptop fold, so the leading edge stays the system's,
    /// which brings the list back. The rule the bands feed
    /// (`FolderPanelEdgeSwipe`) has its own tests; the wiring is this file's.
    func testTheListAndTheLaptopPanelCarryTheEdgeSwipe() throws {
        let column = try Self.propertyBody("private func listColumn(_ mail: WideMail) -> some View {")
        XCTAssertTrue(
            column.contains("FolderPanelEdgeBand(isEnabled: listColumnSwipeIsLive, onEvent: folderPanelSwipeEvent)"),
            "the list column carries the edge band, live by listColumnSwipeIsLive"
        )
        let live = try Self.propertyBody("private var listColumnSwipeIsLive: Bool {")
        XCTAssertTrue(live.contains("!folderPanelPresented"), "the band offers nothing while the panel is open")
        XCTAssertTrue(
            live.contains("listColumnVisibility.wrappedValue != .detailOnly"),
            "nor while the split shows the reader alone"
        )
        let laptop = try Self.propertyBody("private var laptopPanel: some View {")
        XCTAssertTrue(
            laptop.contains("FolderPanelEdgeBand(isEnabled: !folderPanelPresented, onEvent: folderPanelSwipeEvent)"),
            "the laptop panel carries the edge band too, quiet while the panel is open"
        )
    }

    /// The panel goes where the swipe has dragged it, by the rule that keeps
    /// an open panel at rest (`FolderPanelEdgeSwipe.panelOffset`).
    func testTheSwipeDragsThePanelByTheRule() throws {
        let body = try Self.propertyBody("private var folderPanelOffset: CGFloat {")
        XCTAssertTrue(body.contains("FolderPanelEdgeSwipe.panelOffset("), "the offset is the swipe rule's")
        XCTAssertTrue(body.contains("dragged: folderPanelSwipe.translation"), "fed the swipe under way")
    }

    /// The scrim is up while a swipe drags the panel, so its tap has to end
    /// a swipe too: one whose end never came, its band torn down without a
    /// cancel, would otherwise leave a scrim no tap could clear.
    func testTheScrimsTapEndsASwipe() throws {
        let block = Self.code(in: try Self.folderPanelBlock())
        XCTAssertTrue(block.contains(".onTapGesture { dismissFolderPanel() }"), "the scrim's tap dismisses the panel")
        let dismiss = try Self.propertyBody("private func dismissFolderPanel() {")
        XCTAssertTrue(dismiss.contains("folderPanelSwipe.clear()"), "and dismissing ends a swipe under way")
    }

    func testThePanelsWidthReadsTheDivisionNotTheFold() throws {
        let body = try Self.propertyBody("private var folderPanelWidth: CGFloat {")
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

    /// Whether the stack's root, inside its braces, carries the setting:
    /// code with comments stripped, compared without whitespace.
    private static func rootKeepsBarsHorizontal(_ code: String) -> Bool {
        code.filter { !$0.isWhitespace }.contains("NavigationStack{root().barsStayHorizontal()}")
    }

    /// The body of a property of `SplitShell`, comments stripped, from its
    /// declaration to the first closing brace at its own indent.
    private static func propertyBody(_ declaration: String) throws -> String {
        let code = code(in: try source(at: shellPath))
        let start = try XCTUnwrap(
            code.range(of: declaration), "\(shellPath): `\(declaration)` is not where this expects it"
        )
        let end = try XCTUnwrap(
            code.range(of: "\n    }\n", range: start.upperBound..<code.endIndex), "\(shellPath): no end"
        )
        return String(code[start.upperBound..<end.lowerBound])
    }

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
