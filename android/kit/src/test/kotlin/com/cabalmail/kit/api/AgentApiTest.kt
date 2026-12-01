package com.cabalmail.kit.api

import com.cabalmail.kit.CabalmailException
import com.cabalmail.kit.auth.AuthService
import com.cabalmail.kit.auth.AuthTokens
import com.cabalmail.kit.auth.CodeDelivery
import com.cabalmail.kit.auth.RecoveryContacts
import com.cabalmail.kit.auth.SignInResult
import com.cabalmail.kit.auth.SignUpResult
import com.cabalmail.kit.models.AgentAccessLevel
import com.cabalmail.kit.models.AgentKind
import com.cabalmail.kit.models.AgentStatus
import io.ktor.client.HttpClient
import io.ktor.client.engine.mock.MockEngine
import io.ktor.client.engine.mock.respond
import io.ktor.client.request.HttpRequestData
import io.ktor.content.TextContent
import io.ktor.http.HttpHeaders
import io.ktor.http.HttpStatusCode
import io.ktor.http.headersOf
import kotlinx.coroutines.test.runTest
import kotlinx.serialization.json.Json
import kotlinx.serialization.json.JsonPrimitive
import kotlinx.serialization.json.jsonArray
import kotlinx.serialization.json.jsonObject
import kotlinx.serialization.json.jsonPrimitive
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Assertions.assertFalse
import org.junit.jupiter.api.Assertions.assertNull
import org.junit.jupiter.api.Assertions.assertTrue
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.assertThrows
import java.time.Instant

/**
 * Wire-level tests for the agent access endpoints behind the Agents settings
 * screen (`docs/1.x/agent-access-settings-plan.md`), mirroring the Apple
 * kit's `ApiClientAgentsTests`. Shapes are the Lambdas':
 * `lambda/api/{get_agent_access,set_agent_access,update_agent,revoke_agent,
 * new_agent_grant}/function.py`.
 */
class AgentApiTest {
    private class FakeAuth : AuthService {
        override suspend fun signIn(
            username: String,
            password: String,
        ): SignInResult = SignInResult.SignedIn

        override suspend fun submitMfaCode(code: String) = Unit

        override suspend fun signUp(
            username: String,
            password: String,
            email: String?,
            phone: String?,
            invitationCode: String?,
        ): SignUpResult = SignUpResult.Confirmed

        override suspend fun confirmSignUp(
            username: String,
            code: String,
        ) = Unit

        override suspend fun resendConfirmationCode(username: String): CodeDelivery? = null

        override suspend fun forgotPassword(username: String) = Unit

        override suspend fun confirmForgotPassword(
            username: String,
            code: String,
            newPassword: String,
        ) = Unit

        override suspend fun signOut() = Unit

        override suspend fun recoveryContacts() = RecoveryContacts(null, emailVerified = false, phoneVerified = false)

        override suspend fun setRecoveryEmail(address: String) = Unit

        override suspend fun sendRecoveryEmailCode() = Unit

        override suspend fun verifyRecoveryEmail(code: String) = Unit

        override suspend fun currentIdToken(): String = "idtoken"

        override suspend fun forceRefreshedIdToken(): String = "idtoken"

        override fun currentUsername(): String? = "admin"

        override fun currentTokens(): AuthTokens? = null
    }

    private class Server(
        vararg responses: Pair<HttpStatusCode, String>,
    ) {
        val requests = mutableListOf<HttpRequestData>()
        private val queue = responses.toMutableList()

        val api =
            ApiClient(
                baseUrl = "https://api.example.com/v1",
                host = "imap.example.com",
                authService = FakeAuth(),
                httpClient =
                    HttpClient(
                        MockEngine { request ->
                            requests += request
                            val (code, body) = queue.removeAt(0)
                            respond(
                                content = body,
                                status = code,
                                headers = headersOf(HttpHeaders.ContentType, "application/json"),
                            )
                        },
                    ),
            )

        fun body(index: Int): String = (requests[index].body as TextContent).text

        fun bodyField(
            index: Int,
            key: String,
        ): JsonPrimitive? = Json.parseToJsonElement(body(index)).jsonObject[key]?.jsonPrimitive
    }

    private val ok = HttpStatusCode.OK to """{"status":"ok"}"""

    @Test
    fun `getAgentAccess decodes both kinds of agent`() =
        runTest {
            val body =
                """
                {"enabled": true, "agents": [
                  {"agent_id": "oauth-client1", "kind": "oauth", "label": "claude.ai",
                   "folders": ["INBOX"], "access": "read_flag", "created_at": 1700000000,
                   "connected_at": 1700000500, "expires_at": null, "last_used_at": 1700001000,
                   "revoked": false, "live": true},
                  {"agent_id": "0123456789abcdef", "kind": "token", "label": "Claude Code",
                   "folders": ["INBOX"], "access": "read_only", "created_at": 1690000000,
                   "connected_at": 1690000000, "expires_at": 1691000000, "last_used_at": null,
                   "revoked": false, "live": false},
                  {"agent_id": "fedcba9876543210", "kind": "token", "label": null,
                   "access": "read_write_delete", "created_at": 1680000000, "revoked": true, "live": false}
                ]}
                """.trimIndent()
            val server = Server(HttpStatusCode.OK to body)

            val settings = server.api.getAgentAccess()

            assertTrue(settings.enabled)
            val (oauth, expired, removed) = settings.agents
            assertEquals("oauth-client1", oauth.agentId)
            assertEquals(AgentKind.OAUTH, oauth.kind)
            assertEquals(AgentAccessLevel.ReadFlag, oauth.access)
            assertEquals(Instant.ofEpochSecond(1_700_000_500), oauth.connectedAt)
            assertEquals(Instant.ofEpochSecond(1_700_001_000), oauth.lastUsedAt)
            assertNull(oauth.expiresAt)
            assertEquals(AgentStatus.LIVE, oauth.status)

            assertEquals(AgentKind.TOKEN, expired.kind)
            assertEquals(AgentAccessLevel.ReadOnly, expired.access)
            assertEquals(Instant.ofEpochSecond(1_691_000_000), expired.expiresAt)
            assertNull(expired.lastUsedAt)
            assertEquals(AgentStatus.EXPIRED, expired.status)

            assertEquals("", removed.label, "a null label reads as empty")
            assertEquals(AgentAccessLevel.Other("read_write_delete"), removed.access)
            assertEquals(Instant.ofEpochSecond(1_680_000_000), removed.connectedAt, "falls back to created_at")
            assertEquals(AgentStatus.REMOVED, removed.status)

            val request = server.requests.single()
            assertEquals("GET", request.method.value)
            assertEquals("/v1/get_agent_access", request.url.encodedPath)
            assertEquals("idtoken", request.headers[HttpHeaders.Authorization])
        }

    @Test
    fun `an empty reply reads as off with no agents`() =
        runTest {
            val settings = Server(HttpStatusCode.OK to "{}").api.getAgentAccess()
            assertFalse(settings.enabled)
            assertTrue(settings.agents.isEmpty())
        }

    @Test
    fun `setAgentAccess posts the switch`() =
        runTest {
            val server = Server(HttpStatusCode.OK to """{"enabled": false}""")

            server.api.setAgentAccess(false)

            val request = server.requests.single()
            assertEquals("POST", request.method.value)
            assertEquals("/v1/set_agent_access", request.url.encodedPath)
            assertEquals(false, server.bodyField(0, "enabled")?.content?.toBooleanStrict())
        }

    @Test
    fun `updateAgent sends only what changes and answers the agent`() =
        runTest {
            val agent =
                """
                {"agent_id": "0123456789abcdef", "kind": "token", "label": "Laptop",
                 "access": "read_flag", "created_at": 1700000000, "revoked": false, "live": true}
                """.trimIndent()
            val server = Server(HttpStatusCode.OK to agent, HttpStatusCode.OK to agent)

            val renamed = server.api.updateAgent("0123456789abcdef", label = "Laptop")
            server.api.updateAgent("0123456789abcdef", access = AgentAccessLevel.ReadFlag)

            assertEquals("Laptop", renamed.label)
            assertEquals(AgentAccessLevel.ReadFlag, renamed.access)
            assertEquals(listOf("/v1/update_agent", "/v1/update_agent"), server.requests.map { it.url.encodedPath })
            val first = Json.parseToJsonElement(server.body(0)).jsonObject
            assertEquals(setOf("agent_id", "label"), first.keys)
            val second = Json.parseToJsonElement(server.body(1)).jsonObject
            assertEquals(setOf("agent_id", "access"), second.keys)
            assertEquals("read_flag", server.bodyField(1, "access")?.content)
        }

    @Test
    fun `updateAgent sends full access and folders, and reads the sign-in's level`() =
        runTest {
            val agent =
                """
                {"agent_id": "oauth-client1", "kind": "oauth", "label": "claude.ai",
                 "access": "read_write", "max_access": "read_flag", "folders": ["Archive", "INBOX"],
                 "created_at": 1700000000, "revoked": false, "live": true}
                """.trimIndent()
            val server = Server(HttpStatusCode.OK to agent, HttpStatusCode.OK to agent)

            val updated = server.api.updateAgent("oauth-client1", access = AgentAccessLevel.ReadWrite)
            server.api.updateAgent("oauth-client1", folders = listOf("INBOX", "Archive"))

            assertEquals(AgentAccessLevel.ReadWrite, updated.access)
            assertEquals(AgentAccessLevel.ReadFlag, updated.maxAccess)
            assertTrue(updated.accessExceedsSignIn)
            assertEquals(listOf("Archive", "INBOX"), updated.folders)
            assertEquals("read_write", server.bodyField(0, "access")?.content)
            val second = Json.parseToJsonElement(server.body(1)).jsonObject
            assertEquals(setOf("agent_id", "folders"), second.keys)
            assertEquals(
                listOf("INBOX", "Archive"),
                second.getValue("folders").jsonArray.map { it.jsonPrimitive.content },
            )
        }

    @Test
    fun `a refused change surfaces the server's sentence`() =
        runTest {
            val server = Server(HttpStatusCode.Conflict to """{"status":"This agent was removed or has expired"}""")

            val error = assertThrows<CabalmailException.ApiError> { server.api.updateAgent("x", label = "New") }

            assertEquals(409, error.httpStatus)
            assertEquals("This agent was removed or has expired", error.message)
        }

    @Test
    fun `revokeAgent posts the agent id`() =
        runTest {
            val server = Server(ok)

            server.api.revokeAgent("oauth-client1")

            val request = server.requests.single()
            assertEquals("POST", request.method.value)
            assertEquals("/v1/revoke_agent", request.url.encodedPath)
            assertEquals("oauth-client1", server.bodyField(0, "agent_id")?.content)
        }

    @Test
    fun `mintAgentToken answers the token once with its agent`() =
        runTest {
            val body =
                """
                {"grant_id": "0123456789abcdef", "label": "Claude Code", "folders": ["INBOX"],
                 "access": "read_only", "created_at": 1700000000, "expires_at": 1707776000,
                 "last_used_at": null, "revoked": false, "live": true,
                 "token": "cbl_agt_secret", "mcp_url": "https://api.example.com/v1/mcp"}
                """.trimIndent()
            val server = Server(HttpStatusCode.Created to body)

            val minted = server.api.mintAgentToken("Claude Code", AgentAccessLevel.ReadOnly, 90)

            assertEquals("cbl_agt_secret", minted.token)
            assertEquals("https://api.example.com/v1/mcp", minted.mcpUrl)
            assertEquals("0123456789abcdef", minted.agent.agentId, "grant_id stands in for agent_id")
            assertEquals(AgentKind.TOKEN, minted.agent.kind)
            assertEquals(Instant.ofEpochSecond(1_700_000_000), minted.agent.connectedAt)
            val request = server.requests.single()
            assertEquals("POST", request.method.value)
            assertEquals("/v1/new_agent_grant", request.url.encodedPath)
            assertEquals("Claude Code", server.bodyField(0, "label")?.content)
            assertEquals("read_only", server.bodyField(0, "access")?.content)
            assertEquals("90", server.bodyField(0, "expires_in_days")?.content)
        }

    @Test
    fun `a mint reply without a token is an error`() =
        runTest {
            val server = Server(HttpStatusCode.OK to """{"grant_id": "0123456789abcdef"}""")
            assertThrows<CabalmailException.DecodingError> {
                server.api.mintAgentToken("Claude Code", AgentAccessLevel.ReadOnly, 90)
            }
        }
}
