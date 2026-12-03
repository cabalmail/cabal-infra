package com.cabalmail.kit.models

import kotlinx.serialization.json.Json
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test

/**
 * The `inbound_tls` envelope field (docs/inbound-tls.md): decoding it, and
 * bucketing it into the reader's two warnings. The scale only warns, so
 * nothing absent, unknown or clean may warn, and the server's plaintext and
 * weak verdicts always do.
 */
class InboundTlsTest {
    private val json = Json { ignoreUnknownKeys = true }

    private fun envelope(inboundTls: String?): Envelope {
        val field = inboundTls?.let { """, "inbound_tls": $it""" } ?: ""
        return json.decodeFromString(
            """{"id": 7, "date": "2026-12-03 19:31:00", "from": ["a@x.com"], "flags": []$field}""",
        )
    }

    @Test
    fun `a weak session decodes and warns with its short version`() {
        // The shape stage returned for a TLS 1.2 delivery on 2026-12-03.
        val decoded =
            envelope(
                """{"tls": true, "version": "TLSv1.2", "cipher": "ECDHE-ECDSA-AES256-GCM-SHA384",
                   "bits": 256, "badge": "weak"}""",
            ).inboundTls
        assertEquals(
            InboundTls(
                tls = true,
                version = "TLSv1.2",
                cipher = "ECDHE-ECDSA-AES256-GCM-SHA384",
                bits = 256,
                badge = "weak",
            ),
            decoded,
        )
        assertEquals(InboundTlsWarning.Weak("1.2", 256), decoded?.warning)
    }

    @Test
    fun `a plaintext hop warns as plaintext`() {
        val decoded = envelope("""{"tls": false, "badge": "plaintext"}""").inboundTls
        assertEquals(false, decoded?.tls)
        assertEquals(InboundTlsWarning.Plaintext, decoded?.warning)
    }

    @Test
    fun `a clean session decodes without a warning`() {
        val decoded =
            envelope(
                """{"tls": true, "version": "TLSv1.3", "cipher": "TLS_AES_256_GCM_SHA384", "bits": 256, "badge": null}""",
            ).inboundTls
        assertEquals("TLSv1.3", decoded?.version)
        assertNull(decoded?.warning)
    }

    @Test
    fun `an absent key and JSON null decode as null`() {
        assertNull(envelope(null).inboundTls)
        assertNull(envelope("null").inboundTls)
    }

    @Test
    fun `an unknown badge decodes without a warning`() {
        val decoded = envelope("""{"tls": true, "badge": "deprecated"}""").inboundTls
        assertNotNull(decoded)
        assertNull(decoded?.warning)
    }

    @Test
    fun `the envelope cache round-trips the field and reads old rows without it`() {
        val session = InboundTls(tls = true, version = "TLSv1.1", cipher = "AES", bits = 256, badge = "weak")
        val stored = json.encodeToString(Envelope.serializer(), Envelope(id = 9, inboundTls = session))
        assertEquals(session, json.decodeFromString<Envelope>(stored).inboundTls)
        // A row written before the field existed.
        assertNull(json.decodeFromString<Envelope>("""{"id": 9}""").inboundTls)
    }

    @Test
    fun `only the server's two verdicts warn`() {
        assertEquals(InboundTlsWarning.Plaintext, InboundTls(tls = false, badge = "plaintext").warning)
        assertNotNull(InboundTls(tls = true, version = "TLSv1.2", badge = "weak").warning)
        // The server decides; the client never re-derives a warning from the
        // version, so a clean verdict stays clean whatever it carries.
        assertNull(InboundTls(tls = true, version = "TLSv1.2", bits = 256).warning)
        assertNull(InboundTls(tls = false).warning)
    }

    @Test
    fun `chip tokens`() {
        assertEquals("none", InboundTlsWarning.Plaintext.chipToken)
        mapOf("TLSv1.2" to "1.2", "TLSv1.1" to "1.1", "TLSv1" to "1.0", "SSLv3" to "SSLv3").forEach { (wire, token) ->
            assertEquals(
                token,
                InboundTls(tls = true, version = wire, bits = 256, badge = "weak").warning?.chipToken,
                wire,
            )
        }
        assertEquals("?", InboundTls(tls = true, badge = "weak").warning?.chipToken)
    }

    @Test
    fun `a short key on a current protocol names the key`() {
        assertTrue(InboundTlsWarning.Weak("1.3", 112).isShortKeyOnly)
        assertFalse(InboundTlsWarning.Weak("1.2", 112).isShortKeyOnly)
        assertFalse(InboundTlsWarning.Weak("1.2", 256).isShortKeyOnly)
        assertFalse(InboundTlsWarning.Weak("SSLv3", 40).isShortKeyOnly)
    }
}
