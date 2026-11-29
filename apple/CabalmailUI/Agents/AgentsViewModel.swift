import Foundation
import Observation
import CabalmailKit

/// The slice of the client the Agents screen needs, narrowed so tests can
/// fake six methods instead of conforming to the whole `ApiClient`.
protocol AgentsBackend: Sendable {
    func load() async throws -> AgentAccessSettings
    func setEnabled(_ enabled: Bool) async throws
    func rename(_ agentID: String, to label: String) async throws -> Agent
    func setAccess(_ agentID: String, to access: AgentAccessLevel) async throws -> Agent
    func remove(_ agentID: String) async throws
    func mintToken(label: String, access: AgentAccessLevel, expiresInDays: Int) async throws -> MintedAgentToken
}

/// Production backend: the agent access Lambdas (`CabalmailClient+Agents.swift`).
struct LiveAgentsBackend: AgentsBackend {
    let client: CabalmailClient

    func load() async throws -> AgentAccessSettings { try await client.agentAccess() }
    func setEnabled(_ enabled: Bool) async throws { try await client.setAgentAccess(enabled: enabled) }

    func rename(_ agentID: String, to label: String) async throws -> Agent {
        try await client.renameAgent(agentID, to: label)
    }

    func setAccess(_ agentID: String, to access: AgentAccessLevel) async throws -> Agent {
        try await client.setAgentAccessLevel(agentID, to: access)
    }

    func remove(_ agentID: String) async throws { try await client.removeAgent(agentID) }

    func mintToken(label: String, access: AgentAccessLevel, expiresInDays: Int) async throws -> MintedAgentToken {
        try await client.connectTokenAgent(label: label, access: access, expiresInDays: expiresInDays)
    }
}

/// State for the Agents settings screen (`docs/1.x/agent-access-settings-plan.md`):
/// the account's agent access switch, the agents that can reach the mailbox,
/// and the acts on them (connect, rename, change access, remove).
///
/// The server is the authority for every rule here (the label's length, the
/// ten-token limit, which agents can change); the model checks only what
/// lets it disable a button or explain a refusal before the round trip.
@MainActor
@Observable
final class AgentsViewModel {
    /// A failed action, for the view's alert.
    struct ActionError: Identifiable, Equatable {
        let id = UUID()
        let title: String
        let message: String
    }

    /// `MAX_LABEL_LEN` in `lambda/api/_shared/agent_grants.py`.
    nonisolated static let maxLabelLength = 64
    /// `MAX_ACTIVE_GRANTS`: live tokens a user may hold at once.
    nonisolated static let maxLiveTokens = 10
    /// The token lifetimes the connect sheet offers, in days. The server
    /// takes 1 to 365 and defaults to 90.
    nonisolated static let expiryChoices = [30, 90, 180, 365]
    nonisolated static let defaultExpiryDays = 90

    private let backend: AgentsBackend
    /// The MCP endpoint, for the connect instructions.
    let mcpServerURL: URL
    /// claude.ai's OAuth client ID from `config.json`, when the file has one.
    let oauthClientID: String?

    private(set) var enabled = false
    private(set) var agents: [Agent] = []
    private(set) var isLoading = true
    private(set) var loadError: String?
    /// A load reached a definitive outcome. A cancellation mid-flight (the
    /// pushed destination rebuilt during a transition) leaves it false so
    /// the next `.task` loads again, as `UsersViewModel` does (#1328).
    private(set) var hasAttemptedLoad = false
    /// The switch's write is on the wire.
    private(set) var isSettingSwitch = false
    /// Agent ids with an action on the wire; their controls are disabled.
    private(set) var busy: Set<String> = []
    var actionError: ActionError?

    init(backend: AgentsBackend, mcpServerURL: URL, oauthClientID: String?) {
        self.backend = backend
        self.mcpServerURL = mcpServerURL
        self.oauthClientID = oauthClientID
    }

    // MARK: - Reading

    /// Agents that can reach the mailbox while the switch is on.
    var live: [Agent] { agents.filter { $0.status == .live } }

    /// Removed agents and expired tokens, kept for the record.
    var inactive: [Agent] { agents.filter { $0.status != .live } }

    func agent(withID agentID: String) -> Agent? {
        agents.first { $0.agentID == agentID }
    }

    /// The server refuses a new token past this point.
    var atTokenLimit: Bool {
        live.filter { $0.kind == .token }.count >= Self.maxLiveTokens
    }

    /// The trimmed label, or nil when the server would refuse it.
    static func validLabel(_ text: String) -> String? {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.count <= maxLabelLength,
              !trimmed.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
        else { return nil }
        return trimmed
    }

    // MARK: - Loading

    func load() async {
        isLoading = true
        loadError = nil
        do {
            let settings = try await backend.load()
            enabled = settings.enabled
            agents = settings.agents
        } catch {
            if Task.isCancelled || error is CancellationError { return }
            loadError = "Couldn't load your agents: \(error.localizedDescription)"
        }
        hasAttemptedLoad = true
        isLoading = false
    }

    // MARK: - Actions

    /// Turns agent access on or off. The switch moves at once and moves back
    /// if the server refuses.
    func setEnabled(_ newValue: Bool) async {
        guard newValue != enabled, !isSettingSwitch else { return }
        let previous = enabled
        enabled = newValue
        isSettingSwitch = true
        defer { isSettingSwitch = false }
        do {
            try await backend.setEnabled(newValue)
        } catch {
            enabled = previous
            if error is CancellationError { return }
            let verb = newValue ? "turn on" : "turn off"
            actionError = ActionError(title: "Couldn't \(verb) agent access", message: error.localizedDescription)
        }
    }

    /// Renames a live agent. True when the server took the new name.
    @discardableResult
    func rename(_ agentID: String, to text: String) async -> Bool {
        guard let label = Self.validLabel(text), let current = agent(withID: agentID), current.live else {
            return false
        }
        guard label != current.label else { return true }
        var renamed = false
        await perform(on: agentID, failure: "Couldn't rename \(current.label)") {
            let updated = try await self.backend.rename(agentID, to: label)
            self.replace(updated)
            renamed = true
        }
        return renamed
    }

    func setAccess(_ agentID: String, to access: AgentAccessLevel) async {
        guard let current = agent(withID: agentID), current.live, current.access != access else { return }
        await perform(on: agentID, failure: "Couldn't change \(current.label)'s access") {
            let updated = try await self.backend.setAccess(agentID, to: access)
            self.replace(updated)
        }
    }

    /// Removes an agent. True when it is gone, so a detail page can close.
    /// The server keeps the record, so the agent moves to `inactive`.
    @discardableResult
    func remove(_ agentID: String) async -> Bool {
        guard let current = agent(withID: agentID), current.live else { return false }
        var removed = false
        await perform(on: agentID, failure: "Couldn't remove \(current.label)") {
            try await self.backend.remove(agentID)
            self.replace(Self.removed(current))
            removed = true
        }
        return removed
    }

    /// Mints a token for a new agent and lists it. Throws, rather than
    /// raising the alert, so the connect sheet can show the refusal beside
    /// its fields.
    func mintToken(label text: String, access: AgentAccessLevel, expiresInDays: Int) async throws -> MintedAgentToken {
        guard let label = Self.validLabel(text) else {
            throw LabelError()
        }
        let minted = try await backend.mintToken(label: label, access: access, expiresInDays: expiresInDays)
        agents.removeAll { $0.agentID == minted.agent.agentID }
        agents.insert(minted.agent, at: 0)
        return minted
    }

    /// The name the connect sheet was given is one the server would refuse.
    struct LabelError: LocalizedError {
        var errorDescription: String? {
            "Give the agent a name of up to \(AgentsViewModel.maxLabelLength) characters."
        }
    }

    // MARK: - Internals

    private func perform(
        on agentID: String,
        failure title: String,
        _ work: @MainActor () async throws -> Void
    ) async {
        busy.insert(agentID)
        defer { busy.remove(agentID) }
        do {
            try await work()
        } catch {
            if error is CancellationError { return }
            actionError = ActionError(title: title, message: error.localizedDescription)
        }
    }

    private func replace(_ agent: Agent) {
        guard let index = agents.firstIndex(where: { $0.agentID == agent.agentID }) else { return }
        agents[index] = agent
    }

    /// The agent as `/get_agent_access` lists it once removed.
    static func removed(_ agent: Agent) -> Agent {
        Agent(
            agentID: agent.agentID,
            kind: agent.kind,
            label: agent.label,
            access: agent.access,
            folders: agent.folders,
            dates: AgentDates(created: agent.createdAt, connected: agent.connectedAt,
                              expires: agent.expiresAt, lastUsed: agent.lastUsedAt),
            revoked: true,
            live: false
        )
    }
}
