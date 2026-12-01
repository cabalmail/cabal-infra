package com.cabalmail.android.ui.agents

import androidx.lifecycle.ViewModel
import androidx.lifecycle.ViewModelProvider
import androidx.lifecycle.viewModelScope
import androidx.lifecycle.viewmodel.initializer
import androidx.lifecycle.viewmodel.viewModelFactory
import com.cabalmail.android.AppContainer
import com.cabalmail.android.userMessage
import com.cabalmail.kit.models.Agent
import com.cabalmail.kit.models.AgentAccessLevel
import com.cabalmail.kit.models.AgentAccessSettings
import com.cabalmail.kit.models.AgentKind
import com.cabalmail.kit.models.AgentStatus
import com.cabalmail.kit.models.MintedAgentToken
import kotlinx.coroutines.flow.MutableStateFlow
import kotlinx.coroutines.flow.StateFlow
import kotlinx.coroutines.flow.asStateFlow
import kotlinx.coroutines.flow.update
import kotlinx.coroutines.launch
import kotlin.coroutines.cancellation.CancellationException

/**
 * The slice of the client the Agents screen needs, narrowed so tests can
 * fake eight methods instead of the whole [com.cabalmail.kit.api.ApiClient]
 * (the same shape as the Apple client's `AgentsBackend`).
 */
interface AgentsBackend {
    suspend fun load(): AgentAccessSettings

    suspend fun setEnabled(enabled: Boolean)

    suspend fun rename(
        agentId: String,
        label: String,
    ): Agent

    suspend fun setAccess(
        agentId: String,
        access: AgentAccessLevel,
    ): Agent

    suspend fun setFolders(
        agentId: String,
        folders: List<String>,
    ): Agent

    /** The mailbox's folders an agent could be given, `/`-delimited. */
    suspend fun mailboxFolders(): List<String>

    suspend fun remove(agentId: String)

    suspend fun mintToken(
        label: String,
        access: AgentAccessLevel,
        expiresInDays: Int,
    ): MintedAgentToken
}

/** Production backend: the agent access Lambdas. */
private class LiveAgentsBackend(
    private val container: AppContainer,
) : AgentsBackend {
    override suspend fun load(): AgentAccessSettings = container.requireApi().getAgentAccess()

    override suspend fun setEnabled(enabled: Boolean) = container.requireApi().setAgentAccess(enabled)

    override suspend fun rename(
        agentId: String,
        label: String,
    ): Agent = container.requireApi().updateAgent(agentId, label = label)

    override suspend fun setAccess(
        agentId: String,
        access: AgentAccessLevel,
    ): Agent = container.requireApi().updateAgent(agentId, access = access)

    override suspend fun setFolders(
        agentId: String,
        folders: List<String>,
    ): Agent = container.requireApi().updateAgent(agentId, folders = folders)

    override suspend fun mailboxFolders(): List<String> = container.requireApi().listFolders().folders

    override suspend fun remove(agentId: String) = container.requireApi().revokeAgent(agentId)

    override suspend fun mintToken(
        label: String,
        access: AgentAccessLevel,
        expiresInDays: Int,
    ): MintedAgentToken = container.requireApi().mintAgentToken(label, access, expiresInDays)
}

/** What a failed action was doing, so the screen can word it from `strings.xml`. */
enum class AgentsAction { TURN_ON, TURN_OFF, RENAME, CHANGE_ACCESS, CHANGE_FOLDERS, REMOVE }

data class AgentsActionError(
    val action: AgentsAction,
    /** The agent's name; empty for the switch. */
    val label: String,
    /** The server's sentence, or a fallback, from [userMessage]. */
    val detail: String,
)

/** The connect-a-token screen: its form, then the token it minted, shown once. */
data class ConnectTokenState(
    val submitting: Boolean = false,
    /** Why the server refused, shown beside the form. */
    val error: String? = null,
    /** Set once the token exists; cleared when the screen closes. */
    val minted: MintedAgentToken? = null,
)

data class AgentsUiState(
    val loading: Boolean = true,
    val loadError: String? = null,
    val enabled: Boolean = false,
    val agents: List<Agent> = emptyList(),
    /** The switch's write is on the wire. */
    val settingSwitch: Boolean = false,
    /** Agent ids with an action on the wire; their controls are disabled. */
    val busy: Set<String> = emptySet(),
    val actionError: AgentsActionError? = null,
    val connect: ConnectTokenState = ConnectTokenState(),
    /** The mailbox's folders, for the folder picker; null until loaded. */
    val mailboxFolders: List<String>? = null,
    val mailboxFoldersError: String? = null,
) {
    /** Agents that can reach the mailbox while the switch is on. */
    val live: List<Agent> get() = agents.filter { it.status == AgentStatus.LIVE }

    /** Removed agents and expired tokens, kept for the record. */
    val inactive: List<Agent> get() = agents.filter { it.status != AgentStatus.LIVE }

    fun agent(agentId: String): Agent? = agents.firstOrNull { it.agentId == agentId }

    /** The server refuses a new token past this point. */
    val atTokenLimit: Boolean get() = live.count { it.kind == AgentKind.TOKEN } >= AgentsViewModel.MAX_LIVE_TOKENS

    /**
     * The folder picker's rows: the mailbox's folders, plus any the agent has
     * that the mailbox no longer lists (so they can be taken off), INBOX
     * first, then by name.
     */
    fun folderChoices(agent: Agent): List<String> =
        ((mailboxFolders ?: emptyList()) + agent.folders)
            .distinct()
            .sortedWith(compareBy<String> { it != "INBOX" }.thenBy(String.CASE_INSENSITIVE_ORDER) { it })
}

/**
 * State for the Agents settings screen (`docs/1.x/agent-access-settings-plan.md`):
 * the account's agent access switch, the agents that can reach the mailbox,
 * and the acts on them (connect, rename, change access or folders, remove). The
 * counterpart of the Apple client's `AgentsViewModel`.
 *
 * The server is the authority for every rule here (the label's length, the
 * ten-token limit, which agents can change); the model checks only what lets
 * it disable a button or explain a refusal before the round trip.
 */
class AgentsViewModel(
    private val backend: AgentsBackend,
    /** The MCP endpoint, for the connect steps. */
    val mcpServerUrl: String,
    /** claude.ai's OAuth client ID from `config.json`, when the file has one. */
    val oauthClientId: String?,
) : ViewModel() {
    private val mutableState = MutableStateFlow(AgentsUiState())
    val state: StateFlow<AgentsUiState> = mutableState.asStateFlow()

    init {
        load()
    }

    fun load() {
        mutableState.update { it.copy(loading = true, loadError = null) }
        viewModelScope.launch {
            try {
                val settings = backend.load()
                mutableState.update {
                    it.copy(loading = false, enabled = settings.enabled, agents = settings.agents)
                }
            } catch (exception: CancellationException) {
                throw exception
            } catch (exception: Exception) {
                mutableState.update {
                    it.copy(loading = false, loadError = userMessage(exception, "Couldn't load your agents"))
                }
            }
        }
    }

    /**
     * Turns agent access on or off. The switch moves at once and moves back
     * if the server refuses.
     */
    fun setEnabled(enabled: Boolean) {
        val current = mutableState.value
        if (enabled == current.enabled || current.settingSwitch) return
        mutableState.update { it.copy(enabled = enabled, settingSwitch = true) }
        viewModelScope.launch {
            try {
                backend.setEnabled(enabled)
            } catch (exception: CancellationException) {
                throw exception
            } catch (exception: Exception) {
                mutableState.update {
                    it.copy(
                        enabled = !enabled,
                        actionError =
                            AgentsActionError(
                                action = if (enabled) AgentsAction.TURN_ON else AgentsAction.TURN_OFF,
                                label = "",
                                detail = userMessage(exception, "The server refused"),
                            ),
                    )
                }
            } finally {
                mutableState.update { it.copy(settingSwitch = false) }
            }
        }
    }

    /** Renames a live agent; a name the server would refuse, or the same name, does nothing. */
    fun rename(
        agentId: String,
        text: String,
    ) {
        val label = validLabel(text) ?: return
        val current = mutableState.value.agent(agentId)?.takeIf { it.live } ?: return
        if (label == current.label) return
        perform(current, AgentsAction.RENAME) { replace(backend.rename(agentId, label)) }
    }

    fun setAccess(
        agentId: String,
        access: AgentAccessLevel,
    ) {
        val current = mutableState.value.agent(agentId)?.takeIf { it.live } ?: return
        if (current.access == access) return
        perform(current, AgentsAction.CHANGE_ACCESS) { replace(backend.setAccess(agentId, access)) }
    }

    /** Loads the mailbox's folders for the folder picker. */
    fun loadMailboxFolders() {
        mutableState.update { it.copy(mailboxFoldersError = null) }
        viewModelScope.launch {
            try {
                val folders = backend.mailboxFolders()
                mutableState.update { it.copy(mailboxFolders = folders) }
            } catch (exception: CancellationException) {
                throw exception
            } catch (exception: Exception) {
                mutableState.update {
                    it.copy(mailboxFoldersError = userMessage(exception, "Couldn't load your folders"))
                }
            }
        }
    }

    /**
     * Adds [folder] to the agent's folders, or takes it off. The last folder
     * can't be taken off: an agent always covers at least one.
     */
    fun toggleFolder(
        agentId: String,
        folder: String,
    ) {
        val current = mutableState.value.agent(agentId)?.takeIf { it.live } ?: return
        val folders =
            if (folder in current.folders) {
                if (current.folders.size <= 1) return
                current.folders - folder
            } else {
                if (!canGrant(folder) || current.folders.size >= MAX_FOLDERS) return
                current.folders + folder
            }
        perform(current, AgentsAction.CHANGE_FOLDERS) { replace(backend.setFolders(agentId, folders)) }
    }

    /** Removes an agent. The server keeps the record, so it moves to [AgentsUiState.inactive]. */
    fun remove(agentId: String) {
        val current = mutableState.value.agent(agentId)?.takeIf { it.live } ?: return
        perform(current, AgentsAction.REMOVE) {
            backend.remove(agentId)
            replace(current.copy(revoked = true, live = false))
        }
    }

    fun clearActionError() {
        mutableState.update { it.copy(actionError = null) }
    }

    /**
     * Mints a token for a new agent and lists it. A refusal stays on the
     * connect screen, beside its fields, rather than in a snackbar.
     */
    fun mintToken(
        text: String,
        access: AgentAccessLevel,
        expiresInDays: Int,
    ) {
        val connect = mutableState.value.connect
        if (connect.submitting || connect.minted != null) return
        val label =
            validLabel(text) ?: run {
                updateConnect { it.copy(error = "Give the agent a name of up to $MAX_LABEL_LENGTH characters.") }
                return
            }
        updateConnect { it.copy(submitting = true, error = null) }
        viewModelScope.launch {
            try {
                val minted = backend.mintToken(label, access, expiresInDays)
                mutableState.update { state ->
                    state.copy(
                        agents = listOf(minted.agent) + state.agents.filterNot { it.agentId == minted.agent.agentId },
                        connect = ConnectTokenState(minted = minted),
                    )
                }
            } catch (exception: CancellationException) {
                updateConnect { it.copy(submitting = false) }
                throw exception
            } catch (exception: Exception) {
                updateConnect {
                    it.copy(submitting = false, error = userMessage(exception, "Couldn't create the token"))
                }
            }
        }
    }

    /** The connect screen closed: forget the token, and any refusal, for the next visit. */
    fun finishConnect() {
        if (mutableState.value.connect.submitting) return
        updateConnect { ConnectTokenState() }
    }

    private fun updateConnect(transform: (ConnectTokenState) -> ConnectTokenState) {
        mutableState.update { it.copy(connect = transform(it.connect)) }
    }

    private fun perform(
        agent: Agent,
        action: AgentsAction,
        work: suspend () -> Unit,
    ) {
        mutableState.update { it.copy(busy = it.busy + agent.agentId) }
        viewModelScope.launch {
            try {
                work()
            } catch (exception: CancellationException) {
                throw exception
            } catch (exception: Exception) {
                mutableState.update {
                    it.copy(
                        actionError =
                            AgentsActionError(
                                action = action,
                                label = agent.label,
                                detail = userMessage(exception, "The server refused"),
                            ),
                    )
                }
            } finally {
                mutableState.update { it.copy(busy = it.busy - agent.agentId) }
            }
        }
    }

    private fun replace(agent: Agent) {
        mutableState.update { state ->
            state.copy(agents = state.agents.map { if (it.agentId == agent.agentId) agent else it })
        }
    }

    companion object {
        /** `MAX_LABEL_LEN` in `lambda/api/_shared/agent_grants.py`. */
        const val MAX_LABEL_LENGTH = 64

        /** `MAX_ACTIVE_GRANTS`: live tokens a user may hold at once. */
        const val MAX_LIVE_TOKENS = 10

        /** The token lifetimes the connect screen offers, in days. The server takes 1 to 365. */
        val EXPIRY_CHOICES = listOf(30, 90, 180, 365)

        const val DEFAULT_EXPIRY_DAYS = 90

        /** `MAX_GRANT_FOLDERS`: the most folders one agent may cover. */
        const val MAX_FOLDERS = 50

        private const val MAX_FOLDER_NAME_BYTES = 255

        /** `_FOLDER_NAME_RE` in `lambda/api/_shared/agent_grants.py`. */
        private val FOLDER_NAME = Regex("^[A-Za-z0-9 _\\-./]+$")

        /** True when the server would take [folder] as one of an agent's folders. */
        fun canGrant(folder: String): Boolean =
            folder.isNotEmpty() &&
                folder.toByteArray(Charsets.UTF_8).size <= MAX_FOLDER_NAME_BYTES &&
                FOLDER_NAME.matches(folder) &&
                folder.split('/').none { it.isEmpty() || it == "." || it == ".." }

        /** The trimmed label, or null when the server would refuse it. */
        fun validLabel(text: String): String? {
            val trimmed = text.trim()
            return trimmed.takeIf { label ->
                label.isNotEmpty() &&
                    label.codePointCount(0, label.length) <= MAX_LABEL_LENGTH &&
                    label.none { Character.isISOControl(it) }
            }
        }

        fun factory(container: AppContainer): ViewModelProvider.Factory =
            viewModelFactory {
                initializer {
                    val config = container.configService.config.value
                    AgentsViewModel(
                        backend = LiveAgentsBackend(container),
                        mcpServerUrl = config?.mcpServerUrl.orEmpty(),
                        oauthClientId = config?.mcpClientId?.takeIf { it.isNotEmpty() },
                    )
                }
            }
    }
}
