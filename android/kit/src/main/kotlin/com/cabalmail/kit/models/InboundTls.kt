package com.cabalmail.kit.models

import kotlinx.serialization.Serializable

/**
 * How a message's last hop reached Cabalmail: the TLS session the sending
 * server used on its hop into smtp-in, read server-side from the message's
 * `Received` chain (docs/inbound-tls.md). Null on the envelope for mail that
 * did not arrive from the internet through smtp-in (mail between Cabalmail
 * addresses, Sent copies, drafts) and for envelopes cached before the field
 * existed.
 *
 * The scale only warns: [warning] is a plaintext or weak hop and nothing
 * else, and an unbadged session is not a pass. Sendmail cannot report the
 * key-exchange group, so a TLS 1.3 session may or may not have been
 * post-quantum.
 */
@Serializable
data class InboundTls(
    val tls: Boolean = false,
    val version: String? = null,
    val cipher: String? = null,
    val bits: Int? = null,
    /**
     * The server's verdict token: `plaintext`, `weak`, or null. Kept as the
     * wire string so a token this build does not know still decodes, and
     * then shows nothing rather than failing the envelope.
     */
    val badge: String? = null,
    /**
     * The worst encryption a hop before smtp-in admitted to in its own
     * `Received` field, or null when none admitted any (or the envelope came
     * from a server or cache older than the field).
     */
    val earlier: InboundTlsAdmission? = null,
) {
    /**
     * What the reader should warn about, if anything: the worse of the last
     * hop's verdict and what an earlier hop admitted to.
     */
    val warning: InboundTlsWarning?
        get() =
            worseTlsWarning(
                tlsWarning(badge, version, bits, InboundTlsWarning.Hop.Last),
                earlier?.let { tlsWarning(it.badge, it.version, null, InboundTlsWarning.Hop.Earlier) },
            )
}

/**
 * What the hops before smtp-in admitted to (docs/inbound-tls.md, "Earlier
 * hops"). Those `Received` fields were written on the sender's side, so the
 * server reads them only for admissions: a claim of weak or no encryption is
 * against its writer's interest and is believed, and a claim of good
 * encryption proves nothing and is never reported. So this is always a
 * warning or an unknown token, never a pass.
 */
@Serializable
data class InboundTlsAdmission(
    val tls: Boolean = false,
    /** `TLSv1.2`, `TLSv1.0` or `SSLv3`, whatever shape the hop wrote it in. */
    val version: String? = null,
    /** `plaintext`, `weak`, or a token this build does not know. */
    val badge: String? = null,
)

/**
 * The two states the reader badges: danger for a hop with no encryption,
 * warning for one below TLS 1.3 or under 128 bits.
 */
sealed interface InboundTlsWarning {
    /** The chip's text after "TLS": `none`, or the version. */
    val chipToken: String

    /** Which hop the warning is about. */
    val hop: Hop

    enum class Hop {
        /** The sending server's hop into smtp-in, which Cabalmail recorded. */
        Last,

        /** A hop before that, which a server upstream admitted to. */
        Earlier,
    }

    data class Plaintext(
        override val hop: Hop,
    ) : InboundTlsWarning {
        override val chipToken: String get() = "none"
    }

    /** [version] is the short form the chip shows (`1.2`, `SSLv3`). */
    data class Weak(
        val version: String,
        val bits: Int?,
        override val hop: Hop,
    ) : InboundTlsWarning {
        override val chipToken: String get() = version

        /**
         * True when the session is weak for its key size alone: a current
         * protocol with a key under 128 bits. The copy then names the key.
         */
        val isShortKeyOnly: Boolean
            get() {
                val parts = version.split('.').mapNotNull { it.toIntOrNull() }
                val current = parts.size == 2 && (parts[0] > 1 || (parts[0] == 1 && parts[1] >= 3))
                return current && bits != null && bits < 128
            }
    }
}

private fun tlsWarning(
    badge: String?,
    version: String?,
    bits: Int?,
    hop: InboundTlsWarning.Hop,
): InboundTlsWarning? =
    when (badge) {
        "plaintext" -> InboundTlsWarning.Plaintext(hop)
        "weak" -> InboundTlsWarning.Weak(shortTlsVersion(version), bits, hop)
        else -> null
    }

/**
 * The worse of two warnings: no encryption over weak encryption, and between
 * two weak sessions the older protocol. A tie goes to [first], which
 * [InboundTls.warning] passes as the last hop, the one Cabalmail recorded
 * itself.
 */
internal fun worseTlsWarning(
    first: InboundTlsWarning?,
    second: InboundTlsWarning?,
): InboundTlsWarning? =
    when {
        first == null -> second
        second == null -> first
        severityOrder.compare(second, first) < 0 -> second
        else -> first
    }

/** Lower is worse. */
private val severityOrder: Comparator<InboundTlsWarning> =
    compareBy<InboundTlsWarning> { if (it is InboundTlsWarning.Plaintext) 0 else 1 }
        .thenBy { protocolOrder(it).first }
        .thenBy { protocolOrder(it).second }

/**
 * `1.2` as (1, 2), and `SSLv3` as (0, 3), older than any TLS. Anything else
 * (the `?` of a session that named no version) sorts after every known
 * protocol, so a known one wins the comparison.
 */
private fun protocolOrder(warning: InboundTlsWarning): Pair<Int, Int> {
    val version = (warning as? InboundTlsWarning.Weak)?.version ?: return 0 to 0
    if (version.startsWith("SSLv")) {
        version.removePrefix("SSLv").toIntOrNull()?.let { return 0 to it }
    }
    val parts = version.split('.').mapNotNull { it.toIntOrNull() }
    return if (parts.size == 2) parts[0] to parts[1] else Int.MAX_VALUE to Int.MAX_VALUE
}

/** `TLSv1.2` → `1.2`, `TLSv1` → `1.0`; anything else (`SSLv3`) as sent. */
internal fun shortTlsVersion(version: String?): String {
    if (version.isNullOrEmpty()) return "?"
    if (!version.startsWith("TLSv")) return version
    val number = version.removePrefix("TLSv")
    return if ('.' in number) number else "$number.0"
}
