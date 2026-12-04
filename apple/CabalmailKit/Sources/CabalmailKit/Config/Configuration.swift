import Foundation

/// Runtime configuration for the Apple client.
///
/// Mirrors the JSON shape emitted by the Terraform-managed `config.json` object
/// served from the control-domain CloudFront distribution (see
/// `terraform/infra/modules/app/s3.tf`). The same object also backs the React
/// app's `config.js` — they are sibling representations of the same values.
public struct Configuration: Sendable, Codable, Equatable {
    public let controlDomain: String
    public let domains: [MailDomain]
    public let invokeUrl: URL
    public let cognito: CognitoConfiguration
    /// `invitation_required`: the pool's `check_invite` trigger wants an
    /// invitation code, so sign-up asks for one.
    public let invitationRequired: Bool
    /// `sms_enabled`: the pool can send texts, so sign-up collects a phone
    /// number and a code may arrive by SMS.
    public let smsEnabled: Bool
    /// `operator_name`: the operator's legal name, which sign-up's SMS
    /// consent text names beside the brand. Nil when the file has none (an
    /// older file, or `OPERATOR_NAME` unset), or an empty one.
    public let operatorName: String?
    /// `mcp_client_id`: the OAuth app client claude.ai's custom connector
    /// signs in with, which the Agents settings screen shows for connecting
    /// claude.ai. Nil when the file has none (an older file) or an empty one.
    public let mcpClientId: String?

    public init(
        controlDomain: String,
        domains: [MailDomain],
        invokeUrl: URL,
        cognito: CognitoConfiguration,
        invitationRequired: Bool = false,
        smsEnabled: Bool = true,
        operatorName: String? = nil,
        mcpClientId: String? = nil
    ) {
        self.controlDomain = controlDomain
        self.domains = domains
        self.invokeUrl = invokeUrl
        self.cognito = cognito
        self.invitationRequired = invitationRequired
        self.smsEnabled = smsEnabled
        self.operatorName = operatorName
        self.mcpClientId = mcpClientId
    }

    private enum CodingKeys: String, CodingKey {
        case controlDomain = "control_domain"
        case domains
        case invokeUrl
        case cognito = "cognitoConfig"
        case invitationRequired = "invitation_required"
        case smsEnabled = "sms_enabled"
        case operatorName = "operator_name"
        case mcpClientId = "mcp_client_id"
    }

    /// `operator_name` and `mcp_client_id` are optional the same way:
    /// missing, empty or not a string reads as nil.
    ///
    /// The two flags read as the webmail reads them (`docs/auth.md`, "Client
    /// configuration"): an invitation field only for a literal `true`, and
    /// the phone field kept unless `false`, so a file older than
    /// `sms_enabled` still collects a number. A missing or malformed flag
    /// never fails the whole file, and a `ConfigurationCache` copy saved
    /// before these keys still decodes.
    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        controlDomain = try container.decode(String.self, forKey: .controlDomain)
        domains = try container.decode([MailDomain].self, forKey: .domains)
        invokeUrl = try container.decode(URL.self, forKey: .invokeUrl)
        cognito = try container.decode(CognitoConfiguration.self, forKey: .cognito)
        invitationRequired = (try? container.decodeIfPresent(Bool.self, forKey: .invitationRequired)) == true
        smsEnabled = (try? container.decodeIfPresent(Bool.self, forKey: .smsEnabled)) != false
        let name = (try? container.decodeIfPresent(String.self, forKey: .operatorName)) ?? nil
        operatorName = Self.nonEmpty(name)
        mcpClientId = Self.nonEmpty((try? container.decodeIfPresent(String.self, forKey: .mcpClientId)) ?? nil)
    }

    private static func nonEmpty(_ text: String?) -> String? {
        text.flatMap { $0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? nil : $0 }
    }

    /// IMAP hostname derived from the control domain.
    ///
    /// Mirrors the rule `react/admin/src/App.jsx` uses: a `dev.*` control
    /// domain swaps the `dev.` prefix for `imap.`, everything else gets
    /// `imap.` prepended. The resulting hostname is what the
    /// `terraform/infra/modules/elb` DNS records point at.
    public var imapHost: String {
        if controlDomain.hasPrefix("dev.") {
            return "imap." + controlDomain.dropFirst("dev.".count)
        }
        return "imap.\(controlDomain)"
    }

    /// Submission hostname — always `smtp-out.<control_domain>` per the
    /// same convention.
    public var smtpHost: String {
        "smtp-out.\(controlDomain)"
    }
}

/// One of the mail domains the Cabalmail deployment is authoritative for.
/// Phase 4 only reads `domain`; Phase 5's From-address picker uses it to
/// build subdomain choices. The remaining fields mirror the Route 53 hosted-
/// zone record Terraform writes into `config.json`.
public struct MailDomain: Sendable, Codable, Equatable, Hashable, Identifiable {
    public let domain: String
    public let arn: String?
    public let zoneId: String?
    public let nameServers: [String]

    public var id: String { domain }

    public init(
        domain: String,
        arn: String? = nil,
        zoneId: String? = nil,
        nameServers: [String] = []
    ) {
        self.domain = domain
        self.arn = arn
        self.zoneId = zoneId
        self.nameServers = nameServers
    }

    private enum CodingKeys: String, CodingKey {
        case domain
        case arn
        case zoneId = "zone_id"
        case nameServers = "name_servers"
    }
}

/// Cognito portion of `Configuration`.
///
/// The JSON wire format nests the pool identifiers under a `poolData` object
/// whose keys use PascalCase (`UserPoolId`, `ClientId`) because that's what the
/// Cognito JS SDK consumes; the Swift surface normalizes those to idiomatic
/// camelCase properties via `CodingKeys`.
public struct CognitoConfiguration: Sendable, Codable, Equatable {
    public let region: String
    public let userPoolId: String
    public let clientId: String

    public init(region: String, userPoolId: String, clientId: String) {
        self.region = region
        self.userPoolId = userPoolId
        self.clientId = clientId
    }

    private enum CodingKeys: String, CodingKey {
        case region
        case poolData
    }

    private enum PoolKeys: String, CodingKey {
        case userPoolId = "UserPoolId"
        case clientId = "ClientId"
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.region = try container.decode(String.self, forKey: .region)
        let pool = try container.nestedContainer(keyedBy: PoolKeys.self, forKey: .poolData)
        self.userPoolId = try pool.decode(String.self, forKey: .userPoolId)
        self.clientId = try pool.decode(String.self, forKey: .clientId)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encode(region, forKey: .region)
        var pool = container.nestedContainer(keyedBy: PoolKeys.self, forKey: .poolData)
        try pool.encode(userPoolId, forKey: .userPoolId)
        try pool.encode(clientId, forKey: .clientId)
    }
}
