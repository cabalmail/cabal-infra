# Cabalmail Apple Client

Native iOS / iPadOS / visionOS / macOS / watchOS client for Cabalmail. The
original implementation plan is preserved at
[`docs/0.6.x/ios-client-plan.md`](0.6.x/ios-client-plan.md) for
historical context; this document describes the as-implemented state.

## Layout

```
apple/
  project.yml                # XcodeGen spec (generates Cabalmail.xcodeproj)
  Cabalmail.xcworkspace/     # Workspace referencing the generated project + kit package
  CabalmailUI/               # Shared app layer (views, view models, app state) as one
                             #   module, linked by both apps; see "Shared app layer" below
  Cabalmail/                 # iOS / iPadOS and visionOS app sources: entry point, App
                             #   Intents, Info.plists, entitlements, asset catalogs. Two
                             #   targets compile this folder — `Cabalmail` (iPhone / iPad)
                             #   and `CabalmailVision` (see "visionOS is its own target")
  CabalmailMac/              # Native macOS app target: entry point, menus, Settings
                             #   window, menu-bar extra, asset catalogs
  CabalmailWatch/            # Watch companion app (address management only),
                             #   embedded in the iOS product
  CabalmailKit/              # Shared Swift package — networking, models, auth, caching;
                             #   its second product, CabalmailShared, holds what the app
                             #   extensions share with the apps (see "Extension-shared
                             #   values" below)
```

## Bootstrap

The `.xcodeproj` is not committed. Generate it before opening the
workspace. The rich-text composer's marked + turndown bundles are also
not committed (see [Rich-text editor](#rich-text-editor-wkwebview-contenteditable--fetched-markedturndown))
— they materialize from `react/admin/node_modules/` via a sync script.
Run both before your first `swift test` or `xcodebuild`:

```sh
brew install xcodegen node    # one-time
cd apple
xcodegen generate
scripts/sync-vendored.sh      # fetches marked + turndown into CabalmailKit
open Cabalmail.xcworkspace
```

CI (`.github/workflows/apple.yml`) runs both steps before every
`xcodebuild` and `swift test` invocation, so contributors never need to
commit generated project files or vendored JS.

Re-run `scripts/sync-vendored.sh` any time `react/admin/package.json`
bumps the `marked` or `turndown` version (`swift test` will fail with a
missing-resource error if you skip it).

### Prerequisites for local builds

- **Xcode.app installed** (not just the Command Line Tools bundle). If you
  see `xcodebuild: error: tool 'xcodebuild' requires Xcode, but active
  developer directory '/Library/Developer/CommandLineTools' is a command
  line tools instance`, point `xcode-select` at your Xcode installation:
  ```sh
  sudo xcode-select -s /Applications/Xcode.app/Contents/Developer
  ```
- **Apple Developer Program membership.** Signed archives and TestFlight
  both require an enrolled team.
- **Repo not under an iCloud-synced directory.** iCloud writes
  `com.apple.FinderInfo` extended attributes mid-build, which
  `codesign` rejects with `resource fork, Finder information, or similar
  detritus not allowed`. Keep the checkout outside `~/Desktop` and
  `~/Documents` when those are synced, or clone to a path like `~/Code`.
- **Default DerivedData location.** Do not pass `-derivedDataPath` into
  the repo tree (for the same xattr reason). Omit the flag to use
  `~/Library/Developer/Xcode/DerivedData` instead.

## Verification

From `apple/` after `xcodegen generate`:

```sh
# 1. App builds for iOS (unsigned; signing is only needed for archive/upload)
xcodebuild -workspace Cabalmail.xcworkspace \
           -scheme Cabalmail \
           -destination 'generic/platform=iOS' \
           CODE_SIGNING_ALLOWED=NO \
           CODE_SIGNING_REQUIRED=NO \
           CODE_SIGN_IDENTITY="" \
           build

# 2. Kit package tests pass
swift test --package-path CabalmailKit

# 3. Launch in the simulator and see "Hello, Cabalmail".
#    Easiest path: open Cabalmail.xcworkspace in Xcode, pick the Cabalmail
#    scheme and any iPhone simulator your Xcode ships, and press ⌘R.
#
#    Headless equivalent (uses the default DerivedData location — do NOT
#    pass -derivedDataPath into the repo tree if the repo lives under an
#    iCloud-synced directory, or codesign will reject the .app with
#    "resource fork, Finder information, or similar detritus not allowed").
#    Pick any iPhone simulator name that exists in your `xcrun simctl list
#    devices` output:
SIM='iPhone 17 Pro'   # adjust to whatever your Xcode version ships

xcodebuild -workspace Cabalmail.xcworkspace \
           -scheme Cabalmail \
           -destination "platform=iOS Simulator,name=$SIM" \
           build

APP_PATH=$(xcodebuild -workspace Cabalmail.xcworkspace \
                      -scheme Cabalmail \
                      -destination "platform=iOS Simulator,name=$SIM" \
                      -showBuildSettings build 2>/dev/null \
           | awk '/ BUILT_PRODUCTS_DIR = /{print $3}')/Cabalmail.app
xcrun simctl boot "$SIM" 2>/dev/null || true
open -a Simulator
xcrun simctl install booted "$APP_PATH"
xcrun simctl launch booted com.cabalmail.Cabalmail
```

### Signing

`DEVELOPMENT_TEAM` is deliberately unset in `project.yml`. Three contexts:

| Context                             | How the team ID is supplied                                                                                                                                                            |
| ----------------------------------- | -------------------------------------------------------------------------------------------------------------------------------------------------------------------------------------- |
| Local (Xcode or `xcodebuild`)       | Copy `Local.xcconfig.example` → `Local.xcconfig` and fill in `DEVELOPMENT_TEAM`. Gitignored. `project.yml` references it via `configFiles`, so every target picks it up automatically. |
| Headless `build` without a team ID  | Pass `CODE_SIGNING_ALLOWED=NO` (see verification commands above)                                                                                                                       |
| Headless `archive` (CI upload jobs) | `xcodebuild ... DEVELOPMENT_TEAM=$APPLE_TEAM_ID archive`, team ID sourced from a GitHub secret. Command-line overrides beat the xcconfig, so CI doesn't need the file.                 |

Setup once:

```sh
cd apple
cp Local.xcconfig.example Local.xcconfig
# edit Local.xcconfig, set DEVELOPMENT_TEAM to your team ID
xcodegen generate
```

After that, plain `xcodebuild ... build` and `xcodebuild ... archive` both sign cleanly.

`Local.xcconfig` is also where a local build sets `CABALMAIL_CONTROL_DOMAIN`,
the control domain baked into the associated-domains entitlement so
password managers can match the app to the web app's saved login; CI
passes it on the archive command line. See
[password-autofill.md](password-autofill.md).

## Simulator testing and automation

Tooling for driving the full app in an iOS simulator — scripted
scenarios, agent-driven exploration, and reproducing bugs that only
surface in the real app.

### Sign-in-capable simulator build: `scripts/build-sim.sh`

```sh
cd apple
scripts/build-sim.sh            # build + install onto the booted simulator
scripts/build-sim.sh <UDID>     # ... onto a specific simulator
scripts/build-sim.sh -          # build only
```

The invocation it wraps is non-obvious, and getting it wrong produces an
app that *builds* but cannot sign in:

- It **omits** `CODE_SIGNING_ALLOWED=NO`. The CI build recipe strips
  entitlements, and sign-in then fails with keychain error `-34018`.
  Simulator ad-hoc signing (the default) is sufficient. Do not try to
  repair an unsigned build afterwards with `codesign --entitlements` —
  that produces launch denials.
- It **adds** `ENABLE_DEBUG_DYLIB=NO`, without which the notification
  service extension's preview-dylib link step fails on command-line
  builds.
- `ONLY_ACTIVE_ARCH=YES` keeps it quick.

From the repo root, `make apple-sim` does the whole cold start: it finds or
creates a simulator (default iPhone Duo, or `DEVICE="<device type>"`) on the
newest iOS runtime that supports it, boots it, opens the simulator window, runs
`build-sim.sh` against it, and launches the app. The simulator is named after
its device type and reused on later runs, so its keychain (and your sign-in)
persists. The wrapper is `scripts/run-sim.sh`; with no iOS runtime installed it
stops and names the install command (`xcodebuild -downloadPlatform iOS`).

### Driving the installed app: `Tools/SimDrive`

A small XCUITest command REPL. The host writes command files into an
exchange directory; the test executes each against the installed app and
writes a JSON result back. Because it runs inside XCUITest, it sees the
app's accessibility tree — the same interface VoiceOver uses — rather
than pixels.

```sh
cd apple/Tools/SimDrive
./simdrive start                          # boots the runner (blocks until ready)
./simdrive cmd launch                     # launch the app
./simdrive cmd tap id:folder.row.INBOX    # address controls by identifier
./simdrive cmd wait id:message.row.42 timeout:15
./simdrive cmd swiperow id:message.row.42 edge:trailing hold:2
./simdrive cmd dump                       # full accessibility tree
./simdrive stop
```

The full command grammar (`launch`, `activate`, `env`, `dump`, `sysdump`,
`sysapp`, `focus`, `tap`, `type`, `cmdv`, `orient`, `drag`, `swiperow`,
`pscroll`, `scroll`, `exists`, `wait`) is documented at the top of
`Tools/SimDrive/SimDriveUITests/SimDriveTests.swift`. Notes that keep
sessions out of known potholes:

- **Addressing controls.** App controls carry `accessibilityIdentifier`s
  in `area.control` form — `signin.username`, `mfa.verify`,
  `message.row.<uid>`, `folder.row.<path>`, `compose.subject`, and so
  on. Prefer `id:` queries over `text:` (label matching breaks when copy
  changes) and over `xy:` coordinates (which break on rotation and
  layout changes). When adding an identifier to a *row*, pair it with
  `.accessibilityElement(children: .contain)` — a bare identifier merges
  the row's subtree into one accessibility element, which hides revealed
  swipe buttons from both XCUITest and VoiceOver.
- **Message rows across folders.** A UID is unique only inside one
  folder, so a message row's identifier is `message.row.<uid>` in a
  folder list and `message.row.<folder>/<uid>` on the global search
  surface, whose results span folders (`MessageRowIdentifier`, #1991).
  `<folder>` is the row's own `/`-delimited path, so a search result in
  Sent is `message.row.Sent/316` and one in a nested folder is
  `message.row.Archive/2026/7`. A folder list's Unread / Flagged pills
  are searches narrowed to that list's folder and keep the bare form, a
  flag picked from the Flagged pill's menu included.
- **Secure fields.** A SwiftUI `SecureField` does not accept the
  keyboard assistant bar's Paste button, but does accept hardware Cmd-V.
  Seed the simulator pasteboard host-side and paste:

  ```sh
  printf %s "$PASSWORD" | ./simdrive pbcopy   # simctl pbcopy under the hood
  ./simdrive cmd tap id:signin.password
  ./simdrive cmd cmdv
  ```

  This keeps secrets out of the command files and the harness logs,
  which is the required handling.
- **Scrolling, and the visionOS restriction.** `scroll <query>
  dir:up|down` swipes *within* the element you name (`dir:down` reveals
  what is below it), which is the only scroll visionOS accepts: an
  application-anchored coordinate — what `drag from:… to:…` and `tap
  xy:…` use — fails there with `Failed to synthesize event: Received
  invalid scene ID (nil)` and takes the runner with it. Off-screen
  SwiftUI rows are `exists=false`, not merely unhittable, so no
  identifier reaches them until something scrolls them into existence.
  The element you name is only the gesture's anchor, so a section header
  is a perfectly good one.

  Say where you are going, not how far: `scroll <query> dir:down
  until:<query>` sweeps until the second element is on screen, up to a
  budget of eight sweeps. That is what a recorded recipe wants, and
  `amount:` cannot express it. A synthesized press-and-drag always
  flicks, so one sweep moves roughly 270 points of content on an
  874-point window whatever the arithmetic asked for and every `amount:`
  below about 0.3 is the same command; and the `amount:` path stops
  measuring when the element you named scrolls out of the tree, which is
  the usual case, so the same request travels a different distance
  depending on an anchor chosen for unrelated reasons. `until:` has to
  come last — the rest of the line is its query, which is how a label
  with spaces gets through.
- **Touch and trackpad are different input.** `drag` and `swiperow`
  synthesize touches; `pscroll` synthesizes pointer scrolling, which is
  what a trackpad's two-finger swipe sends on iPadOS. UIKit routes the two
  differently, so a control can answer one and ignore the other: the
  iPadOS 27 message-list swipe did exactly that until it gained a
  trackpad path of its own. Check both when changing anything a row
  swipe depends on.
- **Gestures hold the runner's main thread.** A swipe reveal cannot be
  observed from inside the runner mid-gesture. Use `drag ... hold:<s>`
  or `swiperow ... hold:<s>` and screenshot from *outside* during the
  hold (`xcrun simctl io <udid> screenshot out.png`).
- **First-run interruptions.** On a fresh simulator, expect an iPadOS
  "Copy and Paste" keyboard education overlay covering the form, and a
  "Save Password?" alert after sign-in (dismiss with `Not Now`). Script
  their dismissal (`tap text:Not Now`) or pre-seed the simulator before
  measuring anything.
- **UI the app does not own needs `sys` queries.** Permission alerts,
  AutoFill sheets, edit menus and the visionOS keyboard can live in a
  system process rather than the app's hierarchy — and when they do, an
  app-scoped query reports them absent while the app underneath stays
  inert until they are answered, so a `tap`/`type` that "succeeds" and
  changes nothing is the signature. Which UI lands where is not worth
  predicting: try `text:`/`id:` first, and when the element is missing
  but visible on a screenshot, re-run the query with the `sysid:` /
  `systext:` prefix. `sysdump` shows the system-side tree.
  The hosting process is probed, not assumed, because it differs by
  platform: iOS and iPadOS have `com.apple.springboard`, while visionOS
  has no SpringBoard at all and splits the shell across
  `com.apple.Reality*` processes. Every result reports which one
  answered (`tapped systext:Allow in com.apple.RealityNotifications`);
  `sysapp <bundleid>` pins one when a host is not on the candidate list.
- **MFA makes fresh simulators expensive.** Simulator keychains do not
  transfer between devices or runtimes, so every new simulator costs a
  full manual sign-in. Signed-in state *does* persist across reinstalls
  of the same bundle id on the same simulator — keep one designated
  signed-in simulator per runtime and record which.

### The iPhone Duo simulator

The Duo simulator ships with Xcode 27.1 and later. It runs on the iOS
27.1 runtime, which supports no other device type, and its device type
is installed machine-wide, so every Xcode from 27.1 on lists it.

- **Headless, it stays closed.** A booted Duo sits in its closed posture,
  on the outer display (466 x 678 pt, compact width, regular height, its
  bars in a strip at the side). Neither `simctl` nor SimDrive has a
  posture command, and `simctl io screenshot` only ever returns the outer
  display. Everything in this section past the closed display needs the
  simulator UI.
- **Folding takes Device Hub.** Xcode 27.1 has no `Simulator.app`; the
  simulator UI is `Xcode.app/Contents/Applications/DeviceHub.app`. Open it
  on a booted device with `open -a <that path> --args -CurrentDeviceUDID
  <udid>`. The posture buttons are the device icons at the right of the
  canvas's bottom bar: **Closed** (0 degrees), **Book** (130 degrees,
  the fold active) and **Open** (180 degrees, flat), with a hinge slider
  for other angles. There is no laptop or tent preset: for laptop pose,
  rotate the opened device with the bar's rotate control, then press
  Book. Device Hub has no accessibility tree, so scripted clicks go by
  screen coordinates. Screenshots and recordings of a freshly booted Duo
  can be black for a few minutes, and accessibility tools cannot read its
  content in Device Hub.
- **The software keyboard is off by default.** With Device > Keyboard >
  Simulate Hardware Keyboard checked, the software keyboard never
  appears. Uncheck it to see the keyboard in book or laptop pose, or use
  ⌥⌘K to toggle it for one field, and check it again afterwards.
- **What the simulator cannot settle.** Every reading taken in it may
  differ on hardware. Note as provisional anything that depends on the
  software keyboard or on a true laptop angle (the Book preset on a
  rotated device is 130 degrees, not 90), and anything about tent pose,
  StandBy or Split View halves.
- **Sizes, measured on Xcode 27.1:** the inner display is 951 x 669 pt
  (669 x 951 turned upright), regular in both size classes in every
  orientation. A book or laptop fold is a 40 pt division region around
  the crease at 475.5 pt, which turns active 0.05 to 0.4 s after the
  hinge comes to rest and drops out while it moves.

## Apple Developer account setup

This is the one-time manual setup required to enable CI uploads to
TestFlight. Run through it in order once per team. Individual substeps
are expanded in the sections further down.

1. **Enroll the team** at
   [developer.apple.com](https://developer.apple.com/programs/) if it
   isn't already. Confirm your 10-character **Team ID** at
   [Membership details](https://developer.apple.com/account); this
   becomes the `APPLE_TEAM_ID` secret.
2. **Create the Apple Distribution certificate.** Xcode → Settings →
   Accounts → select your Apple ID and team → Manage Certificates… →
   **+ → Apple Distribution**. See [Exporting the distribution
   certificate](#exporting-the-distribution-certificate) for the export
   flow that produces `APPLE_DISTRIBUTION_CERT_P12` /
   `APPLE_DISTRIBUTION_CERT_PASSWORD`.
3. **(macOS only) Create a Mac Installer Distribution certificate.** The
   `.pkg` that wraps the `.app` at Mac App Store submission time needs
   its own cert — `Apple Distribution` signs the `.app`, Mac Installer
   Distribution signs the `.pkg`. See [Exporting the Mac Installer
   certificate](#exporting-the-mac-installer-certificate).
4. **Register the App Group and bundle identifiers** in the Developer
   portal at [developer.apple.com](https://developer.apple.com/account) →
   Certificates, Identifiers & Profiles → **Identifiers** → **+**.

   First the App Group (the shared container the push Notification
   Service Extension reads; select **App Groups** on the + screen):
   - `group.com.cabalmail.Cabalmail` (description: `Cabalmail`)

   Then the App IDs, with the capabilities each one needs checked at
   registration time (capabilities added later invalidate any profiles
   already issued against the App ID).

   **The macOS profile trap.** The current portal registers every new
   App ID as platform-universal (`iOS, iPadOS, macOS, ...`) and offers
   no platform choice anywhere — not at registration, not in the
   profile flow — and a profile generated through the portal UI
   against a universal App ID comes out **iOS-family only**
   (`Platform: iOS, xrOS, visionOS`, no `OSX`), which a macOS target
   rejects at archive time ("has platforms iOS..., which does not
   match the current platform macOS"). Profiles for macOS targets on
   universal App IDs must instead be minted through the App Store
   Connect API, where the profile type is explicit —
   [`scripts/make-mac-profile.py`](../scripts/make-mac-profile.py)
   does it in one call using the same ASC API key CI uploads with
   (which is why that `.p8` must be kept at hand; see
   [Creating the App Store Connect API key](#creating-the-app-store-connect-api-key)).
   Verify any mac profile before uploading its secret:
   `security cms -D -i <file> | plutil -p - | grep -A6 Platform`
   must list `OSX` — the download's file extension is not a reliable
   signal.

   | App ID | Description | Capabilities |
   |---|---|---|
   | `com.cabalmail.Cabalmail` | `Cabalmail` | **Push Notifications**; **App Groups** (configure → tick `group.com.cabalmail.Cabalmail`); **Associated Domains** (Password AutoFill, see [password-autofill.md](password-autofill.md)) |
   | `com.cabalmail.Cabalmail.NotificationService` | `Cabalmail Notification Service` | **App Groups** (same group). Not Push Notifications — the extension never registers for push itself; it only reads the shared containers |
   | `com.cabalmail.Cabalmail.watchkitapp` | `Cabalmail Watch` | none |
   | `com.cabalmail.CabalmailMac` | `Cabalmail Mac` | **Push Notifications**; **App Groups** (same group); **Associated Domains** |
   | `com.cabalmail.CabalmailMac.NotificationService` | `Cabalmail Mac Notification Service` | **App Groups** (same group), same rationale as the iOS extension |

   Keychain sharing (the app and the extension share a keychain access
   group) needs no portal capability — profiles honor the
   `keychain-access-groups` entitlement for any team-prefixed group
   automatically.

   The APNs **authentication key** that the server's `push_dispatch`
   Lambda signs with is a separate, CI-unrelated credential (Keys →
   **+**, no role, one per team covers every app); see
   [docs/push-notifications.md](push-notifications.md) for
   creating and seeding it.

   CI uses **manual code signing**, so App IDs must exist before you
   create the matching provisioning profiles in the next step.
5. **Create the provisioning profiles** for each App ID. See
   [Creating provisioning profiles](#creating-provisioning-profiles) —
   produces the `IOS_APP_STORE_PROFILE` / `IOS_NSE_APP_STORE_PROFILE` /
   `WATCHOS_APP_STORE_PROFILE` / `MAC_APP_STORE_PROFILE` / (optional)
   `MAC_DEVID_PROFILE` secrets.
6. **Create an App Store Connect API key** with the **App Manager** role. See
   [Creating the App Store Connect API key](#creating-the-app-store-connect-api-key)
   — produces the `APP_STORE_CONNECT_API_KEY_ID` /
   `APP_STORE_CONNECT_API_ISSUER_ID` / `APP_STORE_CONNECT_API_KEY_P8`
   triple.
7. **Create two App Store Connect app records** at
   [appstoreconnect.apple.com](https://appstoreconnect.apple.com) → Apps
   → **+** → New App:

   | Record | Platforms to tick | Bundle ID | Name |
   |---|---|---|---|
   | iOS / iPadOS / visionOS app | iOS ✓, visionOS ✓ | `com.cabalmail.Cabalmail` | Cabalmail |
   | macOS app | macOS ✓ | `com.cabalmail.CabalmailMac` | Cabalmail Mac |

   SKU can be anything (e.g. `cabalmail-ios`, `cabalmail-mac`); it's
   never shown publicly. Primary language English (U.S.) or whichever
   fits.

   The "Cabalmail Mac" name is deliberate: App Store Connect requires
   each record's name to be unique across your account, so the macOS
   app can't reuse the iOS app's "Cabalmail" listing. The mismatch is
   confined to App Store Connect and TestFlight metadata — the
   installed macOS app overrides `CFBundleName` and `PRODUCT_NAME`
   back to `Cabalmail` (see `apple/project.yml`), so the menu bar and
   the `.app` bundle on disk both read "Cabalmail". Don't try to
   rename the App Store Connect record to "Cabalmail" to "fix" the
   apparent inconsistency; Apple will reject the name as conflicting.

   Without these records, CI uploads land in App Store Connect but
   aren't attached to anything visible and you cannot distribute the
   build.
8. **Populate the GitHub secrets** listed in the next section.
9. **Create the TestFlight internal groups CI distributes to.** On
   **each** app record (iOS and macOS), create two internal testing
   groups named exactly **`stage`** and **`prod`** (lowercase — the
   `testflight-assign` job looks the group up by name):
   - App Store Connect → your app → **TestFlight** tab → **Internal
     Testing** → **+**.
   - Add your Apple ID (with an App Store Connect role) as a tester to
     the groups you want builds offered on.
   - Leave **"Enable automatic distribution" unchecked** in the
     creation dialog. CI attaches each uploaded build to the group
     matching its branch (`stage` pushes → `stage`, `main` → `prod`)
     via the App Store Connect API (`assign-testflight-group.py`), and
     fails that platform's `testflight-assign` leg if the attach doesn't
     succeed. Automatic distribution would give every group every build,
     erasing the branch routing — and the API refuses explicit attaches
     to such groups, so the assign step would fail. The explicit attach
     exists to replace it, not to supplement it.
   - The distribution mode is **immutable after creation** — the
     checkbox exists only in the create dialog, and the group Settings
     tab merely displays the resulting "Build Distribution" state. To
     convert an existing automatic group: rename it aside (Settings →
     Edit Name), create a fresh group under the canonical name with the
     checkbox unchecked, re-add the testers, attach the latest build by
     hand so access continues, then delete the renamed group.
   - Install the **TestFlight** app on the target device, sign in, and
     accept the invite.

   Internal groups hold up to 100 team members and do not require Apple
   Beta Review. External groups (invite-by-email, up to 10,000 testers)
   would be the next step before an App Store launch.

## GitHub secrets for CI

The test and build jobs in `.github/workflows/apple.yml` (`kit-test`,
`app-test`, `ios-app-test`, `app-build`) run unsigned
(`CODE_SIGNING_ALLOWED=NO`) and require **no** secrets — PRs from any
branch get green CI out of the box.

The `upload-ios` and `upload-mac` jobs sign and push to TestFlight using
**manual code signing**: no `-allowProvisioningUpdates`, no auto-creation of
Development or Distribution certificates from the runner. The archive
grabs the provisioning profile out of a pre-installed file identified by
its UUID. One cost: you register the profile once and supply it as a
secret. One benefit: Apple's per-team certificate cap (2 Development /
3 Distribution) can't fail the build the way it does under
auto-provisioning.

The jobs are gated on the secrets below. `upload-ios` skips cleanly if
any of its required secrets are absent, naming the specific missing
secret(s) in the workflow summary. `upload-mac` **fails** in the same
situation — missing Mac signing secrets on a `main` / `stage` push is
treated as a release regression rather than an opt-in skip. Secrets may
be set at the repository level or per-environment (Settings →
Environments → `stage` / `prod`).

**Required (both jobs):**

| Secret | What it is | Where to get it |
|---|---|---|
| `APPLE_TEAM_ID` | 10-character Apple Developer team ID | [developer.apple.com](https://developer.apple.com/account) → Membership details. If you belong to multiple teams, make sure you're viewing the right one. |
| `APPLE_DISTRIBUTION_CERT_P12` | base64 of your Apple Distribution `.p12` | See [Exporting the distribution certificate](#exporting-the-distribution-certificate) below |
| `APPLE_DISTRIBUTION_CERT_PASSWORD` | Password you set when exporting the `.p12` | GitHub does not accept empty secrets, so the export password must be non-empty |
| `APP_STORE_CONNECT_API_KEY_ID` | ~10-character key ID (e.g. `ABC123DEF4`) | App Store Connect → Users and Access → Integrations → Keys |
| `APP_STORE_CONNECT_API_ISSUER_ID` | UUID shown next to "Issuer ID" on the same page | — |
| `APP_STORE_CONNECT_API_KEY_P8` | base64 of the `.p8` key file | See [Creating the App Store Connect API key](#creating-the-app-store-connect-api-key) below |

**Required (iOS job only):**

| Secret | What it is |
|---|---|
| `IOS_APP_STORE_PROFILE` | base64 of the `.mobileprovision` for `com.cabalmail.Cabalmail` (App Store distribution). See [Creating provisioning profiles](#creating-provisioning-profiles) below. One profile covers both the iOS and visionOS upload legs — modern App Store profiles list both platforms. |
| `WATCHOS_APP_STORE_PROFILE` | base64 of the `.mobileprovision` for `com.cabalmail.Cabalmail.watchkitapp` (App Store distribution). The iOS archive embeds the watch app, so the iOS upload leg skips (with a warning) until this secret exists; the visionOS leg is unaffected. |
| `IOS_NSE_APP_STORE_PROFILE` | base64 of the `.mobileprovision` for `com.cabalmail.Cabalmail.NotificationService` (App Store distribution), the push Notification Service Extension embedded in the iOS archive. Gates **both** the iOS and visionOS upload legs: the push entitlements live on the shared app target, so every leg's archive needs profiles issued against the capability-bearing App ID — this secret doubles as the "push signing assets are ready" sentinel, and both legs skip (with a warning) until it exists. |

**Required (macOS job only):**

| Secret | What it is |
|---|---|
| `MAC_APP_STORE_PROFILE` | base64 of the `.provisionprofile` for `com.cabalmail.CabalmailMac` (App Store distribution). |
| `MAC_NSE_APP_STORE_PROFILE` | base64 of the `.provisionprofile` for `com.cabalmail.CabalmailMac.NotificationService` (App Store distribution), the push Notification Service Extension embedded in the macOS archive. The macOS upload leg skips (with a warning) until this secret exists — it doubles as the "macOS push signing assets are ready" sentinel. |
| `MAC_INSTALLER_CERT_P12` | base64 of a **Mac Installer Distribution** `.p12`. The outer `.pkg` that wraps the macOS `.app` is signed with this cert (distinct from `Apple Distribution`, which signs the `.app` bundle itself). See [Exporting the Mac Installer certificate](#exporting-the-mac-installer-certificate). |
| `MAC_INSTALLER_CERT_PASSWORD` | Password used when exporting the `.p12`. Must be non-empty. |

**Optional (macOS notarized `.app` artifact):**

| Secret | What it is |
|---|---|
| `DEVELOPER_ID_CERT_P12` | base64 of your **Developer ID Application** `.p12` (different cert type from Apple Distribution) |
| `DEVELOPER_ID_CERT_PASSWORD` | Password you set when exporting the `.p12` |
| `MAC_DEVID_PROFILE` | base64 of the `.provisionprofile` for `com.cabalmail.CabalmailMac` (Developer ID distribution). All three Developer-ID secrets (cert + this + the NSE profile below) must be set to produce the notarized artifact; missing any one and the job completes after the TestFlight upload and skips notarization. |
| `MAC_NSE_DEVID_PROFILE` | base64 of the `.provisionprofile` for `com.cabalmail.CabalmailMac.NotificationService` (Developer ID distribution) — the embedded extension needs its own profile under the developer-id export method. |

The App Store Connect API key triple (`KEY_ID` + `ISSUER_ID` + `P8`) is used
for `altool` uploads and macOS `notarytool` submission. Under manual signing
`xcodebuild` itself no longer needs the key at archive time, but the other
callers still do.

See [Creating provisioning profiles](#creating-provisioning-profiles) for
the one-time setup and [Optional: Developer ID certificate for notarized
artifacts](#optional-developer-id-certificate-for-notarized-artifacts) for
the Developer ID flow.

### Exporting the distribution certificate

You need an **Apple Distribution** certificate that belongs to the same team as
`APPLE_TEAM_ID`. A development certificate or a certificate from a different
team will not work for TestFlight.

1. Open **Keychain Access** (⌘+Space → type `Keychain Access`, or Applications
   → Utilities → Keychain Access).
2. In the sidebar, select the **login** keychain and the **My Certificates**
   category.
3. Look for an entry named `Apple Distribution: Your Name (TEAMID)` where
   `TEAMID` matches `APPLE_TEAM_ID`.
   - If you only see `Apple Development: …` or `iPhone Developer: …`, or the
     TEAMID is wrong, you need to create a new one. In Xcode: **Xcode → Settings
     → Accounts**, select your Apple ID and the correct team, click **Manage
     Certificates…**, then **+** → **Apple Distribution**. The new cert lands
     in the login keychain automatically.
4. Right-click the cert → **Export "Apple Distribution…"**, save as `.p12`.
5. When prompted, enter a non-empty password you'll remember (or
   `openssl rand -base64 24 | pbcopy` and keep it on the clipboard).
6. Authenticate with your macOS login password when Keychain asks.
7. Encode and copy:
   ```sh
   base64 -i ~/Desktop/cabalmail-dist.p12 | pbcopy
   ```
   Paste into `APPLE_DISTRIBUTION_CERT_P12`. Put the export password into
   `APPLE_DISTRIBUTION_CERT_PASSWORD`.
8. Delete the `.p12` when done — it contains your private key:
   ```sh
   rm ~/Desktop/cabalmail-dist.p12
   ```

### Exporting the Mac Installer certificate

The Mac App Store wraps every `.app` in a `.pkg`, and Apple requires the
outer `.pkg` to be signed with a separate **Mac Installer Distribution**
certificate (a.k.a. `3rd Party Mac Developer Installer` — Keychain and
portal use different names for the same cert type). Distinct from the
`Apple Distribution` cert used to sign the `.app` itself. Skip this
section if you only ship iOS.

1. **Create the cert** at
   [developer.apple.com → Certificates → + → Mac Installer Distribution](https://developer.apple.com/account/resources/certificates/add):
   - Generate a CSR in Keychain Access (**Keychain Access → Certificate
     Assistant → Request a Certificate From a Certificate Authority…** →
     enter your email, pick **Saved to disk**, **Continue**).
   - Upload the CSR, download the returned `.cer`, double-click it so
     Keychain Access imports it and links it to the private key.
2. **Export from Keychain Access** exactly like the Apple Distribution
   cert — right-click the cert (labelled
   `3rd Party Mac Developer Installer: Your Name (TEAMID)` on modern
   macOS, or `Mac Installer Distribution: …` on older installs —
   functionally identical), **Export "…"**, save as `.p12`, non-empty
   password.
3. **Encode and set the secrets:**
   ```sh
   base64 -i ~/Desktop/cabalmail-installer.p12 | pbcopy
   ```
   Paste into `MAC_INSTALLER_CERT_P12`. Password into
   `MAC_INSTALLER_CERT_PASSWORD`.
4. **Delete the `.p12`:**
   ```sh
   rm ~/Desktop/cabalmail-installer.p12
   ```

### Creating provisioning profiles

CI signs every archive with a provisioning profile you created ahead of
time. Three profiles are needed at most — iOS App Store, macOS App Store,
macOS Developer ID — and each lives in App Store Connect referencing the
distribution cert you just exported. Recreate them whenever the cert rolls
(typically once a year); otherwise nothing to do.

1. **Register the App Group and App IDs** (one-time) at
   [developer.apple.com → Identifiers](https://developer.apple.com/account/resources/identifiers/list)
   → **+**, if you haven't already — with the capabilities listed in
   step 4 of [Signing prerequisites](#signing-prerequisites):
   - App Group `group.com.cabalmail.Cabalmail`
   - `com.cabalmail.Cabalmail` (App IDs → iOS, tvOS, watchOS, visionOS)
     — Push Notifications + App Groups + Associated Domains
   - `com.cabalmail.Cabalmail.NotificationService` (App IDs → iOS, tvOS,
     watchOS, visionOS) — App Groups only; the push Notification Service
     Extension embedded in the iOS archive
   - `com.cabalmail.Cabalmail.watchkitapp` (App IDs → iOS, tvOS, watchOS,
     visionOS) — the embedded watch companion app
   - `com.cabalmail.CabalmailMac` — Push Notifications + App Groups +
     Associated Domains
   - `com.cabalmail.CabalmailMac.NotificationService` — App Groups
     only; the push Notification Service Extension embedded in the
     macOS archive

   For the two Mac App IDs, create the profiles with
   [`scripts/make-mac-profile.py`](../scripts/make-mac-profile.py)
   rather than the portal UI — the portal cannot produce a
   macOS-platform profile for a universal App ID (see the macOS
   profile trap in [Signing prerequisites](#signing-prerequisites)),
   e.g.:

   ```sh
   ASC_KEY_ID=... ASC_ISSUER_ID=... ASC_KEY_P8=~/keys/AuthKey_....p8 \
   python3 scripts/make-mac-profile.py \
     com.cabalmail.CabalmailMac.NotificationService \
     "Cabalmail macOS NSE App Store"
   ```

   The script writes the `.provisionprofile`, prints the exact base64
   for the GitHub secret, and names the `security cms` platform check
   to run first. API-minted profiles appear in the portal's Profiles
   list afterwards and are manageable there like any other.

   Capabilities must be on the App ID **before** its profiles are
   created: editing an App ID's capabilities flips every existing
   profile for it to **Invalid**, and each must then be re-issued
   (click the profile → Edit → Save/Generate → Download) and its
   GitHub secret refreshed. Profiles for *other* App IDs are
   unaffected.

2. **Create the profiles** at
   [developer.apple.com → Profiles](https://developer.apple.com/account/resources/profiles/list)
   → **+**:

   | Profile | Distribution type | App ID | Certificate | Filename extension |
   |---|---|---|---|---|
   | Cabalmail iOS App Store | App Store | `com.cabalmail.Cabalmail` | Apple Distribution | `.mobileprovision` |
   | Cabalmail NSE App Store | App Store | `com.cabalmail.Cabalmail.NotificationService` | Apple Distribution | `.mobileprovision` |
   | Cabalmail Watch App Store | App Store | `com.cabalmail.Cabalmail.watchkitapp` | Apple Distribution | `.mobileprovision` |
   | Cabalmail macOS App Store | App Store | `com.cabalmail.CabalmailMac` | Apple Distribution | `.provisionprofile` |
   | Cabalmail macOS NSE App Store | App Store | `com.cabalmail.CabalmailMac.NotificationService` | Apple Distribution | `.provisionprofile` |
   | Cabalmail macOS Developer ID *(optional)* | Developer ID | `com.cabalmail.CabalmailMac` | Developer ID Application | `.provisionprofile` |
   | Cabalmail macOS NSE Developer ID *(optional)* | Developer ID | `com.cabalmail.CabalmailMac.NotificationService` | Developer ID Application | `.provisionprofile` |

   Profile names are arbitrary — CI matches by the UUID embedded in the
   file, not the name. All profiles share the same Apple Distribution
   certificate. Create the four macOS rows with
   `scripts/make-mac-profile.py` (pass `MAC_APP_DIRECT` as the third
   argument for the Developer ID variants), not the portal UI — see
   the macOS profile trap above.

3. **Download each profile** (click the profile → **Download**; the
   script already wrote the mac ones locally and printed their base64).

4. **Base64-encode each** and paste into the matching GitHub secret:
   ```sh
   base64 -i "Cabalmail_iOS_App_Store.mobileprovision" | tr -d '\n' | pbcopy
   ```
   | Downloaded file | GitHub secret |
   |---|---|
   | iOS `.mobileprovision` | `IOS_APP_STORE_PROFILE` |
   | NSE `.mobileprovision` | `IOS_NSE_APP_STORE_PROFILE` |
   | Watch `.mobileprovision` | `WATCHOS_APP_STORE_PROFILE` |
   | macOS App Store `.provisionprofile` | `MAC_APP_STORE_PROFILE` |
   | macOS NSE App Store `.provisionprofile` | `MAC_NSE_APP_STORE_PROFILE` |
   | macOS Developer ID `.provisionprofile` | `MAC_DEVID_PROFILE` |
   | macOS NSE Developer ID `.provisionprofile` | `MAC_NSE_DEVID_PROFILE` |

   Stray whitespace — a trailing newline from the paste, or a `base64`
   build that wraps its output — is harmless: the workflow strips all
   whitespace before decoding, and the very next step fails loudly if
   the decoded bytes aren't a valid signed profile.

5. **Delete the downloaded files** — they embed the team's distribution
   cert public key and the App ID's capabilities, and can be re-created
   from the portal if you need them again.

### Creating the App Store Connect API key

1. App Store Connect → **Users and Access** → **Integrations** tab → **Keys**.
2. Click the **+** to generate a new key.
3. Name it something descriptive (e.g. `Cabalmail CI`). Role: **App Manager**.
   App Manager covers everything CI needs — TestFlight upload,
   notarization, and the profile-creation API that
   `scripts/make-mac-profile.py` calls to mint macOS profiles.
   **Keep the downloaded `.p8` somewhere durable** (a password
   manager, not just the GitHub secret): Apple only lets you download
   it once, and you will need it locally again every time a macOS
   profile has to be re-minted — capability changes invalidate
   profiles, and the portal UI cannot recreate the macOS ones.
4. Copy the **Issuer ID** (top of the page) → `APP_STORE_CONNECT_API_ISSUER_ID`.
5. Copy the **Key ID** (shown in the row for the new key) →
   `APP_STORE_CONNECT_API_KEY_ID`.
6. Click **Download API Key**. **This is your only chance** — if you close the
   page without downloading, you have to revoke the key and create a new one.
7. Encode and copy. Use `tr -d '\n'` to strip the line wrapping macOS's
   `base64` adds at 76 chars; GitHub secrets can mangle whitespace in
   multiline values and CI's decode step is stricter as a result:
   ```sh
   base64 -i AuthKey_XXXXXXXXXX.p8 | tr -d '\n' | pbcopy
   ```
   Paste into `APP_STORE_CONNECT_API_KEY_P8`.
8. Delete the `.p8` — it grants broad write access to your App Store Connect
   account:
   ```sh
   rm AuthKey_XXXXXXXXXX.p8
   ```

### Optional: Developer ID certificate for notarized artifacts

Only needed if you want `upload-mac` to produce a notarized `.app.zip`
workflow artifact for distribution outside the App Store / TestFlight.
Without these secrets, `upload-mac` completes successfully after the
TestFlight upload and skips the notarization steps.

1. Xcode → Settings → Accounts → select your Apple ID and team →
   Manage Certificates… → **+ → Developer ID Application**. (This is a
   different cert type from Apple Distribution — you need both.)
2. Export the new certificate from Keychain Access the same way as the
   distribution cert (see [Exporting the distribution
   certificate](#exporting-the-distribution-certificate)), set a
   non-empty password, encode with `base64 -i cert.p12 | tr -d '\n' |
   pbcopy`.
3. Set `DEVELOPER_ID_CERT_P12` and `DEVELOPER_ID_CERT_PASSWORD`.

## CI workflow

`.github/workflows/apple.yml` runs on PRs that touch `apple/**` or its
own CI files, on pushes to `main` and `stage` that do, and on
`workflow_dispatch`. Its jobs:

| Job | Runs when | What it does |
|---|---|---|
| `promotion-verdict` | Pushes to `main` | `.github/scripts/apple-promotion-verdict.py`: reports the push as already tested when it is a merge whose tree is the stage tip's and the release PR's run on that tip passed every test leg. Anything it cannot show, an API error included, reports untested |
| `kit-test` | Every run but a `main` push reported tested | SwiftLint and the platform-conditionals check (macOS leg only), then `xcodebuild test` on the CabalmailKit package (scheme `CabalmailKit-Package`) on macOS and iOS, and on visionOS too except on a PR into a branch other than `main` |
| `app-test` | Same | The `CabalmailMacTests` app-layer suite, hosted by `CabalmailMac` |
| `ios-app-test` | Same | The `CabalmailiOSTests` app-layer suite, hosted by the iOS app on a simulator |
| `ios-duo-test` | `stage` pushes, `workflow_dispatch`, and PRs whose branch name contains `duo` | The same suite on an iPhone Duo simulator (closed), the one leg that runs code behind `#available(iOS 27.1, *)`. Required where it runs: in `apple-gate`'s and `approval`'s `needs`, which take its skip elsewhere as a pass (see [iPhone Duo](#iphone-duo-the-fold-and-the-side-strip)). It needs the runner image's iOS 27.1 runtime; if an image drops it, put `continue-on-error: true` back on the job until one is restored |
| `app-build` | PRs, and `workflow_dispatch` from a branch other than `main` or `stage` | Unsigned `xcodebuild build`: `CabalmailVision` (visionOS) and `CabalmailWatch` (watchOS) on a PR, where the two test suites already build the iOS and Mac apps; all four schemes, adding `Cabalmail` (iOS) and `CabalmailMac` (macOS), from another branch. Skipped on `main` and `stage` runs, whose upload archives are the device builds |
| `apple-gate` | Every run | The one check that sums up the test and build jobs above |
| `approval` | Every run but a PR's | The `gate-*` environment in front of the uploads, after the three test jobs pass and `ios-duo-test` passes or is skipped, or straight after `promotion-verdict` on a `main` push it reports tested |
| `upload-ios` | `main` and `stage` runs, with the iOS signing secrets configured | Manual-signed archives of `Cabalmail` (iOS, embedding the watch app) and `CabalmailVision` (visionOS) → TestFlight upload → hand the build number to `testflight-assign` |
| `upload-mac` | `main` and `stage` runs, with the Mac signing secrets configured | Manual-signed App Store `.pkg` → TestFlight upload → hand the build number to `testflight-assign`, plus (optional) a Developer ID export → `notarytool submit --wait` → `stapler staple` → uploaded as a workflow artifact |
| `testflight-assign` | `main` and `stage` runs, after the upload jobs | One Ubuntu leg per platform: waits for App Store Connect to ingest the build the upload leg handed it, attaches it to the branch's internal test group, and on `main` sets the build's "What to Test" notes. The waiting runs here rather than on the macOS runner that uploaded |

Both upload jobs no-op, with a workflow warning, when their required
secrets are missing. Because `app-build` skips `main` and `stage` runs,
such a run then builds nothing for a device. Build and test jobs never
require secrets.

`kit-test`'s two simulator legs run their test command through
`.github/scripts/xcodebuild-test.sh --retry-hung-runner`, which runs it a
second time in one case only: xcodebuild failed with "The test runner hung
before establishing connection" for the bare `xctest` runner, and its raw
log shows no test suite or test case starting
(`.github/scripts/runner-hung-before-tests.py` decides). That failure comes
from the simulator, not the code: xcodebuild boots a new device only when
testing starts, the first boot keeps the three-core runner saturated for
minutes, and the runner's connection to the device is sometimes refused
three times running. The second run uses the same device, which is booted
by then. It is never run a third time, a failed test is never run again,
and a run that retried carries a "Test runner never connected" warning
annotation, so the retries can be counted. Don't boot the device ahead of
the build to avoid this: the build then runs under the same load and takes
4 to 15 minutes in place of one.

Manual signing installs a pre-created provisioning profile from a GitHub
secret via `.github/actions/install-provisioning-profile` (a small
composite action) and passes the profile's UUID to `xcodebuild` as
`PROVISIONING_PROFILE_SPECIFIER`. No `-allowProvisioningUpdates`, no
auto-provisioning, no Apple Development cert creation from the runner.
See the [GitHub secrets for CI](#github-secrets-for-ci) section above for
how to supply each profile.

Pinned Xcode version lives in the `XCODE_VERSION` env var at the top of the
workflow; bump it in lockstep with the deployment targets in `project.yml`
and `CabalmailKit/Package.swift`.

## Installing a build from TestFlight

After a successful CI upload and App Store Connect processing (5–30 min),
the build appears in your app's **Builds** list, and the
`testflight-assign` job attaches it to the internal group matching the branch it was built from
(`stage` pushes → the `stage` group, `main` → `prod`) — see the group
setup in [Apple Developer account setup](#apple-developer-account-setup).
To install one:

1. On your device, install the **TestFlight** app from the App Store.
2. Sign in with the Apple ID that is a member of the group and accept
   the invite from the TestFlight inbox. The build installs like any
   App Store app, with a small yellow dot marking it as a beta.

macOS follows the same flow using the macOS TestFlight app (install
from the Mac App Store). If a build you expected never shows up, check
that platform's **Assign <platform> build to TestFlight group** job —
it fails (with the build number in the error) when the build could not
be attached, and the fallback is attaching that build by hand from the
group's **Builds** tab.

## Setting Cabalmail as the default mail handler

Cabalmail registers as a `mailto:` handler on both iOS and macOS, but
selecting it as the system default is a one-time user action — the OS
does not let an app elect itself.

**macOS** works out of the box. Register the scheme (already done by
`CFBundleURLTypes` in `project.yml`) and the app shows up in System
Settings → Desktop & Dock → Default mail reader; pick Cabalmail and
`mailto:` clicks across the system route here.

**iOS / iPadOS** gates default-mail-app candidacy behind the
`com.apple.developer.mail-client` entitlement, which Apple approves
case-by-case. Until the entitlement is granted, the app will *not*
appear in Settings → Apps → Mail → Default Mail App, even though
`CFBundleURLTypes` is registered. To enable it:

1. Submit the default-app entitlement request via Apple's web form
   at <https://developer.apple.com/contact/request/default-mail-client>
   (the form replaced the older `default-app-requests@apple.com`
   address). The form asks the submitter to confirm, among other
   things, that:
   - the app specifies the `mailto:` scheme in its `Info.plist`,
   - the app can send a message to any valid email recipient,
   - invoking the `mailto:` handler opens a new compose view with
     the To: address set to the target of the URL,
   - the app can receive a message from any email sender.

   All four are true of Cabalmail today; the wiring is in place and
   the unit tests in `CabalmailKit/Tests/CabalmailKitTests/MailtoURLTests.swift`
   cover the parser. Apple reviews and grants the entitlement
   against your team.
2. After approval, enable the **Default Mail App** capability on the
   `com.cabalmail.Cabalmail` App ID (Identifiers → the App ID →
   Capabilities). Editing the capabilities flips the App ID's
   existing profiles to Invalid, so re-issue the iOS App Store
   profile and refresh the `IOS_APP_STORE_PROFILE` secret — see
   [Creating provisioning profiles](#creating-provisioning-profiles).
3. `apple/Cabalmail/Cabalmail.entitlements` (wired into the iOS
   target's `CODE_SIGN_ENTITLEMENTS` via `project.yml`) carries the
   matching key:

   ```xml
   <key>com.apple.developer.mail-client</key>
   <true/>
   ```

   Signed archives fail while the provisioning profile lacks the
   entitlement, so a fork must remove this key until its own request
   is approved and the profile regenerated.

4. Ship a new TestFlight build against the updated profile.

Apple's rules forbid combining `com.apple.developer.mail-client` with
`com.apple.developer.web-browser` in the same app — pick one.

Once the entitlement lands and the user picks Cabalmail in Settings,
`mailto:` clicks in Safari and other apps open Cabalmail with a
composer (a sheet on iOS, a window on the Mac) pre-filled from the URL's
recipients, subject, and body. Only the standard RFC 6068 hfields (`to`, `cc`, `bcc`,
`subject`, `body`) are honored; other headers are dropped.

### Default-app request: cover-letter template

The web form's free-text box asks for "additional information and test
credentials to confirm that your app meets the mail client criteria."
Before submitting, provision a fresh Cabalmail account on the
deployment the TestFlight build points at, then paste the text below
into the form with the bracketed placeholders filled in. Rotate the
password (or delete the account) after Apple completes review.

```
Cabalmail is a self-hosted native email system for iOS, iPadOS,
visionOS, and macOS. The app is a real mail client: composes traverse
open-Internet SMTP via the operator's own SMTP-OUT relay with DKIM
signing, and inbound mail is delivered through standard SMTP-IN +
IMAP. There is no proprietary transport. Source code, including the
mailto: handler and parser, is public at
https://github.com/cabalmail/cabal-infra (see apple/CabalmailUI/
Shell/AppRootLifecycle.swift and apple/CabalmailKit/Sources/
CabalmailKit/Compose/MailtoURL.swift).

Test credentials for the deployment this TestFlight build is built
against:

  Control domain:  [example.cabalmail.com]
  Username:        [apple-review]
  Password:        [<one-time-password>]
  Test address:    [apple-review@mail.example.cabalmail.com]

The build prompts for the control domain on first launch. Sign in
with the credentials above; the message list opens to the test
account's Inbox.

Verifying each criterion:

1. mailto: in Info.plist. The shipped IPA's Info.plist contains
   CFBundleURLTypes with scheme "mailto" and role "Editor". This is
   generated from apple/project.yml.

2. Sends to any valid recipient. From the message list, tap the
   compose button. Pick a From address from the picker (an initial
   address is auto-provisioned at signup; "Create new address..."
   makes more). Enter any external email address in To, then send.
   Delivery to Gmail, iCloud, and Outlook has been verified in
   production.

3. mailto: handler opens compose with To: pre-filled. The
   .onOpenURL handler parses incoming URLs with the RFC 6068 parser
   covered by MailtoURLTests.swift and routes the result to compose.
   The macOS sibling target shares the same wiring and has been
   verified end-to-end — clicking mailto:test@example.com?subject=Hi
   &body=Hello in Safari opens compose with all three fields
   pre-filled. iOS uses the same SwiftUI .onOpenURL modifier on the
   same handler.

4. Receives mail from any sender. Send a test message from any
   external account to the test address above; it lands in the
   account's Inbox within seconds. The SMTP-IN tier applies spam
   filtering but no sender allowlist.
```

References:
- [Default Mail Client entitlement request form](https://developer.apple.com/contact/request/default-mail-client)
- [`com.apple.developer.mail-client`](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.developer.mail-client)
- [Apple Developer forum thread on the approval flow](https://developer.apple.com/forums/thread/650300)

## App icons

Real Cabalmail artwork is installed for every target, all of it generated
from the single source vector at
[`vector/cabalmail-logo.svg`](../vector/cabalmail-logo.svg) by
[`scripts/generate-logo-assets`](../scripts/generate-logo-assets). Nothing
is hand-edited — edit the vector and regenerate. See
[`vector/README.md`](../vector/README.md) for the full spec (geometry,
color tokens, placement transform, per-platform do-not list).

```
apple/Cabalmail/AppIcon.icon/           (iOS / iPadOS — Liquid Glass)
apple/CabalmailMac/AppIcon.icon/        (macOS — Liquid Glass)
  icon.json                Default = forest glyph on cream, Dark = mint
                           glyph on the system's dark background; one
                           ink-glyph template recolored per appearance.
  Assets/Mark.svg          the glyph template.
apple/Cabalmail/Assets.xcassets/AppIconVision.solidimagestack/
  Back / Middle / Front layers  (1024×1024; opaque cream plate, forest
                           C-disc, forest-deep M — composited with parallax)
apple/CabalmailWatch/Assets.xcassets/AppIcon.appiconset/
  AppIcon-watch.png        (single 1024 slot; watchOS masks it itself)
```

The square icon (iOS / iPadOS / macOS) is an Icon Composer `.icon` bundle,
not an asset-catalog appiconset. This is the **only** format that carries a
per-appearance **macOS** icon: an asset catalog's `luminosity` appearances
are silently dropped by `actool` for the `mac` idiom (they compile to a
legacy, appearance-blind `.icns`), which is why the macOS icon used to
ignore the Dark setting. `actool` still emits the older prerendered
fallbacks from the same `.icon` (`.icns` on macOS, `AppIcon60x60`/`76x76`
on iOS), so the macOS-15 / iOS-18 deployment floors keep a valid icon while
26+ gets the Liquid Glass rendering with Default/Dark (and system-synthesized
Tinted/Clear). Layer-level `fill-specializations` are ignored by the
renderer, so the bespoke dark glyph is expressed as two overlaid glyph
layers (forest on top, hidden in Dark; mint beneath) rather than one
recolored layer.

All icons pass `xcrun actool` cleanly, and the three build destinations
(iphoneos, macosx, xros) archive with the correct primary icon.

### Regenerating

```sh
make logo            # or: ./scripts/generate-logo-assets
```

One command regenerates every derivative (both Apple catalogs, the React
client, the docs images, the front-door favicon) idempotently. The generator
uses a version-pinned resvg + oxipng, so output is byte-identical across
macOS and CI. Do **not** apply a squircle mask, bake a drop-shadow, or
grayscale the tinted variant — iOS / macOS / visionOS each own those at
runtime.

### visionOS uses the layered `AppIconVision.solidimagestack`

The `CabalmailVision` target is served by a layered
`AppIconVision.solidimagestack` (back / middle / front layers, composited
with parallax on gaze focus), named on that target in `project.yml`:

```yaml
ASSETCATALOG_COMPILER_APPICON_NAME: AppIconVision
```

iOS / iPadOS and macOS use the shared `AppIcon.icon` instead; visionOS is
the one square-icon holdout on the layered stack. The back plate is a
fully-opaque 1024 bitmap (actool rejects a transparent back layer); the
system applies the circular mask. Validating the parallax depth effect
still requires a visionOS device in the loop.

## Architecture

### macOS: native target (not Mac Catalyst)

The roadmap treats macOS as a first-class platform, so the macOS target
is native rather than Mac Catalyst. `CabalmailMac/` is a separate app
target with its own `@main`, menu commands, windows, settings, asset
catalog and entitlements. Everything it shares with the iOS app comes
from the `CabalmailUI` module (below). Where the platforms diverge there,
the difference lives in a layout shell or a platform adapter (see
"Platform conditionals").

### visionOS is its own target

`Cabalmail` builds for iPhone and iPad; `CabalmailVision` builds the same
`apple/Cabalmail/` sources for visionOS. One target served both until
#1865: because a visionOS product can embed neither the watch app nor the
iOS app extensions, those three dependencies had to be destination-filtered
to iOS — and an embed phase that *exists* with every member filtered out
makes the `CodeSign` task take the app wrapper directory as an input. The
second signed xrsimulator build into one DerivedData then fails with
`error: Cycle inside Cabalmail`, and the directory never recovers (only a
`rm -rf` does). Splitting the platforms removes the filtered phase: the
embeds are unconditional on `Cabalmail` and absent from `CabalmailVision`.

The two targets are one App Store app — same `PRODUCT_BUNDLE_IDENTIFIER`,
same entitlements file, same App Store provisioning profile (modern
profiles list iOS and xrOS together) — and `VisionAppTargetScanTests`
holds that, the absent embeds, and `apple.yml`'s visionOS legs to the
shape above. What differs is only what the platform forces: the layered
app icon, the device family, and a separate generated `Info.plist`
(`Cabalmail/InfoVision.plist`, which carries no launch screen or
orientation list). Each target excludes the other's generated plist from
the shared source folder; XcodeGen auto-excludes only a target's own.

### Shared app layer: the `CabalmailUI` module

`apple/CabalmailUI/` holds the app layer the iOS / iPadOS / visionOS and
macOS apps have in common: every view, view model and piece of app state.
It is a static library target in `apple/project.yml`, compiled once per
platform as the Swift module `CabalmailUI`, and it inherits the project's
`SWIFT_STRICT_CONCURRENCY: complete`. Membership is the folder: a new
file anywhere under `CabalmailUI/` is in both apps with no `project.yml`
edit.

What stays in the app targets is what only one platform has:
`Cabalmail/` keeps the iOS `@main` (`CabalmailApp.swift`), the App
Intents (Siri and Shortcuts read intent metadata from the app's own
binary, so they cannot live in a library), the Info.plist, the
entitlements and the asset catalogs; `CabalmailMac/` keeps the macOS
`@main`, the menu bar, the Settings window and the menu-bar extra. The
shared session lifecycle reaches the App Intents through
`AppIntentsSessionHooks`, which `CabalmailApp` installs at launch.

Rules that keep the module working:

- **Anything an app target uses from `CabalmailUI` is `public`**: the
  type, the initializer it calls, and each member it reads. Everything
  else stays `internal`, and the test bundles reach it through
  `@testable import CabalmailUI`.
- **One copy of each module per process.** The two apps link the library
  and `-force_load` it, so every object file reaches the app as it would
  if the sources were compiled there, including protocol conformances
  that nothing names by symbol (Swift looks those up at run time, and an
  archive member nothing references is otherwise left out). `CabalmailUI`
  imports CabalmailKit and CabalmailShared without linking them, and
  `CabalmailMacTests` and `CabalmailiOSTests` depend on `CabalmailUI` and
  CabalmailShared with `link: false`: the host app carries every one of
  these modules (CabalmailShared inside the Kit), and a second copy
  splits their types (`as? CabalmailError` casts fail). Any new target
  that links the library needs the same `-force_load`.
- **Asset catalogs stay in the app targets.** A static library carries no
  resources. Shared code looks assets up by name (`Image("CabalmailMark")`
  resolves against the app bundle) rather than through generated asset
  symbols, which exist only in the app modules.
- **Two files are also compiled by path into the watch app**, which does
  not link the library: `Platform/HostPlatform.swift` and
  `Platform/ConfirmationDialogPolicy.swift`. Moving one means updating
  its path in `project.yml`, and neither may import `CabalmailUI`. The
  stores the Safari web extensions read are not compiled by path: they
  live in the `CabalmailShared` module (see "Extension-shared values"
  below), which both Safari appexes link.
- **The Safari appex folders keep their historical names.** The native
  handler both Safari appexes compile,
  `SafariWebExtensionHandler.swift`, lives in
  `apple/CabalmailMacWebExtension/` despite the name, and
  `apple/CabalmailWebExtension/` holds only the iOS appex's `Info.plist`
  and entitlements. Renaming them touches the source, `Info.plist` and
  entitlement paths in `project.yml`, `.swiftlint.yml`'s folder list and
  the changelog gate's folder list for no change in behaviour, so it waits for XcodeGen target
  templates, which a future extension would bring.

The module is sorted into feature folders, at most two levels deep.
Loose files in a feature folder are shared by that feature's subfolders.

| Folder | What lives there |
| --- | --- |
| `App/` | `AppState` and all of its extension files, and the app-level types it holds: the toast, the signed-out reason, the drag-and-drop move request. `AppState` holds the compose coordinator and slot registry, drag and drop, contacts, BIMI and `mailStore`, and what the app does once as it leaves and returns to the foreground (`appScenePhaseChanged(to:)`, called by each app entry's scene-level handler); its session surface (`status`, `client`, `navCoordinator`, sign-in and sign-out) forwards to its `SessionManager` |
| `Session/` | The session lifecycle, in `SessionManager`: sign-in and its second factor, restoring the last session, signing out and its ordering (`SessionTeardownGate`), the session's client, cursor, preferences sync and expiry observer, the Inbox badge and feed pollers (`SessionPollers`), and lending the client to the push and App Intents paths (`borrowClient()`, one client per account). `SessionEnvironment` and `SessionHooks` are its seams to the outside; `SessionOwnerHooks` are what a session does to `AppState`'s state. Also the sign-in screen and its error wording. One signed-in account per install, and no per-account session container: see "One account per install" below |
| `Navigation/` | Each main window's `SceneNavigator` (its `AppRoute`, landing, search model and `SearchPlace`, and the hand-off to a tree a layout swap rebuilds, an open search result among it, a message or an article), with the feed reader's `FeedNavigationState` and the `TreeGate` both use, the window's `WindowRestores` (the message, list place, reading position and feed item its lists and reader take once ready), its `FolderListHold` (the folder list's selection, which a layout swap hands on, multi-selection included, and where that list is scrolled, as a `ListAnchor`: its top row by Message-ID, UID and position), its `ListFlagPicks` (two `FlagPickHold`s, one for the folder list and one for the feed list: the flag picked from the Flagged pill's menu for the visit, which the same folder's or feed's next list opens on, however it came to be rebuilt, and which a list for another folder or feed drops; never stored), its `StoredRoute` (the route its scene storage keeps, and where its folder list was scrolled, for the account they were stored for) and its `WindowRecorder` (only the window last used records the place the app resumes from); `NavStateCoordinator` (the per-install resume session, which also keeps where the last-used window's folder list was scrolled, on this device only, reading positions and the cross-device cursor); `DeepLinkRouter` (a notification, a Spotlight result or Siri's Open Folder opens in one main window: the system's target, else the window last used) with the `WindowRegistry` it finds windows in, and Spotlight routing; `SidebarSelection` (what a sidebar's list has selected: a mail folder by path, a feed list, or a `SmartView`, which no sidebar offers yet) and `SidebarListSelection`, the rule between that one selection and the two things a window holds, its mail folder and its feed list, which stay two because a folder pick and a feed pick are different transitions of the navigator. A route may name a smart view (`AppRoute.smartView`): the key is optional and read leniently, so a route stored by an older build restores, an older build reads a newer route by ignoring the key, and a view a build does not know reads as none. `AppRoute.openItem` names the window's open item as the Kit's `ItemRef`, the one identity for a message or a feed item. Also the window's Flagged view: its place, `FlaggedNavigationState` (whether the view is up and through which door, the row open in its reader, a collapsed stack's column, and the row parked for its list across a layout swap or a restore), held with the visit's list model by `FlaggedPlace`; the navigator's side is `SceneNavigator+Flagged.swift`. The view stands over the folder or feed list, which keep their places beneath it; `AppRoute` names it (`smartView`), its door and its open item in optional keys read leniently, and the resume session records the open row's own place instead, since it has no place for the view |
| `Commands/` | The Message, Mailbox and Feeds menu commands, when each is enabled, and which window it acts on |
| `Shell/` | How a window is laid out. The sign-in / signed-in router resolves the window's `ShellLayout` and draws one of four layout shells: `DesktopShell` (the Mac window), `SplitShell` (the iPad split, and iPhone Duo unfolded), `TabShell` (the iPhone tab bar, a narrowed iPad window and Duo folded) and `OrnamentShell` (the Vision Pro tabs). `WideMail` is what the two wide shells share, `CompactTab` is the tab list as data, and `CompactMailStack` is the phone's Mail tab. Also here: the layout and column policies, the split's Settings sheet presenter, the per-window theme, and the main window root's launch and lifecycle chain both app entries apply (`appRootLifecycle`) |
| `Shell/Columns/` | What the mail columns show on every layout, with no platform conditionals (`MailSidebarColumn`, `MailContentColumn`, `MailReaderColumn`, `FeedReaderColumn`, and `FlaggedReaderColumn`, which shows the Flagged view's open row in its own medium's reader); column and inspector widths, the pinned list column's width and fold rules (`ListColumnPolicy`, `ListColumnState`, `ListColumnTab`), the column resize handle, the macOS split-view autosave workaround |
| `Mail/` | Mail pieces used by more than one mail column: drag and drop, Move to Folder, the sender avatar, the authentication line |
| `Mail/Store/` | Mail state the folder list, message list, reader and composer share: `MailSessionStore`, which `AppState` owns as `mailStore` and resets at sign-out, made of `MailCounts` (folder counts: the unread ones are the sidebar badges and a message list's Unread pill, the flagged ones its Flagged pill, until that pill is lit on a flag picked from its menu, whose number is the pick's search total; and the Inbox count behind the app badge), `MessageShields` (the one record of writes in flight and removals just confirmed, which every list's merge and every writer of a fetched STATUS asks, so a refresh can't undo a write made anywhere or count it twice), `MailEvents` (every change to mail, delivered at once and in order to every message list's and reader's view model but the one that made it, naming the window that started it when a reader did, and saying whether another list's selection may move on), and `MailMutationService` (the one place the app's writes go through: every flag change, move, dispose and purge from a list, the reader or the composer is recorded, posted and counted before it goes out, made through the writer's client, then confirmed, forgetting a removed message in the offline caches, or taken back; Mark All as Read and Empty Trash go through it too, acting once the server answers; a notification's actions are the exception, #1973); and `FolderPollers` (the change watching of the folders open in message lists: one `FolderPoller` per folder, made by the first list showing it and stopped with the last or at sign-out, whose watcher events and 60-second tick each ask one STATUS that every list on the folder takes); also saved folder counts |
| `Mail/Folders/` | The folder sidebar and its view model, filters, rows, New Folder; and the sidebar's list itself (`SidebarSelectionList`), whose one selection is a `SidebarSelection`, with the two modifiers that make a row one it selects (`sidebarFolderRow`, `sidebarFeedRow`). A folder row is selected by its path on every platform. On the Mac the Feeds section's rows are rows of the same selection, so a feed is picked with the mouse or the arrow keys as a folder is; in the iPad's split they are buttons in that list (`HostPlatform.sidebarSelectsFeeds`, `FeedSidebarContent.Style`). The Flagged entry is that list's own first row, a row of the same selection on every platform, drawn wherever a shell publishes the window's smart view in the environment (`\.sidebarSmartView`) |
| `Mail/MessageList/` | `MessageListView`, `MessageListViewModel` and their extension files: rows, swipes, selection, bulk actions, sort, the folder-switch menu; `FolderWindowLoader`, a folder list's window (rows, positions, paging, refresh; the search surface has none), with its engines `WindowPager`, `WindowRefresher`, `WindowReconciler` and `WindowSnapshot`, and the value types `EnvelopeOrder` and `WindowPlanner`; `ListPlaceTracker`, which records a folder list's top row for its window as it scrolls and reopens the list there after a layout swap or a relaunch |
| `Mail/Reader/` | `MessageDetailView`, `MessageDetailViewModel` and their extension files: the header, the toolbar and its policies, attachments, calendar invites, View Source |
| `Mail/Search/` | `MailSearchSession`, a list's search (query, filters, results and their paging, and the first page's match count, which a pill lit on a picked flag draws less the rows that have since left), the search model and query, the Search tab, the global search field, the filters sheet, the list's `+Search` extension files, and `+FlagFilter`: what each row of a folder list's Flagged menu does (the built-in flag's row is the remembered Flagged filter; a flag of the user's own and Any flag are picks, carried in the search's filters and recorded nowhere), `MessageListNarrowing`, the one rule for which rows pass that the list, Select All and Previous / Next all ask, and what the list says when a pick finds nothing |
| `Search/` | The search of both media (cross-media Phase 5), beside `Mail/Search/`, which stays the mail half. `SearchPlace` is one per window, held by the navigator next to the search model: the scope (`SearchScope`: All, Mail, Feeds), the term last submitted, the feed half, and on the wide layouts the article open from it. `SearchScopeState` and `SearchFront` are the rule for the scope a search opens on (the medium in front, All where that is ambiguous) and how long a pick lasts; `FeedSearchPlan` is what the feed half does with the mail search's term and filters (four filters apply, any other stops it); `FeedSearchSession` reads `RssStore.search(_:limit:after:)` a page at a time, follows the store, and writes a row's marks through the sync engine. `SearchResultsView` is what every layout mounts: the control, and under it the message list in search mode (Mail) or `SearchResultsList` (All and Feeds), whose two sections are drawn from `MailSectionStatus` and `FeedSectionStatus`. A submit and the filter sheet's Apply go through `SearchPlace.submit()`, never straight to the model, so the scope decides which half runs |
| `Feeds/` | The Feeds tab root, `FeedStoreChanges` (how the feed sidebar, item list and reader follow `RssStore.changes()`, each from its view's `.task` through its model's `observe()`), the change a feed control makes to an item (`FeedItemMark`: read, or one palette flag set or cleared, named by its slot; it is where "the built-in flag is the favorite bit and a flag of the user's own is a slot in `RssItem.flags`" stops, so the list and the reader name a flag one way and `RssSyncEngine.write` routes it), feed health and per-feed web storage |
| `Feeds/Sidebar/`, `Feeds/ItemList/`, `Feeds/Reader/`, `Feeds/Management/` | The feed tree, the item list (its model decides which rows show, by `FeedListNarrowing`: the lit pill, which the scope remembers, and under Flagged a flag picked from that pill's menu, which it does not; `FeedListRows` holds them and keeps their marks truthful: a control's change drawn at once and written through the engine, the re-read of a row the store says changed, a flag the server refused leaving again, and the queued mark; `FeedListCounts` reads the pills' numbers, a picked flag's among them), the item reader, and subscribing, editing and OPML |
| `Flagged/` | The Flagged view (cross-media Phase 5): flagged messages and flagged feed items in one list. `FlaggedListViewModel` is one per window for the visit. It reads mail through `FlaggedMailSource`, a criterion and a cursor in and a page out, which today pages the server's cross-folder search (`SearchFlaggedMailSource`, online only) and is the one seam the SQLite mail store's flagged query replaces; it reads feed items from `RssStore`, one read at a time in the order they were asked for (`FlaggedFeedReads`), so a next page asked for during a read from the top follows it instead of being lost. `FlaggedMailHalf` and `FlaggedFeedHalf` hold what each half has loaded and what a page landing, a request failing or a row leaving does to it, and the Kit's `FlaggedList` merges them by date behind a horizon while a half still has pages. A message's writes go through `MailMutationService` with the row's own ref, so a dispose acts in the row's own folder; a feed item's go through `RssSyncEngine`. `FlaggedListView` draws the rows with each medium's own row view, swipes and menu (`FlaggedRowActions`), and `FlaggedSidebarRow` is the entry |
| `Compose/` | `ComposeView`, `ComposeViewModel` (with its autosave loops, `ComposeAutosaveLoops`, and what it starts from, `ComposeSnapshot`), the From picker, drafts, the failed-send banner, and what a closed composer reports (`ComposeOutcomeReport`) |
| `Compose/Recipients/`, `Compose/Editor/`, `Compose/Windows/` | The To / Cc / Bcc fields and contacts picker; the rich-text editor; how a composer opens and closes (`ComposeCoordinator`, which sends each compose request to one main window's compose surface and keeps the ones a window cannot show yet; that surface, `ComposeRequestRouter`; the slot registry; the scene; and the move from a sheet to a window, `ComposeWindowMove` and its hand-off table, `ComposeHandoffs`), and on iPad each main window's scene session, so a notification finds the window it was shown over and a compose window iPadOS restores lands on a main window (the one last used) when it closes |
| `Addresses/` | The address list, its view model, New Address, address titles in menus |
| `Rules/` | The rule list (mail rules, then feed rules), the two rule editors, the view model that saves both lists in one request, and the feed list's own editor (`FeedRulesEditor`) |
| `Admin/` | Administrator screens, listed in Settings only when the session's token names the `admin` group (`SessionManager.isAdmin`): the Users list, each account's page (confirm, enable or disable, delete, domain access) and `UsersViewModel`. The server refuses every admin call to anyone else; a 403 shows as "Administrators only" |
| `Settings/` | The Settings screens, the iPad Settings sheet, preference sync |
| `Shared/Chrome/` | Feature-neutral chrome: the filter pill every pill row draws (`FilterPill` over `FilterPillFace`: an outlined capsule with a glyph from `FilterPillGlyph` while unlit, filled with the accent and led by a checkmark while lit, and `FilterPillStrip`, which stacks pills in a narrow column), the Flagged pill of the two list bars as a menu (`FlagFilterPill`, the same face in a `Menu`, with a trailing chevron, and `FlagFilterMenuPolicy` for when it is one, which is once Settings > Flags holds a flag of the user's own, and for its rows, every flag then Any flag then Clear filter, and the word and number on it), the sidebar count badge (`CountBadge`, which draws `FolderCountBadge`'s rule on folder and feed rows alike), the item rows' marks (`UnreadDot`, and `FlagDots` with `FlagDotMark`, which works out the flags a mail row, a feed row and the reader's chips draw: the system flag as one more palette entry, in palette order), the flag the one-press controls act on (`FlagToggle`: the swipe, the shortcuts, the bulk bar, the reader's button and the first flag item of the menus set the palette's default flag, the first entry, on a message and on a feed item alike, in the entry's name and color; the Flagged filters name the built-in flag's entry while they are not lit on another flag; there is always one of each, since no flag can be switched off), the flag menu both readers and both row menus draw (`FlagMenuPolicy` for its rows and its identity, `FlagMenuToggles` for the checkmark rows: every flag in Settings > Flags, then any the item carries whose flag was deleted, and no rows at all while the default flag is the only one), the reader headers' named flags (`FlagChips`), the sidebar tree row (`SidebarTreeRowLabel`, which indents, discloses and tints mail folders and feeds by `FolderIconTint` and `FolderNameTint`), sidebar header and filter rows, the list title menus' shared rows and hosts (`TitleSwitchMenu.swift`), toolbar priority, the reader toolbar's budgets and placement for both readers (`ReaderToolbarPolicy`; each reader's action lists stay with it, in `ReaderToolbarLayout` and `FeedReaderToolbarLayout`), the faces of the toggles both readers share (`ReaderToggleFace`: read, flag, reader view, remote content, and mail's plain text, each glyph naming the action its label names), branding |
| `Shared/Primitives/` | Generic building blocks: the load-state scaffold, the flow layout, a list's selection (`SelectionModel`: the rows picked, Select mode, and the anchor and cursor a range selection works from) |
| `Shared/BodyRendering/` | Rendering a message or article body for both readers: the HTML view and its bridges, HTML rewriting, plain text, the link menu |
| `Shared/Banners/` | Toasts and where banners sit |
| `Platform/` | Small per-OS adapters: host platform and its capabilities, confirmation-dialog roles, the pasteboard, and the one-line modifiers a feature view calls in place of a platform conditional (navigation-bar title and Edit button, text entry, list and form styles) |
| `Platform/Services/` | Push (the app delegate and `PushRegistrar`) and the watch hand-off |

A file belongs in `Shared/` only if it knows nothing about any one
feature, or if several features use it without carrying one feature's
logic; otherwise it stays with its feature.

#### Platform conditionals

A view that differs by platform does not write `#if os(...)`. The
difference goes in one of two places:

- **A layout difference** (columns or tabs, where a control sits, what
  a bar holds) is decided once, as a `ShellLayout`, and drawn by a
  layout shell in `Shell/`. A shared view reads `\.shellLayout` from the
  environment, or a `HostPlatform` capability when the question is about
  the host rather than the window (`columnScopedToolbar`,
  `drawsOverPassthrough`, `settingsOpensBothColumns`,
  `alwaysWindows`, `reordersInEditMode`, `splitControlsDrawChevron`).
- **An API one platform lacks** goes behind an adapter in `Platform/`:
  one call the feature view makes on every platform, with the
  conditional inside it. `inlineNavigationTitle()`, `textEntry(_:)`,
  `editButtonToolbar()`, the list and form style helpers,
  `SheetForm` / `SheetSection` (a small form sheet's body: `MacSheetForm`
  on macOS, a `Form` elsewhere), `macSheetMinimumSize(width:height:)`,
  `spatialHoverHighlight()` (a row's visionOS gaze highlight),
  `Image(platformImageData:)`, `AppActivation.bringToFront()` and
  `ContactsPrivacySettings.open()` are adapters of this kind. A file that
  wraps a UIKit or AppKit view (`UIViewRepresentable`,
  `NSViewRepresentable` and their view-controller forms) is an adapter
  too, wherever it lives.

`scripts/check-platform-conditionals.py` holds the line in CI, beside
SwiftLint in `apple.yml`'s `kit-test` macOS leg, and on its own in
`lint.yml`'s `platform-conditionals` job. In every file under
`apple/CabalmailUI/` outside `Shell/` and `Platform/`, the wrapper files
aside, it counts the lines that start with `#if` and test `os(...)` or
`canImport` of UIKit, AppKit or EventKitUI. The files that still hold
such conditionals are listed, with their counts, in
`apple/platform-conditionals-allowlist.txt`. A file that is not listed
fails, and so does a count above its row, so the list only shrinks. The
change that removes a conditional lowers or removes the row in the same
PR (`--seed` prints the rows the tree needs). A row left above its
file's count does not fail, since two PRs that each lower one row merge
cleanly, but the check reports it, as a warning on the PR, because it is
room the next conditional could hide in: take it out when you see it.

Never add a row or raise a count to get a new conditional through. The
one case that moves a count is moving the code: a renamed file takes
its row with it, and code extracted into a new file takes its
conditionals' share of the old row, so the total the check prints
(`N files, M blocks`) does not rise.

The check reads one line at a time, so two things are left to review: an
`#elseif os(...)` arm added to an existing block, and a new conditional
in a file that is exempt because it wraps a UIKit or AppKit view.

The script is standard-library Python and runs anywhere
(`scripts/build-apple.sh lint` runs it after SwiftLint):

```sh
python3 scripts/check-platform-conditionals.py
```

### One account per install

An install is signed in to one account at a time, as policy (decided
2026-11-22; `docs/1.x/post-wave-3/account-isolation.md`, decision 1).
There is no account picker, and switching accounts is Sign Out, then Sign
In. What follows from it:

- **A sign-in over a session is refused.** `SessionManager.signIn` logs a
  line and returns while a client is wired, changing nothing. No screen
  offers one (`SignInView` shows only while signed out); the guard is for
  whatever reaches it anyway (#2559).
- **One rule says which account a sign-in is for.** `AccountIdentity`
  (CabalmailKit) is the server and the username together. The server is
  compared trimmed, lowercased and without a leading `https://` or
  `http://`, so the same server retyped is the same account; the username
  is compared exactly as typed, so `Alice` and `alice` are two accounts.
  Usernames that differ only by case are kept apart, not encouraged.
- **Another account's sign-in starts from an empty cache.** Sign Out wipes
  the local data, but a session can end without that wipe: a force quit,
  or a launch whose token refresh is refused, which removes the tokens and
  keeps the cache and the remembered server and username. So an
  interactive sign-in whose `AccountIdentity` differs from the remembered
  one clears the local data before the session is wired, and drops what
  was parked for the last account (#2560). The same username on another
  server is another account.
- **No per-account session container.** `AppState` keeps one
  `MailSessionStore` for its life, reset in place at sign-out (decision 2
  of the same plan); a late answer from an ended session is refused by
  the sign-out gate (`acceptsCounts(from:)`) rather than landing in a
  discarded object.

Settings are the one thing kept per account across sign-outs
(`Preferences.scopeIdentifier`). That key is older than `AccountIdentity`
and lowercases the username, so two usernames that differ only by case
would share settings; it stays as it is, because changing it would orphan
every stored settings scope.

### iPhone Duo: the fold and the side strip

Nothing in the app asks whether it runs on an iPhone Duo. Layout follows
the window's size classes, its shape (wider or taller than it is wide)
and the active fold region, never the device, its idiom, or a pose name.
Closing and opening a Duo is a size-class change, so it swaps
`TabShell` and `SplitShell` like any narrowing or widening
(`SectionLayoutPolicy`). Book and laptop pose draw the same window as
the device lying flat; only the fold region differs.

The design is the maintainer's Duo spec (a private Claude Doc, "Cabalmail
on iPhone Duo: Poses and Transitions"); the work plan that follows it,
with the spec's rules and what has landed, is
[`docs/1.x/post-wave-3/duo-support.md`](1.x/post-wave-3/duo-support.md).
Its rules for the app's own controls: none above a laptop fold or within
44 pt of a book crease (measured from the crease line, the middle of the
40 pt division band); floating elements (toasts, banners) in the piece
of the window that belongs to the column that raised them; and no
animation of Cabalmail's own on a close, open or fold, except the column
divider's.

**Where Duo API code may live.** Every iPhone Duo API (reserved
regions, the hinge, the vertical bar edge) is iOS 27.1. The deployment
target is iOS 18, and the compiler cannot tell the 27.0 SDK from 27.1
(both are Swift 6.4), so each use sits behind the SwiftUICore module
version as well as availability:

```swift
#if os(iOS) && canImport(SwiftUICore, _version: 8.0.85)
if #available(iOS 27.1, *) { ... }
#endif
```

That is an `os(` conditional, so it may only appear in `Shell/` and
`Platform/` (see "Platform conditionals"). An API that is iOS 27.0 rather
than 27.1, such as `presentationPlacement(_:)`, swaps only the
module-version test for the compiler's: `#if os(iOS) && compiler(>=6.4)`
with `#available(iOS 27.0, *)`, in the same places. Keep the `os(iOS)`:
the SDK marks these APIs `anyAppleOS 27.0`, so without it the macOS 15
and visionOS 2 builds of the same module fail on the call. A call meant
for more than one platform names each in `#available`, as
`Shared/Chrome/ToolbarVisibility.swift` does.

**The tripwire.** `FoldAPI.isCompiled` is true only when the guard
compiled, and `FoldAPICompiledTests` in the iOS-hosted suite asserts it.
An Xcode without the iOS 27.1 SDK would compile every Duo change out
without a word and run the app boxed in on both displays; the required
`ios-app-test` leg fails first. The `ios-duo-test` leg, required where it
runs, runs the same suite on a closed Duo simulator, the only place the code behind
`#available(iOS 27.1, *)` actually runs in CI. Neither leg can fold.

**The fold: `Platform/FoldGeometry.swift`.** `foldGeometry()`, applied
once at `SignedInRootView`, publishes `\.foldState`: `.none`, or a
`.vertical` (book) or `.horizontal` (laptop) crease in the window's own
coordinates. On the way:

- The active `.division` regions are read on every layout pass from a
  clear reader behind the root that ignores every safe area. The root
  itself shrinks above the keyboard, which in laptop pose fills the
  bottom half from the crease, and the query returns only regions that
  overlap the view it is asked of.
- A reading counts only once a confirming pass 50 ms later still reads
  it (`FoldSettler`), because the first frame after a change can be
  stale.
- `FoldHold` holds a fold while the hinge moves, since the region drops
  out during any motion. A fold whose region has dropped out ends on a
  fully open hinge, after 0.6 s at rest, when the window changes size, or
  when the hinge reading goes away. The region always wins: hinge data
  never enters a fold or ends one the region still backs. The hinge is
  read only while a fold is held; that and the hold are the app's only
  uses of it.
- `onFoldPiecesChange(_:)` hands a view its bounds less the crease
  (`FoldPieces`), for placing floating elements, and waits while the
  root's own reading is settling (`\.foldIsSettling`) so a rotation
  never pairs a view's new frame with the old crease. The status banners
  place themselves with it (`StatusBannerOverlay`): in book pose in the
  half of the column that raised them (`Toast.Origin`), the reader's for
  the window's own; in laptop pose, anything tappable below the crease.
- `\.foldDivision` is the division region whether or not it is active:
  flat, the inner display reports the same 40 pt band book pose does,
  inactive. `DivisionHold` keeps it while the window keeps its size and
  drops it on a close, an open or a rotation. It is never a fold; read it
  only for a default that must not move when the device folds.

**The list column: `Shell/Columns/ListColumnPolicy.swift`.** `SplitShell`
pins the message list to an explicit width, which UIKit honours in book
pose as well (measured: it does not snap to the fold). In book pose the
list ends at the crease band's leading edge, the point the system's own
split snaps to, wherever its range can seat that width, and the drag
handle hides; where it cannot (the addresses inspector open beside the
split leaves a 567 pt split), the list keeps its own width and the reader
crosses the crease until Decision 10 settles the inspector. Lying flat with no width of its
own, the list ends at the same edge of the inactive band, so folding moves
nothing; unfolding goes back to the user's width in one animation, none
with Reduce Motion. The range is 320 pt in a split wider than tall and
300 pt in a taller one, up to the split less the reader's 360 pt floor and
`ListColumnWidth`'s 16 pt slack: 320 to 491 pt in the Duo's 867 pt split,
which leaves the 84 pt side strip out. The floor follows the ceiling down
in a narrow split, and the handle shows only where the list can move and
no fold is active. A drag starts only on the 22 by 44 pt grip, moves the
list as it goes and is recorded when it ends; a cancelled drag records
nothing, and a double tap on the grip or Reset in its long-press menu
clears the width. Widths are per window and per list, in scene storage
(`cabalmail.window.listColumnWidth.<list>`). The pure rules are tested on
the Mac host, and the one view tree's splits are meant to reuse them,
passing the width of any column tiled before the list.

**The list over the reader: `Shell/Columns/ListOverlay.swift`.** In a
window taller than wide (the Duo open upright, and an iPad in portrait)
the list doesn't tile: it floats over a reader that takes the whole
split, at 360 pt, with no handle. `ListColumnPolicy` declares the whole
split as the reader's floor there, which is what keeps UIKit from
tiling, and `SplitShell` drives the split's column visibility from
`ListOverlay`: the list is shown first while nothing is open, gives way
to an opened message or feed item, and comes back from the reader's
Messages (or Articles) button, a swipe from the leading edge, or the
message closing; a tap on the reader puts it away. UIKit puts the
floating column away on its own as the split turns to overlaying, so
that request is ignored while nothing is open. The window's shape is
measured outside the addresses inspector, which narrows the split in a
wide window without making it tall. A window wider than tall tiles as
before.

**The folder panel: `Shell/Columns/FolderPanelWidth.swift`.** The folder
list floats over the split's leading edge (`SplitShell`'s folder panel).
Where a division runs top to bottom through the split, the Duo's inner
display in a window wider than tall, the panel takes the leading page:
from its 10 pt margin out to the start of the crease's keep-out
(`CreaseClearance.keepOut`), 421.5 pt (x 10 to 431.5) in the 867 pt
split, and 337.5 pt (from x 94) with the side strip on the leading side.
It reads the division whether or not it is active (`\.foldDivision`), so
it is as wide lying flat as in book pose and a fold leaves an open panel
where it is, and it ends where the keep-out starts, so in book pose
nothing in it comes within 44 pt of the crease. It is never narrower
than 320 pt, the width it keeps everywhere else: every iPad window, and
the Duo open upright and in laptop pose, where the division runs side to
side. The band has to span the split's height: just after the Duo turns
from wide to tall, `\.foldDivision` still holds the wide window's band
while the split is already the tall one, and the panel keeps 320 pt then
rather than staying wide until the turned division settles. Closed, the
panel slides off the window's leading edge, not just the split's
(`FolderPanelWidth.closedOffset`), so with the side strip on the leading
side none of it is left over the strip. The panel is a navigation stack
of its own (`FolderPanelStack`), and its bars stay horizontal (see the
side strip, below), so its content takes the whole width.

**Opening the folder panel with a swipe:
`Shell/Columns/FolderPanelEdgeSwipe.swift`.** A finger dragged toward the
trailing edge from a 20 pt band inside the list's leading edge drags the
panel in under it; let go, the panel opens if it would come to rest past
halfway, carried on 0.2 s by the swipe's speed, and goes back otherwise.
The band is measured from the list, not the window, so with the side
strip on the leading side it starts just past the strip. It is live on
the list column while the column shows its list and on the laptop
panel, and never while the panel is open; in a tall window with the list
put away, the leading edge stays the system's, which brings the list
back. The swipe comes ahead of the row it starts on: a row's leading
swipe that starts in the band opens the panel instead, and one that
starts farther in is the row's. Everything else in the band stays the
row's. The band view claims no touches (`FolderPanelEdgeBand`); a pan on
the window, as the column's resize grip installs (`ColumnResizeHandle`),
takes only a finger's touch in the band, on the list itself (inside the
band's own navigation container, so not a sheet, popover or menu over
it), and asks every other recognizer on that touch to wait for it, the
row's swipe and the split's edge gesture among them. Its delays are off,
so a tap reaches its row on time; it begins only for a movement more
across than down toward the trailing edge, so a scroll and a trailing
swipe fail it; and a finger held still for 0.3 s fails it
(`FolderPanelEdgePanRecognizer`), so the row's context menu and its drag
come as before. A pointer, a trackpad and the pencil keep what they do
today. VoiceOver, keyboard and pointer users open the panel from the
Folders button. The iOS-hosted suite (`ios-app-test` on every Apple PR,
and the Duo leg where it runs) covers the pan's life on the window, the
events it reports, which recognizers wait for it, and the list check
(`FolderPanelEdgeSwipeCoordinatorTests`); the band's rules run on the Mac
host (`FolderPanelEdgeSwipeTests`). No test drives a touch (a state
change means nothing outside a touch sequence: set with no touch in
progress, it left the pan possible on CI), so the hold check and how the
pan arbitrates against the row's swipe and the split's edge gesture were
tried by hand on an iPad simulator (iOS 27.0) and an opened iPhone Duo
simulator (iOS 27.1, flat and upright) on 2026-12-04. The panel's edge
stays under the finger, a drag past halfway or a flick opens it, and a
row's swipe from farther in, a touch and hold, a scroll and a tap in the
band all stay the row's. A trailing swipe from the band has under 20 pt
to travel where the band meets the screen's edge, too little to reveal
the row's action, but the row took it. The band beside a side strip on
the leading side, which the simulator never shows with the split, the
plain lists' swipes (Feeds, Flagged, search) and the laptop panel's band
are for the device.

**Laptop pose: `Shell/Columns/LaptopPanel.swift`.** With a horizontal
fold across a tall window, in Mail and Feeds alike, the split hides the
list column and the reader its navigation bar, and the message ends
above the fold (`keepsAboveLaptopFold()`, plain bottom padding: behind a
safe-area inset of that size the web view drew nothing). The reader's
own action bar stays at the window's bottom edge, and `LaptopListPanel`
fills the space between the fold and that bar with the list and its bar,
in a navigation stack of its own; the folder panel opens below the fold
over it. The panel's bar carries the folder button and Settings at its
leading end and the addresses `@` at its trailing end. The inspector
would run up the upright half, so in laptop pose the `@` turns the
panel into the address list, down to the window's bottom edge, under a
cover over the message (`LaptopAddressesPolicy`): the reader stays
mounted beneath, disabled, and marked hidden from VoiceOver (the
accessibility tree still lists its own bar and its web view, so whether
VoiceOver skips them waits for the device), and the menus hear nothing
open and no feed scope. Addresses carry across a fold both ways (an open
inspector becomes the panel's list, and the panel's list the inspector),
and a message opened or parked for the list, or a folder or feed list
opened, ends them. With no list mounted to hear them, messages another
window or the composer removes meanwhile leave the reader and the
selection the next list takes (`CoveredMessageWatch`); a feed list's
hand-off nobody took is let go when the window leaves its scope
(`FeedListHold.releaseUntakenHandOff()`); and leaving laptop pose from
the address list moves no list, since none is mounted. Every address
list reads the list again whenever an address changes anywhere in the
process (`AppState.addressesChanged()`: the lists themselves, the
new-address sheet, the reader's address menu and the address intents,
held by `AddressChangeSignalSourceScanTests` and the model's own tests),
so the panel's and the
inspector's agree. The reader reports
where its content ends through `\.laptopReader`, which is how the panel
knows where the bar starts. Every change is a value on a modifier that
is always present, so the message's web view reflows and is never
rebuilt. The list itself moves, one at a time: the column holds none
while the panel does, and `SceneNavigator.listMoves()` hands the
mounting list the window's selection (a single highlighted row included,
which a layout swap does not carry; none while search results move) and
its place, each way, and a list the move replaced takes no pending
restore once off screen (`ListPlaceTracker.mayTakeParked`). A feed list
moves the same way through the split's `FeedListHold`: the list mounting
next for the same scope takes the moved one's model, with its rows,
pages, filter, picked flag and search, and lands on its top row, so a
fold reloads nothing: the model catches up with the store's marks and
counts as it starts following it again, and syncs only if no sync of it
ran to the end. The feed reader's actions are in its own bar in a tall window
(below), so laptop pose hiding the navigation bar loses none of them.

**Laptop pose: compose (`Compose/ComposeLaptopArrangement.swift`).** With
a horizontal fold across the compose sheet, the body sits above the fold
and From, To, Cc, Bcc, Subject and the attachments below it
(`ComposeFormSection.order(inLaptop:)`, a move of the same five sections
in one `ForEach`, so a fold rebuilds no row and the editor keeps its web
view, caret and undo). The arrangement reads the window's fold and the
form's own pieces with the keyboard ignored, the software keyboard's
frame (`onSoftwareKeyboardChange`, a `Platform/` adapter, which brings
the frame from the screen's coordinates into the window's, the ones the
fold is in, so the two agree where the window does not fill the screen)
and the form's scroll. The body's height comes from where it and the
From header sat at
rest (sampled only at the form's top, idle, with the keyboard down): it
reaches the fold, and any space the rows leave is padding under it that
carries the header below the band (`ComposeLaptopPolicy.bodyFrame`);
compact section spacing keeps Subject clear of the bar. While the
keyboard is down, `ComposeToolbar` puts Cancel, Attach, Edit Message,
Open in New Window and Send in a bar at the bottom and the formatting
controls fold away by value (`collapsed(_:)`); while the software keyboard
is up it fills the space below the fold, so Cancel, Attach and Send go
back to the top bar, the one exception to the no-taps-above-the-fold
rule. Edit Message puts the caret back where it was
(`RichTextEditorController.focusRestoringCaret()`, which makes the web
view first responder so the keyboard rises), or focuses the Markdown
editor. A toast and the send-error banner sit below the fold at rest. A
focused field or body is scrolled above the keyboard when it takes focus
and after a fold, since neither scrolls it there itself, and the keyboard
counts only while something has focus. The bar takes what it shows as
values from `ComposeView`'s body, since a toolbar content type's body
doesn't refresh for the model's reads. Every one of these is a value on a modifier that is always
present: an `if` or `.id` around the body or a field would rebuild the
editor's web view.

**The reader's bar in a tall window: `ReaderToolbarLayout.tallBar`.**
Where the reader fills a window taller than wide
(`\.readerFillsTallWindow`, which `SplitShell` publishes while the list
floats over the reader or sits below a laptop fold), its own bar (iOS 27
and later, where the reader draws its own bar at regular width; earlier
releases keep the system bottom bar) draws the iPhone Duo spec's set in
its order whatever its width: Reply, dispose, Flag, Read, Page Up, Page
Down, the Message menu and Compose. Edit Draft's button is a pencil there,
as everywhere, so a draft's bar doesn't show two Compose faces. The
list's bar, with its Compose, is behind the message or below the fold
there, so the reader's bar carries Compose too, and the display toggles
(remote content, reader view) move to the Message menu to make room. Page
Up and Page Down page the body by 90% of its visible height
(`ReaderPaging`): an HTML body through a script in the app's own content
world, which shares the page's document while page JavaScript stays off,
and a plain-text body through its `ScrollPosition`. The feed reader does
the same where it fills a tall window (`ReaderToolbarPolicy.placement`'s
`fillsTallWindow`): `FeedReaderActionBar` draws Flag, Read, Page Up,
Page Down, the View menu and Compose
(`FeedReaderToolbarLayout.tallBar`), and its navigation bar draws none
of them meanwhile. The View menu stands in for the Message menu there: it
opens up from the bar with Previous and Next nearest its button, which the
feed list answers the way the message list does (`FeedListStepping`, the
same `WindowCommand.step` and `ListStepPolicy`, the open item's last place
kept on the list's model so a fold's move keeps it). Only the reader's own
bar carries the row (`FeedReaderBarItem.inOwnBar`): a tall window on iPadOS
18 to 26 keeps the system top bar, whose View menu stays as it was. Its body no longer runs under the bottom edge at
regular width (`bodyRunsUnderBottomBar` is compact width alone for both
readers), so a turn that brings the bar reflows the body and never
rebuilds its web view. A publisher's page pages through its own scroll
view (`ReaderPaging.scrollTarget`), so nothing runs in the page, and
every web view takes a press once through `ReaderPageGate` (a plain-text
body acts on each change of the request).

**The Message menu: `ReaderMessageMenuLayout`.** The tall bar's menu is
titled Message (`drawsMessageMenu`); everywhere else the reader's menu
stays More actions. In laptop pose it is the one way below the fold to
what the message header holds above it, where nothing may be tapped. Its
rows, from the bar's button outward: Previous and Next, one row of two
buttons that open the message above or below in the window's list (the
list answers `WindowCommand.step`, `MessageListStepping`, walking its
loaded rows to the nearest one its filter shows, with no wrap, by
`ListStepPolicy`, and reports what it can step to for the buttons to dim;
a list put away behind the reader keeps answering and keeps its next page
loading), Show Remote Content (the spec's
Load Images; an HTML body only), Attachments (a row per attachment,
opening it as its chip does through the presenter below:
`ReaderAttachmentsMenu`, with the chip's symbol from `AttachmentIcon`),
Addresses, Move to Folder, Display (Reader View, and Plain Text when the
message has both parts) and More (View Source, View Headers, Print). It
opens up from the bar with its first row nearest the button
(`menuOrderFromBottomBar`, a `Platform/` adapter: `.priority` on iOS,
which macOS lacks). The Addresses submenu lists each address in the
header once, the user's own first: the first of those lays its actions
out under the address as a heading, with no dividers (a divider splits
them into groups the heading doesn't label), so Revoke is one level
down, and every other address opens the header menu's actions as a
submenu. In laptop pose the system keeps a menu to the region below the
fold and scrolls one taller than that region. Links in the body are the
one exception to the no-taps-above-the-fold rule, so the menu has no
Links row.

**Opening attachments: `Platform/AttachmentPresentation.swift`.** The
reader hosts one attachment presenter (`presentsAttachments()`, applied
outside the per-message content) and publishes it as `\.openAttachment`,
which every control that offers an attachment calls: Quick Look on iOS
and visionOS, an invitation with an event in `CalendarEventSheet` (the
rule is `AttachmentOpenRoute`, since Calendar takes no `.ics` from a
third-party app there), and the system's own handler on macOS. A control
reads `\.openAttachment` from inside the presenter, so it must be a view
of its own within the reader's body: the reader's own environment comes
from outside the modifier it applies.

The pure rules (`FoldState`, `FoldPieces`, `FoldSettler`, `FoldHold`) are
tested on the Mac host; the 50 ms confirmation and the 0.6 s grace are
starting values to tune on hardware.

**The side strip: `Platform/VerticalBars.swift`.** On the Duo's outer
display, and on its inner display in a window wider than tall, the
system puts the navigation bar, toolbar and tab bar in one vertical strip
at one side. `verticalBars()`, applied after `foldGeometry()` at the root of
each main window (`SignedInRootView`) and compose window
(`ComposeWindowScene`), publishes the system's own reading
(`toolbarVerticalEdge`) as `\.barsAreVertical` and `\.verticalBarEdge`.
Read the edge, never assume the right: the strip moves with the window
(in landscape it can be on the left). While the bars are vertical the
phone's Search tab takes no search role
(`CompactTab.role(in:barsAreVertical:)`), because the strip can hand that
role's button to the selected tab's own search field (#1963); it is an
ordinary tab there, and opens the Search screen with its field at the top.
The status banners drop the lift that clears the phone's tab bar there too
(`StatusBannerPlacement.bottomInset(in:barsAreVertical:)`): the bar is in
the strip, so nothing holds the window's bottom band.

**A floating stack takes a strip of its own.** The split's columns keep
horizontal bars except the last, whose bar is the window's strip, but on
the inner display a navigation stack floating over the window, rather than
being one of its columns, inherited the window's vertical bars and laid out
a strip of its own down its own trailing edge: its icon items moved into
it, an item drawn as a custom view stayed in a bar at the top, and its
content was inset by the strip's width. The folder panel lost 84 pt of its
320 that way on the device (2026-12-04), so its stack (`FolderPanelStack`)
keeps its bars horizontal (`barsStayHorizontal()`, iOS 27.1
`toolbarVerticalBehavior(.disabled)` on the stack's root: a stack takes the
setting from its top-most view, which is the root while nothing is pushed,
so a view pushed onto the panel would need it too). The closed outer
display, where CI's Duo leg sits, puts the window's bars in a strip but
gives a floating stack none of its own (CI, 2026-12-04), so there
`FolderPanelStackTests` shows only that the setting stays in the panel's
stack, the window keeping its strip and a neighbouring stack unchanged.
That the setting takes the panel's strip away is for the inner display:
the device, or an opened Duo simulator running the same test.

**The reader's actions in the strip.** While the bars are vertical the mail
reader's actions are five separate system bottom-bar items
(`ReaderToolbarPolicy.Placement.bottomItems`): Reply or Edit Draft, Read,
Flag, the dispose action and More, ranked so the strip folds Read and Flag
into its overflow before Reply, dispose and More. The strip draws them near
the thumb and the tabs, on the closed display and in the open display's wide
window alike. The message, the feed article and compose ask a short strip to
give up tabs before their own actions (`stripGivesUpTabsFirst()`, the iOS
27.1 `toolbarVerticalCompressionBehavior`); lists keep the tabs. A laptop fold
changes nothing: its window is tall, so its bars are horizontal, and a system
bottom bar there would span the window, under the list too, so the reader's
own pane bar stays below the crease. Whether an HTML body runs under the
bottom chrome follows the width alone (`bodyRunsUnderBottomBar`), since
flipping it rebuilds the web view and the strip comes and goes without a
shell swap.

**Compose in the strip.** A strip takes only items with a symbol; an item
with a title alone stays in a horizontal bar above the content. So while the
window's bars are vertical, compose's Cancel and Send carry symbols
(`ComposeBarLabel`) and sit in the sheet's strip, Send ranked last to go
(#2259); everywhere else they keep their titles. The label reads the
window's `\.barsAreVertical` (published at the root of a main window and of
a compose window), not the sheet's own `toolbarVerticalEdge`: a label that
followed the sheet's edge saw it go from trailing to nil, and Cancel and Send
dropped out of the bar. Send keeps its symbol while sending, pulsing,
since a spinner in its place drops it from the strip. On iOS 27.1 a sheet
presented with its strip allowed lays the strip out under the status bar
and scrolls title-only items away with the form until the window next
changes size; a plain SwiftUI app does the same. Compose holds its bars
horizontal until it has appeared (`verticalBarsOnceShown()`), which lays
the strip out as a size change does. Remove that once a release fixes it.

**Crease margins: `Shell/Columns/CreaseClearance.swift`.** In book pose
the keep-out is the crease line plus and minus 44 pt: 431.5 to 519.5 on
the Duo's 951 pt inner display, where the list column ends at the band's
leading edge (455.5) and the reader starts there. `SplitShell` keeps both
columns out of it, from the live `\.foldState`, with modifiers that are
always present and only change their value, so a fold never rebuilds the
reader's web view:

- The list column takes a trailing safe area of 24 pt
  (`CreaseClearance.trailingClearance`), so its search field, the folder
  and feed filter bars' controls and its rows' content stop at 431.5. The
  bars' backgrounds still reach the column edge, and so does a row's
  trailing swipe, whose buttons open from the cell's own edge.
- Its bar's trailing items (Mail's Compose, More and `@`; Feeds' Compose,
  Refresh, Mark All as Read and Feed Settings) move to the leading end
  beside Folders. `SplitShell` publishes `\.listBarItemsLead` on the list
  column, and each item asks `ToolbarItemPlacement.listBar(_:leads:)`
  (`Platform/ListBarPlacement.swift`), which answers `.topBarLeading`
  while it leads and the item's own placement otherwise; the ranks that
  keep Compose and `@` in a narrow bar are unchanged.
- The reader column's content starts 64 pt in
  (`CreaseClearance.leadingInset`), past 519.5: the message header, its
  body and the feed article alike. Its system bar is not inset: a feed
  article's inline title starts inside the keep-out. The mail reader
  shows no title there.
- Every confirmation dialog in the shared app layer goes through
  `confirmationPrompt` (`Platform/ConfirmationPrompt.swift`), which takes
  SwiftUI's `confirmationDialog` arguments and presents an alert instead
  while a fold runs top to bottom through the window
  (`ConfirmationDialogPolicy.presentsAsAlert`). The popover lands on the
  crease; the system centres the alert on the leading page. A question
  keeps the style it opened with if the device folds or opens while it
  is up. Its actions are the dialog's own, so the back-out button keeps
  `ConfirmationDialogPolicy.backOutRole`, which is no role on iOS: the
  alert draws it, but a hardware keyboard's Escape does not press it.
  SwiftUI runs an alert's or a dialog's action before it dismisses, so
  actions that read the pending item still find it.
  `ConfirmationPromptTests` fails a direct `confirmationDialog` anywhere
  in `CabalmailUI/`.
- The compose sheet takes the trailing page, starting 8 pt past the crease
  line, so its form starts past the keep-out (`startsPastCrease()`,
  `Shell/Columns/CreaseLeadingInset.swift`, from its own place in the
  window); its Cancel and Send are in the strip at the outer edge (#2262).
- The floating folder panel ends where the keep-out starts
  (`FolderPanelWidth`), so its rows, header row and gear need no
  clearance of their own. It reads the division rather than the fold, so
  it is the same width lying flat.

With the addresses inspector open the list ends short of the crease and
the reader runs across it, so neither column is inset (Decision 10 in the
plan). Laptop pose, a flat or closed Duo and every other device have no
vertical fold, and every rule here but the folder panel's answers zero or
false.

### Extension-shared values: the `CabalmailShared` module

The app extensions don't link CabalmailKit, which keeps them small and
keeps the Kit's resource bundle out of them. What an extension and the
app must spell identically lives instead in `CabalmailShared`, a second
library product of the `CabalmailKit` package
(`apple/CabalmailKit/Sources/CabalmailShared/`):

- `AppGroup.identifier`, the App Group whose `UserDefaults` suite the
  apps write and the extensions read.
- `ExtensionControlDomainStore` and `PrivateLinkTokenStore`, the two
  stores the Safari web extensions' native handler reads: the control
  domain the app signed in to, and the private-link token rows (#1765).
  The app writes both. `extensions/shared/test/privateLink.test.ts` reads
  the token store's source by path to check its token alphabet, and
  `extensions.yml` runs that test on a pull request that changes the
  file, so a move updates both paths.
- `PushHandoff` and `PushTokenPayload`: where the app leaves the API URL
  and the Cognito ID token for the notification service extensions (the
  defaults key, the keychain service, account and access-group suffix),
  and the JSON the token is stored as. `PushEnrichmentStore` writes them;
  `CabalmailNotificationService/NotificationService.swift` reads them.
- `PushMessageCoordinates` and `PushEnvelope`, the two push wire formats:
  the payload's `msgRef` (folder, uid hint and `msg_id`; a uid of 0 or an
  empty `msg_id` reads as none), which is also the `/push_envelope`
  request body, and that endpoint's reply. The notification extension
  parses, sends and patches with them; the Kit's `fetchPushEnvelope`
  sends and decodes with them; the app's `PushMessageRef` parses through
  them and the macOS in-app enrichment writes with them.

How it is linked:

- **The Kit depends on it**, so the apps and the watch get it inside the
  Kit and link nothing new.
- **The two notification service extensions and the two Safari web
  extensions link the `CabalmailShared` product** and import it, never
  the Kit. It is a static product with no
  resources, so its code lands in each extension's own binary and
  nothing new is embedded or signed.
- **Keep it Foundation only**, with no resources, no logging (the
  `os.Logger` lint rule exempts only `CabalmailLog` and the notification
  extension) and no UI imports, and leave its product type automatic. A
  resource would add a bundle to every extension, and a dynamic product
  would put a framework inside each `.appex`, which App Store upload
  rejects.
- **Entitlements keep their literals**, since a plist can't import a
  module: the App Group is in six entitlements files and the keychain
  group in four (both apps and both notification extensions). No test
  reads them, so change them by hand with the module.
  `PushHandoffContractTests` pins each Swift constant to the shipped
  value, so a change on the code side fails the Kit tests instead of
  quietly turning every enriched notification back into "New mail".
- **The Kit's xcodebuild test scheme is `CabalmailKit-Package`.** With two
  library products, Xcode gives only that scheme a test action, so
  `apple.yml` and `scripts/build-apple.sh` run
  `xcodebuild test -scheme CabalmailKit-Package` from
  `apple/CabalmailKit`. `swift test` is unaffected.

### Runtime configuration: published `config.json`

The React app loads runtime configuration from `/config.js` on CloudFront.
`config.js`'s body happens to be valid JSON, so Terraform also writes a
sibling `config.json` object from the same template variables (see
[`terraform/infra/modules/app/s3.tf`](../terraform/infra/modules/app/s3.tf)).

The Apple client fetches `https://{control_domain}/config.json` on first
launch and caches it in `UserDefaults`. The same IPA works against
dev/stage/prod by pointing at a different control domain — only the
bootstrap URL differs. The schema is modelled by
`CabalmailKit.Configuration`.

### Cognito: hand-rolled `USER_PASSWORD_AUTH`

The Cognito pool is provisioned with `explicit_auth_flows =
["USER_PASSWORD_AUTH"]` (see
[`terraform/infra/modules/user_pool/main.tf`](../terraform/infra/modules/user_pool/main.tf)),
so the wire surface reduces to JSON POSTs against
`https://cognito-idp.<region>.amazonaws.com/`. `CognitoAuthService` drives
that directly — no AWS SDK dependency, no ~2 MB extra binary. The
`AuthService` protocol leaves room to swap in Amplify later.

### Mail traffic: the Lambda API, not IMAP or SMTP

`CabalmailKit` speaks no mail protocol. `ApiBackedImapClient` adapts the
same Lambda endpoints the React app uses (`/list_folders`,
`/list_envelopes`, `/fetch_message`, `/set_flag`, `/move_messages`, ...)
onto the `ImapClient` protocol, and `CabalmailClient.send(_:)` posts to
`/send`, which does the Outbox append, SMTP submission and Sent move
server-side. Issue #371 made the switch after the earlier hand-rolled
`NWConnection` IMAP and SMTP clients proved unreliable across network
transitions and sleep/wake; that stack has since been deleted.

### API errors: what a failed request throws

Every Kit API request throws `CabalmailError`, with one deliberate
exception: a lost `/set_rules` race throws `RuleSetConflictError`. (A
Cognito 2xx that isn't JSON still escapes as a Foundation error, #1902.)
The user-facing copy for every case is the enum's `LocalizedError`
conformance in `Models/Errors.swift`. Most views show
`error.localizedDescription`; some word particular cases themselves,
among them the sign-in form (`SignInErrorText`), the sign-up screens
(`SignUpErrorText`), the composer
(`ComposeViewModel.describe`), Siri (`IntentError`), the feed views
(`FeedErrorText`) and the message list's bulk actions.

- **The Lambda API or S3 said no: `.http(status:body:)`.** Any non-2xx
  from the Lambda API, or from a presigned S3 URL, that the next two
  bullets don't cover, with `body` the reply as text. Its copy is the
  body's `status` string, or its `message` string when there is no
  `status`, if that string is more than one word: a one-word `status`
  such as `unable` doesn't fall through to `message`, and a handler's
  `{"Error": ...}` body isn't read (#1918). Otherwise it is "The server
  couldn't complete that request (NNN)." The callers that act on a
  particular failure compare the status: a 409 `duplicate_in_flight` from
  `/send` becomes `.sendInFlight`, a 409 from `/set_rules` becomes
  `RuleSetConflictError`, and a 400 from `/fetch_bimi` is cached as "no
  logo".
- **A failure carrying a code: `.server(code:message:)`.** Three sources
  produce it: the RSS API's error tokens (`not_a_feed`,
  `needs_credentials`, ...), which `FeedErrorText` maps to copy; Cognito's
  exception names (`NotAuthorizedException` is `.invalidCredentials` or
  `.authExpired` instead, and an unreadable reply gets the code
  `Unknown`); and the `config.json` fetch, with its HTTP status as the
  code. Some views show `.server`'s message as written: Siri, the feed
  views for a token they have no copy for, and the sign-in form (bare for
  a Cognito trigger's copy, after "Server error:" otherwise; a mistyped
  second-factor code gets its own sentence). An RSS token carries the
  reply's `Error` sentence and every other Lambda API failure is `.http`,
  so none of them shows a raw Lambda API reply.
- **Two Lambda API statuses are handled first.** A 401 forces a token
  refresh (one shared by a burst of 401s) and replays the request once; a
  401 on the replay announces the session's expiry and throws
  `.authExpired`. A 503 with `{"status": "maintenance"}` is
  `.maintenance(message:)`, whose message is shown as written. A
  presigned S3 URL gets neither: its 401 or 503 is plain `.http`.
- **A 2xx that didn't parse: `.decoding`.** Every strict decode of a
  Lambda API reply, the RSS endpoints included, goes through
  `URLSessionApiClient.decodeReply`, which names the endpoint
  ("list_envelopes returned an unexpected reply") and writes where the
  decode stopped (its kind and coding path, never a field's value) to
  `CabalmailLog`. A few
  reads are lenient on purpose and fall back instead. The `config.json`
  fetch and the Cognito calls decode on their own paths. A URL the API
  hands back for the client to fetch (the presigned message, attachment,
  inline-image and upload URLs, and the BIMI logo) is followed only when
  it is absolute `http` or `https` with a host
  (`URL(followableReplyString:)`). Anything else fails the call as
  `.decoding`, which for `/fetch_bimi` is a lookup the cache retries
  rather than a cached "no logo".
- **No answer: `.network`.** `URLSessionHTTPTransport` turns every
  `URLError` but the caller's own cancel into `.network`. A dropped
  connection, a timeout or a cancel nobody asked for is retried once first
  when a second copy of the request is safe to send: every GET, the
  presigned S3 requests, and the writes and Cognito operations
  `RequestReplayPolicy` lists. Any other write is sent once, since its
  first copy may have landed. [request-replay.md](request-replay.md) has
  the table. A reply that isn't HTTP at all is `.transport`.
- **The caller gave up: `.cancelled`.** Only when the request's own task
  was cancelled, as when SwiftUI tears down a view's `.task`. Callers that
  stay quiet on a cancel read `Task.isCancelled` rather than matching
  `.cancelled`, because some paths answer a cancel with something else:
  the folder list, for one, falls back to its saved copy.
- **This device's storage failed: `.storage`.** A keychain call, or a
  SQLite call in the feed store; see the storage section below.

A first send (`CabalmailClient.send(_:)`) treats `.network`, `.transport`,
`.cancelled`, `.sendInFlight` and `.storage` as "queue the message in the
outbox and retry" (`CabalmailClient.shouldQueue`). Any other error is
thrown to the composer, which stays open and shows it. A message already
in the outbox is retried by `SendQueue`, whatever the error, until
`Outbox.maxAttempts` (a `.sendInFlight` answer doesn't spend an attempt),
then marked failed and offered back to the user (`FailedSendBanner`). A
queued message the server accepted is not sent again by the queue that
sent it, even if its outbox file can't be deleted: that queue logs the
failure once and retries only the deletion, `Backoff.base` apart. The
guard lives in that queue's memory, so a new queue over the same outbox
(after a relaunch, for one) sends such a file again, and the server's
600-second Message-ID dedupe is what keeps a prompt resend from delivering
a second copy.

### Storage: Keychain for secrets, on-disk Codable for mirrors

- Cognito tokens: one JSON blob in the data-protection keychain
  (`KeychainSecureStore`, `kSecUseDataProtectionKeychain = true`). A
  keychain call that fails (any OSStatus but success, or not-found where
  that means absent) throws `CabalmailError.storage`, never `.transport`:
  the launch restore counts `.transport` as "offline" and passes, and a
  refresh whose new tokens can't be saved must not (#1808). The restore
  lands such a failure on the error status with the tokens kept; its first
  token read is a `try?`, so a keychain that can't be read at all (before
  the first unlock after a restart) stays signed out instead.
- Username and password: neither is stored. `CognitoAuthService`
  scrubs the `imap.username` and `imap.password` items older builds
  wrote.
- Envelopes: per-folder JSON files in the account directory (below),
  keyed by UIDVALIDITY — the reconnect flow (`STATUS` + UID FETCH since
  UIDNEXT) drops straight onto this.
- Bodies: per-folder directory of raw `.eml` files, LRU-evicted by mtime
  when the total exceeds a configurable cap (default 200 MB).
- The account directory: the envelopes, bodies and saved folder state of
  an account are in `Application Support/Cabalmail/accounts/<name>/`
  (`AccountDirectory`), where the name is a SHA-256 of the normalized
  server and the username as typed (`AccountIdentity.directoryName`). The
  session lifecycle tells the client factory whose client it builds, and
  every client of one account shares one set of stores and one Spotlight
  indexer (`AccountStoreRegistry`). The directory lasts as long as its
  account is the one the install remembers. Sign-out closes the stores,
  renames the directory to a being-deleted name and removes it; another
  account's directory goes once a sign-in as someone else has succeeded;
  and a launch, before its first client is built, removes every directory
  but the remembered account's and moves in what a build from before the
  directory left in the root (`AccountDirectory.prepareAtLaunch`). A
  launch that finds the session expired keeps the directory. The outbox,
  drafts, address list and feed store are in the root, shared, and emptied
  by the wipes.
- Feeds: one SQLite file, `rss/rss.sqlite` in WAL mode, behind `RssStore`.
  `Persistence/SQLiteDatabase` is the Kit's one wrapper over the C API,
  and every failure it meets is thrown as `CabalmailError.storage`, so a
  store built on it never hands a caller a raw SQLite error. Writes that
  must land together run in `transaction { }`: it takes the write lock at
  the start (`BEGIN IMMEDIATE`) and rolls back when its body throws. The
  schema is a list of `SchemaMigrator` steps keyed on `user_version`, each
  step atomic with its version write; the caller says what a file from a
  newer build means, and the feed store refuses one. The feed store is at
  schema 7.
- A feed item's custom flags (`RssItem.flags`) are palette slots, the
  vocabulary mail keywords use, kept as a JSON list in `items.flags`; the
  system flag is not among them, since on a feed item it is `isFavorite`.
  A list narrowed to a flag asks the store for it (`ItemQuery.flag`, a
  `FlagCriterion`: one slot, or any flag) and for its count
  (`flagCount`). The query finds a slot between its quotes in that text,
  so the text's shape is part of it: compact, sorted, `[]` when empty.
  The column is the row's last, after the bodies, so the query asks
  SQLite for its length first (`octet_length`, read from the row's
  header) and reads the text only of items that carry a custom flag.
  A change to one (`RssSyncEngine.setFlag`) is written with a `pending`
  row of kind `flag` that names its slot, in one transaction. The queue
  keeps one change per item and slot, the latest, and the drain sends
  each as an add or a remove of that slot, at most 100 items a call, so
  two devices that change different flags of one item both take effect.
  What the server reports for an item, in a listing or the state sync, is
  laid under the changes still queued, slot by slot (`RssStoredFlags`): a
  slot with a queued change stays as that change left it, and every
  other slot is the server's. The schema 7 step also empties each feed's
  state-sync cursor, so the first sync after the upgrade pulls every
  state row again: the older build read those rows without their flags
  and stepped past them, and a flag another device set before this one
  was upgraded would otherwise never arrive.
- The server refuses a whole `/rss_set_item_state` call that adds a flag
  its palette does not hold, which is what a flag deleted on another
  device leaves in the queue. It names the slots, and the API client
  throws them as `RssFlagRefusal`. A flag created on this device while
  the settings push was failing is refused the same way, because the
  server has not been told of it yet (#2421), so before it drops
  anything `RssPendingDrain` asks the app, through the hook
  `RssSyncEngine.setUnsentSettingsPush` that `PreferencesSyncCoordinator`
  installs, to send any settings change still waiting
  (`RssUnsentSettings`). Sent: the batch goes again once, and a refusal
  after that is final. The coordinator also answers "sent" for a minute
  after the server took a flag list from this device, since that push
  may have landed between the refusal and the question. Still unsent: the refused adds stay queued, on
  their items, and the rest of the batch goes now. Nothing waiting (or
  no hook): the drain drops those queued adds, takes the flags off their
  items again in the same transaction, and sends the rest of the batch,
  because the refusal would otherwise hold every later change. It asks
  once a batch. Any other failure leaves the queue as it was.
- A feed store that cannot be opened is set aside, not deleted. The file
  holds a cache of server state and also the queue of read and flag marks
  not yet sent, which nothing can refetch. `RssStore.openRecovering`
  moves a file that is damaged, half-migrated or from a newer build into
  `rss/set-aside/` with its `-wal` and `-shm` files and starts a new one.
  Every open then reads the queue of each set-aside file the build can
  read, puts it in front of the live queue (for one item and kind, and
  one slot when the change is to a custom flag, the later change stays),
  shows it on the items, and deletes the file, and the directory with the
  last one; of the files it cannot read it keeps the newest three. A file
  from before schema 7 has no slot column and is read without one. So a
  tester who installs an older build and comes back keeps unsent feed
  marks, once both builds have this: release 1.50.0 is the first that
  sets a schema 7 file aside, and an earlier one deletes it. Sign-out and
  a sign-in as a different user delete the set-aside files with the rest
  of the feed store, in one transaction for the rows.
- A debug build launched with `-CabalmailFailNextWrite <table>` (for
  example `pending`, the feed store's queue of unsent marks) fails the
  next write to that table, once for the process, so a failed write can
  be shown live. Settings > Diagnostics > Debug Log says that the switch
  is armed and, when it fires, which table's write it failed: the feed
  list drops a failed mark's error, so the row staying as it was is all
  the screen shows. Release builds do not contain the switch
  (`Persistence/SQLiteFaultSwitch.swift`).

### New-mail polling: `AsyncThrowingStream` over folder status

There is no IDLE. `ApiBackedImapClient.idle(folder:)` polls folder status
and yields an `IdleEvent` when `UIDNEXT` advances or the message count
drops; `MailboxWatcher` turns those events into refresh ticks and applies
the reconnect backoff, and the folder's poller (`FolderPoller`) coalesces
bursts of ticks into one STATUS for every list showing the folder.
Terminating the stream cancels the polling task.

### Rich-text editor: WKWebView contenteditable + fetched marked/turndown

`ComposeView` ships a dual-mode body — segmented "Rich Text" / "Markdown"
tabs — to match the React composer feature-for-feature. The rich pane is
a `contenteditable` `<div>` inside a `WKWebView`, driven by a SwiftUI
toolbar (`RichTextToolbar`) that calls `document.execCommand` through
`RichTextEditorController`'s JS bridge. The markdown pane is a plain
`TextEditor`; drafts persist as Markdown either way (the rich pane is
re-seeded from the markdown source on open).

At send time, `ComposeViewModel.computeMessageBodies()` runs the same
four-way table the React `handleSend` applies: both-empty, rich-only
(text body derived via turndown), markdown-only (html body derived via
marked + flattenParagraphs + styleParagraphs), or both-filled. So every
outgoing message ships with both MIME parts populated and no recipient
sees a blank message because their mail client preferred `text/html`.

The editor page runs its own script, so markup that comes into it is
treated as somebody else's. `setHTML` (the reply, forward and mailto
seeds, a reopened draft, Import from Markdown) and an HTML paste or drop
parse it in an inert `<template>` and keep only formatting elements and
attributes ("inbound HTML" in `editor-bridge.js`). The page's content
security policy (`editor.html`) refuses inline script and requests made
from script, and the controller lets the web view load the editor page
once and go nowhere after that. In a reply or forward, `setHTML` also
turns an image that would load from the network into its alt text or
address and drops inline style, which can fetch too
(`setHTML(_:blockingRemoteImages:keepingImagesFrom:)`), so quoting a
message fetches nothing from its sender's servers. The images in the
user's own signature stay, and a new compose, a mailto, a reopened draft
and a paste keep theirs.

#### Dropped and pasted files, and inline images

Files dropped or pasted onto the rich pane never go into the page as the
page received them (WebKit's own insertion of a file skips the
sanitizer). The page names them (`dropStarted`), reads them one at a time,
refusing one over 50 MB unread, and hands each over the bridge
(`droppedFile`); `EditorFileDrops` delivers each named file to the host
once, as unreadable if the page's process stops first. The host
(`DroppedAttachment.takeEditorDrops`) holds Send and the move to a window
for the named files (`pendingDrops`), then decides. An image goes inline:
JPEG, PNG and GIF as they are, any other image the device can read (HEIC
from the photo library, WebP, TIFF) re-encoded off the main actor as a
JPEG at most 4096 pixels on its longest side (`InlineImageEncoding`). It is stored under a new Content-ID
(`ComposeInlineImages`), and the page shows it where it was dropped as
`<img src="cid:<id>">` (`placeDroppedImage`), which it builds itself and
only for a `cid:` the host names. `InlineImageSchemeHandler` serves those
`cid:` loads from the composer's store, so the editor holds the reference
the message carries, unchanged by Markdown round trips. Anything else is
attached. A drag that carries markup as well (a selection from a page or
a document) takes the paste path instead; a drop onto the Markdown pane
attaches, like a drop onto the form's rows.

At send and draft save, only the images the HTML body still shows go on
the wire, each as an attachment with its `content_id`; the Lambda
(`lambda/api/_shared/compose.py`) sends those inline in a
`multipart/related` beside the HTML. A deleted image stays in the store,
so undo can bring it back; the size warning counts only the images the
body showed after its last edit, which the page reports with each `input`.
A reply, a forward and a resumed draft keep the message's inline images
(`MimeAttachmentPlan.inlineParts`) that their seeded body shows, and leave
the rest out, as a quote always did; a resumed draft also carries its
attachments.

#### Why a WKWebView instead of native NSTextView / UITextView

Native rich-text editing on Apple platforms means `NSAttributedString`,
and the `.data(from: ..., documentAttributes: [.documentType: .html])`
round-trip emits HTML with heavy inline-styled spans that doesn't
visually match what the React composer produces. Matching React's
specific rules (Enter as hard-break in plain paragraphs but new-list-
item inside lists, blank-line paragraph boundaries collapsed to
`<br><br>`, ZWSP placeholder trick to defeat turndown's adjacent-
newline collapsing) by hand against `NSAttributedString` is a much
larger surface than letting the same JS libraries run inside a
contenteditable.

#### Why marked + turndown are fetched, not committed

`apple/CabalmailKit/Sources/CabalmailKit/Compose/WebAssets/` is the
SwiftPM resource directory `editor.html` looks up its sibling scripts
from. `editor.html`, `error-relay.js` and `editor-bridge.js` are
first-party and committed; `marked.umd.js`, `turndown.js`, and their MIT LICENSE files
are gitignored and materialize at build time from
`react/admin/node_modules/` via `apple/scripts/sync-vendored.sh`.

The version pins live in `react/admin/package.json`. The React composer
already lists these exact libraries as runtime dependencies, so we get
three useful properties for free by making React's manifest the single
source of truth:

- **Dependabot already watches `react/admin/package.json`** and opens
  PRs against it when CVEs land for marked or turndown. The next
  `apple.yml` run after that PR merges pulls the patched bytes
  automatically.
- **No drift between the Apple copy and the React copy is possible.**
  The CI sync step always copies from a freshly-installed
  `node_modules`, so the Apple WKWebView and the React TipTap editor
  cannot diverge on the underlying library version.
- **CodeQL doesn't scan a vendored third-party library we don't
  maintain.** The bytes aren't in the repo for it to alarm on.

We considered the obvious alternative — committing the JS verbatim
into the resource directory with a CI drift-check that diffs against
`react/admin/node_modules/` after `npm ci`. That works, but it requires
exactly the same `npm ci` step in CI, just to *verify* what we could
have *produced* instead. The fetched-not-committed design pays the
same CI cost and produces a strictly cleaner repo (no committed
upstream bytes, no manual sync flow on version bumps).

The one cost we explicitly accept: a fresh clone can't `swift test`
the kit before running `apple/scripts/sync-vendored.sh`. The error is
self-explanatory (SwiftPM names the missing resource) and the script
is a one-liner; the Bootstrap section covers it.

A root-level `vendor/` directory was also considered. SwiftPM requires
resources to live inside the target's `path:`, so a root vendor would
need symlinks (`Resources/marked.umd.js -> ../../../../../../vendor/...`),
and the kit would stop being self-contained. With these particular
libraries now sourced from npm via the React manifest, the symlink
convention has even less to recommend it. Revisit if a non-JS,
non-npm-managed vendored dep ever appears.

### Drafts: local buffer + cross-device sync

`CabalmailKit.DraftStore` persists drafts as Codable JSON under the app
support directory, keyed by UUID. `ComposeViewModel` autosaves every 5 s
while the sheet is open, so a mid-compose app kill is recoverable — this
local copy is the live editing buffer and the crash-recovery story. A local
save that fails is logged when it starts failing and when it recovers, not
on every tick (`DraftStore.autosave(_:)`); the composer shows nothing,
since the server copy keeps saving on its own schedule.

Drafts also sync across devices through the `/save_draft` Lambda, which
owns a server-side lifecycle on the top-level `Drafts` mailbox. Server
saves fire on compose close-without-send (always) and on a 60-second
debounce while composing (skipped while the body is empty, while a send
is in flight, or while another server save is running). The sync is
last-writer-wins keyed on the returned `(uidvalidity, uid)`: each save
passes the prior copy's coordinates as `replaces_*`, so the Lambda
appends the new copy before expunging the old under a UIDVALIDITY guard
whose worst-case failure is a duplicate draft, never a lost one. Opening
a message in `Drafts` offers **Edit Draft**, reseeding compose from the
fetched copy — recipients and subject from the envelope, Bcc and
threading from the headers, body from the Markdown text part. Because
both first-party composers are Markdown-canonical the round trip is
lossless. See `docs/draft-sync-and-threading.md`.

### Sent-folder copy: server-side via `/send`

Neither mail tier auto-APPENDs to `Sent`. The `/send` Lambda owns the
whole outbound shuffle — Outbox APPEND, SMTP submission, and the Sent
copy (staged to S3 and written by a decoupled queue consumer, see
`lambda/api/append_sent`) — so `CabalmailClient.send(_:)` posts the
compose payload and does no client-side APPEND. Sending from a synced
draft passes the draft's `discard_draft_*` coordinates so the server
best-effort expunges the Drafts copy once delivery succeeds.

### Compose scene

- `CabalmailKit.ReplyBuilder` (pure value-type helper) turns an incoming
  `Envelope` + its decoded plain-text body + the user's owned addresses
  into a seeded `Draft`. Handles `Re:` / `Fwd:` idempotent prefixing,
  `In-Reply-To` / `References` threading, reply-all deduplication /
  self-exclusion, and the "default From to the original's addressee" rule
  that makes the on-the-fly-From idiom reusable across a whole thread.
- `CabalmailUI/Compose/ComposeView.swift` renders the SwiftUI form. The
  From field (`FromPicker`) opens `FromAddressList`, a popover (a sheet on
  iPhone) whose filter field narrows the addresses by address or comment
  (`FromAddressFilter`, the address sidebar's matching); its first row is
  always "**Create new address…**" (matches `docs/README.md`'s
  primary-action framing). Attachments land via
  `PhotosPicker` (images) and `fileImporter` (arbitrary documents);
  mime-type derived from `UTType` for file imports.
- `CabalmailUI/Compose/ComposeSnapshot.swift` is what a
  `ComposeViewModel` starts from: a seed's fields
  (`init(seed:preferences:)`, the one place the signature preference is
  added), or a live composer's whole state when Open in New Window moves
  it to a window (`capture(from:)`), so a moved draft is neither signed
  again nor has its rich pane rendered again from the Markdown.
- `CabalmailUI/Addresses/NewAddressSheet.swift` mirrors the React app's
  `Addresses/Request.jsx` — username / subdomain / domain / optional
  comment, with a **Random** button that seeds alphanumerics so the
  mint-an-address flow stays a one-tap affordance.

### Preferences storage: account-scoped `UserDefaults` + server sync

`CabalmailKit.Preferences` persists through a pluggable `PreferenceStore`
protocol. Production uses `UserDefaultsPreferenceStore` — plain local
`UserDefaults`, nothing else; settings never touch iCloud. Storage is
scoped per Cabalmail account: `Preferences.activate(controlDomain:
username:)` runs on sign-in / restore and switches every read and write
to that account's own keys (the shared key plus a stable hash of
domain + username), so two accounts on one device can never see or
overwrite each other's settings. Cross-device sync rides the Cabalmail
account instead: `PreferencesSyncCoordinator` stores the settings per
Cognito user on the server (`/get_preferences` / `/set_preferences`;
the server's side of the contract is
[settings-sync.md](settings-sync.md)), pulls on login and on return to
the foreground, and pushes local edits after a debounce.

**A device sends only what was changed on it, and says which version of
the row it was built on.** `Preferences` keeps a `SettingsSyncLedger`
per account: the row as this device last saw it (its `app` map and its
version) and the wire keys a user's edit has changed that the server
has not taken. It is a scoped key in the same local store, never in the
`app` map, so it survives a relaunch and belongs to one account. An
edit is recorded where it is stored (`Preferences.persist`), by
comparing every synced value before and after, so it is recorded
whether or not a session's coordinator is listening yet, and a gate
that opens (below) owes only the key whose value the user changed.
`hasUnsentChanges` is true while any key is owed.

- **A pull** takes the row's value for every key that is not owed and
  leaves the owed ones alone (`Preferences.take`), so it never waits
  for a push and is never held by one that fails or is refused. A row
  older than the one already held, an answer overtaken on its way, is
  dropped. A stored value the row has no key for is the only copy there
  is, and becomes owed.
- **A push** carries the owed keys at their values now
  (`unsentChanges()`), never the whole map, with `expectedVersion`. The
  server merges per key, so every key the push does not name keeps the
  value another device gave it.
- **Nothing is sent before this device has read the row.** A device new
  to the account holds defaults, not the account's settings, so a push
  asked for first makes the pull itself, and waits if that fails
  (#2452).
- **A push built on an older row is refused** with a 409 that carries
  the row as it is. The coordinator takes it as it takes a pull and
  sends again on its version, up to three times in one push (#2464).
- **The flag list is merged, not replaced.** It is one key, so when it
  is owed and the row's copy has changed too, `FlagPalette.merged`
  makes one list of the two against the list this device last saw: a
  flag this device changed, added or deleted is as this device has it,
  every other is as the row has it, and where both changed the same
  flag this device's wins. The order is this device's when it reordered
  the flags, and otherwise the row's. Two flags added on two devices
  are two flags, though both apps give a new flag the first free slot
  and so the same one: the row's keeps the slot and this device's moves
  to the next slot neither list uses.

Pushes go one at a time, and whoever asks for one while it is out waits
on it. The triggers are a local edit's debounce, the connection coming
back (an offline-to-online change of `Reachability`, not its first
value), a pull (`start` and `reconcile` pull, then push), and the feed
queue's question before it drops a refused flag add (see the feed
store's refused-add bullet). When a request lands and something is
still owed, an edit made while it was out, the same push sends again at
once (#2440); a failure or the session's end stops it. A 400 is a
refusal, not a failure: `set_preferences` refuses the whole request
when one value breaks its rules, and the same changes would be refused
again, so the coordinator keeps them for the session and no trigger
sends them again until one of them changes; an edit made while the
refused request was out has already changed them, and goes in that
push. The next session's start sends once more (#2439). A push still
out when its session ends answers into nothing: it settles no owed key,
which by then may be another account's, and a sign-in over a wired
session stops the old coordinator before it activates the new account's
scope.

Against a server that predates the version (it answers none), a push
still carries only the owed keys and names no version. A build up to
1.53.0 recorded only that something was unsent, in a mark of its own;
the first row read after the update turns that mark into the keys:
every stored value that differs from the row.

The five "syncable" gates (`flag_palette`, `rss_mark_as_read`, the
all-feeds filter and order, the swipe bindings) keep a key out of
`appPreferencesPayload()` until the server or the user has introduced
it. They open again at `reload()` when the account's store holds a
value for the key (#2437), and `activate` closes them when the account
changes, so one account's open gates never put its keys in the next
account's payload.

The values a user types are held to those rules in the Kit
(`ServerTextRules`): a flag's name and the signature drop control
characters and are cut by code points, as the server's `len()` counts,
at a character boundary. `Preferences` applies them on every write and
at `reload()`, so a value an older build stored is mended at the next
launch, a stored empty name becoming "New flag", or "Flagged" on the
built-in flag. The flag editor never stores an empty name: an emptied
field writes nothing, and neither does text the rules reduce to nothing,
and leaving the editor with the field empty gives back the name it
opened with.

The name field's state is `FlagNameField`, a value the editor keeps in
`@State` and `FlagNameFieldTests` drives directly: whether the user has
emptied the field, the name to give back, and the name the field's own
last write left. A flag's name that differs from that last one came by
another route, Reset to Default or a pull that brings a rename from
another device, and is the newer name: the field shows it, it becomes
the name to give back, and leaving writes nothing older over it (#2448).
The pull that follows this device's own push brings back the name the
field last wrote, which is no rename, so the field stays empty. Reset to
Default goes through the same value, so the field shows the default name
even when the reset left the name as it was. Leaving settles the name,
and a later visit to the same editor opens on the name the flag has
then.

Every scene that can restore a session hands the app's `Preferences`
to it first (`AppState.usePreferences`): the main window's root and the
compose window, which the system can restore at launch or open for a
`mailto:` link before any main window exists. A session wired before
any of them did starts its coordinator when the first one does.

All of this has known corners, each with its issue. A device running
a build that sends the whole map can still put its older values over
the row, whatever newer builds do; the server takes such a push as it
always did (see [settings-sync.md](settings-sync.md)). While the flag
editor's name field is empty the flag holds the last name the field
wrote, a stub when the letters were deleted one at a time, and only
leaving the editor puts the opening name back, so an app that ends with
the editor open and the field empty leaves the stub as the flag's name;
whether closing the Mac's Settings window with the editor open counts
as leaving has not been run. And because a cut keeps whole characters,
a combining mark typed onto the character that ends at the limit
removes that character, in a flag's name and in the signature (#2448).
While a push is out, typing in the signature or a flag's name sends
requests back to back (#2449). While a change stays refused, a flag add
the server refused stays in the feed queue and is sent again at each
drain (#2451).

A single `@Observable` class is used in preference to `@AppStorage`
property wrappers because multiple views (compose, message detail,
message list) need to read the same preference on the same code path,
and the SwiftUI 18 `@Observable` macro makes sharing a `Preferences`
instance across the environment cheaper than keeping a property wrapper
in each view.

### Text size on the Mac: `AppTextSize`

macOS has no Dynamic Type, so the Mac offers its own text size in
Settings > Appearance (`HostPlatform.offersAppTextSize`; no other
platform shows it). It is a five-step ramp of ratios (`AppTextSize`,
Extra Small to Extra Large), with Medium meaning exactly the size each
surface drew at before the setting, so a step scales whatever size a
view already uses rather than pinning one.

There are two sizes. **Message text** covers message content: message
bodies (HTML and plain text), feed articles in reader styling, and the
composer. The publisher's own page in the article view is left at the
publisher's sizes. **Interface text** covers the app's own text everywhere
else. Native chrome (menus, toolbars, alerts) is out of reach and out of
scope for both.

- **Storage.** `AppTextSizeStore.shared`, an `@Observable` store over
  device-wide `UserDefaults` (`AppTextSize.contentDefaultsKey`), not
  `Preferences`: the right size depends on the display, not the account,
  so it is neither account-scoped nor synced. Views and commands read the
  store, never `@AppStorage`: an `@AppStorage` property in the View
  menu's `Commands` looped SwiftUI's update cycle forever when the app
  hosted the test bundle.
- **Delivery.** Every scene root applies `.appTextSize()` beside
  `.themedAppearance(_:)` (a scene is its own environment root), which
  reads the store into `\.contentTextSize` and `\.interfaceTextSize`.
  `\.contentTextScale` is the Dynamic Type body ratio times that step's
  scale, and is what the HTML reader, the article reader and the
  composer hand to `ReaderTextScale` / `setTextScale`. The plain-text
  body uses `Font.contentBody(_:)`, which stays on `.body` at Medium.
- **Interface text: `appFont(_:)`.** SwiftUI's text styles are fixed
  sizes on macOS (`dynamicTypeSize` changes nothing there), so every
  `.font(.caption)` in `CabalmailUI` and `CabalmailMac` is
  `.appFont(.caption)` instead (with `weight:`, `monospaced:` and
  `monospacedDigit:` for the variants). At Medium it is exactly the text
  style, so the default look and iOS Dynamic Type are unchanged; at
  another step it is the platform's size for the style times the step's
  scale, in the style's own weight, never below 9pt. The scene root also
  sets the body at that size as the default font, for text that names
  none. The `raw_text_style_font` SwiftLint rule fails a raw text style
  in those two folders; fixed `.system(size:)` fonts stay allowed for
  text tied to fixed geometry (avatar initials, a glyph in a fixed
  circle). Geometry that `@ScaledMetric` scales on iOS scales with the
  interface size on the Mac too: the message list's row height
  (`MessageListView.rowHeight(base:at:)`) and the reader header's
  trailing-column threshold.
- **Text a container styles itself: `appFontWhenScaled(_:)`.** It leaves
  the container's font alone at Medium and sets the named style at the
  interface size otherwise. Three places need it. A form's section
  headers and footers would otherwise take the root's default font and
  lose their look (bold header, small footer): every header and footer
  closure is wrapped in `FormSectionHeader` / `FormSectionFooter`
  (headline and subheadline), `Section("Title")` is
  `Section(formHeader: "Title")`, the `string_titled_section` SwiftLint
  rule bans the string form outside menus, and
  `FormSectionTextSourceScanTests` fails a bare closure. A sidebar
  ignores a font set on the list or the row, so `SidebarTreeRowLabel`
  (mail folders and feeds), the Settings categories and the sidebar's
  "Mail" / "Feeds" headers put it on their own text, and the row
  indentation grows with it.
- **Native controls: `controlSize`.** Buttons ignore a font set on them
  and size their text from the control size, so the root maps the
  interface size onto it (`AppTextSize.controlSize`): Extra Small is
  `.small` (11pt), Large and Extra Large `.extraLarge` (15pt), and the
  other steps leave the platform's own. Toggles and pickers follow too.
  An explicit `.controlSize` lower down still wins.
- **Shortcuts.** View > Larger Message Text (⌘+), Smaller Message Text
  (⌘−) and Default Message Text Size (⌘0), in `ContentTextSizeCommands`
  (menu-bar commands, so they work whatever has focus). They change
  message text only; the rest of the app's text has no chords.

### Signed-in navigation: `TabView(.sidebarAdaptable)`

`SignedInRootView` uses SwiftUI 18's `TabView(selection:)` + the
`.sidebarAdaptable` style so the same screen renders as a bottom tab bar
on iPhone and as a collapsible sidebar on iPad / visionOS / macOS. macOS
hides the Settings tab via a `#if !os(macOS)` guard because the
`Settings` scene wired to ⌘, in `CabalmailMacApp` already covers that
ground.

### Signature insertion: RFC 3676 delimiter, static helper

Signatures are inserted via `CabalmailKit.SignatureFormatter.seedBody`, a
pure value-type helper that prepends `"\n-- \n<signature>"` to the seed
body. The RFC 3676 `"-- "` (dash-dash-space) on its own line is the
canonical signature marker every UNIX mail client since Pine recognises,
so downstream clients can collapse / strip the block when threading a
long reply chain. Keeping the helper pure (and outside
`ComposeViewModel`) lets `SignatureFormatterTests` pin the three
entry-point layouts — empty-new-message,
reply/forward-with-quoted-original, and arbitrary base — without
spinning up the full view model.

### Settings surface

- **Account.** Signed-in username + control domain (both read-only), plus
  the single sign-out button. Account is the canonical place for
  sign-out.
- **Reading.** `Folder counts` first, on its own: it governs the badges
  on mail folders and feeds alike (unread / total / both). Then two
  sections, Email messages and Feed items — the feed reader is part of
  the app, not a category of its own. Email messages: `Mark as read`
  (manual / on open), `Load remote content` (off / ask / always),
  `Default view`. The manual default matches
  the React app, where the user always explicitly marks messages read
  via the swipe action, toolbar button, or context menu. Feed items:
  its own `Mark as read` (`rss_mark_as_read`), so the two habits can
  differ.
- **Composing.** `Default From address` (None / one of the user's
  addresses — revoked addresses fall back to None so a stale preference
  can't persist an address that doesn't exist any more) and a plain-text
  `Signature`. Reply / forward flows default From to the original's
  addressee, so the default-From preference only applies to new
  messages.
- **Actions.** The same two sections. Email messages: `Dispose action`
  (Archive / Trash) — `MessageListViewModel` reads this on every swipe so
  a change mid-session takes effect immediately, and the swipe label +
  icon follow the preference too — the two advance pickers, and
  `Leading swipe` / `Trailing swipe`, which bind each edge of a message
  row to Toggle read, Toggle default flag (the first flag in
  Settings › Flags; `FlagToggle`), Dispose (which follows `Dispose
  action` and the in-Trash / in-Archive overrides), or None. Feed items:
  `Leading swipe` / `Trailing swipe` for feed item rows (Toggle read,
  Toggle default flag, None). The same action may be bound to both edges.
  The edges are named for layout direction, not left / right, so a
  binding means the same gesture under RTL. Synced as `swipe_leading` /
  `swipe_trailing` and `rss_swipe_leading` / `rss_swipe_trailing`; the
  four ride the `app` map as a set, gated off the wire until the user
  sets one or a fetched map carries one. OPML import lives in the feeds
  sidebar's `+` menu and export under the share button beside it (both
  also in the macOS Feeds menu); neither is a setting.
- **Appearance.** `Theme` (System / Light / Dark) applied via
  `.preferredColorScheme` at the App level so the whole app flips
  instantly. `CabalmailApp` and `CabalmailMacApp` own the `AppState` and
  `Preferences` instances; the iOS `ContentView` reads them from
  `@Environment`.
- **About.** Version + build (read from `Bundle.main.infoDictionary`) and
  a link to the GitHub issues.

### Change watching is tied to the message list lifetime

`MailboxWatcher` consumes `ApiBackedImapClient.idle(folder:)`, which
polls folder status (see "New-mail polling" above), and emits `.changed` /
`.reconnecting` / `.active` ticks on an `AsyncStream`. Each folder open in
a message list has one `FolderPoller` (`MailSessionStore.folderPollers`),
which owns the folder's watcher and a 60-second tick however many windows
show the folder. `MessageListViewModel.startWatching()`, from the list's
`.task { }`, puts the list on its folder's poller, making the poller if
the list is the first; `stopWatching()`, on `.onDisappear`, takes it off,
and the last list off stops the poller. Sign-out
(`MailSessionStore.forgetAccount()`) stops every poller. The watcher stays
off while no list shows its folder — mailbox management, compose sheet,
settings — so only the mailboxes on screen are polled. When the polling
stream ends or fails, the watcher reopens it after a backoff that doubles
from 2s to 60s while reopening keeps failing. `idle(folder:)` makes its
first poll before it returns the stream, so an unreachable API fails the
reopen itself and the backoff grows.

Each `.changed` tick asks one flagged STATUS of the folder, and so does
the 60-second tick, which catches what the status poll can't see: read and
flag changes made elsewhere, and whatever arrives while the watcher backs
off. A change within a second of the last one that polled is covered by
it, so a message sweep doesn't trigger N envelope fetches, and one poll
runs at a time. Before the STATUS goes out, every list on the folder
numbers a refresh ask and holds its spinner, as its own refresh would;
each then takes the answer through `refresh(prefetched:)`, so a list with
a pill or search showing re-runs it, and a list whose own refresh is in
flight waits for it. A failed STATUS shows on a folder list as its own
refresh's failure would, and re-runs a pill's search.

### Send failures classify transient vs permanent before queueing

`CabalmailClient.send(_:)` returns `SendOutcome.sent` or `.queued`.
Transport / network errors (`CabalmailError.network`, connection
timeouts), a cancelled request, the API's duplicate-in-flight answer
(`.sendInFlight`) and a keychain that can't be read for the token
(`.storage`) queue the `OutgoingMessage` into the on-disk `Outbox` and
surface a warning toast (`CabalmailClient.shouldQueue`);
application-level rejections (auth failure, malformed recipient,
permanent SMTP 5xx) throw immediately so the compose sheet can correct
them. `SendQueue` drains the outbox when `NWPathMonitor` reports
reachability or on an explicit user kick, with `maxAttempts = 10` before
an entry is marked failed and kept for the user, so a permanently bad
recipient can't spin forever.
One JSON file per entry under app support, same layout as `DraftStore`.

### MetricKit is opt-in

`Preferences.crashReportingEnabled` defaults to `false`. When the user
toggles it on in Settings → Diagnostics,
`CabalmailClient.setCrashReportingEnabled(true)` subscribes the
`MetricKitCollector` to `MXMetricManager.shared` and payloads land in
`DebugLogStore` at the `.info` level. Off by default respects the
"self-hosted email, minimum phoning-home" stance the project leans on;
the toggle is explicit and the surface for viewing what's captured is
right there (Settings → Debug Log → ShareLink). visionOS doesn't vend
MetricKit at all, so the collector is a no-op on that platform behind
`#if canImport(MetricKit) && !os(visionOS)`.

### Menu commands go to the window in front

Menu commands need to reach the view that owns the action, but
`.commands { }` is declared at the scene level. Each main window has one
`WindowCommands` (`Commands/WindowCommands.swift`), held by
`SignedInRootView` beside its `SceneNavigator`, put in the environment
and published with `focusedSceneValue`. A menu reads the front main
window's object with `@FocusedValue(\.windowCommands)`; with a compose
or Settings window in front, or none open, it reads nil and the Message,
Mailbox and Feeds menus and iPadOS ⌘, dim. A main window with its
compose sheet up publishes nil too (`SceneNavigator.composeLock`), so on
iPad the menus dim over a reply as they did with a compose window in
front. On the Mac, New Message stays live: it opens the compose scene
itself (#1162).

A menu, or a window's own button (the Mac toolbar's Refresh, the iPad
Settings gear), sends a `WindowCommand`, which bumps its own count; a
feed or tree command names its action in its case. Surfaces answer with
`.answersCommand(_:)`. They report what menus can act on
(`reportsMessageMenuAvailability`, `reportsFeedMenuAvailability`) keyed
by the surface they sit in, and the menus read the surface in front: the
window on the wide layouts, the tab in front on the tab layouts, which
keep every tab they have shown mounted (`FrontSurfacePolicy`). The feed
catalog and sidebar trees, one handler a window, answer from a tab
behind (`whileBehind`). `SharedChordPolicy` gives each chord the Feeds
menu shares with the Message or Mailbox menu (⌘T, ⌘⇧8, ⌥⌘T) to the
section in front. ⌘T and ⌥⌘T are declared on both menus and only one
item is enabled. ⌘⇧8 is declared on one menu at a time, the one for the
section in front (`SharedChordPolicy.flagChord`), so the other menu's
flag item shows no shortcut: its two items are retitled when the palette
changes, and SwiftUI does not give a menu item it is updating a key
equivalent another item already holds. A chord on an item whose title
can change must have one declaring item; `FlagChordTests` counts them in
the menu bar the app built. Both flag items are the default flag's
(`WindowCommands.mailFlag` and `feedFlag`), so they carry one title; the
feed list answers its command by setting or clearing that flag on the
open item, the built-in one or one of the user's own
(`FeedItemListViewModel.toggleFlag(slot:on:)`).

The shared Message menu (`MessageMenuCommands`) carries Reply ⌘R, Reply
All ⌘⇧R, Forward ⌘⇧J, Mark as Read/Unread ⌘T, Flag/Unflag ⌘⇧8 (the
default flag, and titled for it once it is not the built-in flag under
its own name; the window's root view reports the palette to
`WindowCommands` for that) and Move
to Folder ⌘M, which deliberately shadows Window → Minimize (custom menus
match first). Dispose (⌘⌫) is NOT a menu item: menu equivalents fire
app-wide, so it would steal delete-to-line-start in a draft. A hidden
window-scoped button carries it (`DisposeChordButton`): the reader's for
one open message, the list's for a multi-selection, only while that
surface is in front and owns the chord. Esc and ⌘A stay focus-scoped on
the list, so the search field keeps them.

A compose request is not a menu command either. A window's New Message,
Reply and Forward, and a mailto: link, go to `AppState.compose`
(`ComposeCoordinator`) with the main window they are for
(`MainWindowCommandScope`'s window identity; for a link, the window last
in front). That window's compose surface (`ComposeRequestRouter`) shows
the seed: a sheet over the window on iOS, iPad and iPhone Duo included,
and a compose window on the Mac and visionOS (`ComposeSurfacePolicy`).
In a wide window that is regular in both size classes the sheet sits on
the trailing side (`sheetPlacement(trailing:)`, iOS 27's
`presentationPlacement`); in book pose the system moves it to the
trailing page. It cannot be swiped away, so Cancel and its
keep-or-discard question are the way out. While it is up nothing acts on
the message behind it (`SceneNavigator.composeLock`): the menus read no
window, the reader's hidden chords and the ⌘⌫ host go, and a deep link
waits for the sheet to close. A
request that names no window, or one whose window has no compose surface
(none is recorded as last in front, or it has closed), goes to the window
opened last. A seed nothing can show yet waits its turn: behind its
window's open sheet, or, on a cold launch and while signed out, for the
first window that can. No request reaches two windows. Data-change reloads (Mark All as Read, Empty Trash, push
actions) are not commands: they bump the mail store's `listRefreshTick`,
which every list observes (#1824). A drag names the list it lifted from,
and only that list performs a sidebar drop.

Where a second window can open beside the first, an iPad or an open
iPhone Duo at regular width, the sheet offers Open in New Window
(`ComposeSurfacePolicy.offersNewWindow`, read on every pass, so Slide
Over, a narrow window or a closed Duo hides it), once its composer has
started: a tap before the rich pane is seeded would hand over a pane
without the reply's quote. It moves the draft to a compose window of its
own (`ComposeWindowMove`), window first and sheet last: the window is
asked for in the tap's own turn, before anything awaits, and the draft
follows it. The sheet hands over a snapshot of its composer
(`ComposeSnapshot`) rather than the composer itself, since one
`WKWebView` cannot sit in two scenes: the same draft ID, server copy and
replace chain, intent, attachments, threading and both panes, the rich
one read through the checked bridge. Only the undo history, the caret
and selection, the scroll offset and a photo still loading stay behind.
From the tap the sheet is frozen, refuses Send, Cancel and Discard, and
pauses its autosaves; then it flushes its local copy and reads its
composer inside the server draft queue's close, so a save already in
flight lands first and the window replaces the copy it landed. Until the
snapshot comes the window shows only a frozen placeholder ("Opening in a
new window…"), since a composer built sooner would start from nothing.
Then it builds its composer from the snapshot, frozen the same way until
it has loaded the rich text into its own editor and claimed the draft
(`ComposeHandoffs`), which it does only once it is in front; then it
starts saving. Each composer built for the draft holds a claim of its
own: SwiftUI keeps a closed compose window mounted, and one rebuilt for
the recycled slot composes the draft too, behind the new window and on
its slot, so it neither claims, nor declines, nor closes. On the claim
the sheet closes and the window's lock releases at once, and nothing a
closing composer does runs: no cancel, discard or removal of the local
copy, and no Drafts event. `openWindow` reports no failure on iOS, so a
window that has not built its composer within ten seconds of the tap, or
has not claimed the draft within thirty seconds of building it, counts
as refused, as does a draft the sheet could not read. The second
deadline is long because a new window's WebKit content process can take
a while to answer (about ten seconds, measured on the iPadOS 27.0
simulator), and the moved composer's editor waits as long for its
bridge. On a refusal the sheet
carries on as it was, says the window didn't open, and stops offering
the action; the window that opened for it finds the hand-off withdrawn
and, once it is in front, closes without saving. Closing the window
returns to the main window the sheet was over. A closed compose window
is only off screen: iPhone Duo keeps listing it in the window switcher
and the "Views Open" pill, and iOS refuses an app's request to destroy
its scene session there ("not supported for this device idiom"); iPad
keeps the scene connected too (#1084). So once a closed window has left
the screen, or if it closed while out of view, its composer goes
(`ComposeSlotRegistry.mayCompose`), and one brought back to the front
steps straight back out to the mail window (`ClosedComposeWindow`,
#2257). In Split View on a phone nothing covers a closed window, since
the mail window it hands the screen to is already in the other half, so
one still on screen a second after its close loses its composer too and
says its message is closed (#2271). That state lives in the running app: after a relaunch, the
system's restored compose windows come back with empty composers, and an
older closed window rebuilt behind a newer one on a recycled slot keeps
its frozen copy of the newer draft. A mailto: link that
reaches a compose window with a slot opens a composer of its own from
that window's main window, rather than replacing the draft, and with no
main window open, signed in, in a compose window of its own
(`ComposeCoordinator.openLink`).

A link from outside a window uses the same identity. A tapped
notification, a Spotlight result and Siri's Open Folder each go to
exactly one main window through `DeepLinkRouter`: the window the system
aimed at when it says (on iPad, the window a notification is shown over,
or the one that received the Spotlight result), else the window last in
front, else the window opened last. With no main window yet, as on a cold
launch, the link parks for the first window to open; a sign-out or another
account's sign-in drops it.

**Spotlight.** Mail and feed items are both in the device's Spotlight index,
and nothing in it leaves the device. `SpotlightIndexer` (CabalmailKit) keeps
the messages of subscribed folders there, fed by the envelope cache's change
stream and a session-start sweep of each folder's top page. Its `feeds`, a
`SpotlightFeedIndexer`, keeps feed items there. `RssSyncEngine` tells it
each page of items it stores and the feeds a catalog refresh removed
(`RssItemIndexing`); those calls only queue, so a feed sync never waits on
Spotlight. Each session start also gives every subscribed feed's newest 200
items again, read as text from the feed store: Spotlight drops an entry
about 30 days after it was last given, and that pass is what indexes the
items already on a device when a build first has the path. A feed item's
entry carries its title, author and text, is named by its feed and sort key
(`SpotlightFeedItemRef`), and sits in a domain of its feed's own, so
unsubscribing is one delete. Sign-out wipes the whole index, after stopping
the ending session's indexer so a sync still in flight puts nothing back.

A chosen result comes back as a user activity (on the Mac through the AppKit
delegate only) and `DeepLink(spotlightActivity:)` reads it as a message's
link or a feed item's (`DeepLink.feedItem`). The window that takes a feed
item's link looks the item up in the feed store and goes to the item's own
feed, whose list opens it; a cold launch from a result lands there instead
of on the session's place. A result for a feed the account has since left
opens nothing and takes that feed's entries out of the index.
`CabalmailClient.make` takes the index to use (`searchableIndex`), which is
how tests record what is indexed without writing to the device's index.

### Platform polish

- **Reachability banner.** `SignedInRootView` overlays a capsule banner
  sourced from `CabalmailClient.reachability.changes()` when the network
  drops, clearing on restore.
- **Toast system.** `AppState.toast` + `showToast(_:duration:)` carries
  transient success / warning messages; `ComposeView` publishes on send
  outcome (sent → success, queued → warning).
- **visionOS hover.** Message, sidebar and address rows apply
  `spatialHoverHighlight()` (`Platform/SpatialHover.swift`), which is
  `.contentShape(Rectangle()).hoverEffect(.highlight)` on visionOS and
  nothing elsewhere, so gaze focus visibly highlights rows without
  changing iOS / macOS rendering.
- **Debug Log.** `DebugLogView` (Settings → Debug Log) renders the live
  `DebugLogStore` tail with level chips, a Clear button, and a ShareLink
  that exports the current filtered buffer. Capped at 1000 visible
  entries to keep SwiftUI happy.
