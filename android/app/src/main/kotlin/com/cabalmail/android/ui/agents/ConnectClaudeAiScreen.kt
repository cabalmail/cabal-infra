package com.cabalmail.android.ui.agents

import androidx.compose.foundation.layout.Column
import androidx.compose.foundation.layout.fillMaxSize
import androidx.compose.foundation.layout.padding
import androidx.compose.foundation.rememberScrollState
import androidx.compose.foundation.verticalScroll
import androidx.compose.material3.ExperimentalMaterial3Api
import androidx.compose.material3.ListItem
import androidx.compose.material3.MaterialTheme
import androidx.compose.material3.Scaffold
import androidx.compose.material3.Text
import androidx.compose.material3.TopAppBar
import androidx.compose.runtime.Composable
import androidx.compose.ui.Modifier
import androidx.compose.ui.res.stringResource
import com.cabalmail.android.R
import com.cabalmail.android.ui.settings.SettingsSectionFooter
import com.cabalmail.android.ui.settings.SettingsSectionHeader

/**
 * The steps for adding Cabalmail to claude.ai as a custom connector
 * (`docs/agent-access.md`, "Connect claude.ai"). There is no token: claude.ai
 * signs in with the user's Cabalmail login, and the agent appears in the
 * list after its first request, when the server records it. The
 * counterpart of the Apple client's `ConnectClaudeAIView`.
 */
@OptIn(ExperimentalMaterial3Api::class)
@Composable
fun ConnectClaudeAiScreen(
    mcpServerUrl: String,
    /** Null when `config.json` doesn't publish it. */
    oauthClientId: String?,
    /** Agent access is on; the footer asks to turn it on when it isn't. */
    enabled: Boolean,
    onBack: () -> Unit,
    modifier: Modifier = Modifier,
) {
    Scaffold(
        modifier = modifier.fillMaxSize(),
        topBar = {
            TopAppBar(
                title = { Text(stringResource(R.string.agents_connect_claude_ai)) },
                navigationIcon = { AgentsBackButton(onBack) },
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
            SettingsSectionHeader(stringResource(R.string.agents_claude_ai_step1))
            ListItem(headlineContent = { Text(stringResource(R.string.agents_claude_ai_step1_body)) })
            ListItem(
                headlineContent = { Text(stringResource(R.string.agents_claude_ai_name_value)) },
                supportingContent = { Text(stringResource(R.string.agents_claude_ai_name)) },
            )
            CopyableValue(mcpServerUrl, title = stringResource(R.string.agents_claude_ai_url))

            SettingsSectionHeader(stringResource(R.string.agents_claude_ai_step2))
            if (oauthClientId != null) {
                CopyableValue(oauthClientId, title = stringResource(R.string.agents_claude_ai_client_id))
            } else {
                ListItem(
                    headlineContent = {
                        Text(
                            stringResource(R.string.agents_claude_ai_no_client_id),
                            color = MaterialTheme.colorScheme.onSurfaceVariant,
                        )
                    },
                )
            }
            SettingsSectionFooter(stringResource(R.string.agents_claude_ai_step2_footer))

            SettingsSectionHeader(stringResource(R.string.agents_claude_ai_step3))
            ListItem(headlineContent = { Text(stringResource(R.string.agents_claude_ai_step3_body)) })
            val listing = stringResource(R.string.agents_claude_ai_footer)
            SettingsSectionFooter(
                if (enabled) listing else listing + " " + stringResource(R.string.agents_claude_ai_footer_off),
            )
        }
    }
}
