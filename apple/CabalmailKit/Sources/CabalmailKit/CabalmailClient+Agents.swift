import Foundation

/// The Agents settings screen's calls, following the thin-facade pattern of
/// `CabalmailClient+Admin.swift`: views call the client, not the raw
/// `ApiClient`.
extension CabalmailClient {
    /// The switch and every agent that can reach the user's mailbox.
    public func agentAccess() async throws -> AgentAccessSettings {
        try await apiClient.getAgentAccess()
    }

    public func setAgentAccess(enabled: Bool) async throws {
        try await apiClient.setAgentAccess(enabled: enabled)
    }

    public func renameAgent(_ agentID: String, to label: String) async throws -> Agent {
        try await apiClient.updateAgent(id: agentID, label: label, access: nil, folders: nil)
    }

    public func setAgentAccessLevel(_ agentID: String, to access: AgentAccessLevel) async throws -> Agent {
        try await apiClient.updateAgent(id: agentID, label: nil, access: access, folders: nil)
    }

    /// Sets the folders an agent can see, `/`-delimited. A move needs both
    /// folders in the list.
    public func setAgentFolders(_ agentID: String, to folders: [String]) async throws -> Agent {
        try await apiClient.updateAgent(id: agentID, label: nil, access: nil, folders: folders)
    }

    public func removeAgent(_ agentID: String) async throws {
        try await apiClient.revokeAgent(id: agentID)
    }

    /// Mints a token for a new agent. The token is shown once.
    public func connectTokenAgent(
        label: String, access: AgentAccessLevel, expiresInDays: Int
    ) async throws -> MintedAgentToken {
        try await apiClient.mintAgentToken(label: label, access: access, expiresInDays: expiresInDays)
    }

    /// The MCP server's address, for an agent that signs in rather than
    /// presenting a token (the claude.ai connector). The endpoint sits
    /// directly under the API's invoke URL, as every Lambda route does.
    public nonisolated var mcpServerURL: URL {
        configuration.invokeUrl.appendingPathComponent("mcp")
    }
}
