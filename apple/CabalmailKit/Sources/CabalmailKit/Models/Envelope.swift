import Foundation

/// RFC 3501 address pair — display name + mailbox@host.
public struct EmailAddress: Sendable, Codable, Hashable {
    public let name: String?
    public let mailbox: String
    public let host: String

    public init(name: String?, mailbox: String, host: String) {
        self.name = name
        self.mailbox = mailbox
        self.host = host
    }

    /// Display name with any wrapping double-quotes stripped. Some IMAP
    /// servers return the RFC 5322 phrase verbatim in addr-name (Dovecot
    /// for one), so a `From: "Alice Smith" <a@x>` would otherwise render
    /// as `"Alice Smith"` in the UI. The parser also strips these on the
    /// way in; this property is a defense for cached envelopes captured
    /// before that change.
    public var displayName: String? {
        guard let name, !name.isEmpty else { return nil }
        if name.count >= 2, name.first == "\"", name.last == "\"" {
            return String(name.dropFirst().dropLast())
        }
        return name
    }

    /// Human-readable mailbox rendering for UI surfaces (detail To/Cc
    /// lines, forwarded-message headers): `Name <addr@host>` without RFC
    /// 5322 phrase quoting, matching the React client. Not for wire use -
    /// the API path sends bare addresses and the /send Lambda owns From
    /// quoting server-side.
    public var formatted: String {
        let addr = "\(mailbox)@\(host)"
        if let displayName {
            return "\(displayName) <\(addr)>"
        }
        return addr
    }
}

/// IMAP FETCH ENVELOPE + FLAGS + INTERNALDATE + RFC822.SIZE, per RFC 3501.
public struct Envelope: Sendable, Codable, Hashable, Identifiable {
    public let uid: UInt32
    public let messageId: String?
    public let date: Date?
    public let subject: String?
    public let from: [EmailAddress]
    public let sender: [EmailAddress]
    public let replyTo: [EmailAddress]
    public let to: [EmailAddress]
    public let cc: [EmailAddress]
    public let bcc: [EmailAddress]
    public let inReplyTo: String?
    /// RFC 5322 References chain (angle-bracketed ids, oldest first). The
    /// server caps it at the newest 20 ids; reply threading only ever
    /// appends one id to what it received, so the cap is loss-free for
    /// composing. Empty for envelopes cached before the field existed.
    public let references: [String]
    public let flags: Set<Flag>
    public let internalDate: Date?
    public let size: UInt32?
    public let hasAttachments: Bool

    /// True when the sender marked the message as high priority via the
    /// `X-Priority` / `Importance` / `Priority` headers. Mirrors React's
    /// `priority-1` / `priority-2` interpretation (see
    /// `react/admin/src/Email/Messages/Envelope.jsx`). Surfaced as a
    /// single Bool because the visible UI is also binary — the message
    /// either gets an importance badge or it doesn't. Defaults to false
    /// so cached envelopes captured before this field existed decode
    /// against the previous schema without losing the rest of the
    /// snapshot.
    public let isImportant: Bool

    /// SPF/DKIM/DMARC verdicts stamped by smtp-in and parsed by the
    /// Lambda. Nil for pre-feature mail, internally-routed mail, and
    /// envelopes cached before the field existed — all of which must
    /// render as "not verified", never as pass (see `AuthResults`).
    public let authResults: AuthResults?

    /// The TLS session of the message's hop into smtp-in. Nil for mail that
    /// did not arrive from the internet and for envelopes cached before the
    /// field existed; the reader badges only plaintext and weak sessions
    /// (see `InboundTls`).
    public let inboundTls: InboundTls?

    /// The folder this envelope was listed from, when the producer stamped
    /// one: every search row carries its own (`SearchedEnvelope`), and the
    /// message list stamps its folder onto every row it loads, so a row
    /// names its message on its own (`ref`). Nil for an envelope nothing
    /// has placed yet, such as one decoded from a cache snapshot, whose
    /// folder is the snapshot's.
    ///
    /// Not encoded: an `EnvelopeCache` snapshot is already one folder's,
    /// and leaving it out keeps the snapshot bytes as they were (see
    /// `CodingKeys`). It does take part in `==`, so the same message's row
    /// in INBOX and its row in Sent are two different rows.
    public private(set) var folder: String?

    /// The per-folder UID. Unique only within one folder: rows from several
    /// folders identify by `ref` instead.
    public var id: UInt32 { uid }

    /// The message's identity, when the envelope knows its folder.
    public var ref: MessageRef? {
        folder.map { MessageRef(folder: $0, uid: uid, messageId: messageId) }
    }

    /// The message's identity, taking `defaultFolder` for an envelope that
    /// carries no folder. `uidValidity` is the default folder's, so it is
    /// attached only when the ref lands in that folder.
    public func ref(defaultFolder: String, uidValidity: UInt32? = nil) -> MessageRef {
        let resolved = folder ?? defaultFolder
        return MessageRef(
            folder: resolved,
            uid: uid,
            uidValidity: resolved == defaultFolder ? uidValidity : nil,
            messageId: messageId
        )
    }

    /// A copy placed in `folder`.
    public func inFolder(_ folder: String) -> Envelope {
        var copy = self
        copy.folder = folder
        return copy
    }

    /// Display bucket for `authResults` — the list row shows a warning
    /// icon only for `.warning`; the detail view chips render in all
    /// three states.
    public var authVerification: AuthVerificationState {
        AuthVerificationState(authResults)
    }

    public init(
        uid: UInt32,
        messageId: String? = nil,
        date: Date? = nil,
        subject: String? = nil,
        from: [EmailAddress] = [],
        sender: [EmailAddress] = [],
        replyTo: [EmailAddress] = [],
        to: [EmailAddress] = [],
        cc: [EmailAddress] = [],
        bcc: [EmailAddress] = [],
        inReplyTo: String? = nil,
        references: [String] = [],
        flags: Set<Flag> = [],
        internalDate: Date? = nil,
        size: UInt32? = nil,
        hasAttachments: Bool = false,
        isImportant: Bool = false,
        authResults: AuthResults? = nil,
        inboundTls: InboundTls? = nil,
        folder: String? = nil
    ) {
        self.uid = uid
        self.messageId = messageId
        self.date = date
        self.subject = subject
        self.from = from
        self.sender = sender
        self.replyTo = replyTo
        self.to = to
        self.cc = cc
        self.bcc = bcc
        self.inReplyTo = inReplyTo
        self.references = references
        self.flags = flags
        self.internalDate = internalDate
        self.size = size
        self.hasAttachments = hasAttachments
        self.isImportant = isImportant
        self.authResults = authResults
        self.inboundTls = inboundTls
        self.folder = folder
    }

    /// Every stored field but `folder`, which a snapshot never carries.
    /// Spelled out (rather than synthesized) only to leave `folder` out of
    /// the encoded form.
    private enum CodingKeys: String, CodingKey {
        case uid, messageId, date, subject, from, sender, replyTo, to, cc, bcc
        case inReplyTo, references, flags, internalDate, size, hasAttachments
        case isImportant, authResults, inboundTls
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        self.uid = try container.decode(UInt32.self, forKey: .uid)
        self.messageId = try container.decodeIfPresent(String.self, forKey: .messageId)
        self.date = try container.decodeIfPresent(Date.self, forKey: .date)
        self.subject = try container.decodeIfPresent(String.self, forKey: .subject)
        self.from = try container.decodeIfPresent([EmailAddress].self, forKey: .from) ?? []
        self.sender = try container.decodeIfPresent([EmailAddress].self, forKey: .sender) ?? []
        self.replyTo = try container.decodeIfPresent([EmailAddress].self, forKey: .replyTo) ?? []
        self.to = try container.decodeIfPresent([EmailAddress].self, forKey: .to) ?? []
        self.cc = try container.decodeIfPresent([EmailAddress].self, forKey: .cc) ?? []
        self.bcc = try container.decodeIfPresent([EmailAddress].self, forKey: .bcc) ?? []
        self.inReplyTo = try container.decodeIfPresent(String.self, forKey: .inReplyTo)
        // Default so envelope-cache snapshots written before this field
        // existed decode against the previous schema (same rationale as
        // `isImportant` below).
        self.references = try container.decodeIfPresent([String].self, forKey: .references) ?? []
        self.flags = try container.decodeIfPresent(Set<Flag>.self, forKey: .flags) ?? []
        self.internalDate = try container.decodeIfPresent(Date.self, forKey: .internalDate)
        self.size = try container.decodeIfPresent(UInt32.self, forKey: .size)
        self.hasAttachments = try container.decodeIfPresent(Bool.self, forKey: .hasAttachments) ?? false
        // Defaulting `isImportant` here lets snapshots written by versions
        // before this field landed decode cleanly — the alternative (whole-
        // snapshot decode failure followed by a refetch) is correct but
        // costs the user a wait on every first launch after the upgrade.
        self.isImportant = try container.decodeIfPresent(Bool.self, forKey: .isImportant) ?? false
        // Nil (not-verified) for cache snapshots predating the field —
        // absent auth data must never decode into anything pass-shaped.
        self.authResults = try container.decodeIfPresent(AuthResults.self, forKey: .authResults)
        // Nil (no badge) for cache snapshots predating the field.
        self.inboundTls = try container.decodeIfPresent(InboundTls.self, forKey: .inboundTls)
        self.folder = nil
    }
}

extension Envelope {
    /// Returns a copy with `flags` in place of its own.
    public func withFlags(_ flags: Set<Flag>) -> Envelope {
        Envelope(
            uid: uid,
            messageId: messageId,
            date: date,
            subject: subject,
            from: from,
            sender: sender,
            replyTo: replyTo,
            to: to,
            cc: cc,
            bcc: bcc,
            inReplyTo: inReplyTo,
            references: references,
            flags: flags,
            internalDate: internalDate,
            size: size,
            hasAttachments: hasAttachments,
            isImportant: isImportant,
            authResults: authResults,
            inboundTls: inboundTls,
            folder: folder
        )
    }

    /// Returns a copy with the RFC 5322 threading identity replaced.
    ///
    /// Used by the open-message reply path: a cached or pre-rollout
    /// envelope may lack `messageId` / `inReplyTo` / `references`, but the
    /// fetched message body always carries the real headers, so the detail
    /// view overlays them before seeding `ReplyBuilder`.
    public func withThreading(
        messageId: String?,
        inReplyTo: String?,
        references: [String]
    ) -> Envelope {
        Envelope(
            uid: uid,
            messageId: messageId,
            date: date,
            subject: subject,
            from: from,
            sender: sender,
            replyTo: replyTo,
            to: to,
            cc: cc,
            bcc: bcc,
            inReplyTo: inReplyTo,
            references: references,
            flags: flags,
            internalDate: internalDate,
            size: size,
            hasAttachments: hasAttachments,
            isImportant: isImportant,
            authResults: authResults,
            inboundTls: inboundTls,
            folder: folder
        )
    }
}
