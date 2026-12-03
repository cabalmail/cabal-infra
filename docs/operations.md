# Backups

Mail is stored in AWS Elastic File System, and address data is stored in DynamoDB. AWS EFS is designed to achieve [99.999999999% (eleven nines) durability](https://aws.amazon.com/efs/faq/#Data_protection_.26_availability). AWS does not publish a durability rating for DynamoDB, but they [do say](https://docs.aws.amazon.com/amazondynamodb/latest/developerguide/Introduction.html#ddb_highavailability) that they replicate DynamoDB tables across multiple availability zones for "high durability". But however much you may trust AWS's assurances, they cannot protect you from users deliberately deleting mail and then changing their mind.

If you want Cabalmail to establish backups for you, set the `backup` input variable to `true`. Nightly recovery points of the addresses table and the EFS mailstore land in a lock-protected vault, are copied to a second locked vault in `dr_region`, and are retained for a year. Cross-region copy of the DynamoDB recovery points requires a one-time account opt-in to advanced DynamoDB backup features. See [Disaster recovery](./disaster-recovery.md) for the opt-in, the verification commands, and the restore runbooks. If you would prefer to roll your own backups, AWS publishes instructions for backing up [EFS](https://docs.aws.amazon.com/efs/latest/ug/efs-backup-solutions.html) and [DynamoDB](https://docs.aws.amazon.com/amazondynamodb/latest/developerguide/Backup.Tutorial.html).

Cabalmail sets `prevent_destroy` and a governance-mode vault lock on the backup vaults, so enabling Cabalmail backups deliberately prevents a one-shot clean up by `terraform destroy`; the teardown procedure is in the disaster-recovery doc.

# Everyday Use

See the [User Manual](./user_manual.md) for instructions on using the included application for creating and revoking email addresses, and for managing user access.

You _could_ use a Cabalmail system along with client-side spam filters, but I recommend against it. Client-side spam filters process mail only after your servers have received and processed it. This hides the spam from you at the cost of gradually (or not-so-gradually) increasing the load on your infrastructure. By making your spam visible, you can easily intercede to reduce load on your infrastructure and keep humming along with small machines. Also, you eliminate false positives; never again will important mail be misidentified as junk.

You also _could_ create a single address on a Cabalmail system and just give that out to everyone like a normal address. But if you do, get ready to take a fresh look at those client-side spam filters.

# Authentication

Users sign in against one Cognito user pool per environment. The webmail and the native clients call Cognito's JSON API directly with the same requests, and the browser extension uses the Hosted UI. Sign-up takes an invitation code (when configured), and a new account can create no addresses until an admin grants it mail domains. Admins can be required to use TOTP, and so can everyone else; the MFA gate's dedicated enrollment client lets a locked-out user set an authenticator up. See [Authentication](./auth.md) for the pool's app clients and triggers, the requests each flow sends, where each client keeps its session, and which client implements what.

# Monitoring

Setting `TF_VAR_MONITORING` to `true` in a GitHub environment adds [monitoring](./monitoring.md) infrastructure. Setting up monitoring is not turn-key. There are many manual steps involved in establishing alert thresholds, communication, configuration, etc. Once established, there are some run books in [the operations/runbooks directory](./operations/runbooks) that you can use as the basis for incident response. These are provided as templates. You should modify them as appropriate for your use cases and requirements.

# DNSSEC

DNSSEC signing for the control-domain and mail-apex zones is opt-in per environment (`TF_VAR_DNSSEC_ENABLED`). Enabling, disabling, and KSK rotation all involve registrar DS-record steps whose ordering matters - a DS record published against an unsigned zone is an outage. See [DNSSEC](./dnssec.md) for the runbooks before touching any of it.

# CAA records

CAA records lock certificate issuance for your domains to only the CAs Cabalmail uses: ACM plus Let's Encrypt on the control domain, ACM only on the mail domains. They are published from Terraform (`terraform/infra/modules/caa`) and signed automatically where DNSSEC is on. See [CAA records](./caa.md) for what is authorized, the `iodef` violation-report contact, and how to authorize an additional CA (for example a DigiCert or Entrust mark certificate for BIMI).

# NLB access logs

The mail NLB writes TLS-connection access logs (the IMAPS listener; SMTP listeners are TCP passthrough and produce none) to a dedicated, versioned, 180-day-lifecycled S3 bucket. See [NLB access logs](./nlb-access-logs.md) for what the logs do and do not cover and for the Athena setup to query them.

# NAT and private-subnet egress

Every private-subnet container reaches the internet and all AWS service APIs through the VPC's NAT, and the VPC has no VPC endpoints, so NAT health is load-bearing: if egress breaks, outbound mail stalls, the `/send` Lambda hangs, and the mail tiers stop shipping logs to CloudWatch even though the containers keep running. See [NAT and private-subnet egress](./nat.md) for the two NAT modes (EC2 instances or NAT Gateways), the gateway-based instance-mode bootstrap, and how to diagnose an egress outage.

# Quiescing a non-prod environment

The `quiesce` GitHub workflow scales a development or stage environment's running compute (ECS services, the ECS-instance ASG, NAT instances) to zero so it stops accruing hourly charges. Data is preserved. The workflow refuses to run against prod. See [Quiesce: scale a non-prod environment to zero](./quiesce.md) for the full list of what gets scaled, what is preserved, and how to make the quiesce durable across other Terraform runs.

# Terraform state encryption

By default the Terraform state bucket uses SSE-S3, so any principal with `s3:GetObject` reads state back decrypted. You can upgrade an environment to SSE-KMS under a per-environment customer-managed key, so that reading state also requires `kms:Decrypt`. It is opt-in per environment via the `STATE_KMS_KEY_ID` GitHub variable. See [Encrypting Terraform state with SSE-KMS](./terraform-state-encryption.md) for the key-creation, greenfield, and migration runbooks.

# Draft sync and threading headers

Envelope payloads from `/list_envelopes` and `/search_envelopes` carry the RFC 5322 threading identity (`message_id` / `in_reply_to` / `references`), and the `/save_draft` Lambda gives drafts a server-side lifecycle (save returns UIDPLUS coordinates, save can atomically replace a prior copy, discard removes one — all Drafts-scoped and UIDVALIDITY-guarded). The Apple clients sync compose drafts across devices through that path. See [Draft sync and threading headers](./draft-sync-and-threading.md) for the wire contract, the safety posture, and the client sync loop.

# RSS reader

The feed fetcher, its politeness policy, the data layer, and the `rss_*` API are documented in [RSS reader](./rss.md), with operator notes for seeding, forcing, and unsticking a feed.

# Push notifications

The Apple clients get new-mail notifications through APNs without Apple's infrastructure ever seeing message content: procmail enqueues a content-free wake signal per delivery, the `push_dispatch` Lambda fans it out to the user's registered devices, and each device enriches the alert locally via `/push_envelope` before display. Push is inert until an APNs auth key is provisioned per environment. See [Push notifications](./push-notifications.md) for the architecture, the key provisioning and rotation runbooks, and the operational notes (DLQ, metrics, token hygiene).

# BIMI

Clients display senders' BIMI logos (fetched and sanitized server-side by the `fetch_bimi` Lambda), and every minted address publishes a `default._bimi` record pointing at your logo so receivers can display it for your outbound mail. See [BIMI](./bimi.md) for the fetch pipeline's safety posture, how to swap in your own logo, and the VMC caveat.

# Inbound sender authentication

The smtp-in tier runs OpenDKIM and OpenDMARC milters that verify SPF, DKIM, and DMARC on every inbound message and stamp the verdicts into an `Authentication-Results` header under the control domain's authserv-id. The clients display the verdicts; nothing is rejected because of them. See [Inbound sender authentication](./inbound-auth.md) for the milter chain and the header trust rule.

At delivery the imap tier also records the TLS session the sending server used on its hop into smtp-in, as an `X-Cabal-Inbound-TLS` header that the envelope API turns into a warning badge for plaintext and pre-TLS-1.3 arrivals. See [Inbound transport encryption](./inbound-tls.md) for what the badge does and doesn't measure.

# Browser extension

The address-suggesting browser extension (Chrome + Safari) lets users mint a fresh Cabalmail address directly inside a sign-up form. Its backend is the eager-create model: addresses are created `pending` at commit time so DNS and the mail tiers converge before any verification mail arrives, then confirmed on form submit, on first mail arrival, or revoked by an hourly TTL reaper. See [Browser extension](./browser-extension.md) for the whole build, distribution, and operations story: building and loading the bundles, wiring the OAuth redirect URIs, verifying the pending-address lifecycle in a live environment, publishing to the Chrome Web Store and the App Store, and maintaining the form-detection corpus.

# Mail rules

Users can author ordered mail-handling rules (file, flag, mark read, forward, auto-reply, delete) in the native clients' Settings; the imap tier compiles them into per-user procmail and applies them to every arriving message ahead of default delivery. User input never becomes procmail syntax directly — a hardened compiler validates, escapes, and sandboxes everything, and a golden-file self-test gates the image build and container start. See [Mail rules](./mail-rules.md) for the user-facing behavior, the limits, the "why didn't my rule fire" checklist, and where the compiled rules, logs, metrics, and alarms live.

# Agent access

An AI agent can read one mailbox through a read-only MCP server at `POST /mcp`, using a bearer token the mailbox owner mints and can revoke at any time, or, from claude.ai, by signing in with the owner's Cabalmail login over OAuth. Phase A grants cover INBOX only and offer three tools (list folders, list or filter messages, read a message); nothing an agent can call sends mail or changes the mailbox, and reading does not mark mail read. See [Agent access](./agent-access.md) for minting tokens, connecting Claude Code or claude.ai, the security model and the audit log.

# Synced settings

A user's settings (reading and composing behaviour, the flag list, each list's remembered filter) follow the account between devices through one row per user, behind `/get_preferences` and `/set_preferences`. The server merges each write per key and counts a version on the row; a write may say which version it was built on, and is refused with the current row when the row has moved on. [Synced settings](./settings-sync.md) is the contract for a client of the two endpoints.

# Durable relay queues

Both SMTP tiers keep sendmail's deferred-mail queue on shared EFS, so a task replacement cannot destroy queued mail — a sibling or successor task drains whatever was left behind. The roughly-15-minute sendmail restart cadence in the tier logs is the intentional reconfiguration fallback, not a crash loop. See [Durable relay queues](./mail-queues.md).

# IMAP deploys

Every IMAP image roll has a deliberate zero-task window (the service is capped at one task). Deploys pre-flight the new image before touching the serving task, raise a planned-maintenance flag that turns Lambda errors into a friendly 503 for the ~1–2 minutes of the roll, and fail back with the old task still serving if the new image is bad. Sends are unaffected. See [IMAP deploys](./imap-deploys.md) for what operators and users see and how to distinguish the window from a real outage.

# Post-deploy mail probe

After `app.yml` rolls a core mail tier or deploys the API Lambdas, its `mail-probe` job signs in as a dedicated `ci-probe` user, sends it one message through `/send` and one straight at the public MX, and fails the run unless both land in its INBOX carrying the headers smtp-out and smtp-in are expected to add. The rollout wait only proves the new container is healthy; the probe proves the mail path behind it. It is a detector, not a gate. See [Post-deploy mail probe](./mail-probe.md) for what each leg proves, how to read a failure, and how to run it by hand.

# IMAP full-text search index

The `imap` container ships [dovecot-fts-flatcurve](https://github.com/slusarz/dovecot-fts-flatcurve) (pinned upstream tag and commit baked into `docker/imap/Dockerfile`, licence preserved at `/usr/share/doc/fts-flatcurve/` inside the image). The plugin gives `/search_envelopes` an inverted index instead of a sequential body scan; configuration lives in `docker/imap/configs/dovecot/90-fts.conf`.

## What the plugin indexes (and what it does not)

Header and body text only, per `fts_autoindex = yes`. The autoindex exclude list skips Trash — the only folder `/search_envelopes` excludes by default — so we don't waste EFS throughput indexing mail we never search. Spam and Junk are searchable (users do need to find misclassified mail), so they're indexed too. Attachments are not decoded — searching for a phrase that lives only inside a PDF or Office document will not find it. That is the design.

Each user's index sits next to their `Maildir` on EFS (under per-mailbox `.fts/` directories). Steady-state index size is roughly 10-20% of mail volume.

## One-shot reindex when the plugin first lights up

When the FTS plugin first ships to an environment, no mailbox has an index yet. New mail will autoindex as it arrives, but historical mail stays invisible to FTS searches until you backfill. `fts_enforced = yes` is set, so a SEARCH that needs unindexed mail returns an error rather than silently falling back to a sequential scan — the rescan is a required deploy step, not a "do it later" nicety.

From inside an `imap` task (`aws ecs execute-command` into the running container), reindex every existing user:

```bash
for u in $(cut -d: -f1 /etc/passwd | awk '$1 ~ /^[a-z0-9]/ && $1 != "admin"'); do
  doveadm fts rescan -u "$u"
done
```

For one user:

```bash
doveadm fts rescan -u "$USERNAME"
```

`doveadm fts rescan` queues the rebuild; the actual indexing runs on the next mailbox access (or immediately if `doveadm index -u $USER '*'` is run afterwards). On a multi-gigabyte mailbox the indexer burns CPU and EFS throughput for several minutes per user. Run during off hours.

## Rebuilding after a tokenizer or filter change

`doveadm fts rescan` only indexes messages the index has never seen: it compares the mailbox against the index and reindexes what is *missing*. A change to `fts_tokenizers` or `fts_filters` in [`90-fts.conf`](../docker/imap/configs/dovecot/90-fts.conf) changes the terms a message would be stored under, but every message is still present in the index, so a rescan is a no-op and old mail stays searchable only under the old terms. New mail arriving after the roll picks up the new terms, which is what makes this easy to miss — recent mail behaves, older mail does not.

To rebuild for real, delete each mailbox's index and then run the backfill above. From inside an `imap` task, per user:

```bash
find "/home/$USERNAME/Maildir" -type d -name '.fts' -exec rm -rf {} +
doveadm fts rescan -u "$USERNAME"
doveadm index -u "$USERNAME" '*'
```

The index directories hold flatcurve's Xapian databases (`index.*` / `current.*`) and are derived data — deleting them loses no mail, only search coverage until the reindex finishes. Budget the same CPU and EFS throughput as a first-light backfill, and see the throughput note below.

## EFS throughput during a rescan

Reindexing is small-file-heavy. If a backfill saturates the filesystem, raise `provisioned_throughput_in_mibps` in [`terraform/infra/modules/efs/main.tf`](../terraform/infra/modules/efs/main.tf) for the duration of the rescan and roll it back once the per-user `.fts/` directories stop growing. The plan's expectation is that the steady-state footprint sits well inside whatever throughput the mail tier already needs, so this is a rollout-window concern only.

## Backup interaction

The `.fts/` directories are derived data. If AWS Backup includes them, restores carry the index with them and search works immediately after restore. If a restore arrives with missing or corrupt `.fts/` content, re-run the rescan above to rebuild from the underlying `Maildir` — no mail is lost either way. There is no special handling required in Terraform; the EFS backup plan already covers the entire filesystem.

## Search-content logging policy

Per the privacy goal in `docs/0.9.x/imap-search-plan.md`, the system does not log query terms, result UIDs, or result counts. Dovecot's `mail_debug = no` and `auth_debug = no` defaults keep SEARCH arguments out of syslog, and `docker/imap/configs/dovecot/10-logging.conf` does not flip either on. If you ever enable `mail_debug` for incident investigation, disable it again as soon as the investigation is done — leaving it on would route SEARCH arguments through the container's stderr into CloudWatch Logs, which is exactly what the privacy stance disallows. The same applies to `fts_flatcurve_debug` and any `log_debug` toggles: do not bake them into the image.

# IMAP connection pooling in the API Lambdas

Each API Lambda opens a fresh authenticated master-user IMAP session per request — `LOGIN`, `SELECT`, work, `LOGOUT` — and tears it down at the end. When a client opens a large folder and fans out a page of envelope fetches, that per-request login churn becomes the dominant cost and thrashes Dovecot's session pool. Setting `TF_VAR_IMAP_POOL_ENABLED` to `true` in a GitHub environment turns on connection pooling: an authenticated session is reused across warm invocations of the same Lambda execution environment, keyed by `(host, user)`, instead of being re-established each request. See the [large-mailbox hardening plan](./0.10.x/large-mailbox-hardening-plan.md) (Layer 1.5) for where this fits in the broader large-folder work.

## Default and how to enable

The flag is off by default. It is opt-in per environment via the `TF_VAR_IMAP_POOL_ENABLED` GitHub variable — the same mechanism as `TF_VAR_MONITORING` and the other optional toggles in [the GitHub variables reference](./github.md). Set it to `true` on the target GitHub Environment and run the `infra` workflow; Terraform reads it as the `imap_pool_enabled` input and sets `IMAP_POOL_ENABLED=true` on the API Lambdas. With the variable unset or `false`, Terraform sets `IMAP_POOL_ENABLED=false` and the request path is the original connect/login/logout, with no pooling code reached.

Pooling touches the connection layer, which makes it the highest-risk change in the large-mailbox plan, so enable it in `stage` and exercise it under real folder-open load before promoting the variable to `prod`.

## What "on" actually does

- **Reuse keyed by `(host, user)`.** One execution environment serves one invocation at a time, so the module-scope pool needs no locking. Handlers still call `client.logout()` exactly as before; under the flag that call checks the connection back into the pool instead of tearing it down. An exception before `logout()` leaves the connection orphaned for garbage collection rather than returning a half-broken session to the pool.
- **Idle expiry.** A pooled entry that goes unused for `IMAP_POOL_IDLE_SECONDS` (default 120) is closed and discarded — a held socket can be silently dead after a Lambda freeze/thaw or a NAT idle eviction, so the pool does not trust a long-idle connection.
- **Liveness probe on checkout.** A reused connection must be re-`SELECT`ed anyway (the previous borrower may have left it on a different folder), and that mandatory re-`SELECT` doubles as a liveness probe: on failure the pool discards the entry and reconnects once.
- **Bounded fail-fast.** Pooled sockets carry a read timeout (27s, just inside the 29s API Gateway integration ceiling) so a dead connection raises promptly instead of wedging the Lambda to the timeout. The off path keeps the original no-timeout client.
- **Maintenance gate still applies.** `helper.get_imap_client` runs the planned-IMAP-roll maintenance gate before any connection attempt, pooled or not, so a deploy that is restarting the IMAP tier short-circuits before dialing.

## Tuning and rollback

Only the on/off flag is wired through Terraform. The pool size (`IMAP_POOL_MAX_SIZE`, default 8) and the idle window (`IMAP_POOL_IDLE_SECONDS`, default 120) read directly from the Lambda environment with safe defaults and are not surfaced as Terraform inputs; the defaults are the intended operating point.

To roll back, set `TF_VAR_IMAP_POOL_ENABLED` back to `false` (or remove the variable) and re-run `infra`. The next deploy returns every API Lambda to the per-request login path; there is no state to drain, because pooled connections live only inside warm Lambda execution environments and are reaped on their own.

# Test fixtures and pre-promotion verification

Setting `TF_VAR_SINKHOLE` to `true` in a non-prod GitHub environment deploys the [SMTP sinkhole test fixture](./0.9.x/sinkhole-test-harness-plan.md), a tiny configurable SMTP listener fronted by Cloud Map. It exists so test sequences that need a deterministic 4xx response on demand (queue persistence, DSN handling, large-message timeouts, STARTTLS fallback) are reproducible. The flag is refused in prod by the Terraform variable's validation block.

The first runbook that uses it is the [queue-persistence test runbook](./testing/queue-persistence.md): verifies that a message deferred by an in-flight retry survives an ECS task replacement.
