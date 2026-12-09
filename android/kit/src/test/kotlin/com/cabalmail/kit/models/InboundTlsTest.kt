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
 * bucketing it and its earlier-hop admission into the reader's two
 * warnings. The scale only warns, so nothing absent, unknown or clean may
 * warn, and the server's plaintext and weak verdicts always do, whichever
 * hop they are about.
 */
class InboundTlsTest {
    private val last = InboundTlsWarning.Hop.Last
    private val earlier = InboundTlsWarning.Hop.Earlier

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
        assertEquals(InboundTlsWarning.Weak("1.2", 256, last), decoded?.warning)
        assertNull(decoded?.earlier)
    }

    @Test
    fun `a plaintext hop warns as plaintext`() {
        val decoded = envelope("""{"tls": false, "badge": "plaintext"}""").inboundTls
        assertEquals(false, decoded?.tls)
        assertEquals(InboundTlsWarning.Plaintext(last), decoded?.warning)
    }

    @Test
    fun `an earlier admission decodes and warns as the earlier hop's`() {
        val decoded =
            envelope(
                """{"tls": true, "version": "TLSv1.3", "cipher": "TLS_AES_256_GCM_SHA384", "bits": 256,
                   "badge": null, "earlier": {"tls": true, "version": "TLSv1.2", "badge": "weak"}}""",
            ).inboundTls
        assertEquals(InboundTlsAdmission(tls = true, version = "TLSv1.2", badge = "weak"), decoded?.earlier)
        assertEquals(InboundTlsWarning.Weak("1.2", null, earlier), decoded?.warning)
    }

    @Test
    fun `an earlier plaintext admission warns as plaintext`() {
        val decoded =
            envelope(
                """{"tls": true, "version": "TLSv1.3", "bits": 256, "badge": null,
                   "earlier": {"tls": false, "badge": "plaintext"}}""",
            ).inboundTls
        assertEquals(InboundTlsWarning.Plaintext(earlier), decoded?.warning)
    }

    @Test
    fun `an unknown earlier badge decodes without a warning`() {
        val decoded =
            envelope(
                """{"tls": true, "version": "TLSv1.3", "bits": 256, "badge": null,
                   "earlier": {"tls": true, "badge": "deprecated"}}""",
            ).inboundTls
        assertNotNull(decoded?.earlier)
        assertNull(decoded?.warning)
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
        // And one written before the earlier-hop admission existed.
        val withEarlier = session.copy(earlier = InboundTlsAdmission(tls = false, badge = "plaintext"))
        val storedEarlier = json.encodeToString(Envelope.serializer(), Envelope(id = 9, inboundTls = withEarlier))
        assertEquals(withEarlier, json.decodeFromString<Envelope>(storedEarlier).inboundTls)
        val legacy = json.decodeFromString<Envelope>("""{"id": 9, "inbound_tls": {"tls": true, "badge": "weak"}}""")
        assertNull(legacy.inboundTls?.earlier)
    }

    @Test
    fun `only the server's two verdicts warn`() {
        assertEquals(InboundTlsWarning.Plaintext(last), InboundTls(tls = false, badge = "plaintext").warning)
        assertNotNull(InboundTls(tls = true, version = "TLSv1.2", badge = "weak").warning)
        // The server decides; the client never re-derives a warning from the
        // version, so a clean verdict stays clean whatever it carries.
        assertNull(InboundTls(tls = true, version = "TLSv1.2", bits = 256).warning)
        assertNull(InboundTls(tls = false).warning)
        assertNull(
            InboundTls(
                tls = true,
                version = "TLSv1.3",
                earlier = InboundTlsAdmission(tls = true, version = "TLSv1.2"),
            ).warning,
        )
    }

    private val cleanLast = InboundTls(tls = true, version = "TLSv1.3", bits = 256)
    private val plainLast = InboundTls(tls = false, badge = "plaintext")
    private val weak12Last = InboundTls(tls = true, version = "TLSv1.2", bits = 256, badge = "weak")
    private val plainEarlier = InboundTlsAdmission(tls = false, badge = "plaintext")

    private fun weakEarlier(version: String) = InboundTlsAdmission(tls = true, version = version, badge = "weak")

    private fun warning(
        last: InboundTls,
        admission: InboundTlsAdmission?,
    ) = last.copy(earlier = admission).warning

    @Test
    fun `an earlier admission warns when the last hop is clean`() {
        assertEquals(InboundTlsWarning.Plaintext(earlier), warning(cleanLast, plainEarlier))
        assertEquals(InboundTlsWarning.Weak("1.2", null, earlier), warning(cleanLast, weakEarlier("TLSv1.2")))
        assertNull(warning(cleanLast, null))
    }

    @Test
    fun `no encryption outranks weak encryption on either hop`() {
        assertEquals(InboundTlsWarning.Plaintext(earlier), warning(weak12Last, plainEarlier))
        assertEquals(InboundTlsWarning.Plaintext(last), warning(plainLast, weakEarlier("SSLv3")))
    }

    @Test
    fun `the older protocol outranks the newer`() {
        assertEquals(InboundTlsWarning.Weak("1.0", null, earlier), warning(weak12Last, weakEarlier("TLSv1.0")))
        assertEquals(InboundTlsWarning.Weak("SSLv3", null, earlier), warning(weak12Last, weakEarlier("SSLv3")))
        val tls10Last = InboundTls(tls = true, version = "TLSv1", bits = 256, badge = "weak")
        assertEquals(InboundTlsWarning.Weak("1.0", 256, last), warning(tls10Last, weakEarlier("TLSv1.2")))
    }

    @Test
    fun `a tie goes to the last hop`() {
        assertEquals(InboundTlsWarning.Plaintext(last), warning(plainLast, plainEarlier))
        assertEquals(InboundTlsWarning.Weak("1.2", 256, last), warning(weak12Last, weakEarlier("TLSv1.2")))
    }

    @Test
    fun `a known version outranks an unknown one`() {
        val unknownLast = InboundTls(tls = true, badge = "weak")
        assertEquals(InboundTlsWarning.Weak("1.2", null, earlier), warning(unknownLast, weakEarlier("TLSv1.2")))
    }

    @Test
    fun `a short key on the last hop yields to an older earlier protocol`() {
        val shortKeyLast = InboundTls(tls = true, version = "TLSv1.3", bits = 112, badge = "weak")
        assertEquals(InboundTlsWarning.Weak("1.2", null, earlier), warning(shortKeyLast, weakEarlier("TLSv1.2")))
    }

    @Test
    fun `chip tokens`() {
        assertEquals("none", InboundTlsWarning.Plaintext(last).chipToken)
        assertEquals("none", InboundTlsWarning.Plaintext(earlier).chipToken)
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
        assertTrue(InboundTlsWarning.Weak("1.3", 112, last).isShortKeyOnly)
        assertFalse(InboundTlsWarning.Weak("1.2", 112, last).isShortKeyOnly)
        assertFalse(InboundTlsWarning.Weak("1.2", 256, last).isShortKeyOnly)
        assertFalse(InboundTlsWarning.Weak("SSLv3", 40, last).isShortKeyOnly)
        // An earlier hop names no key size, so its warning never names one.
        assertFalse(InboundTlsWarning.Weak("1.3", null, earlier).isShortKeyOnly)
    }
}
