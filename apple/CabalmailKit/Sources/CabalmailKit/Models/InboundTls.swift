import Foundation

/// How a message's last hop reached Cabalmail: the TLS session the sending
/// server used on its hop into smtp-in, read server-side from the message's
/// `Received` chain (docs/inbound-tls.md). Nil on the envelope for mail that
/// did not arrive from the internet through smtp-in (mail between Cabalmail
/// addresses, Sent copies, drafts) and for envelopes cached before the field
/// existed.
///
/// The scale only warns. `warning` is a plaintext or weak hop and nothing
/// else; an unbadged session is not a pass. Sendmail cannot report the
/// key-exchange group, so a TLS 1.3 session may or may not have been
/// post-quantum.
public struct InboundTls: Sendable, Codable, Hashable {
    public let tls: Bool
    public let version: String?
    public let cipher: String?
    public let bits: Int?
    /// The server's verdict token: `plaintext`, `weak`, or nil. Kept as the
    /// wire string so a token this build does not know still decodes, and
    /// then shows nothing rather than failing the envelope.
    public let badge: String?
    /// The worst encryption a hop before smtp-in admitted to in its own
    /// `Received` field, or nil when none admitted any (or the envelope came
    /// from a server or cache older than the field).
    public let earlier: InboundTlsAdmission?

    public init(
        tls: Bool,
        version: String? = nil,
        cipher: String? = nil,
        bits: Int? = nil,
        badge: String? = nil,
        earlier: InboundTlsAdmission? = nil
    ) {
        self.tls = tls
        self.version = version
        self.cipher = cipher
        self.bits = bits
        self.badge = badge
        self.earlier = earlier
    }

    /// What the reader should warn about, if anything: the worse of the last
    /// hop's verdict and what an earlier hop admitted to.
    public var warning: InboundTlsWarning? {
        let last = InboundTlsWarning(badge: badge, version: version, bits: bits, hop: .last)
        let upstream = earlier.flatMap {
            InboundTlsWarning(badge: $0.badge, version: $0.version, bits: nil, hop: .earlier)
        }
        return InboundTlsWarning.worse(last, upstream)
    }
}

/// What the hops before smtp-in admitted to (docs/inbound-tls.md, "Earlier
/// hops"). Those `Received` fields were written on the sender's side, so the
/// server reads them only for admissions: a claim of weak or no encryption is
/// against its writer's interest and is believed, and a claim of good
/// encryption proves nothing and is never reported. So this is always a
/// warning or an unknown token, never a pass.
public struct InboundTlsAdmission: Sendable, Codable, Hashable {
    public let tls: Bool
    /// "TLSv1.2", "TLSv1.0" or "SSLv3", whatever shape the hop wrote it in.
    public let version: String?
    /// `plaintext`, `weak`, or a token this build does not know.
    public let badge: String?

    public init(tls: Bool, version: String? = nil, badge: String? = nil) {
        self.tls = tls
        self.version = version
        self.badge = badge
    }
}

/// The two states the reader badges: red for a hop with no encryption, amber
/// for one below TLS 1.3 or under 128 bits. Bucketing lives here so the iOS
/// and macOS readers share it and it stays unit-testable.
public enum InboundTlsWarning: Sendable, Hashable {
    /// Which hop a warning is about.
    public enum Hop: Sendable, Hashable {
        /// The sending server's hop into smtp-in, which Cabalmail recorded.
        case last
        /// A hop before that, which a server upstream admitted to.
        case earlier
    }

    case plaintext(Hop)
    /// `version` is the short form the chip shows ("1.2", "SSLv3").
    case weak(version: String, bits: Int?, hop: Hop)

    init?(badge: String?, version: String?, bits: Int?, hop: Hop) {
        switch badge {
        case "plaintext":
            self = .plaintext(hop)
        case "weak":
            self = .weak(version: Self.shortVersion(version), bits: bits, hop: hop)
        default:
            return nil
        }
    }

    public var hop: Hop {
        switch self {
        case .plaintext(let hop), .weak(_, _, let hop): return hop
        }
    }

    /// The chip's text after "TLS": "none", or the version.
    public var chipToken: String {
        switch self {
        case .plaintext: return "none"
        case .weak(let version, _, _): return version
        }
    }

    /// True when the session is weak for its key size alone: a current
    /// protocol with a key under 128 bits. The copy then names the key.
    public var isShortKeyOnly: Bool {
        guard case .weak(let version, let bits, _) = self, let bits, bits < 128 else {
            return false
        }
        let parts = version.split(separator: ".").compactMap { Int($0) }
        return parts.count == 2 && (parts[0], parts[1]) >= (1, 3)
    }

    /// The worse of two warnings: no encryption over weak encryption, and
    /// between two weak sessions the older protocol. A tie goes to `first`,
    /// which `InboundTls.warning` passes as the last hop, the one Cabalmail
    /// recorded itself.
    static func worse(_ first: Self?, _ second: Self?) -> Self? {
        guard let first else { return second }
        guard let second else { return first }
        return second.severity < first.severity ? second : first
    }

    /// Lower is worse: no encryption ranks below every protocol.
    private var severity: (major: Int, minor: Int) {
        switch self {
        case .plaintext: return (-1, -1)
        case .weak(let version, _, _): return Self.protocolOrder(version)
        }
    }

    /// "1.2" as (1, 2), and "SSLv3" as (0, 3), older than any TLS. Anything
    /// else (the "?" of a session that named no version) sorts after every
    /// known protocol, so a known one wins the comparison.
    private static func protocolOrder(_ version: String) -> (major: Int, minor: Int) {
        if version.hasPrefix("SSLv"), let number = Int(version.dropFirst("SSLv".count)) {
            return (0, number)
        }
        let parts = version.split(separator: ".").compactMap { Int($0) }
        return parts.count == 2 ? (parts[0], parts[1]) : (Int.max, Int.max)
    }

    /// "TLSv1.2" → "1.2", "TLSv1" → "1.0"; anything else (SSLv3) as sent.
    static func shortVersion(_ version: String?) -> String {
        guard let version, !version.isEmpty else { return "?" }
        guard version.hasPrefix("TLSv") else { return version }
        let number = version.dropFirst("TLSv".count)
        return number.contains(".") ? String(number) : "\(number).0"
    }
}
