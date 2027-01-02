# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [1.78.0] - 2027-01-02

### Added
- **Pictures in mail that agents send.** The MCP `send_message` tool takes an
  optional `images` list of up to 4 PNG files (300 KB each), every one with a
  line of alt text. `agent_send` checks from the bytes that each is a PNG,
  then embeds them below the text in HTML it writes itself, so an agent still
  can't send its own HTML or link to a remote picture. The token's rules on
  sender, recipients and daily limit are unchanged, and a message without
  pictures is plain text as before. See `docs/agent-access.md`, "Sending".

## [1.77.1] - 2027-01-02

### Fixed
- **Subscribing to a feed whose bare domain has no DNS address.** Feed
  addresses are tried without `www.` first. In Lambda, looking up a domain
  that has no address raises a plain `OSError` ("Device or resource busy")
  instead of the resolver's own error, so the retry with `www.` never ran and
  subscribing returned a 500. Every failed lookup now counts as a DNS
  failure, in both the subscribe call and the background fetcher.

## [1.77.0] - 2027-01-01

### Added
- **Sending for agents, within rules the owner sets.** A minted token can
  be given a new, separate `send` permission, off by default: the MCP
  server then offers `send_message`, which sends one plain-text email
  from one address of the owner's, only to addresses the owner listed,
  up to a daily limit. A new `agent_send` Lambda checks those rules and
  does the sending, so the one that reads mail and feeds never can.
  Repeating a call does not send twice. Mint one with
  `scripts/agent-grant.py mint --send-from ... --send-to ...`. See
  `docs/agent-access.md`, "Sending".
- **Feed reading for agents.** The MCP server can list the owner's RSS
  feeds (`list_feeds`), list what arrived in them since a cursor
  (`list_feed_items`) and return an item's text (`get_feed_item`). All
  three only read. They are offered to a minted token that has the new,
  separate `feeds` permission, which is off by default, so agents
  already connected gain nothing. A token can also have `access: none`:
  feeds and no mail at all. Mint one with
  `scripts/agent-grant.py mint --feeds --access none`. See
  `docs/agent-access.md`, "Feeds".
- **Verified messages for agents.** An agent can be allowed to read only
  the messages that people its owner named really sent it. `/send` now
  records which signed-in user sent each message, as hashes kept for 30
  days, and the MCP server's `read_verified_messages` shows a delivered
  message only when it matches. Everything else stays in the mailbox,
  and the agent is told only how many there were. Off by default, for
  minted tokens with no mail access. Agents that can send can now also
  answer in a thread. See `docs/agent-access.md`, "Verified messages".

## [1.76.2] - 2026-12-31

### Fixed
- **Linux client: `field-offset` off a yanked release.** crates.io yanked
  `field-offset` 0.3.6 (and the rest of 0.3.2 through 0.3.7 with it), which
  turned the `cargo deny` step of the Linux gate red for any pull request
  that runs it. 0.3.8 makes `FieldOffset` invariant in both of its types,
  closing a hole that let safe code change a reference's lifetime. The
  client reaches the crate only through `gtk4`, so this is a lockfile bump
  (`linux/Cargo.lock`: 0.3.6 to 0.3.8) and no source change.

## [1.76.1] - 2026-12-26

### Changed
- **Post-deploy mail probe delivers its `mx` leg through Amazon SES when the
  runner cannot reach port 25.** A hosted runner's network can drop outbound
  port 25, which failed the probe on a healthy environment. The leg now opens
  a bare TCP connection first; if nothing answers it hands the same message to
  SES, which delivers to the MX from outside the environment, and raises a
  warning. A refused connection or a failed session is still a failure.
  Terraform adds an SES domain identity for the probe's `mail-admin`
  subdomain and its DKIM records; the deploy role's hand-managed policy needs
  the `ses:` actions now listed in `docs/aws.md` before that apply.
  `--mx-route direct|ses` pins the route for a manual run.

### Security
- **axios bumped to 1.21.0.** Resolves CVE-2026-139876, where a prototype-polluted `unsubscribe` caused an uncaught exception in fetch signal cleanup (Dependabot alert #326).

## [1.76.0] - 2026-12-19

### Fixed
- **MCP `get_message` no longer hides content that is only in the HTML.**
  When a message's plain-text alternative is empty, or the HTML has at least
  eight distinct words the plain text never uses (URLs aside), the body is
  the HTML converted to text instead. USPS Informed Delivery's digest, whose
  plain part leaves out the package section, now shows it. Converted HTML
  also keeps image alt text (`[image: ...]`, where some shops name the item
  bought), drops invisible preheader padding, shows each link target once,
  and leaves out link targets over 500 characters, so tracking links no
  longer push the content past `max_chars`.

### Security
- **cross-spawn bumped to 7.1.2.** Resolves CVE-2026-137199 (command injection on Windows when spawning batch files) in the lockfiles of `react/admin` and `extensions`; a transitive dev-tooling dependency, no runtime change.
- **Vite dev-server remote code execution.** Bumped `vite` to 8.1.7 in the admin app and 7.3.8 in the browser extensions to resolve CVE-2026-140097 (Dependabot alerts 321 and 322).

## [1.75.1] - 2026-12-09

### Security
- **Linux client: `serde_json` 1.0.157 for RUSTSEC-2026-0649, -0650 and
  -0659.** `serde_json` 1.0.151 could let a `RawValue` deserialized from a
  `Map` hold more than one JSON value, could overflow the stack on crafted
  input naming its private `RawValue` token, and could produce a non-UTF-8
  error message for a bool-keyed map. The workspace builds `serde_json`
  without its `raw_value` feature and deserializes no bool-keyed map, and
  the fix needs no API change, so this is a lockfile bump (`linux/Cargo.lock`: `serde_json` 1.0.151 to 1.0.157, and
  `serde`, `serde_core` and `serde_derive` 1.0.229 to 1.0.230, off a yanked
  release) and no source change. The advisories had turned the `cargo deny`
  step of the Linux gate red for any pull request that runs it.

## [1.75.0] - 2026-12-08

### Added
- Apple: **Swipe from the list's edge to open folders.** In the iPad's
  wide layout and on an unfolded iPhone Duo, a swipe right that starts
  within 20 pt of the message list's left edge drags the folder panel in
  under the finger; let go past halfway, or with a flick, and it opens,
  otherwise it goes back. A row's own swipe right still works from
  farther in, and a tap, a scroll or a touch and hold at the edge still
  reaches the row. In laptop pose the swipe works from the list below
  the fold. The Folders button is unchanged.
- Android: **TLS warning for earlier hops.** The reader's TLS chip now also
  appears when a server earlier on the message's route reported receiving
  it without encryption ("TLS none", in red) or over TLS older than 1.3
  ("TLS 1.2" and the like, in amber), even when it reached Cabalmail over
  TLS 1.3. The chip shows the worse of the two, and TalkBack says whether
  it is about the hop into Cabalmail or an earlier server's report. See
  `docs/inbound-tls.md`.
- Apple: **Warning for weak encryption earlier on a message's route.** The
  reader's TLS chip now also appears when a server earlier on the route
  reported receiving the message without encryption ("TLS none", in red) or
  over TLS older than 1.3 ("TLS 1.2" and the like, in amber), even when it
  reached Cabalmail over TLS 1.3. The chip shows the worse of the two, and
  its hover and VoiceOver text say whether it is about the hop into
  Cabalmail or an earlier server's report. See `docs/inbound-tls.md`.
- **Earlier hops' admissions on envelopes.** The `inbound_tls` envelope
  field gains `earlier`: the worst encryption any hop before smtp-in
  admitted to in its own `Received` field, plain SMTP or TLS below 1.3.
  Those fields were written on the sender's side, so only admissions are
  read, since a claim of good encryption there proves nothing. A hop counts
  only when it came from a publicly routable address, which leaves out
  loopback reinjection and hops inside a private network. The partial
  `Received` fetch grows from 2 KB to 8 KB to reach them. The top-level
  fields still describe the last hop alone, so older clients show what
  they did, and smtp-in's own hop now also reads as plain SMTP under the
  SMTPUTF8 and LMTP protocol names (`UTF8SMTP`, `LMTP` and the like). See
  `docs/inbound-tls.md`.

### Changed
- **Thirteen dead platform gates out of the shared app layer.** The
  platform `#if`s whose content already compiled on every Apple platform,
  or that only guarded a redundant import, are deleted (follow-up FU-1 in
  `docs/1.x/platform-conditionals-followups.md`): the view-source sheet
  copies through `copyToPasteboard`, the App Intents session hooks and
  the Mac reader's toolbar halves and empty-pane stand-ins compile
  everywhere, and the reader's menus draw the display toggles' own
  buttons instead of a second copy of each. `FeedWebStorage` loses its two
  `canImport(WebKit)` guards. The ratchet's allowlist falls from 128
  blocks in 53 files to 115 in 49. Nothing changes on screen.
- **Ten platform gates out of the shared app layer, behind small
  `Platform/` adapters.** Follow-up FU-2 part A in
  `docs/1.x/platform-conditionals-followups.md`: the sender avatar decodes
  its Contacts photo through `Image(platformImageData:)`; the Move,
  contact-picker and message-source sheets take their Mac minimum size
  from `macSheetMinimumSize(width:height:)`; message, sidebar and address
  rows get visionOS's gaze highlight from `spatialHoverHighlight()`; the
  compose router brings a new Mac compose window forward through
  `AppActivation.bringToFront()`; and `ContactsPrivacySettings` moves
  unchanged into `Platform/SystemSettings.swift`. The ratchet's allowlist
  falls from 115 blocks in 49 files to 105 in 42. Nothing changes on
  screen.

### Fixed
- Apple: **Previous and Next in the Flagged view and search results.**
  On an iPhone Duo upright or in laptop pose, and an iPad in portrait,
  the reader's menu offers Previous and Next, which open the row above
  or below in the list. In the Flagged view and in a search's All and
  Feeds results they stayed enabled and did nothing. They now step
  through those lists as they do in a folder or a feed, across messages
  and articles in the order the list shows them, dim at either end, and
  load the next page as the open row nears the end of those loaded. The
  Move sheet that Command-M opens from the Flagged view or from search
  results now takes the window's shape as the other sheets do: on the
  trailing side of a wide window, and below the fold in laptop pose. A
  new source scan fails any sheet that does not.
- Apple: **Folder panel at full width on iPhone Duo.** Opened flat or in
  book pose, the floating folder panel took a side strip of its own for
  its bar, as the window does, which moved the Settings gear into the
  strip and cut the folder list to 236 pt of the panel's 320, so names
  truncated and counts wrapped. The panel's bar now stays horizontal, so
  the list takes the panel's whole width, and on a display with a fold
  running top to bottom the panel takes the leading page, out to 44 pt
  from the crease (421.5 pt on the Duo), the same lying flat as folded.
  iPad, and the Duo upright or in laptop pose, keep the 320 pt panel.
  Closed, the panel now slides clear of a side strip on the leading
  side, where its last 34 pt had stayed inside the window.

### Security
- **cross-spawn 7.1.2.** Lockfile bump for the React admin app and the browser extensions, resolving a Windows command-injection advisory (CVE-2026-137199) in a transitive development dependency.

## [1.74.0] - 2026-12-04

### Changed
- Apple: **Dark app icon in mint.** In the Dark appearance the app icon's
  mark is now mint, the brand green's dark-mode tint, in place of
  parchment. The dark green background the icon declared never rendered
  (a dark `fill-specializations` entry is ignored beside a top-level
  `fill`), so it is removed and the system's own dark background, which
  is what has been showing all along, is now the stated design.

## [1.73.0] - 2026-12-03

### Added
- Android: **Warning for mail sent unencrypted.** The reader's header chips
  gain a TLS chip when a message reached Cabalmail without encryption ("TLS
  none", in red) or over TLS older than 1.3 or with a key under 128 bits
  ("TLS 1.2" and the like, in amber). A message that arrived over TLS 1.3
  shows no chip. TalkBack reads what the chip means. It reads the
  envelope's `inbound_tls` field; see `docs/inbound-tls.md`.
- Apple: **Warning for mail that arrived unencrypted.** The reader's
  sender-authentication row gains a TLS chip when a message reached
  Cabalmail without encryption ("TLS none", in red) or over TLS older than
  1.3 or with a key under 128 bits ("TLS 1.2" and the like, in amber). A
  message that arrived over TLS 1.3 shows no chip, since that hop is one of
  several and proves little on its own. The chip's hover and VoiceOver text
  say what it means. It reads the envelope's `inbound_tls` field; see
  `docs/inbound-tls.md`.
- **Inbound TLS on envelopes.** Envelopes carry an `inbound_tls` field
  describing the TLS session the sending server used on its hop into
  smtp-in, with a `badge` of `plaintext`, `weak` (below TLS 1.3 or 128
  bits) or none, for the clients to warn on. The Lambda reads it from the
  top of each message's `Received` chain through a 2 KB partial fetch, so
  mail delivered before this release is covered too; mail between Cabalmail
  addresses carries none. smtp-in now names itself `smtp-in.<control
  domain>` instead of its task hostname, which changes its SMTP greeting
  and the host in its `Received` field. See `docs/inbound-tls.md`.

### Changed
- **One table of message rows for every mail list and reader, not yet in
  use.** `MailSessionStore` gains `rows` (`MailRows`): envelopes by message,
  kept only while a list, search or reader holds them, written by a fetch
  or by the saved lists' announcements through the same write shields a
  list's merge uses, and emptied at sign-out. Nothing reads or writes it
  yet, so no build behaves differently (SQLite mail store, PR 3.1).

### Fixed
- **Linux client: `pin-project-lite` off a yanked release.** crates.io
  yanked `pin-project-lite` 0.2.17 (and 0.2.16 and 0.2.18 with it), which
  turned the `cargo deny` step of the Linux gate red for any pull request
  that runs it. The client reaches the crate only through `tokio` and the
  HTTP stack, so this is a lockfile bump (`linux/Cargo.lock`: 0.2.17 to
  0.2.19) and no source change.

### Security
- **Hybrid post-quantum key exchange on the mail tiers.** All three images
  now lead the system OpenSSL group list with `X25519MLKEM768`
  (`docker/shared/enable-hybrid-kex.sh`), so a peer that offers the hybrid
  group gets it and one that does not negotiates X25519 or P-256 as before.
  That covers inbound SMTP on smtp-in, which until now answered every
  handshake with P-256; outbound delivery from smtp-out, which now offers
  the hybrid group to the receiving server; Dovecot's IMAP and submission
  listeners; and the relay hop from smtp-in to imap. `in-sendmail.mc` and
  `imap-sendmail.mc` set `confDH_PARAMETERS` to `none`, which stops the
  AL2023 sendmail build pinning its server side to P-256. A TLS 1.2 sender
  that supports only finite-field DHE key exchange can no longer complete a
  handshake with smtp-in; TLS 1.2 with ECDHE and TLS 1.3 are unaffected.
- **Hybrid post-quantum key exchange on the monitoring load balancer.** The
  monitoring ALB's HTTPS listener moves from
  `ELBSecurityPolicy-TLS13-1-2-2021-06` to
  `ELBSecurityPolicy-TLS13-1-2-PQ-2025-09`: the same TLS 1.2/1.3 protocols
  and ciphers, with ML-KEM hybrid groups offered to TLS 1.3 clients that ask
  for them. No change for an environment with monitoring off.

## [1.72.0] - 2026-12-01

### Added
- Apple: **Mail notifications on a Mac with Cabalmail quit.** On macOS 27
  and later the Mac app now registers as able to enrich an alert push
  (`alert_capable` on `/push_register`), and `push_dispatch` sends such a
  Mac the alert form instead of a silent push, so the notification
  service extension shows sender, subject and snippet whether the app is
  running or not. The running app no longer posts its own notification
  for an alert push. Older builds and earlier macOS keep the silent push
  and the app-posted notification.

### Fixed
- **Mac notification service extension no longer killed at startup.** The
  macOS extension's Info.plist now declares
  `NSExtension.Subsystems = [NSExtensionService_Subsystem]`. Without it
  usernoted killed the extension after 2 s ("sluggish startup") before
  `didReceive` ran; with it the session starts, measured on macOS 27.2
  against an otherwise identical build (#2658).

## [1.71.0] - 2026-12-01

### Added
- Android: **Full access and folders for agents.** An agent can now be
  set to Full access, which lets it mark messages read or unread and move
  them between its folders. Each agent's page has a Folders row that opens
  a list of your mailbox's folders to tick; an agent keeps at least one. A
  claude.ai connector set above what its last sign-in allowed says so and
  how to reconnect.

## [1.70.0] - 2026-11-30

### Added
- Apple: **Full access and folders on the Agents screen.** An agent can
  now be set to Full access, which lets it mark messages read or unread
  and move them between its folders. Each agent's page has a Folders row
  that opens a list of your mailbox's folders to tick; an agent keeps at
  least one. A claude.ai connector set above what its last sign-in
  allowed says so and how to reconnect.
- **Agents can mark mail read or unread and move it.** A new access
  level, `read_write` ("Full access" in the apps), adds two MCP tools:
  `mark_read`, which adds or removes `\Seen` and nothing else, and
  `move_messages`, which moves messages between two folders the agent
  covers. An agent's folders (INBOX by default) can now be widened for
  minted and claude.ai agents alike through `update_agent`, and minted
  with `agent-grant.py --folder`. claude.ai gets a third OAuth scope,
  `cabal-mcp/mail.write`; a connector signed in before it needs to
  reconnect to reach Full access. The authorizer now hands the MCP Lambda
  a capability list (`flag`, `mark_read`, `move`) derived from the access
  level, and each write tool is gated on its capability. Phase B of
  `docs/1.x/agent-mail-access-plan.md`.

## [1.69.0] - 2026-11-30

### Added
- **claude.ai sign-ins need agent access on.** The pool's
  pre-token-generation trigger now refuses a sign-in or token refresh
  through the claude.ai connector's client while the user's agent access
  is off, with a message that names Settings > Agents, so the connector
  stops at sign-in instead of failing on its first tool call. Switching
  access back on lets the connector refresh again. It shares
  `TF_VAR_ENFORCE_AGENT_ACCESS_TOGGLE` with the `/mcp` authorizer. PR 4
  of `docs/1.x/agent-access-settings-plan.md`.
- Android: **Agents in Settings.** A new Agents category shows the
  account's agent access switch and every agent that can reach the
  mailbox through the MCP server, minted tokens and claude.ai connectors
  alike, with when each was last used. An agent's page renames it, sets
  it to read only or read and flag, or removes it. Connecting Claude Code
  mints a token in the app and shows it once, with the `claude mcp add`
  command to copy; connecting claude.ai shows the connector's server URL
  and OAuth client ID, which the kit now reads from `config.json`'s
  `mcp_client_id`. PR 5 of `docs/1.x/agent-access-settings-plan.md`.

### Changed
- **Agent access switch enforced.** The `/mcp` authorizer now refuses
  every agent of a user whose agent access is off, or whose settings it
  can't read, instead of only logging `would_block`. Since the switch is
  off by default, each owner must turn on Settings > Agents > Allow
  agents before this deploys, or their agents stop. Setting
  `TF_VAR_ENFORCE_AGENT_ACCESS_TOGGLE` to `false` puts an environment back
  in audit mode. PR 3 of `docs/1.x/agent-access-settings-plan.md`.
- Apple: **Filter pills look like controls.** An unlit filter pill is now
  an outlined capsule with a grey glyph (star for Favorites, a dot for
  Unread, a flag for Flagged, a bookmark for Subscribed), so an unlit
  Favorites pill no longer reads as a heading over the address list. A lit
  pill fills with the accent and leads with a checkmark. The Flagged pill
  that opens a flag menu shows a chevron, and the Flagged view's pill is
  unlit on its default, Any flag, and lit only on a pick. One shared face,
  so the address list, both sidebars and both list bars change together.

## [1.68.0] - 2026-11-30

### Added
- **Agent access settings, server side.** A per-user switch for MCP
  agent access and a per-agent list, in the new `cabal-agent-access`
  table, behind four Cognito endpoints: `get_agent_access`,
  `set_agent_access`, `update_agent` and `revoke_agent`. The list merges
  minted tokens with OAuth agents such as the claude.ai connector, which
  `authorize_agent` records on first use. Removing an OAuth agent refuses
  every token from its existing sign-ins until the owner signs in again;
  an agent's access level can lower, never raise, what its token allows.
  The switch is off by default and, until
  `TF_VAR_ENFORCE_AGENT_ACCESS_TOGGLE` is `true`, only logs
  `would_block`. PR 1 of `docs/1.x/agent-access-settings-plan.md`.
- Apple: **Agents in Settings.** A new Agents category on iPhone, iPad,
  Mac and Vision Pro shows the account's agent access switch and every
  agent that can reach the mailbox through the MCP server, minted tokens
  and claude.ai connectors alike, with when each was last used. An agent's
  page renames it, sets it to read only or read and flag, or removes it.
  Connecting Claude Code mints a token in the app and shows it once, with
  the `claude mcp add` command to paste; connecting claude.ai shows the
  connector's server URL and OAuth client ID, which `config.json` now
  carries as `mcp_client_id`. Small form sheets without a platform branch
  of their own lay out through the new `SheetForm` adapter. PR 2 of
  `docs/1.x/agent-access-settings-plan.md`.

### Changed
- **The message body cache keeps an index in `mail.sqlite`.** Schema 2
  adds a `bodies` table with each body file's size and last use
  (`BodyIndex`), and `MessageBodyCache` asks it what to remove at its
  capacity. It used to walk its whole directory at every body saved; it
  now lists the directory once for each connection the store opens, to
  bring the table in step with the files. The bodies stay files, a read
  still moves the file's date, and a body is saved and read whether or
  not the index can be reached. Emptying the cache never makes
  `mail.sqlite` again after a wipe has deleted it. A build that knows
  only schema 1 drops the newer file and fetches its lists again; the
  bodies are kept. `MessageBodyCacheEvictionTests`, written first
  against the directory-walking code, hold what the cache removes:
  least recently used first, a read protects a body, and no more than
  it takes (`docs/1.x/post-wave-3/sqlite-mail-store.md`, PR 2.3).
- **Saved message lists move into `mail.sqlite`.** `EnvelopeCache` now
  keeps its folders in `mail.sqlite` in the account's directory
  (`MailStore`), which writes the rows a change touches instead of
  rewriting a JSON file per folder. A folder an earlier build saved as
  JSON is imported the first time it is used, and its file deleted. The
  file opens at its first use; it is dropped and started again only when
  it is damaged or was written by a newer schema, and kept when it is
  merely out of reach (a device still locked, a busy or unreadable file).
  A wipe that empties the caches in place deletes the file. The JSON
  storage stays behind the same seam for tests. PR 2.2 of
  `docs/1.x/post-wave-3/sqlite-mail-store.md`.

### Fixed
- Apple: **Read and flagged state kept for messages outside the open
  list.** Marking a message read, unread or flagged from search, the
  Flagged view, a reader opened from a notification or a link, or
  replying to it, now updates the saved copy of its folder once the server
  has taken the change, so the folder shows the right state offline and at
  the next launch. Before, the saved copy changed only when a list holding
  that message next loaded a page or refreshed.
- Apple: **The Flagged view no longer takes its oldest feed item away again
  once all of them are loaded.** With a page or more of flagged feed items
  (200) and every one read from the device's store, each further read from
  the top (a refresh, a change to the store, a mark on a row) hid the
  oldest row behind the loading row again, until that row came on screen
  and brought it back; with exactly 200 the list opened that way. A read
  that filled its page was taken to mean the store held more. A read now
  asks the store for one row more than it keeps, so it knows whether there
  is more (#2627).
- Apple: **The Flagged view no longer stops short of its older feed items.**
  With more flagged feed items than one read of the device's store brings
  (200), the list could stop at the first of them with its loading row
  still showing. The request for the next ones was dropped when it arrived
  while the list was reading the store again (after a sync, a change to
  the store or a mark on a row), and nothing asked again until the loading
  row scrolled away and back. The view's reads of the feed store now take
  turns, in the order they were asked for: a request made during one is
  carried out when it ends, and a read from the top can no longer land
  over the page read after it (#2626).

## [1.67.0] - 2026-11-29

### Added
- Android: **Search covers feeds as well as mail.** A control under the
  search field picks All, Mail or Feeds, and is there from the moment
  search opens. Mail is the results list as it was. Feeds is every matching
  article downloaded to the device, in every subscribed feed, newest first,
  matched on its title and text. All shows a section for each, with its
  count, its first five matches and a "Show all" row that moves the control
  to that medium. Search gains doors: a magnifier on the feed list, on a
  feed folder's list, on All Feeds and on the Flagged view, and "Search all
  feeds" in a single feed's More menu. It opens on Mail from Mail's lists,
  on Feeds from the feed lists, and on All from the Flagged view; a pick of
  the control lasts until search is left. Unread, the flag, Since and
  Before narrow both halves; while From, To, Subject, Has attachment or
  "Only in" is set the feeds are not searched, and the Feeds section says
  so and offers to clear them. Mail results still need a connection: without
  one the Mail section says so with Retry, the feed results stay, and the
  mail is searched again by itself when the connection returns. The field's
  hint is "Search", and submitting a search puts the keyboard away. Under
  the hood the kit gains a cross-feed query over the
  existing full-text index (no schema change; the feed database stays at
  version 2), tested on the in-memory store and on real SQLite against the
  exported schema, and the search view model takes narrow collaborators and
  has its first unit tests. Search results now follow a change made in a
  reader opened from them (a flag, a move), where before they kept the row
  as it was first listed. Android leg L7 of
  `docs/1.x/post-wave-3/android-parity.md`.
- **SQLite storage for the Apple clients' saved message lists, built but
  not yet in use.** `EnvelopeCache` now keeps its folders through a storage
  seam with two implementations: the JSON file per folder the apps ship
  with, unchanged, and a new one over `mail.sqlite` (`MailStore`, with
  `envelopes`, `folders` and `windows` tables), which writes the rows a
  change touches instead of the whole folder and is dropped and started
  again when it cannot be opened or was written by a newer schema. Nothing
  in the apps selects the new storage yet; the four `EnvelopeCache` test
  suites run against both. The feed store's change broadcaster moves to
  `Persistence/ChangeBroadcast.swift` as a generic type that
  `EnvelopeCache` now shares, and the unused `EnvelopeCache.replace` is
  deleted. PR 2.1 of
  `docs/1.x/post-wave-3/sqlite-mail-store.md`.

## [1.66.0] - 2026-11-29

### Added
- Apple: **Search covers feeds as well as mail.** Search has an All,
  Mail and Feeds control at the top of its results, on every layout. A
  search opens on the medium in front: Mail from a folder, Feeds from a
  feed list, and All from anywhere else, the Flagged view included. All
  shows a section for each medium with its count and its first five
  matches, and a Show all row that moves the control to that medium;
  Mail is the results list as it was, and Feeds lists every matching
  article, newest first. Feed results come from the articles downloaded
  to the device, in every subscribed feed, and the list says so. Unread,
  the flag, Since and Before narrow both; with From, To, Subject, Has
  attachment or This folder only set, feeds are not searched and the
  Feeds section says why. A result opens in its own reader, and an open
  article survives a change of layout as an open message does.

### Fixed
- Apple: **A message read in the Flagged view no longer reopens in its
  folder.** A message opened from the Flagged view on a closed iPhone Duo,
  or in a narrowed iPad window, and carried across the Duo opening or the
  window widening, was also left waiting for its own folder's list. It
  opened there once the view was left: after a pick of that folder in the
  sidebar, or after going back to the folder list and opening the Duo
  again. A window restored on the view with a message open had the same
  message waiting beneath it. The folder a window lands on beneath the
  view now has none of the view's messages scheduled for it (#2577).

## [1.65.0] - 2026-11-28

### Changed
- **A directory per account for the Apple clients' mail caches.** The
  saved message lists, message bodies and folder state now open in
  `Application Support/Cabalmail/accounts/<name>/`, where the name is a
  SHA-256 of the server and the username as typed, so two usernames that
  differ only by case get two directories on the Mac's case-insensitive
  disk too. The session lifecycle tells the client factory whose client
  it is building (`CabalmailClient.make(…, account:)`): the server and
  username typed at a sign-in, the remembered ones at a restore or for a
  client lent to background work. A process-wide registry gives every
  client of one account the same cache objects and one Spotlight indexer
  with one feed, where each client used to open its own over one shared
  directory. A sign-in that is refused or cancelled removes the
  directory its client made. The directory lives as long as its account
  is the one the install remembers. Sign-out closes the account's
  stores, so a client still held cannot write its mail back, renames the
  directory to a being-deleted name in one step and removes it; a
  removal that fails is an error in the log, and the next launch removes
  what is left. Another account's directory goes once a sign-in as
  someone else has succeeded, never when the form is submitted, so a
  mistyped username cannot take the real account's saved mail. A launch,
  before the first client is built, removes every directory but the
  remembered account's and moves the caches an earlier build left in the
  shared directory into it, replacing what is there; with no remembered
  account they are deleted. A launch that finds its stored session
  expired keeps the directory. The outbox, drafts, address list and feed
  store stay where they were, and the wipes still empty them. Phase 1 of
  `docs/1.x/post-wave-3/sqlite-mail-store.md`.
- **Five Apple-client comments now name the surfaces that replaced the deleted
  mail root view.** `MailRootView` went away when the desktop and split shells
  took its place, and the feed-menu reporter still credited it with hosting the
  wide layouts' feeds, the mailbox-menu counter with mounting the mail
  surfaces, and the mail launch target with reconciling its provisional folder
  once the folder list arrives. Two of the five named it as the example for an
  optional no caller passes any more, so those parentheticals are gone rather
  than repointed. Comments only, no code change.
- **MCP message list counts attachments the way the apps do.**
  `list_messages`'s `has_attachments` now also counts a part whose type is
  `application` but which carries no disposition, the rule the Apple and
  Android clients use for their paperclip, so an assistant and the apps
  agree. Images shown inline in the body still do not count; the tool's
  description now says so and that `get_message` lists them.

## [1.64.0] - 2026-11-25

### Added
- **Attachments and custom flags on the MCP server.** `get_attachment`
  returns an attachment or inline image by the part number `get_message` now
  lists: JPEG, PNG, GIF and WebP images up to 3 MB as MCP image content, text
  attachments as text. `list_flags` shows the owner's custom flags by label,
  and messages now report theirs. `add_flag` adds one of the owner's custom
  flags (palette slots only, add-only, at most 50 messages a call) and is
  offered only to grants with the new `read_flag` access level: a minted
  grant with `--access read_flag`, or a claude.ai sign-in carrying the new
  `cabal-mcp/mail.flag` scope. Read-only grants stay read-only. The mcp
  Lambda gains `GetItem` on `cabal-user-preferences` to read the palette.

### Fixed
- **MCP message bodies from badly built senders.** `get_message` no longer
  shows a stylesheet in place of the text when a sender's plain-text
  alternative was generated with its CSS left in (it uses the HTML part
  instead, or strips the rules), and no longer starts the body with
  `Content-Type:` lines when a sender nested a second MIME header block in
  the text part (the block is removed and its encoding applied). Body text
  now has `\n` line endings.

## [1.63.0] - 2026-11-25

### Added
- **OAuth sign-in for the MCP server, for claude.ai custom connectors.**
  claude.ai can now connect to `POST /mcp` by signing in through the Cognito
  Hosted UI, since its custom connectors cannot send a static
  `Authorization` header. A new public app client, `cabal_mcp_client`
  (authorization code with PKCE, claude.ai's callback only, no secret), is
  limited to a new resource-server scope, `cabal-mcp/mail.read`. The admin
  site serves static RFC 9728 protected-resource and RFC 8414
  authorization-server documents under `/.well-known/`, and an API-wide
  `UNAUTHORIZED` gateway response adds the
  `WWW-Authenticate: Bearer resource_metadata=...` challenge that starts the
  flow. `authorize_agent` verifies these access tokens locally against the
  pool's JWKS (signature, issuer, `token_use`, client, expiry, scope) and
  grants them the same read-only INBOX access as a Phase A grant, with no
  grant row. Minted `cbl_agt_` tokens keep working and remain the way in for
  Claude Code. New Terraform outputs `mcp_url` and `mcp_oauth_client_id`
  give the two values claude.ai asks for. The agent mail access plan moved
  from `docs/tentative/` to `docs/1.x/`. Deploying this release takes two
  infra workflow runs: the AWS provider leaves `authorize_agent`'s OAuth
  environment variables out of the plan that creates `cabal_mcp_client`,
  because the new client ID is not yet known, so after one run the
  authorizer refuses every access token as "oauth not configured" and
  claude.ai reports "Authorization failed" right after a successful sign-in.
  The second run's plan sets them.

## [1.62.0] - 2026-11-25

### Added
- **Read-only MCP server for AI agents.** `POST /mcp` lets an MCP client
  such as Claude Code read one mailbox with three tools (`list_folders`,
  `list_messages` with unread/from/subject/text/date filters, and
  `get_message`), authenticated by a `cbl_agt_` bearer token instead of
  Cognito. The owner mints, lists and revokes tokens through the new
  `new_agent_grant`, `list_agent_grants` and `revoke_agent_grant` endpoints
  (or `scripts/agent-grant.py`); only each token's SHA-256 is stored, in
  the new `cabal-agent-grants` table. A REQUEST Lambda authorizer
  (`authorize_agent`, result TTL 0, so revocation is immediate) resolves the
  token to its grant, and the `mcp` Lambda opens folders with `EXAMINE` and
  fetches `BODY.PEEK[]`, so reading never marks mail read; its role has no
  DynamoDB or S3 access. Phase A grants cover INBOX only and expire within a
  year. See `docs/agent-access.md`.

### Changed
- **Compose 1.13 and Material 3 1.5 for the Android client.** Compose BOM
  2026.11.01, with AGP 9.5.2, KSP 2.3.14 and Gradle 9.9.2 from the same
  dependabot group. Compose 1.13 requires `compileSdk` 37.1, so both modules
  now compile against it; `targetSdk` and `minSdk` are unchanged. Material 3
  1.5 removed `MenuAnchorType` and made `ExposedDropdownMenu` an extension
  that has to be imported, so the six files with an exposed dropdown use
  `ExposedDropdownMenuAnchorType` and the new import. No behaviour change
  is intended.

## [1.61.0] - 2026-11-24

### Added
- Android: **Flagged view for mail and feeds.** A "Flagged" row at the top
  of the mail folder list and of the feed list opens one list of every
  flagged message and flagged feed item, newest first, each under its
  medium's glyph and opening in its own reader. Once Settings > Flags
  holds a flag of your own, a pill above the list narrows it to one flag
  for the visit. Messages come from the server's search of every
  subscribed folder but Trash, 200 at a time; while more are still to
  load, the list stops at the day the messages have reached, so no feed
  item shows below a gap in the mail. Offline, flagged feed items are
  listed alone and a line says flagged mail needs a connection. On a
  tablet or an unfolded phone the list and the open message or article
  sit side by side. Android leg L4 of
  `docs/1.x/post-wave-3/android-parity.md`, built ahead of the Apple
  view.
- Apple: **Flagged view for mail and feeds.** "Flagged" lists every
  flagged message and flagged feed item together, newest first, each
  marked as a message or a feed item and opening in its own reader. It is
  the first row of the sidebar on the Mac and in the iPad's split, a row
  at the top of the Mail tab's folders and of the Feeds tab's list on
  iPhone, and a row at the top of the Folders tab and of the Feeds tab on
  Vision Pro. It shows whatever carries any flag; once Settings > Flags
  holds a flag of your own, a pill above the list narrows it to one flag
  for the visit and carries how many items that is. Messages come from
  the server's search of every subscribed folder but Trash, 200 at a
  time; while more are still to load, the list stops at the day the
  messages have reached, so no feed item shows below a gap in the mail.
  Offline, flagged feed items are listed alone under a line saying
  flagged mail needs a connection, and the mail loads by itself when the
  connection returns. A row keeps its own swipes, and a message's dispose
  acts in the folder the message is in: Restore inside Archive. A row
  whose flag is cleared leaves the list at once, message or feed item,
  and setting the flag again in the open reader brings it back. On the
  Mac, the Message and Feeds menus' Mark as Read/Unread and Flag/Unflag,
  and the Message menu's Move, act on the item open from the list. A
  window the system restores comes back on the view with its message or
  article open, and so does one whose layout changes (an iPhone Duo
  closing or opening, an iPad window narrowing). B5.2 of
  `docs/1.x/post-wave-3/flags-and-cross-media.md`, built on the server's
  search ahead of the SQLite mail store's flagged query.

### Fixed
- Apple: **A different account starts without the last one's leftovers.**
  When another account signs in on a device, the folder and feed groups
  start expanded, Settings > Debug Log starts empty, and the notification
  "Choose folders" list is back to Inbox; whether notifications are on,
  and the Inbox, All or Chosen choice, stay as the device had them. The
  same account signing back in keeps all of it. A folder list, or a
  failed subscribe or unsubscribe, that answers after Sign Out no longer
  writes the signed-out account's subscribed folders back, where they
  decided the next account's unsubscribed-folder banner until its own
  folder list arrived (#2561).
- Apple: **Signing in on another server no longer inherits the last
  server's mail.** After a session expired at launch (or the app was force
  quit), signing in with the same username on a different server kept the
  last server's saved mail on screen offline and sent its unsent mail
  through the new server. A different server now counts as a different
  account, so its sign-in starts from an empty cache; the same server
  retyped with `https://`, spaces or capitals is still the same account.
  The comparison is one Kit type, `AccountIdentity` (the server
  normalized, the username exact). A sign-in that arrives while a session
  is already signed in is now refused instead of replacing that session
  without ending it; no screen offers one, and switching accounts stays
  Sign Out, then Sign In (#2559, #2560).
- Apple: **A sign-out wipe that fails now says so.** Every step of the
  wipe that clears an account's local data at sign-out (saved message
  lists and bodies, drafts, the outbox, feeds, the saved address and
  folder lists) discarded its error, and the two mail caches hid a failed
  removal even from the wipe, so a wipe that left the last account's mail
  on the device looked the same as one that worked. Each step that fails
  now writes an error line to the unified log and to Settings > Debug
  Log, naming what was not cleared, and a sign-out that works writes
  none. The wipe is still best-effort: one failed step does not stop the
  rest, and nothing retries here.

### Security
- **Linux client: `url` 2.5.9 for RUSTSEC-2026-0592.** `url` 2.5.8 and
  earlier overflowed the stack in `Url::origin()` on a URL with deeply
  nested `blob:` prefixes, which aborts the process. The client reaches
  `url` only through `reqwest`, so this is a lockfile bump
  (`linux/Cargo.lock`: `url` 2.5.8 to 2.5.9, and `form_urlencoded` 1.2.2
  to 1.2.3 with it) and no source change. The advisory had turned the
  `cargo deny` step of the Linux gate red for any pull request that runs
  it.
- **zizmor audit of the GitHub Actions workflows on every pull request.**
  `lint.yml` gains a `zizmor` job (zizmor 1.33.0, offline audits) that runs
  when a workflow, a composite action, `dependabot.yml` or the new
  `.github/zizmor.yml` changes and fails on any finding of medium severity
  or above, which covers the `dangerous-triggers` audit
  (`pull_request_target`, `workflow_run`, `issue_comment`; no workflow uses
  one, and a canary step proves the audit still fires under the checked-in
  config). The workflows were brought to zero findings at that floor
  first. Dispatch inputs and `github.ref_name` are no longer expanded into
  `run:` scripts in `destroy_terraform.yml`, `nat_ami_build.yml`,
  `quiesce.yml`, `release.yml` and `infra.yml`'s image-tag pin, nor are the
  computed matrix values in `app.yml`'s docker job and `apple.yml`'s Kit
  tests: each is read from the environment. `id-token: write` and
  `security-events: write` moved from the workflow level to the jobs that
  assume the AWS role or upload SARIF (`app.yml`, `infra.yml`,
  `nat_ami_build.yml`, `quiesce.yml`, `codeql.yml`), and
  `destroy_terraform.yml` gets an explicit read-only default. Every
  `actions/checkout` now states `persist-credentials`: `false` everywhere
  except the five whose job pushes or fetches with the token afterwards,
  which say `true` with the reason. None of the findings was reachable
  without write access to the repository. Two are ignored rather than
  fixed, each with its reason beside it: Dependabot's missing cooldown,
  and a low-confidence `github-env` report on the provisioning-profile
  action, whose inputs are a literal and a secret.

## [1.60.0] - 2026-11-22

### Added
- Apple: **Feed articles in Spotlight.** A system search now finds feed
  articles as it finds mail: by words from an article's title, its text or
  its author. Choosing a result opens the app on that article, in its own
  feed's list, in the window the result came to (else the one last used).
  An article is given to Spotlight when it syncs, and each feed's newest
  200 are given again when a session starts, which is also what indexes
  the articles already on the device after the update. Everything stays
  on the device, as mail's entries do. Unsubscribing from a feed takes its
  articles out of Spotlight, and signing out takes out everything, mail
  and feeds; the session being signed out now stops indexing before that
  wipe, so a sync still in flight cannot put an entry back. A result for
  a feed the account has since left opens nothing and is removed. Under
  it: `SpotlightFeedIndexer` beside the mail indexer, fed by
  `RssSyncEngine` through a queue so a feed sync never waits on
  Spotlight; a `DeepLink.feedItem` link; and `CabalmailClient.make` takes
  the search index to use, so tests record what is indexed instead of
  writing to the device's index.

## [1.59.2] - 2026-11-22

### Changed
- **Mac app-layer tests no longer wait 0.1 s on every async fixture.**
  XCTest waits for an async `setUp`, test or `tearDown` by running the main
  run loop in slices of up to 0.1 s that end early only when a run-loop
  source is handled, so in the idle host app each one cost a tenth of a
  second however quickly it finished. `CabalmailMacTests` now has a principal
  class, `TestRunLoopKeepAwake`, that signals a do-nothing source a thousand
  times a second. The suite's 3,080 tests ran in 140 s instead of 298 s on
  the same machine and build.
- **Four CabalmailKit tests no longer wait out SQLite's two-second busy
  timeout.** Each holds a lock on a store's file and asserts that the
  store's write fails, and the write waited the whole timeout first: about
  2.2 s per test on the iOS and visionOS simulator legs of `apple.yml` and
  about 4 s on the macOS leg, where the timeout's short sleeps are
  stretched. `SQLiteDatabase`, `SQLiteSetAside` and `RssStore`'s internal
  initializer now take the timeout as a parameter that defaults to the
  same 2,000 ms, so nothing that ships waits any differently, and the four
  tests pass 5 ms. Their assertions are unchanged.

## [1.59.1] - 2026-11-22

### Fixed
- **Release PRs skip the Apple and Android changelog gates.**
  `check-client-changelog.sh` now passes a `stage` -> `main` PR by its branch
  names, as `check-changelog-fragment.sh` already did: every change in a
  release passed the gate on its own PR into `stage`. The gate used to look
  for an `Apple:`/`Android:` line added to the collated `CHANGELOG.md`
  instead. That failed a release whose client changes had each shipped under
  the `no-changelog` label, until someone labelled the release PR by hand,
  and it failed at random on larger releases, where `grep -q` closed the pipe
  early and `pipefail` turned `git diff`'s SIGPIPE into a miss. A release PR
  now needs no label and should not be given one: the gates re-run when a
  label is added, and one added while they run cancels the in-flight run and
  leaves a cancelled check on the commit.

## [1.59.0] - 2026-11-22

### Changed
- Apple: **Feeds select like folders.** In the Mac's sidebar a feed, a
  feed folder and All Feeds are now rows of the list's own selection,
  beside the mail folders, where they were buttons drawn inside it. A
  selected feed takes the sidebar's highlight as a selected folder does,
  and the Up and Down arrow keys move through the folders and on into the
  feeds. Nothing changes on iPhone, iPad or Apple Vision Pro: the iPad's
  sidebar keeps its feed rows as they were, and the others give Feeds a
  sidebar of its own. Under it, on every platform, the folder list's
  selection is one `SidebarSelection` (a mail folder by its path, a feed
  list, or a view of both media, which no sidebar offers yet), a window's
  stored route can name such a view and still reads the routes older
  builds stored, and CabalmailKit has `ItemRef`, one identity for a
  message or a feed item.

## [1.58.0] - 2026-11-22

### Added
- Android: **Rules for feed items.** Settings > Rules (it was "Mail
  rules") has a second list, "Feed items", under the mail rules: a feed
  rule flags a new feed item or marks it read when its feed is fetched,
  before you open the feed. A rule has the feed it applies to (All feeds,
  or one subscription), conditions on the item's title, author and
  summary, and any of your flags and Mark as read. The Add button asks
  which kind of rule to add, and the first-run screen has a "Flag
  matching items" template. The two lists are saved together under one
  version, so a save from another device is a conflict for either; an
  edit to the mail rules alone leaves the feed rules untouched. A feed
  rule that uses something this version does not know is listed
  read-only and kept as it is. The kit gains `FeedRule`,
  `FeedRulesValidator` and an optional feed list on the rules save call.

### Changed
- **A window's place in mail is a value type of its own.** The sidebar's
  folder, the open message, the collapsed split's column and the tree
  that owns them sat in `SceneNavigator`'s class body, which had reached
  SwiftLint's 250-line cap, so the next member added to it failed CI.
  They move into `MailNavigationState`, built like
  `FeedNavigationState`: each transition changes the place and returns
  what follows from it, and the navigator applies that to the route, the
  resume session, the folder list's hold and the tab. The navigator's
  body drops from 250 to 187 counted lines. Every fold, narrow, widen
  and launch behaves as before, and every navigator test passes
  unchanged. `MailNavigationStateTests` covers each transition and the
  tree gate; `SceneNavigatorMailPlaceTests` holds that a write which
  changes nothing redraws nothing.
- **The iPad split no longer measures a width nothing reads.**
  `SplitShell` kept a `contentColumnWidth` state, written from a geometry
  reader on the list column and read by nothing since iPadOS began
  drawing the search field in the column's header. The state, the reader
  and `recordContentColumnWidth` are gone. The Mac window's own width
  measurement, which its search field does read, is untouched, and
  nothing visible changes. One source scan
  (`ColumnToolbarOccupantsSourceScanTests`) ended its slice on the
  deleted function's comment; its end marker is now the next heading in
  the file, with every assertion unchanged.

## [1.57.0] - 2026-11-21

### Added
- Apple: **Rules for feed items.** Settings > Rules has a second list,
  "Feed items", under the mail rules, which now sit under "Email
  messages". A feed rule flags a new item or marks it read as soon as its
  feed is fetched, before any device opens the feed: pick the feed it
  applies to (or all feeds), add conditions on the item's title, author
  or summary, and switch on any of your flags and Mark as read. Every
  enabled rule that matches applies, so their order is only how the list
  is shown. A rule runs once, when an item first arrives; it does not
  reach back to items already there. A "Flag matching items" template
  joins the starter templates. Feed rules sync with the mail rules and
  save with them: one device's edit to either list is a conflict for a
  device still holding the older set, and an edit to the mail rules
  alone leaves the stored feed rules untouched (`feedRules` on
  `/get_rules` and `/set_rules`; docs/mail-rules.md, "Feed rules").
- **"What to Test" notes on visionOS TestFlight builds.** A prod release
  set the TestFlight notes on its iOS and macOS builds only: the visionOS
  build shares the iOS app record and could share its build number, and
  the notes script had no way to tell the two builds apart. Since the
  build lookup now matches the platform (#2518), `testflight-assign` sets
  the notes on every platform's build, visionOS included.

### Changed
- **A composer's autosave loops end with their composer.** The two loops
  that save a draft while it is being written (the local copy every 5 s,
  the server copy every 60 s) kept waking for the rest of the process if
  a composer went away without stopping them. Each now looks for its
  composer when it wakes and ends once it is gone. The intervals and the
  sleep are injected (`ComposeAutosaveTiming`) and the loops save through
  a small protocol, so the new `ComposeAutosaveTests` step the loops
  instead of waiting them out. A composer whose scene goes to the
  background also writes its local copy at once rather than at the next
  5 s tick (`ComposeAutosaveLoops.flush()`), and only while the loops are
  running, so a draft that was sent, discarded or handed to a window is
  not written back.
- **`FakeImapClient`'s hold on a wire call is a type of its own.** The
  shared IMAP test double's hold-and-release machinery (the search hold
  and the per-call hold some sixty suites order their races with) moves
  into `CallGate`, a value the fake stores and mutates, so holding a call
  adds no suspension point and no test changes. The fake's body drops
  from 248 to 225 of SwiftLint's 250 counted lines, which leaves room for
  the next script added to it. `FakeImapClientHoldTests` pins each rule
  of the hold on its own. Test support only: no app or Kit source
  changes.
- **TestFlight group assignment off the macOS runners.** After `altool`
  finished, each of `apple.yml`'s iOS, visionOS and macOS upload legs
  went on polling App Store Connect from its macOS runner until Apple had
  ingested the build and it could join the branch's TestFlight group: 1.5
  to 5 minutes a leg on recent pushes, with a 40-minute ceiling. The legs
  now hand their build numbers to a new `testflight-assign` job, which
  attaches each build and, on `main`, sets its "What to Test" notes from
  an Ubuntu runner, so a macOS runner is released as soon as its upload
  is done. A Mac build is now attached even when the optional Developer
  ID notarization after its upload fails.

### Fixed
- Android: **Feed reader mode runs no script.** An article in reader view
  no longer runs scripts or event handlers from the publisher's markup,
  and video players now show only on the publisher's page (#2508). The
  reader toggle in an open article also holds now: Show reader view and
  Show original formatting used to be undone as soon as the page they
  loaded had finished loading (#2510).
- Apple: **Compose in laptop pose beside another app.** On an iPhone Duo
  folded like a laptop, compose places Cancel, Attach and Send by where
  the software keyboard ends up against the fold. The keyboard's frame
  arrives in the screen's coordinates and the fold is in the window's,
  and the two agree only while the window fills the screen. The frame is
  now brought into the window first, so they also agree beside another
  app in Split View. Nothing changes where the window fills the screen.
- Apple: **Toasts lifted for a tab bar that is not there.** In the phone
  layout a toast, the offline notice and a failed send's banner sit 57 pt
  above the window's bottom edge, to clear the tab bar across it. On
  iPhone Duo's outer display the system draws the tab bar in the strip at
  the side, and the banners kept the lift with no bar under them. They
  now take the plain gap above the bottom edge wherever the bars are in a
  side strip, and keep the lift wherever the tab bar runs across the
  bottom.
- Apple: **Compact rule rows in Mac Settings.** Each rule in Settings >
  Rules stood several lines tall, with its Enabled switch at the top and
  the summary's chevron halfway across the row. The hidden label that
  lets VoiceOver call the control a switch (#2040) was being laid out by
  the settings form, which stretched it across half the row and wrapped
  it a letter to a line. The switch takes only its own room again and
  still reads as a switch.
- Apple: **A rule's condition losing the keyboard while you type.** In
  the rule editor, pausing mid-word long enough for the auto-save to
  finish cost the condition's text field its keyboard on the next
  character. The save's answer replaced the rules with an identical copy,
  whose conditions the editor took for new rows, so the row being typed
  in was rebuilt. An answer that changes nothing now leaves the rules as
  they are; one the server did change (an id it re-minted, a forward it
  stripped) still replaces them.
- **TestFlight build lookup matches the platform.** The iOS and visionOS
  builds share an App Store Connect app record, and each upload leg
  stamps its build number from the clock, so the two legs can stamp the
  same number. `assign-testflight-group.py` and `set-testflight-notes.py`
  looked a build up by number alone and took whichever platform's build
  App Store Connect listed first, which could attach one build to its
  TestFlight group twice and leave the other outside every group with
  every job green. Both now also match the build's platform, which
  `apple.yml` and `extensions.yml` pass as `ASC_PLATFORM` (#2518).

## [1.56.0] - 2026-11-19

### Added
- Android: **Your own flags on feed items.** Any flag in Settings > Flags
  can be set on a feed item: touch and hold its row for the menu, or use
  the feed reader's More menu. Rows draw a dot for each flag and the
  reader names them under the title, as for a message. The feed swipe and
  the feed reader's star now set and clear the default flag, as mail's
  do. A flag set offline is queued and sent later, and flags set on other
  devices arrive with the next sync. A flag the account no longer lists is
  taken off the item again; one created while Settings could not reach
  the server is sent first, so the item keeps it. The feed database moves
  to version 2 by its first real upgrade step, so unsent feed marks
  survive this update, where any schema change used to drop them; its
  schema is exported and the step is tested in CI. Queued feed changes are
  sent one batch at a time, in the order they were made.
- Android: **Filter a list by any of your flags.** Once Settings > Flags
  holds a flag of your own, a tap on the Flagged pill above a folder's
  messages or a feed's items opens a menu: each of your flags, Any flag,
  and Clear filter. Choosing one of your own flags, or Any flag, shows
  only what carries it, for the visit: it stays while you open items and
  come back, and ends when you leave the list, which reopens on the pill
  it remembers. The built-in flag's row is the Flagged filter the folder
  or feed has always had, and is remembered as before. A folder's list is
  searched on the server (`keyword`, `any_flag`); a feed's items are
  searched on the device. With the built-in flag alone the pill is the
  toggle it was.
- **Feed rules on the server.** `/get_rules` and `/set_rules` carry a
  second list, `feedRules`, beside `rules` in the same row and under the
  same version. It is optional in a save: a request without it, which is
  what every client that predates feed rules sends, leaves the stored
  list untouched. A feed rule has conditions (`feed`, `title`, `author`,
  `summary`) and the three marks a mail rule can make (`flag`, `flags`,
  `markRead`). When the `rss_fetch` worker inserts an item it evaluates
  each subscriber's feed rules against it and writes the outcome to
  their state row, after the fetch is recorded and best effort, so a
  rules failure never fails ingestion; a rule that sets a custom flag no
  longer in the palette is skipped whole, as a mail rule is. A save that
  changes only the feed rules does not notify the imap tier. No client
  has an editor for feed rules yet
  (docs/1.x/cross-media-ux-plan.md, Phase 4; docs/mail-rules.md, "Feed
  rules").
- **Subscriber lookup for feed rules.** `cabal-rss-subscription` gains a
  plain feed-keyed index, `by_feed`, and the `rss_fetch` worker's role
  gains what it needs to apply a subscriber's feed rules when it inserts
  an item: a query on that index, reads on `cabal-user-rules` and
  `cabal-user-preferences`, and updates on `cabal-rss-user-item-state`.
  Nothing uses them yet; the worker's code follows
  (docs/1.x/cross-media-ux-plan.md, Phase 4).

### Fixed
- **A stage Android upload can no longer knock out a prod one that is still
  building.** Play keeps one open "edit" per account, and the publisher opens
  its edit when it resolves the version code, minutes before it uploads the
  bundle. A stage upload that started in those minutes opened a second edit,
  Play invalidated the first, and the prod upload failed with "This Edit has
  been deleted", which is how the first 1.55.0 prod build failed to publish
  (#2505). `android.yml`'s upload job now holds a concurrency group shared by
  stage and main, so an upload waits for the one in progress instead of
  starting beside it; neither is cancelled for the other. A new scripts test
  reads the workflow and fails if the publishing job loses the group, if the
  group comes to vary with the ref, or if it is set to cancel an upload in
  progress.

## [1.55.0] - 2026-11-19

### Added
- Android: **Filter in the compose From picker.** Tapping the From field
  opens your addresses with the keyboard up, and typing narrows them to
  the ones whose address or note contains what you typed; Done picks the
  first. Create new address… stays in the list whatever you type.
- Apple: **Filter for the compose From picker.** The From field opens a
  list of your addresses with a filter field on top, in place of the
  menu it opened before: a popover on iPad, Mac and Vision Pro, a sheet
  on iPhone. Typing narrows the list to the addresses whose address or
  note contains what you typed, Create new address… stays first, and
  favorites stay on top. On the Mac the filter field has focus as the
  list opens, so typing part of an address and pressing Return picks it.

### Fixed
- **A prod Android upload no longer loses to a stage upload that started
  after it.** Stage and main publish to one Play track, and each run took its
  version code, the workflow's run number, when it started. A main run then
  waits for the `gate-prod` approval, so a stage run started meanwhile
  published a higher code first and Play refused the lower one ("does not
  allow any existing users to upgrade"), which is how the 1.54.0 prod build
  failed to publish (#2491). The publisher now runs with
  `ResolutionStrategy.AUTO`: while it builds the bundle it asks Play for the
  highest code on any track and uses that plus one when the run number is not
  above it. A re-run of a failed upload is publishable for the same reason.
  The version code that ships can therefore be above the run number, so the
  upload job's summary now names the code that was published, read from the
  publisher's own output by `publish-play-bundle.py`.

### Security
- **dnspython 2.9.2.** Bumped the bundled `dnspython` in every API Lambda from 2.9.0 to 2.9.2, which fixes excessive memory and CPU use on crafted DNS responses (CVE-2026-128089).
- **dnspython 2.9.2 in the API Lambdas.** Bumps the pinned `dnspython` from 2.9.0 to 2.9.2 in every `lambda/api/*/requirements.txt` to resolve CVE-2026-128089 (excessive memory and CPU use).

## [1.54.0] - 2026-11-16

### Added
- **A version on the synced-settings row, and a write that can say which
  version it was built on.** `set_preferences` counts every write to a
  user's settings, and `get_preferences` and each accepted write answer
  the count as `version`. A request may carry `expectedVersion`: when the
  row has moved on since, nothing is written and the answer is a 409
  holding the row as it is, for the client to merge and send again. A
  request without it is written as before, so builds in the field see no
  change; no client sends it yet. This is the server half of the fix for
  a device putting its older copy of the settings over the account's
  (#2452, #2464). The contract is in `docs/settings-sync.md`.

### Changed
- **Two Apple-client test comments now name the type that owns the member.**
  The mail-event search suite credited the search model to
  `AppState.sharedSearchModel` and called it process-wide, fourteen minutes
  before that model moved to `SceneNavigator` as one per window; the
  session-wiring suite credited `wireSession` to `AppState`, which handed it to
  `SessionManager` two days later, and still described that move as pending.
  Comments only, no code change.

### Fixed
- Android: **Older settings replacing the account's.** Every settings
  change sent the device's whole set of synced settings and the display
  name, so a device that had not seen a change made on another one put
  its older copy back, and a device new to the account whose first sync
  had failed emptied the account's display name, signature and Default
  From with its first change. A device now sends only the settings
  changed on it, sends nothing until it has read the account's, and
  tells the server which version of them it was working from; when
  another device has changed them since, it takes those changes in and
  sends again, and two edits of the flag list on two devices are merged
  (#2452, #2464). A change that could not be sent is kept and goes at
  the next change or launch, where it used to be dropped. And the
  settings on a device belong to one account: when another account signs
  in they start from that account's own, where the flag list, signature,
  Default From and folder filters of the last account used to stay and
  reach the new account's settings (#2471). Against a server that
  predates the version check the app still sends only its own changes.
- Android: **Settings sync stopped by an emptied flag name.** Clearing a
  flag's name in Settings stored the empty name, and the server refuses
  a flag with no name together with everything else in the same request,
  which on Android is every synced setting and the display name. Nothing
  said so, and each later change was lost at the next launch. A signature
  over 2,000 characters or a display name over 100 did the same. The
  flag editor no longer writes an empty name (leaving it with the field
  cleared gives the flag back the name it opened with), names are cut to
  what the server counts rather than at 32 UTF-16 units, the signature
  and the display name are cut to the server's limits when they are
  saved, and a value an older build stored is mended when the app next
  reads it (#2453).
- **A flaky Apple app-layer test of the settings pull at foreground.**
  `AppForegroundTests` waited for the settings sync's edit observer as
  the sign that the session's first pull had gone. Since the sync started
  attaching the observer before that pull, the pull could land inside
  `testReturningToTheForegroundReconcilesThePreferencesOnce` and be
  counted as the foreground's, which failed a stage run of the Mac
  app-layer suite. The setup now waits for the pull's request itself.
  Test only.
- Apple: **No settings sync when the app starts in a compose window.** A
  compose window that the system restored at launch, or opened for a
  `mailto:` link, restored the session without the app's settings, so
  for as long as that process ran nothing was pulled from or pushed to
  the server, even after a main window opened, and a flag added in
  Settings could be dropped from a feed item it was put on. The compose
  window now hands the settings to the session as the main window does,
  and a session that was started without them begins syncing when they
  arrive (#2441).
- Apple: **One device's older settings replacing the account's.** Every
  settings change sent the device's whole set of synced settings, so a
  device that had not yet seen a change made on another one put its
  older copy back: a renamed flag, the signature, a folder's remembered
  filter. On a device new to the account whose first sync had failed,
  the first change (a tap on a folder's Unread pill was enough) emptied
  the account's signature and Default From and reset nine more settings.
  A device now sends only the settings changed on it, sends nothing
  until it has read the account's, and tells the server which version of
  them it was working from; when another device has changed them since,
  it takes those changes in and sends again, and two edits of the flag
  list on two devices are merged (#2452, #2464). Also: a setting changed
  in the moment a session starts is no longer lost, a settings sync is
  no longer held while one change cannot be sent, and a second account
  signed in on the same device no longer sends keys the first one had
  set (#2441, #2451). Needs the server from this release's API change to
  check versions; against an older server the device still sends only
  its own changes. Devices on 1.53.0 or older keep the old behaviour
  until they update.
- **Flaky article back-and-forward tests.** `ArticleHistoryRestoreTests`
  went back and then toggled the reader as soon as the restored page read
  as on screen, but the article view's coordinator only then asks that page
  what it is, and its answer sets the toggle. On a loaded CI runner the
  toggle landed before the answer and was overwritten by it, so the page
  never changed and the next two waits ran out (#2430). The tests now wait
  for the coordinator's report of the restored page before going on, and a
  step whose wait runs out stops the test instead of failing the steps
  after it.
- **A Default From address over 100 characters refused with the device's
  whole settings map.** `set_preferences` held the Default From address
  to the display name's bound of 100 code points, though an account can
  hold a longer address and an app can pick it; every settings push from
  that device was then answered 400. The address has its own bound now,
  320 code points, the longest address SMTP's limits allow (#2451).
- **Kit simulator test jobs failing before any test ran.** `apple.yml`'s
  "Test CabalmailKit (iOS)" job now and then failed about 13 minutes in with
  "The test runner hung before establishing connection", having run
  nothing, which turned `apple-gate` red and, on a `stage` or `main` push,
  skipped the TestFlight uploads (#2436). xcodebuild boots a new simulator
  only when testing starts, and that first boot keeps the three-core runner
  saturated for minutes, so the suite's bare `xctest` runner was sometimes
  refused by the device's service hub three times running. The Kit
  simulator legs now run their test command once more when exactly that
  happened. `runner-hung-before-tests.py` accepts only that error with no
  test started, so a run that produced a result is never repeated, and
  `xcodebuild-test.sh` never tries a third time and leaves a warning
  annotation on a run that retried.
- **Reads of the settings row that could miss a write made a moment
  earlier.** `get_preferences`, and the flag-list checks in `set_flag`
  and `rss_set_item_state`, read the row with an eventually consistent
  read, while the Apple apps read straight after they write: a settings
  pull right after a push, and a flag put on a feed item right after the
  push that created it. A read of the older row could put the older
  settings back, or refuse the flag a second time. All three now read
  consistently (#2442).
- **Reconfigure messages arriving back to back can no longer stop
  sendmail on a mail tier.** `reconfigure.sh` restarts sendmail by
  killing it, a pass takes about five seconds, and supervisord counts an
  exit within five seconds of a start as a failed start and gives up
  after four in a row. Stage logged three in a row three times; prod's
  closest calls cleared the five seconds by 25 ms, in trains of up to
  ten restarts set off by rule saves. Two changes: the script now waits
  until the sendmail supervisord started has been up 15 seconds before
  killing it, so a kill can never be a failed start; and a pass started
  by a queue message restarts sendmail only when a file sendmail reads
  has changed since it started, which a rule save, a flag change or a
  confirmed address never does. The 15-minute fallback pass restarts
  sendmail regardless, as before (#2450).
- **A mail tier left without sendmail is now replaced.** supervisord
  stops restarting a program that exits within five seconds of its start
  four times running, and `reconfigure.sh` restarts sendmail by killing
  it, so reconfigure messages arriving back to back could leave a tier
  with no sendmail at all. Nothing would have noticed on the IMAP tier,
  whose health check looked at Dovecot's port only, or on smtp-out,
  whose check looked at the submission ports. Both container health
  checks now also look for a sendmail process, so ECS replaces such a
  task; on the IMAP tier that part waits until sendmail's startup
  preparation has finished, so a deploy goes healthy as soon as before.
  The trains themselves are not prevented by this change (#2450).

## [1.53.0] - 2026-11-13

### Added
- Apple: **Filter a list by any of your flags.** With a flag of your own
  in Settings > Flags, a tap or a click on the Flagged pill above a
  folder's messages or a feed's items now opens a menu: every flag, Any
  flag, and Clear filter. Choosing a flag shows only what carries it, and
  the pill takes that flag's name and count. Any flag shows everything
  that is flagged, including what still carries a flag you deleted. A
  flag of your own, or Any flag, lasts until you move to another folder
  or feed, or quit the app, and the list then reopens as it was; the
  built-in flag's row is remembered for the folder or feed, as the
  Flagged pill always was, and Clear filter shows everything. With only
  the built-in flag the pill is the toggle it was. When one of your own
  flags, or Any flag, is on none of a folder's messages, its list now
  says so.

### Fixed
- Apple: **A flag created offline is kept.** A change in Settings that
  the app could not send, a new or deleted flag among them, is now sent
  again when the connection returns, when the app comes back to the
  front, and at the next launch, even if you quit the app first. Before,
  it waited for your next change to a setting, and a relaunch could undo
  it. A feed item given a new flag before the server had it lost the
  flag again, with no message, once the connection returned; now the app
  sends the new flag first and the item keeps it.
- **No more sendmail restart on the IMAP tier for a settings change that
  adds or deletes no flag.** Once an account had a flag list, nearly
  every settings change made in an Apple or Android app (a theme, a mail
  folder's Unread pill) carried that list, and `set_preferences` told the
  IMAP tier to recompile the mail rules whether or not the list had
  changed; a recompile ends by restarting sendmail. It now does so only
  when a flag of the user's own is added or deleted, the one change to
  the list the rule compiler reads (#2450).
- Apple: **Flag names and signatures the server takes.** A flag's name
  is cut where the server cuts it, which for emoji and some accented
  letters is fewer than 32 characters, and the signature is cut at 2,000.
  A flag's name can no longer be left empty: leaving its editor with the
  name cleared gives the flag back the name it had when the editor
  opened, or the newer one if the flag was reset or renamed on another
  device in the meantime. A name or signature already stored that the
  server would refuse is mended at the next launch, an empty name
  becoming "New flag", or "Flagged" on the built-in flag. Before, the
  server refused every change in Settings from a device holding one,
  with no message.

## [1.52.0] - 2026-11-12

### Added
- Apple: **Custom flags on feed items.** Any flag in Settings > Flags can
  now be set on a feed item: from the Flags menu on the item's row, and
  from the reader's Flag button (its arrow on the Mac; touch and hold it
  elsewhere). A feed row shows a dot for each of the item's flags and the
  reader names them under the title, as for a message. The feed swipe,
  Shift-Command-8 and the reader's Flag button now set and clear the
  default flag, the first flag in the list, as mail's do. A flag set
  offline is sent when the connection returns, and flags follow the item
  to your other devices. The Flagged pill still finds the built-in flag
  only.
- **Search by any flag.** `/search_envelopes` takes an optional
  `any_flag`: only messages that carry the system flag or one of the flag
  palette's twenty keyword slots match. It goes to IMAP as one `OR` over
  `FLAGGED` and each slot's `KEYWORD`, beside the other filters, in one
  folder or across all of them. The palette is not consulted, so a
  message still carrying a deleted flag's slot is found, and a keyword
  the API never stores (`$Forwarded`, `NonJunk`) is not a flag. No client
  sends it yet, and a search without it is unchanged. Third server PR of
  cross-media Phase 2 (`docs/1.x/cross-media-ux-plan.md`), for the "Any
  flag" row of the per-flag filter on the mail list.

### Changed
- **Five Apple-client comments now name identifiers that exist.** The Message
  menu's availability tests cited `shortcutTargetUIDs` at two sites, renamed to
  `shortcutTargetRefs` when the selection moved to `MessageRef`; the
  content-column policy tests cited `MailRootView.contentColumn`, deleted when
  the layout shells replaced that view, instead of `MailContentColumn`; the
  search filters mirrored a React `this_folder_only` key the webmail has never
  had, rather than its `thisFolderOnly` state; and the swipe-action row cited a
  planning-note slug for the virtualized list. Comments only, no code change.

### Removed
- Android: **Enabled switch on custom flags.** A flag of your own is in
  the list under Settings > Flags or it is deleted; it can no longer be
  switched off. A flag that was switched off is back in the flag menus
  and the rule editor. The first flag in the list is the default flag,
  the one the swipe, the star button and Ctrl+Shift+L set, and there is
  always one. To retire a flag, delete it: messages that carry it keep
  the tag, shown by its slot id, until you remove it. The app no longer
  writes `enabled` with the flag list, so a flag switched off in an
  older build comes back on there after the next settings change made
  in this one.
- Apple: **Enabled switch on custom flags.** A flag of your own is in
  Settings > Flags or it is deleted; it can no longer be switched off. A
  flag that was switched off is offered in the flag menus again, and the
  default flag is the first flag in the list, whichever that is. To
  retire a flag, delete it: messages that carry it keep the tag, shown
  by its slot id, until you take it off. Until the Android app catches
  up, a flag switched off there comes back on after the next settings
  change made on an Apple device.

## [1.51.0] - 2026-11-11

### Added
- **CabalmailKit: custom flags on feed items.** A feed item now carries
  the custom flags the server holds for it (`RssItem.flags`, palette
  slots as on mail), and `RssSyncEngine.setFlag` sets or clears one. The
  feed store moves to schema 7 for them, and the first sync after the
  upgrade pulls each feed's state rows again, so a flag another device
  set earlier arrives. A change made offline waits in the queue per item
  and slot, the latest for each, and is sent as an add or a remove of
  that one slot, so two devices that change different flags of one item
  both take effect, and what the server reports never overwrites a slot
  whose change is still queued. An add the server refuses, because the
  flag was disabled or deleted on another device, is dropped and taken
  off the item instead of holding every later change behind it. A build
  from 1.50.0 on that meets a schema 7 file sets it aside, and its unsent
  flag changes come back when a newer build returns. `SearchQuery` gains
  `keyword`, one custom flag to narrow a mail search to. No screen uses
  either yet. Kit half of cross-media Phase 2
  (`docs/1.x/cross-media-ux-plan.md`).

### Changed
- **A flag is in the palette or it is not.** `/set_flag`,
  `/rss_set_item_state` and the mail-rules compiler no longer read an
  entry's `enabled`. A custom flag whose entry is stored as disabled can
  be added to a message or a feed item, and a rule that sets it runs
  instead of being skipped. A slot that is not in the palette is refused
  as before (`flag_not_in_palette`), so a deleted flag still cannot be
  added and still skips its rules. This is the server's part of taking
  the Enabled switch off custom flags; the clients follow.

### Deprecated
- **`enabled` on a flag palette entry.** `/set_preferences` still accepts
  and stores the field on an entry of the `flag_palette` preference, and
  nothing reads it any more. It stops being accepted in 2.0.0: from then
  an entry that carries it is refused, and the settings push with it.
  Clients should send entries as `{slot, label, color}`.
  `docs/compatibility.md` lists it under "Current deprecations", and
  `docs/2.x/flag-palette-enabled-removal.md` is the plan for the removal.

## [1.50.0] - 2026-11-11

### Changed
- **SQLite foundation for the Apple stores.** `SQLiteDatabase` moved from
  the feed code to the Kit's `Persistence/` folder and gained a write
  transaction (`BEGIN IMMEDIATE`, rolled back on a throw), a schema
  migration runner keyed on `user_version`, BLOB binds and a `user_version`
  read and write that throw instead of swallowing a failure. The feed
  store runs on them with its schema unchanged, and a SQLite failure now
  reaches its callers as `CabalmailError.storage`. Debug builds take
  `-CabalmailFailNextWrite <table>`, which fails the next write to that
  table once, so a failed write can be shown live.

### Fixed
- Apple: **Unsent feed marks outlive a feed store that cannot be opened.**
  A feed store that was damaged, or was written by a newer build than
  the one installed, used to be deleted, and with it any read and flag
  marks that had not reached the server. It is now set aside, and the
  next build that can read it sends those marks. Signing out still
  removes everything, the set-aside copies included, and its wipe of the
  feed store now happens all at once or not at all.

## [1.49.0] - 2026-11-11

### Added
- **Custom flags on feed items, server side.** `/rss_set_item_state`
  accepts `add_flags` and `remove_flags` per item: lists of the flag
  palette's keyword slots (`cabal-flag-01` .. `cabal-flag-20`), kept as a
  string set on the item's state row and changed one slot at a time, so
  two devices that change different flags of one item both take effect.
  Adding needs a slot the palette enables; removing does not, so a
  retired flag can still be cleared. A slot in both lists, the system
  flag (on a feed item that is `is_favorite`), or anything else that is
  not a slot is refused before anything is written. Items and state-sync
  rows from `/rss_list_items` and `/rss_get_item` carry `flags`, a sorted
  list. No client sends or reads them yet, and a request without the new
  fields is handled as before. First server PR of cross-media Phase 2
  (`docs/1.x/cross-media-ux-plan.md`).
- **Search by custom flag.** `/search_envelopes` takes an optional
  `keyword`: one of the flag palette's keyword slots (`cabal-flag-01` ..
  `cabal-flag-20`), sent to IMAP as a `KEYWORD` criterion beside the
  other filters, in one folder or across all of them. Anything that is
  not a slot is a 400 before an IMAP session opens. The palette is not
  consulted, so the messages of a disabled or deleted flag can still be
  found. No client sends it yet, and a search without it is unchanged.
  Second server PR of cross-media Phase 2
  (`docs/1.x/cross-media-ux-plan.md`), for the per-flag filter on the
  mail list.

## [1.48.0] - 2026-11-11

### Added
- **Android kit model for the system flag's palette entry.** `FlagPalette`
  in `android/kit` learns the `\Flagged` entry the server accepts since
  1.46.0, as CabalmailKit did in 1.47.0: the effective palette (the
  stored one, with a default "Flagged" entry supplied first when it has
  none), the default flag (the first enabled entry), the rule that stores
  the entry only once the user has changed it, "reset to default", and
  message slots in palette order with the system flag included.
  `MAX_ENTRIES` becomes 21; the keyword slots stay 20. Nothing in the app
  uses it yet, so nothing a user sees changes. Second phase of the
  unified-flags plan (`docs/1.x/unified-flags-plan.md`), Android half,
  and the first PR of android-parity.md leg L1.

### Changed
- Android: **One flags list.** The built-in flag is now an entry in
  Settings > Flags: first in the list, and named "Flagged" until you
  rename it. It can be renamed, recolored and moved like a flag you
  added; it cannot be switched off, and where those offer Delete flag it
  offers Reset to default. A flagged message shows a dot in that entry's
  color on its row and a named chip in the reader, in the same order as
  the list, in place of the star; search results show the dots too. A
  flagged feed item shows the same dot beside its date instead of a star
  at the row's edge. The first enabled flag in the list is the default
  flag, marked Default once there is a second one: the flag swipe, the
  star button in the reader, the selection bar's flag items, a search
  result's long-press and Ctrl+Shift+L set and clear it, and take its
  name and color once it is anything but the built-in flag under its
  original name. Make default in a flag's dialog moves it to the top.
  The flag menus on a message list every flag, the built-in one
  included; the Flagged pills and the search filter take the built-in
  flag's name; and the rule editor lists the built-in flag with the
  others. Feed items keep the one flag they have, under its name and
  color.

## [1.47.0] - 2026-11-10

### Changed
- Apple: **One flags list.** The built-in flag is now an entry in
  Settings > Flags: first in the list, and named "Flagged" until you
  rename it. It can be renamed, recolored and moved like a flag you
  added; it cannot be switched off, and where those offer Delete it
  offers Reset to Default. A flagged message shows a dot in that entry's
  color on its row and a named chip in the reader, in the same order as
  the list, in place of the separate flag glyph. A flagged feed item
  shows the same dot beside its date instead of a large flag at the
  row's edge. The first enabled flag in the list is the default flag,
  marked Default once there is a second one: the flag swipe, the Flag
  button in the reader and the bulk bar, the first item of the message
  menus and the flag shortcuts (Shift-Command-8 in the list,
  Shift-Command-L in the reader) set and clear it, and take its name
  and color once it is anything but the built-in flag under its
  original name. On the Mac the Message and Feeds menus name the flag
  their item sets, and show Shift-Command-8 beside whichever of the two
  is in front. Make Default in a flag's menu moves it to the top. The
  Flags menus list every flag, the built-in one included; the Flagged
  pills and the search filter take the built-in flag's name; and the
  rule editor lists the built-in flag with the others. Feed items keep
  the one flag they have, under its name and color.

## [1.46.0] - 2026-11-10

### Added
- **Kit model for the system flag's palette entry.** `FlagPalette` in
  CabalmailKit learns the `\Flagged` entry the server now accepts: the
  effective palette (the stored one, with a default "Flagged" entry
  supplied first when it has none), the default flag (the first enabled
  entry), the rule that stores the entry only once the user has changed
  it, "reset to default", and message slots in palette order with the
  system flag included. `maxEntries` becomes 21. Nothing in the apps uses
  it yet, so nothing a user sees changes; Settings > Flags still counts
  the 20 flags a user can add. Second phase of the unified-flags plan
  (`docs/1.x/unified-flags-plan.md`), Apple half.
- **Flag palette entry for the system flag.** `set_preferences` accepts a
  `\Flagged` entry in `flag_palette` beside the 20 keyword slots, so a
  palette holds up to 21 entries and the system flag can carry a label, a
  colour, a position and an enabled state like any other. The entry
  decorates the flag and gates nothing: `set_flag`, the rule compiler and
  every shipped client behave as before, and no client writes it yet. The
  palette validator gets its first unit tests. First phase of the
  unified-flags plan (`docs/1.x/unified-flags-plan.md`).

## [1.45.0] - 2026-11-09

### Added
- Apple: **Text sizes on the Mac.** macOS has no Dynamic Type, so
  Settings > Appearance now has two sizes, each from Extra Small to Extra
  Large with Medium the size from before. Message text scales message
  bodies (HTML and plain text), feed articles in reader styling, and the
  composer; View > Larger Message Text (⌘+), Smaller Message Text (⌘−)
  and Default Message Text Size (⌘0) change it from any window. Interface
  text scales the app's own text everywhere else, each style keeping its
  size relative to the others: lists, the sidebar's folders and feeds,
  form headers and footers in their own styles, buttons and other
  controls (through the control size), with the message list's rows
  growing to fit; menus and the toolbar stay the system's. Both are kept
  on the device rather than synced with the account (`AppTextSize`,
  `appFont`, `appFontWhenScaled`; the `raw_text_style_font` and
  `string_titled_section` SwiftLint rules keep the unscaled forms out).

### Changed
- Apple: **More room for search above the Mac message list.** The
  Addresses (`@`) button moved to the trailing edge of the window toolbar,
  past a flexible space after the reader's buttons and beside the panel it
  opens; each reader, and both empty-reader placeholders, draws it as its
  last item. The mail and feed lists lose their Reload button (Mailbox >
  Refresh and Feeds > Refresh Feeds remain), so the search field keeps a
  usable width in a narrower list column. iPad is unchanged.

## [1.44.2] - 2026-11-08

### Fixed
- Apple: **Going back to the folder list no longer freezes the app.** On
  iPhone, tapping back from a folder's messages to a Folders list too short
  to fill the screen could hang the app until iOS killed it. The extra room
  the list keeps below its rows so a push can tuck the filter field away was
  recomputed from scroll measurements one step out of date, and under the
  back navigation it chased itself forever; it is now worked out once the
  list's layout has settled. The Feeds list, which keeps the same room,
  gets the same fix.
- Apple: **Address rows swipe under a finger on a touch Mac.** A finger's
  swipe on an address row revealed nothing, though the trackpad's
  two-finger swipe did: the row's tap-to-copy was a `Button` filling the
  row, which kept the finger's swipe from the swipe actions. A tap gesture
  now copies (`rowTapAction`), and the row still reads to VoiceOver as one
  button whose activate copies. `RowTapActionTests` drives a click and an
  accessibility press through such a row in a `List`.

## [1.44.1] - 2026-11-07

### Added
- **`make apple-sim`: one-command simulator run.** `scripts/run-sim.sh`
  finds or creates a simulator of the requested device type (default
  iPhone Duo; `DEVICE=` picks another) on the newest iOS runtime that
  supports it, boots it, opens the simulator window (Simulator.app, or
  Xcode 27's DeviceHub), builds and installs a sign-in-capable app with
  `apple/scripts/build-sim.sh`, and launches it. The simulator is reused
  between runs, so its keychain and sign-in persist.

### Fixed
- Apple: **Dragging one message onto a folder moves it again.** Since
  1.41.0 a single message dragged onto a sidebar folder on the Mac was
  accepted, the folder highlighted, and nothing moved; dragging several
  worked. A folder now moves the dragged message even when the drop hands
  it only the message's `.eml` file.
- Apple: **Swipe actions on messages under a finger on the Mac.** On the
  touchscreen MacBook Pro a finger's swipe on a message row revealed
  nothing, while feed rows and a trackpad's two-finger swipe worked.
  Message rows now answer a finger with the same reveal the iPad draws for
  a trackpad: the edge's action slides out at once, runs on a tap, and a
  long swipe runs it outright, while one finger still scrolls the list.
- Apple: **Matching Expand/Collapse All buttons in the sidebar.** On the Mac
  and iPad sidebars the Mail section's filter pills and Expand all /
  Collapse all buttons are now the section's first row, as the Feeds
  section's are, so the two sets share one size, color and inset instead of
  the mail set sitting above the list in smaller, dimmer chrome.

## [1.44.0] - 2026-11-06

### Added
- Android: **Resizable mail and feed columns.** On a tablet, foldable or
  landscape phone, drag the handle on the folder (or feed) pane's edge or
  the one between the list and the reader to resize the columns. Each
  width is remembered per install and per screen, and is clamped to the
  window it lands in rather than lost: the folder pane stays at least
  160dp and the list and reader at least 220dp, and a narrower window
  (portrait, a smaller fold) shrinks the panes without overwriting the
  width the user chose. Both handles take a mouse or trackpad with a
  resize cursor, and the folder handle offers TalkBack widen / narrow
  actions.

### Changed
- Android: **Unread and Flagged pills as toggles.** The message list and
  the feed item list drop their All pill. Unread and Flagged now toggle:
  tap the lit pill to turn it off and show everything, or tap the other to
  switch to it.
- Apple: **Unread and Flagged pills as toggles.** The message list and the
  feed item list drop their All pill. Unread and Flagged now toggle: tap
  the lit pill to turn it off and show everything, or tap the other to
  switch to it. The pill each folder or feed opens on is unchanged.

### Fixed
- Apple: **Pushing up tucks the filter field away again.** On iPhone, the
  Folders and Feeds lists' filter field, once pulled into view, stayed
  until you changed tabs whenever the list was too short to fill the
  screen; a push back up now hides it, as it does on a long list.

## [1.43.0] - 2026-11-05

### Added
- Apple: **Swipe back and forward in Mac feed articles.** A two-finger
  trackpad swipe now goes back and forward between pages in the feed
  article view, as an edge swipe already did on iPhone and iPad. Swiping
  back from a link followed out of reader mode returns to the reader.
- Apple: **Pinch to zoom in the Mac readers.** A trackpad pinch now zooms an
  HTML message body and a feed article, on the publisher's page and in
  reader mode alike, as it already did on iPhone and iPad. Each new message
  opens at its normal size.

### Changed
- Apple: **Addresses as one list with a Favorites pill.** The address list
  drops its separate Favorites and All addresses sections, which listed each
  favorite twice, for a single list under the same filter-pill row the
  folder and feed sidebars use, drawn over the tab's brand wash as theirs
  are. The Favorites pill is sticky per device and shared by every address
  list; when it hides everything the filter would otherwise show, the list
  offers a one-tap way back to all addresses.
- Apple: **Mail tab opens on the folder list when there's nothing to
  resume.** On iPhone and in narrow iPad windows, where the Mail tab shows
  one column at a time, a launch with no saved folder, window route or deep
  link to follow now leaves you on the folder list instead of opening
  INBOX's messages. The wide split, which shows both, still lands on INBOX.
- Apple: **Sidebar color wash on every compact tab.** On iPhone, each tab's
  root screen headed by the Cabalmail mark — Feeds, Addresses, Settings and
  Search, not only Mail's folder list — now sits over the same swatch-color
  wash as the sidebar, so the mark and the wash always travel together.

### Fixed
- Apple: **Reader toggle after going back in a feed article.** Going back
  from a page opened by a link in the article's reader view brought the
  reader view back, but the toggle read "original" and the next tap changed
  nothing; going back from a link in the publisher's layout could make a
  later toggle load the linked page in place of the article. The article
  view now reads the page back or forward puts on screen, and the toggle
  follows it.
- Apple: **Easier-to-hit formatting buttons.** The composer's formatting
  toolbar took taps only on each button's glyph (about 8 x 10 pt for Bold).
  Each button now answers across the gap around it, a 28 x 32 pt target,
  with nothing on the bar moved or resized.
- Apple: **Easier-to-hit small buttons.** A toast's close button (10 x 10 pt)
  and its action, the unsubscribed-folder banner's refresh button and a
  recipient field's Contacts button took taps only on their glyph. Each now
  answers in the padding around it, a target two to three times wider and
  taller, with every banner and row staying the size it was.

## [1.42.2] - 2026-11-04

### Changed
- **CI Node runtime 22 → 26.** The `lint.yml`, `android.yml` and
  `extensions.yml` jobs now run on Node 26 (Active LTS) instead of Node 22,
  which enters maintenance. The webmail's deploy build in `app.yml` and the
  `apple.yml` jobs that vendor marked and turndown from `react/admin`, which
  used the runner image's default Node, are now pinned to Node 26 too.
- **Lambda zips build on arm64 runners.** `app.yml`'s `lambda-api` and
  `lambda-counter` jobs moved from `ubuntu-latest` to `ubuntu-24.04-arm`,
  matching the arm64 functions they build, so a dependency with compiled
  code installs the wheels for the processor that runs it. Every current
  dependency is pure Python, so the code in the zips is unchanged. The
  five functions whose dependencies ship console scripts (`rsa`,
  `publicsuffixlist`) redeployed once, because pip writes the build
  interpreter's path into those unused `bin/` launchers. `fetch_bimi`, the
  one x86_64 function, now fails its build if its dependencies include
  compiled code.

### Security
- **Dependabot high-severity fixes.** Bumped `follow-redirects` to 1.16.2
  (CVE-2026-116689) in the React lockfile and `pyasn1` to 0.6.5
  (CVE-2026-119194 through CVE-2026-119197) in the push_dispatch Lambda
  requirements.
- **follow-redirects 1.16.2.** Resolves CVE-2026-116689 (cross-realm
  sensitive headers dropped, custom credentials following redirects) in the
  React admin app's lockfile.
- **pyasn1 0.6.5.** Resolves CVE-2026-119194, CVE-2026-119195,
  CVE-2026-119196 and CVE-2026-119197 (quadratic-complexity decoding denial
  of service) in the `push_dispatch` Lambda, where it is a dependency of
  `rsa`.

## [1.42.1] - 2026-11-01

### Changed
- **Apple CI's Xcode-selection comment no longer lists versions.** The
  `XCODE_VERSION` comment in `apple.yml` had fallen behind the `xcode-27`
  runner image: it still named 27.0 as the default and said `latest-stable`
  skips pre-release Xcodes, when it also picks release candidates. It now
  describes how the selection behaves, where a run's log records the image
  and Xcode it used, and which runner-images readme lists what is installed.
- **API Gateway's logging role grants log-group actions on log-group
  ARNs.** CloudWatch Logs stops honouring a log-stream ARN for log-group
  actions on 2027-04-26, and `cabal_cloudwatch_role` granted
  `CreateLogGroup`, `DescribeLogStreams` and `FilterLogEvents` only through
  `log-group:*:*`. Its policy is now two statements: those actions on
  `log-group:*`, and the stream actions (`CreateLogStream`,
  `PutLogEvents`, `GetLogEvents`) on the stream ARN as before. A scan of
  every IAM policy in the stage and prod accounts found no other statement
  the change affects.

### Security
- **dnspython 2.9.0 in the API Lambdas.** Bumps the pinned `dnspython` from 2.3.0 to 2.9.0 in every `lambda/api/*/requirements.txt` to resolve CVE-2026-114605 (excessive CPU use in `dns.name.from_wire_parser()`).

## [1.42.0] - 2026-11-01

### Added
- Apple: **Compose in laptop pose.** On an iPhone Duo folded like a
  laptop, the message you're writing sits above the fold and From, To,
  Cc, Bcc, Subject and the attachments below it. While the keyboard is
  down, Cancel, Attach, Edit Message, Open in New Window and Send sit in
  a bar at the bottom and the formatting controls fold away; Edit
  Message puts the caret back where it was. While you type, Cancel,
  Attach and Send move back to the top bar. Other devices and poses are
  unchanged.
- Apple: **Previous and Next in the feed reader's View menu.** On an
  iPhone Duo open upright or folded like a laptop, and on iPad in
  portrait on iPadOS 27 and later, the View menu under an article opens
  the item above or below it in the list, from a row nearest the menu's
  button, and dims at either end of the list.
- Apple: **A Message menu under a message in a tall window.** On an
  iPhone Duo open upright or folded like a laptop, and on iPad in
  portrait on iPadOS 27 and later, the menu on the bar under the message
  is now the Message menu: Previous and Next, which open the message
  above or below in the list, Show Remote Content, the message's
  attachments, its addresses with their actions (your own address first,
  its Revoke one level down), Move to Folder, Display (Reader View and
  Plain Text) and More (View Source, View Headers and Print). It opens up
  from the bar, so in laptop pose none of them needs a tap above the
  fold.

### Changed
- **Reader attachments open through one presenter.** The chips under a
  message's header ask the reader's attachment presenter
  (`presentsAttachments()`, a `Platform/` adapter) to open a file,
  ready for the Message menu's Attachments submenu to share it; the
  strip drops its six platform conditionals, and which attachments open
  as an invitation is a tested rule (`AttachmentOpenRoute`).
- **Live-editor tests skip a visionOS editor that never loads.** The
  text-size and caret tests skip, rather than fail, on visionOS when the
  simulator's WebKit never finishes loading the editor page (#2252),
  which turned stage runs red at random; on every other platform it is
  still a failure.

## [1.41.0] - 2026-10-31

### Added
- Apple: **Drop files and images into a message.** On iPhone, iPad
  and iPhone Duo, files and messages dropped onto a message being
  written become attachments: onto the From, recipient or subject row,
  an attachment, or the message body. On the Mac, the message body takes
  them the same way. An image dropped or pasted onto the Rich Text body
  shows there, where it was dropped, and goes inline in the sent
  message (a photo the recipient's mail app may not show, such as HEIC,
  as JPEG); elsewhere it is attached. Replies, forwards and resumed
  drafts keep the inline images their body shows. Files can come from
  Files, Photos or another app beside Cabalmail, or, as an .eml, from a
  Cabalmail message list in another window. Send waits for a dropped
  item the composer is still reading. Text dropped onto a field still
  lands in it, and text or a formatted selection dropped onto the body
  is still inserted. The Rich Text body takes files up to 50 MB, and
  several messages dragged onto it together get a note to drag them one
  at a time.
- Apple: **Feed articles get page buttons in a tall window.** On an iPhone
  Duo open upright and on iPad in portrait on iPadOS 27 and later, the
  feed reader's actions move to a bar under the article: Flag, Read, Page
  Up, Page Down, View and Compose. Page Up and Page Down move the feed's
  text or the publisher's page by most of a screen. Elsewhere at regular
  width (wide windows, and every iPad window before iPadOS 27) the feed's
  text now stops just above the bottom edge instead of running under it.
- **Inline images in composed mail.** `/send` and `/save_draft` take an
  optional `content_id` on an attachment. An image the HTML body shows
  as `<img src="cid:<id>">` goes beside the HTML in a
  `multipart/related` part with that Content-ID instead of being
  attached. Anything that can't go inline (an id a reader couldn't
  fetch or the header couldn't carry as written, a non-image, an id the
  HTML doesn't show, a text-only body, a repeated id) is attached as
  before, and a request without the field composes exactly as before.
- Apple: **Laptop pose puts the list below the fold.** On an iPhone
  Duo folded like a laptop, the message fills the upper half and the list,
  with its bar, sits in a panel below the fold, above the message's
  actions. The list keeps its place, its selection and its checked rows
  as it moves in and out of the panel, and the message doesn't reload.
  Feeds works the same way: the article above the fold and the item list
  below, which keeps its loaded items, filter and place without
  reloading. The panel's bar has Settings beside the folder button, and
  its Addresses button turns the panel into your address list, with the
  message covered until you go back to the list; addresses open in the
  inspector as you unfold.
- Apple: **Page buttons and Compose under a message in a tall window.** On
  an iPhone Duo open upright or folded like a laptop, and on iPad in
  portrait on iPadOS 27 and later, the bar under the message carries
  Reply, Archive or Delete, Flag, Read, Page Up, Page Down, More and
  Compose. Page Up and Page Down move the message by most of a screen;
  Show Remote Content and Reader View move into More. Edit Draft's
  button is now a pencil, so it doesn't look like Compose.

### Changed
- Apple: **Messages drag out of the list on iPhone.** On iOS 27, a
  message row in the phone layout (an iPhone, an iPhone Duo's outer
  display or a Split View half of its inner one, and a narrow iPad
  window) can be dragged out of the app as an .eml file, as it already
  could on iPad and the Mac (#1681). A held press still opens the row's
  menu; a held press that moves lifts the message instead. Earlier iOS
  releases keep the phone layout's rows still, as before.
- **The iPhone Duo CI leg is required where it runs.** `ios-duo-test`,
  the one Apple leg that runs the iOS 27.1 code on a Duo simulator, now
  fails `apple-gate` and holds the stage uploads when it goes red, after
  46 green runs as an advisory leg. It still runs only on stage pushes,
  manual runs and PRs whose branch name contains `duo`, and its skip
  elsewhere counts as a pass.
- Apple: **The empty reader gives the folder's unread count.** With no
  message open beside the list, on iPhone Duo open, iPad and the Mac,
  the reader says how many messages in the folder are unread, rather
  than only asking you to pick one.
- Apple: **The list floats over the message in a tall window.** On an
  iPhone Duo open upright and on iPad in portrait, the message takes the
  window's full width and the list slides over it: shown first when
  nothing is open, brought back by the reader's back button or a swipe
  from the leading edge, and put away by a tap on the message. Wide
  windows keep the list and the message side by side.
- Apple: **Sheets sit by the window's shape.** On an iPhone Duo held
  wide and on iPad in landscape, Cabalmail's sheets (Move, Filters, New
  Folder, New Address, Settings, Source, an invitation, the contact
  picker and the feed sheets) open on the trailing side, as compose
  does, leaving the list in view. In laptop pose on the Duo they take
  only the half below the fold.

### Fixed
- Apple: **Address lists stay in step.** A favorite, suspension,
  revocation or new address now shows in every address list, in the same
  window or another, without closing and reopening them, whether it was
  made in a list, from a message's address menu, from compose's New
  Address or with the Create Address shortcuts. Starring then quickly
  unstarring an address no longer brings the star back when the first
  change lands.
- Apple: **Edit Draft keeps the draft's attachments.** Resuming a draft
  from the Drafts folder brings its attachments back into the composer.
  They were left out, and the first autosave then replaced the server
  copy with one that had none.
- Apple: **Edit Draft keeps one signature.** Resuming a draft from the
  Drafts folder added the signature again, above the one the draft was
  written with.
- Apple: **A closed compose window in Split View lets go.** On iPhone
  Duo with Cabalmail in both halves of Split View, a compose window
  kept showing its message after Send, Save Draft or Discard, since the
  system keeps such a window on screen. It now says the message is
  closed.

## [1.40.0] - 2026-10-29

### Added
- **An advisory iPhone Duo leg in the Apple CI.** `apple.yml`'s new
  `ios-duo-test` job runs the iOS-hosted app-layer suite on an iPhone Duo
  simulator, the one leg that executes code behind
  `#available(iOS 27.1, *)`: every other iOS leg runs on the iOS 27.0
  runtime. The runner image's iOS 27.1 runtime supports only the Duo, so
  `resolve-sim-destination.sh` finds it by the "iPhone Duo" prefix with no
  download. It runs on stage pushes, manual runs and PRs whose branch name
  contains `duo`, with `continue-on-error` and outside `apple-gate` and
  `approval`, so a red leg blocks no merge and no upload. It cannot fold:
  no command changes the simulator's posture.
- **iPhone Duo fold adapter in the Apple app layer.** A main window now
  publishes its fold (`\.foldState`: none, a vertical crease in book pose
  or a horizontal one in laptop pose, in the window's own coordinates)
  from the iOS 27.1 reserved-region and hinge APIs, behind the
  SwiftUICore 8.0.85 guard in `Platform/FoldGeometry.swift`. A reading
  counts only once two layout passes agree, and a fold holds while the
  hinge moves, ending on a fully open hinge, after 0.6 s at rest with no
  region, or when the window changes size. `onFoldPiecesChange(_:)` gives
  a view its bounds less the crease. Nothing reads it yet, so nothing
  changes on screen; the Duo columns, toasts, reader bar and crease
  margins build on it. The iOS-hosted suite fails if CI's Xcode stops
  compiling the guarded code (`FoldAPICompiledTests`).

### Changed
- Apple: **Toasts and banners stay off the iPhone Duo's fold.** In book
  pose a toast now sits in the half of the window of the column that
  raised it, the reader's for the reader's own and for those that belong
  to the window (offline, a failed send, Resume), instead of across the
  crease. In laptop pose anything with a button or a close button stays
  below the fold and the offline banner sits above it. A toast records the
  window and column that raised it (`Toast.Origin`), and the placement is
  a pure rule over the window's bounds less the fold
  (`StatusBannerPlacement.slot(in:column:hasControls:)`). Nothing moves
  without a fold.
- Apple: **Compose as a sheet on iPad and iPhone Duo.** New Message,
  Reply, Reply All, Forward, Edit Draft and mailto links now open a
  sheet over the window they came from on every iPhone, iPad and iPhone
  Duo, instead of a separate window on iPad and the open Duo. In a wide
  window the sheet sits on the trailing side; in book pose it keeps to
  the trailing page, and its discard question is an alert. Where the
  window's bars are a side strip, as on the Duo, Cancel and Send are
  symbols in the sheet's strip, which stays in reach while typing and,
  in book pose, sits at the outer edge, away from the crease; the form
  there starts past the crease's 44 pt keep-out. It can no longer be
  swiped away, which used to drop the draft without asking: Cancel asks
  whether to keep it. While a reply is up, keyboard shortcuts and
  notification taps leave the message behind it alone, and a mailto
  waits for the reply to close. The Mac and visionOS still open a
  compose window. On an iPad, or an open iPhone Duo, Open in New Window
  in the sheet moves the draft to a compose window of its own, with its
  rich text, attachments and saved copy; if the window doesn't open, the
  sheet stays as it was and says so. A mailto that reaches an open
  compose window opens a second composer instead of replacing its draft.
- Apple: **Controls and text kept clear of the iPhone Duo's crease.** In
  book pose, Compose, More and `@` in the message list's bar, and Compose,
  Refresh, Mark All as Read and Feed Settings in a feed list's, move to
  the bar's leading end beside Folders; the list's search field, filter
  and sort row and row content stop 44 pt short of the crease; a message
  or article starts 44 pt past it; and confirmation questions (Delete
  Forever, Mark All as Read, Revoke, Empty Trash and the rest) come up as
  alerts on one page rather than popovers beside the crease. The 44 pt is
  measured from the middle of the fold, and a question already showing
  keeps its style if the device folds or opens. Flat, laptop pose, the
  closed Duo, iPad and other iPhones are unchanged.
- Apple: **List width per window, pinned to the iPhone Duo's fold.** On
  iPad and the Duo's inner display the message list keeps its own width in
  each window and for each list (mail or feeds), recorded when you let go
  of the handle rather than on every frame of a drag; a new window starts
  at the default, and existing windows start there once, since the old
  app-wide width is dropped. A drag starts only on the visible grip, so
  the rest of each row's trailing edge swipes again; a cancelled drag
  keeps nothing; a double tap on the grip, or Reset in its long-press
  menu, clears the width. In a window wider than tall the narrowest list
  is now 320 pt (300 pt before; taller windows keep 300 pt), and the
  handle hides where the list cannot move. On the Duo, with no width of
  your own the list ends at the fold, so folding into book pose moves
  nothing; in book pose the list is pinned to the fold wherever it can
  reach it and the handle hides, and unfolding goes back to your width
  in one animation (none with Reduce Motion). Laptop pose pins nothing.
  The fold adapter now also publishes where the crease is while the Duo
  lies flat (`\.foldDivision`).
- Apple: **Reader actions in the iPhone Duo's side strip.** Where the
  system draws the window's bars in a strip down one side (the closed Duo,
  and the open Duo in a wide window), the mail reader's Reply, Read, Flag,
  dispose and More are system bottom-toolbar items, so they sit in the
  strip near the thumb and the tabs; Reply, dispose and More are kept as
  the strip runs short, and Read and Flag fold into its overflow first.
  Before, the closed Duo folded Reply and Delete away. The message, feed
  article and compose screens ask the strip to give up tabs before their
  own actions; lists keep their tabs. Laptop pose keeps the reader's own
  bar below the fold. On iPad the folder-panel button gains a title,
  which the toolbar's overflow row shows; iPad and other iPhones are
  otherwise unchanged (#1667).

### Fixed
- Android: **No crash when a web view's renderer dies.** When Android
  ended the render process behind the mail reader or the feed article
  view, to reclaim memory or because the page crashed it, the whole app
  went down with it. Both views now claim `onRenderProcessGone`
  (`RendererRecovery`): a reclaimed renderer is replaced by a fresh view
  that reloads the document, a crashed one gets one silent reload, and a
  second crash on the same document shows a notice with Retry instead of
  reloading in a loop. The mail reader's WebView is now destroyed when it
  leaves the screen, as the article view's already was. androidx.webkit
  1.18's Lint check (`MissingOnRenderProcessGone`) flagged both.
- Apple: **A closed compose window can't come back with its draft.**
  On iPhone Duo the system keeps listing a compose window in its window
  switcher after Send or Discard closes it, and picking it there brought
  back a live composer holding the sent or discarded draft, Send
  included (#2257). Now a closed window that has left the screen holds
  nothing, and one picked from the switcher steps straight back out to
  the mail window. The switcher still lists it until it is swiped away,
  since iOS won't let an app close a window for good on a phone. iPad
  keeps closed compose windows the same way and should behave alike;
  that is not yet checked.
- Apple: **Search opens from any tab on a closed iPhone Duo.** On the
  Duo's outer display, where the tab bar runs down the side, the Search
  button opened the Addresses filter instead whenever Addresses was in
  front in landscape (#1963). There the Search tab is now an ordinary tab
  in the strip, opening the Search screen from every tab with its field at
  the top; every other iPhone keeps the Search button that turns into the
  field. The app now reads whether the system draws its bars in a side
  strip (`\.barsAreVertical`, from the iOS 27.1 `toolbarVerticalEdge`),
  which the reader's actions will also use.
- Apple: **Empty Mac reader toolbar grouped like the live one.** With no
  message open, the greyed dispose, read and Flag split buttons sat in one
  liquid-glass capsule with everything after them, where the live toolbar
  gives each its own; opening a message then moved every button after the
  read control 17pt. Under liquid glass (measured on macOS 27) a split
  button gets a capsule of its own once its menu holds two or more rows,
  and the stand-ins carried one inert row. Each now carries as many as its
  live twin's menu (`ReaderToolbarLayout.macStandInMenuRows`), the flag's
  taken from the enabled palette, so a one-flag palette still shares a
  capsule in both states.

## [1.39.12] - 2026-10-26

### Changed
- **A main push no longer re-runs the Apple tests the release PR passed.**
  main receives only stage promotions, whose tree is the stage tip's, and
  the release PR's `apple.yml` run tests that tree first. A new
  `promotion-verdict` job (`.github/scripts/apple-promotion-verdict.py`)
  checks that the push is such a merge and that the run on the stage tip
  passed every test leg; when it did, `kit-test`, `app-test` and
  `ios-app-test` skip and the run goes straight to the `gate-prod`
  approval and the uploads, which still archive every app. Anything it
  cannot show, an API error included, runs the full suite. A PR into main
  now keeps `kit-test`'s visionOS leg so its run covers every leg the main
  push would, and the upload jobs pin themselves to `approval`'s result so
  the skips above them don't skip them too. A promotion's main push now
  holds three macOS runners instead of eight, and its approval no longer
  waits on a test pass that took 6 to 9 minutes plus runner queueing.

### Fixed
- Apple: **Composer text follows the system text size.** The rich-text
  editor on iPhone, iPad and Vision Pro drew its text at a fixed size
  while the fields around it grew with Dynamic Type; it now scales by the
  same ratio the message reader uses, and updates live when the setting
  changes. The size is display only: the HTML a message is sent or saved
  with is unchanged.
- Apple: **Feed reader buttons stay put when you open the article.** On
  macOS and Vision Pro, pressing Open article (or Show feed content)
  dropped or restored the Remote content button in the middle of the
  bar, sliding Open article and More sideways under the pointer, so a
  second click landed on More. Remote content now keeps its place and is
  dimmed while the publisher's page shows.

## [1.39.11] - 2026-10-25

### Fixed
- Android: **Folders switch says which folder it subscribes.** Each row's
  subscribe switch is its own accessibility focus stop, and it had no name at
  all, so a screen reader could announce only "switch, on" — with nothing
  saying what it controlled, and nothing naming the folder, since the row's
  headline is a separate stop and its supporting line reads "22 messages"
  once the count loads. The switch now names itself "Subscribe to <folder>"
  and leaves the on/off to the switch.
- Android: **Read button names what a tap does.** The mail reader's envelope
  button described itself as "Toggle read" whatever the message's state, so a
  screen reader never said whether a tap would mark the message read or
  unread — the flag button beside it and the feed reader's matching button
  both do. It now says "Mark read" or "Mark unread", the pair the message
  list's menu, row actions and swipes already speak.
- Apple: **No duplicate draft when the server's reply is unreadable.**
  `/save_draft` stores the new copy and expunges the one it supersedes
  before it answers, so a 200 whose body cannot be parsed is a save that
  landed. The composer read it as a failure — leaving the window up with
  "Couldn't read the server's reply" over a draft the server had already
  stored — and went on naming the copy that save had replaced, so the next
  save replaced nothing and left two drafts behind. The client now finds the
  copy it wrote by the Message-Id it stamped on it; when it cannot, the save
  is reported as saved with its coordinates unknown rather than as a
  failure, and an open Drafts list is still told which copy went away.
- Apple: **A search result stays open across an iPad width change.** A
  message opened from "Search all mail" used to vanish when the window
  narrowed: the Search tab arrived with the field, the query and the
  results, but the reader was empty, and widening the window again did not
  bring the message back. The window now carries the open result across the
  swap, as it has always carried an open folder message — pushed in the
  Search tab while the layout is compact, back in the split's reader when it
  is wide. A search that ends at the boundary still takes its result with
  it.
- **Webmail sign-up refuses what the user pool refuses.** The phone field
  accepted `+1 555 123 4567` and the sign-up sent it as typed, which Cognito
  takes only in E.164, so the attempt came back as a bare "Registration
  failed." with nothing said about the phone number. Numbers are normalized
  to E.164 on the way out, the field is validated as E.164 and asks for a
  country code, and the password hint names the character classes the pool
  actually requires instead of recommending a passphrase it would refuse.
  Cognito's own refusals — the phone format, which part of the password
  policy failed, a username already taken, a rate limit — now each get their
  own sentence, matching what the native clients say.

## [1.39.10] - 2026-10-25

### Fixed
- **Inbound mail from an address under the control domain is no longer
  refused.** The VPC held a Route 53 private hosted zone named for the whole
  control domain, so inside the VPC it answered authoritatively for every name
  below it while holding records for only ten of them. Every address
  subdomain of the control domain was therefore NXDOMAIN there, and sendmail's
  sender-domain existence check made `smtp-in` answer `553 5.1.8 ... Domain of
  sender address ... does not exist` to any remote MTA presenting one of those
  addresses as the envelope sender - a forwarder, a mailing list preserving
  the original sender, a remote auto-reply or a bounce. OpenDKIM and OpenDMARC
  were shadowed for the same names and stamped such mail `dkim=none` /
  `dmarc=none` against our own published policy. The zone carried no
  information the public zone did not: all eight of its non-structural records
  were byte-identical copies of their public siblings, so it is retired rather
  than narrowed, and the three mail-authentication mirrors added as a
  workaround for the same shadow go with it.

## [1.39.9] - 2026-10-25

### Changed
- **Fewer macOS runners per Apple CI run.** `lint.yml`'s macOS `swift`
  job repeated the SwiftLint and platform-conditionals steps that
  `apple.yml`'s `kit-test` macOS leg runs on every Apple PR; it is now an
  Ubuntu `platform-conditionals` job, and SwiftLint runs only in
  `apple.yml`. The unsigned `app-build` legs no longer run on `main` and
  `stage` pushes, whose `upload-ios` and `upload-mac` archives build the
  same apps for the same device SDKs in Release; `approval` no longer
  waits on them, and `apple-gate` accepts their skip on those runs. An
  Apple PR now holds six macOS runners instead of seven, and a stage or
  main push eight instead of twelve.

### Security
- **tokio past the `AsyncFd` I/O-safety advisory in the Linux client.**
  `tokio` moves from 1.53.1 to 1.53.3 in `linux/Cargo.lock`
  (RUSTSEC-2026-0386). The older version's safe `AsyncFd` constructors
  accepted any raw file descriptor without proof of ownership, which could
  break I/O safety; the workspace never calls them, but the advisory turned
  the `supply-chain` gate red for every PR that runs the Rust checks.

## [1.39.8] - 2026-10-25

### Changed
- **Four Apple-client doc comments now name files that exist.** The IMAP
  delimiter note cited the shared Lambda layer's `helper.py` path, deleted with
  the layer; `RawMessage` said MIME parsing happens outside `CabalmailKit`, in a
  `MessageDetailView.swift` that has since moved; the address view model mirrored
  a React `List.jsx` dropped when the left rail was rebuilt; and the endpoint-URL
  note pointed at an `apigw.tf` that never existed. Comments only, no code
  change.
- **visionOS app built from its own Xcode target.** `CabalmailVision` in
  `apple/project.yml` compiles the same `apple/Cabalmail/` sources for
  visionOS, with the same bundle identifier, entitlements and App Store
  profile as the iPhone/iPad target but none of its embedded targets (the
  watch app, the Notification Service Extension, the Safari web
  extension). The one target that served both platforms had to
  destination-filter those three embeds to iOS, and an embed phase present
  with every member filtered out made the `CodeSign` task depend on its own
  output: a second signed visionOS-simulator build into one DerivedData
  failed with `error: Cycle inside Cabalmail` and the directory never
  recovered. `apple.yml`'s visionOS build and upload legs now archive the
  new scheme.

### Fixed
- Apple: **iPad list floating over the reader after a Zoom.** Narrowing an
  iPad window to compact and zooming it back left the message list floating
  over a dimmed, full-width reader, with the reader's text running underneath
  it and no control to bring the list back. The split is rebuilt once when
  UIKit lays it out at an intermediate width during the zoom and so decides
  against tiling, and the message open in the reader carries across that
  rebuild.
- **Flaky sidebar-collapse seed tests.** `SidebarCollapse.scene` encoded a
  window's collapsed set with a plain `JSONEncoder`, which writes keys in an
  order that can change from one encode to the next within a process, so
  `testAWindowHoldingAnotherAccountsSetIsSeededAfresh` and
  `testAWindowWithNothingStoredSeedsOnMount` now and then compared two
  strings holding the same set and failed. The encoder now sorts keys, as
  the type already promised for the set itself, and a new test encodes one
  set across threads and pins the single sorted string it must produce.

## [1.39.7] - 2026-10-24

### Changed
- Apple: **Folder-qualified identifiers for search result rows.** A UID is
  unique only within one folder, so two unrelated messages in different
  folders could share one accessibility identifier in cross-folder search
  results, leaving one of the two rows with no identifier that addressed
  it. Rows on the global search surface are now
  `message.row.<folder>/<uid>`; folder lists, and a folder list's
  Unread/Flagged pills, keep `message.row.<uid>`.

### Fixed
- Apple: **Feed reader stand-ins follow the feed's saved open mode.** On
  macOS, a feed scope whose items open on the publisher's page no longer
  reserves a greyed Remote-content slot in the empty reader: it is not a
  button an article-showing item draws, so reserving it slid Open article
  and More 42 pt left the moment an item opened. The stand-in row is now
  the bar the first item opened in that scope will draw — read from the
  feed's own default, from every feed under a folder, or from all of them
  for All Feeds.
- Android: **Resume prompt names the feed.** The cross-device resume offer
  for a feed cursor named the article rather than the feed it came from
  whenever this install's feed catalogue had not been synced: a launch that
  has never opened Feeds has no local catalogue at all, so the lookup behind
  the name could never hit. The subscription now takes the same store-first,
  server-second ladder the item already took.

## [1.39.6] - 2026-10-24

### Fixed
- Android: **Reader links open the live page.** A link followed inside a feed
  article's reader rendering loaded the linked page and then extracted it into
  the reader again. The followed page now stays as the publisher served it, and
  the reader menu item reports that page rather than the feed, so one tap puts
  it in the reader. The feed's own styling setting is untouched, so the next
  item still opens the way the feed is set.
- Apple: **A link followed in the feed reader opens the live page.** Tapping a
  link inside a reader rendering loaded the linked page and then extracted it
  into the reader again, because the feed's reader setting was still asking for
  it. The followed page now stays as the publisher served it, and the reader
  toggle reports that page rather than the feed, so one tap puts it in the
  reader. The feed's own setting is untouched, so the next item still opens the
  way the feed is set.
- Apple: **Each window's folder and feed trees expand on their own.** On
  the Mac, Collapse All Folders, Expand All Folders, the sidebar's own
  collapse and expand buttons and a folder's chevron changed the tree in
  every open window at once, which is what the menu items have claimed to
  act on the window in front since they were added. Each window now keeps
  its own collapsed folders and feed folders; a window you open afresh
  starts from however you last left a tree in any window.

## [1.39.5] - 2026-10-23

### Changed
- Apple: **Search opens over the tab you're on.** On iPhone (iOS 26 and
  later), the Search button sits apart from the rest of the tab bar.
  Tapping it turns the button into the search field at the bottom of the
  screen and folds the other tabs into one button for the tab you were on,
  which takes you back to it. Until a search runs, that tab stays on screen,
  dimmed, where an empty Search screen with its field at the top used to
  open; the results replace it once you press Return, and the field's X
  ends the search. The dimmed screen is a still of the tab, so tapping it
  goes back to the live one.

### Fixed
- Apple: **iPad windows named after what they show.** Each main window now
  takes its Window-menu and app-switcher title from its own route — the open
  folder, "Feeds", or the tab it is parked on — instead of inheriting the
  Addresses inspector's navigation title, which named every window
  "Addresses" whatever folder it had open.
- Apple: **Rule switches speak as switches.** On macOS, each rule's Enabled
  control in Settings > Rules read to VoiceOver as a "toggle button" while
  every other pane's switch read as a "switch". It now reads as a switch,
  and keeps the name "Enabled" that the panes it matches do not carry.

## [1.39.4] - 2026-10-23

### Changed
- **Android client named in the Apache-2.0 carve-out.** `LICENSE.md`
  now lists `android/` alongside `apple/` as licensed under Apache-2.0,
  replacing the 0.9.8 note that a future Android client would fall
  under the carve-out, and `android/LICENSE` carries the Apache-2.0
  text the way `apple/LICENSE` does. The web app's About page names
  both directories, and the carve-out's Apple platform list now
  includes macOS and watchOS, which `apple/` already covered.
- **Folder-subscription endpoints share one request path.** `subscribe_folder`
  and `unsubscribe_folder` were line-for-line twins apart from the helper each
  called; both now hand the body parse, the folder validation and the `200` to
  `helper.folder_subscription_response`, passing the subscribe or unsubscribe
  operation, so the two endpoints cannot drift apart.

### Fixed
- **Apple CI simulator setup survives device-specific runtimes.** The
  simulator test jobs chose the newest iOS runtime and the first iPhone device
  type separately, so on the 2026-10-22 runner image, which preinstalls an
  iOS 27.1 runtime that supports only the iPhone Duo, `simctl create` refused
  the pair before any build ran. Both resolvers now share
  `.github/scripts/resolve-sim-destination.sh`, which takes the device type
  first and pairs it with the newest runtime that lists it as supported (so
  iPhone 18 Pro on iOS 27.0 today), and logs the pair before creating the
  device. `scripts/tests/test_select_sim_pair.py` pins the choice against
  fixtures of that image.
- Apple: **Reader lets go of a message removed elsewhere.** A refresh that
  finds the open message moved or expunged by another client now clears the
  selection and the reading pane, instead of leaving its header, body and
  live action toolbar on screen until another row was picked.
- Android: **Rule values keep what you typed.** A Subject or Body condition
  value is a literal substring, but Gboard went on auto-correcting it as
  each word ended and the editor's auto-save carried the rewrite to the
  server, so the rule stopped matching what was meant. The value now edits
  under an input-type variation the keyboard declines to correct; clearing
  the auto-correct flag and then refusing suggestions outright were both
  measured being corrected anyway.

## [1.39.3] - 2026-10-22

### Fixed
- Apple: **Tapping the selected row opens it again.** On visionOS's Search
  tab, a result opened and then left with Back could not be reopened by
  tapping its row, and on iPad a search result open when the window narrowed
  left a highlighted row whose tap did nothing after widening. The reading
  pane is derived from the list's selection, so re-selecting the row that was
  already selected was no change at all; a tap now opens the row whenever the
  pane is not already showing it.
- **A NIL header-fields section no longer fails a whole envelope page.** When
  the mail server answered the fetch's header section with NIL rather than a
  literal, `/list_envelopes` (and `/search_envelopes`, by the same shared
  code) returned a 502 for every message in the page instead of the one
  affected envelope's headers coming back empty.
- Apple: **Message and article text follows the system text size.** HTML
  message bodies and the feed reader's article view now scale with the
  Dynamic Type setting on iPhone and iPad, as plain-text bodies already did.
  Both reader and original styling scale: the sender's own font sizes and
  fixed line heights grow together, so lines don't overlap, and at the
  default size original styling is exactly the sender's. Reader styling's
  column widens with the text, so a line keeps its length. The Mac reader is
  unchanged.

### Security
- **Vite patch bumps.** Updated `vite` to 8.1.6 (React admin app) and 7.3.7 (browser extensions) to pick up the `launch-editor` Windows existence-check fix (CVE-2026-112942). Dev-server tooling only.

## [1.39.2] - 2026-10-21

### Changed
- **Stand-down coverage for the window re-read.** A folder-window re-read that
  lands after a reset has replaced the rows it was reading is now pinned by a
  regression test, and the window's four sibling checks record at the site why
  no test can reach them: the bottom prefetch's task is always cancelled
  first, nothing suspends ahead of the one on a STATUS reading, and the two
  that answer a reset landing while a cache write is out have nothing to hold
  the caches at. The last three are backed by source scans that fail if those
  reasons stop holding.

### Fixed
- Apple: **Messages deleted elsewhere while a folder was closed leave the
  offline list.** The message list saves the folder position its rows were
  proven to sit at beside the rows themselves, so the first refresh after a
  launch can prove a row removed elsewhere gone by re-reading its own window
  rather than the whole folder. In any folder deeper than one read, such a
  row used to stay on the device for good: it was gone from the list online,
  but an offline launch still showed it and a Spotlight hit still opened a
  message the server no longer had. The saved position vouches for its own
  rows and no others, so it survives sitting beside the deeper pages the
  offline cache keeps — a folder scrolled past its first page used to
  discard it on the next write, which left the launch after that with
  nothing to re-read against. It is refused, leaving the previous
  behaviour, if a row it names has left the device or it was read in
  another order, and it goes with the rows at sign-out.
- Apple: **Message list stays lined up when mail is deleted elsewhere.** A
  message flagged `\Deleted` by another client, with no expunge behind it,
  leaves the set the server's list positions are numbered in while the folder's
  STATUS total still counts it. A window anchored on that total therefore saw
  no change at all, kept showing the row, and sat one position off from there
  down in any folder deeper than the loaded window. `/folder_status` now
  returns the not-deleted count alongside the flagged one, on the same opt-in
  and the same folder selection it already pays for, and everything in the list
  that treats the total as a position — the window anchor, the pagination gate,
  the top page's offset — reads that instead. The cheap status poll the badge
  and idle loops use is unchanged.
- **Envelope fetches no longer fail when another session changes flags.**
  `/list_envelopes` returned a 502 (`KeyError: b'ENVELOPE'`) when an IMAP
  session changed flags on other messages in the same folder while envelopes
  were being fetched: the fetch response also carries the unsolicited `FLAGS`
  updates the server pushes, and those entries hold no envelope. Both envelope
  fetches — the message list's and cross-folder search's — now keep only the
  entries they asked for.
- Apple: **A folder picked after launch keeps its place.** The message
  list's landing stood itself down whenever the view's load task had been
  cancelled, which on a compact folder pick is every time: the list is
  mounted twice, so the load that lands it reports back through the first
  mount's cancelled task while the list on screen is the second mount's.
  A list that never lands records nothing as it scrolls, so a relaunch
  reopened such a folder at the top while the folder the app launched on
  came back exactly where it was. The landing now stands down only while
  the list is off screen, and is made when the list comes back.
- Android: **Blank rules start switched off.** A new rule has no
  conditions, so it matches every message, and it reached the server within
  moments of being added. It now arrives disabled, as the templates
  already did, waiting for its editor.
- Apple: **Add rule opens the new rule's editor, and a blank rule starts
  switched off.** Adding a rule appended a live, enabled rule with no
  conditions — one that matches every message — and left the screen on the
  list, so nothing told you it was on. A blank rule now arrives disabled,
  as the templates already did, and Add pushes its editor on every
  platform.
- Apple: **A checked box no longer opens and reads the message.** On iPad (and
  in the visionOS Mail tab) checking one message in Select mode opened it in
  the reader, which with "Mark as read: on open" marked it read on the server;
  the same happened on the way back down from two checked to one. The reader
  now shows the selected count for however many boxes are checked, and reading
  a message is a tap outside Select mode.
- **The macOS test bundle's concurrency ratchet covers the family it was
  added for.** `SWIFT_TREAT_WARNINGS_AS_ERRORS` promotes the grouped
  diagnostics but not the actor-isolation ones, which were 178 of the 248
  warnings the ratchet was added to keep out, and `-swift-version 6` on that
  target does not promote them either. A source scan pins the shape 165 of
  them took instead — an isolated suite overriding `setUp`/`tearDown`
  synchronously — and the setting's comment now says what it does and does
  not cover.
- Apple: **Reader toggle icons show the action, like their labels.** The mail
  reader's read button drew the message's current state (an open envelope
  beside "Mark as unread") while the feed reader's drew the action, and both
  readers' remote-content and reader-view buttons drew the current state
  beside a label naming the action. Every reader toggle now shows the action a
  press performs, as Gmail, Proton Mail and Apple Mail's action sheet do and as
  the app's own swipe actions, context menus and bulk bar already did: a read
  message shows the unread envelope, a message showing its remote content a
  slashed eye, a message in reader view the formatted-page glyph. The faces
  come from one shared definition (`ReaderToggleFace`), so the two readers and
  the macOS empty-pane placeholders can no longer drift apart.
- Apple: **A message removed while a large folder was closed leaves the saved
  list.** The window record a folder's snapshot carries was cleared by any
  write that held no window of its own — the Spotlight sweep merges a top page
  into every subscribed folder whether its list is open or not — so the next
  launch read one page of an anchored-to-nothing window and could prove
  nothing gone. In a folder deeper than that one page the message stayed in
  the snapshot, an offline launch showed it and a Spotlight hit opened it. The
  record now survives rows merged beside the ones it names, which is what it
  always vouched for.

### Security
- **follow-redirects 1.16.1.** Bumps the transitive `follow-redirects`
  dependency of the React app's `axios` from 1.16.0 to 1.16.1, fixing
  cross-origin credential header leaks (array-form headers and
  `sensitiveHeaders` regex escaping).
- **Distrusted emSign intermediates refused by the Linux client.**
  `rustls-webpki` moves from 0.103.15 to 0.103.16 in `linux/Cargo.lock`
  (RUSTSEC-2026-0382). The older version could accept a certificate chain
  through eMudhra's emSign intermediates, whose private keys are now public,
  when the trust store still allowed such a path. The advisory also turned the
  `supply-chain` gate red for every PR that runs the Rust checks.

## [1.39.1] - 2026-10-20

### Changed
- Apple: **Rules newer than the app stay readable.** A stored rule whose
  condition field or action this build doesn't know — written by a newer
  client or a newer server — now lists as a read-only row that says what it
  uses, and is saved back to the server unchanged. The rules this build does
  understand stay editable beside it; previously one such rule made the whole
  set fail to decode, so the editor showed only a load error.

### Fixed
- Apple: **Back-out button on the feed and flag confirmations.** Six
  confirmation dialogs — Delete Folder, Unsubscribe (from the feed sidebar
  and from the subscription settings sheet), both Mark All as Read dialogs,
  and Delete Flag in Settings — declared only their action button, so on
  iPhone and visionOS, where SwiftUI drops a cancel-role button, the only
  labelled control on screen was the action itself, destructive in four of
  the six. Each now offers the same back-out its fourteen siblings do, and a
  source-level invariant holds every `confirmationDialog` in the app targets
  to declaring one.
- Apple: **iPad keeps its message list and toolbar after the addresses
  inspector.** Opening the Addresses inspector, composing from the message
  list's overflow menu and cancelling could leave the window with nothing but
  the reader's placeholder: no list column and no toolbar, so neither the
  folder list nor the inspector's own toggle was reachable without relaunching.
  The inspector tiles beside the split and takes its width out of it, which
  left the pinned list column and the reading pane's declared floor asking for
  more than the split had; the floor now yields to what the split has left
  wherever it cannot have all 360pt, so the layout the composer's dismissal
  re-resolves is one UIKit can still tile.

## [1.39.0] - 2026-10-20

### Added
- Android: **Recovery email in Settings.** Settings › Account › Recovery
  email shows your recovery address and whether it is verified, and adds,
  changes or verifies it with the code Cognito sends. After you sign in,
  the app asks you to verify an address you gave but never verified, or
  to add one when your account has no other way back in; an account
  whose verified phone already recovers it, where the server sends
  texts, isn't asked. You can skip the question.
- Apple: **Recovery email in Settings, and a check after sign-in.**
  Settings › Account › Recovery Email shows your recovery address and
  whether it is verified, and adds, changes or verifies it with the code
  Cognito sends. After you sign in, the app asks you to verify an
  address you gave but never verified, or to add one when your account
  has no other way back in. An account whose verified phone already
  recovers it, where the server sends texts, isn't asked. You can skip
  the question, and it is asked only in the window you signed in from.

## [1.38.0] - 2026-10-19

### Added
- Android: **Create an account in the app.** Create Account on the
  sign-in screen signs up on the server whose control domain is typed
  there. Where the server can send texts it asks for a phone number,
  with the same SMS consent as the web sign-up, and the recovery email
  is optional; where it can't, the recovery email is required. It asks
  for the invitation code when the server requires one. Next comes the
  code sent to the phone or email, with a way to send a new one. The
  new account can sign in at once, and creates addresses once an
  administrator approves it; back on the sign-in screen its username is
  already filled in.
- Apple: **Create an account from the app.** Create Account on the
  sign-in screen signs up on the server whose control domain is typed
  there. Where the server can send texts it asks for a phone number,
  with the same SMS consent as the web sign-up, and the recovery email
  is optional; where it can't, the recovery email is required. It asks
  for the invitation code when the server requires one. Next comes the
  code sent to the phone or email, with a way to send a new one. The
  new account can sign in at once, and creates addresses once an
  administrator approves it. Back on the sign-in screen the username is
  already filled in.
- **Operator name in the client configuration.** `/config.js` and
  `/config.json` now carry `operator_name`, filled from the
  `OPERATOR_NAME` GitHub variable through a new `operator_name`
  Terraform variable, so the native apps' sign-up screens can name the
  operator in their SMS consent text the way the webmail's does. Empty
  when the variable is unset.

### Fixed
- Apple: **Mac reader toolbar no longer jumps when a message opens.** The
  greyed stand-ins the reader shows while nothing is open are now drawn as
  the same kind of control as the buttons they stand in for — a pull-down
  menu for Reply, split buttons for dispose, Mark as read and Flag, a menu
  for the feed reader's More — so the slots are the right width and the
  buttons light up where they already were.
- **Flaky outbox drain test.** `testAMessageEnqueuedDuringADrainIsSentByTheSameDrain`
  asserted the outbox was empty as soon as the second message's send had
  started, but the drain removes an entry only once its send returns, so a
  slow simulator could catch it in between; the visionOS leg of a stage
  run did. It now waits for the outbox to empty, and still fails if the
  mid-drain kick is dropped.

## [1.37.0] - 2026-10-19

### Changed
- Android: **INBOX stays under the Unread pill.** The folder list's
  Unread filter no longer hides INBOX once it has no unread mail, the
  way the feed list keeps All Feeds listed under its own Unread pill.
  Every other folder still drops out at zero, and the Subscribed pill
  is unchanged.
- **Android kit sign-up follows the auth contract.** `signUp` now sends
  `preferred_username` and the invitation code (as Cognito validation
  data, empty when there is none), and returns a `SignUpResult`: a
  confirmation code sent to a masked email or phone, or the account
  already confirmed. A refused invitation code throws its own
  `CabalmailException.InvalidInvitationCode`, and a refused username
  keeps the trigger's sentence. `resendConfirmationCode` reports where
  the new code went, and `Config` reads `invitation_required` and
  `sms_enabled` as the webmail and the Apple kit do, so the coming
  sign-up screens can hide the fields a deployment doesn't use. Nothing
  calls sign-up yet.
- Apple: **INBOX stays under the Unread pill.** The sidebar's Unread
  filter no longer hides INBOX once it has no unread mail, the way the
  Feeds section keeps All Feeds listed under its own Unread pill. Every
  other folder still drops out at zero, and the Subscribed pill is
  unchanged.
- **Apple kit sign-up follows the auth contract.** `signUp` now sends
  `preferred_username` and the invitation code (as Cognito validation
  data, empty when there is none). It returns whether Cognito sent a
  confirmation code, and to which masked email or phone, or confirmed
  the account itself. A refused invitation code throws its own error,
  `CabalmailError.invalidInvitationCode`, and a refused username keeps
  the trigger's sentence. `resendConfirmationCode` reports where the new
  code went, and the configuration reads `invitation_required` and
  `sms_enabled`, so the coming sign-up screens can hide the fields a
  deployment doesn't use. Nothing calls sign-up yet.
- **Recovery email optional at sign-up when SMS is on.** So that
  Cabalmail can be someone's only email service, the webmail's sign-up
  form keeps the phone number required wherever the deployment can send
  texts and makes the recovery email optional there; without SMS the
  email stays required, since it is then the only way to verify or
  recover the account. After sign-in, an account with no email and a
  verified phone is no longer asked to add one when SMS is on, while an
  email that was given is still offered for verification. The Security
  view gains a recovery-email section to add, change or verify the
  address at any time, the only route for a phone-only account to add
  one later. `docs/auth.md` records the rule for every client.

## [1.36.0] - 2026-10-19

### Added
- **Admin recognition in the Android kit.** `IdTokenClaims` reads the
  ID token's `cognito:groups` claim, and `AuthService.isAdmin()` (an
  extension function) reports whether the signed-in user is in the
  `admin` group. It matches the group as a whole name, as the Apple kit
  and the server do, and computes the answer from the stored tokens on
  every call, so it follows a refresh, a sign-out and an account switch.
  Settings reads it to list Users for administrators.
- Android: **Users settings for administrators.** An administrator's
  Settings now lists Users. It shows accounts awaiting confirmation and
  confirmed ones, each with a page to confirm the account, enable or
  disable its sign-in, delete it, and choose the mail domains it may
  create addresses on. Your own account can't be disabled or deleted
  there, and the accounts the system itself signs in as are hidden. The
  category appears only when your sign-in token names the admin group,
  and the server refuses these actions to anyone else.
- **Admin recognition in the Apple kit.** `IdTokenClaims` reads the ID
  token's `cognito:groups` claim, and `AuthService.isAdmin()` reports
  whether the signed-in user is in the `admin` group. The group is
  matched as a whole name, the way the server does, in the array form
  Cognito issues and the string forms API Gateway renders. It is
  computed from the stored tokens on every call, so it follows a
  refresh, a sign-out and an account switch. Settings reads it to list
  Users for administrators.
- Apple: **Users settings for administrators.** An administrator's
  Settings now lists Users. It shows accounts awaiting confirmation and
  confirmed ones, each with a page to confirm the account, enable or
  disable its sign-in, delete it, and choose the mail domains it may
  create addresses on. Your own account can't be disabled or deleted
  there, and the accounts the system itself signs in as are hidden. The
  category appears only when your sign-in token names the admin group,
  and the server refuses these actions to anyone else.

### Changed
- **Concurrency warnings cleared in the Apple app targets.** The iOS build's
  last six — the intent that hops to the foreground to finish a clipboard
  copy, the Contacts privacy-settings opener, and the plain-text link
  detector's attribute writes — are gone, so an `iOS` build of the app is
  warning-free. No behaviour changes: the continuation still runs on the
  main actor, the settings pane still opens from the same affordance, and a
  detected link still carries its URL and underline.
- **Concurrency-warning sweep of the macOS app-layer test bundle, now
  warning-free and held there.** The 39 warnings that needed no judgement are
  gone — discarded `MailMutationService` outcomes, three never-mutated
  `weak var`s, two unnecessary `await`s and an unused binding — and so are
  the 178 actor-isolation ones: a `@MainActor` test class's `setUp`/`tearDown`
  now overrides the `async throws` hooks, which can carry the class's
  isolation where the synchronous ones cannot, and three classes that measure
  main-actor view code gained the annotation. The last 31, all `sending value
  of non-Sendable type`, were one shape — a poll closure handed to a
  nonisolated helper from a main-actor test — and now poll on the main actor
  instead. With the count at zero the bundle builds with
  `SWIFT_TREAT_WARNINGS_AS_ERRORS`, which replaces the three per-group
  promotions and guards the ungrouped isolation diagnostics those could not:
  a warning-emitting test now fails the build rather than growing a backlog
  nothing failed on.

## [1.35.1] - 2026-10-18

### Added
- **Authentication reference.** `docs/auth.md` documents the contract
  every client follows against the Cognito pool: the app clients and
  triggers, the request each flow sends, the error mapping, where each
  client keeps its session, and which client implements what. It
  replaces the draft contract in the auth parity plan, and records that
  a new account's "pending admin approval" is the domain grant.

### Fixed
- Apple: **Feed read and favorite changes queue with the change itself.** The
  local flag and the push queued for the server committed separately, so a
  store write that failed in between left the item read (or favorited) on
  this device with nothing queued — the state sync only delivers rows the
  server changed, so nothing brought the two back together — or left an
  older, opposite change queued to be pushed over the latest tap. Both now
  happen in one transaction, as mark-all-read already did.
- Apple: **Sign-out closes the feed store even when emptying it fails.** The
  ending session's store was closed only after its rows were dropped, so a
  database error at sign-out (a busy lock, a full disk, a damaged search
  index) left the file open: a feed refresh still running from that session
  could write the account's feeds back into the file the next account signs
  in on. The close now happens either way, and the error still reaches the
  caller.
- Apple: **Folder total of 0 after a reload during an archive.** A message
  list that started over — the Refresh command's hard reload, or leaving a
  search — while one of its own removals was still in flight could show an
  All count of 0 and save 0 as the folder's total, which the next offline
  launch read. The reload clears the total until its refresh answers, and a
  server count that may predate the removal was being held to that cleared
  value; it is now held to the count the list showed when the reload
  started.
- **Webmail ships React's production build.** The webmail on stage and
  prod was React's development build: `app.yml` set `NODE_ENV` to the
  environment's name (`prod`, `stage`, `development`) for the build,
  which Create React App ignored but Vite honours. So every deploy since
  the Vite migration shipped development React: about 485 KB instead of
  285 KB, with development-only checks running, and `StrictMode` running
  every mount effect twice. The build step no longer sets `NODE_ENV`,
  and `vite build` now fails on any `NODE_ENV` other than `production`
  instead of shipping a development build.

## [1.35.0] - 2026-10-18

### Changed
- **Webmail sign-in off `amazon-cognito-identity-js`.** Every webmail
  auth flow (sign-up, sign-in with TOTP or SMS, the locked-out TOTP
  setup, password reset, the recovery-email gate and the Security
  view) now runs on the first-party Cognito JSON client. The library,
  whose support ends 2027-03-01, is removed, along with the Vite
  `global` shim and the `js-cookie` override it needed. Sign-in uses
  `USER_PASSWORD_AUTH` instead of SRP. A session survives a reload but
  not a new tab: only the refresh token is kept, in sessionStorage, and
  a reload restores it with a single refresh, even in a development
  build. The library's tokens are deleted from localStorage on load, so
  everyone signs in once more after the upgrade. A token near expiry is
  refreshed instead of signing the user out after 12 hours. An expired
  MFA challenge now says so and restarts the sign-in, and sign-in no
  longer fails on an ID token whose claims hold `~`, `?` or `>`.

### Fixed
- Apple: **Unread count after two conflicting read-state changes.** When a
  mark-read failed after the same message had been marked unread elsewhere,
  the failure's take-back moved the folder's unread count a second time, so
  the sidebar and the Inbox badge read one unread too many (one too few in
  the mirror case, which hides a real unread message) until the next STATUS
  refresh. A write the server has taken now holds the count, and the older
  write's failure leaves it alone.

## [1.34.1] - 2026-10-18

### Changed
- **Release-dashboard check order.** The in-flight release PR's checks table
  lists running, queued, and failing checks first and sinks passed and skipped
  ones to the bottom, so what is still unfinished is visible without scrolling
  past the long tail of settled checks.

## [1.34.0] - 2026-10-18

### Added
- **Release-dashboard hold count tile.** A stat tile beside "pending
  fragments" counts the issues holding Promote, outlined in amber while the
  count is nonzero, with a trailing `+` when the fix-PR scan hit its page cap
  and the hold list may be incomplete.
- **Webmail Cognito JSON client.** `react/admin/src/auth/` speaks
  Cognito's JSON API directly, the way the Apple and Android kits do,
  ahead of dropping `amazon-cognito-identity-js` (end of support
  2027-03-01). It covers every operation the webmail uses: sign-up and
  confirmation, password sign-in with TOTP or SMS challenges, refresh,
  password reset, the recovery-email attributes and TOTP setup. It also
  includes a session holder that keeps only the refresh token, in
  sessionStorage, and refreshes single-flight. Its ID-token decoding
  handles base64url and UTF-8, which the `atob` read in `App.jsx`
  mishandles: it can throw on a claim holding `~`, `?` or `>`, and garbles
  non-ASCII text. Nothing calls the module yet; the sign-in screens move
  onto it in a follow-up.

### Changed
- **Cognito user-existence check named once.** `assign_address`,
  `new_address_admin` and `set_user_domain_access` each carried a private
  `cognito_user_exists()` and its own `cognito-idp` client; the check now
  lives in `admin_limits.py` beside the other admin-handler guards, taking
  the caller's user-pool id as an argument so every import-time environment
  read stays where it was.
- **Release-dashboard hold list as a table.** The issues holding Promote are
  listed in a table with Issue, Description, Labels, and PR columns, in place
  of a bulleted list that ran the number, title, label pills, and fix PRs
  together on one line.

### Fixed
- Apple: **New Message reachable beside the addresses inspector.** On an iPad
  the list column's navigation bar folds what it cannot seat into the system
  `•••` overflow, which draws a menu row per item — and a button labelled with
  an icon alone had no row to draw, so New Message and the `@` toggle were
  neither in the bar nor in the overflow once the inspector squeezed the
  column. They are titled now, and fold into the overflow like the More menu
  beside them.
- **Unassignable watch high-contrast colour entries.** Every generated colour
  set carried a `(watch idiom, contrast high)` entry, and actool has no slot
  for that pair: the entry never drew anything and cost one "unassigned
  child" warning per colour set — 66 of them — on every build of
  CabalmailKit, on every platform. The generator no longer emits it; the
  watch still gets the dark value it has always drawn.
- Apple: **One offline cache file per folder.** The envelope and body caches
  named a folder's files by replacing `/` and `.` with `_`, so a nested
  folder and a flat sibling spelled the same way — `a/b` and `a_b` — shared
  one file: each folder's snapshot replaced the other's, leaving neither with
  a usable offline copy of itself. Names now carry a digest of the exact
  folder path, and the files written under the old names are dropped once, at
  open, since which folder they belong to is not knowable.
- Apple: **A failed draft save no longer says a send failed.** Saving a
  draft to the server reported "Couldn't save draft: Send failed: …" on
  every failure but an offline one, an expired session or a maintenance
  window — the compose surface wrote the reason with the send's lead baked
  in, and the save path prefixed its own on top. The leads sit with their
  operation now, so a failed save reads "Couldn't save draft: The server
  couldn't complete that request (500)." and a failed send is unchanged.
- Apple: **A sign-in reply the network answered for.** A 2xx from Cognito
  whose body isn't JSON — an empty body, or a hotel or café sign-in page
  answering for it — threw Foundation's error out of the Kit, so it showed
  as "The data couldn't be read because it isn't in the correct format."
  and a cold launch dropped to the sign-in form even though the session on
  disk was fine. It now reads as "Couldn't read the server's reply." and,
  like a refresh that never reached Cognito, leaves the stored session
  alone for the first call made back on a real network.
- Apple: **A rule save or Mark All as Read the server did keep.** Both
  endpoints commit before they answer, so a 200 whose body the client
  can't read is a write that landed — but a rule save reported a failure
  and left its version behind the server's, so the next save's 409 said
  the rules had been changed on another device, and Mark All as Read kept
  the folder's unread badge and rows although every message had been
  marked read. The rule editor re-reads the committed set instead, and the
  folder's after-effects run with only the flipped count lost.
- Apple: **A refused request says what the server said.** Most of the mail
  API refuses a request as `{"Error": "<sentence>"}`, and the clients read
  only the `status` and `message` keys — so a reserved subdomain, an
  unknown domain, an empty local part or revoking someone else's address
  all read "The server couldn't complete that request (400)." instead of
  the reason. The sentence under that key is used now for a 4xx; a 500
  stays generic, since four handlers put raw exception text there.
- Android: **The resume prompt names where it goes.** The cross-device
  offer read "Pick up where you left off?" for every cursor, so accepting
  it could drop you into a feed article you had never opened with nothing
  beforehand to say so. It now names the mail folder, or the feed the
  item belongs to (its title when the feed is one this install doesn't
  know yet), and keeps the old sentence when neither resolves.
- Android: **Feed error line counts only feeds.** One sync pass reported
  catalog, per-feed and offline-queue failures in a single map keyed by
  subscription id, and the feed list showed its "Could not refresh feeds"
  line when that map was as big as the subscription list. A failed queue
  push therefore counted as a failed feed: the line appeared while a feed
  had synced fine, or stayed away when every feed had failed. The pass
  returns an `RssSyncReport` with the three kinds apart, as the Apple kit
  does.
- Android: **Load older survives an overlapping sync.** A feed's sync and
  its "Load older items" each read the whole sync-state row when they
  started and wrote the whole thing back when they finished, so whichever
  landed second put the other's cursor back: the next load re-fetched the
  page it already had, and a feed loaded to the end of its history got its
  footer back with nothing behind it. Each write now touches only the
  cursors it owns.
- Apple: **An unsubscribed folder open on screen is left alone.** Its
  banner says the folder "is not kept up-to-date automatically", but the
  list went on the folder's poller like any other — a status check every
  30 seconds and a refresh every 60 for as long as it was open.
  Subscription decides both now, from the one rule the banner is drawn
  from: an unsubscribed folder refreshes when you open it, when you pull,
  and when you tap the banner's Refresh, and subscribing or unsubscribing
  it while you are looking at it takes effect there and then.

## [1.33.0] - 2026-10-18

### Changed
- **Cache bucket objects expire two days after they are written.** The
  lifecycle rule on `cache.<control_domain>` applies to the whole bucket:
  cached message bodies and attachment parts, staged outbound
  attachments, queued Sent copies, BIMI renders, and archived DMARC and
  CAA report files. The DMARC and CAA views keep every report's rows, with
  the raw file viewable for two days; `docs/caa.md` describes how to keep
  a readable copy of CAA reports.
- **Changelog fragments for every change.** The changelog now records
  engineering history, not only user-facing release notes: every PR must add
  (or edit) a fragment unless it changes only documentation, enforced by the
  new `changelog-fragment` check. The `no-changelog` PR label no longer skips
  the fragment; it only waives the `Apple:`/`Android:` prefix, keeping a
  non-user-facing client entry out of the tester release notes.
- **One unsubscribe per feed subscription.** Of two overlapping
  `/rss_unsubscribe` requests for the same subscription, one removes it and
  the other answers 404 `unknown_subscription`, as a repeat after the first
  has finished does.
- **Subscription changes apply only to existing subscriptions.** When
  its write finds the subscription gone, `/rss_update_subscription`
  answers 404 `unknown_subscription`, and `/rss_mark_all_read` and
  `/rss_delete_folder` skip it and leave it out of their counts.
  Mark-all-read likewise flips only the unread marks that still exist
  when it writes.
- **Sign-up turns away a few more server-held names.** Self-service
  sign-up also refuses `outbound`, `sent-pending`, `bimi` and `caa`,
  names the server uses for its own storage. Accounts an administrator
  creates are exempt, as with the other reserved names.

## [1.32.0] - 2026-10-18

### Changed
- **Mail API checks the account name before it connects.** The API now
  refuses, before connecting to the mail server, an account name that is
  not all lowercase or that contains `*`. Every name the sign-up screen
  allows passes.
- **Usernames checked when an account is created.** The sign-up trigger
  now holds every self-service sign-up to the rule the sign-up screen
  shows (3 to 32 lowercase letters, numbers and hyphens, not starting or
  ending with a hyphen), requires at least one letter, and turns away
  names the mail servers reserve for their own accounts and aliases.
  Accounts an administrator creates are exempt, as with the invitation
  code. The web app's sign-up screen now shows why a name was refused.
- **Sturdier mail account sync.** The sync that creates each user's
  account on the IMAP and outbound mail servers now checks every name and
  user id before it creates anything, provisions each user on its own,
  and logs any user it skips.

### Fixed
- **Admin address creation for an address already in use.** The admin
  create-address request now answers an address that already exists, in any
  letter case, with a message that points to assigning it instead, and
  creates new addresses in lower case, as the ordinary create has since
  1.31.2.
- Apple: **No second send of a delivered queued message.** When a message
  waiting in the outbox went out but its outbox copy couldn't be deleted,
  the app could send it again on a later retry; it now retries only the
  deletion. A relaunch or a new session still sends a copy left on disk
  once more, and the server's ten-minute duplicate check catches it when it
  comes soon after. An outbox that can't be read, and a draft whose copy on
  this device can't be saved, are now reported in the Debug Log instead of
  passing silently.
- Apple: **No "already exists" after a dropped connection.** When the
  connection drops mid-request, the app now sends a second copy only of a
  request that is safe to repeat. Creating or deleting a folder, revoking
  an address, saving mail rules, adding or removing a feed or feed folder
  and importing OPML are sent once, so a change that went through no
  longer comes back as "already exists" or "changed on another device";
  the dropped connection reads as a network error instead. Emptying the
  Trash is sent once too, so a late second copy can't delete mail that
  reached the Trash after you confirmed. Archiving, moving, flagging,
  sending and signing in keep their quiet retry.
- Apple: **Clearer message when an address can't be created.** The browser
  extension (in Chrome, and the Safari extension the Apple apps embed) now
  shows the server's reason when it can't create an address, instead of raw
  server output. When the server refuses a typed address, a sign-up form the
  extension is holding waits until the address is changed; when the server
  can't be reached, the extension says so and offers Retry or Submit anyway
  rather than sending the form silently. An address that is already yours in
  another letter case is recognised rather than offered, and an address you
  submitted after a failed confirmation is no longer removed when the page
  closes.
- **Password reset keeps access to your mail.** Confirming a password reset
  also ran the step that gives a new account its system user id, so it could
  give an existing account a new id and leave its stored mail owned by the
  old one. A password reset no longer runs that step.
- **Release-dashboard hold no longer tripped by issue mentions in prose.**
  The Promote gate's fix-claim scan allowed any 30 characters between the
  fix verb and the `#N` refs, so a docs-only PR describing an issue's
  lifecycle ("#1911 closed on 2026-10-17, with #2060 and #2061 filed from
  it") held promotion as if it carried an unretested fix for the issues it
  merely filed. The scan now requires the refs to follow the verb directly,
  allowing only filler words ("for", "issue", a colon) in between; bare
  mentions, dates, and parentheticals no longer count as claims.

### Security
- **Users can change only the account details the apps set.** The sign-in
  clients the apps and the browser extension use now accept only email,
  phone number and preferred username from users, at sign-up and
  afterwards, which is all the apps' sign-up and email-verification
  screens send; the rest of an account record is set by the system or an
  administrator.
- **Invitation code kept as an environment secret.** The deploy and
  quiesce workflows now read `TF_VAR_INVITATION_CODE` from an environment
  secret, and fall back to the environment variable of the same name only
  while no secret exists. Operators should move the code to a secret and
  delete the variable.

## [1.31.3] - 2026-10-17

### Fixed
- Apple: **Feed reader mode runs no script.** An article in reader mode no
  longer runs scripts or event handlers from the publisher's markup, and
  video players now show only on the publisher's page (#1911).

## [1.31.2] - 2026-10-14

### Fixed
- **Creating an address that is already in use.** The request now answers
  with a message saying so, and repeating a request for one of your own
  addresses leaves it as it was. New addresses are created in lower case.
- Apple: **Safer reply and forward.** Quoting a message in a reply or
  forward no longer loads its remote images, and the composer keeps only
  the formatting of a quoted, pasted or dropped message.

## [1.31.1] - 2026-10-13

### Changed
- **Certificate renewal ready for shorter Let's Encrypt lifetimes.** The
  mail tiers' certificate renewal now runs daily instead of every 60 days
  and renews once half the current certificate's lifetime has passed,
  reading the lifetime off the certificate itself. The 60-day cadence would
  have left 4 days of margin on the 64-day certificates Let's Encrypt
  issues from February 2027 and let the 45-day ones from February 2028
  expire outright; daily runs also retry a failed issuance the next day.
  The Healthchecks `certbot-renewal` check moves to a daily period with a
  3-day grace. Invoke the Lambda with `{"force": true}` to renew early.

### Fixed
- **Very large folders open again.** A folder of roughly 140,000 messages or
  more failed to load with "Internal server error": the message-list
  endpoint's IMAP SORT response came back as a single line over Python
  imaplib's 1 MB line limit. The Lambda API now accepts lines up to 10 MB.

## [1.31.0] - 2026-10-12

### Added
- Apple: **The message list reopens where you left it.** Quitting or
  swiping the app away used to send every message list back to the top
  of its folder at the next launch. A list now reopens on the message
  that was at its top: in each window when the system restores your
  windows, otherwise in the window you used last. The place is kept on
  the device only, for the folder's main list in its default order.

### Changed
- Android: **Email keyboard for rule address fields.** A rule condition
  on From, To or Cc now brings up the email keyboard; Subject and Body
  keep the plain one. Autocorrect is now off on every condition value, as
  it already was on iPhone, so a value is matched exactly as typed.
- Apple: **Email keyboard for address conditions in rules.** A rule
  condition on From, To or Cc now brings up the email keyboard on iPhone
  and iPad, with @ and . on its first layer; Subject and Body keep the
  plain keyboard. The email keyboard still has a space bar, so a display
  name is as easy to type as before.
- Apple: **Rules settings without a toolbar.** The Rules screen in
  Settings no longer has a + button in a toolbar of its own. "Add rule"
  sits at the foot of the rules list on every platform, the way "Add
  flag" does in Flags. On iPhone and iPad, Edit stays at the top for
  reordering and deleting.
- Apple: **Each window comes back where it was.** On iPad, iPhone Duo,
  Vision Pro and the Mac, a window the system restores reopens on its own
  folder and message, or its own feed and article, instead of where the
  last-touched window was. The place a new window opens on, a relaunch
  after swiping the app away, and the position your other devices offer to
  pick up from now follow the window you used last, rather than whichever
  window happened to move last.

### Fixed
- Apple: **One Reply after Mark All as Read.** Marking a folder read,
  emptying Trash, or using Mark as Read or Archive on a notification no
  longer sends a menu command you had just given one window to every
  window too, which could open a reply or toggle a message in each window
  at once. Every window's message list still reloads after the change.
- Apple: **Notifications open in the window that shows them.** On iPad,
  tapping a notification opens its message in the window iPadOS brings
  forward, and a Spotlight result opens in the window that received it.
  Siri's Open Folder, and a notification shown over a compose window,
  open in the window you used last. Before, whichever window noticed
  first opened it. A window that launches on its Feeds tab now opens the
  notification it was launched from right away, instead of waiting for
  you to tap Mail.
- Apple: **iPad message list works like the Mac's.** In the iPad split, a
  hardware keyboard moves the selection with the arrow keys, Home and End,
  and Page Up and Page Down; Command-A selects every message and Escape
  clears the selection; Shift-click and Command-click extend it; checking two
  or more messages in Select mode shows "N Messages Selected" in the reader;
  and messages can be dragged onto a folder in the folder panel. The list
  had been taking the iPhone's path, because its column reports a compact
  width even on a full-screen iPad. The visionOS Mail tab's list gets the
  same treatment.
- Apple: **A message list keeps its place when the layout changes.**
  Folding or unfolding an iPhone Duo, or resizing an iPad window across
  the point where the layout changes, used to send the message list back
  to the top of the folder. It now reopens on the same message, even
  when mail arrived above it meanwhile.
- Apple: **Spotlight and notifications open a Mac window.** With every
  main window closed and Cabalmail still running, clicking a Spotlight
  result or a notification now opens a main window on that message, the
  way Open Cabalmail in the menu-bar icon does. Before, nothing opened
  until you opened a window yourself, which then showed the message.
- Apple: **Rules and Flags settings on the Mac.** Rules now sits on the
  same cards as the other Settings screens, with switches instead of
  checkboxes and no stray line under "Add rule". Neither list drags into
  order on the Mac (Flags never did, despite its "Drag to reorder"
  hint): right-click a rule or a flag, or use a rule's ⋯ menu, and
  choose Move Up or Move Down. On iPhone, iPad and Vision Pro, Edit
  still drags and each row's long-press menu has the same two items.
  Both footers now say how to reorder on the device you are using.
- Apple: **Mailbox and Feeds commands stay in their window.** On the Mac,
  Mailbox > Refresh, Mark All as Read and Expand or Collapse All Folders,
  and the Feeds menu's commands, now act only on the window in front, with
  no shared target that another command could re-aim. On an iPad window
  narrowed to the tab layout, Cmd-comma now opens the Settings tab.
- Apple: **Menus follow the window in front.** With two windows open, the
  Message, Mailbox and Feeds menus now enable according to the window you
  are in, and Cmd-Delete works there, instead of following whichever window
  last reported. While a compose window or Settings is in front, those menus
  dim; New Message stays available. In the tab layout only the tab you are
  on answers a menu command, and the Message menu follows the Search tab
  when it is in front.
- Apple: **One composer per mailto: link.** With two iPad windows open, a
  mailto: link could open a composer in each, the second one blank. A
  second link that arrived while an iPhone composer was open replaced
  the first one waiting, so only one of them opened; now both do, one
  after the other. Closing an iPad compose window returns to the window
  it was opened from, not whichever window was used last.
- Apple: **The sign-in code form stays put.** While the second-factor
  code form was up, opening another window, or following a mailto: link
  on the Mac, could send the form back to the password step, or sign in
  with a session still stored on the device instead of the one you were
  finishing. With no session stored, opening a window also cleared a
  sign-in error you had not read yet. The form, its pending code and that
  error now stay as they were.
- Apple: **Search and Mail tabs keep to themselves.** On iPhone, a narrow
  iPad window and a folded iPhone Duo, the Search tab searches all mail
  instead of narrowing itself to the Mail tab's folder, and the Mail tab
  always shows its own folder rather than the Search tab's results, so Mark
  as Read/Unread there toggles the open message again. Picking a folder in
  the Mail tab no longer ends the Search tab's search. Narrowing an iPad
  window or folding a Duo in the middle of a search now opens the Search tab
  with its field, query and results. Widening or unfolding from the Search
  tab keeps the search; from any other tab, a search left behind in the
  Search tab ends, so the wider layout shows what you were reading.
- Apple: **Settings stays open across a fold.** Folding an iPhone Duo or
  narrowing an iPad window with Settings open now lands on the Settings tab,
  and unfolding or widening from the Settings tab reopens Settings.
- Apple: **Message menu in the visionOS Mail tab.** Reply, Forward, Mark as
  Read/Unread, Flag, Move to Folder and Command-Delete now work in the Mail
  tab with a message open or several selected; they were always dimmed
  there.
- Apple: **Resume opens in the window you tapped.** With two Mac or iPad
  windows on one folder, Resume, a notification, Spotlight or Siri could
  open its message in the other window, and narrowing one of two iPad
  windows across the size-class line could hand its open message to the
  other. Each window now keeps its own place to restore, so the message
  opens in the window that was asked. A window opened after launching
  from a notification now opens where the notification took you, not
  where the app was before it.

## [1.30.0] - 2026-10-09

### Changed
- Apple: **Changes reach every window at once.** Archiving, moving or
  flagging a message in one window, by swipe, menu or selection, now updates
  it in every other window and in the reader straight away, instead of at
  that window's next refresh. Marking several messages read with Select
  moves the folder's unread count at once, and puts it back if the server
  refuses.
- Apple: **Folder and All Feeds order sticks too.** The Order menu now sits
  above every feed list, not just a single feed's, and a feed folder and
  the All Feeds list each open in the order you last picked for them, on
  this device and your others. A folder's order is its own merged list's;
  the feeds inside keep theirs.
- Apple: **Feeds keep their place across a fold.** Narrowing or widening
  an iPad window, or folding and unfolding an iPhone Duo, while reading a
  feed item now comes back to that item. On the Mac and iPad, a feed item
  reopened at launch appears just after its list has loaded, as on iPhone.
  Tapping Resume on a feed banner opens it in the window you tapped, and
  opening a message from a banner, a notification or Spotlight while a
  feed is showing now shows the message instead of staying on the feed.
- Apple: **A folder open in two windows is checked once.** With the same
  folder open in more than one window, the app now checks it for new mail
  once per interval rather than once per window, and every window updates
  from that one check. New mail still shows within about 30 seconds.
- Apple: **A multi-message selection survives a layout change.**
  Narrowing an iPad window to the compact layout, or folding an iPhone
  Duo, used to clear the messages you had selected; now the list comes
  back in Select mode with the same messages checked. Widening it again,
  or unfolding, keeps them too.
- Apple: **Resume moves only the Vision Pro window you tapped.** With
  several Cabalmail windows open on Apple Vision Pro, tapping Resume on
  the "pick up where you left off" banner moves the window you tapped,
  as it now does on iPad and Mac.
- Apple: **Each window keeps its own place in mail.** With two iPad
  windows open, narrowing or widening one keeps its own folder and message
  instead of picking up the other window's. Widening a narrow window (or
  unfolding an iPhone Duo) while on the Search, Addresses or Settings tab
  and narrowing it again brings the tab bar back on that tab. Tapping
  Resume on the "pick up where you left off" banner moves only the window
  you tapped.
- Apple: **Each window keeps its own search.** With two iPad or Mac
  windows open, a search in one no longer shows up in the other; each
  window keeps its own query and results, and still keeps them when it is
  narrowed or widened, or when an iPhone Duo is folded or unfolded.

### Fixed
- Apple: **Message list refreshes and paging no longer race.** A new
  message no longer drops out of a small folder when two refreshes overlap
  (#1820). Folder messages no longer land among search or filter-pill
  results when a page was still loading as the search started (#1870). A
  folder whose server count runs high stops re-asking for the same empty
  page, and scrolling up from a scrollbar jump fills the rows just above
  first (#1823).
- Apple: **Unread pill matches the sidebar.** A message list's Unread
  count is now the same number as its folder's sidebar badge, and its
  Flagged count moves with the same changes: archiving, moving, flagging or
  deleting from the list updates both pills at once, as the badge already
  did; Mark All as Read zeroes the Unread pill without waiting for the list
  to reload; reloading or leaving a search no longer shows 0 until the
  server answers; and a folder opened offline shows its saved count on its
  badge as well as its pill.
- Apple: **Reader actions reach search results and stay in their window.**
  Archiving, deleting or moving a search result from the reader now removes
  its row and moves the reading pane on, as it does in a folder. With two
  iPad or Mac windows open, archiving or marking read with "then go to"
  moves only the window you acted in; the other window drops the archived
  row, and closes it only if it was reading that message.
- Apple: **Messages removed from search leave the offline copy.**
  Archiving, moving or deleting a search result now also removes it from
  its folder's offline list and saved body, so it no longer shows there
  offline until the folder next refreshes. Moving a message from the
  reader, or deleting it forever, now updates the folders' unread counts at
  once.
- Apple: **Home, End and the arrow keys scroll search results.** On the
  Mac, End and Home in search results (or in a folder narrowed by the
  Unread or Flagged pill) now jump to the last and first result, and the
  arrow keys keep the selected message on screen. Before, the selection
  moved but the list stayed put, so it slid out of view (#1868).
- Apple: **Unread counts no longer bounce back after a mark-read.** A
  refresh, the sidebar's count or the app badge's poll that was asked for
  before a message was marked read (or unread, archived or moved) could
  answer with the count from before and put it back until the next refresh.
  Each now takes only the direction of the changes still on their way.

## [1.29.0] - 2026-10-08

### Added
- Apple: **Counts on the feed list's pills.** The All, Unread and Flagged
  pills above a feed's items, a folder's or All Feeds now show how many
  items each holds, as the message list's pills do, and the numbers follow
  every read and flag mark, whichever window or device made it. They count
  the items the device holds, the same ones the list scrolls through.
- **Stored order for feed folders and All Feeds.** A feed folder now keeps
  the order its merged list opens in (`ordering_mode` on the folder, set
  through `/rss_update_folder`; folders created before this read newest
  first), and the All Feeds list keeps its order in the synced preference
  `order:feeds:all`. A folder's order applies to its own list only; the
  feeds inside keep theirs.

### Changed
- Apple: **Feeds get their server connection directly.** No visible change.
  The app used to find its feed client by checking whether the mail API
  client happened to be one too, so a different mail client would have
  switched Feeds off without an error. The feed client is now passed in
  where the app sets up its session, and the feed sync is built from that
  same client.
- Apple: **A feed's list order sticks.** The order you pick from the Order
  menu above a feed's items is now the order that feed opens in next time,
  on this device and your others, the way the All / Unread / Flagged choice
  already sticks. It is saved to the feed, so Android, which already saved
  it, and the feed's settings sheet show the same order. Folder and All
  Feeds lists still open newest first.
- Apple: **Feed reader's View menu stays on the bar.** On iOS 27, when the
  feed reader's navigation bar runs out of room, its View menu is now the
  last item to fold into the system overflow, as the mail reader's More
  menu is. It is the only way to reader view, remote content and the
  article on iPhone, so it no longer risks disappearing first.
- Apple: **Feed rows in the sidebar match the folder rows.** The name of a
  feed or feed folder with unread items is now in the accent green, as an
  unread mail folder's name already was, and its icon and name sit 2 points
  further apart, as a folder's do. A feed folder with nothing in it no
  longer carries a hidden disclosure button. On Apple Vision Pro, feed rows
  highlight when you look at them, the way folder rows already did.
- Apple: **One shared definition for the notification hand-off.** No
  visible change. The notification extension, which turns "New mail" into
  the sender and subject, used to keep its own copy of the names and token
  format the app uses to hand it the server address and sign-in, so a
  rename on one side would have quietly turned every notification back
  into "New mail". Both now read them from one small shared module, and a
  test pins each value. Nothing should look or behave differently;
  anything that does is a bug worth reporting.
- Apple: **One count badge for folders and feeds.** The unread and total
  counts beside mail folders and feeds in the sidebar now share one look:
  full-strength digits that keep their width as a count changes, in the
  same capsule. Folder counts were a lighter grey before, and feed counts
  sat in a smaller, heavier capsule. VoiceOver now reads a folder's count as
  "4 unread" (or "30 items", "4 unread of 30") as it already did for feeds.
- Apple: **One title menu for mailboxes and feeds.** The menu behind the
  message list's mailbox name and the one behind the feed list's feed or
  folder name are now built from the same rows and, on the Mac, sit in
  the toolbar the same way, so they list, check and switch alike. Picking
  the mailbox or feed that is already open still leaves it open.
- Apple: **One shared definition for the push message reference.** No
  visible change. A new-mail push names its message with a small
  reference, and the server's reply when the notification asks for the
  sender and subject carries the message's confirmed number. The
  notification extension, the app and the Mac's own notifications each
  spelled those two formats separately; they now share one definition,
  with tests for the cases where the push carries no number or no message
  ID. Nothing should look or behave differently; anything that does is a
  bug worth reporting.
- Apple: **The Safari extension's server and private-link stores move
  into the shared module.** No visible change. The two small stores the
  Safari extension reads, the server the app is signed in to and the
  short-lived private-link rows, were compiled into the extension from
  the app's own source folder by path. They now live in the shared module
  the extensions link, beside the notification hand-off, and a pull
  request that changes the token store now runs the extension's tests.
  Nothing should look or behave differently; anything that does is a bug
  worth reporting.

### Fixed
- Apple: **Siri and the feed screens no longer read out a server's raw
  reply.** When a request failed with a server error, a Siri or Shortcuts
  action (Check Inbox, create an address) and the feed sheets and sidebar
  showed the reply itself: JSON such as `{"message": "Internal server
  error"}`, a whole HTML error page, or nothing at all. They now say the
  same sentence the rest of the app does, such as "Internal server error."
  or "The server couldn't complete that request (502)."
- Apple: **"Load older items" no longer loses its place.** When a feed
  refreshed while older items were loading, the refresh could put back
  where "Load older items" had got to, so the next press fetched items
  already shown, or the button came back after the feed's history had run
  out. A refresh and a load of older items now each record only their own
  progress (#1938).
- Apple: **A feed's Mark All as Read can no longer half-apply.** If the
  device's feed store failed partway through, the feed could end up marked
  read on this device with nothing queued to tell the server, so it stayed
  read here and unread everywhere else. The mark and its queued push are
  now written together or not at all (#1939).
- Apple: **Feeds from the account that signed out no longer show for the
  next one.** A feed refresh still running when you signed out could write
  that account's feeds and items back after the sign-out had cleared them,
  so the next account to sign in on the same device briefly saw them in its
  Feeds sidebar until its own first refresh finished. The signed-out
  session's feed store now takes no further writes (#1937).
- Apple: **Feeds refresh once, and one broken feed no longer stalls a
  list.** Opening the app, the Feeds sidebar and a feed list used to start
  two or three overlapping refreshes of every feed, fetching the feed list
  twice over; they now share one. Refreshing a folder or All Feeds used to
  stop at the first feed that failed, leaving the feeds after it and any
  read or flag changes made offline unsent until the next refresh; every
  feed is now tried, four at a time, and the queued changes still go. The
  sidebar's "couldn't reach the server" line no longer appears when only
  some feeds, or the queued changes, failed (#1904).
- Apple: **Open feed lists keep up with refreshes and order changes.** A
  feed list left open while the Feeds sidebar refreshed didn't show the new
  items until it was opened again, and an order changed in a feed's
  settings, or on another device, didn't reach a list already showing that
  feed. The sidebar, the item list and the reader now follow the feed store
  itself, so new items, read and flag marks and order changes reach every
  open feed view, in every window, whichever one made them.
- Apple: **Feed switcher on a wide iPad.** On an iPad with the folder list
  beside the content (landscape, or a wide window), a feed list's name at
  the top of the column lost its menu for switching to another feed or
  folder, and its toolbar folded buttons into an overflow. The name and
  its menu now sit in a row at the top of the list, as a mailbox's do, and
  New Message stays in the toolbar.
- Apple: **Going back from the inbox at launch stays on the folder list.**
  On iPhone, the app opens on the inbox as it launches. Going back to the
  folder list before that list had finished loading pushed you into the
  inbox again as soon as it arrived, which on a slow connection could take
  a few seconds. The folder list now stays put.
- Apple: **The New Folder sheet says why a folder couldn't be created.**
  When creating a folder failed, for example because a folder by that name
  already existed, the sheet stayed open with no explanation, and the
  reason went to the folder list behind it. The sheet now shows the reason
  below its fields, and the folder list no longer does.

## [1.28.0] - 2026-10-07

### Changed
- Apple: **Feed filter pills match the message list's.** The All, Unread
  and Flagged pills above a feed's items now look like the ones above a
  mailbox: the same rounded shape and highlight, and they stack instead of
  squeezing when the column is too narrow for the row. VoiceOver now
  reports the selected pill in the message list and the feed list, as it
  already did in the sidebar filter rows.

### Fixed
- Apple: **A screen that leaves mid-load no longer keeps a "cancelled"
  error.** When the folder sidebar, the Feeds sidebar or a feed's list went
  off screen while it was loading (on iPhone, the launch opens the inbox
  over the folder sidebar at once), the load's cancellation showed as
  "Couldn't reach the server. cancelled.", and the sidebars kept it until a
  manual refresh. Such a load now shows nothing, and the sidebar loads
  again the next time it appears. The message source and Move to Folder
  sheets and the notification folder picker do the same.
- Apple: **A cancelled request no longer reads as a network failure.** When
  the app itself cancelled a request (a sheet or window closed while it was
  loading), the request was reported as "Couldn't reach the server.
  cancelled." It now reads as cancelled, and a message whose loading is
  cancelled goes back to its spinner instead of an error with Retry. A
  launch whose window closes while it is starting still uses the saved
  server settings, as before.
- Apple: **Badge after Check Inbox and signing out.** If Siri's or
  Shortcuts' Check Inbox was still waiting on the server when you signed
  out, or signed out and into another account, its answer could put the
  signed-out account's unread count back on the app badge. The badge now
  keeps only counts from the account that's signed in.
- Apple: **A session that can't be saved no longer passes as offline.**
  If the app renewed your session at launch but the device's keychain
  wouldn't save the renewed sign-in, the launch carried on as if offline
  with the old, expired one, and every later request renewed it again. It
  now stops on "Couldn't read or save data on this device." and keeps the
  saved session for the next launch. Other keychain failures also read as
  a problem on the device rather than "The connection failed."
- Apple: **A message the server couldn't prepare no longer reads as a
  network failure.** When the server failed to prepare a message for
  download, the app tried to fetch the word "Error" as an address and
  showed "Couldn't reach the server. unsupported URL." It now says
  "Couldn't read the server's reply. fetch_message returned no presigned
  URL." without the extra request, and a sender logo that fails the same
  way is looked up again later instead of staying blank.
- Apple: **Signing out no longer risks leaving queued mail behind.** If a
  queued message was being retried at the moment you signed out and that
  retry failed, it could be written back to the device's outbox after
  sign-out had cleared it, and then be sent by the next account to sign in
  on the device. A message removed from the outbox now stays removed.
- Apple: **A reply the app can't read says so.** When the server answered
  with something other than the data the app expected (an error page or an
  empty reply in place of a message, folder list or rule set), the app
  showed "The data couldn't be read because it isn't in the correct
  format." It now says "Couldn't read the server's reply." and names the
  request that failed, and the feed reader no longer shows a raw decoding
  dump for the same failure.

## [1.27.1] - 2026-10-06

### Fixed
- Apple: **Badge after signing out.** Signing out while the Inbox count was
  being refreshed could put the signed-out account's unread count back on
  the app badge and the Mac menu-bar count, where it stayed until the next
  sign-in. The badge now stays cleared.
- Apple: **Sender logos come back after an offline start.** A logo lookup
  that failed because the app was offline was remembered as "no logo" until
  the app was relaunched, even across signing out and back in. A failed
  lookup is now asked again the next time that sender's avatar is drawn, so
  logos return as rows are scrolled into view or a message is opened.
- Apple: **Notification Archive after switching accounts.** The Archive
  button on a new-mail notification remembered the first account's archive
  folder and kept using it after signing in to another account on the same
  device. It now always moves the message to Archive, the same folder the
  in-app archive uses.
- Apple: **Cross-device resume position.** In a few cases, after jumping to
  a message in the folder already open (from the resume prompt, a
  notification, Spotlight or Siri), or after closing a message, the
  position offered to your other devices could still carry the reading
  position of the message read before. It now carries only the reading
  position of the message it names.
- **Another account's notifications after a failed sign-out.** If signing
  out could not reach the server (offline, say), the device stayed
  registered for that account's pushes, and after another account signed
  in on the same device those notifications kept arriving, with Mark as
  Read and Archive acting on the new account's mail. Registering a device
  for push now removes any other account's registration of it, using a
  new `by_device_token` index on `cabal-push-tokens`.

## [1.27.0] - 2026-10-06

### Changed
- Apple: **One connection per account.** Signing in, restoring the last
  session and signing out now live in one session manager, and
  notification actions, Siri and Shortcuts use the signed-in session's
  connection instead of opening their own. When one of them starts the app
  in the background, the connection it opens is the one the app then uses,
  so two can no longer both retry a message waiting in the Outbox. Nothing
  else should look or behave differently; anything that does is a bug
  worth reporting.

## [1.26.0] - 2026-10-06

### Changed
- Apple: **Shared mail state moved into one store.** The folder unread and
  total counts, the Inbox count behind the app badge, and the bookkeeping
  that keeps the message list, the reader and the composer in step now
  live in one mail store instead of the app's top-level state. Nothing
  should look or behave differently; anything that does is a bug worth
  reporting.

### Fixed
- Apple: **Notifications stay with the account they arrived for.** Signing
  out now clears the app's delivered notifications, so their Mark as Read
  and Archive buttons can no longer act on the next account's messages, and
  a notification tapped before sign-in finished opens only if the same
  account signs in. Before, both carried over to whichever account signed in
  next.

### Security
- **source-map-js 1.2.2.** Patches an event-loop denial of service through
  indexed source-map section offsets (CVE-2026-93749) in the build-time
  dependency trees of the admin app and the browser extensions.

## [1.25.1] - 2026-10-06

### Fixed
- Apple: **A search result you read loses its unread dot.** Opening an
  unread message from the search results, or marking it read or unread in
  the reader, now updates its row in the results at once, as it does in a
  folder's list. Before, the row kept its unread dot until the next search.
- Apple: **Search results that share an ID now act on their own message.**
  A search across folders can list two messages under the same ID, or a
  message you sent yourself in both Inbox and Sent. Each result now
  remembers which folder it came from, so selecting, swiping, flagging,
  marking read or unread, moving, archiving, deleting, dragging, or opening
  one of them reaches exactly that message. Ticking one no longer selects
  both, the reader opens the copy you picked, and bulk actions no longer
  leave these results unchanged with a note telling you to act on them from
  their own folders. A result repeated where two pages of results meet is
  listed once.

## [1.25.0] - 2026-10-06

### Added
- **Deployment descriptor for the Linux client.** `cabalmail-kit` fetches
  `https://{control_domain}/config.json` and decodes it into a `Deployment`
  carrying the mail domains, API endpoint, and Cognito pool. It refuses a
  descriptor whose API endpoint is not HTTPS or that names a different control
  domain from the one it was fetched from. Each fetch is cached at
  `$XDG_CACHE_HOME/cabalmail/deployment.json`, and the cache answers only when
  the deployment cannot be reached, times out, or answers with a retryable
  status. Every kit request goes through one HTTP client: `reqwest` on rustls
  with the system trust store, HTTPS only on every redirect, and bounded by
  timeouts. The Arch package builds with LTO off, which the TLS library's C
  code requires. A new workspace check fails if the kit's descriptor fixture
  drifts from the keys Terraform's `config.json` template and `domains` module
  write.

### Changed
- Apple: **Shared app code moved into one module.** The iPhone, iPad,
  Vision Pro and Mac apps now build their shared screens, view models and
  app state from a single `CabalmailUI` module, sorted into folders by
  feature, instead of each app compiling the same loose source files.
  Nothing should look or behave differently; anything that does is a bug
  worth reporting.

### Fixed
- Apple: **Mark All as Read keeps a folder's messages for offline use.**
  Marking every message in a folder read deleted the folder's saved list,
  so a folder marked from the sidebar while another was on screen showed no
  messages offline until it was next opened online, and its messages
  dropped out of Spotlight. The saved list is now kept, marked read.
- Apple: **Unread changes that finish after you sign out are dropped.** If
  a move, archive, flag change, delete or bulk mark-as-read was still on its
  way to the server when you signed out, its effect on the unread counts
  could land on the next account to sign in on the device and be saved as
  that account's own counts for offline use.

### Security
- Apple: **A signed-out session can no longer act as the next account.**
  Work still running from a session when you signed out (on a slow
  connection, a message still loading, for example) could send its next
  request with the credentials of the account that signed in after it, such
  as marking that account's message with the same number in the same folder
  read. A session that has signed out now sends nothing more.
- Apple: **Private links stop leaving the address in Safari's history.**
  "Open in Private Window" hands the browser a redirector page and relied on
  the extension deleting that page's history entry afterwards -- but Safari's
  extension engine implements no history API, so on Safari the entry stayed,
  with the link readable in it. The macOS app now gives Safari an opaque token
  instead and the extension gets the address from the app's shared container,
  so any entry left behind records that a private window was opened and not
  what was opened. Chrome, which does delete the entry, is unchanged.

## [1.24.0] - 2026-10-05

### Changed
- Apple: **Debug Log lines arrive in order, and reach Console.** Each line
  used to reach Settings → Debug Log a moment after it was written, so
  lines written close together could appear out of order. They now land
  in the order they were written, and the composer's errors, which went
  only to the system log, show there too. Every line also goes to the
  system log under the `com.cabalmail.Cabalmail` subsystem, with its text
  marked private, so Console shows it only while a debugger is attached
  or once private data is enabled for that subsystem.
- Apple: **The message list and reader stop writing diagnostic logs.**
  Both wrote a line to the system log at each step of loading a page of
  mail or opening a message, where a sysdiagnose could pick it up. The
  logging was left over from bugs that have since been fixed, and it is
  now taken out.

### Fixed
- Apple: **Closed compose windows no longer keep saving to Drafts.** On
  macOS, a compose window restored at launch or opened from a mailto: link
  stayed alive invisibly after you closed it. The next message you wrote
  was then also saved to Drafts from that hidden window every minute, with
  only the quoted text, until the app quit, and a mailto: draft you had
  discarded could come back. Signing back in after a sign-out or an expired
  session did the same with the last message each closed window had shown.
  Closed windows now stay empty.
- Apple: **The iPad Settings gear opens Settings in one window.** With two
  iPad windows open, the gear on the folder panel opened Settings in every
  window at once. It now opens it only in the window you tapped, like the
  Settings menu command.
- Apple: **The app opens when the sign-in service is busy.** If the sign-in
  service throttled or failed the session refresh at launch, the app stopped
  on the sign-in form with the service's error, such as "Server error: Rate
  exceeded". It now opens your mail from the device, as it does offline, and
  refreshes the session later.
- Apple: **Readable errors when a list action fails.** A failed swipe,
  flag, move, bulk action, purge or search in the message list showed
  internal text such as `network("offline")`; it now shows the same message
  as everywhere else, such as "Couldn't reach the server. offline."
- Apple: **No "cancelled" banner after leaving a list mid-refresh.** A
  background refresh still running when you left a message list, for
  instance to open a message, left "Couldn't reach the server. cancelled."
  at the top of the list when you came back. On iPhone, leaving the list
  also stopped it watching for new mail until the folder was reopened, so
  new mail only arrived with the once-a-minute refresh. The list now
  refreshes when you come back to it and starts watching again.
- Apple: **Long message lists stay in step with changes made elsewhere.** In
  a folder of more than 50 messages, a message deleted or moved on another
  device could stay in the list as a dead row, and the next page then
  skipped a real message; the dead row also came back after switching
  folders or relaunching. New mail arriving while you were scrolled deep did
  the same when you scrolled back up. The list now notices when its messages
  have moved on the server and reloads the rows around where you are, and
  forgets a deleted message on the device once a reload confirms it is gone.
- Apple: **Back waits while a verification code is checked.** Back to sign in
  is unavailable while the code you entered is being verified, so the password
  form can no longer appear over a sign-in that then completes.
- Apple: **A sign-in code entered too late says the session expired.** A
  two-factor code sent after the three minutes the sign-in allows was
  reported as "Incorrect username or password." although the password had
  been accepted. The form now says the session expired and to sign in again.
- Apple: **Your folders and message counts are shown while offline.** The
  folder list and each folder's message counts are now kept on the device.
  An app opened without a connection shows your folders and their unread
  badges in the sidebar, the folder menu above the message list still
  switches between them, and the All, Unread and Flagged counts above the
  list show the folder's counts as last seen. Before, the sidebar's Mail
  section was empty and those counts read 0. The folder list now also
  reloads by itself when the connection comes back, instead of waiting for
  Reload.
- Apple: **Your addresses are available to compose while offline.** The
  address list is now kept on the device, so a message written without a
  connection can be sent from any of your addresses and wait in the outbox.
  Before, an app opened offline had no addresses to offer, so an account
  with no default From address could not send at all, and a reply written
  offline went out from your default address instead of the address the
  original message was sent to.
- Apple: **Refresh no longer empties the message list while offline.** On
  macOS, Refresh with no connection cleared the list and deleted the
  folder's saved copy, so its messages stayed gone until the connection came
  back, on the next launch too. Refresh and a change of sort order now leave
  the list as it is when the server can't be reached, and leaving a search
  or the Unread or Flagged filter offline brings the folder's saved messages
  and counts back instead of an empty list.
- Apple: **Unread and Flagged counts keep up while a filter is on.** With
  the Unread or Flagged filter showing, new mail didn't move the filter
  counts or the folder's sidebar badge, and after Refresh the filter counts
  read 0. They now follow the folder.
- Apple: **Readable errors for failed actions.** Marking a message read or
  flagged, deleting or moving it from the reader, loading compose's From
  addresses, sending, creating an address (also on Apple Watch) and the Siri
  and Shortcuts actions could show an internal error code such as
  `network("offline")`. They now show the same plain wording as the rest of
  the app, such as "Couldn't reach the server."
- Apple: **Attachments stay attachments in the reader.** A `.txt` file
  attached to an HTML message showed as the message's plain text, and an
  `.html` file attached to a plain message showed as the message itself; the
  reply quoted it and Spotlight indexed it. Parts sent as attachments are now
  only listed as attachments, as the web app already did. Separately, two
  messages in different folders could share attachment files, so opening or
  forwarding one message's attachment could use the other message's file,
  and two attachments with the same name showed as one. Each reader now keeps
  its own attachment files, under names that never collide.
- Apple: **Opening a message is more forgiving offline and after a
  failure.** A message whose text was already on the device could fail to
  open offline, with "Couldn't reach the server.", when it was opened from a
  search or a folder whose list had not been loaded; it now opens from the
  device. Dragging such a message out works the same way. A message whose
  text arrived but could not be saved on the device no longer fails to open.
  And a message that failed to load now tries again when you come back to
  it, instead of staying on the error until Retry.
- Apple: **Requests hand back their background time.** On iPhone, iPad
  and Vision Pro, each request to the server asked iOS for extra time to
  finish in case the app went to the background, and never handed that
  time back. Once the app was in the background and the time ran out,
  iOS could end the app, so it started over when you came back to it.
  Each request now hands the time back as soon as it finishes.
- Apple: **Refresh and sort respect the search you ran.** Refresh on the
  search screen searched for whatever was typed in the field, even if it
  hadn't been submitted; it now re-runs the search you submitted. The sort
  menu stayed available during a search, though search results always come
  newest first, and choosing a sort there cut a long search back to its
  first 50 results. The menu is now unavailable while a search or the
  Unread or Flagged filter is showing, and the folder's own sort is kept for
  when you leave the search.
- Apple: **Bulk actions on search results no longer change the wrong copy
  of mail you sent yourself.** A message you send yourself is filed in both
  Inbox and Sent, and in a small mailbox the two copies can share an ID.
  Marking read or unread, flagging, moving, archiving, or deleting a
  selection that held one of them in a search across folders changed only
  one copy, which could be the one you weren't looking at. Dragging a
  selection to a folder did the same, and also moved both of two different
  messages that shared an ID. Those copies are now left unchanged like other
  results that share an ID. The note saying so stays pinned at the bottom
  of the list however far it is scrolled, until you dismiss it or act
  again, and it now tells you to act on them from their own folders, since
  the reader opens only the first of two identical copies.
- Apple: **Signing out leaves nothing for the next account.** The sidebar's
  folder counts and subscribed folders, a Spotlight result tapped while
  signed out, and the files of attachments you opened now go when you sign
  out. The next account to sign in on the device used to start from the last
  one's counts until its own arrived, could be taken to a message the last
  account's search result pointed at, and could open the last account's
  attachment files.
- Apple: **Folder counts that arrive while you sign out are dropped.** A
  folder's message counts that the server sent while sign-out was still
  under way (on a slow network, for example) could appear in the sidebar of
  the next account to sign in on the device, and that account could then
  save the last account's message total as its own for offline use.
- Apple: **Sign Out always signs out.** On the Mac, Sign Out in Settings
  while the app was still opening (on a slow network) left you signed in, and
  the mailbox appeared anyway. Sign Out now waits for the opening to finish
  and ends that session. Signing out, or back in, while the app was ending an
  expired session could also run the sign-out twice, show "session expired"
  on a sign-out you chose, or sign the new session straight back out.
- Apple: **An unreadable saved session no longer blocks every launch.** If
  the sign-in saved on the device could not be read (damaged, or saved in an
  older format), every launch stopped on "The data couldn't be read because
  it isn't in the correct format." until the user signed in again. The app
  now discards it and opens the sign-in form with your username filled in and
  a note that the session expired.
- Apple: **Rule fields, flag reordering, and the feed reader on visionOS
  match iPhone.** On visionOS, a mail rule's condition and forward-address
  fields now leave the first letter lowercase, and the forward-address
  field brings up the email keyboard. The Flags settings page gains the
  Edit button for reordering flags, the feed reader shows its title inline
  in the bar, and an article's page goes back and forward with a swipe, as
  on iPhone and iPad.
- Apple: **A message list left open offline stops retrying every 2
  seconds.** The list checks its folder for new mail by polling the
  server. When the server could not be reached, it tried again every 2
  seconds for as long as the list stayed on screen. It now waits longer
  after each failed try, up to a minute, and resumes its normal checks as
  soon as the server answers.
- **Messages in nested folders open on iPhone, iPad and Mac.**
  `/fetch_message` signed its link to the raw message for the folder path
  the client sent (`Parent/Child`), but the message is cached under the
  server's own path (`Parent.Child`), so for any message in a nested folder
  the link pointed at nothing. The Apple reader loads every body through that
  link and showed a server error instead, and the web app's View source
  failed the same way. The link now points at the cached copy.

### Security
- Apple: **Your username is no longer kept in the Keychain.** Signing in,
  and the watch picking up the iPhone's session, also saved your username
  in the Keychain for the direct IMAP/SMTP connection the app no longer
  has. Nothing read it any more. The app no longer saves it, and the first
  launch after updating deletes any copy an earlier build left behind.
- **Admin app's `axios` dependency bumped to 1.20.0.** Resolves seven high
  severity advisories affecting versions before 1.20.0: a Node HTTP adapter
  prototype-pollution gadget enabling request socket hijack (CVE-2026-101905),
  an unenforced `maxRedirects: 0` in the fetch adapter enabling redirect-based
  SSRF (CVE-2026-101907), a ReDoS in the `data:` URL parser (CVE-2026-101903),
  a ReDoS in proxy-bypass host normalization reachable via a redirect
  `Location` header (CVE-2026-101906), a prototype-pollution gadget in
  `toFormData` options (CVE-2026-101909), an HTTP/2 adapter that bypassed
  configured DNS lookup and proxy controls (CVE-2026-101898), and an
  unhandled `error` event during HTTP/2 session initialization that could
  crash the process (CVE-2026-101901).

## [1.23.0] - 2026-10-04

### Added
- **Tap-time watermark for `/rss_mark_all_read`.** The endpoint takes an
  optional `watermark` (ISO 8601), clamped to the server's now and never
  moved backwards, and flips explicit unreads only up to it. A client
  replaying a mark-all-read queued offline sends the moment of the tap, so
  items that arrived in between are no longer marked read. Requests
  without the field behave as before.

### Changed
- **Apple builds and tests run on every pull request.** `apple.yml` now
  triggers on PRs touching `apple/**`: CabalmailKit tests on macOS and the
  iOS simulator, both app-layer suites (which compile the iOS and Mac
  apps), and unsigned visionOS and watchOS builds, summed up in one
  `apple-gate` check. Previously a PR got only SwiftLint, and every build
  and test ran after merge. A PR run never reaches the approval gate or
  the uploads, and a newer push to the PR cancels its stale run. The
  iOS-hosted app-layer suite now also gates the TestFlight upload, and
  `lint.yml`'s SwiftLint job moves to the same `xcode-27` image as
  `apple.yml`.
- Apple: **The iPhone mail reader keeps the tab bar, like the feed reader.**
  Opening a message used to hide the Mail / Feeds / Addresses / Settings
  tabs and put the reader's actions in a bottom toolbar. Reply, read/unread,
  archive/delete and the "…" menu now sit in the navigation bar at the top,
  the way the feed reader shows its controls, and the tabs stay on screen.
  Flag moves into the "…" menu on iPhone, with custom flags under Flags,
  and the menu also offers Reply, Reply All and Forward. On iOS 26 and
  later, a message's text and a feed item's text run underneath the tab bar
  and show through the glass instead of stopping at a black strip; the last
  line still scrolls clear of the bar. The in-app article view still stops
  above the bar, so a site's cookie or subscribe banner stays tappable. A
  narrow iPad window (Slide Over or a narrow Split View) gets the iPhone
  layout; full-width iPad keeps its bottom action bar.

### Removed
- Apple: **Direct IMAP and SMTP client code.** The hand-rolled IMAP and
  SMTP socket clients, their parser and connection layers, and the
  network-path monitor that only served them are gone, along with their
  tests (about 2,300 lines of source and 870 of tests). Mail has gone
  through the Cabalmail API since issue #371, so nothing in the app
  used them. The mail protocol interface also drops the connect,
  disconnect, append, single-part fetch, and UID-range calls that were
  no-ops or unused against the API, and three error cases only that
  code could raise.

### Fixed
- Apple: **Sign-in recovers after a rejected token.** When the server answers
  401, the app now asks Cognito for a fresh token instead of replaying the one
  it just had refused, which it did whenever that token still looked unexpired
  by the device clock (a skewed clock, or a token revoked server-side). Several
  requests rejected at once now share a single refresh.
- Apple: **Bulk actions on search results no longer hit a second
  message.** Message IDs are only unique within a folder, so a search
  across folders could show two results with the same ID, and selecting
  one selected both. Marking read, flagging, moving, or archiving that
  selection acted on both messages, and marking read or flagging could
  crash the app. Those messages are now left unchanged with a note
  saying why, and the rest of the selection is acted on as before; open
  each one to act on it.
- Apple: **A damaged feed cache can no longer stop mail from starting.**
  The on-device feed database migrates each schema step in a transaction,
  so an interrupted upgrade no longer leaves it half-applied, and a cache
  that still cannot be opened (corrupt, half-migrated by an older build,
  or from a newer one) is deleted and rebuilt from the server. If even
  that fails, the app starts without feeds instead of failing sign-in.
- Apple: **Feed lists no longer skip or repeat items as you scroll.** The
  next page of a feed list was fetched by position, so items you read in
  the Unread view pushed unread items past the page boundary, where they
  never appeared, and items synced in while you scrolled showed up twice.
  The list now continues from the last row shown and drops any row it
  already has.
- Apple: **Offline "mark all read" no longer swallows newer items.** A
  feed's mark-all-read made offline is replayed with the time you tapped
  it, not the time it reached the server, so items that arrived in between
  stay unread on every device.
- Apple: **Opening the app offline shows your cached mail.** A launch
  with no network used to land on the sign-in form, because the app
  fetched its server configuration before anything else and never kept a
  copy. It now remembers the last good configuration and, when the
  session can't be refreshed for lack of a connection, opens with the
  saved sign-in so the cached mailbox, Outbox and feeds stay readable
  until the network returns.
- Apple: **Queued mail that can't be sent is kept and shown, not dropped.**
  A message queued while offline used to be deleted after ten failed
  retries with nothing on screen, and a flapping connection could spend
  all ten in seconds. Retries now back off over time (30 seconds,
  doubling to an hour), and a message that still fails stays in the
  outbox with a banner offering Retry, or Discard / Keep for Later when
  you close it. Queued messages and local drafts that can't be read are
  moved aside to a quarantine folder instead of being deleted, and both
  are now stored with a schema version so a later update can migrate
  them rather than lose them.
- Apple: **A failed delete or move from the reader puts the message back.**
  Archiving, deleting, or moving a message from the reading pane removes
  its row from the list straight away. When the server refused, the row
  stayed gone, and the folder's message and unread counts stayed short,
  until a later refresh. The row now comes back where it was, unread
  again if archiving had marked it read, alongside the error banner.
  Permanent delete from Trash recovers the same way.
- Apple: **A session that expires at launch signs you out reliably.** The
  app only began listening for an expired session a moment after it
  started a session, and the expiry signal is not replayed. A refusal that
  landed in that gap, most likely at launch while the app was still busy
  starting up, was missed, and the app could stay in the mail shell with
  Settings ▸ Account reading "Signed in". The listener is now in place
  before the session goes live, so a refusal at any point signs you out
  with the "Your session expired" explanation.
- Apple: **Menu commands and drags act in one window.** With two iPad or Mac
  windows open, a menu command or shortcut (Reply, Mark as Read, Flag, Move,
  Refresh, the Feeds menu, Settings) acted in every window at once, so Reply
  opened two drafts; it now acts only in the window in front. Dragging a
  message onto a folder sent the move once per open message list, which could
  show a spurious error; only the list the drag came from performs it now.

### Security
- Apple: **Folder names kept out of diagnostic logs.** The temporary
  message-list diagnostics logged folder names in the clear, so they could
  appear in a sysdiagnose. They are now redacted; the rest of each
  diagnostic line is unchanged.
- Apple: **Feed site data is cleared on sign-out and after any sync.** The
  per-feed website data an article view keeps (cookies, publisher logins)
  survived sign-out, and when a feed was unsubscribed on another device it
  was cleared only if the sync that noticed happened to be a sidebar
  refresh. Removed feeds are now remembered until their data is cleared,
  whichever sync noticed, and signing out clears every feed's data.
- Apple: **Your password is no longer kept on the device.** Signing in used
  to save your Cabalmail password in the Keychain for a direct IMAP/SMTP
  connection the app stopped using when mail moved to the API. The app no
  longer saves it, and the first launch after updating deletes any copy an
  earlier build left behind. Staying signed in still works as before, through
  Cognito's refresh token.

## [1.22.6] - 2026-10-01

### Fixed
- Apple: **A full swipe no longer leaves the next message covered.**
  Archiving or trashing a message with a full swipe removed it, but the
  message that moved up into its row came up hidden behind the swiped
  row's action button, and on iPhone dragging the button closed went back
  to the folder list instead. A message whose archive failed, or whose
  Delete Forever was cancelled after a full swipe in Trash, came back
  hidden behind its own button the same way. The row a full swipe empties
  is now replaced with a fresh one. This affected the 27 OS releases,
  where the message list uses the system's swipe-actions container.
- Apple: **Trackpad swipes work in the iPad message list again.** On
  iPadOS 27 a two-finger swipe on a trackpad revealed no swipe actions,
  because the list's new swipe-actions container (1.22.5) answers touches
  only. A two-finger swipe now reveals the row's leading or trailing
  action, one row at a time; clicking it runs it, and a long swipe runs it
  outright. Clicking the row, clicking another row, or scrolling puts it
  away. Touch swipes are unchanged.
- Apple: **Shift-clicking keeps your ⌘-picked messages.** On macOS (and on
  iPad with a keyboard or trackpad), shift-clicking a row after
  command-clicking a few replaced the whole selection with the new range,
  silently dropping every message picked outside it — three selected plus a
  shift-click one row down left two. The range now joins what is already
  selected, the way Finder and Mail behave: command-picked rows outside the
  range keep their highlight, and a second shift-click still re-aims the
  range from the same anchor rather than piling spans up. Shift+Up/Down
  follows the same rule.
- Apple: **The built-in Safari extension now takes your server from the
  app.** The extension embedded in the Mac and iOS apps is meant to ask
  the app which Cabalmail server you are signed into, so you never type it
  twice — but its manifest did not request native messaging, and WebKit
  only hands that bridge to an extension that asks for it. The request was
  therefore never made and the popup always showed its "which Cabalmail
  server should this extension use?" form instead. It now asks for the
  permission, so the embedded extension takes the server from the app. The
  separately-installed Safari and Chrome builds are unaffected and still
  ask in the popup.

## [1.22.5] - 2026-09-29

### Fixed
- Apple: **A message the editor fails to convert stays unsent.** Send
  refused only when the editor had stopped working altogether. If a single
  conversion failed while it was still running, the message went out
  anyway: without its HTML part from the Markdown pane, without its
  plain-text part from the rich pane, or, when reading the rich pane
  failed, carrying the quoted original or signature instead of what was
  typed. Send now stops and says nothing was sent, with the message still
  in the window to try again. Autosave skips that round, and closing the
  window keeps the last saved draft instead of saving an empty one over it.
- Apple: **macOS column widths survive a relaunch.** The message list and
  the Addresses panel now open at the width they were last dragged to (the
  panel keeps it across closing and reopening, too), and the folder sidebar
  returns to within a point of where it was left rather than within 4pt. A
  list that a small window or the open Addresses panel was squeezing when
  the app quit still comes back at its dragged width. It used to come back
  at its minimum: on macOS 27, AppKit's own saved divider positions
  restored it short by the sidebar's width, so the app no longer uses them.
- Apple: **Rapid swipe-to-dispose stays on the right row.** Disposing
  message after message from the top of the list, a swipe made while the
  server was still answering the previous one could open its actions on
  the message below the one under your thumb or pointer: the disposed row
  had finished its exit animation but stayed in the list until the server
  replied, so the rows had not really moved up yet. The row now leaves as
  soon as its animation ends, and no row takes a new tap or swipe during
  that animation. A refresh already under way when a message was archived,
  moved or deleted can also no longer bring it back for a moment.
- **Mail no longer arrives with an empty body part.** `/send` and
  `/save_draft` sent the text and HTML bodies as `multipart/alternative`
  even when one of them was empty. A reader shows the last part it can
  render, so a message whose HTML body was empty displayed as a blank body
  in any client showing rich content, with the text reachable only as
  plain text. Both parts now go out only when both have content;
  otherwise the message is a single part holding the one that does.
- Apple: **One row's swipe actions at a time, acting on the swiped
  message.** On iOS, iPadOS, macOS and visionOS 27 the message list's
  swipe actions come from the system's swipe-actions container again:
  revealing one row's actions retracts any other row's, and a tap on
  empty space or a scroll dismisses them. Unlike 1.22.2's attempt, each
  action now follows its row as it changes: read/unread flips with the
  message, and after the list shifts a swipe acts on the message the row
  shows. Earlier OS versions keep the previous behaviour, where each
  row's reveal is independent and stays put.

## [1.22.4] - 2026-09-29

### Added
- Android: **Pick up feed items from other devices.** Reading a feed item
  records it as the "pick up where you left off" position, so another
  device offers to open the same item at the same place, and a feed item
  read on an iPhone, iPad, or Mac is offered here. Accepting it opens the
  feed, the item, and the reading position; a mail message handed over
  from another device reopens at its position too.
- Apple: **Pick up a feed item from another device.** Reading a feed item
  now records it as the "pick up where you left off" position, so another
  device (Apple or Android) offers to open the same item at the same place,
  and a feed item read elsewhere is offered here. The prompt names the feed,
  opens its list and the item, and restores the reading position. The
  prompt also appears when the iPhone opens on the Feeds tab, which it
  previously did not. Reading positions now travel in a form both clients
  can apply.

### Changed
- **OS accounts converge on the Cognito pool on every reconfigure pass.** The imap and smtp-out tiers ran `sync-users.sh` only at container start, so a user created outside the signup flow — `AdminCreateUser`, or a Terraform-managed Cognito user, neither of which fires the post-confirmation trigger that rolls the mail services — had no passwd entry and no Maildir until the tier next rolled for some unrelated reason, and could neither receive mail nor list folders in the meantime. The reconfigure sidecar now syncs users before each regeneration, so such a user is provisioned on the next address-change event or periodic pass (15 minutes by default) with no deploy.

## [1.22.3] - 2026-09-28

### Fixed
- Apple: **Swipe actions act on the swiped message again.** 1.22.2's
  one-row-at-a-time swipe actions kept each row's actions from when the
  row was first drawn: on macOS they appeared to do nothing, on iOS the
  read/unread action kept its old caption and effect, and after the list
  shifted a swipe could act on a different message. The message list is
  back on the previous swipe mechanism on every OS version, so more than
  one row can again show its actions at once.

## [1.22.2] - 2026-09-28

### Deprecated
- Apple: **iOS 18 and macOS 15 support.** A future release will raise
  Cabalmail's minimum OS versions to iOS 26, iPadOS 26 and macOS 26,
  ending support for iOS 18, iPadOS 18 and macOS 15. Until then those
  versions stay supported. To keep receiving new builds after the
  change, update to iOS 26, iPadOS 26 or macOS 26 or later.

### Removed
- **Pipeline column on the triage dashboard.** The `os27` routing feature —
  a second, Studio-owned tester/fixer pipeline toggled per issue by the
  `os27` label — is retired now that the Studio no longer runs a scheduled
  tester/fixer pair. The column, its per-row toggle, the `/api/route`
  endpoint, and the `--route-label` flag are gone from
  `scripts/triage-dashboard.py`.

### Fixed
- Apple: **One row's swipe actions at a time.** On iOS, iPadOS, macOS and
  visionOS 27 the message list's swipe actions come from the system's
  swipe-actions container instead of a one-row list embedded in every row:
  revealing one row's actions now retracts any other row's, and a tap on empty
  space or a scroll dismisses them. Earlier OS versions keep the previous
  behaviour, where each row's reveal was independent and stayed put.
- **Post-deploy mail probe blocked at sign-in by the MFA gate.** The `ci-probe`
  service account was missing from `EXEMPT_USERS` on the pre-token-generation
  trigger, so it authenticated normally for its 48-hour grace window and was
  refused from then on -- every `mail-probe` job on stage and prod died at
  Cognito sign-in without exercising the mail path at all. The account is now
  exempted alongside `master` and `dmarc`, and a source scan pins every
  Terraform-declared Cognito user to that list so a new service account cannot
  repeat it.

## [1.22.1] - 2026-09-27

### Fixed
- Android: **Folder counts after moving messages.** Moving, trashing or
  purging messages in the Mail tab now updates the affected folders' message
  counts on the Folders tab straight away — both the folder the messages left
  and the one they landed in — instead of leaving them wrong until a
  pull-to-refresh. A folder you have just emptied therefore offers its delete
  action right away, rather than silently hiding it.
- Android: **Folder changes show up right away.** A folder created or
  deleted in the Folders tab reached the Mail tab's folder list only when
  that tab's own poll came round up to a minute later — long enough to tap
  a folder that had already been deleted and get a server error — and a
  folder emptied in the Mail tab kept its old count in the Folders tab,
  which hid the delete button, since deleting needs an empty folder. Each
  list now reloads as soon as the other changes something.
- Android: **Sort order named as a direction.** The mail sort direction was a
  switch labelled "Newest first", on a setting that also sorts by sender and by
  subject — where the word described nothing — and it reused the string the
  feed list's Order menu means literally. Settings now offers Ascending /
  Descending beside the sort field, and the message list's sort menu marks the
  direction the same way it marks the field.
- Apple: **A session that expires while the app is running now signs you
  out.** The client kept serving cached mail and Settings ▸ Account still
  read "Signed in" — only a relaunch ever noticed. The Kit now announces an
  expiry from the two places it is discovered (a refresh Cognito refuses, a
  401 that survives one), the app tears the session down once on that signal,
  and the sign-in form says why you are looking at it.
- Apple: **Compose and Addresses are reachable again on iPad.** A fifth
  occupant overflowed the message-list column's toolbar on iPadOS 27 and
  folded those two into a system overflow button that never opens — with the
  addresses inspector showing, that also hid the only control that closes it.
  Settings has moved to the floating folder panel; Cmd+, still opens it from
  anywhere.
- Apple: **iPad folder switch moved into the message list.** The folder name is
  now a menu in the list column's own header, next to search, instead of the
  navigation bar's title menu. The column-scoped bar it left has no width to
  spare: at the column's narrowest setting it was folding Addresses and the
  More menu into a system overflow that never opens on iPadOS, which put both
  out of reach. Addresses now also ranks with New Message for the width that is
  left, so the only item the overflow can take is the More menu, whose Mark All
  as Read is also on the folder list's menu and on Option-Command-T. macOS,
  visionOS and iPhone keep the affordances they had.
- Apple: **Resizing an iPad window no longer strands it with no controls.**
  Dragging a window into a narrow regular width could leave it holding only
  the reader's "No message selected" placeholder — no message list, no
  navigation bar, nothing to tap — until it was resized wider or relaunched.
  The pinned list column's ceiling left the reading pane exactly its declared
  floor, so the two constraints summed to the whole window and the resize had
  no room to resolve; it now keeps a margin beyond that floor, and gives the
  list ground in a window too narrow to seat both.

## [1.22.0] - 2026-09-25

### Added
- Android: **Feed list title switches scope.** The title above the feed
  item list is now a scope switcher, like the mail folder title: tap it
  for All Feeds, then the whole folder tree indented by depth with each
  folder's feeds beneath it, the current scope checked, and pick a row to
  switch the list in place. (Cross-media UX plan, Phase 1.)
- Android: **Mark all as read for a mail folder.** Long-press a folder
  in the folder list (or open the message list's overflow menu) for
  "Mark all as read"; after a confirmation naming the folder, one
  `/mark_folder_read` call marks every unseen message read, the badge
  drops to zero at once, and an open list of the folder refetches.
  (Cross-media UX plan, Phase 1.)
- Apple: **Mail and feeds share their small parities.** Mark All as
  Read reaches mail folders: every folder's sidebar context menu, the
  message list's More menu, and a Mailbox menu item on ⌥⌘T, each
  confirmed first naming the folder, flip the whole folder in one
  server call and zero its badge. The macOS Feeds menu gains Mark as
  Read/Unread (⌘T), Flag/Unflag (⌘⇧8) and Mark All as Read (⌥⌘T) on the
  chords mail already uses, live only for the section in front so a
  chord never fires on both. Feed badges follow the "Folder counts"
  reading preference (unread, total, or unread / total) exactly as mail
  folders do, the total being the items cached for the feed; the
  preference moves above the Email messages section to say so. The feed
  list's title is a scope switcher: tap it (or click it on macOS) for a
  menu of All Feeds, the folder tree flattened with indentation, and
  each folder's feeds, the current scope checked, like the folder name
  above the mail list.
- **Post-deploy mail probe.** After `app.yml` rolls a core mail tier or
  deploys the API Lambdas, a new `mail-probe` job signs in as a dedicated
  `ci-probe` Cognito user, sends it one message through `/send` and one
  straight at the public MX on port 25, and fails the run unless both
  reach its INBOX carrying smtp-out's `DKIM-Signature` and smtp-in's
  `Authentication-Results` respectively. The rollout wait only proved the
  new container was healthy; this proves the mail path behind it,
  including smtp-in, which same-environment sends never touch. Terraform
  provisions the user, its `ci-probe@mail-admin.<domain>` address and the
  SSM password the deploy role reads. See `docs/mail-probe.md`.

### Changed
- Apple: **Built with Xcode 27 and the 27.0 SDKs.** CI moved every
  macOS job, including the TestFlight archives, from GitHub's `macos-26`
  image (Xcode 26.6) to `xcode-27` (Xcode 27.0 GA on a macOS 27 host),
  so the shipped apps now link against the 27.0 SDKs and pick up the
  SDK-gated behaviours of iOS 27, macOS 27, and visionOS 27. The
  advisory Xcode 27 forward-compatibility jobs, redundant once the real
  legs run there, were removed. Tests run on the 27.x simulator runtimes
  only; older runtimes are no longer exercised in CI.
- Android: **Feed badges follow the Folder counts setting.** Each feed,
  each folder roll-up, and All Feeds now honour the "Folder counts"
  reading preference — unread, total, or both — where they always showed
  unread; a feed's total is the number of items cached on the device,
  and the preference moves above the Email messages section to say so.
  (Cross-media UX plan, Phase 1.)
- Android: **Feed favorites are now flags.** The feed reader uses the
  mail vocabulary for its standard mark: the row indicator, the reader
  button, the swipe action, the filter pill ("Flagged"), the empty state,
  and the Actions settings picker all say Flag / Remove flag / Flagged
  rather than Favorite, drawn with the same star and tint the mail list
  uses for a flagged message. Nothing on the wire changed; existing
  favorites are simply shown as flags. (Cross-media UX plan, Phase 1.)
- Apple: **Feed "Favorite" is now "Flag".** The feed reader's star
  becomes the flag mail uses for the same mark: the row indicator, the
  reader button, the swipe action, the row menu, the filter pill (now
  "Flagged"), the empty state, and the swipe binding in Settings ("Toggle
  flag") all use mail's word and glyph. Nothing about the mark itself
  changes; items you starred are flagged.
- **DynamoDB index keys declared as `key_schema`.** The four RSS tables'
  eight `global_secondary_index` blocks moved off the `hash_key` /
  `range_key` arguments, which the AWS provider deprecated in favour of
  nested `key_schema` blocks, and the `aws_s3_object` lifecycle blocks in
  the user-pool module stopped listing the provider-decided `version_id`
  in `ignore_changes`. Together those were the 20 warnings every infra
  plan and validate emitted (#1711); the declared keys, and the indexes
  themselves, are unchanged.
- Android: **No All pill on the folder and feed lists.** The folder list's
  pills are just Subscribed and Unread; turning both off shows every
  folder, which is what All did. The feed list's pill is a single Unread
  toggle.
- Apple: **No All pill on the folder and feed lists.** The folder list's
  pills are just Subscribed and Unread; turning both off shows every
  folder, which is what All did. The feed list's pill is a single Unread
  toggle. The find hint that offered "under All" now offers "in all
  folders" and turns both pills off.

### Fixed
- **TestFlight attach no longer stalls 40 minutes on the iOS and visionOS
  legs.** App Store Connect prefix-matches its bundle-id filter, so the
  upload job's app lookup for `com.cabalmail.Cabalmail` sometimes resolved
  the macOS app record instead, polled that app for a build it would never
  hold, and ended green with a "never surfaced" warning while the build sat
  unattached. The lookup now matches the bundle id exactly; the notes step
  shares the fix.
- **Terraform can create system users while the invitation gate is set.**
  The `check_invite` pre-sign-up trigger fires for `AdminCreateUser` too,
  and rejected the `ci-probe` user: the AWS provider normalizes
  `aws_cognito_user` validation-data keys like user attributes, so the
  invitation code arrived as `custom:invitationCode`. The trigger now
  exempts the `PreSignUp_AdminCreateUser` source: that caller is already
  IAM-authorized, and the gate exists to stop self-service signups. The
  same failure would have blocked the `master` and `dmarc` users in any
  bring-up where the real trigger shipped before they were created (the
  bootstrap placeholder is a no-op, but bring-ups are rarely one-shot).
- Android: **Sort rows back under Email messages.** "Default sort" and
  "Sort descending" in Reading settings sat under the "Feed items"
  header after the settings fold, but only the mail list reads them; they
  are back under "Email messages" (#1706).
- Apple: **Type-to-select picks the address you typed again.** On macOS,
  typing more than one character in Settings ▸ Composing ▸ Default From, or
  in the compose From menu, moved the highlight to a *different* address —
  and Return committed it, so typing an address in full could set Default
  From to another one or send from it. The zero-width breaks that keep a
  wrapped address from sprouting a hyphen it does not contain are also what
  AppKit compares typed characters against, and they sort below every
  letter. AppKit menu rows never wrap, so they draw the plain address now;
  iPhone, iPad and Vision Pro rows, which do wrap, keep the breaks.

## [1.21.0] - 2026-09-24

### Added
- Apple: **Reply beside the message on iPhone Duo.** Compose opens as its
  own window wherever the system supports multiple windows - iPad as
  before, and now an open iPhone Duo, so a reply sits next to the message
  it answers - and as the familiar sheet where it does not (every other
  iPhone, and a Duo that is closed). The decision reads the live
  environment, so it follows the fold.
- Apple: **Drag an address into another app.** Rows in the Addresses list
  now drag as plain text, so with Safari beside Cabalmail - Split View on
  an open iPhone Duo, or on an iPad - a freshly created address drops
  straight into a signup form. Tapping a row still copies it.
- Apple: **Drag a message out as an .eml file.** On the wide layouts
  (iPad, Mac, and an open iPhone Duo) a single message dragged from the
  list can now be dropped into Files, Mail, or Notes in the other pane as
  a standard .eml document, alongside the existing drop onto a sidebar
  folder. The source is fetched only when a receiver asks for it, through
  the reader's cache; a multi-message drag stays a folder move.
- **Test harness for the Linux client.** `cabalmail-kit` gained eight pure
  policy modules — split-view collapse, reader toolbar and header sizing, list
  row identity, compose-cancel resolution, Archive/Trash/Restore per folder,
  received-HTML rewriting, filter-pill counts, and cross-folder search source
  — each taking the fields it decides on rather than a model, so the UI
  decisions are testable with no display server. `cargo xtask ci` gained a
  `coverage` step enforcing a line floor over the kit with `cargo-llvm-cov`,
  and `cargo xtask smoke` installs the built Arch package into a clean
  container and launches it, asserting the installed binary reaches a main
  window via a new `cabalmail --self-test`. `package-arch` now uploads the
  package and a generated `.SRCINFO` as workflow artifacts, which is what
  `smoke` installs.
- **S3-native Terraform state locking.** The generated backend now sets
  `use_lockfile = true`, so every plan, apply, quiesce, and destroy takes
  the state lock as a conditional write of `<key>.tflock` beside the
  state object. Previously nothing held a lock: the `-lock-timeout` on
  apply was inert and only the `infra.yml` concurrency group stood
  between overlapping runs, which could not see `quiesce.yml` or
  `destroy_terraform.yml`. Both stacks' Terraform floor rises to 1.10,
  the first release with `use_lockfile`.

### Changed
- **Terraform provider versions locked and Dependabot-managed.** The
  `terraform/infra` stack now commits its `.terraform.lock.hcl`, so CI
  installs exactly the locked provider builds instead of whatever
  release satisfied the constraint at plan time, and a new `terraform`
  entry in `dependabot.yml` opens the bump PRs for both stacks, each of
  which runs the stack's plan and gated apply on merge.
- **dns bootstrap stack on the aws provider 6.x line.** `terraform/dns`
  pinned `hashicorp/aws ~> 4.0.0`, two majors behind the infra stack; it
  now shares infra's `>= 6.0.0, < 7.0.0` constraint and commits its
  provider lockfile.
- Apple: **Compose stays in the bar when it overflows.** The message list's
  New Message button now tells the toolbar to give it up last, so on an
  iPhone Duo's vertical bar (and a crowded Mac window on macOS 26.1 or
  later) it is not the action that folds into the overflow menu.
- Apple: **iPhone Duo's inner display gets the split layout.** The iOS
  section layout now picks the sidebar-plus-list-plus-reader split whenever
  both size classes are regular, and the compact tab bar otherwise, instead
  of keying on the device idiom. iPhone Duo reports the phone idiom with a
  regular/regular inner display, so the old rule would have drawn a phone
  layout across its 7.6-inch panel. No other device changes: a Plus / Max
  iPhone in landscape is regular width with a compact height and stays on
  the tabs, and iPads already branched on width alone.
- Android: **Folder and feed list filters.** The folder list's Subscribed
  and All folders sections are replaced by filter pills styled like the
  message list's: All, or Subscribed and Unread in any combination
  (default Subscribed). The open folder always stays listed, and Unread on
  its own fetches a count for every folder. The feed list gets All /
  Unread pills (default Unread) and Expand all / Collapse all buttons for
  its folders. Both choices are remembered per device and never synced.
- Apple: **Folder and feed list filters.** The sidebar's Subscribed and
  All folders sections are gone; the folder tree is one list under filter
  pills styled like the message list's: All, or Subscribed and Unread in
  any combination (default Subscribed). The folder being read always
  stays listed, and Unread on its own fetches a count for every folder,
  the one time unsubscribed folders are walked proactively. The Feeds
  list gets All / Unread pills (default Unread) with the same open-scope
  exemption. Both choices are remembered per device and never synced.
  The tree is expanded by default; Expand all / Collapse all buttons sit
  beside each pill row, and the Mailbox and Feeds menus carry the same
  commands. On the Mac and regular iPad the mail tree is headed "Mail"
  beside the Feeds section; the compact lists have no header.
- **CI Terraform pinned to a minor line.** Every workflow that runs
  Terraform (`infra.yml`, `quiesce.yml`, `destroy_terraform.yml`,
  `lint.yml`) now installs `~1.16` instead of `latest`. Patch releases
  still flow automatically; a new minor reaches the apply path only
  through a deliberate PR that bumps all of the setup steps together.

### Fixed
- Android: **Restore from Archive in Search.** A search result that lives in
  Archive had the defect the message list shed last release: with the Dispose
  action set to Archive its swipe was labelled Archive and moved the message
  onto Archive itself, marking it read, so the row vanished and the same
  search brought it straight back with its unread dot gone. Search results
  now resolve the dispose against each result's own folder, so the one in
  Archive says Restore and goes back to the inbox unread, and one in Trash
  still asks before purging.
- Apple: **Folder filter says what a pill is hiding.** Typing a folder name
  the sidebar's Subscribed or Unread pill excludes used to draw nothing at
  all — no row, no empty state, no sign that a pill was the reason. The tree
  now ends with a row naming how many matches the pill suppressed, which
  switches to All when clicked.
- Apple: **Authentication warning wraps instead of truncating.** On any reader
  pane narrower than about 480 pt — an iPhone in portrait, an iPad's portrait
  reader column — the sentence warning that a message could not be
  authenticated as coming from its claimed sender was cut off with an ellipsis
  after one line instead of wrapping. It is the one line in the header that
  says a message may not be from who it claims, so it now takes the height its
  wrapped text needs and is readable in full at every pane width.
- Apple: **A compose window can always be closed on iPad and iPhone Duo.**
  A compose window whose mail scene had gone away (closed from the app
  switcher, or discarded by the system) shrugged off Cancel and Send and
  came back on every launch as an empty New Message. Closing it now brings
  up a mail scene to land on.
- Apple: **Fold or resize keeps the section.** When the layout switches
  from the split view back to the compact tab bar - closing an iPhone Duo,
  or narrowing an iPad window - the tab bar now opens on the section the
  split was showing (Mail or Feeds), read from the live resume session,
  instead of whichever tab it had last displayed.
- Apple: **Addresses inspector no longer appears on its own when an iPhone
  Duo unfolds.** Unfolding with a message open let the framework mark the
  addresses inspector as presented with no tap, so the address list took
  the right-hand page and could not be dismissed, or the message list
  overlapped the reading pane. Only the `@` button can open the inspector
  now; the system can still close it.
- Apple: **Addresses inspector can always be closed.** While the
  inspector is open, its `@` toggle now outranks every other item in the
  list's toolbar, so on an iPhone Duo - where the column beside an open
  inspector is narrow enough to overflow the bar - the one button that
  closes it no longer folds into an overflow menu.
- Apple: **One sidebar button on iPhone Duo's inner display.** The message
  list's bar showed the system sidebar toggle beside the app's own folder
  button; the system one only dimmed the screen, since the folder list lives
  in the floating panel. It is gone on every host now.
- Apple: **Reader beside the list on iPhone Duo's inner display.** Opening
  the device, or leaving Split View, could bring the mail split up with the
  list floating over a reader the width of the whole window, so only the
  reader header's date showed beside the list until the device was folded
  again. The reader column now declares its own minimum width to the split,
  and the regular-width layout waits for the window to reach its new bounds
  before it is built.
- Apple: **Reader no longer stuck on a spinner after a relaunch.** Quitting
  with a message or feed item open and relaunching could leave the reader
  on a spinner until it was backed out of and reopened: the resume pushed
  the list and the reader in one step, and the reader on screen was not
  the one that loaded. The reader is now pushed only once its list is on
  screen.
- Apple: **Search survives a fold or resize.** Closing an iPhone Duo, or
  narrowing an iPad window, no longer drops the search query and its
  results: the compact Search tab and the split view's search now share
  one model for the life of the session, so the search is where it was
  when the layout swaps back. It is still forgotten at sign-out and at
  relaunch, as before.

## [1.20.4] - 2026-09-18

### Fixed
- Apple: **visionOS section tabs survive opening a message.** The reader hid the
  window's leading tab ornament along with the compact iPhone tab bar, so once a
  message was open, Folders, Feeds, Addresses, Settings and Search had no entry
  point — and because the resume restore re-opens the last message, a relaunch
  came back with the tabs still gone.

## [1.20.3] - 2026-09-18

### Changed
- Apple: **More of the message in a wide reading pane.** When the reading pane
  is wide enough — an iPhone in landscape, a roomy macOS or iPad window — the
  header sets the date, the sender-authentication chips, and any custom flags
  in a column beside the From / To / Cc lines rather than stacked under them,
  handing the rows it saves to the message body. The choice follows the pane's
  width alone (scaled with Dynamic Type), not the device or orientation, and an
  authentication warning still spans the full width. A message carrying many
  custom flags now wraps its chips instead of squeezing them onto one line.

## [1.20.2] - 2026-09-17

### Fixed
- Android: **Favorite stars show their state by shape.** The Addresses
  screen's favorite star and the feed reader's Favorite button drew the
  same solid star whether or not the item was a favorite, so the state
  showed only as a tint change. The off state now draws a hollow star, as
  the mail reader's flag button does.
- Android: **Restore from Archive in the message list.** With the
  Dispose action set to Archive, a trailing swipe, the long-press menu or
  the selection bar inside Archive moved the message onto Archive itself
  (marking it read, and the row reappearing on the next refresh) while
  labelled Archive. They now say Restore and put the message back in the
  inbox with its read state unchanged, as the reader's button already did.
- Apple: **iPhone stays compact in landscape.** On a Plus / Max iPhone,
  landscape reports a regular horizontal size class, and the Mail tab's
  split view expanded into tiled columns and collapsed again on the way
  back. After that cycle a tapped message could load into a reading pane
  that wasn't on screen (rotating to landscape revealed it), and the
  addresses inspector could surface as a full-height sheet over the tab
  bar with no way back but a force quit. The signed-in tab tree now pins
  the size class to compact on a phone, so the split view never expands
  and the inspector never changes presentation. Landscape on a Max shows
  the list or the reader full-width rather than side by side.
- Apple: **New Address preview wraps on macOS.** A composed address longer
  than the sheet's line was cut off with an ellipsis, losing the mail domain
  first. The preview now wraps onto a second line, as on iPhone and iPad.

## [1.20.1] - 2026-09-17

### Changed
- Android: **Feed settings folded into Reading and Actions.** The Feeds
  settings category is gone: Reading and Actions each carry an Email
  messages section and a Feed items section, so the feed reader's
  mark-as-read and swipe settings sit beside mail's rather than in a
  bolt-on group. OPML export moves out of Settings and out of the feeds
  `+` menu to a share button beside it; the `+` menu keeps Subscribe,
  New Folder, and Import OPML.
- Apple: **Feed settings folded into Reading and Actions.** The Feeds
  settings category is gone: Reading and Actions each carry an Email
  messages section and a Feed items section, so the feed reader's
  mark-as-read and swipe settings sit beside mail's rather than in a
  bolt-on group. OPML export moves out of Settings and out of the feeds
  `+` menu to a share button beside it; the `+` menu keeps Subscribe,
  New Folder, and Import OPML.

## [1.20.0] - 2026-09-16

### Added
- Android: **Configurable swipe actions.** Settings › Actions binds each
  edge of a message row — leading and trailing, named for layout
  direction rather than left and right — to Toggle read, Toggle flag,
  Dispose (which follows the Dispose action), or None. Settings › Feeds
  does the same for feed item rows with Toggle read, Toggle favorite, or
  None. The same action may be bound to both edges; an edge bound to
  None does not drag. The bindings sync across devices.
- Apple: **Configurable swipe actions.** Settings › Actions binds each
  edge of a message row — leading and trailing, named for layout
  direction rather than left and right — to Toggle read, Toggle flag,
  Dispose (which follows the Dispose action and the in-Trash / in-Archive
  overrides), or None. Settings › Feeds does the same for feed item rows
  with Toggle read, Toggle favorite, or None. The same action may be
  bound to both edges. The bindings sync across devices.

## [1.19.7] - 2026-09-16

### Added
- Android: **Resume where you left off.** A cold launch reopens what the
  device last had on screen instead of always landing on INBOX: the feed
  tree, a feed's item list, or the item itself, or the mail folder and
  message that were open. Half-read messages reopen at the same scroll
  position, as feed items already did. The "pick up where you left off"
  prompt is now reserved for a position recorded on another device, is not
  repeated after being ignored, and stays quiet when that device is at the
  same place. Per device; nothing about it is synced.

### Changed
- Android: **Search says which folders it covered.** A search now heads its
  results with the folders it looked in ("Searched INBOX and Archive"), and
  when nothing matches it says so too, explaining that unsubscribed folders
  and Trash are not searched, or, for a single-folder search, how to widen
  it. Before, mail that was only in Sent simply came back "No messages found".

### Fixed
- Android: **Reader flag button shows its state.** The star in the reader's
  top bar looked the same and was announced as "Flagged" whether or not the
  message was flagged. It now draws a hollow star with the label "Flag" on
  an unflagged message and a filled star labelled "Remove flag" on a flagged
  one.
- Apple: **From addresses no longer invent a hyphen.** The composer's From
  field, its address menu and the Default From picker in Settings, plus the
  forward-to list in the rule editor, hyphenated a long address mid-token when
  it wrapped (`7.te876d@pouls-` / `f0k.cabal-mail.io`). They now wrap without
  one; the address you pick and send from is unchanged.
- Apple: **The message list shows its folder name again on macOS 27.** The
  folder-switch menu at the top of the message list drew as a bare chevron
  in a circle, so the current folder's name appeared nowhere above the list.
  It now reads as the bold folder name with its chevron, and opens the same
  menu. The name is drawn as plain toolbar text, not inside the toolbar's
  glass capsule, so it stands in for the title it replaced.
- Apple: **macOS search field stays in its column after a divider drag.**
  Widening the message list by dragging its divider grew the global search
  field leftward, over the folder-switch menu and past the column's own edge,
  while the width the drag added sat empty: macOS lays the toolbar section
  out before the field's new size lands and does not revisit it while the
  mouse is down. The field now holds its size during the drag and takes the
  new one when the mouse is released, with the column's buttons moving over
  to make room.
- **Reader toolbar fits a narrow reader pane.** With the addresses sidebar
  open at common laptop widths, the reader's More actions and Close buttons
  were pushed off the toolbar and could not be clicked, and the icon buttons
  were squeezed to half width. The toolbar now drops its button labels when
  the pane (not the window) is too narrow for them, keeps every button full
  size, and wraps onto a second row if even the icons don't fit.

## [1.19.6] - 2026-09-16

### Fixed
- Apple: **Address rows no longer invent a hyphen.** A long address wrapping in
  an address list row was hyphenated mid-token, drawing a character the address
  does not contain (`b2f6s4mx@r8g3h5ne.ca-` / `bal-mail.net`). Rows now wrap
  without one; copying a row still copies the address exactly as minted.
- Android: **Folder list keeps its scroll position.** On a tablet, choosing a
  folder in the Mail tab's leading pane no longer scrolls that pane back to the
  top; it stays where it was until scrolled deliberately.
- Apple: **macOS search field no longer covers the folder menu.** The global
  search field in the message-list column's toolbar was sized as if the
  section's leading edge were free, so it was drawn over the folder-switch
  menu that stands in for the column's title, and widening the column only
  widened the field. The menu now measures itself and the field is sized to
  what the menu and the column's buttons leave it, down to its own floor.
- Apple: **New Address preview no longer invents a hyphen.** A long address
  wrapping in the sheet's preview line was hyphenated mid-token, drawing a
  character the address does not contain (`…xyza.ca-` / `bal-mail.com`). It now
  wraps without one, and a "Copy Address" action on the line copies the address
  exactly as typed.

## [1.19.5] - 2026-09-15

### Added
- Android: **Feed rows preview the body.** Each item in a feed's list now
  shows the first line of text from the item's body under the title, on
  one line and cut with an ellipsis where it outruns the column, so the
  title alone no longer has to say whether an item is worth opening. An
  item whose body has no text (an image-only post) keeps the shorter row.
- Apple: **Feed rows preview the body.** Each item in a feed's list now
  shows the first line of text from the item's body under the title, on
  one line and cut with an ellipsis where it outruns the column, so the
  title alone no longer has to say whether an item is worth opening. An
  item whose body has no text (an image-only post) keeps the shorter row.

## [1.19.4] - 2026-09-15

### Changed
- Apple: **Cabalmail mark heads every iPhone tab.** The Feeds, Addresses,
  Settings, and Search tabs now open under the Cabalmail mark in place of a
  large text title, matching the Mail tab's folder list. Only each tab's
  outermost screen changes; pushed screens (a settings category, a feed's
  item list or reader, a message) keep their own titles, as do the iPad
  settings sheet and the wide sidebar's address inspector.

### Fixed
- Android: **Feed list opens at the top.** Drilling into a feed landed
  the list at the bottom, most visibly on a feed sorted oldest first: the
  lazy list anchored on its footer, the only row before the first page
  arrived, and followed it down once the rows filled in above. The list
  now opens at the top, returns there on an ordering, filter, or search
  change, and holds the top through a sync that adds newer rows above it;
  a sync or poll while scrolled keeps the reader's place.

## [1.19.3] - 2026-09-15

### Changed
- Android: **Reader dark page is now a warm gray.** The dark brown
  introduced in 1.19.2 read as a brown theme on a tablet-sized reading
  pane; the page is now a dark gray with only a hint of warmth.

### Fixed
- Apple: **Watch address rows and new-address preview wrap without an
  invented hyphen.** A long address in the watch's address list, or in the
  preview while creating one, no longer breaks with a hyphen the address does
  not contain; it wraps the same way the confirmations and the large-type
  detail already did.

## [1.19.2] - 2026-09-15

### Changed
- Android: **Warmer dark reader background.** Reader mode's dark page is
  now a dark brown instead of the previous near-black, which sat slightly
  green of neutral and showed as a tint on tablet-sized reading panes.

### Fixed
- Android: **Feed list keeps its scroll position.** On a tablet, choosing a
  feed or folder in the Feeds tab's leading pane no longer scrolls that pane
  back to the top; it stays where it was until scrolled deliberately.

## [1.19.1] - 2026-09-13

### Fixed
- Apple: **Revoke and suspend confirmations name the address exactly.** A long
  address had to wrap in the confirmation's title or message, and with no break
  available the layout engine hyphenated it — drawing a hyphen the address does
  not contain, on the one string the user is being asked to check before a
  destructive, irreversible action. The address now carries invisible break
  opportunities instead, so it wraps without gaining a character, on every
  client including the watch.
- Apple: **"All Feeds" matches the rows beneath it.** On the iPhone and
  visionOS Feeds tab it was the one row drawn differently from its own list —
  a plain icon instead of the accent one, and a bare unread number instead of
  the capsule every sibling gets — because the compact layout built that row
  by hand while the wide sidebar drew it with the shared row. Both now ask for
  the same row.
- **Named 400 for a GET missing its `host` parameter.** `fetch_message`,
  `list_attachments`, `list_envelopes`, `list_folders` and `list_messages`
  indexed `host` without a presence check, so omitting it (or sending no query
  string at all) escaped as a bodiless `502 {"message": "Internal server
  error"}` with nothing for a client author to act on. They now answer
  `400 Invalid input: missing required parameter(s): host`, the same shape
  `/send` has returned since the equivalent fix for its JSON body.
- **Mail authentication resolves from inside the VPC.** The VPC private zone is
  named for the control domain, so it shadowed the public zone's SPF, DKIM and
  DMARC records for every VPC-internal lookup. Every address subdomain points
  its mail authentication at those names (SPF `include:`, DKIM and DMARC
  CNAMEs), so `smtp-in` resolved no DMARC policy and stamped inbound mail
  `dmarc=none (p=none)` while the published policy was `p=reject`. The private
  zone now carries the same three records, taken from the public ones so the
  two cannot drift.
- Apple: **Tapping a notification no longer crashes the app.** The system's
  completion handler for a notification action ran off the main thread, and
  UIKit's answer to it — refreshing the window scene's snapshot and
  state-restoration archive — asserts that it is on the main thread, so every
  tap on a banner aborted the app instead of opening the message.
- Apple: **The unsubscribed-folder banner stops inflating the window.**
  Selecting Drafts, Sent or Trash on macOS grew the main window's minimum
  height to 973 pt, and the window then refused to shrink until a subscribed
  folder was selected again — on a display under about 1000 pt tall it no
  longer fit the screen. The banner sits in a bottom safe-area inset, so its
  height at the near-zero width AppKit proposes while sizing a window was the
  sentence wrapped to about one word per line. It is now bounded to the three
  lines it needs at the narrowest message-list column, so it reads exactly as
  before and asks the window for 54 pt instead of 731 pt.

## [1.19.0] - 2026-09-13

### Added
- Android: **Feeds.** A feed reader beside mail (phase 6b of the RSS
  plan), built against the Apple reader as it shipped: a Feeds tab with the
  folder tree, unread badges rolled up per folder, feed health marks, and
  an All Feeds view; item lists with sticky All / Unread / Favorites pills
  (feeds start on Unread), the four orderings, swipe to mark read or
  favorite, per-feed search over what is cached, "Load older items" only
  while the server has more, and a confirmed mark-all-read; a reader that
  opens each item the way its feed's settings say (feed content or the
  article, reader or original styling, remote content per feed) and
  remembers the toggles per feed; the publisher's article in a web view
  whose cookies belong to that one feed. Everything reads from a local
  store, so lists and items work offline and changes made offline are
  pushed when a connection returns. Pictures still addressed over plain
  `http` now load over `https` in mail and feeds alike. Subscribing,
  folders, and OPML arrive in the next phase.
- Android: **Feed management.** Subscribe to a feed from the Feeds tab's
  `+` menu, a folder's long-press menu, or the empty state; paste a site
  address and the server finds its feed. Each feed has a settings sheet for
  its title, folder, item order, what opens first (feed content or the
  article) and in which styling, its remote-content setting, the fetcher's
  view of its health, and Unsubscribe. Feed folders can be created,
  renamed, moved, and deleted (contents move up a level). OPML import and
  export from the `+` menu and Settings › Feeds; a folder or feed's
  long-press menu also marks it all read, with a confirmation. Phase 6c of
  the RSS plan.
- Android: **Feed reader polish.** The article view gains a reader toggle
  that extracts the story from the publisher's page and shows it in the
  app's own styling, the way the Apple reader does; following a link
  leaves reader mode for the live page. Half-read feed items reopen at the
  same scroll position on this device. Feed rows read as one line to a
  screen reader. Phase 6d of the RSS plan.

## [1.18.2] - 2026-09-13

### Fixed
- Apple: **Resume position holds up.** Reopening a half-read message or
  feed item now lands on the same paragraph rather than drifting as images
  load: the reader's scroll anchor named the page rather than an element
  whenever the reader styling's margin sat under the probe point, so it fell
  back to a fraction of the page height. A feed item reopened by the launch
  restore could sit on its spinner until backed out of and reopened; it
  loads directly now. On iPad, a window resize or Split View change that
  flips between the compact and regular layouts keeps the folder, message,
  or feed item that was open instead of jumping back to where the app
  launched (#1555). And the sidebar now highlights the folder a resume,
  push, Spotlight, or Siri navigation selected (#1535).

## [1.18.1] - 2026-09-13

### Fixed
- Apple: **Rotating an iPhone no longer drops the open feed item.** On the
  Plus / Max models, landscape reports a regular horizontal size class, and
  the signed-in root swapped its whole compact tab layout for the iPad split
  view on that change — discarding the Feeds tab, the item being read, and its
  scroll position, and landing on the mail INBOX; rotating back rebuilt the
  tabs at the launch landing. The layout is now chosen by device idiom first:
  an iPhone keeps the tab bar in every orientation, and only an iPad still
  switches between the split and the tabs on width changes.

## [1.18.0] - 2026-09-13

### Added
- Android: **Sticky mail filter pills.** The All / Unread / Flagged pills
  above a mail folder remember the last pill chosen for that folder and
  open on it next time (All until then). The choice syncs with the Apple
  clients through the same per-folder preference keys.
- **Sticky filter pill on the RSS rows and in synced preferences.**
  `/rss_list_subscriptions` subscriptions and folders carry `default_filter`
  (`all` | `unread` | `favorite`, default `unread`), settable through
  `/rss_update_subscription` and `/rss_update_folder`; `/set_preferences`
  accepts `filter:feeds:all` and one `filter:mail:<folder>` key per mail
  folder (`all` | `unread` | `flagged`) in the `app` map.
- Apple: **Sticky filter pills.** The All / Unread / Flagged pills above a
  mail folder and the All / Unread / Favorites pills above a feed, a feed
  folder, or All Feeds now remember the last pill chosen for that folder or
  feed and open on it next time. Mail folders start on All; feeds, feed
  folders, and All Feeds start on Unread. The choice follows the account
  across devices: a feed's or feed folder's pill lives on its server row
  (`default_filter`), and a mail folder's on the synced preferences as one
  `filter:mail:<folder>` key per folder, so two devices changing two
  folders never overwrite each other.

## [1.17.1] - 2026-09-12

### Added
- **Licence and advisory gate for the Linux client.** `cargo xtask ci` gained a
  `supply-chain` step running `cargo deny check` against a new
  `linux/deny.toml`, with its own job in `linux.yml` and in the pull-request
  gate. A test fails if the two workflows, the task runner, and the README stop
  naming one pinned version of `cargo-deny`. The kit's freedom from GTK,
  libadwaita, GDK, GSK, and WebKit is now asserted transitively against the
  resolved dependency tree, not just against its manifest.

### Fixed
- Apple: **Picking a folder ends a single-folder search.** Choosing a folder
  in the sidebar while a "This folder only" search was on screen left a
  query-less search of the folder just picked in the content column — the
  whole mailbox drawn as matches, with further sidebar picks only moving the
  highlight — and the search banner's clear button was the only way out. The
  pick now ends the search and lands on the folder's own list. A search
  result that arrives after the search has ended is also dropped rather than
  raising the banner back over the folder view.

## [1.17.0] - 2026-09-11

### Added
- **"Mint + copy address" in the browser extension's toolbar popup.** When a
  sign-up form's email field escapes the detector (a bare `type="text"`
  input with an opaque ASP.NET name, say), the popup now offers the same
  address the in-page popover would have: one click creates a fresh
  address on the chosen apex domain, labelled with the current tab's
  hostname by default, and puts it on the clipboard ready to paste. The
  address is created confirmed rather than pending, since there is no form
  submission for the extension to watch for. The clipboard write is
  authorized inside the click and filled in once the server answers, so it
  survives the async gap on Safari; a Copy button beside the result covers
  the case where the browser refuses the automatic copy anyway.
- **Per-item feed state sync in `/rss_list_items`.** A `state_since`
  cursor (single subscription) returns the caller's read/favorite rows
  changed since the cursor, from a new `by_updated` index on
  `cabal-rss-user-item-state` (every state write now sets `updated_key`).
  An empty cursor pulls the feed's whole state partition first, which is
  how an existing device's cache repairs itself. Items and state rows also
  carry `is_read_explicit`, so clients can tell a hand-made mark from the
  watermark rule.

### Changed
- Apple: **Resume where you left off, in mail or feeds.** A cold launch now
  reopens what this device last had on screen instead of always landing on
  INBOX: the feed list, a feed's item list, or the item itself, and the same
  for a mail folder and message. Half-read messages and feed items reopen at
  the same scroll position, whether you come back to them after a relaunch
  or after reading something else in between. The "pick up where you left
  off" prompt is now reserved for a position recorded on another device,
  and an ignored prompt is not repeated on the next launch. The restore is
  per device; nothing about it is synced.

### Fixed
- Apple: **Per-feed reader settings that stick.** The feed reader's toolbar
  toggles are now remembered per feed: choosing the article view, reader or
  original styling, or showing or hiding remote content on one item makes
  the next item in that feed open the same way, and the feed's settings sheet
  shows the same choice. The sheet's existing Open and Styling settings had
  no effect because the reader built its state before the feed's settings
  had loaded; they now apply. A new per-feed "Remote content" setting (App
  setting / Show / Hide) backs the remote-content toggle, with a matching
  `default_remote_content` field on the subscription API.
- Apple: **Feed read state now agrees across devices.** An item marked
  read, unread, or favorite on one device reaches the others: the feed
  sync pulls the server's per-item state changes alongside new items,
  where before only new items and mark-all-read travelled, so a mark made
  elsewhere never arrived. A mark-unread on an item older than the
  feed's mark-all-read point also stays unread when the item is listed
  again, instead of the local watermark flipping it back to read. Offline
  changes now replay in the order they were made, so "mark all read, then
  mark one item unread" no longer ends with the server marking that item
  read again.
- Apple: **"This folder only" in the search Filters sheet.** On macOS and iPad
  the Filters sheet now offers the toggle, narrowing a search to the folder
  selected in the sidebar, and the results banner reads "Searched Archive
  only". Previously the toggle was hidden on the only surface that presents
  the sheet, so single-folder search could not be reached. The iPhone and
  Apple Vision Pro Search tab has no selected folder and still searches
  across folders.
- Apple: **Unsubscribed-folder banner under subscribed folders.** Arriving
  at a folder by the resume-position toast, a push-notification tap,
  Spotlight, or Siri selected a stand-in folder value whose subscription
  flag was a default rather than a fact, and only INBOX was ever
  reconciled against the fetched list, so the message list put its "this
  unsubscribed folder is not kept up-to-date" banner under a folder that
  was subscribed. The banner now reads subscription from the sidebar's
  published folder list, keyed by path, and follows a subscribe or
  unsubscribe of the folder on screen without a re-select.

## [1.16.1] - 2026-09-11

### Fixed
- Apple: **Feed orderings sit at the top of the Order menu.** On macOS the
  feed item list's Order menu held a single "Order" submenu, so choosing
  an ordering took a click, a hover and a second click. The four orderings
  are now the menu's own rows, with the one in effect checked, the way the
  message list's Sort menu already reads.
- Apple: **Search Filters sheet stays inside its margins on macOS.** The
  "Subject" label no longer hangs off the sheet's left edge and the From,
  To and Subject fields no longer run flush to its right edge; the sheet
  now uses the same inset layout as the New Folder and Create Address
  sheets. Each date picker sits beside its Since or Before checkbox,
  dimmed until the box is ticked, instead of appearing below it.

## [1.16.0] - 2026-09-11

### Added
- Apple: **Feed health badges.** A feed the fetcher has failed to read
  three times in a row shows a warning mark beside its name in the sidebar,
  and one the fetcher has given up on shows a stop mark; the mark's tooltip
  and the top of the feed's item list say what went wrong, in the fetcher's
  own words. Until now such a feed simply looked empty.

### Changed
- **CodeQL runs only the analyses a pull request can affect.** Code
  scanning moved from GitHub's default setup, which analysed every
  language on every pull request, to a checked-in `codeql.yml` that
  gates each language on its own path filter, the way `lint.yml` gates
  its linters. A Lambda-only PR no longer waits four to six minutes for
  the Linux client's Rust analysis. Pushes to `stage` and `main`, and a
  weekly scheduled run, still analyse everything so the per-branch alert
  lists stay current, and a `codeql-gate` job gives branch protection one
  stable check name to require.

### Fixed
- Apple: **Images addressed over plain `http` now load.** A message or
  feed item whose pictures still use `http://` addresses (Electoral Vote's
  do) showed broken boxes even with remote content allowed, because the
  reader refuses insecure loads. The reader now asks for every such
  picture over `https` instead, which is what those publishers serve.
- **Feed images attached as enclosures.** A feed that carries an item's
  picture as an `enclosure` or `media:content` and only prose in the body
  (NASA's Image of the Day) now shows the picture at the top of the item;
  before, the item looked like text only.
- Apple: **Feed reader fixes from the first day of use.** "Mark all as
  read" now asks first, in the item list and in the sidebar menus; a stray
  tap beside Refresh used to read a whole feed. "Load older items" appears
  only when the server has older items to give. The published article is
  one tap from the headline on every platform, and on iPhone the reader's
  view controls (reader styling, remote content, the in-app article view,
  open in browser, share) share one menu instead of falling off the end of
  the navigation bar.

## [1.15.1] - 2026-09-10

### Fixed
- **Feeds served only on `www`.** The canonical feed URL keeps the apex
  host (Decision 1), but some publishers answer the apex path with a 404
  or redirect every apex path to their front page, and only `www.` serves
  the feed. The fetcher and the subscribe probe now try the `www.` form
  once when the apex does not yield a feed, and a feed found there becomes
  the canonical URL. A permanent redirect from the apex form to the `www.`
  form of the same URL keeps `www.` instead of normalizing straight back.
  Found on the first OPML imports (2026-09-10).

## [1.15.0] - 2026-09-10

### Added
- Android: **Folder menu behind the list title.** The folder name in the
  message list's top bar is now a tappable affordance with a drop-down
  arrow: a tap lists the subscribed folders, with the unsubscribed ones one
  tap further under "Other folders", and the folder in view carries the
  check mark. With nothing subscribed every folder is listed at the top
  level, as in the folder list. A pick swaps the list in place, exactly as
  a folder-pane tap does on a wide window.
- Apple: **Folder menu behind the list title.** The folder name at the top
  of the message list is now a tappable affordance: on iPhone, iPad and
  Apple Vision Pro the title opens a menu, and on the Mac the bold folder
  name in the toolbar is the menu, with a chevron beside it. The menu lists
  subscribed folders, with the unsubscribed ones one tap further under
  "Other folders", the folder in view carrying the check mark wherever it
  sits. With nothing subscribed every folder is listed at the top level, as
  in the sidebar. A pick applies exactly as a sidebar tap does.
- Apple: **Feed management (phase 5c of the RSS plan).** Subscribe to a
  feed from the sidebar's `+` menu, a folder's context menu, or the new
  Feeds menu (⌥⌘N); paste a site address and the server finds its feed.
  Each feed has a settings sheet for its title, folder, item order, what
  opens first (feed content or the article) and in which styling, the
  fetcher's view of its health, and Unsubscribe. Feed folders can be
  created, renamed, moved, and deleted (contents move up a level). OPML
  import and export from the `+` menu, the Feeds menu, and Settings ›
  Feeds, which also holds the reader's own mark-as-read setting.

### Changed
- Apple: **Feed reader polish (phase 5d of the RSS plan).** Rows in All
  Feeds and folder views name the feed instead of the article's host, and
  the reader header does the same. Feeds refresh every fifteen minutes while
  the app is open, not only at launch and on foreground, and the sidebar
  badges follow. The "Open article" button says when it needs a connection,
  and an article that cannot load shows a plain notice with a retry instead
  of a browser error page. A feed search with no local matches offers to
  fetch older items and search again. On the Mac, an empty feed reading pane
  reserves the feed toolbar's own six slots rather than the mail reader's
  eleven, and New Message stays in the toolbar while a feed is selected.

## [1.14.0] - 2026-09-10

### Added
- **OPML import and export (phase 4 of the RSS plan).** `/rss_opml_import`
  adds every feed in an OPML document, additively: the outline tree becomes
  folders (reusing same-named ones), feeds already followed are reported
  rather than duplicated, and unknown feeds are created from the document's
  own titles and handed to the fetcher so a large export fits one request.
  `/rss_opml_export` returns the caller's folders and subscriptions as
  OPML 2.0 that round-trips into Feedly, NetNewsWire, and Reeder. Also:
  the canonical-URL rule no longer touches trailing slashes anywhere but
  the root (a publisher's redirect decides), and unsubscribe deletes
  per-item state before the subscription row.
- Apple: **Feeds.** A first-class RSS reader beside mail (phase 5b of the
  RSS plan). On the Mac and a regular-width iPad the sidebar gains a Feeds
  section: your folders with feeds as leaves, unread badges, and an "All
  Feeds" view; iPhone and Vision Pro get a Feeds tab. Items list with
  All / Unread / Favorites, the four ordering modes, swipe to mark read or
  favorite, per-feed search over what's cached, and "Load older items".
  The reader shows the feed's own content through the same sandboxed
  renderer as mail, with reader or original styling per feed, and opens the
  publisher's article in a web view whose cookies and storage belong to
  that one feed, with a Readability-based reader toggle. Everything reads
  from a local store, so the list and items work offline and read/favorite
  changes made offline are pushed when a connection returns. Subscribing,
  folder management, per-feed settings, and OPML arrive in the next phase.

### Fixed
- Android: **Address changes now confirm themselves.** Creating or revoking
  an address raises a snackbar naming it, the way the web and Apple clients
  already do; a successful create or revoke used to say nothing at all, so
  the only feedback for a revoke was the row disappearing.
- Apple: **New Folder sheet keeps its content inside the sheet on macOS.**
  The parent-folder label sat on the sheet's left border and the name field
  ran flush to the right one, because macOS lays a form's titles out in an
  external label column with no content margins. The sheet now uses the
  same hand-built macOS layout as Create Address, so the two read alike.
- **RSS root-level subscriptions report an empty `folder_id`.** The API
  passed its internal root sentinel through, so subscriptions outside any
  folder carried `folder_id: "~root"` and the OPML export left them out.

## [1.13.0] - 2026-09-10

### Added
- **RSS reader API (phase 3 of the RSS plan).** Eleven Cognito-authorized
  endpoints under the existing gateway: subscribe (with canonical-URL
  dedup against shared feeds, feed autodiscovery from a web page, and an
  immediate first fetch), unsubscribe (purging a feed when its last
  subscriber leaves), per-subscription settings, folder create/update/
  delete with reparenting, item listing with computed unread state and a
  per-subscription read watermark, favorites via the sparse index, an
  incremental `since` cursor keyed on ingest time for client caches, item
  fetch with spilled bodies inlined, batched read/favorite state, and
  mark-all-read. Reference in `docs/rss.md`. No client uses it yet; the
  Apple client follows in phase 5.

### Security
- **Tiptap ReDoS fix.** Bumped `@tiptap/*` packages to 3.30.5+, resolving a
  quadratic regular-expression denial-of-service in block and inline
  Markdown attribute parsing (`@tiptap/core` advisory, fixed upstream in
  3.30.5).

## [1.12.3] - 2026-09-09

### Added
- **RSS feed fetcher (phase 2 of the RSS plan).** A five-minute EventBridge
  Scheduler tick (`rss_schedule`) claims due feeds from the `by_due` index
  and queues them; a bounded-concurrency worker (`rss_fetch`) does a
  conditional GET through an SSRF-guarded https-only client, parses
  RSS/Atom (feedparser) and JSON Feed (natively), upserts items, and
  records health and an adaptive per-feed cadence within operator bounds
  held in SSM (`/cabal/rss/cadence_{min,max}_minutes`). Publisher hints
  (`Cache-Control`, `Retry-After`, `<ttl>`, `sy:updatePeriod`) are honoured
  as floors; failures back off and dead-letter after twenty in a row;
  `410 Gone` dead-letters at once. The bot identifies itself as
  `Cabalmail-Feedbot/1` with a link to a new `feedbot.html` page on the
  front-door site. Quiesce now also pauses the tick. Nothing subscribes
  yet; the API follows in phase 3.

## [1.12.2] - 2026-09-09

### Added
- **RSS reader data layer (phase 1 of the RSS plan).** Five DynamoDB
  tables for canonical feeds, items (with a stream for the notification
  fan-out), per-user subscriptions and folders, and per-user per-item
  state; the `cabal-rss-fetch-queue` SQS queue and its dead-letter queue;
  and an `rss-cache` S3 bucket for proxied images (seven-day expiry) and
  oversized item bodies. The tables join the AWS Backup selection where
  backups are enabled. No application traffic yet; the fetcher and API
  follow in later phases. See `docs/1.x/rss-implementation-plan.md`.

## [1.12.1] - 2026-09-08

### Fixed
- Android: **Sign-in form clears the keyboard.** On a landscape tablet the software keyboard covered `Sign In` and `Verify`, and the form neither scrolled nor let the keyboard's own action key submit — the only way through was to dismiss the keyboard first. The auth form now gives back the space the keyboard takes and scrolls what is left, and the last field of each form submits from the keyboard.
- Android: **Expired session returns you to sign-in.** When a session had been idle long enough for the refresh token itself to expire, the app stayed in the mail shell with an error banner and no way out — the only recovery was knowing to go to Settings ▸ Account ▸ Sign Out. An expired session now drops to the sign-in screen with the reason attached, the way it always did when the server rejected a token mid-session.
- Apple: **Compose window follows the Theme setting.** On iPadOS, macOS, and visionOS the standalone compose window is its own scene, and only the main window and the macOS Settings window pinned the Theme preference — so a composer opened while the app was set to Dark (or Light) drew in whatever appearance the system was in instead. Every scene now asks one shared rule for the appearance it draws in.
- **Escape closes the composer, not the message behind it.** With a message open in the reader, opening a compose window and pressing Escape closed the reader underneath while leaving the composer exactly where it was — so the keypress looked like it had done nothing and quietly threw away your place in the message. Escape now always dismisses the topmost layer: the composer first, then the reader.
- **Unread indicator survives select mode.** Entering select mode in the web view put the checkbox in the unread dot's place and hid the dot, which made batch-marking messages read hard to aim — the rows you wanted were no longer marked. The leading rail now widens to hold both, so the dot stays where it was, and its tooltip keeps naming the read state alongside the selection hint.

## [1.12.0] - 2026-09-08

### Added
- **Colour-token contrast checker.** `scripts/check-color-tokens.py`
  measures a cross-platform colour-token file against the surfaces each
  token is drawn on, using the same WCAG maths as the tester's screenshot
  instrument, and reports every pair under its floor. It backs the colour
  audit and the Claude Design palette handoff in `docs/1.x/`.
- **Colour tokens: one source of truth for every client.**
  `design/color-tokens.json` holds the palette Claude Design produced for the
  colour audit, and `scripts/generate-color-tokens.py` exports it to an asset
  catalog in CabalmailKit (light, dark, Increase Contrast, and watch
  variants), Android colour resources with Compose accessors, and React
  custom properties. The generator re-checks the exported sRGB values
  against the WCAG floors before writing, and each client's test suite
  fails if the generated files drift from the token file. No call site
  changes yet; adoption follows per client.

### Fixed
- Android: **Shared warning, success and flag colours.** Warnings (the
  attachment-size notice, the offline strip) no longer borrow Material's
  error red; a passing authentication check is the shared success green
  and a failing one the shared warning orange rather than accent-derived
  and error containers; the flag and favourite star are one gold instead of
  the accent's tertiary tone, so they survive Material You; the custom flag
  palette uses the same values as the Apple clients; sender avatars use the
  shared swatch set with a dark ink; and the six accent seeds, Forest among
  them, are the same values the web and Apple clients draw. All from the
  shared colour tokens, each held to its contrast floor.
- Apple: **Readable warning, error, success and flag colours.** Every
  coloured label, glyph, chip and swipe action now draws from the shared
  colour tokens instead of the platform's default red, orange, yellow, green
  and blue, which failed the WCAG text-contrast floor on light rows (red at
  3.55:1 across twenty sites, orange at 2.31:1, green at 2.22:1, yellow at
  1.51:1). Warnings are one orange, flags and favourites one gold, errors
  and destructive actions one red, and a passing authentication check a
  green that no longer matches the brand accent. Authentication chips and
  the debug log's filter pills use proper wash backgrounds. The accent is
  now the logo's Forest Green everywhere, selection washes share one
  opacity, sender avatars use the shared swatch set, and Increase Contrast
  gets its own variants of every colour.
- **Web client draws from the shared colour tokens.** The accent palette,
  the danger red, the compose attachment-size warning (previously a fixed
  pale yellow that was unreadable in the dark theme), the reader's
  authentication chips, the message-list flag and authentication-warning
  indicators, the DMARC page's verdicts and DNS-check banners, the toasts,
  and the destructive confirm button all read the same tokens the Apple and
  Android clients draw, each held to its contrast floor in both themes.
  Increase Contrast users get the high-contrast variants through
  `prefers-contrast: more`.
- Apple: **Warning orange readable in the light theme everywhere it is drawn.** The message list's flag and authentication indicators, the reader's authentication warning and its SPF/DKIM/DMARC chips, the `Suspended` caption under an address and the Diagnostics log's warning lines all drew in the platform orange, which measures 2.31:1 over a light row — under the WCAG AA floor. They now share the scheme-aware tint the compose attachment warning already used, which is darkened a little further so it also clears the chips' own tinted background (#1456).

## [1.11.2] - 2026-09-07

### Added
- Android: **Autofill hints on the sign-in form.** The username, password,
  and verification-code fields now carry autofill content types, so a
  password manager offers the saved login and its one-time code instead
  of guessing. The admin origin also publishes `assetlinks.json` when
  `TF_VAR_ANDROID_SIGNING_CERT_FINGERPRINTS` is set, which links the app
  to the web login without the manager asking first. See
  `docs/password-autofill.md`.
- Apple: **Password managers can fill the one-time code.** The iOS and
  macOS apps now declare `admin.<control-domain>` as an associated
  domain, baked from `TF_VAR_CONTROL_DOMAIN` at build time, and the admin
  origin publishes the matching `apple-app-site-association` file once
  `TF_VAR_APPLE_TEAM_ID` is set. Password AutoFill and third-party
  managers such as 1Password can then match the native sign-in form to
  the login saved for the web app, including its verification code on
  the MFA step. Needs the Associated Domains capability on both App IDs;
  see `docs/password-autofill.md`.

### Fixed
- Apple: **Revoking an address from the Addresses list now confirms
  itself.** The row vanished and nothing else happened, while revoking the
  same address from a message's per-address menu showed a "Revoked …"
  banner and creating one from that very screen showed a "Created …" one.
  The list now raises the same confirmation — and only when the revoke
  actually landed; a failure still surfaces as the list's error banner.
- Apple: **The compose attachment-size warning is readable in the Light
  theme.** The row that warns you a message may be too large to deliver
  drew in the system orange, which measured 2.31:1 against the compose
  form's light background — below the contrast floor for text and below
  even the floor for icons and other non-text. It now darkens that orange
  in the Light theme, where it measures 5.04:1, and keeps the system colour
  in the Dark theme, where it was already comfortable.

## [1.11.1] - 2026-09-05

### Fixed
- **A timed-out App Store Connect request no longer fails a TestFlight
  upload job.** The retry added in 1.11.0 covered refusals Apple actually
  answered; a request that never reached a status code — a connect
  timeout, a read timeout, a DNS failure, a reset connection — still
  failed the job on its first attempt, twice on the same day. Those now
  retry on the same terms as a transient 5xx, with the same bound and the
  same rule about which calls a repeat is safe for.
- **A transient Play Console refusal no longer loses an Android stage
  build.** A single 503 from Google failed the upload job after the bundle
  had already been built and signed, and since the artifact lives only
  inside that job, the commit produced no internal-track build at all. The
  publish now retries a transient refusal a few times with backoff — but
  only when the run's own output shows the Play edit was never committed,
  since re-running a publish that committed would publish the bundle twice.

## [1.11.0] - 2026-09-04

### Added
- Android: **Warning when attachments get too big.** The composer now shows an advisory line under the attachment
  chips once they total more than 20 MB — "Attachments total 24.0 MB. Many mail servers reject messages over 25 MB;
  delivery may fail." — matching the React and Apple composers. Like both of them it is advisory only and does not
  block the send: the recipient's server may accept more. Previously the first sign of the problem was the server's
  400 at send time, after every attachment had already uploaded.
- Apple: **Safari extension on iPhone and iPad.** The address-suggesting
  extension now ships inside the iOS mail app too — enable it under
  Settings → Apps → Safari → Extensions, no separate install. It learns
  which server to use from the mail app's sign-in. Opening links in a
  private window stays a Mac-only feature; iOS Safari has no way for an
  extension to do that.
- Apple: **Open in Private Window.** The reader's link menu on macOS gains
  a row that opens the link in a private browsing window, by way of the
  Cabalmail browser extension. The row appears when Safari is the default
  browser and the extension bundled with the app is enabled; with another
  default browser it is offered and the extension's own page explains the
  setup if nothing catches the link.

### Changed
- Android: **Messages with many attachments send.** Attachment staging now mints presign grants in batches of 32 —
  the most `/upload_url` will issue in one call — and uploads each batch before minting the next. What a message may
  carry is bounded by its total size rather than by how many attachments one staging request may name, and grants no
  longer have to outlive the endpoint's 120-second expiry while later uploads finish.
- **Batched attachment staging in the React composer.** `/upload_url` mints at most 32 presign grants per call, so a
  message with more attachments than that failed the moment it was staged — after every file had already uploaded to
  S3. The composer now stages in batches of 32, minting each batch immediately before its own uploads, so what a
  message may carry is bounded by its total size rather than by the shape of one staging request. Minting late also
  keeps every grant inside the endpoint's 120-second expiry, which a single up-front mint for a large bundle can
  outlive.
- Apple: **Unlimited photo selection when attaching.** The compose photo
  picker on iOS and visionOS no longer caps a single selection at five
  images. What affects deliverability is the total size of a message, not
  how many items went into it, and the composer already warns once all
  attachments together cross 20 MB — whatever their number, kind, or
  origin.
- Apple: **Status banners are dismissable, and sit at the bottom.** The launch
  resume offer hung from the top of the list, covering the filter pills and
  clipping the first message row, and nothing the user could do would get rid
  of it — it cleared itself after ten seconds and that was the only way out.
  Banners now hang from the bottom of the window, as on the Android client, and
  carry a close button plus a swipe-to-dismiss in any direction.
- Apple: **Search says which folders it searched.** The search banner reported
  its scope as a bare "in 2 folders", stacked directly over the match count —
  so "1 of 1 match" read as self-contradictory, and "No matches" read as "that
  word is nowhere in your mail" when the message was sitting in a folder the
  search never covered. The banner now names the folders ("Searched INBOX and
  Archive"), and an empty result adds where it looked and how to widen it:
  folders you are not subscribed to are not searched, and Trash never is.
- Apple: **Search opens ready to type.** Tapping the Search tab on iPhone left
  the field unfocused, so reaching a search term cost a second tap on the field
  itself. The tab now takes keyboard focus as it opens — unless a previous
  search is still in the field, where the keyboard would cover the results you
  came back to read.
- **Fixture capture names a bot interstitial and carries its own CSS.** `extensions/scripts/snapshot.mjs` used to fail a challenged page with Playwright's bare selector timeout, which named the locator and nothing else; it now reports the status and page title, says when that title is an interstitial, and takes `--headed` to retry in a visible browser. Captures also inline their external stylesheets, so a fixture preserves the `visibility` and `display` the live page computed instead of losing them when the sheets are re-requested at replay time — and any sheet the capture could not fetch is named rather than dropped silently.

### Removed
- **Per-message attachment count limit.** Sending a message with more than
  ten attachments no longer fails with a 400. The cap was introduced on the
  premise that the clients never attach more than a handful, which the
  uncapped photo picker retires; total message size is what a recipient's
  server actually rejects, and the 25 MB server-side ceiling still bounds
  that. Clients now stage uploads in batches so the presigned-URL
  endpoint's own per-request limit no longer caps a message either.

### Fixed
- **A single App Store Connect hiccup no longer strands a TestFlight build.**
  The scripts that attach an upload to its TestFlight group and set its "What
  to Test" notes made every App Store Connect call without any retry, so one
  transient 500 from Apple failed the whole upload job — after the binary had
  already been accepted, leaving it on App Store Connect attached to no group
  and needing a manual fix-up. Those calls now retry a transient refusal (5xx
  or 429) a few times with backoff, honouring Apple's own `Retry-After` when
  it sends one. Only calls that a repeat cannot double are retried: reads
  always, and the two writes whose effect is the same however many times they
  land; creating the notes record is deliberately left alone.

## [1.10.0] - 2026-09-03

### Added
- Apple: **Safari extension built into the Mac app.** The address-suggesting
  browser extension now ships inside the macOS mail app — enable it in
  Safari's Extensions settings, no separate install. It learns which server
  to use from the mail app's own sign-in, so it works without any setup, and
  the extension popup can still point it elsewhere explicitly.
- **Sign-up detection on passwordless first-step pages.** A sign-up flow that
  asks only for an email address on its first step carries none of the
  password-shaped signals the detector leans on, so pages like WordPress's
  `/start/account/user` stayed in the ambiguous band and never offered an
  address on their own. The detector now also reads the legal agreement such a
  page asks you to make — "by continuing you agree to our Terms of Service",
  next to the form rather than only inside a checkbox — which is what account
  creation involves and what signing in, subscribing to a newsletter, or
  sending a contact form does not. Both halves are required, so a page footer
  that merely links the terms still counts for nothing.

### Fixed
- **Extension's view of your existing addresses.** The browser extension read
  the address list in a shape the API never returns, so it silently believed
  every account had no addresses. Typing an address you already own therefore
  drew an offer to create it again, and the notice about reusing a subdomain
  could never appear. It now reads the real response, and a response it does
  not recognize is reported as an error rather than as an empty account.

## [1.9.8] - 2026-09-01

### Changed
- **Server chosen at runtime, not at build time.** The browser extension asks
  which Cabalmail server to use and remembers it per install, instead of
  having one compiled in, so a single build works against any deployment and
  can be pointed elsewhere from the popup. Host permissions follow: the
  extension now requests access to your server's origins once you name it,
  rather than holding broad access from the moment it is installed.

## [1.9.7] - 2026-09-01

### Fixed
- **Sign-up detection on `/sign_up`-style URLs.** The detector's path
  vocabulary matched `signup` and `sign-up` but not the underscore spelling, so
  a page like `login.gov/sign_up/enter_email` — an email-only first step with
  no password field to score — fell into the ambiguous band and offered
  nothing. Both underscore variants are now recognized.
- **Sign-up detection on pages with a heading in the way.** The detector
  consulted exactly one heading — the nearest one above the form — and gave
  up when it matched neither sign-up nor sign-in vocabulary. A single
  non-committal heading in between, such as the terms-of-service line
  WordPress puts above its account form, was enough to lose an otherwise
  clear "Create your account". The walk now continues past headings that say
  neither, up to three back.
- **Hidden forms no longer draw the extension's attention.** The detector
  filtered inputs by HTML `type`, never by CSS, so a login page that also
  ships a hidden sign-up modal — a common shape — had our listeners and, on
  an ambiguous form, our badge attached to a form the user cannot see. Forms
  hidden with `display: none` or `visibility: hidden` are now skipped, and
  reconsidered the moment the page reveals one.
- **Sign-up forms whose own markup calls them sign-in.** A site that tags its
  new-account password `autocomplete="current-password"` — Discourse's older
  sign-up form does, on a form whose id is `login-form` — outweighed every
  other signal, and the extension stayed silent on a genuine sign-up page. A
  form that collects an email *and* a separate username *and* a name is now
  scored as the registration shape it is, which is enough to reach the
  ambiguous band, where the badge is there to click.
- Apple: **Sort menu states which sort is in effect.** The message list's
  sort menu marked the active field with a drawn checkmark image and the
  direction with an arrow, so an assistive client reading the menu was told
  neither. Both groups now use the native menu mark, and the direction is a
  marked Ascending / Descending pair rather than a single flip row.

### Security
- **Mail-tier images now build against current Amazon Linux packages.** AL2023
  resolves `$releasever` from the base image's own release snapshot, so `dnf`
  in the `imap`, `smtp-in`, `smtp-out`, and `sinkhole` builds only ever saw the
  package set frozen when that base image was published — security updates AWS
  shipped afterwards were invisible, and rebuilding picked up none of them.
  Base packages such as `openssl-libs` were worse off still: named in no
  install line, they kept the base image's versions indefinitely. All four
  Dockerfiles now track the current snapshot and upgrade before installing.
  This clears the standing Trivy backlog on `apr-util`, `openssl`, and
  `rsyslog`, whose fixed builds had been published for weeks.

## [1.9.6] - 2026-09-01

### Added
- **System light and dark mode in the browser extensions.** Both surfaces —
  the toolbar popup and the in-page overlay (suggest popover, adopt banner,
  submit-guard modal, ambiguous badge) — now follow the operating system's
  appearance setting instead of always rendering light. Colours come from a
  shared token file that the popup links and the overlay injects into its
  shadow root, and `color-scheme` is set so the native text inputs, the
  apex-domain picker, and the popup's buttons adopt the dark palette too.
  The overlay deliberately tracks the system setting rather than the host
  page's, so a light-only site does not force a white popover onto a dark
  desktop.
- **Browser-extension section in the privacy policy.** States in full what the
  extension does and does not do: form detection happens entirely in the
  browser, no browsing data is transmitted anywhere, the only two network
  destinations are the operator's own server and its Cognito sign-in domain,
  and history access exists solely to remove the private-window redirector
  from normal browsing history. Both store listings require this before the
  extension can be published.

### Fixed
- **TestFlight uploads of the Safari extension host.** The host app never
  declared its export-compliance status, so every upload landed in App Store
  Connect as "Missing Compliance" — a state in which the build is not
  internally testable, which made the automatic TestFlight group assignment
  fail outright rather than merely awaiting paperwork.

## [1.9.5] - 2026-08-31

### Fixed
- Apple: **Invisible icon on the selected folder.** A selected folder row's
  icon was pinned to white on iPhone, iPad and Vision Pro, on the premise
  that the sidebar paints the selected row in the accent colour. iPadOS
  paints a light grey, and behind the second row the "All folders" section
  draws for the already-selected path it paints nothing at all — so the icon
  measured 1.52:1 against the fill and was simply not drawn on the other row.
  It now keeps the row's own foreground while selected and the brand accent
  otherwise, on every platform.

## [1.9.4] - 2026-08-31

### Fixed
- **Extension config cache crossing environments.** The cached `config.json`
  was not scoped to the control domain it came from, so a bundle rebuilt
  against a different environment kept using the previous one's Cognito
  client for up to a day — sign-in then failed at the Hosted UI with
  `redirect_mismatch`, before any login form appeared.

## [1.9.3] - 2026-08-31

### Added
- **Branch-routed TestFlight groups for the Safari extension host.** Uploads
  now attach to the internal test group matching the branch they were built
  from — `stage` pushes to `stage`, `main` to `prod` — the same routing the
  mail apps use. The control domain is baked into an extension build, so a
  stage build and a prod build are different products and must not reach the
  same testers.

### Fixed
- Apple: **Message body typed blind under the iPhone keyboard.** Focusing the
  compose body barely scrolled the form, so the keyboard and its
  input-accessory bar covered the Rich Text / Markdown picker, the whole
  formatting toolbar and every character typed — the only way to read the
  message back was to dismiss the keyboard. The body is a `WKWebView`, whose
  focus SwiftUI's focus system never sees, and the UIKit behaviour that used
  to scroll the form for it is not dependable. The composer now brings the
  message row to the top itself, both when the editor takes focus and when
  the keyboard arrives after it.
- **Browser extension icons.** The extension shipped with no icons at all, so
  browsers showed a generic placeholder in the toolbar and extension manager,
  and the macOS App Store rejected the upload outright. Both bundles now carry
  the standard icon set, generated from the same source vector as every other
  Cabalmail icon.
- **Safari extension packaging.** The web bundle was copied into the app
  extension one directory too deep, so `manifest.json` never sat where Safari
  and App Store validation look for it, and the host app shipped without an
  icon. Both blocked the macOS App Store upload.
- **Safari sign-in in the browser extension.** The Hosted UI flow no longer
  waits on a promise that Safari can discard: the PKCE verifier is persisted
  for the duration of the flow and the background's redirect interception
  completes it, so sign-in survives the popup closing and the background
  worker being suspended. The popup now also asks Safari for the host
  permissions it needs (Safari grants those per site, not at install), and
  reports any failure instead of leaving the button looking inert — a
  config fetch that cannot reach the admin origin now times out with an
  explanation rather than hanging.

## [1.9.2] - 2026-08-30

### Added
- **Scripted browser-extension build and release chores.**
  `scripts/build-extension.sh` builds the Chrome and Safari bundles and
  packages the Web Store zip, refusing one that still carries the manifest
  `key` the store rejects; `scripts/extension-redirect-uris.py` derives the
  Chrome OAuth redirect URIs from that key and sets
  `TF_VAR_EXTENSION_REDIRECT_URIS` with the escaping `infra.yml` needs;
  `scripts/mint-chrome-webstore-token.py` runs the Web Store API
  refresh-token consent round-trip end to end; and
  `scripts/verify-pending-addresses.py` drives the whole pending-address
  lifecycle — create, list, confirm, confirm-again 409, backdate, reap —
  against a live environment.

### Changed
- **Browser-extension documentation consolidated.**
  [`docs/browser-extension.md`](docs/browser-extension.md) is now the
  single build, distribution, and operations guide, written for someone
  who has forked the repository and knows nothing else about Cabalmail;
  `extensions/README.md` is a pointer to it. The plan document's errata
  are folded into its text as first-class corrections.

### Fixed
- Apple: **Bulk action bar captions no longer break mid-word.** Selecting two
  or more messages in a narrow message-list column — macOS at its default
  column width — drew the bar's captions hyphenated and stacked ("Ar-chive",
  "Rea d", a four-line "2 se-lect-ed") because nothing kept them on one line.
  Each caption now stays whole, and where the column is too narrow for the
  whole bar it drops the selection count, then the captions, rather than
  breaking words.
- **Safari sign-in driver lint break.** The tab-based auth driver declared
  its timeout handle with `let` and assigned it once, which fails the
  workspace's `prefer-const` rule and was reddening every `extensions`
  CI run. Behaviour is unchanged.
- Apple: **Deleting a custom flag no longer quits the app.** Confirming
  "Delete Flag" in Settings ▸ Flags terminated the app outright and lost the
  deletion — the palette still held the flag on the next launch — whenever
  the flag was the last one in the list, which is every flag just added and
  the only flag in a one-flag palette. The editor addressed its entry by
  position, so the Name field and Enabled toggle read past the end of the
  shortened palette while they were still on screen. Every read and write in
  the editor now addresses the flag by its slot and copes with the flag
  being gone, including when another device deletes it mid-edit.
- Apple: **Reader menus follow the option you just chose.** On macOS the
  mark-read and dispose menus in the reading pane kept whatever they drew
  the first time they were opened: change the after-marking-read or
  Archive/Delete default — from the menu itself or in Settings, with the
  message still open — and re-opening the menu showed the checkmark still
  on the old row, with the mark-read rows drawn as if they were still
  available on a message that had just been read. Both menus now redraw
  whenever anything they show changes.
- **Safari extension sign-in.** Clicking "Sign in with Cabalmail" in the
  Safari extension did nothing: Safari implements no WebExtensions
  `identity` API, which the sign-in flow depended on. Safari now runs the
  Hosted UI in a regular tab redirecting to a new
  `https://admin.<control-domain>/extension-auth` page that the extension
  intercepts and closes automatically (PKCE and the state check carry the
  security, as before); the redirect URI is registered on the Cognito
  client automatically, so Safari needs no per-install configuration.
  Chrome keeps its existing identity-API flow.

## [1.9.1] - 2026-08-30

### Changed
- **Extension permission surface trimmed to storage/identity/history.** The
  private-link interception now rides `tabs.onUpdated` (whose URL visibility
  comes from the extension's own host permission, and closing the redirector
  tab needs no permission at all), so the `tabs` and `webNavigation`
  permissions are no longer requested — a smaller store-review surface with
  identical behavior. A failed private-window open is also logged now
  instead of swallowed. The content script likewise no longer matches
  plain-http sites (localhost excepted, for development): no sign-up form
  should be handed a fresh address over cleartext, and the narrower match
  halves the extension's site-access surface.

### Fixed
- **Extension popup no longer wedges when the control domain is
  unreachable.** A dev build made without `CABALMAIL_CONTROL_DOMAIN` (or
  any network failure reaching the admin origin) left the popup stuck on
  "Loading…" with a raw `TypeError: Failed to fetch`. Auth-state and
  sign-out now work from local token storage without touching the network,
  and fetch failures render as an actionable message naming the origin.
  The Chrome extension ID is also now pinned via a manifest `key` for
  unpacked dev builds, so the dev Cognito OAuth redirect URI is one known
  value on every machine (the Web Store rejects a `key` on new-item
  uploads and assigns the listing its own ID; `EXTENSION_STORE_BUILD=1`
  strips it for store zips).

## [1.9.0] - 2026-08-30

### Added
- **Browser extension (initial implementation, not yet distributed).** A
  new `extensions/` workspace holds the address-suggesting extension for
  Chrome (MV3) and Safari: sign-up-form detection via a tunable scoring
  engine with a fixture corpus, 1Password-style suggest popover that
  eagerly creates the address while the form is being filled, an adopt flow
  for hand-typed addresses with a submit-time guard, Cognito Hosted UI +
  PKCE sign-in, and the private-window link handoff for the mail clients
  (redirector page at `https://admin.<control-domain>/private-link`).
  Store distribution and in-browser verification are still pending; see
  docs/1.x/browser-extension-plan.md for phase status.
- **Eager-create pending addresses.** `POST /new` accepts a `pending` flag
  that marks an address created ahead of use (the browser extension's
  commit-time create, giving DNS and the sendmail tier runway before a
  verification mail arrives). A new `POST /confirm_address` endpoint clears
  the flag on form submit; the imap tier clears it the moment mail actually
  arrives at the address (a generated procmail rule spools a signal that a
  root drain daemon applies); and an hourly `reap_pending_addresses`
  scheduler Lambda revokes addresses still pending after 24h, including
  their DNS records and mail-tier configuration. `GET /list` now reports
  the flag so clients can badge unconfirmed addresses.

### Fixed
- Apple: **The reader's flag menu shows what is actually applied.** On macOS
  the menu kept the checkmarks it opened with, so a flag applied from the menu
  itself read as unapplied — and picking that row again removed it. The menu is
  now replaced whenever the rows it draws change.
- Apple: **Mail rules no longer opens on "Couldn't reach the server."** On
  iPhone the Rules screen is torn down and rebuilt during the navigation
  transition, which cancelled its first fetch; the cancellation was painted as
  a server failure and nothing retried it, so every push after the first one in
  a session needed Retry. A cancelled load now leaves the screen loading and
  the fetch is taken over by the rebuilt screen.

## [1.8.1] - 2026-08-29

### Fixed
- **Extra inbox copies from flag-tagging rules.** A rule that tags a
  message with a custom flag delivered the tagged message correctly but
  also left an extra untagged copy in the inbox: the delivery helper
  could not remove the append drain's root-owned response file from the
  sticky spool, misread its own success as a failure, and fell through
  to an additional delivery. The drain now hands the response file to
  the requesting user, and the helper treats response collection as
  best-effort.

## [1.8.0] - 2026-08-29

### Added
- Android: **Custom flag palette.** Settings gains a Flags category:
  define up to 20 named, colored flags, reorder them, disable or delete
  them (with a caveat-aware confirmation), and they follow your account
  to every device. This release manages the palette; putting the flags
  on messages ships in a following release.
- Apple: **Custom flag palette.** Settings gains a Flags category: define
  up to 20 named, colored flags, reorder them, disable or delete them
  (with a caveat-aware confirmation), and they follow your account to
  every device. This release manages the palette; putting the flags on
  messages ships in a following release.
- Android: **Tag messages with your flags.** The flags you define in
  Settings can now go on messages: colored dots in the message list,
  chips in the reader header, and check-marked flag entries on a
  message's long-press menu and the reader's overflow menu. Tags sync
  through your account and follow a message between folders; a tag
  whose flag was deleted stays removable from the reader.
- Apple: **Tag messages with your flags.** The flags you define in
  Settings can now go on messages: colored dots in the message list,
  chips in the reader header, a Flags submenu on a message's context
  menu, and the reader's flag button grows a menu with one toggle per
  flag (the button itself still toggles the classic flag). Tags sync
  through your account and follow a message between folders; a tag
  whose flag was deleted stays removable from the reader.
- **Flag-then-file rule composition.** A rule with Flag and/or Mark as read,
  destination None, and Continue on now decorates the message instead of
  silently compiling to nothing: the marks ride per-message pending state in
  the rules engine and are applied wherever the message ends up — a later
  rule's destination folder or the inbox fallback. "Flag anything from
  billing" above "file receipts into Receipts" produces a flagged message in
  Receipts and nothing extra in the inbox. Rule sets without decorate-only
  rules compile byte-identically to before.
- Android: **Rules can set your flags.** The rule editor's Flag extra
  now lists your custom flags alongside the classic flag, so a rule can
  tag arriving mail — including on a continuing decorator rule, whose
  tags are carried to wherever the message is filed. A flag later
  deleted from the palette shows in the rule by its slot id until you
  clear it (the rule is skipped while it remains).
- Apple: **Rules can set your flags.** The rule editor's Flag extra now
  lists your custom flags alongside the classic flag, so a rule can tag
  arriving mail — including on a continuing decorator rule, whose tags
  are carried to wherever the message is filed. A flag later deleted
  from the palette shows in the rule by its slot id until you clear it
  (the rule is skipped while it remains).
- **Rules can set custom flags.** A mail rule can now tag arriving
  messages with the flags defined in Settings → Flags, both on a filing
  rule (the message lands in its folder already tagged) and on a
  decorate-then-file rule (a continuing rule's tags are carried to
  wherever the message ends up, custom flags included). Tagged
  deliveries go through Dovecot itself so per-folder keyword state
  stays consistent; a rule whose flag was deleted or disabled from the
  palette is skipped, like a rule whose folder is gone.

### Changed
- Android: **Decorate-only rules are saveable.** A rule that flags or marks
  read, files nowhere, and continues to the next rule is a valid rule again —
  the engine now carries its marks to wherever the message is eventually
  delivered — and its summary line reads "flag · continue" instead of
  "no filing · flag · continue".
- Apple: **Decorate-only rules are saveable.** A rule that flags or marks
  read, files nowhere, and continues to the next rule is a valid rule again —
  the engine now carries its marks to wherever the message is eventually
  delivered — and its summary line reads "flag · continue" instead of
  "no filing · flag · continue".

### Fixed
- Apple: **Readable folder names in the sidebar.** Colouring names by unread
  state had made the selected folder white on the light selection fill —
  1.52:1 on iPadOS, and invisible outright in the second row "All folders"
  draws for the folder already selected — while a caught-up folder's name
  dimmed to 4.00:1 there and 2.90–3.31:1 on macOS 27, all under the 4.5:1
  WCAG AA floor. The selected row now keeps whatever foreground its
  selection fill calls for instead of pinning one, and caught-up names dim
  by a fixed fraction of the label colour rather than by `.secondary`, whose
  alpha the OS picks without regard to contrast. The unread signal is
  unchanged; every state measured now clears AA on iPadOS and macOS.
- **Arch packaging failed where makepkg splits debug symbols.** `cargo xtask
  package arch` read the `-debug` package that a build environment with `debug`
  in its `OPTIONS` produces — which is what the `archlinux:base-devel` image
  ships — as a leftover from an earlier build, and refused to lint anything. It
  now names the package it built and reports both artifacts.
- **Linux CI ran its container steps under the wrong shell.** `linux.yml` now
  declares `bash` as its run default. The runner falls back to `sh` where it is
  not told otherwise, and the `ubuntu:24.04` container's `sh` rejects
  `set -o pipefail`, so the API-floor build and the widget tests failed on every
  run of that workflow since it landed. The path filters of both gates that run
  `cargo xtask ci` — `linux.yml` on a push, `lint.yml`'s `rust` job on a pull
  request — now also cover every file those tests read from outside `linux/`,
  and a test fails if one is registered but missing from either.

## [1.7.7] - 2026-08-28

### Changed
- Android: **Truthful Continue in the rule editor.** The
  continue-to-next-rule toggle now leads the rule editor and gates the
  destination: a continuing rule offers only Copy and None (Move, Archive,
  and Delete stay visible but disabled, with an explanation), and turning
  Continue on converts a selected Move or Archive to Copy, carrying the
  folder — the delivered mail was already identical, only the label changes.
  Stored Move/Archive rules with Continue on are shown and saved as Copy,
  rule summaries read "copy to Receipts · continue", and the editor refuses
  to save a continuing rule that neither files, forwards, nor replies
  instead of letting it silently compile to nothing.
- Apple: **Truthful Continue in the rule editor.** The continue-to-next-rule
  toggle now leads the rule editor and gates the destination: a continuing
  rule offers only Copy and None (Move, Archive, and Delete stay visible but
  disabled, with an explanation), and turning Continue on converts a selected
  Move or Archive to Copy, carrying the folder — the delivered mail was
  already identical, only the label changes. Stored Move/Archive rules with
  Continue on are shown and saved as Copy, rule summaries read
  "copy to Receipts · continue", and the editor refuses to save a continuing
  rule that neither files, forwards, nor replies instead of letting it
  silently compile to nothing.

## [1.7.6] - 2026-08-28

### Changed
- **Dashboards refresh when their tab regains focus.** The release, triage,
  and Apple release dashboards re-fetch their data when the browser tab
  becomes visible or the window regains focus, so a dashboard left open in
  the background is current the moment you switch back to it. Focus-driven
  refreshes are throttled to one per 15 seconds so rapid window-switching
  doesn't hammer GitHub or App Store Connect.
- Android: **Settings reorganized into categories.** The single
  scrolling settings screen is now a selectable category list — shown
  beside the selected category's options on wide screens (tablets,
  landscape foldables), drilling into a sub-screen with a back arrow on
  phones. Rules is a category like any other and opens the rules list
  directly, without the old header-plus-launcher-row indirection.
- Apple: **Settings reorganized into categories.** Account, Reading,
  Composing, Rules, and the rest are now a selectable category list,
  System-Settings style: side by side with the selected category's
  options where there's room (the macOS Settings window, the visionOS
  Settings tab), drilling into a sub-screen with a back chevron on
  iPhone and in the iPad settings sheet. The Rules category opens the
  rules list directly, replacing the old Rules section with its single
  "Mail rules" launcher button, and the macOS sheet workarounds for
  Rules, Acknowledgements, and the notification folder picker are gone —
  those screens now push in place, and the Debug Log link works on
  macOS.

## [1.7.5] - 2026-08-28

### Fixed
- Apple: **Settings footers wrap instead of truncating.** On macOS the
  explanatory grey text under a settings section was clamped to a single line
  and cut off mid-sentence — most visibly under the mail-rules list, where the
  clause explaining "continue to the next rule" was the part that disappeared.
  Every section footer now wraps to as many lines as it needs.

## [1.7.4] - 2026-08-27

### Added
- **Arch package for the Linux client.** `linux/packaging/arch/PKGBUILD` builds
  the `cabalmail` binary, its man page, desktop entry, AppStream metadata, icon,
  and a commented configuration reference, and `cargo xtask package arch` builds
  it from the working tree and lints it with `namcap`. A `package-arch` job runs
  the same command in an `archlinux:base-devel` container on every push, so the
  thing a user installs is built on the push that changed it rather than at
  release time. The package's dependency arrays come from
  `linux/packaging/deps/arch.txt`, the same per-distro list the CI containers
  install from, and the composer's vendored marked and turndown are pinned
  upstream tarballs rather than an `npm` build dependency. Tests fail the build
  if the PKGBUILD and that list disagree, if the pinned JavaScript drifts from
  `react/admin/package-lock.json`, or if the package stops installing a file it
  ships. Publishing to the AUR stays a manual step.

### Fixed
- Apple: **Enabled toggle and actions menu in the macOS rules list.** Both sat
  inside the row's navigation link, which macOS treats as a single hit target,
  so every click in a rule row — including one dead-centre on the toggle or the
  `⋯` glyph — opened the rule editor instead. They now sit beside the link, and
  clicking the rule's name still opens the editor.

## [1.7.3] - 2026-08-27

### Fixed
- Android: **Discarded drafts leave the list.** Discarding a draft removed it from the server straight away, but the composer never told an open Drafts list what it had done, so the row — and the count pill still counting it — sat there for up to a minute until the next foreground poll, which read exactly like a discard that had failed. The composer now announces every change it makes to the Drafts folder on the same event bus every other screen uses, so a discarded draft disappears at once, a draft saved on close appears at once, and a sent message's draft copy goes with it. A discard the server declines is now logged and refetched rather than swallowed. Separately, a composer resumed from the Drafts folder is titled "Draft" rather than "New message".

## [1.7.2] - 2026-08-27

### Changed
- Android: **Unread folders stand out in the list.** Folder names with
  unread messages now render in the theme highlight color, while caught-up
  folders dim, so the folders needing attention read at a glance.
- Apple: **Unread folders stand out in the sidebar.** Folder names with
  unread messages now render in the accent color, while caught-up folders
  dim to secondary, so the folders needing attention read at a glance.
- Android: **Three-pane windows launch into INBOX.** Windows wide enough
  for the folder + list + reader mail view now open on the INBOX message
  list at launch, like phones, instead of the standalone folder hub — the
  folder list is already on screen as the leading pane. Medium-width
  windows (list and reader only) still launch on the folder list.

### Fixed
- Android: **Resumed folder opens its own list.** After a cold launch the remembered folder's title sat over INBOX's messages and pills, and tapping a row opened — and flagged, or trashed — whatever message held that uid in the remembered folder. The resume cursor now rewinds to the folder list before opening its target instead of reusing the INBOX launch entry, so title, list, pills and taps all name the same folder.
- Android: **Expired sessions say so.** A refresh token that has aged out or been revoked draws the same `NotAuthorizedException` from Cognito as a mistyped password, and the client mapped both to "Invalid username or password". The refresh path now reports "Your session expired — sign in again" while a genuine sign-in failure still reports the credential.
- Apple: **Expired sessions no longer read as a rejected password.** A refresh token that has aged out or been revoked draws the same `NotAuthorizedException` from Cognito as a mistyped password, and the client mapped both to "That username or password wasn't accepted." The refresh path now reports "Your session expired. Sign in again." while a genuine sign-in failure still reports the credential.

## [1.7.1] - 2026-08-26

### Added
- **Mail-rules alarms and documentation.** Always-on CloudWatch alarms
  for the rules pipeline — compiler self-test failures at imap start,
  rule-skip counts breaking from their baseline, rule-driven
  forward/reply bursts (loop indicator), and set_rules p99 write
  latency past the 1s editor budget — plus docs/mail-rules.md, the
  as-shipped user and operator reference, linked from the user manual
  and operations docs.

## [1.7.0] - 2026-08-26

### Added
- Android: **Retry for failed message loads.** When the reader can't load a
  message body, the error now comes with a Retry button that re-fetches the
  message, matching the Apple clients.
- Android: **Collapsible folder list sections.** The mail tab's folder
  list now mirrors the Apple clients' two sections: Subscribed, expanded
  by default, and All folders, collapsed by default. Each section's
  disclosure is remembered on the device, and unread badges now refresh
  proactively for subscribed folders only.
- Android: **Mail rules editor.** Settings gains a Mail rules screen:
  author, reorder, enable, duplicate, and delete the server-side mail
  rules the IMAP tier applies to arriving messages. Rules match
  From / To / Cc / Subject / Body, file into existing folders (move,
  copy, archive, delete), and can flag, mark read, forward, or
  auto-reply. Edits auto-save with cross-device conflict detection,
  matching the Apple clients.
- Apple: **Mail rules editor.** Settings gains a Rules section on every
  platform: author, reorder, enable, duplicate, and delete the server-side
  mail rules the IMAP tier applies to arriving messages. Rules match
  From / To / Cc / Subject / Body, file into existing folders (move, copy,
  archive, delete), and can flag, mark read, forward, or auto-reply.
  Edits auto-save with cross-device conflict detection; on macOS the
  editor opens as a sheet from the Settings window.

### Fixed
- Android: **Filter pills search the whole folder.** The Unread and Flagged
  pills narrowed only the already-loaded rows, so on a large folder they
  showed an empty list whenever the matches sat deeper than the loaded
  window — on a very large folder, effectively always. They now run the same
  folder-scoped server search as the Apple clients and page through every
  match as the list scrolls.
- Apple: **Search and filter results page in as you scroll.** The Unread and
  Flagged pills (and text search) loaded a fixed first batch — at most 200
  rows for a pill — and stopped, so on a large folder most matches were
  unreachable. Results now load a page at a time as the list scrolls, all the
  way through the match set, and a refresh of an active search keeps the
  depth already loaded instead of snapping back to the first page.
- **Envelope decoding tolerates non-UTF-8 bytes in BODYSTRUCTURE.** A message
  whose MIME metadata carries raw 8-bit bytes (an unencoded Latin-1 attachment
  filename, for instance) failed the whole envelope page with a server error:
  one such message broke every `/search_envelopes` or `/list_envelopes`
  response whose page contained it, which surfaced as the Unread filter
  showing an empty list. Byte strings in a BODYSTRUCTURE now decode with a
  Latin-1 fallback instead of failing the request.
- Apple: **Add and delete rules on macOS.** Once a first rule existed, the
  macOS rules window offered no way to add another or delete one: the
  toolbar add button doesn't render in the Settings sheet, and row deletion
  hid behind iOS-only swipe gestures and an unadvertised right-click menu.
  The list now carries an explicit "Add rule" row and a per-row menu with
  Duplicate and Delete.
- Android: **Reliable rule auto-save.** Typing in the rules editor could
  cancel an in-flight save that the server had already committed, leaving
  the app behind the server's rule-set version; the next auto-save was then
  misreported as "Rules updated on another device", and Reload threw away
  the newer edits. The debounce timer and the save request are now
  independent, so a keystroke only resets the timer.
- Apple: **Reliable rule auto-save.** Typing in the rules editor could
  cancel an in-flight save that the server had already committed, leaving
  the app behind the server's rule-set version; the next auto-save was then
  misreported as "Rules updated on another device", and Reload threw away
  the newer edits. The debounce timer and the save request are now
  independent, so a keystroke only resets the timer.

## [1.6.0] - 2026-08-25

### Added
- Android: **Three-pane mail layout on wide screens.** When the window
  fits it — a phone in landscape, a tablet, a wide foldable — the mail
  view adds the folder list as a leading pane beside the message list and
  reading pane, with the open folder highlighted. Picking a folder swaps
  the message list in place, the two message panes split the remaining
  width evenly (medium-width windows previously showed only one at a
  time), and the message list drops its now-redundant back arrow while
  the folder pane is visible.
- **User-defined mail rules (server side).** The IMAP tier now
  evaluates per-user mail rules on every incoming delivery, ahead of
  default delivery: conditions match From / To / Cc / Subject / Body
  (case-insensitive contains, ANDed), rules run in the user's chosen
  order, the first match fires, and each rule can opt into
  continue-to-next. Actions: move, copy, archive, and delete, plus
  the independent extras flag, mark as read, forward (loop-guarded,
  so a forward that routes back to the same mailbox is forwarded
  exactly once), and auto-reply (reply comes from the address the
  message was delivered to, marked per RFC 3834, with a 7-day
  per-sender suppression window and a 100-per-day cap). Rule sets are
  stored server-side with optimistic concurrency and a 90-day audit
  history, and are compiled to procmail with every user-supplied
  value escaped or the rule skipped - user input never lands as raw
  procmail syntax, and a rule that fails to compile never affects
  delivery of the message. BCC is deliberately not offered as a
  condition field: it is not present in delivered mail and would
  silently never match. Managed via the new `get_rules` /
  `set_rules` endpoints; the rule editors in the client apps ship
  separately.

### Fixed
- **Blank push notifications from a truncated delivery.** A local delivery
  interrupted mid-write (the mail tier's periodic sendmail restart) can leave
  a zero-byte message file in the mailbox. `/push_envelope` treated the empty
  fetch as valid content, so every Apple device enriched its alert into empty
  title and body instead of the designed "New mail" fallback, and the empty
  bytes were written to the message cache, where they also made the message
  open blank forever after. Empty raw content is now treated as the message
  being gone: the endpoints answer 404, nothing is cached, and an
  already-poisoned cache entry is deleted and refetched on the next read.
  Relatedly, Message-IDs containing `/` (every GitHub notification) were
  failing the enrichment endpoint's validation and silently degrading to the
  wake signal's stale UID hint, which mis-targets enrichment during delivery
  bursts; a dedicated Message-ID validator now lets them resolve by search.
- Android: **Reply from Sent addresses the recipients.** Replying to your
  own message in the Sent folder used to target yourself and leave From
  unset. Reply and Reply All now invert the addressing: From is the alias
  the original was sent from, Reply goes to the original To, and Reply All
  carries the original To, Cc, and Bcc (for mail sent after the Sent copy
  began retaining Bcc). Your own addresses never land in the recipient
  lists.
- Apple: **Reply from Sent addresses the recipients.** Replying to your own
  message in the Sent folder used to target yourself and lose the alias you
  sent from. Reply and Reply All now invert the addressing: From is the
  alias the original was sent from, Reply goes to the original To, and
  Reply All carries the original To, Cc, and Bcc (for mail sent after the
  Sent copy began retaining Bcc). Your own addresses never land in the
  recipient lists.
- **Reply from Sent addresses the recipients (web).** Same inversion as the
  native clients: replying to your own message in the Sent folder seeds From
  with the alias the original was sent from and targets the original To
  (plus Cc and Bcc on Reply All) instead of replying to yourself, without
  the spurious blind-copy warning. Serving this, `/list_envelopes` and
  `/search_envelopes` now expose a `bcc` field, populated for messages whose
  stored copy carries a Bcc header. A reply-seeded From the user no longer
  owns is cleared once the address list loads instead of wedging Send.
- **Sent copies keep the Bcc header.** `/send` used to strip `Bcc` from the
  copy it stages for the Sent folder, permanently destroying the sender's
  only record of who they blind-copied. The stripping protected nothing:
  only the mailbox owner can read Sent, and blind recipients were never at
  risk on the wire (smtplib strips `Bcc` from the transmitted message, and
  delivery uses an explicit recipient list). Sent copies now retain `Bcc`,
  matching drafts and mainstream mail clients. Messages sent before this
  change are unaffected - their Bcc information was never stored and cannot
  be recovered.

## [1.5.0] - 2026-08-23

### Added
- Android: **Mark as read and Archive from the notification.** New-mail
  notifications now carry both actions: a tap dismisses the alert
  immediately and applies the change on the server in the background,
  retrying on transient failure — no need to open the app. Archive uses
  the same Archive mailbox as the in-app action and is omitted when the
  mail is already there.
- Android: **Per-folder push opt-in.** A "Notification folders" picker in
  Settings scopes instant push alerts on this device to the inbox only (the
  default), every folder, or an explicit selection — matching the Apple
  clients' per-device behavior. The fallback background check still covers
  the inbox only.

### Changed
- Android: **Disposed rows animate out of the list.** The optimistic
  removal after a swipe-dispose, move, or purge was instantaneous, abrupt
  enough for the eye to miss. The departing row now fades out over a
  quarter second while the rows below glide up to close the gap, in both
  the message list and search results. Rows still appear instantly; only
  removal animates.

## [1.4.0] - 2026-08-23

### Added
- Android: **Instant new-mail push notifications.** Where Google Play
  services is available, new mail now raises a notification within seconds
  via FCM instead of waiting for the 15-minute background check (which
  remains as the fallback). The push itself is content-free — sender and
  subject are fetched from the mail server by the app, so Google's
  infrastructure never sees message content. Registration is tied to the
  existing notifications opt-in in Settings and is removed on sign-out.
  Builds without Firebase config (all CI builds) are unaffected. Phase 3 of
  docs/1.x/android-push-notifications.md.
- **FCM sender in the push-notification pipeline.** `push_dispatch` now
  routes each registered device token to its platform's sender — Apple rows
  to APNs, `android` rows to Firebase Cloud Messaging (HTTP v1, data-only,
  content-free wake signals) — and `/push_register` / `/push_deregister`
  accept the Android app's bundle id and FCM token format. The credential
  lives at `/cabal/fcm/service_account` (Terraform-seeded placeholder,
  operator-provisioned); until it is seeded, Android sends drop cleanly
  with Apple delivery untouched, mirroring the APNs posture. Adds a
  `Platform` dimension to the `Cabal/Push` CloudWatch metrics. Phase 1 of
  docs/1.x/android-push-notifications.md.

### Security
- **The API Gateway access log has a log group of its own, and the execution log now ages out.** The stage's access log was written into the execution log group — the one whose per-method overrides had been running at `INFO` with request/response tracing on, so it holds truncated request bodies and `Authorization` headers alongside the per-request access records. One group meant one retention for both, and the only lever for ageing the body history out would have taken the access log with it. The two are now separate groups: the access log keeps the stack's standard year, while the execution log drops to 30 days so the body history it accumulated retires within a month. Entries already written stay in the group that received them, so the pre-split access-log records age out with the execution log.

## [1.3.5] - 2026-08-22

### Changed
- Android: **Message rows show the delivered-to address.** The first line
  of each message-list row now reads "sender → address", matching the
  Apple clients: the dimmed destination is the address the message was
  delivered to — preferring a recipient on one of the deployment's mail
  domains (subdomain-aware), falling back to the first To/Cc entry, and
  dropping the arrow when there are no recipients.
- **Release dashboard holds Promote while merged fixes await tester
  sign-off.** When an open tester/fixer-cycle issue has a claimed fix
  (a `fixer/N-…` branch, a closing reference, or an "Addresses #N"-style
  mention) merged on stage but not yet released, the Promote buttons are
  disabled and a banner lists the pending issues with their PRs — closing
  the issue, which the retest pass does, releases the hold. Bare `#N`
  context mentions deliberately don't count, and released-vs-pending is
  decided per merge commit against main, so an already-shipped fix never
  re-blocks.

### Fixed
- Apple: **Picking a folder during a search now goes there.** On iPad and macOS, choosing a mailbox in the sidebar while search results were showing marked the row selected and left the message column on the results, still titled "Search" — and re-choosing the mailbox that was already selected did not even dismiss the folder panel. A folder pick now ends the search the way the search field's own clear button does, and lands the column on that mailbox.
- Apple: **The watch's confirmation dialogs offer a labelled way out too.** "Revoke <address>?" and "Suspend <address>?" on the watch each came up showing one labelled control — the irreversible one — because watchOS drops a cancel-role button exactly as iPhone and visionOS do. Both now take the back-out role from the same shared rule the other nine dialogs use, so a **Cancel** is drawn beneath the destructive button.

### Security
- **Every admin mutation now carries the per-caller ceiling and the audit line.** `confirm_user`, `assign_address`, `unassign_address` and `repair_dns_record` ran the admin-group guard and neither of the other two controls their five siblings have had since 0.10.x, so confirming an account, rewriting a `cabal-addresses` row and UPSERTing a Route 53 record were each unbounded per caller and left no greppable `AUDIT` record of who did what. All four now emit an audit line on success and on failure and are bounded at the same 30-actions-per-minute ceiling. Read-only admin endpoints are unchanged, and are now named individually in the test that pins the rule rather than left to be inferred.
- **Per-method API Gateway overrides no longer opt out of the logging policy.** API Gateway resolves method settings by longest match rather than by merge, so the per-method entries the gateway writes for caching replaced the `*/*` defaults wholesale instead of inheriting them. The `*/*` entry read correctly as `ERROR` with request/response tracing off, while the overrides that actually governed each call did not: 29 of 51 methods in prod and 35 of 51 in stage were running at `INFO` with `dataTraceEnabled`, writing address and envelope metadata into an execution log group kept for a year. The observability policy is now stated once and restated by every override, so no method can silently fall back to the API's own defaults.

## [1.3.4] - 2026-08-22

### Added
- Android: **Unread dot in message lists.** Unread rows now lead with a
  primary-color dot ahead of the sender avatar, complementing the bold
  text (which was too subtle on its own) and matching the Apple clients'
  unread indicator. The dot's slot is always reserved, so marking a row
  read never shifts its layout.

### Changed
- Android: **Instant message-list actions.** Swipe-to-dispose, move,
  purge, and read/flag changes now update the message list, filter pills,
  and counts immediately instead of waiting for the server, from the list,
  the reader, and search results alike. On the rare server-side failure
  the list surfaces the error and reconciles by refetching, and background
  polling holds off while a change is still being confirmed so it cannot
  resurrect a row the user watched leave.

### Fixed
- Android: **Flag changes from other clients land on refresh.** The message
  list served already-cached rows without re-fetching them, so a flag set or
  cleared elsewhere never reached the screen — a star cleared in another
  client survived pull-to-refresh (and app restarts) indefinitely. A cached
  band now paints only as a warm start while the row is re-fetched, and the
  server copy wins unless that row's own flag write is still in flight.

## [1.3.3] - 2026-08-21

### Added
- Android: **Dispose button honors its settings.** The reader's dispose
  button now shows what it will do — an archive box when the preference is
  Archive (previously always a trash can), red trash only for Trash-bound
  actions, restore inside Archive, and permanent delete inside Trash — and
  afterwards opens the message your "After disposing" preference names
  (next, next unread, previous unread, or first unread; new Settings row,
  synced with the Apple clients) instead of always bouncing to the list.
  Long-pressing the button opens the Apple-style split menu of every
  action-and-advance pair; picking one makes it the new default and runs
  it immediately.
- Android: **Brand mark above the folder list.** The folder list's top bar
  now shows the Cabalmail mark in place of the app-name text — forest in
  light, mint in dark — matching the Apple clients' sidebar branding. The
  drawable is generated from the shared source vector by
  scripts/generate-logo-assets.
- Android: **Link menu in the reader.** Tapping a link in a message body now
  opens an action sheet — matching the Apple clients' link popover — showing
  the full destination URL with copy, open (in the browser, or the handling
  app for `mailto:` and other schemes), and share actions. Previously the
  reader's hardened WebView swallowed link taps outright, leaving links
  inert. Plain-text bodies get the same treatment: web URLs, `www.` hosts,
  and email addresses are detected and feed the same menu. Executable and
  local schemes (`javascript:`, `data:`, `file:`, `intent:`, …) stay
  silently swallowed, and the HTML body no longer reloads — losing the
  reading position — when unrelated screen state changes.

### Changed
- Android: **Phones launch into the INBOX list.** On phone-width windows the
  app now opens straight to the INBOX message list, with the folder list one
  Back press beneath it; wide windows keep the folder-list hub. The
  pick-up-where-you-left-off prompt moves to the app-wide snackbar so it
  still appears over the launch view.

### Fixed
- Android: **Dispose icons match the action.** The dispose swipe's reveal
  and the selection toolbar's dispose button always showed a trashcan;
  they now show the archive box unless the dispose actually deletes
  (preference set to Trash, or purging inside Trash), matching their
  labels and the reader's dispose button.
- Apple: **Confirmation dialogs offer a labelled way out again.** On iPhone
  and visionOS, "Revoke <address>?", "Suspend <address>?", "Delete Forever?",
  "Empty Trash?", the folder-delete prompt and the large-selection guard each
  rendered as a popover showing only their destructive button — SwiftUI drops
  a cancel-role button in popover presentation, so the sole labelled control
  was the irreversible one. All nine dialogs now take the back-out role from
  one shared rule, which macOS still resolves to a proper cancel for Escape.
- Apple: **A send that races the draft autosave no longer leaves a copy in
  Drafts.** Tapping Send while the 60-second server autosave was mid-round
  trip delivered the message and kept a full, re-sendable copy of it in
  `Drafts` for good. `/send` carries the draft cleanup, so a send ends the
  session's server copy exactly as Discard does — it now runs through the
  same mutation queue, waiting behind any save in flight and refusing every
  tick that follows. A send that *fails* leaves the composer up and the
  session open, so the close-without-send push still reaches the server.

### Security
- **Refreshed the pinned `amazonlinux:2023` base digest again.** The `imap`,
  `smtp-in`, `smtp-out`, and `sinkhole` Dockerfiles now pin the latest
  upstream `amazonlinux:2023` multi-arch index digest, picking up patched
  `python3`, `python3-libs`, `glib2`, and `gawk` packages on next rebuild.

## [1.3.2] - 2026-08-20

### Changed
- **Approval gate before the Play Console upload.** `android.yml` now
  runs its upload behind the same `gate-prod`/`gate-stage` environments
  as the Terraform, app-deploy, and TestFlight workflows, so a prod
  upload waits for the gate environment's required reviewers; a gate
  environment with no protection rules (currently `gate-stage`) passes
  on its own.

### Fixed
- Android: **Brand launcher icon.** The installed app now shows the
  Cabalmail mark instead of a placeholder envelope glyph: an adaptive icon
  (forest glyph on the cream plate, with a monochrome layer for themed
  icons) generated as vector drawables from the authoritative brand vector,
  matching the Play Store listing icon. The splash screen background now
  uses the brand forest green.
- Android: **Reader mode stays dark at phone widths.** The reader
  stylesheet was appended after the author's styles and relied on cascade
  order to win, but that only beats author rules of equal CSS specificity.
  Marketing emails carry `@media (max-width: ...)` class rules with
  `!important` white backgrounds for their "mobile" layout, so the reader
  went light-text-on-white on phones (and narrow windows) while looking
  fine at tablet width. Reader mode now strips author `<style>` blocks and
  stylesheet links outright; inline styles are still overridden by the
  reader stylesheet.
- Apple: **Sidebar sections can be collapsed and reopened again.** The
  Folders list's "Subscribed" and "All folders" headers now carry their own
  disclosure control. "All folders" ships collapsed, and neither macOS nor
  visionOS drew anything to open it with — on visionOS that stranded `Sent`,
  `Trash` and `Drafts`, and on macOS only an unmarked click on the header
  text would reach them; on iPadOS the header was equally inert but every
  folder was drawn whatever the stored state said. All three now honour the
  same rule and the same control.

## [1.3.1] - 2026-08-19

### Added
- Android: **Play Store listing icon.** `make logo` (and the Logo Assets
  workflow) now also renders `android/app/src/main/ic_launcher-playstore.png`,
  the 512×512 opaque PNG the Google Play Console requires for the store
  listing, from `vector/cabalmail-logo.svg` alongside the Apple, React, docs,
  and front-door derivatives.

### Changed
- Android: **Targets Android API 37; build toolchain refresh.** The client
  now compiles against and targets API 37 (Android 17 compatibility-mode
  behaviour applies) — forced by the Compose BOM 2026.08 line, whose
  artifacts require compileSdk 37 and whose `OldTargetApi` lint check the
  build treats as an error. Alongside: Gradle 8.14 → 9.7, AGP 8.10 → 9.3
  (built-in Kotlin support, so the standalone `org.jetbrains.kotlin.android`
  plugin is gone), Kotlin 2.1 → 2.4, KSP 2.3, ktlint plugin 14, JUnit 6,
  Room 2.8, ktor 3.5, coroutines 1.11, kotlinx-serialization 1.11, Amplify
  2.39, coil 3.5, and gradle-play-publisher 4.1. `material-icons-core` is now
  an explicit dependency (material3 no longer pulls it in transitively).
  Supersedes the dependabot group PR #1147, which could not build as-is.
- Android: **Sign-in says what the control domain looks like.** The
  sign-in form now carries always-visible supporting text under "Control
  domain" naming the expected shape (`admin.example.com` — the host that
  serves the admin web app), and a domain that does not resolve is reported
  as "No such host" with that shape, instead of the generic
  check-your-connection line that also covers being offline. A tester
  typing a mail domain instead of the control domain had no way to tell
  which of the two was wrong.
- Android: **Sign-in asks for the server.** The sign-in screen now takes the
  control domain alongside the username and password, the same as the Apple
  client, and remembers it per install so it is prefilled next time. Nothing
  environment-specific is baked into the build any more: one build works
  against any Cabalmail deployment, and Settings shows the server under
  Account. Existing installs whose build carried a domain keep their session;
  any other install is asked to sign in once, entering the server.
- Android: **Sign-in tokens now use an Android Keystore key the app manages
  itself.** The library the client relied on for at-rest token encryption,
  `androidx.security:security-crypto`, has been retired upstream rather than
  replaced, so its `EncryptedSharedPreferences` is gone from the auth path.
  Tokens are now encrypted with an AES-GCM key held in the Android Keystore —
  the same protection, without an abandoned dependency guarding the session.
  An existing session is migrated on the first launch after updating, so
  signing in again should not be necessary.
- **Monitoring probes the IMAP path that carries mail.** The blackbox job that
  probed the removed `imap.<control-domain>:993` listener is replaced by an
  `imap_starttls` probe of `imap.cabal.internal:143` - plain TCP upgraded with
  STARTTLS, which is what the API Lambdas do. Cert-expiry coverage is
  unchanged: the ACM control-domain cert is observed on the CloudFront HTTPS
  probe and the Let's Encrypt mail cert on submission `:465`. The Kuma
  monitor, its `alert_sink` runbook key, the Mail Tiers dashboard panels, the
  cert-expiry and probe-failure runbooks, and `docs/monitoring.md` follow;
  a new unit test pins the monitor names in the docs to the runbook map so
  the two cannot drift apart silently again.

### Fixed
- Android: **Archive marks read; no duplicate moves.** Archiving (swipe,
  reader, bulk, search) now marks the message read in the same
  `/move_messages` call, as the Apple and React clients do — it was being
  moved unread. The swipe surface fired its action twice when a row was
  dragged all the way to its edge (foundation invokes `confirmValueChange`
  both as the drag ends and again from settle), and the view models accepted
  the repeat; Dovecot runs two concurrent MOVEs of one message
  independently, so the archive gained a duplicate copy, or the later MOVE
  failed with "Could not move message" after the first had already expunged
  the source. Swipes now fire once per gesture, and a move or purge already
  in flight for a UID drops any repeat request.
- Apple: **Bulk "Archive" button no longer trashes the selection.** The
  multi-select action bar's first button drew "Archive" but ran the
  account's *Dispose action* preference, so with that set to Trash it
  deleted the selection instead of filing it — on iPhone, iPad and macOS,
  with no confirmation for a small selection. Its caption, glyph and
  operation now come from one rule that reads the folder and not the
  preference; Restore inside Archive and the rescue out of Trash are
  unchanged, and the preference-driven surfaces (row swipe, reader dispose
  button, Cmd+Delete) still follow it.
- Apple: **Clearing the body now clears the draft.** Typing in the composer's
  Rich Text pane and then deleting it all left the composer dirty for the rest
  of the session: Cancel still raised "Discard draft?" over a visibly empty
  message, autosave still wrote one to the server, and sending it carried
  WebKit's leftover block markup as the body. The composer now asks whether
  the pane holds anything *now* rather than whether it was ever touched, and
  an emptied pane is treated as empty. A reply's quoted original and a resumed
  draft's body are still content, as they were.
- Apple: **Discard Draft no longer leaves the draft on the server.** Pressing
  Discard while the 60-second background save was mid-round-trip expunged the
  copy the composer was holding and then let the completing save append a
  fresh one, so a draft the user had explicitly thrown away stayed in Drafts —
  and Edit Draft on it reopened the message with Send live. Discarding now
  waits for any save already in flight and drops the copy that save landed,
  and a save that arrives after a discard is refused outright.
- Apple: **One disclosure chevron on the compose From pop-up.** On macOS the
  control drew two side by side inside the same capsule — the label's own, plus
  the one AppKit's bordered menu adds. The label now draws its chevron only on
  the platforms whose menus don't supply one.
- **IMAPAuthFailureSpike runbook and alert text describing a threat that no
  longer exists.** Both told the operator that a spike is most likely an
  internet brute force against the public IMAP listener, and the runbook's
  remediation blocked port 993 at a security group and a NACL — controls that
  have been dead since that listener was removed. The runbook now names the two
  causes that remain (the API Lambdas failing to authenticate, or an unexpected
  in-VPC source attempting logins), points at the task-ENI security group as
  the control surface, and records that a plaintext-dialling consumer locks
  itself out *without* firing this alert. A new unit test pins every port a
  runbook prescribes acting on to a port the mail tiers actually publish.
- Apple: **macOS File ▸ New Message with every window closed.** ⌘N and the File menu item reported themselves enabled and silently did nothing once the last window was closed — the state the menu-bar residency exists to make ordinary. Both now open the compose window directly, the way the menu-bar extra's identically-named item already did. Mailbox ▸ Refresh, which shared the fault and has no list to reload in that state, dims instead of advertising a dead command.
- Apple: **Photo attachments keep their real format.** Pictures attached from
  the photo library on iPhone, iPad and Vision Pro went out announced as
  `image/jpeg` with a `.jpg` name whatever they actually were — the bytes
  were never converted, so a PNG or a camera HEIC arrived intact inside a
  part describing it as something else. Recipients that trust the declared
  type could fail to render it, and "save attachment" wrote a `.jpg` that was
  not a JPEG. The composer now reads the format out of the bytes it is about
  to send.
- Apple: **Settings pickers that name a setting now show that name.** The
  dispose-action row rendered as a bare `Archive | Trash` segmented control on
  iOS and iPadOS — the two rows directly beneath it were labelled, so it read
  as a heading-less oddity, and VoiceOver announced "Trash, selected" with no
  indication of what was being set. The Appearance theme row had the same
  problem. Both now carry their label, on every platform.

### Security
- **IMAP tier requires TLS and trusts only loopback.** Dovecot on the `imap`
  container now sets `ssl = required` instead of `ssl = yes`, and its
  `login_trusted_networks` narrows from the NLB public-subnet CIDRs to
  `127.0.0.1`. Both settings existed to let the load balancer's
  TLS-terminated 993 listener forward plain TCP to 143 and still
  authenticate; that listener was removed in 0.11.x, and every consumer now
  dials 143 and issues STARTTLS before LOGIN. This closes the residual
  allowance that anything in the public subnets could attempt plaintext auth.
  The in-container IMAPS listener on 993 is switched off and its task-def
  port mapping and `LOGIN_TRUSTED_NETWORKS` env are gone.

## [1.3.0] - 2026-08-18

### Added
- Android: **First alpha - not yet for production use.** The native client
  described in the entries below lands in this release for the first time.
  It is an alpha: it builds, tests, and publishes to the Play Console
  internal track from CI, but it is not yet ready for production use - keep
  the Apple or web client as your primary mail access.
- Android: **Automated Play internal-track uploads.** `lint.yml` gains a
  `kotlin` job running the client's quality gate (unit tests, ktlint,
  Android Lint with warnings promoted to errors) on every PR touching
  `android/**`; the new `android.yml` runs the same gate plus an unsigned
  release build on `stage`/`main` pushes, then uploads a signed bundle to
  the Play Console internal track via gradle-play-publisher, warn-green
  until the signing/Play secrets are seeded. Dependabot now also watches
  the Android version catalog.
- Android: **Material 3 app shell with dynamic color.** New `android/`
  Gradle workspace starting the native client (Phase 1): `app` module
  (Jetpack Compose + Material 3 shell with dynamic color and platform splash
  screen) and `kit` module (runtime `config.json` fetch/cache service and
  the placeholder `CabalmailClient`), Kotlin-only, min SDK 31, JUnit 5 unit
  tests, and ktlint. See `docs/1.x/android-client-plan.md`.
- Android: **Sign-in (TOTP/SMS) and the full API client.** Hand-rolled
  Cognito `USER_PASSWORD_AUTH` client with TOTP/SMS challenge handling,
  automatic token refresh, and Keystore-encrypted session storage; the full
  Lambda API surface (`ApiClient` - folders, envelopes, search, messages,
  attachments, flags/moves, compose/drafts, preferences, nav state) with
  single-replay 401 recovery; and a working sign-in screen (Phase 3 core).
  15 new unit tests pin the wire contract's quirks (uid-keyed envelope maps,
  `REVERSE ` sort order, 409 duplicate-in-flight, maintenance 503s).
- Android: **Envelope, body, and address caches.** Room-backed envelope
  cache (LRU-bounded working window, UIDVALIDITY-mismatch invalidation),
  disk LRU cache for fetched message bodies (200 MB default cap, atomic
  writes), and an in-memory address repository whose favorites-first
  ordering feeds both the address list and the compose From picker
  (Phase 3 remainder).
- Android: **Folder list, message list, and reader.** Folder list with
  unread badges and pull-to-refresh; index-addressed sliding-window message
  list (placeholder rows, band loading through the envelope cache) with
  read/flagged emphasis, attachment, priority, and auth-failure indicators;
  and a message reader - hardened WebView (no JavaScript, remote content
  blocked until a per-message opt-in), plain-text fallback, flag/read
  toggles, archive-or-purge dispose, and body caching (Phase 4 core).
- Android: **Filters, sort, swipe/bulk actions, and search.** The message
  list gains All/Unread/Flagged filter pills with live `/folder_status`
  counts (patched locally as flags change), a sort menu (date received/
  date sent/sender/subject, either direction), swipe actions (toggle read,
  archive - or purge-with-confirmation in Trash), a long-press context
  menu, and bulk multi-select with a contextual action bar (read/unread,
  flag/unflag, move, dispose). Search arrives as a first-class cross-folder
  scope over `/search_envelopes` with a structured filter sheet and
  cursor paging; each result is labeled with, and operates on, its source
  folder. The reader adds To/Cc headers, SPF/DKIM/DMARC and priority
  chips, BIMI sender logos (colored-initials fallback, also in list rows),
  an Original/Reader render-mode toggle, inline `cid:` images resolved to
  data URIs, an attachment row that downloads via presigned URL and opens
  through a scoped FileProvider, and a move action. The folder list gets
  an Empty Trash action, and the cross-device resume cursor lands via
  `/get_nav_state` / `/set_nav_state`: same-install cursors restore
  silently on launch, foreign ones offer an opt-in "pick up where you
  left off" prompt (Phase 4 remainder).
- Android: **Compose with on-the-fly From and synced drafts.** The client
  can now write mail (Phase 5). The compose screen leads with a From picker
  that has no preselection - Send stays disabled until an owned address is
  chosen - with favorites first and "Create new address..." as its last item
  (a bottom sheet with local part, subdomain, permitted-domain picker,
  comment, and a Random fill), so minting a fresh relationship-scoped
  address is one tap away from every message. Recipients are chips with a
  learned autocomplete; the body is Markdown-canonical (a formatting
  toolbar over the Markdown buffer, rendered to the HTML part on the wire)
  so drafts round-trip losslessly with the Apple and web clients; photos
  and documents attach through the system pickers and stage to S3 via
  `/upload_url`. Reply / reply-all / forward open from a new bottom bar in
  the reader - From defaults to the owned address the original was sent
  to, subjects prefix idempotently, replies thread through the fetched
  body's headers overlaid on the envelope, and forward deliberately starts
  a new thread; a sent reply marks the original answered. Drafts follow the
  Apple sync model: a 5-second local buffer that survives a kill (offered
  at the next launch), a 60-second `/save_draft` sync that replaces the
  prior server copy, close-without-send saves to the server (or asks for a
  From, or drops an empty draft), Discard removes both copies, and messages
  in the Drafts folder offer Edit Draft with Bcc and threading recovered
  from the raw headers. Sending mints a session-stable Message-ID so a
  retry can never double-deliver, and hands the superseded draft to
  `/send` for cleanup. Cabalmail also registers as a share target: text,
  images, and files shared from other apps open a pre-filled compose.
- Android: **Address/folder management, synced settings.** Three new
  destinations behind the folder list's menu (Phase 6). **Addresses** lists
  the user's addresses favorites-first with a star toggle, swipe or
  long-press to revoke (behind a confirmation), pull-to-refresh, and a
  "request new" action that reuses the compose picker's creation sheet - a
  favorite sorts to the top of both this list and the From picker.
  **Manage folders** shows every folder with a subscription switch and
  message count, a "new folder" dialog with a parent picker, and delete for
  empty user folders. **Settings** covers Account (display name, sign out),
  Reading (mark as read, remote content, render mode, folder count display,
  default sort), Composing (default From address, signature), Actions
  (dispose to Archive or Trash), Appearance (theme, dynamic color, accent,
  density) and About. The shared subset - display name, theme, accent,
  density, and the per-client behaviours the Apple client already syncs -
  round-trips through `/get_preferences` / `/set_preferences` (server wins
  on launch; the server merges per key), so a change here shows up on the
  web and Apple clients and vice versa; dynamic color and the default sort
  stay on the device. Every consumer follows the setting live: theme and
  system bars, accent seed when dynamic color is off, row density, folder
  badges, default sort, dispose target and its labels, mark-read-on-open,
  remote content "always", default render mode, and the default From and
  signature seeded into new composes.
- Android: **Tablet split view, offline mode, and notifications.** The
  client grows into each form factor (Phase 7): Mail / Addresses / Folders /
  Settings become top-level destinations in a bottom navigation bar on
  phones and a navigation rail from medium widths up; on tablets and
  foldables the message list and the open message sit side by side
  (hinge-aware), the open row is highlighted, and the resume cursor lands in
  that split with the message preselected. Hardware keyboards get Ctrl+N
  (compose), Ctrl+R / Ctrl+Shift+R (reply / reply-all), Ctrl+Shift+U /
  Ctrl+Shift+L (toggle read / flag) and a j/k row cursor with Enter to
  open. Visible lists poll quietly every minute; an "Offline - showing
  cached mail" banner appears while there is no validated internet path,
  cached messages stay readable, and a send that fails offline is queued
  with a stable Message-ID and sent automatically on reconnect (the server
  deduplicates a retry it already delivered). Optional new-mail
  notifications check INBOX in the background about every 15 minutes (opt
  in from Settings; the permission is requested on Android 13+); tapping
  one opens the message. Reader-side flag and dispose changes now mirror
  into the list without a refresh, every failure gets a plain-language
  message, an expired session returns to sign-in with a reason, predictive
  back is enabled, and release builds are shrunk and obfuscated with R8
  (37.8 MB debug -> 4.9 MB release).
- **Play Console release notes from the changelog.** The prod Android upload
  in `android.yml` now writes release notes for gradle-play-publisher from
  the released `CHANGELOG.md` section: the bold headline of every
  `Android:`-prefixed entry, grouped by category under a "See CHANGELOG.md
  for details." lead, trimmed on whole lines to Google Play's 500-character
  cap (`.github/scripts/play-release-notes.py`). The `Android:` prefix is
  the Android counterpart of `Apple:` - a new `android-changelog.yml` gate
  requires it on PRs touching the client sources (both gates now share
  `check-client-changelog.sh`), and `scripts-tests.yml` fails a PR whose
  pending Android headlines no longer fit the budget.

### Changed
- Apple: **Narrower reader-view margins.** The reader-mode stylesheet's
  side padding is halved (20px to 10px per side), giving the message body
  more width; vertical padding and the reading-width cap are unchanged.

### Fixed
- **Cached message bodies now really go away when a message does.** The API
  Lambdas share one IAM policy that granted only `s3:GetObject`/`s3:PutObject`
  on the raw-message cache bucket, so every endpoint that retires a cached
  body — `send` discarding a superseded draft, `save_draft` replacing or
  discarding one, `purge_messages`, and `empty_trash` — had its delete refused.
  An expunged draft or purged message stayed readable through `fetch_message`
  until the bucket lifecycle rule aged it out. Those four endpoints now hold
  `s3:DeleteObject` on that bucket; the rest of the fleet is unchanged.
  `empty_trash` failed silently on top of this, because the batch delete it
  uses reports a refused key inside a successful response instead of raising —
  that response is now inspected, so a future failure is logged rather than
  reported as success.
- Apple: **Column-resize handle detaches its pan recognizer on the main actor.**
  The iPad message-list resize coordinator removed its window-level gesture
  recognizer from `deinit`, which runs on whichever thread drops the last
  reference — a UIKit call with no main-thread guarantee. The teardown now
  hops to the main actor, so a coordinator released off the main thread can
  no longer leave a recognizer installed on a live window, where it would
  cancel drags anywhere in the app.
- Apple: **A signature on its own no longer counts as a draft.** With a
  signature configured in Settings, every new message the composer opened
  arrived with the signature already in the body — so abandoning one raised
  the "Discard draft?" dialog on macOS and iPad, and leaving one open long
  enough saved a draft to the server containing nothing but the signature.
  The composer now asks whether the *user* wrote anything rather than whether
  the body is empty. A reply's quoted original and a resumed draft's body are
  still content, as they were.
- Apple: **One compose model per composer.** Opening a compose window or
  sheet built the compose view model twice — and with it a second WebKit
  rich-text editor — before SwiftUI discarded the extra copy, so every
  composer cost twice the memory and startup work it needed. The model is
  now built once, on every platform.
- Apple: **Editing in the Rich Text pane no longer sends a stale plain-text
  part.** A composer that opens with a body already in it — a resumed draft,
  a reply, or any message at all once a signature preference is set — used to
  ship that untouched seed as the message's `text/plain` part while the
  `text/html` part carried what was actually typed. A plain-text recipient
  read text the sender never wrote, and reopening the draft (which prefers
  the plain part) brought back the pre-edit body, so the edit looked lost.
  The two parts now agree: the pane the user actually wrote in wins.
- Apple: **Compose windows stop accumulating.** On macOS, iPadOS, and
  visionOS the compose scene group was keyed by the seed draft, and every
  compose session mints a new one, so SwiftUI retained a whole composer —
  view model, rich-text editor, and its web view — per session for the life
  of the app. Compose windows now take a recycled slot instead, which keeps
  a reply and a forward open side by side while bounding what is retained
  by how many composers are open at once. Measured on macOS: the per-session
  cost drops from ~8 MB to under 1 MB, flat across ten sessions.
- Apple: **Closing an untouched compose window no longer demands a decision.**
  On macOS, Cmd+W and the red close button put up the three-way "Discard
  draft?" dialog even over a composer nobody had typed in, where every answer
  threw away the same nothing. Both now run the same check the toolbar Cancel
  button does and close straight away, and still ask whenever there is a draft
  worth deciding about.
- **Web app: the folder rail no longer opens in the previous account's
  shape.** Collapse state for the Subscribed and All folders sections, and
  for individual folders, is now stored per user rather than under one
  browser-wide key, so a second account signing in gets its own rail
  instead of inheriting the first account's collapsed sections. The old
  unscoped keys — which also held the previous account's folder names — are
  cleared at the next login or logout.
- **Web app: cached folder and address lists no longer leak between
  accounts on a shared browser.** The localStorage caches are now keyed
  per user and swept at login as well as logout, so signing in as a
  different account fetches that account's data instead of serving the
  previous user's cache (which login only cleared if the previous user
  had used the Logout button).
- Apple: **Ghost folder row over the sidebar section header.** On macOS, creating or
  deleting a folder left the selected folder's row image painted over the "All folders"
  header, hiding the header text until the app was relaunched. The sidebar's two sections
  are now list sections rather than disclosure groups holding the rows, so a section
  header is no longer part of the row-recycling pool.
- **Triage dashboard finds PRs on locked issues.** The PR column relied on
  GitHub cross-reference events, and GitHub records none on a locked
  conversation - so once bot-opened issues began locking at creation
  (`lock-bot-issues.yml`, 2026-08-16) every fixer PR vanished from the board
  (e.g. #1129 showed no PR although #1135 addressed it). The dashboard now
  also scans the repo's PRs for a closing reference, a `#N` mention in the
  body, or a `fixer/N-...` head branch, and unions that with the timeline.

## [1.2.3] - 2026-08-17

### Added
- **BIMI backfill script.** `scripts/backfill-bimi-records.py` publishes the
  standard `default._bimi` TXT record for address subdomains created before
  BIMI publishing shipped. It reads the domain map and control domain from
  the deployed `new` Lambda, skips subdomains whose DNS is not live, leaves
  any existing BIMI record untouched, and is a dry run unless `--apply` is
  passed. Intended to be run once per environment from CloudShell.
- **Rust in the pull-request lint gate.** The `Lint` workflow now runs
  `cargo xtask ci` — rustfmt, clippy `-D warnings`, the kit and repo-shape
  tests, and the widget tests under xvfb — for PRs touching `linux/**`, on
  Ubuntu 24.04 (the GTK 4.14 / libadwaita 1.4 API floor). Edits to
  `lambda/api/set_preferences/function.py` trigger it too, so a
  preference-key divergence between the Lambda and the Linux client fails
  at review time rather than as a 400 at runtime.
- **CI for the Linux client.** `linux.yml` gates every push to `main` and
  `stage` under `linux/**`, running one `cargo xtask ci` step per job so the
  workflow and the pre-push gate run the same commands: formatting, the kit
  tests, the workspace and Lambda-contract checks, and — inside an
  `ubuntu:24.04` container — the workspace build and the widget tests under
  Xvfb. The container is what enforces the GTK 4.14 API floor on every push
  rather than at packaging time, and the job asserts the version it got. A
  test fails the build if a step has no job, a job names a step that does not
  exist, a job spells a `cargo` command of its own, or a file a job reaches for
  is missing from the workflow's path filter. See
  [`docs/1.1.x/linux-client-plan.md`](docs/1.1.x/linux-client-plan.md).
- **Lifecycle flow-chart on the triage dashboard.** An SVG diagram below the
  issue table maps every lifecycle label and the routes between them — entry
  via `needs-verification` or `tester-found`, the verify pass's verdicts,
  triage, the `accepted`/`fix-in-review`/`needs-retest` chain, and each
  terminal state — in the same label colors as the table, themed for light
  and dark. The Accept button is now also disabled while an issue still
  awaits verification, since accepting an unverified report wedges the
  tester's verify pass (its verdict transitions are all forbidden on an
  accepted issue).

### Changed
- **Stage-only promotion to prod.** The direct-to-prod scaffolding
  carve-out is retired: every change now reaches `main` by promoting
  `stage` through the release flow (`make promote`), with no
  feature-branch -> `main` PRs.

### Fixed
- **BIMI record published for admin-created addresses.** The admin
  address-create endpoint published four of the five canonical address DNS
  records, omitting the `default._bimi` TXT, so mail sent from an address
  created that way carried no Cabalmail mark — until a suspend/reinstate cycle
  silently added the record it never had. Both create paths now publish the
  canonical record set from one place, so a record added in future cannot reach
  only one of them.
- **Reserved infrastructure labels refused on both address-create endpoints.**
  `/new` refuses to put an address on one of the control domain's
  infrastructure labels (`admin`, `www`, `imap`, `smtp`, `smtp-in`, `smtp-out`,
  `mail-admin`), where the record would either collide with an existing CNAME or
  overwrite an auth record. The admin "create on behalf of a user" endpoint
  reached the same Route 53 change through its own copy of the create path and
  carried no such check. Both endpoints now apply one shared guard, and that
  guard additionally refuses `mail-admin` on *every* mail domain, not just the
  control domain: it is the subdomain the system sender is provisioned on, and
  an address there could send mail that DKIM-signs and SPF-aligns exactly like
  a Cabalmail notification.
- Apple: **A discarded draft could be reopened and sent.** Discarding a draft
  that had been opened from the Drafts list expunged the server copy but told
  neither the list nor the reader, so the row stayed and the reader kept
  rendering the thrown-away draft — and Edit Draft on it reopened the whole
  message with Send live, which delivered. Cancelling a resumed draft whose
  body had been emptied dropped its server copy just as quietly. Both exits
  now prune the rows they retired and let the reader go.
- Apple: **Cancelling an untouched composer no longer asks what to do with it.**
  New Message → Cancel put up the three-way "Keep a copy of the draft for later,
  discard it now, or go back to editing" dialog over an empty buffer, where every
  answer keeps nothing. The composer now just closes; anything worth keeping —
  including a body the editor failed to hand back — still asks.
- Apple: **A newly saved draft appears in an open Drafts list at once.** Saving
  a brand-new message while sitting in the Drafts folder left the list unchanged
  until its status poll came round, anywhere up to 30 seconds later — the three
  compose exits that already reported (send, save on a resumed draft, discard)
  all announce a copy going away, and a first save only adds one. The save now
  reports the copy it created, so the list refreshes on the spot; nothing is
  pruned and whatever you were reading stays put.
- Apple: **Taps on the trailing edge of an iPad message row.** The drag handle
  that sizes the message-list column was a hit-testable strip, so the trailing
  22pt of every row — including part of the date and the `Select` glyph —
  silently swallowed taps and the row never opened. The handle now claims no
  touches of its own: a pan recognizer above the list begins only for a
  horizontal drag that starts at the column's edge, and everything else reaches
  the row.
- Apple: **Phantom Drafts row after sending an autosaved draft.** A draft left
  open past the 60-second server autosave was saved back under a new UID, and
  sending it only retired that newest copy — so the Drafts list kept showing a
  row for the copy the autosave had already replaced. The row opened a fully
  populated reader with Edit Draft, from which the message could be sent a
  second time. Sending now retires every Drafts copy the compose session
  created.
- Apple: **Saving a draft from the reader dropped the edit you just saved.**
  Save Draft on a draft opened from the Drafts list replaces the server copy
  under a new UID, and neither the list nor the reader the app returns to
  learned about the swap — so the reader kept rendering the retired copy.
  Edit Draft from there reopened the pre-edit text, and sending it delivered
  that stale version while leaving the newer saved copy behind in Drafts. The
  list now prunes the retired copies and moves the reader onto the one that
  survived.

### Security
- **Comment lockdown on pipeline-created issues.** A new workflow locks every
  issue opened by the automation account at creation, so only repository
  collaborators can comment on it. Issues the agent pipelines file and later
  read back are no longer writable by arbitrary accounts on the public repo
  (prompt-injection hardening); human-opened issues are unaffected.

## [1.2.2] - 2026-08-14

### Changed
- Apple: **Reworked macOS reader toolbar.** Every reader action is now its own
  toolbar button — Move, Show plain text, View source, View headers and Print
  join the existing seven — and the app's own "…" menu is gone from macOS. The
  buttons are ordered so a narrowing window folds them into the system's
  toolbar-overflow popup least-important-first (Print first, Reply and
  Archive/Delete last), instead of eating the filing actions first, and every
  button now carries a label so the popup's rows aren't blank. Keyboard
  shortcuts ride the window rather than individual buttons, so they keep
  working at any window width. The global search field moved from above the
  reading pane to above the message list, whose results it shows, and the
  "…" menu's alternate Archive/Delete item is gone everywhere — the dispose
  button's own option menu already offers every destination.

### Fixed
- Apple: **Cmd+Delete in a narrow macOS window.** The chord rode the reader's
  dispose toolbar button, so once the window was narrow enough for the system
  to fold that button into its "more toolbar items" popup, the chord silently
  did nothing. It now rides a control the toolbar can't evict, and works at any
  window width.
- Apple: **Deleting the folder you are looking at now moves you to INBOX.**
  The sidebar row disappeared but the selection kept pointing at the deleted
  folder, so the window title stayed on it, the message list stayed empty, and
  refreshing from there rendered a bare "Internal server error." — the only way
  out was picking another folder. Deleting a folder other than the selected one
  is unaffected, as is a selected child of a deleted parent.
- Apple: **Global search and the Addresses panel are reachable again on iPad.**
  The message-list column draws its own navigation bar at column width, and the
  search field plus the four fixed buttons overran it, so iPadOS folded the
  field and the Addresses button into a system overflow that never opened —
  leaving both with no entry point. The field now draws in the column itself,
  above the list, where it takes the column's width, keeps its magnifier and
  full placeholder, and shrinks with the column when the Addresses panel opens
  instead of hanging under the neighbouring pane. macOS keeps its toolbar
  search field unchanged.
- Apple: **The sidebar's unread badge keeps up with the message list.** New
  mail found by the list's own refresh (the toolbar button, pull-to-refresh or
  the background poll) moved the list's Unread count but left the sidebar badge
  on its old value until the sidebar was refreshed separately, so two counts of
  the same thing disagreed in one window. Both now come from the same server
  reply.
- Apple: **The New Folder sheet shows its example inside the name field
  again.** On macOS the `e.g. Projects` hint was drawn as the row's leading
  label, to the left of the box and under the `Name` header, so the sheet read
  as a field labelled with an example that never went away. It is now grey
  placeholder text inside the empty field, as on iOS.
- Apple: **A message queued while the outbox was draining no longer waits for
  the next network change.** Sending while an earlier queued message was being
  retried enqueued the new message behind a drain that had already listed the
  outbox, and the kick meant to catch it was dropped because a drain was
  running — so the message sat unsent until reachability next changed, which on
  a stable connection could be a long time. A kick that arrives mid-drain is now
  held and runs another pass as soon as the current one finishes.
- Apple: **Long recipients in the reader header.** A recipient wider than the
  reading pane — easy to reach on iPad once the Addresses panel takes a third
  column — was placed at its full width and hard-cut mid-string by the pane
  edge, with no ellipsis and no wrap. The header's flow layout now proposes an
  oversized recipient the width of the line, so it truncates or wraps the way
  the sender line above it already did.
- Apple: **Search field clipped by the neighbouring column.** On iPad, opening
  the Addresses panel left the toolbar's search field wider than the space it
  had: its magnifier and the first letter of "Search all mail" were hidden
  behind the message list. The field now sizes itself to the toolbar area it
  actually has, and keeps its full width everywhere it fits.

## [1.2.1] - 2026-08-13

### Changed
- Apple: **Reader option menus on touch-and-hold.** The reading pane's
  dispose and mark-read controls now carry their option menus on iOS,
  iPadOS, and visionOS too: tap runs the default as before, and
  touch-and-hold (pinch-and-hold on visionOS) opens the same
  Archive/Delete × after-dispose and mark-read-and-go-to menus the macOS
  split buttons offer, checkmarked default included — the same idiom as
  holding Mail's own trash button. The buttons look and act unchanged on
  a plain tap, and the Settings pickers remain the discoverable route.

### Fixed
- Apple: **Compose Contacts buttons under limited Contacts access.** When
  Contacts is granted for a chosen subset of the address book and nothing in
  that subset has an email address, the buttons beside To / Cc / Bcc went inert
  and read "No contacts with email addresses to pick from" — a statement about
  the device that was false, on a phone full of contacts the app simply had not
  been shown, with no way forward from compose. They now stay live, say that
  only the shared contacts are visible, and open the privacy pane where the
  selection is widened. Coming back re-reads the selection, so the pickers arm
  themselves without a relaunch.
- **Search finds a word whatever capitalization it was written in.** The
  full-text index stored each word with its original casing while the search
  side also tried the query lowercased, so the two only ever met for words
  written all-lowercase or in Title case. A word in ALL CAPS (`OTP`, `AWS`, a
  shouty subject, a ticket prefix) was unreachable by any query casing, and a
  word with a capital inside it (`PayPal`) only by retyping it exactly — in
  subjects and bodies alike, and silently, as an empty result rather than an
  error. Terms are now folded to lowercase on the way into the index. Mail
  already indexed keeps the old terms until the index is rebuilt; the operator
  step is in `docs/operations.md`.
- Apple: **Readable mail domain in the Create Address sheet.** On iPhone the
  domain menu was squeezed down to a single character and an ellipsis by the
  username and subdomain fields beside it, hiding which of the configured mail
  domains a new address would use — and hiding it exactly when domains differ
  only in their ending. The domain is now sized before the two fields share
  what is left.
- **A reply sent from the web client marks the message it answers.** The
  answered state was recorded only by the native clients, so a reply written in
  the browser left the original reading as unanswered — in the web client's own
  message list and on every other device. Sending a reply or reply-all from the
  browser now records it where the mailbox keeps it, so the replied indicator
  agrees wherever the message is read.
- Apple: **A typed-but-unsubmitted search no longer looks like "no matches".**
  Search runs when you press Return, but until then the results area went
  blank — indistinguishable from a search that had run and found nothing, even
  though the matching message was there the whole time. A typed term now says
  "Press Return to search", and a search that really did come back empty says
  so and names the term.

## [1.2.0] - 2026-08-12

### Added
- Apple: **Replied indicator in the message list.** Messages you have
  replied to now show the familiar left-turn reply arrow alongside the
  flag and attachment icons. Sending a reply also records the answered
  state on the server, so the indicator appears immediately and follows
  the message to every device.
- **Application shell for the Linux client.** `cabalmail` now opens a GTK4 and
  libadwaita window: an `AdwApplication` under the `com.cabalmail.Cabalmail`
  application ID, a Blueprint-defined main window compiled to a GResource at
  build time, a quit action on Ctrl+Q, and the `theme` preference applied to
  libadwaita's style manager, so `system`, `light`, and `dark` are honoured from
  the first launch. Underneath it is the piece that would be painful to
  retrofit: one tokio runtime owned by the application and a `spawn_to_ui!`
  helper that runs a future on it, hands the result to a `glib` main-context
  task, and captures widgets weakly — the single spelling every later phase's
  requests use, tested end to end before there is a request to make. Ships the
  `.desktop` entry, AppStream metadata, and application icon that packaging
  installs. The build requires `blueprint-compiler`, and it says so by name
  rather than falling back to a second UI format. There is still nothing to
  sign in to; that is Phase 3. See
  [`docs/1.1.x/linux-client-plan.md`](docs/1.1.x/linux-client-plan.md).
- **Task runner for the Linux client.** `cargo xtask ci` runs what CI runs, in
  CI's order — `cargo fmt --check`, `clippy -D warnings`, kit tests, workspace
  checks, app tests — stopping at the first failure and repeating the command
  so it can be re-run by hand, and reaching for `xvfb-run` only when there is no
  session for the widget tests to use. The step list lives in one place, so the
  pre-push gate and the workflow that lands in Phase 2 cannot drift apart.
  `cargo xtask sync-vendored` materializes the composer's marked and turndown
  bundles from `react/admin/node_modules`, which stays the single source of
  their version pins across the React, Apple, and Linux clients; the bytes are
  gitignored, and a test fails if a file is added to the script without an
  ignore line. `package`, `smoke`, and `fixtures` are declared rather than
  omitted — asking for one names the work item that implements it — so the plan
  and the workflow can spell an operation before it exists. See
  [`docs/1.1.x/linux-client-plan.md`](docs/1.1.x/linux-client-plan.md).
- Apple: **Disposal options on the reader's dispose button.** On macOS the
  reading pane's dispose button is now a split button: the face runs the
  current default, and the chevron opens every Archive/Delete combination
  with where to go next — next message, next unread, previous unread, or
  first unread. Choosing an option makes it the new default, and a
  checkmark marks the option currently in effect. Every Apple
  client gains a matching "After disposing" setting (synced across
  devices) controlling which message the reading pane advances to after
  an archive or delete; previously it always advanced to the next unread.
- Apple: **Mark-read options on the reader's read/unread button.** On macOS
  the reading pane's mark-read button is now a split button like the dispose
  button next to it: the face still toggles read/unread, and on an unread
  message the chevron offers Mark Read and Stay Here / Move to Next Unread /
  Move to Previous Unread / Move to First Unread, with a checkmark on the
  option currently in effect. Choosing an option makes it the new default
  for the face; on an already-read message the options are disabled and the
  button simply marks unread. Every Apple client gains a matching "After
  marking read" setting (synced across devices); the default, Stay Here,
  matches the previous behavior.

### Fixed
- Apple: **Message-list divider in a narrow macOS window.** Below about 920pt
  the list column's cap had collapsed onto its floor, so the divider had no
  travel and the drag silently widened the folder sidebar instead — taking the
  width out of the reading pane the drag was meant to widen. The column now
  keeps a resize range at every window width, bought by letting the list be
  squeezed rather than by letting it grow into the reader.
- **A send retry is no longer refused past the dedupe window.** `/send` claims
  a Message-Id for ten minutes so a retry a client makes after a lost response
  cannot deliver twice, but the claim was released only by DynamoDB's TTL
  reaper, which runs best-effort and can be hours late. A repeat of the same
  Message-Id - the Apple outbox re-submits its stored one on every drain - was
  therefore refused for as long as the row happened to survive, silently,
  behind a `200 "submitted"`. The claim now expires on schedule.
- Apple: **A queued message is no longer discarded when the server refuses to
  send it twice.** `/send` claims a Message-Id across the SMTP handoff, and the
  outbox re-submits its stored id on every drain. Any duplicate used to get the
  same `200 "submitted"` a real delivery gets, so the outbox deleted the queued
  message and logged it as sent - even when the claim was left behind by a
  submission that died before delivering anything, in which case the message
  was simply gone, with no error and no copy in Sent. `/send` now answers only
  a claim it can show delivered that way; one it cannot is a `409`, and the
  outbox holds the message until the claim clears instead of spending a retry
  on it.
- **String-shaped threading headers no longer swallow later sends.** A
  `/send` or `/save_draft` payload carrying `other_headers.message_id` (or
  `in_reply_to`/`references`) as a bare string instead of a one-element list
  composed a Message-Id of the string's first character; `/send` then claimed
  that same character as its dedupe key for every such request, so each one
  after the first was silently discarded behind a `200 "submitted"`. The three
  threading fields now earn the same named 400 a bare-string `to_list` does.
- Apple: **Mac Spotlight results open Cabalmail.** Clicking a Cabalmail
  message in macOS Spotlight opened Apple Mail — the system's default
  handler for the result's email content type — because the macOS app
  didn't declare Core Spotlight continuation. The click now routes back
  to Cabalmail and opens the message. iOS was unaffected.
- Apple: **Spotlight results now appear on iOS and open Cabalmail on
  macOS.** Indexed messages were invisible in iOS Spotlight (iOS 17+
  requires a display name the entries didn't set), and on macOS clicking
  a result still opened Apple Mail — the system routes results typed
  `public.email-message` to the default mail handler no matter what the
  donating app declares, so entries are now donated under a neutral text
  type and macOS delivery goes through the AppKit continuation callback
  (SwiftUI's handler never fires there). The index rebuilds itself once
  on first launch after updating.

## [1.1.0] - 2026-08-10

### Added
- Apple: **Add calendar invites to Calendar.** Tapping an `.ics` attachment on
  iOS / visionOS now opens an event sheet showing the invite's details
  (time, location, organizer, recurrence) with an Add to Calendar button that
  launches the system event editor prefilled — previously the attachment
  preview was a dead end, since iOS gives third-party apps no share-sheet or
  Files route into Calendar. Multi-event files list every event; invites the
  parser can't read still fall back to the QuickLook preview. On macOS,
  opening an `.ics` attachment already triggers Calendar's own import prompt.
- **Cargo workspace for the native Linux client.** `linux/` holds a three-crate
  workspace — `cabalmail-kit` (the GUI-free core), `cabalmail-gtk` (the
  application, which builds the `cabalmail` binary), and `xtask` (build and
  packaging automation) — with the Rust toolchain pinned to an exact 1.97.1,
  edition 2024, a committed `Cargo.lock` for offline distro packaging, and
  shared rustfmt and clippy configuration. No user-facing functionality yet;
  this is the scaffolding the rest of the client is built through. See
  [`docs/1.1.x/linux-client-plan.md`](docs/1.1.x/linux-client-plan.md).
- **Layered configuration for the Linux client.** Settings live in a
  hand-editable `$XDG_CONFIG_HOME/cabalmail/config.toml`, resolved through a
  precedence stack — command-line flag, `CABALMAIL_*` environment variable,
  user file, `$XDG_CONFIG_DIRS` entries in order, server-synced preferences,
  built-in default — with every key recording which of those it came from.
  Three sections say how far a value travels: `[preferences]` to every device,
  `[preferences.linux]` to the user's other Linux machines, `[local]` nowhere;
  a key written in the wrong one is an error naming the section it belongs in,
  as is an unknown key or an unacceptable value, each reported with the file,
  line, and column. Client writes are atomic and preserve comments, key order,
  and alignment, so the file can be shared with an open editor. `cabalmail
  --print-config`, `cabalmail config set`, and `cabalmail config reset` drive
  it from a terminal; `config.example.toml` and the `cabalmail.5` key list are
  generated from the same table the parser reads, and a test asserts the synced
  key set matches the `set_preferences` Lambda's so a divergence fails CI
  rather than 400ing on a push. The propagation machinery that watches the file
  and pushes to the server lands with the Settings window in Phase 6. See
  [`docs/1.1.x/linux-client-plan.md`](docs/1.1.x/linux-client-plan.md).
- **Core library skeleton for the Linux client.** `cabalmail-kit` gains its
  module layout — config, auth, secret storage, API client, models, MIME,
  caches, compose, outbox, policy, and preferences — together with the
  `CabalmailError` taxonomy every one of them returns. Errors classify
  themselves as transient or permanent, which is what lets the outbox queue a
  send that lost the network while surfacing one the server refused, and each
  case renders a plain sentence rather than a debug form. Still no user-facing
  functionality; the crate has no GTK, libadwaita, or WebKit dependency, so its
  tests run with no display server. See
  [`docs/1.1.x/linux-client-plan.md`](docs/1.1.x/linux-client-plan.md).
- Apple: **Spotlight search for messages.** Messages in subscribed folders
  are indexed on-device with Core Spotlight: search by subject, sender, or
  recipient from system search, plus full text once a message has been
  read, and tap a result to open the message in Cabalmail. The index stays
  on the device and tracks the mailbox — moves, deletes, unsubscribes, and
  sign-out all remove the matching entries.

### Fixed
- Apple: **Contacts buttons in compose no longer sit there looking live.** The
  picker button beside To / Cc / Bcc rendered at full accent strength even when
  it was inert, and it went inert whenever the contact list came back empty —
  including when that was because Contacts access had never been granted, with
  no way to grant it from compose. It now asks for access when access has never
  been decided, opens the system privacy pane when access was refused, and dims
  only in the one case where there is genuinely nothing to pick.
- Apple: **Reading pane could be squeezed out of the macOS window.** The
  message-list column declared no width of its own, so the split gave it what it
  asked for and charged its neighbours: the list froze at its launch width and
  the reading pane absorbed every resize alone, down to 60pt in a small window.
  A reader that narrow shows nothing, so selecting a message looked like it did
  nothing. The list now opens bounded and gives ground as the window shrinks, so
  the reader keeps a readable share at every window size.
- Apple: **Clicking a message row selects it again on macOS 27.** The row's
  click target is now a button rather than a bare tap gesture, which macOS 27
  never delivered the click to — the reading pane stayed on "No message
  selected", no row highlighted, and the Message menu acted on nothing. The row
  also answers `AXPress` now, so VoiceOver and automation can activate it.
- Apple: **macOS folder sidebar opens wide enough to read its folder names.**
  The sidebar took SwiftUI's default column width, which left `INBOX` and
  `Archive` rendering as `I…` and `Arc…` on every launch once the disclosure
  indent, unread badge and row menu had taken their share. It now opens at a
  width sized for a folder name, still resizes by the native divider, and
  remembers the width the user drags it to.
- Apple: **The macOS and iPadOS Message menu dims commands that have nothing
  to act on.** Reply, Reply All, Forward, Mark as Read/Unread, Flag/Unflag and
  Move to Folder… stayed enabled with no message selected and did nothing when
  chosen; each is now enabled only when it has a message to act on.
- Apple: **Filter-pill counts on visionOS.** The All / Unread / Flagged counts
  above the message list were drawn in a secondary foreground fill, which over
  passthrough glass composites to no visible contrast — the row read as three
  bare labels with the numbers missing. They now draw at the same strength as
  their labels on visionOS; iPhone, iPad and the Mac are unchanged.

### Security
- **Every remote-content vector in the web reader is now withheld until you
  load images.** Blocking previously covered only `<img src>`, so a message
  could still reach a tracking host through a CSS `background-image`, an
  `@import`, a `srcset`, or a `<video poster>` — and a message whose only
  remote references were in CSS showed no "remote images are blocked" banner
  at all, leaving no way to opt in. The reader document now carries a
  content-security policy that denies remote subresources outright, and the
  banner appears for all of those vectors.
- Threat protection's responses are now pinned instead of inheriting
  Cognito's defaults: account-takeover risk answers with a TOTP challenge for
  enrolled users (never a hard block, so the password-only service accounts
  that carry the mail path cannot be cut off by a risk misfire), low-level
  noise is ignored, and sign-ins with a breach-corpus password are blocked
  outright. The configuration is inert in audit mode; it defines exactly what
  enforced mode does when `TF_VAR_THREAT_PROTECTION_ENFORCED` is flipped.

## [1.0.0] - 2026-08-08

The [compatibility contract](docs/compatibility.md) is now in effect.

### Added
- **Reference docs for shipped features.** New top-level docs for BIMI
  (`docs/bimi.md`), inbound sender authentication (`docs/inbound-auth.md`),
  durable relay queues (`docs/mail-queues.md`), and IMAP deploy behavior
  (`docs/imap-deploys.md`), linked from operations.md; scan-gate section in
  terraform.md; `/send` idempotency semantics in
  draft-sync-and-threading.md; `TF_VAR_SINKHOLE` and the MFA-enforcement
  variables in github.md. The user manual is rewritten around the native
  clients (sign-in and MFA, suspend vs revoke, mail features, Siri, Watch,
  Contacts) and now documents the in-app admin dashboard.
- **Terraform configuration validation check.**
  `.github/scripts/terraform-validate.sh` runs `terraform init -backend=false`
  and `terraform validate` over a stack, catching the cross-file configuration
  errors the scanners cannot see because they never initialise Terraform — a
  module argument with no matching variable, a reference to an output the
  module does not declare, a wrong type. The pull-request lint workflow runs it
  over both stacks whenever a Terraform path changes. It needs no credentials
  and no backend.

### Changed
- **Clicking an address copies it.** The web app's addresses sidebar no
  longer filters the message list to the clicked address; clicking a row
  now copies the address to the clipboard. The separate per-row copy
  button is gone — the whole row is the copy affordance.
- Apple: **Tapping an address copies it.** The address sidebar no longer
  filters the message list to the tapped address — the "Filtered to …"
  chip is gone, and tapping (or clicking) an address row now copies the
  address to the clipboard, same as the row's Copy Address context-menu
  action.
- **In-container health checks for the imap and smtp-out tiers.** With
  their public NLB listeners gone, these tiers are no longer probed by
  the load balancer; each task definition now checks its own service
  ports (143; 465 and 587) directly. The probe gates deployments (the
  circuit breaker rolls back a task that never becomes healthy) and
  replaces a hung-but-running task in steady state. Inbound relay (25)
  still uses the NLB's own health checks.
- Apple: **iPad reader actions adapt to the pane width.** The pane-scoped
  action bar under the iPad reader now sizes its item set to the pane's
  measured width instead of the iPhone-derived five-item budget: when the
  (user-resizable) reading pane is wide enough, the remote-content and
  reader-view toggles return to the bar and leave the ••• menu; narrowing
  the pane demotes them back to the menu.

### Removed
- **Public IMAP access.** The NLB's IMAPS listener (993) is gone; mailbox
  access is now exclusively through the Cabalmail clients via the Lambda
  API, which reaches the imap tier privately. The `_imaps._tcp` SRV
  record now advertises "not offered" (RFC 6186) like `_imap._tcp`
  already did, and the imap tier's security group no longer admits
  public traffic - 143 is VPC-only (health checks and the Lambda API),
  993 is closed entirely. Outbound submission (465/587) is unaffected.
- **Public SMTP submission.** The NLB's submission listeners (465 and
  587) are gone; sending is now exclusively through the Cabalmail
  clients via the Lambda API, which reaches the smtp-out tier privately.
  The `_submission._tcp` SRV record now advertises "not offered"
  (RFC 6186), and the smtp-out tier's security group no longer admits
  public traffic - 465/587 are VPC-only (health checks and the send
  Lambda). Inbound relay (25) is unaffected - MX delivery requires it.

### Fixed
- Apple: **Status banners no longer cover the iPhone navigation bar title.**
  The offline notice, the toasts and the launch resume offer floated over the
  compact-width navigation bar's centre slot, hiding the name of the folder you
  had just landed in for as long as the banner was up. They now hang just below
  the bar, as they already did on iPad.
- **Plan-document errata sweep.** Audited every versioned plan directory
  (`docs/0.4.x` through `docs/2.0.x`) against the code and git history and
  recorded 64 dated erratum blocks where a plan's claims were falsified by
  what actually shipped — notably the #371 API-backed-transport reversal
  across the 0.6.x/0.11.x Apple plans, the never-built fail2ban replacement,
  the inverted DNSSEC rollout sequence, and the stale Amplify/SNS/1.0.x
  premises in the 1.1.x–2.0.x plans.

Continued in [CHANGELOG-0.md](CHANGELOG-0.md).
