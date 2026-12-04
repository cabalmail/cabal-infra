import Foundation

// MARK: - Agent access

extension URLSessionApiClient {
    public func getAgentAccess() async throws -> AgentAccessSettings {
        let request = try await get("/get_agent_access")
        let data = try await send(request, expectedStatuses: 200..<300)
        return try decodeReply(AgentAccessSettings.self, from: data, for: request)
    }

    public func setAgentAccess(enabled: Bool) async throws {
        let request = try await post("/set_agent_access", json: ["enabled": enabled])
        _ = try await send(request, expectedStatuses: 200..<300)
    }

    public func updateAgent(
        id: String, label: String?, access: AgentAccessLevel?, folders: [String]?
    ) async throws -> Agent {
        var body: [String: Any] = ["agent_id": id]
        if let label { body["label"] = label }
        if let access { body["access"] = access.wireValue }
        if let folders { body["folders"] = folders }
        let request = try await post("/update_agent", json: body)
        let data = try await send(request, expectedStatuses: 200..<300)
        return try decodeReply(Agent.self, from: data, for: request)
    }

    public func revokeAgent(id: String) async throws {
        let request = try await post("/revoke_agent", json: ["agent_id": id])
        _ = try await send(request, expectedStatuses: 200..<300)
    }

    public func mintAgentToken(
        label: String, access: AgentAccessLevel, expiresInDays: Int
    ) async throws -> MintedAgentToken {
        let request = try await post("/new_agent_grant", json: [
            "label": label,
            "access": access.wireValue,
            "expires_in_days": expiresInDays,
        ])
        let data = try await send(request, expectedStatuses: 200..<300)
        return try decodeReply(MintedAgentToken.self, from: data, for: request)
    }
}
