import SwiftUI
import CabalmailKit

/// The Agents settings screen (`docs/1.x/agent-access-settings-plan.md`):
/// the account's agent access switch, every agent that can reach the
/// mailbox through the MCP server, and the ways to connect a new one.
///
/// Each live agent's row pushes `AgentDetailView` (rename, access level,
/// folders, remove), in the Settings detail column's `NavigationStack`. Connecting
/// Claude Code mints a token in `ConnectTokenAgentSheet`; connecting
/// claude.ai is a sign-in on claude.ai's side, so its row pushes the steps.
struct AgentsView: View {
    @Environment(AppState.self) private var appState
    @State private var model: AgentsViewModel?

    var body: some View {
        Group {
            if let model {
                AgentsListView(model: model)
            } else {
                ProgressView("Loading agents…")
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle("Agents")
        .inlineNavigationTitle()
        .task {
            // Gate the load on the model's attempt flag, not on the model,
            // as `UsersView` does: a pushed destination is rebuilt
            // mid-transition on iPhone (#1328).
            let target: AgentsViewModel
            if let model {
                target = model
            } else {
                guard let client = appState.client else { return }
                target = AgentsViewModel(
                    backend: LiveAgentsBackend(client: client),
                    mcpServerURL: client.mcpServerURL,
                    oauthClientID: client.configuration.mcpClientId
                )
                model = target
            }
            guard !target.hasAttemptedLoad else { return }
            await target.load()
        }
    }
}

private struct AgentsListView: View {
    @Bindable var model: AgentsViewModel
    @State private var connectingToken = false

    var body: some View {
        AsyncContentView(
            isLoading: model.isLoading,
            loadingLabel: "Loading agents…",
            errorMessage: model.loadError,
            retry: { Task { await model.load() } },
            content: { agentsForm }
        )
        .refreshable { await model.load() }
        .agentsActionErrorAlert(model: model)
        .sheet(isPresented: $connectingToken) {
            ConnectTokenAgentSheet(model: model).windowShapedSheet()
        }
    }

    private var agentsForm: some View {
        Form {
            switchSection
            agentsSection
            connectSection
            if !model.inactive.isEmpty {
                inactiveSection
            }
        }
        .groupedFormStyleOnMac()
    }

    private var switchSection: some View {
        Section {
            Toggle("Allow agents", isOn: Binding(
                get: { model.enabled },
                set: { newValue in Task { await model.setEnabled(newValue) } }
            ))
            .disabled(model.isSettingSwitch)
            .accessibilityIdentifier("agents.switch")
        } footer: {
            FormSectionFooter {
                Text(Self.switchFooter(enabled: model.enabled))
                    .sectionFooter()
            }
        }
    }

    private var agentsSection: some View {
        Section {
            if model.live.isEmpty {
                Text("No agents are connected.")
                    .foregroundStyle(.secondary)
            }
            ForEach(model.live) { agent in
                NavigationLink {
                    AgentDetailView(model: model, agentID: agent.agentID)
                } label: {
                    AgentRow(agent: agent)
                }
            }
        } header: {
            FormSectionHeader {
                Text("Agents")
            }
        }
    }

    private var connectSection: some View {
        Section {
            Button {
                connectingToken = true
            } label: {
                Label("Connect Claude Code or another agent…", systemImage: "key")
            }
            .disabled(model.atTokenLimit)
            .accessibilityIdentifier("agents.connectToken")
            NavigationLink {
                ConnectClaudeAIView(model: model)
            } label: {
                Label("Connect claude.ai", systemImage: "link")
            }
            .accessibilityIdentifier("agents.connectClaudeAI")
        } header: {
            FormSectionHeader {
                Text("Connect an agent")
            }
        } footer: {
            FormSectionFooter {
                Text(Self.connectFooter(atTokenLimit: model.atTokenLimit))
                    .sectionFooter()
            }
        }
    }

    static func switchFooter(enabled: Bool) -> String {
        if enabled {
            return "Agents you connect can read the folders you give them. Turning this off pauses every agent; "
                + "turning it back on restores them as they were."
        }
        return "No agent can read your mail while this is off. Agents you've connected are kept, "
            + "and work again when you turn it on."
    }

    static func connectFooter(atTokenLimit: Bool) -> String {
        if atTokenLimit {
            return "You have \(AgentsViewModel.maxLiveTokens) tokens, the most you can hold at once. "
                + "Remove one to connect another."
        }
        return "An agent sees only your Inbox until you add folders on its page. It can't send or delete mail."
    }

    private var inactiveSection: some View {
        Section {
            ForEach(model.inactive) { agent in
                AgentRow(agent: agent)
            }
        } header: {
            FormSectionHeader {
                Text("Removed and expired")
            }
        }
    }
}

/// One agent's row: its name and a line about how it connected and where it
/// stands.
struct AgentRow: View {
    let agent: Agent

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(agent.label)
            Text(Self.summary(of: agent))
                .appFont(.caption)
                .foregroundStyle(.secondary)
        }
        .accessibilityElement(children: .combine)
    }

    /// The row's second line: kind, access, and when it was last used or
    /// stopped working.
    static func summary(of agent: Agent) -> String {
        var parts = [AgentText.kind(agent.kind), AgentText.access(agent.access)]
        switch agent.status {
        case .live:
            if let lastUsed = agent.lastUsedAt {
                parts.append("Used \(lastUsed.formatted(.relative(presentation: .named, unitsStyle: .wide)))")
            } else {
                parts.append("Not used yet")
            }
        case .removed:
            parts.append("Removed")
        case .expired:
            parts.append("Expired")
        }
        return parts.joined(separator: " · ")
    }
}

/// The words the Agents screens use for an agent's kind and access level.
enum AgentText {
    static func kind(_ kind: Agent.Kind) -> String {
        switch kind {
        case .token: "Token"
        case .oauth: "Signed in"
        }
    }

    static func access(_ access: AgentAccessLevel) -> String {
        switch access {
        case .readOnly: "Read only"
        case .readFlag: "Read and flag"
        case .readWrite: "Full access"
        case .other(let value): value.replacingOccurrences(of: "_", with: " ").capitalized
        }
    }

    /// What the level lets an agent do, for the access picker's footer.
    static func accessDetail(_ access: AgentAccessLevel) -> String {
        switch access {
        case .readOnly: "It can list and read the messages in its folders, and their attachments."
        case .readFlag: "It can read its folders, and add your own custom flags to messages."
        case .readWrite:
            "It can read its folders, add your own custom flags, mark messages read or unread, "
                + "and move messages between its folders. It can't delete or send mail."
        case .other: "This level isn't one this app knows."
        }
    }
}

extension View {
    /// The alert for a failed Agents action, shared by the list and the
    /// detail page.
    func agentsActionErrorAlert(model: AgentsViewModel) -> some View {
        alert(
            model.actionError?.title ?? "",
            isPresented: Binding(
                get: { model.actionError != nil },
                set: { if !$0 { model.actionError = nil } }
            ),
            presenting: model.actionError
        ) { _ in
            Button("OK") {}
        } message: { error in
            Text(error.message)
        }
    }
}
