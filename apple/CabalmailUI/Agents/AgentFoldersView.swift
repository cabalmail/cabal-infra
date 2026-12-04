import SwiftUI
import CabalmailKit

/// The folders one agent can see, ticked from the mailbox's folder list.
/// Pushed from `AgentDetailView`. Each tick saves at once, as the access
/// picker does. An agent always covers at least one folder, and a move
/// (Full access) needs both folders ticked here.
struct AgentFoldersView: View {
    let model: AgentsViewModel
    let agentID: String

    var body: some View {
        Group {
            if let agent = model.agent(withID: agentID), agent.live {
                list(for: agent)
            } else {
                Text("This agent was removed.")
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .navigationTitle("Folders")
        .inlineNavigationTitle()
        .agentsActionErrorAlert(model: model)
        .task {
            if model.mailboxFolders == nil { await model.loadMailboxFolders() }
        }
    }

    private func list(for agent: Agent) -> some View {
        let isBusy = model.busy.contains(agent.agentID)
        return Form {
            Section {
                if model.mailboxFolders == nil, model.mailboxFoldersError == nil {
                    ProgressView()
                }
                if let error = model.mailboxFoldersError {
                    Text(error).foregroundStyle(.secondary)
                    Button("Try again") { Task { await model.loadMailboxFolders() } }
                }
                ForEach(model.folderChoices(for: agent), id: \.self) { folder in
                    row(folder, agent: agent, isBusy: isBusy)
                }
            } footer: {
                FormSectionFooter {
                    Text(Self.footer(for: agent))
                        .sectionFooter()
                }
            }
        }
        .groupedFormStyleOnMac()
    }

    private func row(_ folder: String, agent: Agent, isBusy: Bool) -> some View {
        let ticked = agent.folders.contains(folder)
        let canTick = ticked ? agent.folders.count > 1 : AgentsViewModel.canGrant(folder)
        return Button {
            Task { await model.toggleFolder(folder, for: agent.agentID) }
        } label: {
            HStack {
                Text(Self.displayName(folder))
                    .foregroundStyle(canTick || ticked ? .primary : .secondary)
                Spacer()
                if ticked {
                    Image(systemName: "checkmark")
                        .foregroundStyle(.tint)
                        .accessibilityHidden(true)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(isBusy || !canTick)
        .accessibilityAddTraits(ticked ? .isSelected : [])
        .accessibilityIdentifier("agents.folders.\(folder)")
    }

    /// INBOX reads as the apps name it; a nested folder keeps its path.
    static func displayName(_ folder: String) -> String {
        folder == "INBOX" ? "Inbox" : folder
    }

    static func footer(for agent: Agent) -> String {
        var text = "The agent sees only the ticked folders."
        if agent.access == .readWrite {
            text += " It can move messages between them, so tick Trash only if it may throw mail away."
        }
        return text + " Folder names with other characters than letters, digits, spaces and _-. can't be added yet."
    }
}
