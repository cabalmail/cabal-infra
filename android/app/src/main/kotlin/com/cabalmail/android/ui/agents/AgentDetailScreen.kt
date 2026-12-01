package com.cabalmail.android.ui.agents

import androidx.compose.foundation.clickable
import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ListItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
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
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.pluralStringResource
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.text.input.ImeAction
import androidx.compose.ui.text.input.KeyboardCapitalization
import androidx.compose.ui.unit.dp
import com.cabalmail.android.R
import com.cabalmail.android.ui.settings.EnumRow
import com.cabalmail.android.ui.settings.SettingsSectionFooter
import com.cabalmail.android.ui.settings.SettingsSectionHeader
import com.cabalmail.kit.models.Agent
import com.cabalmail.kit.models.AgentAccessLevel
import com.cabalmail.kit.models.AgentKind
import java.time.Instant
import java.time.ZoneId
import java.time.format.DateTimeFormatter
import java.time.format.FormatStyle

/**
 * One live agent, as its owner manages it: what it is and when it was last
 * used, its name, its access level, its folders, and removing it. Opened
 * from [AgentsScreen]; shares its view model. The counterpart of the Apple
 * client's `AgentDetailView`.
 *
 * An OAuth agent's level can only narrow what its sign-in allows
 * (`lambda/api/update_agent/function.py`), so the footer says so, and says
 * how to reconnect when the agent is set above what its last sign-in
 * allowed ([Agent.maxAccess]).
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun AgentDetailScreen(
    state: AgentsUiState,
    agentId: String,
    onRename: (String, String) -> Unit,
    onSetAccess: (String, AgentAccessLevel) -> Unit,
    onOpenFolders: (String) -> Unit,
    onRemove: (String) -> Unit,
    onDismissError: () -> Unit,
    onBack: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val snackbarHostState = remember { SnackbarHostState() }
    AgentsActionErrorSnackbar(state.actionError, snackbarHostState, onDismissError)
    var confirmingRemove by rememberSaveable { mutableStateOf(false) }
    val agent = state.agent(agentId)?.takeIf { it.live }
    // Removed (here or elsewhere) once the list has loaded: nothing left to manage.
    LaunchedEffect(agent == null, state.loading) {
        if (agent == null && !state.loading) onBack()
    }

    Scaffold(
        modifier = modifier.fillMaxSize(),
        snackbarHost = { SnackbarHost(snackbarHostState) },
        topBar = {
            TopAppBar(
                title = { Text(agent?.label ?: stringResource(R.string.agents_title)) },
                navigationIcon = { AgentsBackButton(onBack) },
            )
        },
    ) { innerPadding ->
        Box(modifier = Modifier.padding(innerPadding).fillMaxSize()) {
            if (agent != null) {
                AgentDetail(
                    agent = agent,
                    busy = agent.agentId in state.busy,
                    onRename = onRename,
                    onSetAccess = onSetAccess,
                    onOpenFolders = { onOpenFolders(agent.agentId) },
                    onRequestRemove = { confirmingRemove = true },
                )
            } else if (!state.loading) {
                Text(stringResource(R.string.agents_gone), modifier = Modifier.align(Alignment.Center))
            }
        }
    }

    if (confirmingRemove && agent != null) {
        AlertDialog(
            onDismissRequest = { confirmingRemove = false },
            title = { Text(stringResource(R.string.agents_remove_confirm_title, agent.label)) },
            text = {
                Text(
                    stringResource(
                        when (agent.kind) {
                            AgentKind.TOKEN -> R.string.agents_remove_token_body
                            AgentKind.OAUTH -> R.string.agents_remove_oauth_body
                        },
                    ),
                )
            },
            confirmButton = {
                TextButton(
                    onClick = {
                        confirmingRemove = false
                        onRemove(agent.agentId)
                    },
                ) {
                    Text(stringResource(R.string.agents_remove_confirm), color = MaterialTheme.colorScheme.error)
                }
            },
            dismissButton = {
                TextButton(onClick = { confirmingRemove = false }) { Text(stringResource(R.string.cancel)) }
            },
        )
    }
}

@Composable
private fun AgentDetail(
    agent: Agent,
    busy: Boolean,
    onRename: (String, String) -> Unit,
    onSetAccess: (String, AgentAccessLevel) -> Unit,
    onOpenFolders: () -> Unit,
    onRequestRemove: () -> Unit,
) {
    var name by rememberSaveable(agent.agentId) { mutableStateOf(agent.label) }
    val valid = AgentsViewModel.validLabel(name)
    val canSave = !busy && valid != null && valid != agent.label
    Column(modifier = Modifier.fillMaxSize().verticalScroll(rememberScrollState())) {
        Fact(
            stringResource(R.string.agents_connected_with),
            stringResource(
                if (agent.kind == AgentKind.TOKEN) {
                    R.string.agents_connected_with_token
                } else {
                    R.string.agents_connected_with_oauth
                },
            ),
        )
        agent.connectedAt?.let { connected ->
            val label = if (agent.kind == AgentKind.TOKEN) R.string.agents_created else R.string.agents_signed_in
            Fact(stringResource(label), formatDate(connected, FormatStyle.MEDIUM))
        }
        Fact(
            stringResource(R.string.agents_last_used),
            agent.lastUsedAt?.let { formatDateTime(it) } ?: stringResource(R.string.agents_not_yet),
        )
        agent.expiresAt?.let { Fact(stringResource(R.string.agents_expires), formatDate(it, FormatStyle.MEDIUM)) }

        SettingsSectionHeader(stringResource(R.string.agents_name))
        OutlinedTextField(
            value = name,
            onValueChange = { name = it },
            singleLine = true,
            keyboardOptions =
                KeyboardOptions(capitalization = KeyboardCapitalization.Sentences, imeAction = ImeAction.Done),
            keyboardActions = KeyboardActions(onDone = { if (canSave) onRename(agent.agentId, name) }),
            modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp),
        )
        TextButton(
            onClick = { onRename(agent.agentId, name) },
            enabled = canSave,
            modifier = Modifier.padding(horizontal = 8.dp),
        ) {
            Text(stringResource(R.string.agents_save_name))
        }
        SettingsSectionFooter(
            pluralStringResource(
                R.plurals.agents_name_footer,
                AgentsViewModel.MAX_LABEL_LENGTH,
                AgentsViewModel.MAX_LABEL_LENGTH,
            ),
        )

        SettingsSectionHeader(stringResource(R.string.agents_access))
        EnumRow(
            title = stringResource(R.string.agents_access),
            value = agent.access,
            options = accessChoices(agent),
            label = { accessText(it) },
            onSelect = { onSetAccess(agent.agentId, it) },
            enabled = !busy,
        )
        val detail = accessDetail(agent.access)
        val allowed = agent.maxAccess
        SettingsSectionFooter(
            when {
                agent.kind != AgentKind.OAUTH -> detail
                agent.accessExceedsSignIn && allowed != null ->
                    detail + " " +
                        stringResource(R.string.agents_access_reconnect_note, accessText(allowed).lowercase())
                else -> detail + " " + stringResource(R.string.agents_access_oauth_note)
            },
        )

        SettingsSectionHeader(stringResource(R.string.agents_folders))
        ListItem(
            headlineContent = { Text(foldersSummary(agent.folders)) },
            supportingContent = { Text(stringResource(R.string.agents_folders)) },
            modifier = Modifier.clickable(enabled = !busy, onClick = onOpenFolders),
        )
        SettingsSectionFooter(stringResource(R.string.agents_folders_footer))

        TextButton(
            onClick = onRequestRemove,
            enabled = !busy,
            modifier = Modifier.padding(horizontal = 8.dp, vertical = 8.dp),
        ) {
            Text(
                stringResource(R.string.agents_remove),
                color = if (busy) MaterialTheme.colorScheme.onSurfaceVariant else MaterialTheme.colorScheme.error,
            )
        }
    }
}

/**
 * The picker's choices: the settable levels, plus the agent's own when it is
 * one this app doesn't know, so the picker still shows it.
 */
internal fun accessChoices(agent: Agent): List<AgentAccessLevel> =
    if (agent.access in AgentAccessLevel.settable) {
        AgentAccessLevel.settable
    } else {
        AgentAccessLevel.settable + agent.access
    }

/** The folders row's value: up to two names, then a count. */
@Composable
private fun foldersSummary(folders: List<String>): String {
    val shown = folders.take(2).map { folderName(it) }.joinToString(", ")
    val rest = folders.size - 2
    return if (rest > 0) pluralStringResource(R.plurals.agents_folders_summary_more, rest, shown, rest) else shown
}

/** INBOX reads as the apps name it; a nested folder keeps its path. */
@Composable
internal fun folderName(folder: String): String =
    if (folder == "INBOX") stringResource(R.string.agents_inbox) else folder

@Composable
private fun Fact(
    label: String,
    value: String,
) {
    ListItem(
        headlineContent = { Text(value) },
        supportingContent = { Text(label) },
    )
}

private fun formatDate(
    instant: Instant,
    style: FormatStyle,
): String = DateTimeFormatter.ofLocalizedDate(style).withZone(ZoneId.systemDefault()).format(instant)

private fun formatDateTime(instant: Instant): String =
    DateTimeFormatter
        .ofLocalizedDateTime(FormatStyle.MEDIUM, FormatStyle.SHORT)
        .withZone(ZoneId.systemDefault())
        .format(instant)
