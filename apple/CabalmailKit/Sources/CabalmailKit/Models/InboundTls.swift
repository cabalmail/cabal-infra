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

    public init(
        tls: Bool,
        version: String? = nil,
        cipher: String? = nil,
        bits: Int? = nil,
        badge: String? = nil
    ) {
        self.tls = tls
        self.version = version
        self.cipher = cipher
        self.bits = bits
        self.badge = badge
    }

    /// What the reader should warn about, if anything.
    public var warning: InboundTlsWarning? {
        InboundTlsWarning(self)
    }
}

/// The two states the reader badges: red for a hop with no encryption, amber
/// for one below TLS 1.3 or under 128 bits. Bucketing lives here so the iOS
/// and macOS readers share it and it stays unit-testable.
public enum InboundTlsWarning: Sendable, Hashable {
    case plaintext
    /// `version` is the short form the chip shows ("1.2", "SSLv3").
    case weak(version: String, bits: Int?)

    init?(_ session: InboundTls) {
        switch session.badge {
        case "plaintext":
            self = .plaintext
        case "weak":
            self = .weak(version: Self.shortVersion(session.version), bits: session.bits)
        default:
            return nil
        }
    }

    /// The chip's text after "TLS": "none", or the version.
    public var chipToken: String {
        switch self {
        case .plaintext: return "none"
        case .weak(let version, _): return version
        }
    }

    /// True when the session is weak for its key size alone: a current
    /// protocol with a key under 128 bits. The copy then names the key.
    public var isShortKeyOnly: Bool {
        guard case .weak(let version, let bits) = self, let bits, bits < 128 else {
            return false
        }
        let parts = version.split(separator: ".").compactMap { Int($0) }
        return parts.count == 2 && (parts[0], parts[1]) >= (1, 3)
    }

    /// "TLSv1.2" → "1.2", "TLSv1" → "1.0"; anything else (SSLv3) as sent.
    static func shortVersion(_ version: String?) -> String {
        guard let version, !version.isEmpty else { return "?" }
        guard version.hasPrefix("TLSv") else { return version }
        let number = version.dropFirst("TLSv".count)
        return number.contains(".") ? String(number) : "\(number).0"
    }
}
