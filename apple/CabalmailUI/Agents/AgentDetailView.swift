import SwiftUI
import CabalmailKit

/// One live agent, as its owner manages it: what it is and when it was last
/// used, its name, its access level, its folders, and removing it. Pushed
/// from `AgentsView`.
///
/// An OAuth agent's level can only narrow what its sign-in allows
/// (`lambda/api/update_agent/function.py`), so the footer says so, and says
/// how to reconnect when the agent is set above what its last sign-in
/// allowed (`Agent.maxAccess`).
struct AgentDetailView: View {
    let model: AgentsViewModel
    let agentID: String
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var confirmingRemove = false

    var body: some View {
        Group {
            if let agent = model.agent(withID: agentID), agent.live {
                form(for: agent)
            } else {
                Text("This agent was removed.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle(model.agent(withID: agentID)?.label ?? "Agent")
        .inlineNavigationTitle()
        .agentsActionErrorAlert(model: model)
        .onAppear { name = model.agent(withID: agentID)?.label ?? "" }
        .confirmationPrompt(
            "Remove \(model.agent(withID: agentID)?.label ?? "this agent")?",
            isPresented: $confirmingRemove,
            titleVisibility: .visible
        ) {
            Button("Remove", role: .destructive) {
                Task {
                    if await model.remove(agentID) { dismiss() }
                }
            }
            Button("Cancel", role: ConfirmationDialogPolicy.backOutRole) {}
        } message: {
            Text(Self.removeMessage(for: model.agent(withID: agentID)?.kind ?? .token))
        }
    }

    private func form(for agent: Agent) -> some View {
        let isBusy = model.busy.contains(agent.agentID)
        return Form {
            detailsSection(agent)
            nameSection(agent, isBusy: isBusy)
            accessSection(agent, isBusy: isBusy)
            foldersSection(agent, isBusy: isBusy)
            Section {
                Button("Remove agent…", role: .destructive) {
                    confirmingRemove = true
                }
                .disabled(isBusy)
                .accessibilityIdentifier("agents.detail.remove")
            }
        }
        .groupedFormStyleOnMac()
    }

    private func detailsSection(_ agent: Agent) -> some View {
        Section {
            LabeledContent("Connected with", value: agent.kind == .token ? "A token" : "A sign-in")
            if let connected = agent.connectedAt {
                LabeledContent(agent.kind == .token ? "Created" : "Signed in") {
                    Text(connected, format: .dateTime.year().month().day())
                }
            }
            LabeledContent("Last used") {
                if let lastUsed = agent.lastUsedAt {
                    Text(lastUsed, format: .dateTime.year().month().day().hour().minute())
                } else {
                    Text("Not yet")
                }
            }
            if let expires = agent.expiresAt {
                LabeledContent("Expires") {
                    Text(expires, format: .dateTime.year().month().day())
                }
            }
        }
    }

    private func foldersSection(_ agent: Agent, isBusy: Bool) -> some View {
        Section {
            NavigationLink {
                AgentFoldersView(model: model, agentID: agent.agentID)
            } label: {
                LabeledContent("Folders", value: Self.foldersSummary(agent.folders))
            }
            .disabled(isBusy)
            .accessibilityIdentifier("agents.detail.folders")
        } footer: {
            FormSectionFooter {
                Text("The agent sees only these folders. A move needs both folders here.")
                    .sectionFooter()
            }
        }
    }

    private func nameSection(_ agent: Agent, isBusy: Bool) -> some View {
        let valid = AgentsViewModel.validLabel(name)
        return Section {
            TextField("Name", text: $name)
                .labelsHidden()
                .autocorrectionDisabled()
                .textEntry(.sentences)
                .onSubmit { save(agent) }
                .accessibilityIdentifier("agents.detail.name")
            Button("Save name") { save(agent) }
                .disabled(isBusy || valid == nil || valid == agent.label)
        } header: {
            FormSectionHeader {
                Text("Name")
            }
        } footer: {
            FormSectionFooter {
                Text("Up to \(AgentsViewModel.maxLabelLength) characters, for you to tell your agents apart.")
                    .sectionFooter()
            }
        }
    }

    private func accessSection(_ agent: Agent, isBusy: Bool) -> some View {
        Section {
            Picker("Access", selection: Binding(
                get: { agent.access },
                set: { level in Task { await model.setAccess(agent.agentID, to: level) } }
            )) {
                ForEach(Self.accessChoices(for: agent), id: \.self) { level in
                    Text(AgentText.access(level)).tag(level)
                }
            }
            .disabled(isBusy)
            .accessibilityIdentifier("agents.detail.access")
        } header: {
            FormSectionHeader {
                Text("Access")
            }
        } footer: {
            FormSectionFooter {
                Text(Self.accessFooter(for: agent))
                    .sectionFooter()
            }
        }
    }

    private func save(_ agent: Agent) {
        guard AgentsViewModel.validLabel(name) != nil else { return }
        Task {
            if await model.rename(agent.agentID, to: name) {
                name = model.agent(withID: agent.agentID)?.label ?? name
            }
        }
    }

    /// The picker's choices: the settable levels, plus the agent's own when
    /// it is one this app doesn't know, so the picker still shows it.
    static func accessChoices(for agent: Agent) -> [AgentAccessLevel] {
        AgentAccessLevel.settable.contains(agent.access)
            ? AgentAccessLevel.settable
            : AgentAccessLevel.settable + [agent.access]
    }

    static func accessFooter(for agent: Agent) -> String {
        let detail = AgentText.accessDetail(agent.access)
        guard agent.kind == .oauth else { return detail }
        if agent.accessExceedsSignIn, let allowed = agent.maxAccess {
            return detail + " It signed in before this level was offered, so for now it has "
                + "\(AgentText.access(allowed).lowercased()) access. To use this level, remove the "
                + "connector in claude.ai and connect it again."
        }
        return detail + " A signed-in agent never gets more than its sign-in allowed."
    }

    /// The folders row's value: up to two names, then a count.
    static func foldersSummary(_ folders: [String]) -> String {
        let shown = folders.prefix(2).map(AgentFoldersView.displayName)
        let rest = folders.count - shown.count
        return rest > 0 ? shown.joined(separator: ", ") + " and \(rest) more" : shown.joined(separator: ", ")
    }

    static func removeMessage(for kind: Agent.Kind) -> String {
        switch kind {
        case .token:
            "Its token stops working at once. To connect it again, make a new token."
        case .oauth:
            "It stops working at once, and claude.ai asks you to sign in again. "
                + "Signing in again connects it again."
        }
    }
}
