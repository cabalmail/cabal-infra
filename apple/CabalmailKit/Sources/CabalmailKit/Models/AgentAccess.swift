import Foundation

/// The Agents settings screen's data: whether agent access is on for the
/// signed-in user, and every agent that can reach their mailbox.
///
/// Mirrors `/get_agent_access` (`lambda/api/get_agent_access/function.py`,
/// `docs/1.x/agent-access-settings-plan.md`).
public struct AgentAccessSettings: Sendable, Hashable {
    /// The per-user switch. Off pauses every agent without removing any.
    public let enabled: Bool
    /// Both kinds of agent, newest first, removed and expired ones included.
    public let agents: [Agent]

    public init(enabled: Bool, agents: [Agent]) {
        self.enabled = enabled
        self.agents = agents
    }
}

extension AgentAccessSettings: Decodable {
    private enum CodingKeys: String, CodingKey { case enabled, agents }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        enabled = try container.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        agents = try container.decodeIfPresent([Agent].self, forKey: .agents) ?? []
    }
}

/// What an agent may do in the mailbox.
public enum AgentAccessLevel: Sendable, Hashable {
    /// List folders, list and read messages.
    case readOnly
    /// Read, plus add the owner's own custom flags.
    case readFlag
    /// A level this app doesn't know yet (the server accepts `read_write` in
    /// its data model ahead of minting one). Shown, never sent back.
    case other(String)

    /// The levels the owner can pick when connecting or changing an agent.
    public static let settable: [AgentAccessLevel] = [.readOnly, .readFlag]

    public init(wireValue: String) {
        switch wireValue {
        case "read_only": self = .readOnly
        case "read_flag": self = .readFlag
        default: self = .other(wireValue)
        }
    }

    public var wireValue: String {
        switch self {
        case .readOnly: "read_only"
        case .readFlag: "read_flag"
        case .other(let value): value
        }
    }
}

/// One agent that can reach the user's mailbox through the MCP server.
public struct Agent: Sendable, Hashable, Identifiable {
    /// How the agent connected.
    public enum Kind: String, Sendable, Hashable {
        /// A bearer token the owner minted (Claude Code and similar clients).
        case token
        /// An OAuth sign-in, such as the claude.ai connector.
        case oauth
    }

    /// What `/update_agent` and `/revoke_agent` take: a token's 16-hex grant
    /// id, or `oauth-<client id>`.
    public let agentID: String
    public let kind: Kind
    public let label: String
    public let access: AgentAccessLevel
    public let folders: [String]
    public let createdAt: Date?
    /// The latest sign-in for an OAuth agent; the mint date for a token.
    public let connectedAt: Date?
    /// Tokens only; an OAuth agent lasts until it is removed.
    public let expiresAt: Date?
    public let lastUsedAt: Date?
    public let revoked: Bool
    /// Neither removed nor expired. Only a live agent can be changed.
    public let live: Bool

    public var id: String { agentID }

    /// Where the agent stands, for the list's grouping and wording.
    public enum Status: Sendable, Hashable {
        case live
        /// The owner removed it.
        case removed
        /// A token past its expiry date.
        case expired
    }

    public var status: Status {
        if live { return .live }
        return revoked ? .removed : .expired
    }

    public init(
        agentID: String,
        kind: Kind,
        label: String,
        access: AgentAccessLevel,
        folders: [String] = ["INBOX"],
        dates: AgentDates = AgentDates(),
        revoked: Bool = false,
        live: Bool = true
    ) {
        self.agentID = agentID
        self.kind = kind
        self.label = label
        self.access = access
        self.folders = folders
        self.createdAt = dates.created
        self.connectedAt = dates.connected
        self.expiresAt = dates.expires
        self.lastUsedAt = dates.lastUsed
        self.revoked = revoked
        self.live = live
    }
}

/// An agent's dates, bundled so `Agent.init` stays within the parameter
/// budget.
public struct AgentDates: Sendable, Hashable {
    public let created: Date?
    public let connected: Date?
    public let expires: Date?
    public let lastUsed: Date?

    public init(created: Date? = nil, connected: Date? = nil, expires: Date? = nil, lastUsed: Date? = nil) {
        self.created = created
        self.connected = connected
        self.expires = expires
        self.lastUsed = lastUsed
    }
}

extension Agent: Decodable {
    private enum CodingKeys: String, CodingKey {
        case agentID = "agent_id"
        case grantID = "grant_id"
        case kind, label, access, folders, revoked, live
        case createdAt = "created_at"
        case connectedAt = "connected_at"
        case expiresAt = "expires_at"
        case lastUsedAt = "last_used_at"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        // `/new_agent_grant` answers with the grant's own view, which names
        // the id `grant_id`; the agent list calls it `agent_id`.
        if let agentID = try container.decodeIfPresent(String.self, forKey: .agentID) {
            self.agentID = agentID
        } else {
            agentID = try container.decode(String.self, forKey: .grantID)
        }
        let kind = try container.decodeIfPresent(String.self, forKey: .kind)
        self.kind = kind.flatMap(Kind.init(rawValue:)) ?? .token
        label = try container.decodeIfPresent(String.self, forKey: .label) ?? ""
        access = AgentAccessLevel(
            wireValue: try container.decodeIfPresent(String.self, forKey: .access) ?? "read_only"
        )
        folders = try container.decodeIfPresent([String].self, forKey: .folders) ?? []
        createdAt = try Self.date(container, .createdAt)
        connectedAt = try Self.date(container, .connectedAt) ?? createdAt
        expiresAt = try Self.date(container, .expiresAt)
        lastUsedAt = try Self.date(container, .lastUsedAt)
        revoked = try container.decodeIfPresent(Bool.self, forKey: .revoked) ?? false
        live = try container.decodeIfPresent(Bool.self, forKey: .live) ?? !revoked
    }

    /// The Lambdas send epoch seconds, or null.
    private static func date(_ container: KeyedDecodingContainer<CodingKeys>, _ key: CodingKeys) throws -> Date? {
        try container.decodeIfPresent(Double.self, forKey: key).map(Date.init(timeIntervalSince1970:))
    }
}

/// A token `/new_agent_grant` just minted. The token is shown once: the
/// server keeps only its hash.
public struct MintedAgentToken: Sendable, Hashable {
    public let agent: Agent
    public let token: String
    /// The MCP endpoint the token works against, when the server could tell.
    public let mcpURL: URL?

    public init(agent: Agent, token: String, mcpURL: URL?) {
        self.agent = agent
        self.token = token
        self.mcpURL = mcpURL
    }
}

extension MintedAgentToken: Decodable {
    private enum CodingKeys: String, CodingKey {
        case token
        case mcpURL = "mcp_url"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        agent = try Agent(from: decoder)
        token = try container.decode(String.self, forKey: .token)
        mcpURL = try container.decodeIfPresent(String.self, forKey: .mcpURL).flatMap(URL.init(string:))
    }
}
