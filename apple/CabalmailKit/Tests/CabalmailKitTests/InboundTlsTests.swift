import XCTest
@testable import CabalmailKit

/// The `inbound_tls` envelope field (docs/inbound-tls.md): decoding it, and
/// bucketing it into the reader's two warnings. The scale only warns, so the
/// invariant is the reverse of the auth chips': nothing absent, unknown or
/// clean may produce a warning, and the server's plaintext and weak verdicts
/// always do.
final class InboundTlsTests: XCTestCase {

    // MARK: - Wire decoding

    private func decodeEnvelope(inboundTlsJson: String?) throws -> ApiEnvelope {
        let field = inboundTlsJson.map { ", \"inbound_tls\": \($0)" } ?? ""
        let json = """
        {
          "id": 7, "date": "2026-12-03 19:31:00", "subject": "hi",
          "from": ["a@x.com"], "to": ["b@y.com"], "cc": [], "flags": []\(field)
        }
        """
        return try JSONDecoder().decode(ApiEnvelope.self, from: Data(json.utf8))
    }

    func testDecodesAWeakSession() throws {
        // The shape stage returned for a TLS 1.2 delivery on 2026-12-03.
        let env = try decodeEnvelope(inboundTlsJson: """
        {"tls": true, "version": "TLSv1.2", "cipher": "ECDHE-ECDSA-AES256-GCM-SHA384",
         "bits": 256, "badge": "weak"}
        """)
        XCTAssertEqual(env.inboundTls, InboundTls(
            tls: true, version: "TLSv1.2", cipher: "ECDHE-ECDSA-AES256-GCM-SHA384",
            bits: 256, badge: "weak"
        ))
        XCTAssertEqual(env.inboundTls?.warning, .weak(version: "1.2", bits: 256))
    }

    func testDecodesAPlaintextHop() throws {
        let env = try decodeEnvelope(inboundTlsJson: #"{"tls": false, "badge": "plaintext"}"#)
        XCTAssertEqual(env.inboundTls?.tls, false)
        XCTAssertEqual(env.inboundTls?.warning, .plaintext)
    }

    func testDecodesACleanSessionWithoutAWarning() throws {
        let env = try decodeEnvelope(inboundTlsJson: """
        {"tls": true, "version": "TLSv1.3", "cipher": "TLS_AES_256_GCM_SHA384",
         "bits": 256, "badge": null}
        """)
        XCTAssertEqual(env.inboundTls?.version, "TLSv1.3")
        XCTAssertNil(env.inboundTls?.warning)
    }

    func testAbsentKeyAndJsonNullDecodeAsNil() throws {
        XCTAssertNil(try decodeEnvelope(inboundTlsJson: nil).inboundTls)
        XCTAssertNil(try decodeEnvelope(inboundTlsJson: "null").inboundTls)
    }

    func testAnUnknownBadgeDecodesWithoutAWarning() throws {
        let env = try decodeEnvelope(inboundTlsJson: #"{"tls": true, "badge": "deprecated"}"#)
        XCTAssertNotNil(env.inboundTls)
        XCTAssertNil(env.inboundTls?.warning)
    }

    func testMakeEnvelopeCarriesInboundTls() throws {
        let raw = try decodeEnvelope(inboundTlsJson: #"{"tls": false, "badge": "plaintext"}"#)
        XCTAssertEqual(ApiBackedImapClient.makeEnvelope(raw).inboundTls?.warning, .plaintext)
    }

    func testSearchEnvelopeDecodesInboundTls() throws {
        let json = """
        {
          "id": 3, "from": [], "to": [], "cc": [], "flags": [],
          "folder": "INBOX", "inbound_tls": {"tls": false, "badge": "plaintext"}
        }
        """
        let env = try JSONDecoder().decode(ApiSearchEnvelope.self, from: Data(json.utf8))
        XCTAssertEqual(env.inboundTls?.badge, "plaintext")
    }

    // MARK: - Envelope cache compatibility

    func testEnvelopeSnapshotRoundTripsTheField() throws {
        let session = InboundTls(tls: true, version: "TLSv1.1", cipher: "AES", bits: 256, badge: "weak")
        let encoded = try JSONEncoder().encode(Envelope(uid: 9, inboundTls: session))
        XCTAssertEqual(try JSONDecoder().decode(Envelope.self, from: encoded).inboundTls, session)
    }

    func testEnvelopeSnapshotWithoutFieldDecodesWithoutABadge() throws {
        let encoded = try JSONEncoder().encode(Envelope(uid: 9))
        var dict = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
        dict.removeValue(forKey: "inboundTls")
        let legacy = try JSONSerialization.data(withJSONObject: dict)
        XCTAssertNil(try JSONDecoder().decode(Envelope.self, from: legacy).inboundTls)
    }

    func testCopiesPreserveInboundTls() {
        let session = InboundTls(tls: false, badge: "plaintext")
        let envelope = Envelope(uid: 4, inboundTls: session)
        XCTAssertEqual(envelope.withFlags([.seen]).inboundTls, session)
        XCTAssertEqual(
            envelope.withThreading(messageId: "<m@x>", inReplyTo: nil, references: []).inboundTls,
            session
        )
    }

    // MARK: - Warning and chip text

    func testOnlyTheServersTwoVerdictsWarn() {
        XCTAssertEqual(InboundTls(tls: false, badge: "plaintext").warning, .plaintext)
        XCTAssertNotNil(InboundTls(tls: true, version: "TLSv1.2", badge: "weak").warning)
        // The server decides; the client never re-derives a warning from
        // the version, so a clean verdict stays clean whatever it carries.
        XCTAssertNil(InboundTls(tls: true, version: "TLSv1.2", bits: 256, badge: nil).warning)
        XCTAssertNil(InboundTls(tls: false, badge: nil).warning)
    }

    func testChipTokens() {
        XCTAssertEqual(InboundTlsWarning.plaintext.chipToken, "none")
        let tokens = ["TLSv1.2": "1.2", "TLSv1.1": "1.1", "TLSv1": "1.0", "SSLv3": "SSLv3"]
        for (wire, token) in tokens {
            XCTAssertEqual(
                InboundTls(tls: true, version: wire, bits: 256, badge: "weak").warning?.chipToken,
                token, wire
            )
        }
        XCTAssertEqual(InboundTls(tls: true, badge: "weak").warning?.chipToken, "?")
    }

    func testShortKeyOnlyNamesTheKey() {
        XCTAssertTrue(InboundTls(tls: true, version: "TLSv1.3", bits: 112, badge: "weak")
            .warning?.isShortKeyOnly ?? false)
        XCTAssertFalse(InboundTls(tls: true, version: "TLSv1.2", bits: 112, badge: "weak")
            .warning?.isShortKeyOnly ?? true)
        XCTAssertFalse(InboundTls(tls: true, version: "TLSv1.2", bits: 256, badge: "weak")
            .warning?.isShortKeyOnly ?? true)
        XCTAssertFalse(InboundTlsWarning.plaintext.isShortKeyOnly)
    }
}
