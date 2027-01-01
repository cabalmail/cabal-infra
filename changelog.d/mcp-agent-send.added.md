- **Sending for agents, within rules the owner sets.** A minted token can
  be given a new, separate `send` permission, off by default: the MCP
  server then offers `send_message`, which sends one plain-text email
  from one address of the owner's, only to addresses the owner listed,
  up to a daily limit. A new `agent_send` Lambda checks those rules and
  does the sending, so the one that reads mail and feeds never can.
  Repeating a call does not send twice. Mint one with
  `scripts/agent-grant.py mint --send-from ... --send-to ...`. See
  `docs/agent-access.md`, "Sending".
