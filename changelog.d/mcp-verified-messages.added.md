- **Verified messages for agents.** An agent can be allowed to read only
  the messages that people its owner named really sent it. `/send` now
  records which signed-in user sent each message, as hashes kept for 30
  days, and the MCP server's `read_verified_messages` shows a delivered
  message only when it matches. Everything else stays in the mailbox,
  and the agent is told only how many there were. Off by default, for
  minted tokens with no mail access. Agents that can send can now also
  answer in a thread. See `docs/agent-access.md`, "Verified messages".
