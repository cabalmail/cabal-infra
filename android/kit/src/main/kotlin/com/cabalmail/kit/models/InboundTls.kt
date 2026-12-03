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
) {
    /** What the reader should warn about, if anything. */
    val warning: InboundTlsWarning?
        get() =
            when (badge) {
                "plaintext" -> InboundTlsWarning.Plaintext
                "weak" -> InboundTlsWarning.Weak(shortTlsVersion(version), bits)
                else -> null
            }
}

/**
 * The two states the reader badges: danger for a hop with no encryption,
 * warning for one below TLS 1.3 or under 128 bits.
 */
sealed interface InboundTlsWarning {
    /** The chip's text after "TLS": `none`, or the version. */
    val chipToken: String

    data object Plaintext : InboundTlsWarning {
        override val chipToken: String = "none"
    }

    /** [version] is the short form the chip shows (`1.2`, `SSLv3`). */
    data class Weak(
        val version: String,
        val bits: Int?,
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

/** `TLSv1.2` → `1.2`, `TLSv1` → `1.0`; anything else (`SSLv3`) as sent. */
internal fun shortTlsVersion(version: String?): String {
    if (version.isNullOrEmpty()) return "?"
    if (!version.startsWith("TLSv")) return version
    val number = version.removePrefix("TLSv")
    return if ('.' in number) number else "$number.0"
}
