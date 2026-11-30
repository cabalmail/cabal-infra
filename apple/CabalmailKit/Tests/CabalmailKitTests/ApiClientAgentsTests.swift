import XCTest
@testable import CabalmailKit
import CabalmailKitTestSupport

/// Wire-level tests for the agent access endpoints behind the Agents settings
/// screen (`docs/1.x/agent-access-settings-plan.md`). Request and reply
/// shapes are the Lambdas': `lambda/api/{get_agent_access,set_agent_access,
/// update_agent,revoke_agent,new_agent_grant}/function.py`.
final class ApiClientAgentsTests: XCTestCase {
    private func client(_ http: RecordingHTTPTransport) -> URLSessionApiClient {
        URLSessionApiClient(
            configuration: TestFixtures.makeConfiguration(), authService: StubAuthService(), transport: http
        )
    }

    private func reply(_ body: String, status: Int = 200) -> (Data, Int) { (Data(body.utf8), status) }

    private func jsonBody(_ request: URLRequest) throws -> [String: Any] {
        try XCTUnwrap(JSONSerialization.jsonObject(with: XCTUnwrap(request.httpBody)) as? [String: Any])
    }

    func testGetAgentAccessDecodesBothKindsOfAgent() async throws {
        let body = """
        {"enabled": true, "agents": [
          {"agent_id": "oauth-abc123", "kind": "oauth", "label": "claude.ai",
           "access": "read_flag", "folders": ["INBOX"], "created_at": 1700000000,
           "connected_at": 1700000500, "expires_at": null, "last_used_at": 1700000600,
           "revoked": false, "live": true},
          {"agent_id": "0123456789abcdef", "kind": "token", "label": "Claude Code",
           "access": "read_only", "folders": ["INBOX"], "created_at": 1690000000,
           "connected_at": 1690000000, "expires_at": 1697776000, "last_used_at": null,
           "revoked": true, "live": false},
          {"agent_id": "fedcba9876543210", "kind": "token", "label": "Old laptop",
           "access": "read_write", "folders": ["INBOX", "Archive"], "created_at": 1600000000,
           "connected_at": 1600000000, "expires_at": 1607776000, "last_used_at": null,
           "revoked": false, "live": false},
          {"agent_id": "abcdefabcdefabcd", "kind": "token", "label": "Future",
           "access": "read_write_delete", "folders": ["INBOX"], "created_at": 1500000000,
           "revoked": true, "live": false}
        ]}
        """
        let http = RecordingHTTPTransport(responses: [reply(body)])
        let settings = try await client(http).getAgentAccess()

        XCTAssertTrue(settings.enabled)
        XCTAssertEqual(
            settings.agents.map(\.agentID),
            ["oauth-abc123", "0123456789abcdef", "fedcba9876543210", "abcdefabcdefabcd"]
        )
        let oauth = settings.agents[0]
        XCTAssertEqual(oauth.kind, .oauth)
        XCTAssertEqual(oauth.access, .readFlag)
        XCTAssertEqual(oauth.connectedAt, Date(timeIntervalSince1970: 1_700_000_500))
        XCTAssertNil(oauth.expiresAt)
        XCTAssertEqual(oauth.status, .live)
        XCTAssertEqual(settings.agents[1].kind, .token)
        XCTAssertNil(settings.agents[1].lastUsedAt)
        XCTAssertEqual(settings.agents[1].status, .removed)
        XCTAssertEqual(settings.agents[2].status, .expired)
        XCTAssertEqual(settings.agents[2].access, .readWrite)
        XCTAssertEqual(settings.agents[2].folders, ["INBOX", "Archive"])
        XCTAssertEqual(settings.agents[3].access, .other("read_write_delete"), "an unknown level is kept, not refused")
        XCTAssertNil(oauth.maxAccess, "absent until the server records it")

        let sent = await http.requests
        let request = try XCTUnwrap(sent.first)
        XCTAssertEqual(request.httpMethod, "GET")
        XCTAssertTrue(request.url!.absoluteString.hasSuffix("/get_agent_access"))
        XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "idtoken")
    }

    func testAMissingSwitchReadsAsOff() async throws {
        let http = RecordingHTTPTransport(responses: [reply(#"{"agents": []}"#)])
        let settings = try await client(http).getAgentAccess()
        XCTAssertFalse(settings.enabled)
        XCTAssertTrue(settings.agents.isEmpty)
    }

    func testSetAgentAccessPostsTheSwitch() async throws {
        let http = RecordingHTTPTransport(responses: [reply(#"{"enabled": false}"#)])
        try await client(http).setAgentAccess(enabled: false)

        let sent = await http.requests
        let request = try XCTUnwrap(sent.first)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertTrue(request.url!.absoluteString.hasSuffix("/set_agent_access"))
        XCTAssertEqual(try jsonBody(request)["enabled"] as? Bool, false)
    }

    func testUpdateAgentSendsOnlyTheFieldsThatChange() async throws {
        let agent = """
        {"agent_id": "0123456789abcdef", "kind": "token", "label": "Laptop",
         "access": "read_only", "folders": ["INBOX"], "created_at": 1700000000,
         "connected_at": 1700000000, "expires_at": 1707776000, "last_used_at": null,
         "revoked": false, "live": true}
        """
        let http = RecordingHTTPTransport(responses: [reply(agent), reply(agent)])
        let api = client(http)
        let renamed = try await api.updateAgent(id: "0123456789abcdef", label: "Laptop", access: nil, folders: nil)
        _ = try await api.updateAgent(id: "0123456789abcdef", label: nil, access: .readOnly, folders: nil)

        XCTAssertEqual(renamed.label, "Laptop")
        let sent = await http.requests
        XCTAssertTrue(sent[0].url!.absoluteString.hasSuffix("/update_agent"))
        let rename = try jsonBody(sent[0])
        XCTAssertEqual(rename["agent_id"] as? String, "0123456789abcdef")
        XCTAssertEqual(rename["label"] as? String, "Laptop")
        XCTAssertNil(rename["access"])
        let lower = try jsonBody(sent[1])
        XCTAssertEqual(lower["access"] as? String, "read_only")
        XCTAssertNil(lower["label"])
        XCTAssertNil(lower["folders"])
    }

    func testUpdateAgentSendsFullAccessAndFolders() async throws {
        let agent = """
        {"agent_id": "oauth-abc123", "kind": "oauth", "label": "claude.ai",
         "access": "read_write", "max_access": "read_flag",
         "folders": ["Archive", "INBOX", "Lists/News"], "created_at": 1700000000,
         "connected_at": 1700000000, "expires_at": null, "last_used_at": null,
         "revoked": false, "live": true}
        """
        let http = RecordingHTTPTransport(responses: [reply(agent), reply(agent)])
        let api = client(http)
        let raised = try await api.updateAgent(id: "oauth-abc123", label: nil, access: .readWrite, folders: nil)
        _ = try await api.updateAgent(
            id: "oauth-abc123", label: nil, access: nil, folders: ["INBOX", "Archive", "Lists/News"]
        )

        XCTAssertEqual(raised.access, .readWrite)
        XCTAssertEqual(raised.maxAccess, .readFlag)
        XCTAssertTrue(raised.accessExceedsSignIn, "set above what the sign-in allows")
        XCTAssertEqual(raised.folders, ["Archive", "INBOX", "Lists/News"])
        let sent = await http.requests
        XCTAssertEqual(try jsonBody(sent[0])["access"] as? String, "read_write")
        XCTAssertNil(try jsonBody(sent[0])["folders"])
        let widen = try jsonBody(sent[1])
        XCTAssertEqual(widen["folders"] as? [String], ["INBOX", "Archive", "Lists/News"])
        XCTAssertNil(widen["access"])
    }

    func testAccessLevelsRoundTripAndRank() {
        for level in AgentAccessLevel.settable {
            XCTAssertEqual(AgentAccessLevel(wireValue: level.wireValue), level)
        }
        XCTAssertEqual(AgentAccessLevel.settable, [.readOnly, .readFlag, .readWrite])
        XCTAssertNil(AgentAccessLevel.other("read_write_delete").rank)
        let token = Agent(agentID: "0123456789abcdef", kind: .token, label: "x", access: .readWrite)
        XCTAssertFalse(token.accessExceedsSignIn, "a token has no sign-in to exceed")
        let caught = Agent(agentID: "oauth-a", kind: .oauth, label: "x", access: .readFlag, maxAccess: .readWrite)
        XCTAssertFalse(caught.accessExceedsSignIn)
    }

    func testUpdatingARemovedAgentSurfacesTheServersSentence() async {
        let http = RecordingHTTPTransport(responses: [
            reply(#"{"status": "This agent was removed or has expired"}"#, status: 409),
        ])
        do {
            _ = try await client(http).updateAgent(id: "0123456789abcdef", label: "x", access: nil, folders: nil)
            XCTFail("expected a 409")
        } catch let error as CabalmailError {
            guard case .http(status: 409, _) = error else { return XCTFail("expected .http(409), got \(error)") }
            XCTAssertEqual(error.localizedDescription, "This agent was removed or has expired.")
        } catch {
            XCTFail("expected a CabalmailError, got \(error)")
        }
    }

    func testRevokeAgentPostsTheAgentID() async throws {
        let http = RecordingHTTPTransport(responses: [reply(#"{"agent_id": "oauth-abc123", "revoked": true}"#)])
        try await client(http).revokeAgent(id: "oauth-abc123")

        let sent = await http.requests
        let request = try XCTUnwrap(sent.first)
        XCTAssertEqual(request.httpMethod, "POST")
        XCTAssertTrue(request.url!.absoluteString.hasSuffix("/revoke_agent"))
        XCTAssertEqual(try jsonBody(request)["agent_id"] as? String, "oauth-abc123")
    }

    func testMintAgentTokenReadsTheGrantViewAndTheToken() async throws {
        let body = """
        {"grant_id": "0123456789abcdef", "label": "Claude Code", "folders": ["INBOX"],
         "access": "read_flag", "created_at": 1700000000, "expires_at": 1707776000,
         "last_used_at": null, "revoked": false, "live": true,
         "token": "cbl_agt_secret", "mcp_url": "https://api.cabalmail.example/prod/mcp"}
        """
        let http = RecordingHTTPTransport(responses: [reply(body, status: 201)])
        let minted = try await client(http).mintAgentToken(label: "Claude Code", access: .readFlag, expiresInDays: 30)

        XCTAssertEqual(minted.token, "cbl_agt_secret")
        XCTAssertEqual(minted.mcpURL, URL(string: "https://api.cabalmail.example/prod/mcp"))
        XCTAssertEqual(minted.agent.agentID, "0123456789abcdef", "the grant view's grant_id is the agent id")
        XCTAssertEqual(minted.agent.kind, .token)
        XCTAssertEqual(minted.agent.connectedAt, minted.agent.createdAt)
        XCTAssertEqual(minted.agent.expiresAt, Date(timeIntervalSince1970: 1_707_776_000))

        let sent = await http.requests
        let request = try XCTUnwrap(sent.first)
        XCTAssertTrue(request.url!.absoluteString.hasSuffix("/new_agent_grant"))
        let fields = try jsonBody(request)
        XCTAssertEqual(fields["label"] as? String, "Claude Code")
        XCTAssertEqual(fields["access"] as? String, "read_flag")
        XCTAssertEqual(fields["expires_in_days"] as? Int, 30)
    }

    func testMintingPastTheLimitSurfacesTheServersSentence() async {
        let sentence = "You already have 10 active agent grants; revoke one before minting another."
        let http = RecordingHTTPTransport(responses: [reply(#"{"status": "\#(sentence)"}"#, status: 409)])
        do {
            _ = try await client(http).mintAgentToken(label: "x", access: .readOnly, expiresInDays: 90)
            XCTFail("expected a 409")
        } catch let error as CabalmailError {
            XCTAssertEqual(error.localizedDescription, sentence)
        } catch {
            XCTFail("expected a CabalmailError, got \(error)")
        }
    }
}
