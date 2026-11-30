import SwiftUI
import CabalmailKit

/// One filter pill: an icon, its label, an optional count, and its state
/// drawn on its face (`FilterPillFace`). Every pill row draws its pills with
/// this, so the message list, the feed item list, both sidebar filter rows
/// and the address list look alike. What a tap means (a radio choice or a
/// toggle) is the caller's; the pill only draws what it is told is on. A
/// list bar's Flagged pill is this one until Settings > Flags holds a flag
/// of the user's own, and `FlagFilterPill`, a menu with the same face, after.
struct FilterPill: View {
    let label: String
    let isOn: Bool
    /// The number after the label. Nil draws none.
    var count: Int?
    /// The SF Symbol before the label while the pill is unlit
    /// (`FilterPillGlyph`). Nil draws none.
    var systemImage: String?
    /// Machine-facing name, kept on the pill's button.
    let identifier: String
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            FilterPillFace(label: label, isOn: isOn, count: count, systemImage: systemImage)
                // The unlit face is an outline; without a shape of its own
                // only the glyphs would take the tap.
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Self.spokenLabel(label, count: count))
        .accessibilityAddTraits(isOn ? .isSelected : [])
        .accessibilityIdentifier(identifier)
    }

    /// What VoiceOver reads: the label, then the count when there is one,
    /// grouped for the locale the way the drawn count is ("All, 12,345").
    static func spokenLabel(_ label: String, count: Int?) -> String {
        guard let count else { return label }
        return "\(label), \(count.formatted())"
    }
}

/// The glyph each filter pill leads with while it is unlit. A lit pill
/// leads with a checkmark instead (`FilterPillFace`), so its state reads
/// without a tap. One place, so the same filter carries the same glyph on
/// every screen.
enum FilterPillGlyph {
    static let favorites = "star"
    static let unread = "circle.fill"
    static let flagged = "flag"
    static let subscribed = "bookmark"
    /// What a lit pill leads with in place of its glyph.
    static let lit = "checkmark"
    /// The trailing mark of a pill that opens a menu (`FlagFilterPill`).
    static let menu = "chevron.down"
}

/// What a filter pill draws. Unlit, it is an outlined capsule with a
/// grey glyph and label, so it reads as a control and never as a heading
/// over the list below it. Lit, it fills with the accent and leads with a
/// checkmark. `FilterPill` puts it in a button; the Flagged pill of a list
/// bar puts it in a menu (`FlagFilterPill`), with a chevron, and the two
/// must otherwise look alike.
struct FilterPillFace: View {
    let label: String
    let isOn: Bool
    /// The number after the label. Nil draws none.
    var count: Int?
    /// A number to keep room for while `count` is nil: drawn unseen, so the
    /// face already has a number's width when the count arrives.
    var reservedCount: Int?
    /// The glyph before the label while unlit (`FilterPillGlyph`). Nil
    /// draws none unlit; a lit pill always leads with a checkmark.
    var systemImage: String?
    /// A trailing chevron, for a pill that opens a menu.
    var opensMenu = false

    /// The unlit face's grey: the count's emphasis (`FilterPillCountStyle`),
    /// so it stays legible over visionOS glass, where `.secondary` vanishes.
    private var unlitStyle: AnyShapeStyle { FilterPillCountStyle.countEmphasis().shapeStyle }

    var body: some View {
        HStack(spacing: 4) {
            if let leading = isOn ? FilterPillGlyph.lit : systemImage {
                Image(systemName: leading)
                    .imageScale(.small)
                    .fontWeight(isOn ? .bold : .regular)
                    .accessibilityHidden(true)
            }
            Text(label)
                .appFont(.subheadline, weight: isOn ? .semibold : .regular)
            if let shown = count ?? reservedCount {
                Text("\(shown)")
                    .appFont(.caption)
                    .opacity(count == nil ? 0 : (isOn ? 0.7 : 1))
                    .accessibilityHidden(count == nil)
            }
            if opensMenu {
                Image(systemName: FilterPillGlyph.menu)
                    .imageScale(.small)
                    .appFont(.caption2, weight: .semibold)
                    .accessibilityHidden(true)
            }
        }
        .foregroundStyle(isOn ? AnyShapeStyle(ColorTokens.accentForestOnFill) : unlitStyle)
        // Keep the label on one line; `FilterPillStrip` relies on this
        // to tell that a row no longer fits and stack the pills instead.
        .fixedSize(horizontal: true, vertical: false)
        .padding(.leading, 9)
        .padding(.trailing, 11)
        .padding(.vertical, 5)
        .background {
            if isOn {
                Capsule().fill(ColorTokens.accentForestFill)
            } else {
                Capsule().strokeBorder(unlitStyle, lineWidth: 1).opacity(0.5)
            }
        }
    }
}

/// Filter pills in a row that stacks them when the row is too narrow.
/// Without the fallback the labels wrap a character at a time once the bar
/// is squeezed, which is unreadable. Beside a `Spacer` and trailing controls
/// in an `HStack`, the pills stack only when the whole row cannot fit.
struct FilterPillStrip<Pills: View>: View {
    @ViewBuilder let pills: () -> Pills

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 6) { pills() }
            VStack(alignment: .leading, spacing: 4) { pills() }
        }
    }
}
