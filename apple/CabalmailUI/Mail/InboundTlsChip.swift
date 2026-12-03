import SwiftUI
import CabalmailKit

/// The reader's transport-encryption warning: a "TLS none" chip in the danger
/// colour when the message reached Cabalmail unencrypted, a "TLS 1.2" (or
/// similar) chip in the warning colour when it arrived over TLS older than
/// 1.3 or with a short key, and nothing at all otherwise. It sits in the
/// sender-authentication chip row (`AuthResultsLine`) and copies its shape,
/// so the four indicators read as one line.
///
/// Drawing nothing for a clean session is deliberate: the hop it measures is
/// one of several, and opportunistic TLS proves little, so only its failures
/// are worth the space (docs/inbound-tls.md). Bucketing lives in
/// CabalmailKit (`InboundTlsWarning`).
struct InboundTlsChip: View {
    let warning: InboundTlsWarning

    var body: some View {
        HStack(spacing: 3) {
            Text("TLS")
                .fontWeight(.semibold)
            Text(warning.chipToken)
        }
        .appFont(.caption2)
        .padding(.horizontal, 6)
        .padding(.vertical, 2)
        .foregroundStyle(foreground)
        .background(wash, in: Capsule())
        .help(explanation)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(accessibilityText)
    }

    private var foreground: Color {
        switch warning {
        case .plaintext: return ColorTokens.dangerFg
        case .weak: return ColorTokens.warningFg
        }
    }

    private var wash: Color {
        switch warning {
        case .plaintext: return ColorTokens.dangerWash
        case .weak: return ColorTokens.warningWash
        }
    }

    /// The hover text on macOS and iPad pointers.
    private var explanation: String {
        switch warning {
        case .plaintext:
            return "This message reached Cabalmail without encryption, "
                + "so it could have been read on the way."
        case .weak(let version, let bits):
            if warning.isShortKeyOnly, let bits {
                return "This message reached Cabalmail over TLS \(version) "
                    + "with a \(bits)-bit key, weaker than current encryption."
            }
            return "This message reached Cabalmail over \(Self.protocolName(version)), "
                + "older than current encryption (TLS 1.3)."
        }
    }

    private var accessibilityText: String {
        switch warning {
        case .plaintext:
            return "Transport encryption: none. " + explanation
        case .weak:
            return "Transport encryption: weak. " + explanation
        }
    }

    /// "1.2" reads as "TLS 1.2"; a non-TLS token ("SSLv3") as itself.
    private static func protocolName(_ version: String) -> String {
        version.first?.isNumber == true ? "TLS \(version)" : version
    }
}
