package com.cabalmail.android.ui.agents

import androidx.compose.foundation.layout.Box
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.lazy.LazyColumn
import androidx.compose.foundation.lazy.items
import androidx.compose.foundation.selection.toggleable
import androidx.compose.material3.Checkbox
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ListItem
import androidx.compose.material3.Scaffold
import androidx.compose.material3.SnackbarHost
import androidx.compose.material3.SnackbarHostState
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.LaunchedEffect
import androidx.compose.runtime.remember
import androidx.compose.ui.Alignment
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import androidx.compose.ui.semantics.Role
import androidx.compose.ui.unit.dp
import com.cabalmail.android.R
import com.cabalmail.android.ui.settings.SettingsSectionFooter
import com.cabalmail.kit.models.Agent
import com.cabalmail.kit.models.AgentAccessLevel

/**
 * The folders one agent can see, ticked from the mailbox's folder list.
 * Opened from [AgentDetailScreen]; shares its view model. Each tick saves at
 * once, as the access picker does. An agent always covers at least one
 * folder, and a move (Full access) needs both folders ticked here. The
 * counterpart of the Apple client's `AgentFoldersView`.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun AgentFoldersScreen(
    state: AgentsUiState,
    agentId: String,
    onLoadFolders: () -> Unit,
    onToggle: (String, String) -> Unit,
    onDismissError: () -> Unit,
    onBack: () -> Unit,
    modifier: Modifier = Modifier,
) {
    val snackbarHostState = remember { SnackbarHostState() }
    AgentsActionErrorSnackbar(state.actionError, snackbarHostState, onDismissError)
    val agent = state.agent(agentId)?.takeIf { it.live }
    LaunchedEffect(Unit) {
        if (state.mailboxFolders == null) onLoadFolders()
    }
    LaunchedEffect(agent == null, state.loading) {
        if (agent == null && !state.loading) onBack()
    }

    Scaffold(
        modifier = modifier.fillMaxSize(),
        snackbarHost = { SnackbarHost(snackbarHostState) },
        topBar = {
            TopAppBar(
                title = { Text(stringResource(R.string.agents_folders)) },
                navigationIcon = { AgentsBackButton(onBack) },
            )
        },
    ) { innerPadding ->
        Box(modifier = Modifier.padding(innerPadding).fillMaxSize()) {
            if (agent != null) {
                FolderList(state, agent, onLoadFolders, onToggle)
            } else if (!state.loading) {
                Text(stringResource(R.string.agents_gone), modifier = Modifier.align(Alignment.Center))
            }
        }
    }
}

@Composable
private fun FolderList(
    state: AgentsUiState,
    agent: Agent,
    onLoadFolders: () -> Unit,
    onToggle: (String, String) -> Unit,
) {
    val busy = agent.agentId in state.busy
    LazyColumn(modifier = Modifier.fillMaxSize()) {
        if (state.mailboxFolders == null && state.mailboxFoldersError == null) {
            item {
                Box(modifier = Modifier.fillMaxWidth().padding(16.dp), contentAlignment = Alignment.Center) {
                    CircularProgressIndicator()
                }
            }
        }
        state.mailboxFoldersError?.let { error ->
            item {
                ListItem(headlineContent = { Text(error) })
                TextButton(onClick = onLoadFolders, modifier = Modifier.padding(horizontal = 8.dp)) {
                    Text(stringResource(R.string.agents_folders_retry))
                }
            }
        }
        items(state.folderChoices(agent), key = { it }) { folder ->
            val ticked = folder in agent.folders
            val canTick = if (ticked) agent.folders.size > 1 else AgentsViewModel.canGrant(folder)
            ListItem(
                headlineContent = { Text(folderName(folder)) },
                trailingContent = { Checkbox(checked = ticked, onCheckedChange = null, enabled = !busy && canTick) },
                modifier =
                    Modifier.toggleable(
                        value = ticked,
                        enabled = !busy && canTick,
                        role = Role.Checkbox,
                        onValueChange = { onToggle(agent.agentId, folder) },
                    ),
            )
        }
        item { SettingsSectionFooter(footer(agent)) }
    }
}

@Composable
private fun footer(agent: Agent): String {
    val parts =
        listOfNotNull(
            stringResource(R.string.agents_folders_picker_footer),
            if (agent.access == AgentAccessLevel.ReadWrite) {
                stringResource(R.string.agents_folders_picker_trash)
            } else {
                null
            },
            stringResource(R.string.agents_folders_picker_names),
        )
    return parts.joinToString(" ")
}
