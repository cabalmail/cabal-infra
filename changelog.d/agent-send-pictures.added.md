- **Pictures in mail that agents send.** The MCP `send_message` tool takes an
  optional `images` list of up to 4 PNG files (300 KB each), every one with a
  line of alt text. `agent_send` checks from the bytes that each is a PNG,
  then embeds them below the text in HTML it writes itself, so an agent still
  can't send its own HTML or link to a remote picture. The token's rules on
  sender, recipients and daily limit are unchanged, and a message without
  pictures is plain text as before. See `docs/agent-access.md`, "Sending".
