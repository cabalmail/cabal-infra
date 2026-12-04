import SwiftUI
import CabalmailKit

/// The steps for adding Cabalmail to claude.ai as a custom connector
/// (`docs/agent-access.md`, "Connect claude.ai"). There is no token: claude.ai
/// signs in with the user's Cabalmail login, and the agent appears in the
/// list after its first request, when the server records it.
struct ConnectClaudeAIView: View {
    let model: AgentsViewModel

    var body: some View {
        Form {
            Section {
                Text("In claude.ai, open Settings, then Connectors, and choose Add custom connector.")
                LabeledContent("Name", value: "Cabalmail")
                CopyableValueRow(
                    title: "Remote MCP server URL",
                    value: model.mcpServerURL.absoluteString,
                    identifier: "agents.claudeai.url"
                )
            } header: {
                FormSectionHeader { Text("1. Add the connector") }
            }
            Section {
                if let clientID = model.oauthClientID {
                    CopyableValueRow(title: "OAuth Client ID", value: clientID, identifier: "agents.claudeai.clientID")
                } else {
                    Text("This server doesn't publish its OAuth Client ID yet. Ask its operator for it.")
                        .foregroundStyle(.secondary)
                }
            } header: {
                FormSectionHeader { Text("2. Under Advanced settings") }
            } footer: {
                FormSectionFooter {
                    Text("Leave OAuth Client Secret empty.")
                        .sectionFooter()
                }
            }
            Section {
                Text("Choose Connect, and sign in with your Cabalmail username, password and code.")
            } header: {
                FormSectionHeader { Text("3. Sign in") }
            } footer: {
                FormSectionFooter {
                    Text(Self.footer(enabled: model.enabled))
                        .sectionFooter()
                }
            }
        }
        .groupedFormStyleOnMac()
        .navigationTitle("Connect claude.ai")
        .inlineNavigationTitle()
    }

    static func footer(enabled: Bool) -> String {
        let listing = "claude.ai shows up under Agents after its first request, with read and flag access. "
            + "The connector works in the Claude desktop and mobile apps too."
        return enabled ? listing : listing + " Turn on Allow agents first, or it can't read your mail."
    }
}

/// The text the connect screens hand the user to paste.
enum ConnectInstructions {
    /// Registers the server with Claude Code (`docs/agent-access.md`,
    /// "Connect Claude Code").
    static func claudeCodeCommand(url: URL, token: String) -> String {
        "claude mcp add --transport http cabalmail \(url.absoluteString) "
            + "--header \"Authorization: Bearer \(token)\""
    }
}

/// A value the user copies somewhere else: selectable, with a Copy button
/// that confirms itself. The title is left off where a section caption
/// already names the value.
struct CopyableValueRow: View {
    var title: String?
    let value: String
    let identifier: String
    @State private var copied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            if let title {
                Text(title)
                    .appFont(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(value)
                .appFont(.body, monospaced: true)
                .textSelection(.enabled)
                .accessibilityIdentifier(identifier)
            Button {
                copyToPasteboard(value)
                copied = true
            } label: {
                Label(copied ? "Copied" : "Copy", systemImage: copied ? "checkmark" : "doc.on.doc")
            }
            .buttonStyle(.borderless)
        }
    }
}
