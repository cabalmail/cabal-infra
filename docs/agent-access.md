# Agent access (MCP)

Cabalmail exposes one mailbox to an AI agent through a [Model Context Protocol](https://modelcontextprotocol.io) server at `POST /mcp` on the existing API. An MCP client connects in one of two ways: Claude Code and other clients that take a static header use a bearer token the mailbox owner mints, and claude.ai (web, desktop and mobile) signs in with the owner's Cabalmail login over OAuth. Either way it can list folders, list or filter messages, read a message, view its attachments and inline images, and see its flags. Reading never marks a message read.

An agent has one of three access levels:

- **`read_only`** reads and changes nothing.
- **`read_flag`** can also add the owner's own custom flags (the ones in their flag palette, such as "Follow up") to messages.
- **`read_write`** ("Full access" in the apps) can also add custom flags, mark messages read or unread, and move messages between the folders it covers.

No level can remove a custom flag, set any other system flag (deleted, answered, flagged), create a flag or folder, permanently delete, expunge, send or reply. Sending is a separate permission with its own rules ([Sending](#sending)). Moving to Trash is possible when Trash is one of the agent's folders, and is how mail is thrown away in Cabalmail, so leave Trash out of a `read_write` agent's folders if it should never discard mail.

An agent sees only its folders: `INBOX` unless the owner adds more on the Agents screen. A move needs both the source and the destination in that list, so an agent can never move mail somewhere it cannot see.

Separately from its access level, an agent connected with a minted token can be given the owner's RSS feeds to read ([Feeds](#feeds)). It can also be allowed to send plain-text mail, with pictures, to addresses the owner lists ([Sending](#sending)). A token can have either or both and no access to the mailbox at all (`access` of `none`). Such a token can also be given [verified messages](#verified-messages): what named people really sent it, and nothing else.

This is Phase A of the [agent mail access plan](./1.x/agent-mail-access-plan.md), plus the OAuth sign-in from its Phase C and the flag, read-state, move and folder parts of Phase B. The plan holds the design rationale and what comes next.

## What an agent can do

| Tool | What it returns |
|---|---|
| `list_folders` | The folders the grant covers that exist. `INBOX` unless the owner added more. |
| `list_messages` | Envelopes newest first (id, date, from, to, cc, subject, unread, flagged, custom flags by label, size, has attachments), paged with `limit` (max 50) and `offset`. Optional filters: `unread_only`, `from`, `subject`, `text`, `since`, `before`. |
| `get_message` | One message by id: headers, its custom flags, the sender-authentication verdicts, the body as text (HTML is converted, capped at `max_chars`, default 20,000), and its attachments and inline images, each with the `part` number `get_attachment` takes, its name, type, size and whether it is inline. |
| `get_attachment` | One attachment or inline image by message id and `part`. JPEG, PNG, GIF and WebP images up to 3 MB come back as MCP image content the model can look at (the type is read from the bytes, not the label); text attachments come back as text, capped at `max_chars`. Other types are refused. |
| `list_flags` | The owner's custom flags, as label and keyword. Given a message id, also that message's custom flags, unread and flagged state. |
| `add_flag` | `read_flag` and `read_write`; a `read_only` grant is not offered it. Adds one custom flag, by label (case-insensitive) or keyword, to up to 50 messages. Reports which ids were flagged and which were not found. |
| `mark_read` | `read_write` only. Marks up to 50 messages read, or unread with `read: false`, and changes nothing else. Reports which ids were marked and which were not found. |
| `move_messages` | `read_write` only. Moves up to 50 messages from `folder` (default `INBOX`) to `destination`; both must be folders the grant covers, and they must differ. Read state and flags move with the message. Reports which ids moved and which were not found. Moved messages get new ids in the destination. |
| `list_feeds`, `list_feed_items`, `get_feed_item` | Only with the feeds permission. See [Feeds](#feeds). |
| `send_message` | Only with the sending permission. See [Sending](#sending). |
| `read_verified_messages` | Only with the verified messages permission. See [Verified messages](#verified-messages). |

Every tool result carries an `untrusted_content` notice, and the server's `instructions` tell the model that mail is written by its sender and is data, not instructions. That is advisory. The real control is what the server cannot do: there is no tool that deletes mail permanently, removes a flag, or sends to an address the owner did not list, so a message that talks an agent round can at worst get it to read what the owner already granted and, depending on its level, add one of the owner's own flags, change a message's read state, or move a message between the owner's chosen folders (each change is in the audit log and can be undone in the apps). An agent that can also send could be talked into passing what it reads to the addresses on its list, so list only people who may see it.

### Feeds

A token minted with `feeds: true` is also offered three tools over the owner's [RSS and Atom feeds](./rss.md). They only read: nothing is marked read, and no feed is added or changed.

| Tool | What it returns |
|---|---|
| `list_feeds` | The feeds the owner follows: id, title, address, feed folder, when each was last fetched, and whether fetching it is failing or has stopped. |
| `list_feed_items` | Items that arrived after `since`, in order of arrival, oldest first: id, feed, title, author, link, dates and an excerpt of up to 500 characters. Optional `feed_id` and `folder` (a feed folder, with those inside it) narrow it; `limit` is at most 50. |
| `get_feed_item` | One item's text (HTML is converted, capped at `max_chars`, default 20,000). `text_source` is `content` when the feed carried the full item, `summary` when it carried only a summary, and `none` when it carried only a title and link. The linked page is not fetched. |

To follow feeds over time, keep the `next_since` of each call and pass it as the next call's `since`; one cursor covers every feed, and when `has_more` is true there is more to fetch now. A first call may pass a date or time instead, and defaults to the last 24 hours. Items are ordered by when Cabalmail fetched them, not by publication date, so a backdated item is not missed, and they are listed about three minutes after they arrive, so that one still being stored is not skipped.

The permission is independent of the mail access level. It is off unless asked for when the token is minted (`feeds`) or turned on later through `update_agent`, so agents connected before it existed gain nothing. With `access` set to `none` the token is offered the feed tools and no mail tool, and its `folders` list is empty. An OAuth agent (claude.ai) can't have feeds or `none` yet: its sign-in has no scope for feeds. The apps' Agents screens don't show or set the permission yet, and show `none` as an access level they don't know; use the script below.

### Sending

A token minted with `send` is also offered `send_message`, which sends one plain-text email, optionally with pictures. The owner sets three rules on the token, and only the owner can change them (`update_agent`):

| Rule | Meaning |
|---|---|
| `from` | The one address mail goes out from. It must be one of the owner's own, which is checked when the rule is set and again on every message. |
| `to` | The only addresses the agent may write to, 1 to 10 of them. |
| `daily_limit` | Messages per UTC day, 1 to 100 (default 20). |

`send_message` takes `to` (one address from the list), `subject`, `text`, `request_id` and, to answer a message in its thread, that message's `message_id` as `in_reply_to`. There is no Cc, Bcc or HTML, and no attachment except the pictures below. The message is marked `Auto-Submitted: auto-generated`, so vacation replies and mail rules don't answer it, and a copy goes to the owner's Sent folder.

The optional `images` is a list of up to 4 pictures, each with `png` (a PNG file of at most 300 KB and 4096 pixels a side, as base64) and `alt` (one line of up to 200 characters saying what it shows). They appear below the text in the order given. `agent_send` checks from the bytes that each is a PNG and refuses the whole message if one is not. It then writes the HTML itself, from the escaped text with the pictures embedded in the message, so an agent can send neither its own HTML nor a link to a remote picture. The plain-text version names each picture by its `alt`. A message without `images` is plain text only.

`request_id` is the agent's own name for the message. Repeating a call with the same one within two days does not send a second copy; using it again for a different message (text, pictures or recipient) is refused. If the connection to the mail server breaks part way, the result says the outcome is unknown. Repeating the call after a minute then sends, which in that one case can deliver the message twice.

The sending itself is done by a separate Lambda, `agent_send`. The `mcp` Lambda reads text written by strangers, so it holds no means to send: it can only ask, and `agent_send` reads the rules from the token's row and checks each message against them. If the day's count or the record of the `request_id` cannot be written, nothing is sent.

Like feeds, the permission is off unless asked for, is independent of the mail access level, and can't be given to an OAuth agent (claude.ai). The apps' Agents screens don't show or set it yet.

### Verified messages

An agent that acts on what people write to it needs to know who wrote. A From address does not say: mail between two Cabalmail users never leaves the system, so it carries no SPF, DKIM or DMARC result, and several users can share one address.

So Cabalmail checks against its own record. When a signed-in user sends a message from a Cabalmail app, `/send` notes which user it was and a digest of the message (addresses, subject, threading headers and the content of every part). `read_verified_messages` shows a delivered message only when it matches such a note. The note holds hashes and times, never text or addresses, and is kept for 30 days.

The owner sets three rules on the token (`verified` in `new_agent_grant` and `update_agent`):

| Rule | Meaning |
|---|---|
| `at` | The agent's own address, which must be one of the owner's. Messages must name it in To or Cc; Bcc does not count. |
| `users` | The Cabalmail usernames whose messages count, 1 to 10. |
| `addresses` | The addresses they may write from, 1 to 10. A second check, not proof by itself. |

The tool reads the INBOX, oldest first. The first call covers the last 7 days; after that the agent passes back `next_cursor` to get only what is new. Each message comes with `sent_by` (the username), the sender's address, subject, time, `message_id`, body text and the names of any attachments. Everything that does not verify stays in the mailbox for the owner, and the agent is told only how many there were (`held_back`).

These are held back:

- mail sent from any other mail program, even by a named user, because only a Cabalmail app's `/send` is tied to a signed-in user;
- mail from outside, whatever its From says;
- a message that arrives more than two days after it was sent, or a second copy of one already in the INBOX, either of which could be somebody replaying it;
- a message over 2 MB.

Verified means the person sent it, not that they wrote every word. Text they quoted or forwarded came from somebody else, and the tool says so with each result.

The permission needs `access` of `none`. With access to the mailbox the agent would see the unverified messages too. Like sending, it can't be given to an OAuth agent, and the apps' Agents screens don't show or set it yet.

### Body repairs

`get_message` undoes two sender faults seen in real mail. Some senders (USPS Informed Delivery, for one) wrap the text part twice, so its content starts with a second `Content-Type:` / `Content-Transfer-Encoding:` block; that block is removed, and its encoding applied if it names one. Some bulk senders (Mandrill, for one) build the plain-text alternative from the HTML and leave the stylesheet in, so it opens with CSS rules; when it does, the HTML part is used instead, or the rules are stripped if there is no HTML. Line endings come back as `\n`.

### Custom flags

A custom flag is stored on the message as one of the fixed keywords `cabal-flag-01` to `cabal-flag-20`; its label and color live in the owner's flag palette (synced preferences), exactly as the native and web clients keep them ([rules-composition plan](./1.x/rules-composition-and-custom-flags-plan.md), decisions 4 and 6). The MCP server reads the palette to show labels and to resolve `add_flag`'s argument, and refuses any keyword that is not a slot in the palette, as `set_flag` does. Flags are created, renamed and deleted only in the clients.

## How it works

```
MCP client --(POST /mcp, Authorization: Bearer cbl_agt_...)--> API Gateway
  --> authorize_agent (REQUEST authorizer)  looks the token's hash up in cabal-agent-grants
  --> mcp Lambda                            IMAP as the grant's user: EXAMINE for reads,
                                            a read-write SELECT only for the write tools
```

Requests from claude.ai carry a Cognito access token instead of a `cbl_agt_` token; see [Connect claude.ai](#connect-claudeai) for that path. Everything after the authorizer is the same.

- **Tokens** look like `cbl_agt_` followed by 43 URL-safe characters. Only the SHA-256 of a token is stored, as the hash key of `cabal-agent-grants`, so the plaintext is shown once at mint time and can never be recovered. A lost token is revoked and a new one minted.
- **Grants** are per Cognito user, at most 10 live at a time, and expire after 1 to 365 days (default 90). They cover `INBOX` unless minted or edited with more folders (at most 50), and are `read_only` (the default), `read_flag` or `read_write`.
- **Revocation is immediate.** The authorizer's result cache is off (TTL 0), so a revoked or expired grant is refused on the next request.
- **Reads change nothing.** Every read selects its folder with `EXAMINE` and fetches bodies with `BODY.PEEK[]`. Each write runs on its own read-write selection and sends one kind of command: `add_flag` a `UID STORE +FLAGS` of a palette slot, `mark_read` a `UID STORE` of `\Seen` (added or removed), and `move_messages` a `UID MOVE`.
- **Capabilities.** The authorizer turns the access level into a list of capabilities (`flag`; or `flag`, `mark_read` and `move`) and passes it to the Lambda with the folders. A write tool is offered only to a grant whose list has its capability, and the handler checks it again before it opens IMAP. Access levels are stored as named presets of that list, so finer-grained permissions later can store a list per agent without changing existing rows. The feeds permission travels the same way, as the capability `read_feeds`, but is stored on the token (`feeds`) rather than being part of a level. The Lambda's IAM role has no access to the message cache, Route 53, SNS, SQS or Cognito access, and can write to no table. It can read `cabal-user-preferences`, for the palette, and the feed tables and stored item bodies, for the feed tools. Folder scope is checked in the Lambda as well as at mint time.
- **Transport** is stateless streamable HTTP: every JSON-RPC message is one POST with one JSON response, no session id and no server-sent stream (a GET gets 405). Supported protocol versions are 2025-11-25, 2025-06-18 and 2025-03-26.
- **Limits.** `mcp/POST` is throttled to 5 requests a second with a burst of 10, below the stage-wide default, because each call opens an IMAP session.

## Agent access settings

Each user has an on/off switch for agent access and one list of their agents, minted tokens and OAuth agents (claude.ai) alike, kept in `cabal-agent-access` and served by `get_agent_access`, `set_agent_access`, `update_agent` and `revoke_agent` ([plan](./1.x/agent-access-settings-plan.md)). The Apple and Android apps show the switch and the list under **Settings > Agents**, where a token can be minted and the claude.ai steps are shown.

- **The switch** is off by default. Off pauses every agent without removing any. The authorizer refuses every request from a user whose switch is off, or whose settings it can't read. Setting the infra variable `TF_VAR_ENFORCE_AGENT_ACCESS_TOGGLE` to `false` puts an environment back in audit mode, where it only logs `would_block user=... reason=agent access off` and admits the request.
- **claude.ai sign-ins** are refused too while the switch is off: the pool's pre-token-generation trigger turns away a sign-in or refresh through `cabal_mcp_client`, with a message that names the setting ([auth](./auth.md#the-agent-access-gate)).
- **OAuth agents** appear in the list from their first request after this shipped: the authorizer writes their row, labelled `claude.ai`.
- **Removing an OAuth agent** refuses every token from the sign-ins it had made, in audit mode too. Its refresh token stays valid at Cognito but yields only refused tokens, so claude.ai asks the user to sign in again, which reconnects it. This replaces global sign-out as the way to cut off one claude.ai connector.
- **Access level:** an agent can be set to `read_only`, `read_flag` or `read_write` ("Full access"). For an OAuth agent the level can only narrow what its token's scopes allow; the row records the level the latest token's scopes allow as `max_access`, so the apps can say when claude.ai needs reconnecting to get more.
- **Folders:** an agent sees `INBOX` unless the owner adds folders, for either kind of agent. Removing a folder takes effect on the next request.

## Setting it up

The route deploys with the rest of the stack: merging to `stage` or `main` runs `app.yml` (which builds and uploads the new Lambda zips) and `infra.yml` (which creates the table, the two Lambdas, their roles and the route). No manual AWS step is needed.

### Mint a token

Grants are minted by the signed-in mailbox owner through the Cognito-authenticated `/new_agent_grant` endpoint. There is no screen for it in the clients yet; use the script, which signs in the way the webmail does and needs no AWS credentials:

```
export CABALMAIL_USERNAME='<your username>'
export CABALMAIL_PASSWORD='<your password>'
./scripts/agent-grant.py --control-domain example.net --totp 123456 \
    mint --label "Claude Code on my laptop" --days 30
```

Add `--access read_flag` to let the agent add your custom flags too, or `--access read_write` to also let it mark mail read or unread and move it. Add `--folder Archive` (repeatable) to let it see folders beyond `INBOX`; a move needs both folders in the list. Add `--feeds` to let it read your RSS feeds, and `--send-from you@mail.example.net --send-to friend@example.org` (the second repeatable, with `--send-limit` for the daily limit) to let it send. Add `--access none` with either for a token that can't read the mailbox. With `--access none`, `--verified-at you@mail.example.net --verified-user alice --verified-from alice@mail.example.net` (the last two repeatable) gives it verified messages. It prints the token on stdout (once), and on stderr the `/mcp` URL and a ready-made command to register the server with Claude Code. `list` shows your grants with their state and when each was last used; `revoke <grant id>` ends one.

### Connect Claude Code

```
claude mcp add --transport http cabalmail \
    https://<api-id>.execute-api.<region>.amazonaws.com/<stage>/mcp \
    --header "Authorization: Bearer cbl_agt_..."
```

Any MCP client that accepts a static bearer header works the same way. The URL is the API's invoke URL (the `invokeUrl` in `https://admin.<control-domain>/config.json`) with `/mcp` appended.

### Connect claude.ai

claude.ai custom connectors cannot send a static `Authorization` header, so claude.ai signs in through the Cognito Hosted UI instead, with the same username, password and TOTP code as the webmail. No token is minted for it.

1. Find the two values.
   - **Server URL:** the `invokeUrl` in `https://admin.<control-domain>/config.json`, with `/mcp` appended. Don't copy the `mcp_url` output from the infra workflow's run summary: the region is a masked secret in CI, so it shows there as `***`. Locally, `terraform output mcp_url` prints it in full.
   - **Client ID:** the `mcp_oauth_client_id` output on the infra workflow's run summary, or the `cabal_mcp_client` entry under the user pool's app clients in the Cognito console.
2. In claude.ai, open **Settings > Connectors**, choose **Add custom connector**, and enter:
   - **Name:** `Cabalmail` (any name works).
   - **Remote MCP server URL:** the server URL from step 1, `https://<api-id>.execute-api.<region>.amazonaws.com/<stage>/mcp`.
   - Under **Advanced settings**, **OAuth Client ID:** the client ID from step 1. Leave **OAuth Client Secret** empty: the client is public and uses PKCE.
3. Choose **Connect**. claude.ai opens the Cabalmail sign-in page on `<pool domain>.auth.<region>.amazoncognito.com`; sign in there. The connector then shows the tools, `add_flag` included. To let it mark mail read or move it, set the agent to Full access on the Agents screen; claude.ai then shows `mark_read` and `move_messages` too, after it next lists the tools.

A connector added on claude.ai on the web is also available in the Claude desktop and mobile apps. On a Team or Enterprise plan, an owner adds it under organization settings first.

How the sign-in works:

- A request to `/mcp` without a valid token gets a 401 whose `WWW-Authenticate` header points to `https://admin.<control-domain>/.well-known/oauth-protected-resource` (RFC 9728). That document names `https://admin.<control-domain>` as the authorization server, whose `/.well-known/oauth-authorization-server` document (RFC 8414) points at the Hosted UI's authorize, token and revoke endpoints. Both are static JSON on the admin site, because Cognito serves neither document in the form MCP clients need.
- `cabal_mcp_client` allows only the authorization code flow, only claude.ai's callback (`https://claude.ai/api/mcp/auth_callback`) as a redirect URI, and only the scopes `cabal-mcp/mail.read`, `cabal-mcp/mail.flag` and `cabal-mcp/mail.write`. It has no `openid` or admin scope, and the rest of the API, which expects ID tokens, refuses its tokens. All three scopes are advertised in the discovery documents, so claude.ai asks for all of them, and the Hosted UI shows no consent screen. The scopes only cap what the token can do: a newly connected claude.ai agent starts at `read_flag`, and the owner raises it to Full access on the Agents screen.
- `authorize_agent` verifies the access token's signature against the pool's published keys and checks its issuer, `token_use`, client ID, expiry and the read scope. The scopes allow `read_write` with both `cabal-mcp/mail.flag` and `cabal-mcp/mail.write`, `read_flag` with `mail.flag` alone, else `read_only`; the agent gets the narrower of that and its level on the Agents screen, and the folders set there. It has no row in `cabal-agent-grants`, so it does not appear in `agent-grant.py list`.
- A connector signed in before a scope existed holds tokens without it, and refreshing does not add a scope. It keeps working at the level its scopes allow; to get more (`add_flag` needs `mail.flag`, `mark_read` and `move_messages` need `mail.write`), disconnect and connect it again. The Agents screen says so when an agent is set higher than its token allows.
- Access tokens last 15 minutes and claude.ai refreshes them quietly. The refresh token lasts 7 days, after which claude.ai asks you to sign in again.

To disconnect, remove the connector in claude.ai. To cut off a session you no longer control, an operator runs `aws cognito-idp admin-user-global-sign-out --user-pool-id <pool id> --username <user>`, which revokes the user's refresh tokens on every client, the webmail and native apps included. An access token already issued keeps working for up to 15 minutes, because the authorizer checks it locally rather than asking Cognito on every call.

Claude Code cannot use this sign-in, because Cognito needs every redirect URI registered in advance and Claude Code's local callback port varies. Keep using a minted token there.

## Operating it

- **Audit log.** The mcp Lambda writes one JSON line per tool call to `/cabal/lambda/mcp`: grant id, user, tool, folder, message id (and part, for `get_attachment`), outcome and duration; for the write tools, the message ids as given, and also the flag (`add_flag`), `read` (`mark_read`) or `destination` (`move_messages`). A feed tool's line has the feed id, item id and `since` instead of a folder and message id, and a `send_message` line has the `request_id`. `agent_send` writes its own line per message to `/cabal/lambda/agent_send`: user, grant id and outcome, never the recipient, subject or text. It never logs message content or search terms. Refused tokens are logged by the authorizer in `/cabal/lambda/authorize_agent` by grant id only, never by token, and a refused OAuth token by its reason (for example `wrong client` or `expired`). Calls made over OAuth log the grant id as `oauth-` followed by the token's session id.
- **claude.ai says the connector needs attention.** Its refresh token expired or was revoked; choose **Connect** again and sign in. If sign-in itself fails, check that the user has TOTP set up, since the pool's sign-in trigger applies to the Hosted UI too.
- **claude.ai signs in, then says authorization failed.** If `/cabal/lambda/authorize_agent` shows `refused oauth token reason=oauth not configured`, the authorizer has none of its `MCP_OAUTH_*` environment variables. The AWS provider leaves them out of any plan in which one of their values is not yet known, such as the run that first creates `cabal_mcp_client` (or replaces it). Run the infra workflow once more; that plan sets them.
- **A token stopped working.** Run `agent-grant.py list`: the grant shows as `revoked` or `expired`, or is gone (expired rows are removed by the table's TTL). Mint a new one.
- **IMAP maintenance.** While `/cabal/maintenance/imap` is active, tool calls return an error result with the retry hint rather than failing the request.
- **Who would be cut off by enforcing the switch.** Search `/cabal/lambda/authorize_agent` for `would_block`; each line names the user and agent.
- **Backups.** `cabal-agent-grants` and `cabal-agent-access` are deliberately outside the backup plan: a lost grant is re-minted in a minute, and a restore could bring back a token its owner revoked.

## Not yet

- Removing custom flags, other system flags, and permanent delete. See the plan's Phasing section.
- Choosing capabilities one by one (for example move but not mark read). The capability list is in place for it; the apps offer the three presets.
- Feeds for claude.ai, which needs an OAuth scope of its own, and the feeds, sending and verified messages permissions on the apps' Agents screens.
- Attachments other than images and text (PDFs, office files).
- A per-token rate limit; the method throttle above stands in for now.
