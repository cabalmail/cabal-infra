package com.cabalmail.android.ui.agents

import android.content.ClipData
import android.content.ClipboardManager
import android.os.PersistableBundle
import android.text.format.DateUtils
import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Arrangement
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.selection.SelectionContainer
import androidx.compose.foundation.verticalScroll
import androidx.compose.material.icons.Icons
import androidx.compose.material.icons.automirrored.filled.ArrowBack
import androidx.compose.material.icons.filled.Refresh
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.HorizontalDivider
import androidx.compose.material3.Icon
import androidx.compose.material3.IconButton
import androidx.compose.material3.ListItem
import androidx.compose.material3.ListItemDefaults
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedButton
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.remember
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.platform.LocalContext
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.font.FontFamily
import androidx.compose.ui.text.style.TextAlign
import androidx.compose.ui.unit.dp
import com.cabalmail.android.R
import com.cabalmail.android.ui.settings.SettingsSectionFooter
import com.cabalmail.android.ui.settings.SettingsSectionHeader
import com.cabalmail.android.ui.settings.ToggleRow
import com.cabalmail.kit.models.Agent
import com.cabalmail.kit.models.AgentAccessLevel
import com.cabalmail.kit.models.AgentKind
import com.cabalmail.kit.models.AgentStatus

/**
 * The Agents settings screen (`docs/1.x/agent-access-settings-plan.md`), the
 * Agents category's detail pane in Settings: the account's agent access
 * switch, every agent that can reach the mailbox through the MCP server, and
 * the ways to connect a new one. The counterpart of the Apple client's
 * `AgentsView`.
 *
 * A live agent's row opens [AgentDetailScreen] (rename, access level,
 * folders, remove). Connecting Claude Code mints a token in [ConnectTokenAgentScreen];
 * connecting claude.ai is a sign-in on claude.ai's side, so its row opens the
 * steps in [ConnectClaudeAiScreen].
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun AgentsScreen(
    state: AgentsUiState,
    onSetEnabled: (Boolean) -> Unit,
    onOpenAgent: (String) -> Unit,
    onConnectToken: () -> Unit,
    onConnectClaudeAi: () -> Unit,
    onReload: () -> Unit,
    onDismissError: () -> Unit,
    /** Null when the settings category list is visible alongside. */
    onBack: (() -> Unit)?,
    modifier: Modifier = Modifier,
) {
    val snackbarHostState = remember { SnackbarHostState() }
    AgentsActionErrorSnackbar(state.actionError, snackbarHostState, onDismissError)
    Scaffold(
        modifier = modifier.fillMaxSize(),
        snackbarHost = { SnackbarHost(snackbarHostState) },
        topBar = {
            TopAppBar(
                title = { Text(stringResource(R.string.agents_title)) },
                navigationIcon = { AgentsBackButton(onBack) },
                actions = {
                    IconButton(onClick = onReload) {
                        Icon(Icons.Default.Refresh, contentDescription = stringResource(R.string.rules_reload))
                    }
                },
            )
        },
    ) { innerPadding ->
        Column(modifier = Modifier.padding(innerPadding).fillMaxSize()) {
            when {
                state.loading -> Loading()
                state.loadError != null -> LoadError(state.loadError, onReload)
                else -> AgentsList(state, onSetEnabled, onOpenAgent, onConnectToken, onConnectClaudeAi)
            }
        }
    }
}

@Composable
private fun AgentsList(
    state: AgentsUiState,
    onSetEnabled: (Boolean) -> Unit,
    onOpenAgent: (String) -> Unit,
    onConnectToken: () -> Unit,
    onConnectClaudeAi: () -> Unit,
) {
    Column(modifier = Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
        ToggleRow(
            title = stringResource(R.string.agents_switch),
            checked = state.enabled,
            onChange = { if (!state.settingSwitch) onSetEnabled(it) },
        )
        SettingsSectionFooter(
            stringResource(if (state.enabled) R.string.agents_switch_footer_on else R.string.agents_switch_footer_off),
        )

        SettingsSectionHeader(stringResource(R.string.agents_title))
        if (state.live.isEmpty()) {
            ListItem(
                headlineContent = {
                    Text(stringResource(R.string.agents_none), color = MaterialTheme.colorScheme.onSurfaceVariant)
                },
            )
        }
        state.live.forEach { agent -> AgentRow(agent, onOpen = { onOpenAgent(agent.agentId) }) }

        SettingsSectionHeader(stringResource(R.string.agents_connect_header))
        ListItem(
            headlineContent = { Text(stringResource(R.string.agents_connect_token)) },
            colors = dimmedWhen(state.atTokenLimit),
            modifier = Modifier.clickable(enabled = !state.atTokenLimit, onClick = onConnectToken),
        )
        ListItem(
            headlineContent = { Text(stringResource(R.string.agents_connect_claude_ai)) },
            modifier = Modifier.clickable(onClick = onConnectClaudeAi),
        )
        SettingsSectionFooter(
            if (state.atTokenLimit) {
                pluralStringResource(
                    R.plurals.agents_connect_footer_limit,
                    AgentsViewModel.MAX_LIVE_TOKENS,
                    AgentsViewModel.MAX_LIVE_TOKENS,
                )
            } else {
                stringResource(R.string.agents_connect_footer)
            },
        )

        if (state.inactive.isNotEmpty()) {
            SettingsSectionHeader(stringResource(R.string.agents_inactive_header))
            state.inactive.forEach { agent -> AgentRow(agent, onOpen = null) }
        }
    }
}

/** One agent's row: its name and a line about how it connected and where it stands. */
@Composable
private fun AgentRow(
    agent: Agent,
    onOpen: (() -> Unit)?,
) {
    ListItem(
        headlineContent = { Text(agent.label) },
        supportingContent = { Text(agentSummary(agent)) },
        modifier = if (onOpen != null) Modifier.clickable(onClick = onOpen) else Modifier,
    )
    HorizontalDivider()
}

/** The row's second line: kind, access, and when it was last used or stopped working. */
@Composable
private fun agentSummary(agent: Agent): String {
    val standing =
        when (agent.status) {
            AgentStatus.LIVE ->
                agent.lastUsedAt?.let { lastUsed ->
                    val relative =
                        DateUtils.getRelativeTimeSpanString(
                            lastUsed.toEpochMilli(),
                            System.currentTimeMillis(),
                            DateUtils.MINUTE_IN_MILLIS,
                        )
                    stringResource(R.string.agents_used, relative.toString())
                } ?: stringResource(R.string.agents_not_used)
            AgentStatus.REMOVED -> stringResource(R.string.agents_removed)
            AgentStatus.EXPIRED -> stringResource(R.string.agents_expired)
        }
    return listOf(kindText(agent.kind), accessText(agent.access), standing).joinToString(" · ")
}

@Composable
internal fun kindText(kind: AgentKind): String =
    stringResource(
        when (kind) {
            AgentKind.TOKEN -> R.string.agents_kind_token
            AgentKind.OAUTH -> R.string.agents_kind_oauth
        },
    )

@Composable
internal fun accessText(access: AgentAccessLevel): String =
    when (access) {
        AgentAccessLevel.ReadOnly -> stringResource(R.string.agents_access_read_only)
        AgentAccessLevel.ReadFlag -> stringResource(R.string.agents_access_read_flag)
        AgentAccessLevel.ReadWrite -> stringResource(R.string.agents_access_read_write)
        is AgentAccessLevel.Other ->
            access.wireValue.split('_').joinToString(" ") { word -> word.replaceFirstChar { it.uppercase() } }
    }

/** What the level lets an agent do, for the access pickers' footers. */
@Composable
internal fun accessDetail(access: AgentAccessLevel): String =
    stringResource(
        when (access) {
            AgentAccessLevel.ReadOnly -> R.string.agents_access_read_only_detail
            AgentAccessLevel.ReadFlag -> R.string.agents_access_read_flag_detail
            AgentAccessLevel.ReadWrite -> R.string.agents_access_read_write_detail
            is AgentAccessLevel.Other -> R.string.agents_access_other_detail
        },
    )

@Composable
private fun dimmedWhen(disabled: Boolean) =
    ListItemDefaults.colors(
        headlineColor =
            if (disabled) {
                MaterialTheme.colorScheme.onSurface.copy(alpha = 0.38f)
            } else {
                MaterialTheme.colorScheme.onSurface
            },
    )

/** Shows a failed action once, worded from `strings.xml`, then clears it. */
@Composable
internal fun AgentsActionErrorSnackbar(
    error: AgentsActionError?,
    host: SnackbarHostState,
    onShown: () -> Unit,
) {
    val text =
        error?.let {
            when (it.action) {
                AgentsAction.TURN_ON -> stringResource(R.string.agents_error_turn_on, it.detail)
                AgentsAction.TURN_OFF -> stringResource(R.string.agents_error_turn_off, it.detail)
                AgentsAction.RENAME -> stringResource(R.string.agents_error_rename, it.label, it.detail)
                AgentsAction.CHANGE_ACCESS -> stringResource(R.string.agents_error_access, it.label, it.detail)
                AgentsAction.CHANGE_FOLDERS -> stringResource(R.string.agents_error_folders, it.label, it.detail)
                AgentsAction.REMOVE -> stringResource(R.string.agents_error_remove, it.label, it.detail)
            }
        }
    LaunchedEffect(text) {
        val message = text ?: return@LaunchedEffect
        host.showSnackbar(message)
        onShown()
    }
}

@Composable
internal fun AgentsBackButton(onBack: (() -> Unit)?) {
    if (onBack != null) {
        IconButton(onClick = onBack) {
            Icon(Icons.AutoMirrored.Filled.ArrowBack, contentDescription = stringResource(R.string.back))
        }
    }
}

/**
 * A value the user copies somewhere else: selectable, in a fixed-width face,
 * with a Copy button that confirms itself. The title is left off where a
 * section header already names the value. A [sensitive] value is marked so
 * the system's clipboard preview hides it.
 */
@Composable
internal fun CopyableValue(
    value: String,
    title: String? = null,
    sensitive: Boolean = false,
) {
    val context = LocalContext.current
    var copied by remember(value) { mutableStateOf(false) }
    Column(
        modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp, vertical = 8.dp),
        verticalArrangement = Arrangement.spacedBy(4.dp),
    ) {
        if (title != null) {
            Text(
                title,
                style = MaterialTheme.typography.labelMedium,
                color = MaterialTheme.colorScheme.onSurfaceVariant,
            )
        }
        SelectionContainer {
            Text(value, style = MaterialTheme.typography.bodyMedium, fontFamily = FontFamily.Monospace)
        }
        TextButton(
            onClick = {
                val clip = ClipData.newPlainText(title ?: CLIP_LABEL, value)
                if (sensitive) {
                    // `ClipDescription.EXTRA_IS_SENSITIVE` by its value: the
                    // constant is API 33, and older releases ignore the extra.
                    clip.description.extras = PersistableBundle().apply { putBoolean(IS_SENSITIVE, true) }
                }
                context.getSystemService(ClipboardManager::class.java)?.setPrimaryClip(clip)
                copied = true
            },
        ) {
            Text(stringResource(if (copied) R.string.agents_copied else R.string.agents_copy))
        }
    }
}

private const val IS_SENSITIVE = "android.content.extra.IS_SENSITIVE"

// The clip's label, never the value itself: a token mustn't show in its description.
private const val CLIP_LABEL = "Cabalmail"

@Composable
private fun Loading() {
    Column(
        modifier = Modifier.fillMaxSize(),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center,
    ) {
        CircularProgressIndicator()
        Text(
            stringResource(R.string.agents_loading),
            style = MaterialTheme.typography.bodyMedium,
            modifier = Modifier.padding(top = 12.dp),
        )
    }
}

@Composable
private fun LoadError(
    message: String,
    onReload: () -> Unit,
) {
    Column(
        modifier = Modifier.fillMaxSize().padding(24.dp),
        horizontalAlignment = Alignment.CenterHorizontally,
        verticalArrangement = Arrangement.Center,
    ) {
        Text(message, color = MaterialTheme.colorScheme.error, textAlign = TextAlign.Center)
        OutlinedButton(onClick = onReload, modifier = Modifier.padding(top = 12.dp)) {
            Text(stringResource(R.string.retry))
        }
    }
}
