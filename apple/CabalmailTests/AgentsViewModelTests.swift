import XCTest
import CabalmailKit
@testable import CabalmailUI

/// `AgentsViewModel` against a scripted `AgentsBackend`
/// (`docs/1.x/agent-access-settings-plan.md`): the live / inactive split,
/// the optimistic switch, rename, access level, removal, minting, and the
/// label rules the model checks before the round trip.
@MainActor
final class AgentsViewModelTests: XCTestCase {
    private let mcpURL = URL(string: "https://api.cabalmail.example/prod/mcp")!

    private func makeModel(_ backend: FakeAgentsBackend) -> AgentsViewModel {
        AgentsViewModel(backend: backend, mcpServerURL: mcpURL, oauthClientID: "client123")
    }

    private func loadedModel(_ backend: FakeAgentsBackend = .standard()) async -> AgentsViewModel {
        let model = makeModel(backend)
        await model.load()
        return model
    }

    func testLoadSplitsLiveAgentsFromRemovedAndExpiredOnes() async {
        let model = await loadedModel()

        XCTAssertTrue(model.enabled)
        XCTAssertEqual(model.live.map(\.agentID), ["oauth-client123", "aaaaaaaaaaaaaaaa"])
        XCTAssertEqual(model.inactive.map(\.agentID), ["bbbbbbbbbbbbbbbb", "cccccccccccccccc"])
        XCTAssertEqual(model.inactive.map(\.status), [.removed, .expired])
        XCTAssertTrue(model.hasAttemptedLoad)
        XCTAssertFalse(model.isLoading)
        XCTAssertNil(model.loadError)
    }

    func testALoadFailureShowsAnErrorAndARetryRecovers() async {
        let backend = FakeAgentsBackend.standard()
        backend.loadError = CabalmailError.network("offline")
        let model = makeModel(backend)
        await model.load()
        XCTAssertNotNil(model.loadError)
        XCTAssertTrue(model.agents.isEmpty)

        backend.loadError = nil
        await model.load()
        XCTAssertNil(model.loadError)
        XCTAssertEqual(model.live.count, 2)
    }

    func testTurningTheSwitchOffWritesIt() async {
        let backend = FakeAgentsBackend.standard()
        let model = await loadedModel(backend)

        await model.setEnabled(false)

        XCTAssertFalse(model.enabled)
        XCTAssertEqual(backend.calls, ["setEnabled false"])
        XCTAssertNil(model.actionError)
    }

    func testARefusedSwitchMovesBackAndSaysWhy() async {
        let backend = FakeAgentsBackend.standard()
        let model = await loadedModel(backend)
        backend.actionError = CabalmailError.network("offline")

        await model.setEnabled(false)

        XCTAssertTrue(model.enabled, "the switch goes back to where the server has it")
        XCTAssertEqual(model.actionError?.title, "Couldn't turn off agent access")
    }

    func testSettingTheSwitchToWhereItIsSendsNothing() async {
        let backend = FakeAgentsBackend.standard()
        let model = await loadedModel(backend)
        await model.setEnabled(true)
        XCTAssertEqual(backend.calls, [])
    }

    func testRenamingTrimsTheNameAndTakesTheServersAgent() async {
        let backend = FakeAgentsBackend.standard()
        let model = await loadedModel(backend)

        let renamed = await model.rename("aaaaaaaaaaaaaaaa", to: "  Work laptop  ")

        XCTAssertTrue(renamed)
        XCTAssertEqual(backend.calls, ["rename aaaaaaaaaaaaaaaa Work laptop"])
        XCTAssertEqual(model.agent(withID: "aaaaaaaaaaaaaaaa")?.label, "Work laptop")
    }

    func testANameTheServerWouldRefuseIsNotSent() async {
        let backend = FakeAgentsBackend.standard()
        let model = await loadedModel(backend)

        let blank = await model.rename("aaaaaaaaaaaaaaaa", to: "   ")
        let long = await model.rename("aaaaaaaaaaaaaaaa", to: String(repeating: "x", count: 65))
        let control = await model.rename("aaaaaaaaaaaaaaaa", to: "two\nlines")

        XCTAssertEqual([blank, long, control], [false, false, false])
        XCTAssertEqual(backend.calls, [])
        XCTAssertNotNil(AgentsViewModel.validLabel(String(repeating: "x", count: 64)))
    }

    func testARemovedAgentCannotBeChanged() async {
        let backend = FakeAgentsBackend.standard()
        let model = await loadedModel(backend)

        _ = await model.rename("bbbbbbbbbbbbbbbb", to: "New name")
        await model.setAccess("bbbbbbbbbbbbbbbb", to: .readFlag)
        let removed = await model.remove("bbbbbbbbbbbbbbbb")

        XCTAssertFalse(removed)
        XCTAssertEqual(backend.calls, [])
    }

    func testLoweringAnAgentToReadOnlyTakesTheServersAgent() async {
        let backend = FakeAgentsBackend.standard()
        let model = await loadedModel(backend)

        await model.setAccess("oauth-client123", to: .readOnly)

        XCTAssertEqual(backend.calls, ["setAccess oauth-client123 read_only"])
        XCTAssertEqual(model.agent(withID: "oauth-client123")?.access, .readOnly)
    }

    func testAFailedChangeKeepsTheAgentAndRaisesTheAlert() async {
        let backend = FakeAgentsBackend.standard()
        let model = await loadedModel(backend)
        let refusal = #"{"status":"This agent was removed or has expired"}"#
        backend.actionError = CabalmailError.http(status: 409, body: refusal)

        await model.setAccess("aaaaaaaaaaaaaaaa", to: .readFlag)

        XCTAssertEqual(model.agent(withID: "aaaaaaaaaaaaaaaa")?.access, .readOnly)
        XCTAssertEqual(model.actionError?.title, "Couldn't change Laptop's access")
        XCTAssertEqual(model.actionError?.message, "This agent was removed or has expired.")
        XCTAssertTrue(model.busy.isEmpty)
    }

    func testRemovingAnAgentMovesItToTheInactiveList() async {
        let backend = FakeAgentsBackend.standard()
        let model = await loadedModel(backend)

        let removed = await model.remove("oauth-client123")

        XCTAssertTrue(removed)
        XCTAssertEqual(backend.calls, ["remove oauth-client123"])
        XCTAssertEqual(model.live.map(\.agentID), ["aaaaaaaaaaaaaaaa"])
        XCTAssertEqual(model.agent(withID: "oauth-client123")?.status, .removed)
    }

    func testAFailedRemovalKeepsTheAgentLive() async {
        let backend = FakeAgentsBackend.standard()
        let model = await loadedModel(backend)
        backend.actionError = CabalmailError.network("offline")

        let removed = await model.remove("aaaaaaaaaaaaaaaa")

        XCTAssertFalse(removed)
        XCTAssertEqual(model.agent(withID: "aaaaaaaaaaaaaaaa")?.status, .live)
        XCTAssertEqual(model.actionError?.title, "Couldn't remove Laptop")
    }

    func testMintingListsTheNewAgentFirstAndReturnsTheToken() async throws {
        let backend = FakeAgentsBackend.standard()
        let model = await loadedModel(backend)

        let minted = try await model.mintToken(label: " Claude Code ", access: .readFlag, expiresInDays: 30)

        XCTAssertEqual(minted.token, "cbl_agt_new")
        XCTAssertEqual(backend.calls, ["mint Claude Code read_flag 30"])
        XCTAssertEqual(model.live.first?.agentID, "dddddddddddddddd")
        XCTAssertEqual(model.live.first?.label, "Claude Code")
    }

    func testMintingWithABadNameThrowsWithoutCallingTheServer() async {
        let backend = FakeAgentsBackend.standard()
        let model = await loadedModel(backend)
        do {
            _ = try await model.mintToken(label: "", access: .readOnly, expiresInDays: 90)
            XCTFail("expected the label to be refused")
        } catch {
            XCTAssertTrue(error is AgentsViewModel.LabelError)
        }
        XCTAssertEqual(backend.calls, [])
    }

    func testTheTokenLimitCountsOnlyLiveTokens() async {
        let backend = FakeAgentsBackend.standard()
        backend.settings = AgentAccessSettings(
            enabled: true,
            agents: (0..<10).map { FakeAgentsBackend.token("t\($0)", "Token \($0)") }
                + [FakeAgentsBackend.token("ffffffffffffffff", "Gone", live: false)]
        )
        let model = await loadedModel(backend)
        XCTAssertTrue(model.atTokenLimit)

        _ = await model.remove("t0")
        XCTAssertFalse(model.atTokenLimit)
    }

    func testTheSummaryLineNamesKindAccessAndState() {
        let unused = FakeAgentsBackend.token("aaaaaaaaaaaaaaaa", "Laptop")
        XCTAssertEqual(AgentRow.summary(of: unused), "Token · Read only · Not used yet")
        let gone = FakeAgentsBackend.token("bbbbbbbbbbbbbbbb", "Old", live: false, revoked: true)
        XCTAssertEqual(AgentRow.summary(of: gone), "Token · Read only · Removed")
    }

    func testTheClaudeCodeCommandCarriesTheURLAndToken() {
        XCTAssertEqual(
            ConnectInstructions.claudeCodeCommand(url: mcpURL, token: "cbl_agt_x"),
            "claude mcp add --transport http cabalmail https://api.cabalmail.example/prod/mcp "
                + "--header \"Authorization: Bearer cbl_agt_x\""
        )
    }

    func testAnUnknownLevelStaysInThePicker() {
        let odd = Agent(agentID: "eeeeeeeeeeeeeeee", kind: .token, label: "Odd", access: .other("read_write_delete"))
        XCTAssertEqual(
            AgentDetailView.accessChoices(for: odd),
            [.readOnly, .readFlag, .readWrite, .other("read_write_delete")]
        )
        let plain = FakeAgentsBackend.token("aaaaaaaaaaaaaaaa", "Laptop")
        XCTAssertEqual(AgentDetailView.accessChoices(for: plain), AgentAccessLevel.settable)
    }

    func testTickingAFolderAddsItAndUntickingTakesItOff() async {
        let backend = FakeAgentsBackend.standard()
        let model = await loadedModel(backend)

        await model.toggleFolder("Archive/2026", for: "aaaaaaaaaaaaaaaa")
        XCTAssertEqual(model.agent(withID: "aaaaaaaaaaaaaaaa")?.folders, ["INBOX", "Archive/2026"])

        await model.toggleFolder("INBOX", for: "aaaaaaaaaaaaaaaa")
        XCTAssertEqual(model.agent(withID: "aaaaaaaaaaaaaaaa")?.folders, ["Archive/2026"])
        XCTAssertEqual(backend.calls, [
            "setFolders aaaaaaaaaaaaaaaa INBOX,Archive/2026",
            "setFolders aaaaaaaaaaaaaaaa Archive/2026",
        ])
    }

    func testTheLastFolderCantBeTakenOff() async {
        let backend = FakeAgentsBackend.standard()
        let model = await loadedModel(backend)
        await model.toggleFolder("INBOX", for: "aaaaaaaaaaaaaaaa")
        XCTAssertEqual(backend.calls, [])
        XCTAssertEqual(model.agent(withID: "aaaaaaaaaaaaaaaa")?.folders, ["INBOX"])
    }

    func testAFolderNameTheServerWouldRefuseIsNotSent() async {
        let backend = FakeAgentsBackend.standard()
        let model = await loadedModel(backend)
        await model.toggleFolder("Clients, 2026", for: "aaaaaaaaaaaaaaaa")
        XCTAssertEqual(backend.calls, [])
        XCTAssertTrue(AgentsViewModel.canGrant("Archive/2026"))
        XCTAssertFalse(AgentsViewModel.canGrant("Reçus"))
        XCTAssertFalse(AgentsViewModel.canGrant("Archive/../INBOX"))
        XCTAssertFalse(AgentsViewModel.canGrant("Archive/"))
    }

    func testFolderChoicesPutTheInboxFirstAndKeepGoneFolders() async {
        let backend = FakeAgentsBackend.standard()
        backend.mailbox = ["Sent", "Archive", "INBOX", "Trash"]
        let model = await loadedModel(backend)
        await model.loadMailboxFolders()
        let agent = Agent(
            agentID: "aaaaaaaaaaaaaaaa", kind: .token, label: "Laptop", access: .readWrite,
            folders: ["INBOX", "Old projects"]
        )
        XCTAssertEqual(model.folderChoices(for: agent), ["INBOX", "Archive", "Old projects", "Sent", "Trash"])
    }

    func testTheFoldersSummaryNamesTwoThenCounts() {
        XCTAssertEqual(AgentDetailView.foldersSummary(["INBOX"]), "Inbox")
        XCTAssertEqual(
            AgentDetailView.foldersSummary(["INBOX", "Archive", "Sent", "Trash"]),
            "Inbox, Archive and 2 more"
        )
    }

    func testASignInBelowTheChosenLevelSaysToReconnect() {
        let held = Agent(
            agentID: "oauth-client123", kind: .oauth, label: "claude.ai", access: .readWrite, maxAccess: .readFlag
        )
        XCTAssertTrue(held.accessExceedsSignIn)
        XCTAssertTrue(AgentDetailView.accessFooter(for: held).contains("connect it again"))
        let fine = Agent(
            agentID: "oauth-client123", kind: .oauth, label: "claude.ai", access: .readFlag, maxAccess: .readWrite
        )
        XCTAssertFalse(AgentDetailView.accessFooter(for: fine).contains("connect it again"))
    }

    func testSettingsListsAgentsForEveryone() {
        XCTAssertTrue(SettingsCategory.listed(isAdmin: false).contains(.agents))
        XCTAssertTrue(SettingsCategory.listed(isAdmin: true).contains(.agents))
        XCTAssertEqual(SettingsCategory.agents.title, "Agents")
    }
}

/// Scripted `AgentsBackend`: a canned list, recorded calls, and an optional
/// error for every action.
private final class FakeAgentsBackend: AgentsBackend, @unchecked Sendable {
    var settings = AgentAccessSettings(enabled: false, agents: [])
    var loadError: Error?
    var actionError: Error?
    var mailbox: [String] = ["INBOX"]
    private(set) var calls: [String] = []

    static func token(_ agentID: String, _ label: String, live: Bool = true, revoked: Bool = false) -> Agent {
        Agent(agentID: agentID, kind: .token, label: label, access: .readOnly, revoked: revoked, live: live)
    }

    static func standard() -> FakeAgentsBackend {
        let backend = FakeAgentsBackend()
        backend.settings = AgentAccessSettings(enabled: true, agents: [
            Agent(agentID: "oauth-client123", kind: .oauth, label: "claude.ai", access: .readFlag),
            token("aaaaaaaaaaaaaaaa", "Laptop"),
            token("bbbbbbbbbbbbbbbb", "Old laptop", live: false, revoked: true),
            token("cccccccccccccccc", "Trial", live: false),
        ])
        return backend
    }

    func load() async throws -> AgentAccessSettings {
        if let loadError { throw loadError }
        return settings
    }

    func setEnabled(_ enabled: Bool) async throws { try act("setEnabled \(enabled)") }

    func rename(_ agentID: String, to label: String) async throws -> Agent {
        try act("rename \(agentID) \(label)")
        let current = try XCTUnwrap(settings.agents.first { $0.agentID == agentID })
        return Agent(agentID: agentID, kind: current.kind, label: label, access: current.access)
    }

    func setAccess(_ agentID: String, to access: AgentAccessLevel) async throws -> Agent {
        try act("setAccess \(agentID) \(access.wireValue)")
        let current = try XCTUnwrap(settings.agents.first { $0.agentID == agentID })
        return Agent(agentID: agentID, kind: current.kind, label: current.label, access: access)
    }

    func setFolders(_ agentID: String, to folders: [String]) async throws -> Agent {
        try act("setFolders \(agentID) \(folders.joined(separator: ","))")
        let current = try XCTUnwrap(settings.agents.first { $0.agentID == agentID })
        let updated = Agent(
            agentID: agentID, kind: current.kind, label: current.label, access: current.access, folders: folders
        )
        settings = AgentAccessSettings(
            enabled: settings.enabled,
            agents: settings.agents.map { $0.agentID == agentID ? updated : $0 }
        )
        return updated
    }

    func mailboxFolders() async throws -> [String] { mailbox }

    func remove(_ agentID: String) async throws { try act("remove \(agentID)") }

    func mintToken(label: String, access: AgentAccessLevel, expiresInDays: Int) async throws -> MintedAgentToken {
        try act("mint \(label) \(access.wireValue) \(expiresInDays)")
        let agent = Agent(agentID: "dddddddddddddddd", kind: .token, label: label, access: access)
        return MintedAgentToken(agent: agent, token: "cbl_agt_new", mcpURL: nil)
    }

    private func act(_ call: String) throws {
        calls.append(call)
        if let actionError { throw actionError }
    }
}
