import SwiftUI
import CabalmailKit

/// Connects Claude Code or another MCP client that takes a static header:
/// mints a token (`/new_agent_grant`), then shows it once with the command
/// that registers the server. The server keeps only the token's hash, so
/// this sheet is the one chance to copy it, and it can't be swiped away
/// while the token shows.
struct ConnectTokenAgentSheet: View {
    let model: AgentsViewModel
    @Environment(\.dismiss) private var dismiss
    @State private var name = "Claude Code"
    @State private var access: AgentAccessLevel = .readOnly
    @State private var expiryDays = AgentsViewModel.defaultExpiryDays
    @State private var isSubmitting = false
    @State private var errorMessage: String?
    @State private var minted: MintedAgentToken?

    var body: some View {
        NavigationStack {
            Group {
                if let minted {
                    MintedTokenView(minted: minted, fallbackURL: model.mcpServerURL)
                } else {
                    connectForm
                }
            }
            .navigationTitle(minted == nil ? "Connect an Agent" : "Token Created")
            .inlineNavigationTitle()
            .toolbar { toolbar }
        }
        .interactiveDismissDisabled(minted != nil || isSubmitting)
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        if minted == nil {
            ToolbarItem(placement: .cancellationAction) {
                Button("Cancel") { dismiss() }
            }
            ToolbarItem(placement: .confirmationAction) {
                Button {
                    Task { await submit() }
                } label: {
                    if isSubmitting { ProgressView() } else { Text("Create") }
                }
                .disabled(isSubmitting || AgentsViewModel.validLabel(name) == nil)
                .accessibilityIdentifier("agents.connect.create")
            }
        } else {
            ToolbarItem(placement: .confirmationAction) {
                Button("Done") { dismiss() }
                    .accessibilityIdentifier("agents.connect.done")
            }
        }
    }

    private var connectForm: some View {
        SheetForm {
            SheetSection("Name") {
                // The example is the field's prompt, not its title, so a
                // macOS form can't promote it to a label (#1063).
                TextField("Name", text: $name, prompt: Text("e.g. Claude Code on my laptop"))
                    .labelsHidden()
                    .autocorrectionDisabled()
                    .textEntry(.sentences)
                    .onSubmit { Task { await submit() } }
                    .accessibilityIdentifier("agents.connect.name")
            }
            SheetSection("Access", footer: AgentText.accessDetail(access)) {
                Picker("Access", selection: $access) {
                    ForEach(AgentAccessLevel.settable, id: \.self) { level in
                        Text(AgentText.access(level)).tag(level)
                    }
                }
                .labelsHidden()
            }
            SheetSection("Expires after") {
                Picker("Expires after", selection: $expiryDays) {
                    ForEach(AgentsViewModel.expiryChoices, id: \.self) { days in
                        Text(Self.expiryText(days)).tag(days)
                    }
                }
                .labelsHidden()
            }
            if let errorMessage {
                Label(errorMessage, systemImage: "exclamationmark.triangle")
                    .appFont(.footnote)
                    .foregroundStyle(ColorTokens.dangerFg)
            }
        }
    }

    private func submit() async {
        guard !isSubmitting, AgentsViewModel.validLabel(name) != nil else { return }
        isSubmitting = true
        errorMessage = nil
        defer { isSubmitting = false }
        do {
            minted = try await model.mintToken(label: name, access: access, expiresInDays: expiryDays)
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    static func expiryText(_ days: Int) -> String {
        switch days {
        case 365: "1 year"
        case 180: "6 months"
        default: "\(days) days"
        }
    }
}

/// The token, shown once, with what to paste where.
private struct MintedTokenView: View {
    let minted: MintedAgentToken
    let fallbackURL: URL

    private var serverURL: URL { minted.mcpURL ?? fallbackURL }

    var body: some View {
        SheetForm {
            SheetSection("Token", footer: "Copy it now: this is the only time it's shown. Anyone with it can "
                + "read your Inbox until you remove the agent or it expires.") {
                CopyableValueRow(value: minted.token, identifier: "agents.connect.token")
            }
            SheetSection("Claude Code", footer: "Run this in a terminal to add the server to Claude Code.") {
                CopyableValueRow(
                    value: ConnectInstructions.claudeCodeCommand(url: serverURL, token: minted.token),
                    identifier: "agents.connect.command"
                )
            }
            SheetSection("Other agents", footer: "Any MCP client that takes a header works: send "
                + "\u{201C}Authorization: Bearer\u{201D} and the token to this URL.") {
                CopyableValueRow(value: serverURL.absoluteString, identifier: "agents.connect.url")
            }
        }
    }
}
