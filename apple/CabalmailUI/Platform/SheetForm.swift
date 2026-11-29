import SwiftUI

/// A small form sheet's body on every platform: a grouped `Form` on iOS and
/// visionOS, and `MacSheetForm`'s hand-built layout on macOS, where a `Form`
/// inside a sheet draws its label column on the sheet's border (#1063,
/// #1484, #1501). A sheet written after the platform-conditionals ratchet
/// uses this instead of an `#if os(macOS)` branch of its own
/// (`docs/apple.md`, "Platform conditionals").
///
/// Its sections are `SheetSection`s: each a captioned group, with an
/// optional footer line under its controls. Controls inside take
/// `.labelsHidden()` where the caption already names them.
struct SheetForm<Content: View>: View {
    @ViewBuilder var content: Content

    var body: some View {
        #if os(macOS)
        MacSheetForm { content }
        #else
        Form { content }
        #endif
    }
}

/// One captioned group in a `SheetForm`: a `MacSheetSection` on macOS, a
/// `Section` with a scaled header and footer elsewhere.
struct SheetSection<Content: View>: View {
    let caption: String
    let footer: String?
    let content: Content

    init(_ caption: String, footer: String? = nil, @ViewBuilder content: () -> Content) {
        self.caption = caption
        self.footer = footer
        self.content = content()
    }

    var body: some View {
        #if os(macOS)
        MacSheetSection(caption: caption) {
            content
            if let footer {
                Text(footer)
                    .appFont(.footnote)
                    .foregroundStyle(.secondary)
                    .sectionFooter()
            }
        }
        #else
        Section {
            content
        } header: {
            FormSectionHeader {
                Text(caption)
            }
        } footer: {
            FormSectionFooter {
                if let footer {
                    Text(footer)
                        .sectionFooter()
                }
            }
        }
        #endif
    }
}
