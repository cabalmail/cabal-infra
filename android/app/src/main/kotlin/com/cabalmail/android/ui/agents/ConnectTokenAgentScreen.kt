package com.cabalmail.android.ui.agents

import androidx.activity.compose.BackHandler
import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.fillMaxWidth
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.layout.size
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.text.KeyboardActions
import androidx.compose.foundation.text.KeyboardOptions
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.AlertDialog
import androidx.compose.material3.CircularProgressIndicator
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.OutlinedTextField
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TextButton
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.runtime.getValue
import androidx.compose.runtime.mutableIntStateOf
import androidx.compose.runtime.mutableStateOf
import androidx.compose.runtime.saveable.rememberSaveable
import androidx.compose.runtime.setValue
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
import com.cabalmail.kit.models.AgentAccessLevel
import com.cabalmail.kit.models.MintedAgentToken

/**
 * Connects Claude Code or another MCP client that takes a static header:
 * mints a token (`/new_agent_grant`), then shows it once with the command
 * that registers the server. The counterpart of the Apple client's
 * `ConnectTokenAgentSheet`.
 *
 * The server keeps only the token's hash, so this screen is the one chance
 * to copy it: while it shows, Back asks before closing. The token lives in
 * the view model only, never in saved state, and [onFinish] forgets it.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ConnectTokenAgentScreen(
    state: ConnectTokenState,
    /** The MCP endpoint, for when the mint reply doesn't name it. */
    fallbackServerUrl: String,
    onCreate: (String, AgentAccessLevel, Int) -> Unit,
    /** The screen is closing, whether cancelled or done. */
    onFinish: () -> Unit,
    modifier: Modifier = Modifier,
) {
    var name by rememberSaveable { mutableStateOf("Claude Code") }
    var accessWire by rememberSaveable { mutableStateOf(AgentAccessLevel.ReadOnly.wireValue) }
    var expiryDays by rememberSaveable { mutableIntStateOf(AgentsViewModel.DEFAULT_EXPIRY_DAYS) }
    var confirmingLeave by rememberSaveable { mutableStateOf(false) }
    val access = AgentAccessLevel.fromWire(accessWire)
    val minted = state.minted
    val canCreate = !state.submitting && AgentsViewModel.validLabel(name) != null
    val titleRes = if (minted == null) R.string.agents_connect_title else R.string.agents_token_title

    BackHandler {
        if (minted != null) {
            confirmingLeave = true
        } else if (!state.submitting) {
            onFinish()
        }
    }

    Scaffold(
        modifier = modifier.fillMaxSize(),
        topBar = {
            TopAppBar(
                title = {
                    Text(stringResource(titleRes))
                },
                navigationIcon = {
                    if (minted == null) {
                        TextButton(onClick = onFinish, enabled = !state.submitting) {
                            Text(stringResource(R.string.cancel))
                        }
                    }
                },
                actions = {
                    when {
                        minted != null ->
                            TextButton(onClick = onFinish) { Text(stringResource(R.string.agents_done)) }
                        state.submitting ->
                            CircularProgressIndicator(modifier = Modifier.padding(horizontal = 16.dp).size(24.dp))
                        else ->
                            TextButton(onClick = { onCreate(name, access, expiryDays) }, enabled = canCreate) {
                                Text(stringResource(R.string.agents_create))
                            }
                    }
                },
            )
        },
    ) { innerPadding ->
        Column(
            modifier =
                Modifier
                    .padding(innerPadding)
                    .fillMaxSize()
                    .verticalScroll(rememberScrollState()),
        ) {
            if (minted != null) {
                MintedToken(minted, fallbackServerUrl)
            } else {
                ConnectForm(
                    name = name,
                    onNameChange = { name = it },
                    access = access,
                    onAccessChange = { accessWire = it.wireValue },
                    expiryDays = expiryDays,
                    onExpiryChange = { expiryDays = it },
                    error = state.error,
                    onSubmit = { if (canCreate) onCreate(name, access, expiryDays) },
                )
            }
        }
    }

    if (confirmingLeave) {
        AlertDialog(
            onDismissRequest = { confirmingLeave = false },
            title = { Text(stringResource(R.string.agents_leave_token_title)) },
            text = { Text(stringResource(R.string.agents_leave_token_body)) },
            confirmButton = {
                TextButton(
                    onClick = {
                        confirmingLeave = false
                        onFinish()
                    },
                ) {
                    Text(stringResource(R.string.agents_leave_token_confirm))
                }
            },
            dismissButton = {
                TextButton(onClick = { confirmingLeave = false }) {
                    Text(stringResource(R.string.agents_leave_token_stay))
                }
            },
        )
    }
}

@Composable
private fun ConnectForm(
    name: String,
    onNameChange: (String) -> Unit,
    access: AgentAccessLevel,
    onAccessChange: (AgentAccessLevel) -> Unit,
    expiryDays: Int,
    onExpiryChange: (Int) -> Unit,
    error: String?,
    onSubmit: () -> Unit,
) {
    SettingsSectionHeader(stringResource(R.string.agents_name))
    OutlinedTextField(
        value = name,
        onValueChange = onNameChange,
        singleLine = true,
        placeholder = { Text(stringResource(R.string.agents_name_hint)) },
        keyboardOptions =
            KeyboardOptions(
                capitalization = KeyboardCapitalization.Sentences,
                imeAction = ImeAction.Done,
            ),
        keyboardActions = KeyboardActions(onDone = { onSubmit() }),
        modifier = Modifier.fillMaxWidth().padding(horizontal = 16.dp),
    )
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
        value = access,
        options = AgentAccessLevel.settable,
        label = { accessText(it) },
        onSelect = onAccessChange,
    )
    SettingsSectionFooter(accessDetail(access))

    EnumRow(
        title = stringResource(R.string.agents_expires_after),
        value = expiryDays,
        options = AgentsViewModel.EXPIRY_CHOICES,
        label = { expiryText(it) },
        onSelect = onExpiryChange,
    )

    if (error != null) {
        Text(
            error,
            color = MaterialTheme.colorScheme.error,
            style = MaterialTheme.typography.bodyMedium,
            modifier = Modifier.padding(horizontal = 16.dp, vertical = 8.dp),
        )
    }
}

@Composable
private fun expiryText(days: Int): String =
    when (days) {
        365 -> stringResource(R.string.agents_expiry_one_year)
        180 -> stringResource(R.string.agents_expiry_six_months)
        else -> pluralStringResource(R.plurals.agents_expiry_days, days, days)
    }

/** The token, shown once, with what to paste where. */
@Composable
private fun MintedToken(
    minted: MintedAgentToken,
    fallbackServerUrl: String,
) {
    val serverUrl = minted.mcpUrl ?: fallbackServerUrl
    SettingsSectionHeader(stringResource(R.string.agents_token))
    CopyableValue(minted.token, sensitive = true)
    SettingsSectionFooter(stringResource(R.string.agents_token_footer))

    SettingsSectionHeader(stringResource(R.string.agents_claude_code))
    CopyableValue(ConnectInstructions.claudeCodeCommand(serverUrl, minted.token), sensitive = true)
    SettingsSectionFooter(stringResource(R.string.agents_claude_code_footer))

    SettingsSectionHeader(stringResource(R.string.agents_other_agents))
    CopyableValue(serverUrl)
    SettingsSectionFooter(stringResource(R.string.agents_other_agents_footer))
}

/** The text the connect screens hand the user to paste. */
object ConnectInstructions {
    /** Registers the server with Claude Code (`docs/agent-access.md`, "Connect Claude Code"). */
    fun claudeCodeCommand(
        url: String,
        token: String,
    ): String = "claude mcp add --transport http cabalmail $url --header \"Authorization: Bearer $token\""
}
