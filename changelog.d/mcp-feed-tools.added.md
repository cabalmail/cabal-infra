- **Feed reading for agents.** The MCP server can list the owner's RSS
  feeds (`list_feeds`), list what arrived in them since a cursor
  (`list_feed_items`) and return an item's text (`get_feed_item`). All
  three only read. They are offered to a minted token that has the new,
  separate `feeds` permission, which is off by default, so agents
  already connected gain nothing. A token can also have `access: none`:
  feeds and no mail at all. Mint one with
  `scripts/agent-grant.py mint --feeds --access none`. See
  `docs/agent-access.md`, "Feeds".
