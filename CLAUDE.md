# CLAUDE.md

This file provides guidance to Claude Code (claude.ai/code) when working with code in this repository.

## Project Overview

Cabalmail is a self-hosted email system running on AWS. This repository contains all infrastructure, server configuration, and the admin web app. The system provides three mail tiers — IMAP (mailbox access), SMTP-IN (inbound relay), and SMTP-OUT (outbound submission with DKIM signing) — backed by Cognito authentication, DynamoDB address storage, and EFS-based mailstores.

The mail tiers run as Docker containers on ECS (EC2 launch type). See `docs/0.4.0/containerization-plan.md` for the migration plan from the previous Chef/EC2 architecture.

## Development Process

These rules are evolving — they reflect the current solo-developer workflow and will change as patterns settle. Update them rather than working around them.

### Branches and environments

Three named branches map 1:1 to GitHub Environments and AWS accounts:

| Branch        | Environment | Notes                                                                     |
| ------------- | ----------- | ------------------------------------------------------------------------- |
| `main`        | prod        | Protected. Receives only `stage` promotion PRs.                           |
| `stage`       | stage       | Protected. Changes land by PR; the release commit is the one direct push. |
| `development` | development | Direct push allowed. Quiesced by default.                                 |

Pushes from any other branch (feature branches, tags) do not auto-deploy. CI/CD workflows only fire on the three named branches.

Work for `stage` goes on a feature branch and reaches it through a PR. GitHub rejects a direct push to `stage` from a Claude Code session (`GH006`, "Changes must be made through a pull request"), so don't plan on one: branch first, push the branch, open the PR into `stage`. The one commit that does go straight onto `stage` is the release commit `make promote` pushes from the maintainer's checkout (see "Promotion to prod").

The `development` environment is a warm spare. It runs only when:

- A change is too risky for stage (destructive infra changes, security-sensitive surface), or
- Infra changes need to be applied to be validated.

Otherwise leave it quiesced. All work goes `stage` -> `main` with one deliberate promotion step. See [docs/quiesce.md](docs/quiesce.md).

### Draft pull requests

A draft pull request must not be merged yet, whatever the reason: the work is unfinished, its checks have not passed, or it is finished and waiting on something else (a release that has to be promoted first, a soak, another PR). Draft status is what the maintainer reads when deciding whether to merge, so it carries that one meaning and no weaker one.

- A PR that a session opened, that is not a draft and whose checks pass is ready to merge. Mark a PR ready (`gh pr ready`) only when that is true. Until then open it with `gh pr create --draft`, or do not open it yet.
- A PR may be opened as a draft early so that its checks run, and may stay a draft after they pass.
- When a draft waits for a reason other than unfinished work, say so in the first line of its description: why it waits and what lifts it, for example "Draft until the release that carries the account directory is promoted". Without that line a held draft looks like an abandoned one.
- Mark a held PR ready only after checking on GitHub that what it waited for has happened.
- If a problem turns up after a PR was marked ready, convert it back to a draft (`gh pr ready --undo`) and say why in a comment.

This covers the PRs sessions open. Dependabot's PRs and other contributors' PRs are never drafts, so their state says nothing about readiness.

### Promotion to prod

The only route to `main` is promoting `stage`. The promotion is a formal release step: from a clean `stage` tree, `make promote VERSION=...` collates the pending changelog fragments, commits and pushes `stage`, and opens the `stage` -> `main` PR; merging that PR is a deliberate manual act, and `release.yml` tags and publishes the GitHub release on merge. Never label the release PR (`no-changelog` or anything else): the changelog gates skip it by its branch names, and a label added while they run cancels the in-flight run and leaves a cancelled check on the commit, which the release dashboard counts as failing. See [docs/releasing.md](docs/releasing.md).

Never open a PR to `main` from any other branch. An earlier "direct-to-prod scaffolding" carve-out allowed purely additive feature-branch -> `main` PRs to skip stage; it was retired 2026-08-15 — the automated release flow made promotion cheap enough that skipping stage no longer pays for the risk. Shipped-era planning docs that relied on it carry errata.

### Deprecations

A stable surface ([docs/compatibility.md](docs/compatibility.md)) is removed only after a deprecation period, so deprecating something and removing it are two changes in two releases. `docs/compatibility.md` keeps a **Current deprecations** table, and it has to stay true in both directions.

The PR that deprecates something:

- adds a row to that table: what is deprecated, since when, the release it stops working in, and what to do instead;
- carries a `deprecated` changelog fragment, which names something that still works and *will* be removed; and
- writes the plan for the removal under the docs directory of the major version that removes it (for example `docs/2.x/`), and links it from the row.

The PR that removes it, no earlier than the next major release, takes the row out of the table and carries a `removed` fragment. A deprecation with no row is unannounced; a row left behind after the removal promises something that is already gone.

### No PII in public artifacts

This repository is public. Never put PII — real names, production email addresses, phone numbers, or anything else identifying a real person — in code comments, commit messages, issue titles/descriptions, PR titles/descriptions/comments, changelog fragments, docs, test fixtures, or anywhere else that is or might be publicly exposed. When a live example is required, use a stage-environment address instead of a production one.

### No hard-wrapping in GitHub-posted text

Anything posted to GitHub — issue bodies and comments, PR bodies, reviews, and comments — must not contain hard line breaks inside paragraphs. Write each paragraph as one long line and let the renderer wrap it. The maintainer reads these threads in email, where hard-wrapped paragraphs re-wrap at a different width and become very hard to track. Blank lines between paragraphs, lists, tables, and code fences are structure, not wrapping — those are fine. This rule is about GitHub-posted prose only; files in the repository (docs, changelog fragments) keep their own conventions.

## Repository Structure

```
react/admin/        React frontend (email client + address/folder management)
apple/              Native Apple clients (iOS + macOS, SwiftUI) and CabalmailKit
linux/              Native Linux client (GTK4 + libadwaita, Rust) — in progress, see docs/1.x/linux-client-plan.md
extensions/         Browser extension (Chrome MV3 + Safari Web Extension, TypeScript/Preact) — in progress, see docs/1.x/browser-extension-plan.md
lambda/api/         AWS Lambda functions behind API Gateway (Python)
lambda/counter/     Cognito post-confirmation trigger (Python)
lambda/certbot-renewal/  Let's Encrypt certificate renewal Lambda
terraform/dns/      Bootstrap stack: Route 53 zone for the control domain
terraform/infra/    Main stack: VPC, ECS, ELB, Cognito, DynamoDB, CloudFront, Lambda, etc.
docker/             Container images for mail tiers (imap, smtp-in, smtp-out)
docs/               Architecture docs, migration plans, setup guides
.github/workflows/  CI/CD pipelines for all components
.github/scripts/    Shared build/deploy helper scripts
```

### Docs convention

Versioned subdirectories of `docs/` (e.g. `docs/0.4.0/`, `docs/0.7.0/`, `docs/0.9.x/`) are forward-looking plans for the corresponding roadmap version - design proposals written before or during implementation. A multi-phase plan carries its own progress: a `## Progress` table near the top and a `**Status:**` line under each work item, updated in the same PR as the work, so the next session reads where things stand instead of reconstructing it from git log. Once a feature ships, its as-implemented documentation lives at the top level of `docs/`, not inside the version directory. When you write operator-facing or reference documentation for something that has already shipped, put it in `docs/<topic>.md` and link it from the relevant index (`docs/operations.md`, `docs/setup.md`, etc.). Leave the version directory alone; it is part of the historical planning record. One exception: when a plan's claim is later proven wrong, add a dated erratum blockquote (`> **Erratum (YYYY-MM-DD):** ...`) immediately after the paragraph or bullet containing the falsified claim - at the top of the file if the whole doc is invalidated, never as a trailing section (windowed reads miss it). Never rewrite or delete the original text. When an erratum contradicts its surrounding text, the erratum is the corrected record - trust it.

The client work queued after the 2026-10 Apple-client rearchitecture lives in [`docs/1.x/post-wave-3/`](docs/1.x/post-wave-3/README.md): one plan per workstream, each ending with the brief a session starts from, plus `00-working-agreements.md`, which every plan there assumes. Read both before starting one of those workstreams.

## Build/Lint/Test Commands

### React App (`react/admin`)
- Dev server: `cd react/admin && npm run start` (Vite, port 3000)
- Build: `cd react/admin && npm run build` (outputs to `dist/`)
- Tests: `cd react/admin && npm run test` (Vitest + jsdom)
- Single test: `cd react/admin && npm run test -- -t "test name"`
- Watch mode: `cd react/admin && npm run test:watch`

### Lambda Functions (`lambda/api`)
- Lint all: `cd lambda/api && pylint --rcfile .pylintrc _shared/*.py */function.py mcp/feed_tools.py mcp/mail_text.py mcp/send_tool.py mcp/tool_support.py mcp/verified_tool.py push_dispatch/apns.py push_dispatch/fcm.py` (covers the shared modules, every handler, and the handler-sibling modules the `*/function.py` glob misses)
- Local test: `cd lambda/api/[function_dir] && python -m function`

### Apple Clients (`apple/`)
- Generate Xcode project: `cd apple && xcodegen generate` (regenerates `Cabalmail.xcodeproj` from `project.yml`; not committed. Also materializes the gitignored marked/turndown web assets via `scripts/sync-vendored.sh` — needs node/npm the first time. Building from a checkout without those assets produces an app whose rich-text bridge never boots; run `swift test` setups through the same script.)
- Kit tests: `cd apple/CabalmailKit && swift test` (the bulk of the Apple-side coverage — networking, parsing, caching, auth)
- App-layer tests: `cd apple && xcodebuild test -workspace Cabalmail.xcworkspace -scheme CabalmailMac -destination 'platform=macOS' -skipPackagePluginValidation CODE_SIGNING_ALLOWED=NO CODE_SIGNING_REQUIRED=NO CODE_SIGN_IDENTITY=""` — XCTest suite for the app target's view models (`apple/CabalmailTests/`, e.g. bulk-selection/move flows against a `FakeImapClient`). `swift test` does **not** compile or run these; `apple.yml` runs them on every PR that touches `apple/**`, along with the iOS-hosted suite (`ios-app-test`) that the macOS host can't compile.
- Shared test doubles: `apple/CabalmailKit/Tests/CabalmailKitTestSupport/` holds the one copy of `FakeImapClient`, the auth and HTTP-transport doubles, `TestFixtures` and `waitUntil`. The Kit tests depend on it as a package target; `CabalmailMacTests` compiles the same files as its own sources (`project.yml`) instead of linking a product, because a product that depends on CabalmailKit puts a second copy of the Kit into the test process and casts like `as? CabalmailError` fail across the two copies. Extend these doubles rather than adding per-file fakes. Changing a Kit protocol now fails `swift test` at the fake, not only the app suite
- iOS build sanity check: `cd apple && xcodebuild -workspace Cabalmail.xcworkspace -scheme Cabalmail -destination 'generic/platform=iOS' build CODE_SIGNING_ALLOWED=NO`
- CI: `apple.yml` runs on every PR that touches `apple/**` and on `stage`/`main` pushes. A PR runs the Kit tests (macOS and iOS simulator), both app-layer suites (which compile the iOS and Mac apps), and unsigned visionOS and watchOS builds; `apple-gate` is the one check that sums them up. The iOS-hosted suite also runs on an iPhone Duo simulator (`ios-duo-test`, the one leg that executes `#available(iOS 27.1, *)` code) on stage pushes, manual runs and PRs whose branch name contains `duo`; where it runs it is required, by `apple-gate` and in front of the stage uploads, and its skip elsewhere counts as a pass. visionOS is build-only on a PR into stage because its simulator wedges on WebKit; its Kit tests run on stage pushes and on the release PR into main. Pushes add the visionOS Kit tests and, behind the `gate-*` approval, the signed TestFlight/App Store uploads, whose archives are the push's device builds: the unsigned `app-build` legs run only on PRs and on a `workflow_dispatch` from another branch. A main push whose tree the release PR's run already passed with every leg skips the test jobs and goes straight to the approval (`promotion-verdict`, `.github/scripts/apple-promotion-verdict.py`); anything it cannot prove runs the full suite. Deploys nothing to AWS. These cloud containers have no Swift toolchain, so a branch's PR run is the only build check available from one
- SwiftLint's `file_length` and `type_body_length` caps are design signals, not formatting problems. When a file or a type body hits one, extract a type that owns part of the behaviour (a store, a coordinator, a subview with its own state); don't move code into another `Foo+Bar.swift` extension of the same type to get under the line count (an extension body is not counted against the type, which is exactly why it is not a fix)
- Platform conditionals: no new `#if os(...)` (or `canImport` of UIKit, AppKit or EventKitUI) in `apple/CabalmailUI/` outside `Shell/` and `Platform/`. A layout difference reads `ShellLayout` (`\.shellLayout`) or a `HostPlatform` capability; an API one platform lacks goes behind a `Platform/` adapter (`inlineNavigationTitle()`, `textEntry(_:)` and the like). `python3 scripts/check-platform-conditionals.py` enforces it, needs no Swift toolchain, and runs in `lint.yml`'s `platform-conditionals` job (on Ubuntu) and in `apple.yml`. `apple/platform-conditionals-allowlist.txt` lists the files that still hold conditionals and may only shrink: lower or remove a row in the PR that removes a conditional (a row left too high is reported, not failed), and never add a row or raise a count to get a new conditional through. Moving code moves its count: a renamed file takes its row, an extraction takes its share, and the printed total must not rise. The check cannot see an `#elseif os(...)` arm added to an existing block, so don't add one. See `docs/apple.md`, "Platform conditionals"
- Source-scan tests (tests that read a `.swift` file and assert on its text, e.g. `SwipeActionContainerSourceScanTests`) pin a declaration's shape. When one fails, either the change broke the property it protects, or the test should become a behaviour test. Never edit a scan's expected text, or its anchor string, just to make it pass. A scan whose anchor is gone fails rather than skips, so a rename can't turn it into a silent no-op
- Page JavaScript in the three web views. The mail reader (`makeReaderWebView`, `apple/CabalmailUI/Shared/BodyRendering/HTMLBodyView.swift`) runs with `allowsContentJavaScript = false`, and that is what neutralizes script in received mail; there is no HTML sanitizer behind it. Its link and scroll bridges, the text-scaling script that makes HTML bodies follow Dynamic Type (`ReaderTextScale`, installed on the article view too), and the coordinator's own scripts, run in `WKContentWorld.defaultClient`, out of the message's reach. The feed article view (`apple/CabalmailUI/Feeds/Reader/ArticleWebView.swift`) keeps JavaScript on for the publisher's live page and off for the reader rendering's load, whose document also carries a policy that refuses script. The composer (`RichTextEditorController`) runs its own editor page with JavaScript on; markup it did not write passes the sanitizer in `editor-bridge.js`, files dropped or pasted onto it go to the app rather than into the page, the only image it inserts unsanitized is a `cid:` one it builds for an image the app shows inline, and `editor.html`'s policy refuses inline script. `ReaderWebViewConfigTests`, `ReaderScrollBridgeTests`, `ArticleReaderScriptTests`, `RichTextEditorControllerTests` and `RichTextEditorFileDropTests` hold these. The `content_javascript_enabled` SwiftLint rule fails any other `allowsContentJavaScript` assignment than `false` in shipped code until the line before carries a reasoned `swiftlint:disable:next`; never turn page JavaScript on in the mail reader or for the article view's reader load

### Linux Client (`linux/`)
- Toolchain: **rustup**, not the distro `rust` package — only rustup honours the exact pin in `linux/rust-toolchain.toml` (1.97.1), and on Arch the two packages conflict
- Build: `cd linux && cargo build --workspace`
- Kit tests: `cd linux && cargo test -p cabalmail-kit` (no display server, no network — keep it that way; `cabalmail-kit` must never gain a GTK/libadwaita/WebKit dependency)
- Repo-shape and drift tests: `cd linux && cargo test -p xtask` — the checks that reach outside the workspace. Any file one of them reads from outside `linux/` must be registered in `linux/xtask/tests/support/mod.rs` and appear in `linux.yml`'s `paths:` filter, or the check cannot fire when that file changes; the tests read through `repo_input`, which refuses an unregistered path, and `workflow_contract.rs` fails if a registered one is missing from the filter. One asserts the client's synced-preference keys and enum values match `APP_ALLOWED` in [`lambda/api/set_preferences/function.py`](lambda/api/set_preferences/function.py); the server rejects an unknown key in the `app` map with a 400 *by design*, so a divergence would surface as a failed push at runtime. Another asserts the generated docs are current — after changing `linux/cabalmail-kit/src/config/schema.rs`, regenerate `cabalmail-gtk/data/config.example.toml` and the `cabalmail.5.md` key list with `CABALMAIL_UPDATE_DOCS=1 cargo test -p xtask`
- App tests: `cd linux && cargo test -p cabalmail-gtk` — the async-bridge and data-file tests need no display; the widget tests do, and skip with a message when there is none (CI runs them under `xvfb-run`)
- Everything CI runs, in CI's order: `cd linux && cargo xtask ci` — fmt, clippy, kit tests, xtask tests, app tests, the kit's coverage floor, `cargo deny check`, stopping at the first failure. The last two steps need `cargo-llvm-cov` and `cargo-deny`, at the versions `linux/README.md` pins; without one a whole-gate run warns and names that version, while CI and `--step <name>` both fail, and a run against a *different* version than the pin is refused the same way — a distribution package satisfies "on PATH" and can read different rules than CI. `workflow_contract.rs` fails if the two workflows, `xtask/src/ci.rs`, and the README stop naming one version for either tool. Run it before every push; `linux.yml` runs the same steps by name (`cargo xtask ci --step <name>`, one per job) rather than restating the commands in YAML, and `xtask/tests/workflow_contract.rs` fails if a step has no job or a job names a step that does not exist. `cargo xtask sync-vendored` materializes the composer's marked/turndown bundles (gitignored) from `react/admin/node_modules`, mirroring the Apple flow. `cargo xtask package arch` builds and namcap-lints the Arch package from `linux/packaging/arch/PKGBUILD` — an Arch machine only, and it builds `HEAD` rather than the working tree, because makepkg clones the checkout; it also writes a `.SRCINFO` generated from the *unstaged* PKGBUILD, since the staged one points its git source at the local checkout. `cargo xtask smoke` installs a built package and launches it, asserting the installed binary reaches a main window — it needs root and installs into the root filesystem, so run it inside a container (`podman run --rm -v "$PWD:/repo:ro" -w /repo/linux archlinux:base-devel …`), never on your own machine. `fixtures` is declared but lands in Phase 3 with the API client; asking for it prints the work item that owns it
- Building `cabalmail-gtk` needs `blueprint-compiler` and `glib-compile-resources` on `PATH`: `build.rs` compiles `cabalmail-gtk/resources/*.blp` to GtkBuilder XML and bundles it as a GResource. A missing compiler is a hard build failure naming the package — there is deliberately no `.ui` fallback, since two UI formats in one tree is worse than a build that stops
- The API floor is GTK 4.14 / libadwaita 1.4 (Ubuntu 24.04 LTS), enforced by the `v4_14` / `v1_4` features on the `gtk4` / `libadwaita` crates. Newer API does not compile even on Arch's GTK 4.22 — that is intentional; don't raise the features to make a call site build
- Every `cabalmail-kit` call from the UI goes through `spawn_to_ui!` (`cabalmail-gtk/src/runtime.rs`): one tokio runtime owned by the application, results delivered to a `glib::spawn_future_local` task, widgets captured weakly via `glib::clone!`. Never block the GTK main thread on a future, and never capture a widget across the boundary
- The reader's `WebKitWebView` runs with `enable_javascript(false)`. This is the analog of the React reader's script-less iframe sandbox, and it is what neutralizes script in received mail — there is no HTML sanitizer behind it. Do not enable JavaScript on the reader view. (The composer's WebView is a different view with different rules; the prohibition is about the one that renders mail somebody else wrote.) The reader lands in Phase 4, which also owns the CI check that enforces this
- `cabalmail-kit` must reach no GTK, libadwaita, GDK, GSK, or WebKit crate at any depth — `xtask/tests/kit_purity.rs` asks cargo for the resolved tree and fails on one. A transitive GUI dependency would make the kit's tests need a display server, which is the single property the test story rests on
- The app crate builds the `cabalmail` binary
- CI: `linux.yml` runs one `cargo xtask ci` step per job. `clippy` and the widget tests run inside an `ubuntu:24.04` container — that is where the API floor is enforced, so a call needing GTK 4.16 fails `app-build` and leaves the format job green. System packages come from `linux/packaging/deps/<distro>.txt` via `.github/scripts/install-linux-deps.sh` (apt for `ubuntu`, pacman for `arch`), the same lists the PKGBUILD's dependency arrays and the Phase 8 Debian packaging read. `package-arch` and `smoke` are the two jobs that do not run a `ci` step: the first runs `cargo xtask package arch` in an `archlinux:base-devel` container as an unprivileged build user, since makepkg refuses to run as root, and uploads the package and its `.SRCINFO`; the second downloads that artifact, installs it into a clean container as root, and runs `cargo xtask smoke`. Both are held to running something by `workflow_contract.rs`, which also fails if the artifact is uploaded under one name and downloaded under another. `supply-chain` runs `cargo deny check` against `linux/deny.toml`; it is the one job whose result can turn red without anything in the repository changing, because a new advisory against a dependency is exactly what it exists to report. `coverage` runs `cargo-llvm-cov` over the kit against a line floor — a whole-crate floor, so it catches a broad regression rather than one untested module

### Android Client (`android/`)
- Toolchain: JDK 17+ on `JAVA_HOME` (CI uses Temurin 21) and an Android SDK (`local.properties` or `ANDROID_HOME`); Gradle fetches missing SDK components itself
- Build: `cd android && ./gradlew assembleDebug`
- Kit tests: `cd android && ./gradlew :kit:test` (JUnit 5; the `kit` module is the UI-free sibling of `CabalmailKit` — keep it free of Compose/UI dependencies)
- App tests: `cd android && ./gradlew :app:testDebugUnitTest`
- Lint: `cd android && ./gradlew ktlintCheck lint` (`ktlintFormat` auto-fixes). Android Lint warnings are **errors** in both modules; version-freshness checks are disabled because dependabot owns the version catalog
- The control domain is typed on the sign-in screen and remembered per install (like the Apple client); nothing environment-specific is baked in. `BuildConfig.CONTROL_DOMAIN` (`cabalmail.controlDomain` in `~/.gradle/gradle.properties`) is only a developer prefill for an install that has never signed in — never commit a real domain, the checked-in default is empty
- Page JavaScript in the web views. The mail reader and the feed summary (`HtmlBody`, `app/.../ui/mail/MessageDetailScreen.kt`) load with `javaScriptEnabled = false`, and that is what neutralizes script in received mail and feed bodies; there is no HTML sanitizer behind it. The feed article view (`ui/feeds/ArticleWebView.kt`) keeps JavaScript on for the publisher's live page and off for the reader rendering's load, whose document also leads with a policy that refuses script, plugins and frames (`articleReaderDocument` in the kit). The switch is the web view's, not one load's, so `ArticleReader` sets it before every load and is the only thing that starts one, through the one adapter over the `WebView`. `ArticleReaderTest`, `ArticleWebViewScriptScanTest`, and the reader-document tests in the kit's `BodyFormattingTest` hold these; no CI test runs a real WebView, so a change to this path also needs the check in a running app (`android/scripts/reader-probe.mjs`; `docs/1.x/post-wave-3/android-parity.md`, PR 1, records the first run). Never start a load in the article view outside `ArticleReader`, and never turn page JavaScript on in the mail reader or for the reader document's load
- CI: `lint.yml`'s `kotlin` job runs the same gradle gate on PRs; `android.yml` runs it again on `stage`/`main` pushes and deploys nothing to AWS (its only side effect is a Play Console upload)

### Browser Extensions (`extensions/`)
- Toolchain: Node 20.19+/22.12+, npm workspaces (not pnpm, despite the plan doc's early text)
- Install: `cd extensions && npm install`
- Lint: `cd extensions && npm run lint`
- Tests: `cd extensions && npm test` (vitest for `shared/` incl. the detector fixture corpus under `extensions/fixtures/`; `tsc` type-check for `chrome/`)
- Build both bundles: `cd extensions && npm run build` — `chrome/dist/` and `safari/CabalmailExtension/Resources/` (gitignored). `CABALMAIL_CONTROL_DOMAIN` bakes the control domain; everything else comes from `config.json` at runtime
- Safari host app: `cd extensions/safari && xcodegen generate` (builds the web bundle first via preGenCommand), then `xcodebuild -project Cabalmail.xcodeproj -scheme CabalmailExtensionHost -destination 'platform=macOS' build CODE_SIGNING_ALLOWED=NO`
- CI: `extensions.yml` runs lint/test/build on ubuntu and the unsigned Safari build on macOS; store uploads are not wired yet (accounts/secrets pending)

### Terraform
- Terraform is applied via CI/CD only (`.github/workflows/infra.yml`)
- CI installs Terraform via `hashicorp/setup-terraform` pinned to a minor line (`terraform_version: "~1.16"`) in every workflow that runs it (`infra.yml`, `quiesce.yml`, `destroy_terraform.yml`, `lint.yml`); bump all of them together in one PR
- Two stacks: `terraform/dns` (bootstrap) and `terraform/infra` (main), both owned by `infra.yml`
- Backend: S3 (`cabal-tf-backend` bucket), key pattern `{environment}-{module}`, state lock via `use_lockfile` (S3 conditional write of `<key>.tflock`; no DynamoDB table; Terraform floor is 1.10)
- Provider versions are locked by a committed `.terraform.lock.hcl` per stack; Dependabot (`terraform` ecosystem) bumps them. After changing a `required_providers` constraint, regenerate with `terraform providers lock -platform=linux_amd64 -platform=darwin_arm64` in that stack directory, or CI's `terraform init` fails on the mismatch
- Environment determined by branch: `main`=prod, `stage`=stage, `development`=development. Other branches do not trigger deploys.
- Backend config is generated at CI time by `.github/scripts/make-terraform.sh`
- Security scanning: Checkov, tflint, tfsec all run in the terraform workflow

### Docker Images
- Built and pushed via `.github/workflows/app.yml` (the `docker` job)
- Three core tiers in the matrix: `imap`, `smtp-in`, `smtp-out`. When `vars.TF_VAR_MONITORING == 'true'` the matrix also includes `uptime-kuma`, `ntfy`, `healthchecks`, `prometheus`, `alertmanager`, `grafana`, `cloudwatch-exporter`, `blackbox-exporter`, `node-exporter`
- Pushes build only the tiers whose inputs changed (per-tier `docker_*` filters in `app.yml`; core tiers also rebuild on `docker/shared/**` and their own `docker/templates/*.mc`). `check-docker-tier-filters.sh` fails CI if a Dockerfile `COPY` drifts from the filter map. A `workflow_dispatch` run builds every tier in scope; `force_tiers` narrows it.
- Images tagged `sha-{first8}` and pushed to ECR (`cabal-{tier}`)
- A certbot-renewal image is also built (arm64, for Lambda container) by the `lambda-certbot` job in `app.yml`
- Each `docker` matrix job deploys directly to ECS via `aws ecs register-task-definition` + `aws ecs update-service` (see `.github/scripts/deploy-ecs-service.sh`); no Terraform on the deploy path

## CI/CD Workflows (`.github/workflows/`)

| Workflow | Trigger (path) | What it does |
|---|---|---|
| `app.yml` | `docker/**`, `lambda/**`, `react/admin/**` | Per-area (and, within docker, per-tier) path-filtered parallel build + out-of-band deploy: ECS update-service for the changed docker tiers and certbot, `aws lambda update-function-code` for api/counter zips, `s3 sync` + CloudFront invalidation for the React bundle. Does not touch Terraform. |
| `infra.yml` | `terraform/dns/**`, `terraform/infra/**` | Owns both the bootstrap (`terraform/dns`) and main (`terraform/infra`) stages. Bootstrap is gated on a `dorny/paths-filter` step or a `workflow_dispatch` boolean. Runs Checkov/tflint/tfsec, plans, applies, then `post-apply-update-services.sh` to roll any ECS services whose task-def family advanced. |
| `quiesce.yml` | Manual (`workflow_dispatch`) | Scales a non-prod env's ECS services, ECS-instance ASG, and NAT instances to zero (or restores them). Refuses to run against prod. See `docs/quiesce.md`. |
| `destroy_terraform.yml` | Manual (`workflow_dispatch`) | Tears down `terraform/infra` for the selected environment. |
| `apple.yml` | `apple/**` (PRs, and `stage`/`main` pushes) | Builds and tests the Apple clients on macOS runners: on a PR, the Kit and app-layer tests plus unsigned visionOS and watchOS builds, summed up by the `apple-gate` check; on a push, the same tests (with the visionOS Kit tests) and the TestFlight/App Store uploads behind the `gate-*` approval, whose signed archives are the push's device builds. A main push skips the tests when the release PR's run already passed them on the same tree. Deploys nothing to AWS. |
| `linux.yml` | `linux/**` | Runs the Linux client's gate, one `cargo xtask ci` step per job; the workspace build and widget tests run in an `ubuntu:24.04` container (the GTK 4.14 API floor), and `package-arch` builds and lints the Arch package in an `archlinux:base-devel` container. Deploys nothing to AWS. |
| `android.yml` | `android/**` | On `main`/`stage` pushes: tests (unit + ktlint + Android Lint with warnings-as-errors), an unsigned release build, then — behind a `gate-*` environment approval like the other deploy workflows — a signed AAB upload to the Play Console internal track via gradle-play-publisher (warn-green while the Play/signing secrets are absent); on `main` the upload carries Play release notes generated from the `Android:` changelog headlines by `play-release-notes.py`. PR-time linting lives in `lint.yml`'s `kotlin` job, which runs the same gradle gate. Deploys nothing to AWS. |
| `extensions.yml` | `extensions/**` (PRs also the two files `privateLink.test.ts` reads: the app's `PrivateLinkTokenStore.swift` and `private-link.html`) | Lints, tests, and builds the browser-extension bundles (ubuntu) and the unsigned Safari host app (macOS). Deploys nothing; store uploads pending accounts/secrets. |
| `codeql.yml` | PRs (per-language path filters), pushes to `stage`/`main`, weekly schedule | CodeQL code scanning as a checked-in workflow (GitHub default setup is off). On a PR only the languages whose sources changed are analysed; pushes and the schedule analyse all four (`actions`, `python`, `javascript-typescript`, `rust`). `codeql-gate` is the one stable check name to require. |
| `dependabot.yml` | Schedule (daily) | Dependency update PRs. |
Deploy workflows select environment based on branch: `main`=prod, `stage`=stage, `development`=development. Other branches do not trigger deploys (see "Branches and environments" above).

`lint.yml`'s `zizmor` job audits everything under `.github/` on any PR that touches it and fails on a finding of medium severity or above; `.github/zizmor.yml` holds the policy and the few ignores. Run it before pushing a workflow change: `pip install zizmor==1.33.0 && zizmor --offline --min-severity=medium .github/`. What it asks of a workflow edit: no `pull_request_target`, `workflow_run` or `issue_comment` trigger; a dispatch input, `github.ref_name` or a computed matrix value reaches a `run:` script through `env:`, never as `${{ }}` inside the script; write scopes (`id-token`, `security-events`, `contents`) go on the job that uses them, and a job-level `permissions:` block replaces the workflow's, so repeat the read scopes the job still needs; every `actions/checkout` sets `persist-credentials: false` unless a later step pushes or fetches with the token, and then `true` with the reason in a comment. Fix a finding rather than ignoring it; an ignore needs its reason beside it.

## Architecture Details

### Domain Model

- **Users, mailboxes, addresses.** 1 Cognito user <-> 1 mailbox, provisioned automatically by the post-confirmation Lambda (`lambda/counter`) when the user is confirmed. 1 mailbox <-> n addresses, managed by the user via the admin app's `new`/`revoke` API endpoints (rows in the `cabal-addresses` DynamoDB table). Addresses are a *user feature* — spinning them up per-vendor or per-purpose and revoking them when burned — not infrastructure.
- **No apex addressing.** Mail domains in `TF_VAR_MAIL_DOMAINS` (e.g. `cabalmail.com`) host email *only* on subdomains. The apex itself has no MX, no A, no addressing — it's deliberate, not a missing feature. The IMAP tier's sendmail `check_mail` rule does an MX-then-A DNS lookup on the envelope sender and 553-rejects FROM addresses on the apex. Don't compose system-level FROM, NOTIFICATIONS_EMAIL, or service-account addresses on the apex; use **`mail-admin.<first-mail-domain>`** (provisioned by `terraform/infra/modules/app/dmarc_user.tf` with full MX/SPF/DKIM/DMARC) for system-originated mail. The local part is free to vary (`noreply@`, `healthchecks@`, etc.).

### Terraform Modules (`terraform/infra/modules/`)

| Module | Purpose |
|---|---|
| `vpc` | VPC, subnets (public/private), NAT instance |
| `ecs` | ECS cluster, task definitions, services, target groups, SNS/SQS for reconfiguration |
| `elb` | Network Load Balancer: IMAP (993), SMTP relay (25), submission (587/465) |
| `app` | CloudFront distribution, API Gateway, Lambda functions, SSM parameters |
| `s3` | S3 bucket for React app + Lambda artifacts |
| `ecr` | ECR repositories for container images |
| `efs` | EFS filesystem for mailstore |
| `user_pool` | Cognito User Pool + post-confirmation trigger |
| `table` | DynamoDB `cabal-addresses` table |
| `cert` | ACM certificate for control domain |
| `domains` | Route 53 hosted zones for mail domains |
| `certbot_renewal` | Scheduled Lambda for Let's Encrypt cert renewal |
| `backup` | AWS Backup for DynamoDB + EFS (conditional) |

Image tags are stored per tier in SSM Parameter Store (`/cabal/deployed_image_tag/<tier>`, reconciled with the running services by `refresh-ssm-from-running.sh` before each plan) and read by Terraform at plan time; the legacy `/cabal/deployed_image_tag` key tracks the imap tier and is the fallback/bootstrap sentinel.

### Lambda Functions (`lambda/api/`)

All Lambda functions are Python, fronted by API Gateway with Cognito authorizer. They share a first-party helper module at [`lambda/api/_shared/helper.py`](lambda/api/_shared/helper.py), copied into each consuming function's zip at build time (see [`build-api-one.sh`](.github/scripts/build-api-one.sh)), providing:
- IMAP client management (master-user login via SSM-stored password, username format `{user}*admin`)
- DynamoDB address lookups (`cabal-addresses` table)
- S3 message caching (raw email bodies cached at `{user}/{folder}/{id}/raw`)
- Presigned URL generation for attachments (24hr expiry)

Key dependencies: `imapclient==2.3.1`, `dnspython==2.9.2` (bundled per function via `requirements.txt`; previously shipped as a Lambda layer, removed in 0.9.x). IMAP folder paths use `.` internally but `/` in API requests — all functions normalize with `.replace("/", ".")`.

Response format: `{"statusCode": N, "body": json.dumps({...})}`. User extracted from `event['requestContext']['authorizer']['claims']['cognito:username']`.

| Function | Purpose |
|---|---|
| `list` | List user's email addresses |
| `new` | Create a new email address |
| `revoke` | Delete an email address |
| `confirm_address` | Clear the `pending` flag on an eagerly-created address (browser extension) |
| `reap_pending_addresses` | Scheduled (not API Gateway): revoke pending addresses past the TTL |
| `list_folders` | List IMAP folders |
| `new_folder` / `delete_folder` | Create/delete IMAP folders |
| `subscribe_folder` / `unsubscribe_folder` | Manage folder subscriptions |
| `list_messages` / `list_envelopes` | List messages / fetch envelope data |
| `fetch_message` | Fetch full email body (with S3 cache) |
| `fetch_attachment` / `list_attachments` / `fetch_inline_image` | Attachment handling |
| `fetch_bimi` | BIMI logo lookup for sender domains |
| `send` | Send email via SMTP (optionally discarding a superseded draft copy) |
| `save_draft` | Save/replace/discard a draft in the Drafts folder (UIDPLUS lifecycle) |
| `move_messages` / `set_flag` | IMAP message operations |
| `purge_messages` / `empty_trash` | Permanently delete (expunge) messages; trash folders only |
| `mark_folder_read` | Mark every unseen message in a folder as read (one SEARCH + batched STORE) |
| `new_agent_grant` / `list_agent_grants` / `revoke_agent_grant` | Mint, list and revoke the bearer tokens an MCP client presents at `/mcp` (rows in `cabal-agent-grants`, hash only; see `docs/agent-access.md`) |
| `get_agent_access` / `set_agent_access` / `update_agent` / `revoke_agent` | The owner's agent access settings (`cabal-agent-access`): the per-user on/off switch and one list of every agent, minted tokens and OAuth agents alike, to rename, lower to read-only or remove (see `docs/1.x/agent-access-settings-plan.md`) |
| `authorize_agent` | Not a route: the REQUEST Lambda authorizer on `/mcp`, resolving a `cbl_agt_` token to its grant, or verifying a `cabal_mcp_client` Cognito access token (claude.ai OAuth; the narrower of the token's scopes and the agent's row: `read_flag` needs `mail.flag`, `read_write` needs `mail.flag` and `mail.write`); passes the access level, its capabilities and the agent's folders (INBOX unless widened) to the Lambda; then checks the owner's agent access switch (refusing when off or unreadable; `ENFORCE_AGENT_ACCESS_TOGGLE=false` is audit-only) and, for OAuth, the agent's row |
| `mcp` | MCP server at `POST /mcp` (stateless streamable HTTP), behind `authorize_agent` rather than Cognito; wired in `terraform/infra/modules/app/mcp.tf`. Reads use EXAMINE and BODY.PEEK; each write tool is offered only to a grant with its capability: `add_flag` (palette slots only, add-only; `read_flag` and `read_write`), `mark_read` (`\Seen` only) and `move_messages` (between the grant's own folders), both `read_write`. Body/attachment parsing lives in the sibling `mail_text.py`. The feed tools (`list_feeds`, `list_feed_items`, `get_feed_item`; read-only) live in the sibling `feed_tools.py` and are offered only to a minted token with `feeds: true`, which may have `access: none` (no mail tools at all). `send_message` (sibling `send_tool.py`; only for a minted token with `send` rules) asks `agent_send` to send. `read_verified_messages` (sibling `verified_tool.py`; only for a minted token with `verified` rules and `access: none`) shows only messages that match the record `/send` keeps of which signed-in user sent what (`_shared/sent_record.py`) |
| `agent_send` | Not a route: invoked only by `mcp`. Sends one plain-text email, optionally with embedded PNG pictures (`images`), for an agent under the `send` rules on its grant row (one own sender, listed recipients, daily limit), which it checks itself; wired in `terraform/infra/modules/app/agent_send.tf` |

### React App (`react/admin/`)

- **React 18** with function components and hooks (only `ErrorBoundary` remains class-based), Vite build tooling, Vitest for tests
- **Auth**: Amazon Cognito over its JSON API, through the first-party module in `src/auth/` (no AWS SDK) — signup, `USER_PASSWORD_AUTH` sign-in with TOTP/SMS challenges, refresh, the recovery-email and TOTP-setup calls. The auth contract every client follows is in `docs/auth.md`
- **API**: Axios-based `ApiClient` class, all calls include Cognito JWT in Authorization header
- **State**: Component-level state with `localStorage` persistence (no Redux for app state). Auth tokens are the deliberate exception: the session holder (`src/auth/session.js`) keeps the ID and access tokens in memory and only the refresh token and username in `sessionStorage`, so a reload stays signed in and a new tab signs in again. No token is ever written to `localStorage`; on load the app deletes the keys `amazon-cognito-identity-js` used to leave there
- **Contexts**: `AuthContext` (token/api_url/host/domains), `AppMessageContext` (toast notifications)
- **Email**: Rich text compose with TipTap (`@tiptap/react`). Received HTML is rendered in a sandboxed iframe with no `allow-scripts` (see `Email/ReaderBody.jsx`), which is what neutralizes scripts — there is no library HTML sanitizer. Do not add `allow-scripts` to that sandbox
- **Key views**: Email (inbox/folders/compose), Addresses (list/request/revoke), Folders (manage), Login/SignUp
- **Config**: Fetched at runtime from `/config.js` (served by CloudFront, generated by Terraform)

### Apple Clients (`apple/`)

Native SwiftUI clients for iOS (iPhone/iPad), macOS, and visionOS. The Xcode project is generated by `xcodegen` from `apple/project.yml` (run `xcodegen generate` in `apple/`); the `.xcodeproj` is not committed.

- **`CabalmailUI/`** — the shared app layer (views, view models, `AppState`) as one static-library module, in feature folders (`Mail/`, `Feeds/`, `Compose/`, `Shell/`, `Settings/`, …), linked by both apps. A new file under it is in both apps with no `project.yml` edit; anything an app target uses from it must be `public`; app-layer tests use `@testable import CabalmailUI`. Folder guide and linking rules: `docs/apple.md`, "Shared app layer"
- **`Cabalmail/`** — the iOS/iPadOS and visionOS app sources: the `@main`, the App Intents, Info.plists, entitlements and asset catalogs. Two targets compile this folder: `Cabalmail` (iPhone/iPad, which embeds the watch app and the app extensions) and `CabalmailVision` (visionOS, which embeds none of them — see `docs/apple.md`, "visionOS is its own target")
- **`CabalmailMac/`** — native macOS app target (not Catalyst): the `@main`, menus, Settings window and menu-bar extra
- **`CabalmailKit/`** — Swift package shared by both targets; holds all networking, parsing, caching, auth, and IMAP/SMTP code. Its `swift test` suite (from `apple/CabalmailKit/`) carries the bulk of the Apple-side coverage. The app targets add a smaller XCTest suite in `apple/CabalmailTests/` (run via the `CabalmailMac` scheme — see Build/Lint/Test Commands) for view-model logic; that one is **not** part of `swift test`; CI runs it on every PR that touches `apple/**`. Both suites share the doubles in `apple/CabalmailKit/Tests/CabalmailKitTestSupport/`.
- **`CabalmailKit/Sources/CabalmailShared/`** — a second, Foundation-only library product of the same package: the values and stores the app extensions share with the apps (the App Group, the push handoff's keys and token payload, the push `msgRef` and `/push_envelope` wire types, the Safari extension's control-domain and private-link token stores). The notification service and Safari web extensions link it instead of the Kit; the Kit depends on it, so the apps get it inside the Kit. No resources, logging or UI imports. With two products, the Kit's xcodebuild test scheme is `CabalmailKit-Package`. See `docs/apple.md`, "Extension-shared values"

**Mail traffic goes through the Lambda API, not direct IMAP.** `CabalmailKit/CabalmailClient.live(...)` wires the production `imapClient` to `ApiBackedImapClient`, which adapts the React-shaped Lambda endpoints (`/list_folders`, `/list_envelopes`, `/fetch_message`, `/set_flag`, `/move_messages`, `/send`, etc.) onto the `ImapClient` protocol. Issue #371 captures the switch: the hand-rolled IMAP and SMTP stack (`LiveImapClient`, `LiveSmtpClient`, `NetworkByteStream`) proved unreliable across network transitions, sleep/wake, and provider quirks, while the React client had been running off the same Lambda surface since 0.2.0 with no such trouble. That stack has since been deleted, so the Apple clients speak no mail protocol directly; an apparent IMAP-level issue is a Lambda or server-side issue. Errors that say "cancelled" in the UI typically come from `URLError.cancelled` (URLSession data task), not the `CabalmailError.cancelled` enum case.

Trade-offs of the API-backed path (full notes in `apple/CabalmailKit/Sources/CabalmailKit/IMAP/ApiBackedImapClient.swift`): no IDLE (folder status is polled), no raw APPEND (`/send` handles Outbox + Sent server-side; `/save_draft` owns the Drafts lifecycle, which the Apple draft sync uses — see `docs/draft-sync-and-threading.md`), and no `fetchPart` (fetch the full body and parse MIME client-side). Envelopes carry RFC 5322 display-name mailbox strings and, since 0.10.x, the threading identity (`message_id` / `in_reply_to` / `references`).

### Docker Services (`docker/`)

Three container images based on `amazonlinux:2023`, managed by supervisord:
- **`imap`**: Dovecot (IMAP) + Sendmail (local delivery) + Procmail
- **`smtp-in`**: Sendmail (inbound relay)
- **`smtp-out`**: Sendmail (outbound) + Dovecot (submission auth) + OpenDKIM

Shared infrastructure:
- `docker/shared/entrypoint.sh` — writes TLS certs, renders sendmail.mc, generates Cognito auth script, syncs OS users, generates sendmail maps from DynamoDB
- `docker/shared/generate-config.sh` — scans DynamoDB, generates virtusertable, access maps, relay-domains, DKIM tables
- `docker/shared/reconfigure.sh` — live reconfiguration triggered by SNS/SQS when addresses change
- `docker/shared/sync-users.sh` — creates OS users from Cognito user pool
- `docker/templates/` — sendmail `.mc` templates with `__CERT_DOMAIN__` placeholders

## Code Style Guidelines

- **JavaScript/React**:
  - Function components with hooks
  - Import order: third-party libs, main components, utilities, styles
  - Error handling with try/catch blocks and explicit error messaging
  - Use camelCase for variables/functions, PascalCase for components
  - JSDoc comments for function documentation

- **Python**:
  - Function docstrings using triple quotes
  - Snake_case for variables and functions
  - Disable specific pylint warnings with inline comments when necessary
  - Import standard libs first, then custom modules

- **Terraform**:
  - Follow HashiCorp style conventions
  - Document modules and variables thoroughly
  - Group related resources in modules
  - Use locals for repeated values or complex expressions

- **Docker/Shell**:
  - `set -euo pipefail` in all scripts (a best-effort delivery-path side
    effect may drop `-e` with an in-file comment justifying it and explicit
    handling on every failure path; see docker/shared/push-enqueue.sh)
  - Structured logging with `[component]` prefixes
  - Environment variable validation at script entry
  - Comments explaining non-obvious configuration choices

## CHANGELOG

Use semantic versioning. Record changelog entries as **fragments**, not by editing `CHANGELOG.md` directly: add a file `changelog.d/<slug>.<category>.md` whose body is the entry exactly as it should appear (leading `- `, hard-wrapped, two-space continuation indent). `<category>` is one of `added`/`changed`/`deprecated`/`removed`/`fixed`/`security`. Do not create an `## [Unreleased]` section and do not pre-assign a version - the release collator (`scripts/collate-changelog.sh`, run by `promote.sh` / `make promote`) folds every pending fragment into a dated section at release time. **Every PR needs a fragment unless it changes only documentation** (Markdown files, `docs/`, LICENSE) - the changelog records engineering history (refactors, test/CI work, infra), not just user-facing notes - enforced by the `changelog-fragment` check (`changelog.yml`; release PRs and dependabot are exempt). Iterate on an unreleased change by editing its existing fragment in place, never by adding a second file, and don't narrate churn: a bug introduced and fixed within the same unreleased cycle nets no entry. See [`changelog.d/README.md`](changelog.d/README.md) and [`docs/releasing.md`](docs/releasing.md).

Don't repeat the category subheading word (or a close synonym) in the fragment text - the collator already prints it as an `### Added:`/`### Removed:`/etc. heading, so "Added a new UI element for X" reads as redundant under `### Added:`. Instead, lead with a bold noun-phrase summary followed by details: `- **New UI element for X.** <details>`. Same for `Removed`, `Deprecated`, `Changed`, `Fixed`, `Security`.

`deprecated` and `removed` are different events and never the same fragment. A `deprecated` fragment names something that still works and will be removed in a later release; the removal itself gets a `removed` fragment in the release that removes it. A `deprecated` fragment also needs its row in the Current deprecations table (see "Deprecations" under Development Process).

Any fragment describing a change to the **Apple clients** (`apple/Cabalmail`, `apple/CabalmailMac`, `apple/CabalmailWatch`, the notification-service and web-extension target directories, `apple/CabalmailKit/Sources`) **must** prefix its entry with `Apple:` - right after the leading `- ` and before the bold summary: `- Apple: **Threaded reader.** <details>`. This prefix scopes the entry into the TestFlight "What to Test" notes: `set-testflight-notes.py` keeps only `Apple:`-prefixed entries (stripping the prefix, since it's redundant in an Apple app) and drops the rest, so an Apple change without the prefix silently vanishes from the notes testers read. A PR that touches the Apple client sources fails the `apple-changelog.yml` gate unless it adds such a fragment; for non-user-facing Apple work (refactors, test-only, CI) the `no-changelog` PR label waives only the `Apple:` prefix, keeping the entry out of the TestFlight notes - the PR still needs an unprefixed fragment for the `changelog-fragment` check. Release PRs (`stage` -> `main`) are exempt from both client gates.

Likewise, a fragment describing a change to the **Android client** (the manifest, Kotlin, resources, and assets under `android/app/src/main` and `android/kit/src/main` - not the Play Console listing metadata under `app/src/main/play/` or the Play Store icon, which ship nothing to the app) **must** prefix its entry with `Android:` - and the headline must not then repeat "Android": `- Android: **Compose with on-the-fly From.** <details>`. The Android notes budget is far tighter than Apple's: Google Play caps release notes at **500 characters for the whole release**, so `play-release-notes.py` (run on the prod upload in `android.yml`) emits **only each `Android:` entry's bold headline** - never the body - after a "See CHANGELOG.md for details." lead line, grouped by category. Write the headline as the one line a tester reads on its own: a concrete noun-phrase, ~40 characters, phase numbers and internals in the body. All of a release's Android headlines share the 500-char budget; overrun drops whole trailing headlines with a CI warning, and `scripts/tests/test_play_release_notes.py` (run by `scripts-tests.yml` on any `changelog.d/**` change) fails the PR if the pending set no longer fits. `android-changelog.yml` gates Android-source PRs the same way `apple-changelog.yml` gates Apple ones; the `no-changelog` label likewise waives only the `Android:` prefix, not the fragment.

## Roadmap

See the [project wiki](https://github.com/cabalmail/cabal-infra/wiki) for the current roadmap.
