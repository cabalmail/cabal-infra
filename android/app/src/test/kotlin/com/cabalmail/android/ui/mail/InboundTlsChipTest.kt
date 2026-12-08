package com.cabalmail.android.ui.mail

import com.cabalmail.android.R
import com.cabalmail.kit.models.InboundTls
import com.cabalmail.kit.models.InboundTlsWarning
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Test

/**
 * The reader's transport-encryption chip (docs/inbound-tls.md): red for an
 * unencrypted arrival, amber for a weak one, whichever hop it is about, and
 * the TalkBack text that says why and whose report it is.
 */
class InboundTlsChipTest {
    private val last = InboundTlsWarning.Hop.Last
    private val earlier = InboundTlsWarning.Hop.Earlier

    @Test
    fun `plaintext is danger and weak is a warning`() {
        assertEquals(HeaderChipTone.Danger, inboundTlsChipTone(InboundTlsWarning.Plaintext(last)))
        assertEquals(HeaderChipTone.Warning, inboundTlsChipTone(InboundTlsWarning.Weak("1.2", 256, last)))
        assertEquals(HeaderChipTone.Danger, inboundTlsChipTone(InboundTlsWarning.Plaintext(earlier)))
        assertEquals(HeaderChipTone.Warning, inboundTlsChipTone(InboundTlsWarning.Weak("1.2", null, earlier)))
    }

    @Test
    fun `the auth chips keep their two tones`() {
        assertEquals(HeaderChipTone.Ok, authChipTone("pass"))
        assertEquals(HeaderChipTone.Warning, authChipTone("fail"))
        assertEquals(HeaderChipTone.Warning, authChipTone("none"))
    }

    @Test
    fun `each warning has its own description`() {
        assertEquals(
            R.string.inbound_tls_plaintext_description,
            inboundTlsDescriptionRes(InboundTlsWarning.Plaintext(last)),
        )
        assertEquals(
            R.string.inbound_tls_weak_description,
            inboundTlsDescriptionRes(InboundTlsWarning.Weak("1.2", 256, last)),
        )
        assertEquals(
            R.string.inbound_tls_short_key_description,
            inboundTlsDescriptionRes(InboundTlsWarning.Weak("1.3", 112, last)),
        )
        assertEquals(
            R.string.inbound_tls_earlier_plaintext_description,
            inboundTlsDescriptionRes(InboundTlsWarning.Plaintext(earlier)),
        )
        assertEquals(
            R.string.inbound_tls_earlier_weak_description,
            inboundTlsDescriptionRes(InboundTlsWarning.Weak("1.2", null, earlier)),
        )
        // An earlier hop's report never names a key, even one that looks short.
        assertEquals(
            R.string.inbound_tls_earlier_weak_description,
            inboundTlsDescriptionRes(InboundTlsWarning.Weak("1.3", 112, earlier)),
        )
    }

    @Test
    fun `protocol names read naturally`() {
        assertEquals("TLS 1.2", inboundTlsProtocolName("1.2"))
        assertEquals("SSLv3", inboundTlsProtocolName("SSLv3"))
    }

    @Test
    fun `stage's two warning envelopes produce the expected chips`() {
        // uid 973 (no STARTTLS) and uid 972 (TLS 1.2) on stage, 2026-12-03.
        val plain = InboundTls(tls = false, badge = "plaintext").warning!!
        assertEquals("none", plain.chipToken)
        assertEquals(HeaderChipTone.Danger, inboundTlsChipTone(plain))
        val weak = InboundTls(tls = true, version = "TLSv1.2", bits = 256, badge = "weak").warning!!
        assertEquals("1.2", weak.chipToken)
        assertEquals(HeaderChipTone.Warning, inboundTlsChipTone(weak))
    }
}
