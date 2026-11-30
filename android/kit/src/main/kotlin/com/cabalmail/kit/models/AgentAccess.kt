package com.cabalmail.kit.models

import kotlinx.serialization.SerialName
import kotlinx.serialization.Serializable
import java.time.Instant

/**
 * The Agents settings screen's data: whether agent access is on for the
 * signed-in user, and every agent that can reach their mailbox. The
 * counterpart of the Apple kit's `AgentAccessSettings`.
 *
 * Mirrors `/get_agent_access` (`lambda/api/get_agent_access/function.py`,
 * `docs/1.x/agent-access-settings-plan.md`).
 */
data class AgentAccessSettings(
    /** The per-user switch. Off pauses every agent without removing any. */
    val enabled: Boolean,
    /** Both kinds of agent, newest first, removed and expired ones included. */
    val agents: List<Agent>,
)

/** What an agent may do in the mailbox. */
sealed interface AgentAccessLevel {
    val wireValue: String

    /** List folders, list and read messages. */
    data object ReadOnly : AgentAccessLevel {
        override val wireValue = "read_only"
    }

    /** Read, plus add the owner's own custom flags. */
    data object ReadFlag : AgentAccessLevel {
        override val wireValue = "read_flag"
    }

    /**
     * A level this app doesn't know yet (the server accepts `read_write` in
     * its data model ahead of minting one). Shown, never sent back.
     */
    data class Other(
        override val wireValue: String,
    ) : AgentAccessLevel

    companion object {
        /** The levels the owner can pick when connecting or changing an agent. */
        val settable: List<AgentAccessLevel> = listOf(ReadOnly, ReadFlag)

        fun fromWire(value: String): AgentAccessLevel =
            when (value) {
                ReadOnly.wireValue -> ReadOnly
                ReadFlag.wireValue -> ReadFlag
                else -> Other(value)
            }
    }
}

/** How an agent connected. */
enum class AgentKind {
    /** A bearer token the owner minted (Claude Code and similar clients). */
    TOKEN,

    /** An OAuth sign-in, such as the claude.ai connector. */
    OAUTH,
}

/** Where an agent stands, for the list's grouping and wording. */
enum class AgentStatus {
    LIVE,

    /** The owner removed it. */
    REMOVED,

    /** A token past its expiry date. */
    EXPIRED,
}

/** One agent that can reach the user's mailbox through the MCP server. */
data class Agent(
    /**
     * What `/update_agent` and `/revoke_agent` take: a token's 16-hex grant
     * id, or `oauth-<client id>`.
     */
    val agentId: String,
    val kind: AgentKind,
    val label: String,
    val access: AgentAccessLevel,
    val folders: List<String> = listOf("INBOX"),
    val createdAt: Instant? = null,
    /** The latest sign-in for an OAuth agent; the mint date for a token. */
    val connectedAt: Instant? = null,
    /** Tokens only; an OAuth agent lasts until it is removed. */
    val expiresAt: Instant? = null,
    val lastUsedAt: Instant? = null,
    val revoked: Boolean = false,
    /** Neither removed nor expired. Only a live agent can be changed. */
    val live: Boolean = true,
) {
    val status: AgentStatus
        get() =
            when {
                live -> AgentStatus.LIVE
                revoked -> AgentStatus.REMOVED
                else -> AgentStatus.EXPIRED
            }
}

/**
 * A token `/new_agent_grant` just minted. The token is shown once: the
 * server keeps only its hash.
 */
data class MintedAgentToken(
    val agent: Agent,
    val token: String,
    /** The MCP endpoint the token works against, when the server could tell. */
    val mcpUrl: String?,
)

/**
 * One agent on the wire: the shape `/get_agent_access` lists, `/update_agent`
 * answers and `/new_agent_grant` answers (with `grant_id` for `agent_id`,
 * plus the token). Every field may be missing or null; dates are epoch
 * seconds.
 */
@Serializable
internal data class AgentWire(
    @SerialName("agent_id") val agentId: String? = null,
    @SerialName("grant_id") val grantId: String? = null,
    val kind: String? = null,
    val label: String? = null,
    val access: String? = null,
    val folders: List<String>? = null,
    @SerialName("created_at") val createdAt: Double? = null,
    @SerialName("connected_at") val connectedAt: Double? = null,
    @SerialName("expires_at") val expiresAt: Double? = null,
    @SerialName("last_used_at") val lastUsedAt: Double? = null,
    val revoked: Boolean? = null,
    val live: Boolean? = null,
    val token: String? = null,
    @SerialName("mcp_url") val mcpUrl: String? = null,
) {
    /** The agent, or null when the reply names no id to act on. */
    fun toAgent(): Agent? {
        val id = agentId ?: grantId ?: return null
        val revoked = revoked ?: false
        val created = createdAt.toInstant()
        return Agent(
            agentId = id,
            kind = if (kind == "oauth") AgentKind.OAUTH else AgentKind.TOKEN,
            label = label.orEmpty(),
            access = AgentAccessLevel.fromWire(access ?: AgentAccessLevel.ReadOnly.wireValue),
            folders = folders.orEmpty(),
            createdAt = created,
            connectedAt = connectedAt.toInstant() ?: created,
            expiresAt = expiresAt.toInstant(),
            lastUsedAt = lastUsedAt.toInstant(),
            revoked = revoked,
            live = live ?: !revoked,
        )
    }

    private fun Double?.toInstant(): Instant? = this?.let { Instant.ofEpochMilli((it * 1000).toLong()) }
}

/** `/get_agent_access`. A missing switch reads as off, missing agents as none. */
@Serializable
internal data class AgentAccessWire(
    val enabled: Boolean? = null,
    val agents: List<AgentWire>? = null,
) {
    fun toSettings(): AgentAccessSettings =
        AgentAccessSettings(
            enabled = enabled ?: false,
            agents = agents.orEmpty().mapNotNull { it.toAgent() },
        )
}
