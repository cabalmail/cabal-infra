package com.cabalmail.android.ui.agents

import com.cabalmail.android.ui.settings.SettingsCategory
import com.cabalmail.kit.CabalmailException
import com.cabalmail.kit.models.Agent
import com.cabalmail.kit.models.AgentAccessLevel
import com.cabalmail.kit.models.AgentAccessSettings
import com.cabalmail.kit.models.AgentKind
import com.cabalmail.kit.models.MintedAgentToken
import kotlinx.coroutines.CompletableDeferred
import kotlinx.coroutines.Dispatchers
import kotlinx.coroutines.ExperimentalCoroutinesApi
import kotlinx.coroutines.test.StandardTestDispatcher
import kotlinx.coroutines.test.advanceUntilIdle
import kotlinx.coroutines.test.resetMain
import kotlinx.coroutines.test.runTest
import kotlinx.coroutines.test.setMain
import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNotNull
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.BeforeEach
import org.junit.jupiter.api.Test
import java.io.IOException

/**
 * [AgentsViewModel] against a scripted [AgentsBackend]
 * (`docs/1.x/agent-access-settings-plan.md`), mirroring the Apple client's
 * `AgentsViewModelTests`: the live / inactive split, the optimistic switch,
 * each action on an agent, the token limit, and minting a token.
 */
@OptIn(ExperimentalCoroutinesApi::class)
class AgentsViewModelTest {
    private val dispatcher = StandardTestDispatcher()

    @BeforeEach
    fun setUp() {
        Dispatchers.setMain(dispatcher)
    }

    @AfterEach
    fun tearDown() {
        Dispatchers.resetMain()
    }

    private class FakeBackend : AgentsBackend {
        var settings =
            AgentAccessSettings(
                enabled = false,
                agents =
                    listOf(
                        agent("oauth-client1", AgentKind.OAUTH, "claude.ai", AgentAccessLevel.ReadFlag),
                        agent("0000000000000001", AgentKind.TOKEN, "Laptop", AgentAccessLevel.ReadOnly),
                        agent("0000000000000002", AgentKind.TOKEN, "Old", AgentAccessLevel.ReadOnly)
                            .copy(revoked = true, live = false),
                        agent("0000000000000003", AgentKind.TOKEN, "Stale", AgentAccessLevel.ReadOnly)
                            .copy(live = false),
                    ),
            )
        var loadFailure: Exception? = null
        var actionFailure: Exception? = null
        var mailbox = listOf("INBOX")

        /** When set, every action waits on it before answering. */
        var gate: CompletableDeferred<Unit>? = null
        val calls = mutableListOf<String>()

        override suspend fun load(): AgentAccessSettings = loadFailure?.let { throw it } ?: settings

        override suspend fun setEnabled(enabled: Boolean) = act("setEnabled $enabled")

        override suspend fun rename(
            agentId: String,
            label: String,
        ): Agent {
            act("rename $agentId $label")
            return settings.agents.first { it.agentId == agentId }.copy(label = label)
        }

        override suspend fun setAccess(
            agentId: String,
            access: AgentAccessLevel,
        ): Agent {
            act("setAccess $agentId ${access.wireValue}")
            return settings.agents.first { it.agentId == agentId }.copy(access = access)
        }

        override suspend fun setFolders(
            agentId: String,
            folders: List<String>,
        ): Agent {
            act("setFolders $agentId ${folders.joinToString(",")}")
            val updated = settings.agents.first { it.agentId == agentId }.copy(folders = folders)
            settings = settings.copy(agents = settings.agents.map { if (it.agentId == agentId) updated else it })
            return updated
        }

        override suspend fun mailboxFolders(): List<String> = mailbox

        override suspend fun remove(agentId: String) = act("remove $agentId")

        override suspend fun mintToken(
            label: String,
            access: AgentAccessLevel,
            expiresInDays: Int,
        ): MintedAgentToken {
            act("mint $label ${access.wireValue} $expiresInDays")
            return MintedAgentToken(
                agent = agent("00000000000000ff", AgentKind.TOKEN, label, access),
                token = "cbl_agt_secret",
                mcpUrl = null,
            )
        }

        private suspend fun act(call: String) {
            calls += call
            gate?.await()
            actionFailure?.let { throw it }
        }
    }

    private fun model(backend: AgentsBackend = FakeBackend()) =
        AgentsViewModel(backend, mcpServerUrl = "https://api.example.com/prod/mcp", oauthClientId = "abc123")

    @Test
    fun `load splits live agents from removed and expired ones`() =
        runTest(dispatcher) {
            val model = model()
            advanceUntilIdle()

            val state = model.state.value
            assertFalse(state.loading)
            assertNull(state.loadError)
            assertFalse(state.enabled)
            assertEquals(listOf("claude.ai", "Laptop"), state.live.map { it.label })
            assertEquals(listOf("Old", "Stale"), state.inactive.map { it.label })
            assertFalse(state.atTokenLimit)
        }

    @Test
    fun `a load failure shows an error and a reload recovers`() =
        runTest(dispatcher) {
            val backend = FakeBackend().apply { loadFailure = IOException("offline") }
            val model = model(backend)
            advanceUntilIdle()
            assertNotNull(model.state.value.loadError)

            backend.loadFailure = null
            model.load()
            advanceUntilIdle()
            assertNull(model.state.value.loadError)
            assertEquals(2, model.state.value.live.size)
        }

    @Test
    fun `the switch moves at once and stays when the server takes it`() =
        runTest(dispatcher) {
            val backend = FakeBackend().apply { gate = CompletableDeferred() }
            val model = model(backend)
            advanceUntilIdle()

            model.setEnabled(true)
            assertTrue(model.state.value.enabled)
            assertTrue(model.state.value.settingSwitch)

            backend.gate?.complete(Unit)
            advanceUntilIdle()
            assertTrue(model.state.value.enabled)
            assertFalse(model.state.value.settingSwitch)
            assertEquals(listOf("setEnabled true"), backend.calls)
        }

    @Test
    fun `a refused switch moves back and explains`() =
        runTest(dispatcher) {
            val backend = FakeBackend().apply { actionFailure = CabalmailException.ApiError(400, "Invalid input") }
            val model = model(backend)
            advanceUntilIdle()

            model.setEnabled(true)
            advanceUntilIdle()

            assertFalse(model.state.value.enabled)
            val error = model.state.value.actionError
            assertEquals(AgentsAction.TURN_ON, error?.action)
            assertEquals("Invalid input", error?.detail)

            model.clearActionError()
            assertNull(model.state.value.actionError)
        }

    @Test
    fun `renaming trims the name and takes the server's agent`() =
        runTest(dispatcher) {
            val backend = FakeBackend()
            val model = model(backend)
            advanceUntilIdle()

            model.rename("0000000000000001", "  Work laptop  ")
            advanceUntilIdle()

            assertEquals(listOf("rename 0000000000000001 Work laptop"), backend.calls)
            assertEquals(
                "Work laptop",
                model.state.value
                    .agent("0000000000000001")
                    ?.label,
            )
        }

    @Test
    fun `a name the server would refuse, or the same name, sends nothing`() =
        runTest(dispatcher) {
            val backend = FakeBackend()
            val model = model(backend)
            advanceUntilIdle()

            model.rename("0000000000000001", "   ")
            model.rename("0000000000000001", "x".repeat(AgentsViewModel.MAX_LABEL_LENGTH + 1))
            model.rename("0000000000000001", "Tab\there")
            model.rename("0000000000000001", "Laptop")
            model.rename("0000000000000002", "Removed agents can't change")
            advanceUntilIdle()

            assertTrue(backend.calls.isEmpty())
        }

    @Test
    fun `changing access marks the agent busy until the server answers`() =
        runTest(dispatcher) {
            val backend = FakeBackend().apply { gate = CompletableDeferred() }
            val model = model(backend)
            advanceUntilIdle()

            model.setAccess("0000000000000001", AgentAccessLevel.ReadFlag)
            advanceUntilIdle()
            assertTrue("0000000000000001" in model.state.value.busy)

            backend.gate?.complete(Unit)
            advanceUntilIdle()
            assertFalse("0000000000000001" in model.state.value.busy)
            assertEquals(
                AgentAccessLevel.ReadFlag,
                model.state.value
                    .agent("0000000000000001")
                    ?.access,
            )
            assertEquals(listOf("setAccess 0000000000000001 read_flag"), backend.calls)
        }

    @Test
    fun `removing moves the agent to the inactive list`() =
        runTest(dispatcher) {
            val backend = FakeBackend()
            val model = model(backend)
            advanceUntilIdle()

            model.remove("oauth-client1")
            advanceUntilIdle()

            assertEquals(listOf("remove oauth-client1"), backend.calls)
            val state = model.state.value
            assertEquals(listOf("Laptop"), state.live.map { it.label })
            assertTrue(state.inactive.any { it.agentId == "oauth-client1" && it.revoked })
        }

    @Test
    fun `a refused removal keeps the agent and names it`() =
        runTest(dispatcher) {
            val backend = FakeBackend().apply { actionFailure = IOException("offline") }
            val model = model(backend)
            advanceUntilIdle()

            model.remove("0000000000000001")
            advanceUntilIdle()

            assertTrue(
                model.state.value
                    .agent("0000000000000001")
                    ?.live == true,
            )
            assertEquals(
                AgentsAction.REMOVE,
                model.state.value.actionError
                    ?.action,
            )
            assertEquals(
                "Laptop",
                model.state.value.actionError
                    ?.label,
            )
            assertTrue(
                model.state.value.busy
                    .isEmpty(),
            )
        }

    @Test
    fun `ten live tokens reach the limit`() =
        runTest(dispatcher) {
            val backend =
                FakeBackend().apply {
                    settings =
                        AgentAccessSettings(
                            enabled = true,
                            agents =
                                (1..AgentsViewModel.MAX_LIVE_TOKENS).map {
                                    agent("t$it", AgentKind.TOKEN, "Token $it", AgentAccessLevel.ReadOnly)
                                } + agent("oauth-client1", AgentKind.OAUTH, "claude.ai", AgentAccessLevel.ReadFlag),
                        )
                }
            val model = model(backend)
            advanceUntilIdle()

            assertTrue(model.state.value.atTokenLimit)
        }

    @Test
    fun `minting lists the new agent first and holds the token until the screen closes`() =
        runTest(dispatcher) {
            val backend = FakeBackend()
            val model = model(backend)
            advanceUntilIdle()

            model.mintToken(" Claude Code ", AgentAccessLevel.ReadOnly, 90)
            advanceUntilIdle()

            assertEquals(listOf("mint Claude Code read_only 90"), backend.calls)
            val connect = model.state.value.connect
            assertEquals("cbl_agt_secret", connect.minted?.token)
            assertFalse(connect.submitting)
            assertEquals(
                "00000000000000ff",
                model.state.value.agents
                    .first()
                    .agentId,
            )

            // A second tap while the token shows mints nothing more.
            model.mintToken("Again", AgentAccessLevel.ReadOnly, 90)
            advanceUntilIdle()
            assertEquals(1, backend.calls.size)

            model.finishConnect()
            assertNull(model.state.value.connect.minted)
            assertEquals(3, model.state.value.live.size)
        }

    @Test
    fun `a refused mint stays on the connect screen`() =
        runTest(dispatcher) {
            val backend =
                FakeBackend().apply {
                    actionFailure = CabalmailException.ApiError(409, "You already have 10 active agent tokens")
                }
            val model = model(backend)
            advanceUntilIdle()

            model.mintToken("Claude Code", AgentAccessLevel.ReadOnly, 90)
            advanceUntilIdle()

            val connect = model.state.value.connect
            assertNull(connect.minted)
            assertFalse(connect.submitting)
            assertEquals("You already have 10 active agent tokens", connect.error)
            assertNull(model.state.value.actionError, "a mint's refusal isn't a snackbar")
        }

    @Test
    fun `an empty name explains instead of asking the server`() =
        runTest(dispatcher) {
            val backend = FakeBackend()
            val model = model(backend)
            advanceUntilIdle()

            model.mintToken("  ", AgentAccessLevel.ReadOnly, 90)
            advanceUntilIdle()

            assertTrue(backend.calls.isEmpty())
            assertNotNull(model.state.value.connect.error)
        }

    @Test
    fun `an unknown access level stays a choice on its agent's picker`() {
        val known = agent("a", AgentKind.TOKEN, "A", AgentAccessLevel.ReadFlag)
        val unknown = known.copy(access = AgentAccessLevel.Other("read_write_delete"))

        assertEquals(AgentAccessLevel.settable, accessChoices(known))
        assertEquals(
            AgentAccessLevel.settable + AgentAccessLevel.Other("read_write_delete"),
            accessChoices(unknown),
        )
    }

    @Test
    fun `ticking a folder adds it and unticking takes it off`() =
        runTest(dispatcher) {
            val backend = FakeBackend()
            val model = model(backend)
            advanceUntilIdle()
            val laptop = "0000000000000001"

            fun folders() =
                model.state.value
                    .agent(laptop)
                    ?.folders

            model.toggleFolder(laptop, "Archive/2026")
            advanceUntilIdle()
            assertEquals(listOf("INBOX", "Archive/2026"), folders())

            model.toggleFolder(laptop, "INBOX")
            advanceUntilIdle()
            assertEquals(listOf("Archive/2026"), folders())
            assertEquals(
                listOf("setFolders 0000000000000001 INBOX,Archive/2026", "setFolders 0000000000000001 Archive/2026"),
                backend.calls,
            )
        }

    @Test
    fun `the last folder can't be taken off and a refused name isn't sent`() =
        runTest(dispatcher) {
            val backend = FakeBackend()
            val model = model(backend)
            advanceUntilIdle()

            model.toggleFolder("0000000000000001", "INBOX")
            model.toggleFolder("0000000000000001", "Clients, 2026")
            advanceUntilIdle()

            assertTrue(backend.calls.isEmpty())
            assertTrue(AgentsViewModel.canGrant("Archive/2026"))
            assertFalse(AgentsViewModel.canGrant("Reçus"))
            assertFalse(AgentsViewModel.canGrant("Archive/../INBOX"))
            assertFalse(AgentsViewModel.canGrant("Archive/"))
        }

    @Test
    fun `folder choices put the inbox first and keep folders the mailbox lost`() =
        runTest(dispatcher) {
            val backend = FakeBackend().apply { mailbox = listOf("Sent", "archive", "INBOX", "Trash") }
            val model = model(backend)
            advanceUntilIdle()
            model.loadMailboxFolders()
            advanceUntilIdle()

            val agent =
                agent("a", AgentKind.TOKEN, "A", AgentAccessLevel.ReadWrite).copy(folders = listOf("INBOX", "Old"))
            assertEquals(listOf("INBOX", "archive", "Old", "Sent", "Trash"), model.state.value.folderChoices(agent))
        }

    @Test
    fun `a sign-in below the chosen level reads as exceeded`() {
        val held =
            agent("oauth-client1", AgentKind.OAUTH, "claude.ai", AgentAccessLevel.ReadWrite)
                .copy(maxAccess = AgentAccessLevel.ReadFlag)
        assertTrue(held.accessExceedsSignIn)
        assertFalse(held.copy(access = AgentAccessLevel.ReadFlag).accessExceedsSignIn)
        assertFalse(held.copy(maxAccess = null).accessExceedsSignIn, "a token has no sign-in to exceed")
    }

    @Test
    fun `the claude code command carries the url and the token`() {
        assertEquals(
            "claude mcp add --transport http cabalmail https://api.example.com/prod/mcp " +
                "--header \"Authorization: Bearer cbl_agt_secret\"",
            ConnectInstructions.claudeCodeCommand("https://api.example.com/prod/mcp", "cbl_agt_secret"),
        )
    }

    /** Agents is for every account, unlike Users, and sits after Actions as on Apple. */
    @Test
    fun `settings lists agents for everyone`() {
        val listed = SettingsCategory.listed(isAdmin = false)
        assertTrue(SettingsCategory.AGENTS in listed)
        assertEquals(listed.indexOf(SettingsCategory.ACTIONS) + 1, listed.indexOf(SettingsCategory.AGENTS))
    }

    private companion object {
        fun agent(
            id: String,
            kind: AgentKind,
            label: String,
            access: AgentAccessLevel,
        ) = Agent(agentId = id, kind = kind, label = label, access = access)
    }
}
