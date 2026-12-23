# Apple Distribution

Spoonjoy Apple uses the shared `ourostack/apple-distribution-kit` contract for
Apple distribution planning and TestFlight publishing. The native app manifest
is `distribution/apple-distribution.json`; it targets the primary iOS bundle ID
`app.spoonjoy`.

Current scope:

- iOS/TestFlight internal beta publishing through `ourostack/apple-distribution-kit`.
- No public App Store submission from this branch.
- No Apple credentials in source.

Validate the contract with:

```bash
scripts/check-apple-distribution-kit.sh
```

The check validates the native Xcode project contract, the TestFlight export
options, the manifest, the shared kit dry-run plan, and the TestFlight plan. It
also rejects committed Apple credential files.

## TestFlight Flow

The manifest declares the canonical Apple provider public ID (`b25f0f77-25c0-44b8-9d21-2e95083f09ae`) and the first
beta group, `Spoonjoy Internal`. The package command archives the `Spoonjoy iOS`
Release scheme and exports an IPA under `build/apple/testflight/` using
`distribution/ExportOptions.testflight.plist`. The package script redacts App
Store Connect authentication arguments from streamed `xcodebuild` output.

`scripts/package-testflight-ios.sh` defaults
`SPOONJOY_TESTFLIGHT_IOS_DEPLOYMENT_TARGET` to `26.0` so the archive is accepted
by older Xcode 26.x iOS SDKs. CI and TestFlight builds now run on the GitHub
`xcode-27` runner image and select `/Applications/Xcode_27.1.app` explicitly
(the iOS 27.1 SDK, the first with the iPhone Duo hinge APIs; the workflow fails below Xcode 27.1), so overriding the target
to the repo's iOS 27 baseline is possible.

Set `SPOONJOY_TESTFLIGHT_BUILD_NUMBER` to let automation archive a build number
that is newer than the checked-in `CURRENT_PROJECT_VERSION`. CI uses a dynamic
build number so TestFlight publishing does not require source-only build bump
commits.

CI also takes the version number from the kit. Apple closes a number once it
approves it, and then refuses every build that carries it (error 90186, "The
train version '1.3.1' is closed for new build submissions"), so
`scripts/next-app-version.sh` asks `store next-version` before each archive: it
answers the project's own `MARKETING_VERSION` while Apple still takes it, and
the next one up after that (1.3.1, then 1.3.2). The iPhone and Mac builds of a
commit ask separately and get the same number. Raise `MARKETING_VERSION` by hand
only to name a bigger release, such as 1.4.

```bash
scripts/check-apple-distribution-kit.sh

scripts/apple-distribution-kit.sh testflight plan \
  --manifest distribution/apple-distribution.json \
  --channel ios-testflight \
  --json

scripts/package-testflight-ios.sh

ASC_CONFIG="${APPLE_DISTRIBUTION_KIT_CONFIG:-$HOME/Library/Application Support/AppleDistributionKit/app-store-connect/config.json}"
ASC_API_KEY="$(jq -r '.keyId' "$ASC_CONFIG")"
ASC_API_ISSUER="$(jq -r '.issuerId' "$ASC_CONFIG")"
ASC_P8_FILE="$(jq -r '.privateKeyPath' "$ASC_CONFIG")"

scripts/apple-distribution-kit.sh xcode run \
  --why "<who asked you, and what they said>" \
  --kind altool-upload \
  --mode apply \
  --package-path build/apple/testflight/Spoonjoy.ipa \
  --platform ios \
  --api-key "$ASC_API_KEY" \
  --api-issuer "$ASC_API_ISSUER" \
  --p8-file-path "$ASC_P8_FILE" \
  --provider-public-id b25f0f77-25c0-44b8-9d21-2e95083f09ae \
  --json
```

After App Store Connect shows the uploaded build as `VALID`, use the queried
App Store Connect IDs to publish it to the internal group:

```bash
scripts/apple-distribution-kit.sh asc get \
  --path /v1/apps \
  --query 'filter[bundleId]=app.spoonjoy' \
  --query 'limit=1' \
  --json

scripts/apple-distribution-kit.sh asc get \
  --path /v1/builds \
  --query "filter[app]=$ASC_APP_ID" \
  --query 'filter[preReleaseVersion.platform]=IOS' \
  --query 'filter[processingState]=VALID' \
  --query 'sort=-uploadedDate' \
  --query 'include=buildBetaDetail' \
  --json

scripts/apple-distribution-kit.sh asc get \
  --path "/v1/apps/$ASC_APP_ID/betaGroups" \
  --json

scripts/apple-distribution-kit.sh testflight publish \
  --why "<who asked you, and what they said>" \
  --mode dry-run \
  --manifest distribution/apple-distribution.json \
  --channel ios-testflight \
  --app-id "$ASC_APP_ID" \
  --build-id "$ASC_BUILD_ID" \
  --build-beta-detail-id "$ASC_BUILD_BETA_DETAIL_ID" \
  --group-id "Spoonjoy Internal=$ASC_INTERNAL_GROUP_ID" \
  --artifact artifacts/apple/testflight-publish-plan.json \
  --json

scripts/apple-distribution-kit.sh testflight publish \
  --why "<who asked you, and what they said>" \
  --mode apply \
  --manifest distribution/apple-distribution.json \
  --channel ios-testflight \
  --app-id "$ASC_APP_ID" \
  --build-id "$ASC_BUILD_ID" \
  --build-beta-detail-id "$ASC_BUILD_BETA_DETAIL_ID" \
  --group-id "Spoonjoy Internal=$ASC_INTERNAL_GROUP_ID" \
  --json
```

Verify the internal group has both the build and at least one tester before
declaring the TestFlight lane complete:

```bash
scripts/apple-distribution-kit.sh asc get \
  --path "/v1/betaGroups/$ASC_INTERNAL_GROUP_ID/builds" \
  --query 'limit=50' \
  --json

scripts/apple-distribution-kit.sh asc get \
  --path "/v1/betaGroups/$ASC_INTERNAL_GROUP_ID/betaTesters" \
  --query 'limit=200' \
  --json

scripts/apple-distribution-kit.sh asc get \
  --path "/v1/buildBetaDetails/$ASC_BUILD_BETA_DETAIL_ID" \
  --json
```

The internal group is incomplete if the tester count is zero, even when the
build relationship exists. In that case, do not return control. Use the App
Store Connect API with the same Apple Distribution Kit credentials to create or
reuse a `betaTesters` record for an existing App Store Connect user, attach it
to `Spoonjoy Internal`, and send a `betaTesterInvitations` request for the
Spoonjoy app:

- `POST /v1/betaTesters` with the user's first name, last name, email, and a
  `betaGroups` relationship to `$ASC_INTERNAL_GROUP_ID`.
- `POST /v1/betaTesterInvitations` with `app=$ASC_APP_ID` and the resulting
  `betaTester=$ASC_BETA_TESTER_ID`.

After adding the tester, re-run the verification commands above. A successful
internal-only publish should show the build in the group, a nonzero tester
count, and `internalBuildState` as `IN_BETA_TESTING`.

Do not use `POST /v1/buildBetaNotifications` as the internal invitation path.
Apple rejects that endpoint for internal-only builds that have not been made
externally testable; use `betaTesterInvitations` instead.

External TestFlight and public App Store submission are intentionally outside
this lane.

## Exact-SHA TestFlight Release

`.github/workflows/testflight.yml` is continuous delivery for internal TestFlight. When a `Native` push run on `main` completes successfully, the workflow publishes that exact commit. It runs only for push runs of `main` in this repository, never for pull requests or forks, and its definition always comes from trusted `main`. If `main` has moved on by the time the run starts, it skips that commit with a step-summary note, because the newer commit's own `Native` run publishes it. A manual dispatch remains available for rollbacks and build-number overrides: run it from its trusted `main` definition and provide the full lowercase 40-character `source_sha`.

For an ordinary release, `source_sha` must equal the current `main` head. The
verifier checks out that exact SHA and requires a successful `Native` push run
whose head is that exact SHA. All protected jobs must be present and successful: `Swift
tests`, `Native scenario verifier`, `App bundle`, `Contracts` and `Reins journeys`
(`scripts/lib/green_commit.rb` holds the list; a release branch cut before `Reins
journeys` existed may lack that one job, but never skip or fail it). A fifth job,
`TestFlight release note`, runs only after those checks and uploads
`testflight-release-notes-<source_sha>`. The note JSON embeds its source SHA,
Native run ID and attempt, generation time, and What to Test from the changelog
fragments (`ruby scripts/changelog.rb testflight-notes`: the lines this commit
added, then the rest of the version's; see `changes/README.md`). The
release fails closed when the run, a required job, the artifact, or any embedded
provenance is missing, unsuccessful, expired, stale, or mismatched.

The workflow pins every external action to a full commit SHA. Its checkout of
`ourostack/apple-distribution-kit` is also pinned to an audited full commit SHA,
then built with pinned Node `22.17.1` from its lockfile under
`.ci/apple-distribution-kit`. The complete generated `dist/` tree must match the
audited aggregate SHA-256
`4b665855a7e50c142280ccb5423fce0debd5ab6213fb6e9a156593c6e2869517`.
Only after the
candidate verifier succeeds does the job prepare App Store Connect credentials,
compute the next dynamic build number, archive the exact source, upload the IPA,
wait for Apple to mark it `VALID`, dry-run and apply the internal publish, and
verify membership in `Spoonjoy Internal`.

Release-control scripts remain checked out at the trusted workflow's exact
`main` SHA. The selected app commit is checked out separately under
`release-source/`, so an explicit rollback changes the app source being built
without reverting the verifier or publish-control logic that authorizes it.

The GitHub-hosted runner trust boundary still includes the runner image, Xcode,
and the runner-provided `gh` client. The workflow uses `gh` only for read-only
GitHub evidence queries and exact-run artifact download; source-changing actions,
the Node setup action, toolkit source, dependency lockfile, and generated toolkit
output are independently pinned or checksum-verified.

To release manually (normally unnecessary), use GitHub's **Run workflow** form on `main`, or dispatch explicitly:

```bash
gh workflow run testflight.yml \
  --ref main \
  -f source_sha="$(git rev-parse origin/main)" \
  -f allow_rollback=false
```

The optional `build_number` input maps to
`SPOONJOY_TESTFLIGHT_BUILD_NUMBER`; leave it empty unless App Store Connect
requires a specific recovery number.

### Rollback

TestFlight builds are immutable, so rollback means republishing a last known-good main commit
as a new TestFlight build number. Select the exact older
main ancestor in `source_sha`, set `allow_rollback=true`, and provide a concrete
`rollback_reason`. The same successful Native run, required-job, and SHA-keyed
release-note checks still apply; unrelated commits and unreasoned rollbacks are
rejected.

For a last known-good commit whose Native run predates SHA-keyed note artifacts,
also provide non-empty `rollback_notes`. The trusted verifier still requires the
four successful protected Native jobs, then materializes and uploads a fresh
`testflight-release-notes-<source_sha>` artifact before Apple credentials are
prepared. A rollback to a commit from before `Reins journeys` existed (#212,
2026-11-06) passes without that job, but never with it skipped or failed. `rollback_notes` is rejected for ordinary current-main releases and
cannot bypass a missing, failed, or superseded Native run.

```bash
gh workflow run testflight.yml \
  --ref main \
  -f source_sha="$LAST_KNOWN_GOOD_MAIN_SHA" \
  -f allow_rollback=true \
  -f rollback_reason="Restore the last known-good sign-in release" \
  -f rollback_notes="Restores the last known-good sign-in build."
```

Required GitHub Actions secrets for the `internal-testflight` environment:

- `APP_STORE_CONNECT_API_KEY_ID`
- `APP_STORE_CONNECT_API_ISSUER_ID`
- `APP_STORE_CONNECT_API_KEY_BASE64`

The private key secret is the base64-encoded `.p8` contents. The workflow writes
the decoded key to `$RUNNER_TEMP`, creates an Apple Distribution Kit config file,
and never commits or prints credentials.

The CI publish driver is `scripts/ci-publish-testflight.sh`. It consumes the
verified source SHA and release-note artifact, materializes an ephemeral
distribution manifest with those exact notes, and records the provenance in the
publish summary. It fails the job if any of these validations fail:

- the checkout, selected SHA, or release-note SHA does not match;
- the App Store Connect app for `app.spoonjoy` cannot be resolved;
- the uploaded build does not become `VALID`;
- the `Spoonjoy Internal` beta group cannot be resolved;
- `testflight publish --mode dry-run` reports blockers;
- `testflight publish --mode apply` fails;
- `/v1/betaGroups/$ASC_INTERNAL_GROUP_ID/builds` does not contain the build;
- `/v1/betaGroups/$ASC_INTERNAL_GROUP_ID/betaTesters` reports zero testers;
- `/v1/buildBetaDetails/$ASC_BUILD_BETA_DETAIL_ID` is not `IN_BETA_TESTING`.

### Release branches

`main` always builds the next version. A version already with App Review gets its fixes from a `release/<version>` branch (for example `release/1.1`), cut from the commit that version shipped from, so a rebuild never picks up unreleased work from `main`.

1. Open the fix as a pull request against `release/<version>`. Native runs on the PR and again on the push to the branch.
2. Publish it: dispatch TestFlight from `main` with `release_branch: release/<version>`, `source_sha` set to the branch head, and `rollback_notes` holding the TestFlight notes. Both the iPhone build and the Mac build publish from the branch head, after `scripts/verify-testflight-release-candidate.rb` finds a green Native push run for it.
3. Stage and submit it: dispatch "Stage App Store listing" and "Submit for App Review" with the same `release_branch`. They read `distribution/app-store/listing.json` and the screenshots from the branch head instead of `main`. For new screenshots, run Store scenes with `ref` set to the branch first.
4. If the fix still applies on `main`, port it there in its own pull request.

The branch name must match `^release/[0-9][0-9A-Za-z.-]*$`; every workflow rejects anything else.

Publish only from green: before "Stage App Store listing" or "Submit for App Review" sees an App Store Connect secret, `scripts/require-green-commit.rb` requires the source commit (main's head, or the release branch head) to have a green Native push run with every required check passed, and the job then checks out exactly that commit. A red, unfinished or never-built commit stops the run, dry runs included: wait for Native to finish on that commit, then dispatch.

### Release train

iOS and Mac move as one release train. `scripts/check-release-train.rb` runs in Contracts on every pull request and fails when:

- `MARKETING_VERSION` in `Spoonjoy.xcodeproj/project.pbxproj` or `scripts/generate-xcode-project.rb`, `version.versionString` in `listing.json`, or a channel's `store.version` in `apple-distribution.json` differ, or `listing.json`'s `mac` section sets its own `version.versionString`;
- a `whatsNew` is written in `listing.json` for one platform and left out for the other. Write it for both or for neither, or set `null` for a platform's first version;
- the privacy, support or marketing URL differs between the platforms.

Keywords and promotional text may differ only where the `mac` section gives its own on purpose (Mac search terms, a Mac promo line). Every copy field the `mac` section leaves alone must match on both platforms' live versions.

"Release train drift" (`.github/workflows/release-train-drift.yml`) runs daily and on dispatch. It runs `scripts/check-release-train.rb --app-store-connect`, which only reads App Store Connect, and compares each platform's newest App Store version: version string, state, and the support and marketing URLs plus every copy field the `mac` section leaves alone. On drift it opens one issue labelled `release-train`, comments when the differences change and closes it when the platforms are back in line. Drift is expected while one platform's version waits in review; the issue tracks it until both match.

Stage and submit both platforms together with `platform: BOTH`. `scripts/release-train-builds.rb` finds the TestFlight run that uploaded both publish summaries for the source commit (`testflight-publish-summary.json` and `mac-app-store-publish-summary.json`), which TestFlight writes only once App Store Connect marks each build VALID. The run stops unless both builds come from the source commit.
- **Stage** leaves `build_number` empty. It plans iOS and then the Mac with those builds, and with `dry_run: false` it writes only after both plans succeed.
- **Submit** checks that each version has that commit's build attached, then submits iOS and then the Mac. Confirm reads `submit BOTH <version>`. If iOS went in and the Mac then failed, BOTH refuses on the next run because iOS is no longer submittable; finish with `platform: MAC_OS`.

### CI signing

CI signs with one long-lived Apple Distribution certificate, so a TestFlight run creates no certificate and `xcodebuild` makes no Apple network calls. Before this, each runner started with an empty keychain and `xcodebuild -allowProvisioningUpdates` with the App Store Connect API key minted a new "Created via API" Apple Development certificate on every run, which Apple emailed about on each create and revoke, and Xcode's own profile fetch failed on transient network loss.

The signing steps come from `ourostack/apple-distribution-kit` (README section "CI Signing"):

1. `signing import` reads the repository secrets `APPLE_DISTRIBUTION_CERTIFICATE_P12_BASE64` and `APPLE_DISTRIBUTION_CERTIFICATE_PASSWORD` and imports the identity into a temporary keychain.
2. `signing profiles` finds or creates the App Store profiles `ADK CI app.spoonjoy <certificate id>` and `ADK CI app.spoonjoy.cook-timer-widget <certificate id>` through the App Store Connect API, retrying GET requests on network loss. It installs them and writes a manual-signing xcconfig and export options on top of `distribution/ExportOptions.testflight.plist`.
3. `scripts/package-testflight-ios.sh` archives with `-xcconfig "$SPOONJOY_SIGNING_XCCONFIG"` and exports with `SPOONJOY_EXPORT_OPTIONS_PLIST`, without `-allowProvisioningUpdates`. In CI (`CI=true`) it refuses to run without that setup. Local runs without it keep Xcode automatic signing.
4. Before signing, `signing snapshot-certificates` records every certificate id on the account. After publish, `signing revoke-api-certificates --best-effort --baseline <that file>` runs as a safety net in an `if: always()` step with `continue-on-error`. It revokes only development certificates named `Created via API` whose id was not in the baseline, so it removes only what this run created. Revoking by name alone once revoked ouro-ui-apple's long-lived X-ray development certificate, which has the same name ([ourostack/ouro-ui-apple#124](https://github.com/ourostack/ouro-ui-apple/issues/124)). It never touches distribution, Developer ID or Mac certificates. A normal run logs `Nothing to revoke`.
5. `signing delete-keychain` removes the temporary keychain.

When you add a signed target such as a new app extension, add its bundle ID to the `signing profiles` step in both `.github/workflows/testflight.yml` and `.github/workflows/testflight-signing-dry-run.yml`.

`.github/workflows/testflight-signing-dry-run.yml` runs the same signing and export without uploading. Dispatch it from `main` (`gh workflow run testflight-signing-dry-run.yml --ref main`), for example after renewing the certificate. It runs in the `internal-testflight` environment, because the App Store Connect key secrets live there and that environment admits only protected branches, so it cannot run on pull requests.

The certificate secrets `APPLE_DISTRIBUTION_CERTIFICATE_P12_BASE64` and `APPLE_DISTRIBUTION_CERTIFICATE_PASSWORD` are repository secrets. They cannot upload anything without the environment-scoped App Store Connect key. When you renew the certificate, store the new secrets in the `internal-testflight` environment instead. The certificate (`47335ARZMR`) expires on 2027-10-09. To renew it, run `signing create-certificate` as the kit README describes, then replace both secrets. The next run creates fresh profiles for the new certificate.


### Store art without the website

"Stage App Store listing" places all of the store art with the API key, so none of it needs the App Store Connect website:

- **iPhone Duo screenshots.** Add a folder under `screenshots` with `"displayType": "APP_IPHONE_DUO"` and sizes `[2007, 2853]` (inner screen) and `[1398, 2034]` (outer screen). Apple's published 4.6 spec leaves Duo out, but the live API accepts `APP_IPHONE_DUO`, `IMESSAGE_APP_IPHONE_DUO` and preview type `IPHONE_DUO` (checked 2026-11-11). The stager skips an empty folder, so the Duo set uploaded through the website stays until a folder has files.
- **Product page header and search results art** (iOS 27 creative assets). Name them in `listing.json` as `"creativeAssets": {"PRODUCT_PAGE_HEADER_ASSET": "creative/header.png", "APP_STORE_SEARCH_RESULTS_ASSET": "creative/search.png"}`, with paths relative to `distribution/app-store/screenshots`. The header is 5244x2950 or 3840x1646, and the search results art is 5244x2950 or 3:2 from 1920x1280 to 3840x2560, all without transparency. The stager uploads each one to the app's Asset Library and places it on the version. It records the file's MD5 in the image's reference name, so an unchanged file is not uploaded again. The `mac` section takes its own `creativeAssets` and does not inherit the iOS ones.

## Mac App Store Build

The Mac app ships as the macOS platform of the same App Store record as the iPhone app (universal purchase), so both targets use the bundle ID `app.spoonjoy`. The Mac target signs with its own entitlements, `Apps/Spoonjoy/macOS/SpoonjoyMac.entitlements`, which turn on App Sandbox (the Mac App Store rejects apps without it), and it builds with the hardened runtime.

The `publish-mac-app-store` job in `.github/workflows/testflight.yml` runs beside the iPhone job for the same verified commit. A Mac failure never blocks the iPhone build:

1. `signing import` imports the same Apple Distribution identity. A separate step imports the Mac Installer Distribution identity, which signs the `.pkg`, from the repository secrets `MAC_INSTALLER_CERTIFICATE_P12_BASE64` and `MAC_INSTALLER_CERTIFICATE_PASSWORD` into its own temporary keychain. That certificate (`VW477JD8WC`) expires on 2027-10-25.
2. `signing profiles --profile-type MAC_APP_STORE` installs the `ADK CI Mac app.spoonjoy <certificate id>` profile and writes export options on top of `distribution/ExportOptions.mac-app-store.plist`, with the installer identity added.
3. `scripts/ci-publish-mac-app-store.sh` numbers the build after the newest `MAC_OS` build, runs `scripts/package-mac-app-store.sh` (which refuses an archive that is not sandboxed or not `app.spoonjoy`), uploads with `altool --type macos` and waits until App Store Connect marks the build `VALID`.

The job never submits for review. Attach the build to the macOS App Store version and submit it from App Store Connect.

## Reactive TestFlight Feedback

Spoonjoy uses an App Store Connect webhook for TestFlight screenshot and crash
feedback so an agent turn only runs when Apple reports new tester feedback. The
local listener is `scripts/testflight-feedback-autopilot.mjs`; it verifies
Apple's HMAC signature, fetches the exact App Store Connect feedback record,
downloads submitted screenshots, de-dupes feedback IDs that were already
handled, and submits a generic Ouro external event to `slugger`.

Slugger owns the TestFlight-helper role. The listener passes evidence paths to
Ouro with `ouro event submit --agent slugger --source app-store-connect ...`;
Ouro records a daemon receipt, queues a structured event message, and fires an
idempotent private-runtime wake. Slugger can then route work to Codex or another
worker and notify the operator through its configured channel. If the generic
Ouro event command is unavailable during a local rollout, the listener falls
back to `ouro msg --to slugger`; direct detached `codex exec` is the final
break-glass fallback.

Seed existing feedback before enabling a webhook, otherwise historical TestFlight
submissions can look new:

```bash
scripts/testflight-feedback-autopilot.mjs seed-current
```

Register or update the App Store Connect webhook after the public tunnel is
reachable:

```bash
scripts/testflight-feedback-autopilot.mjs register \
  --url https://spoonjoy-testflight-feedback.ouro.bot/app-store-connect/webhook
```

The webhook must stay enabled for:

- `BETA_FEEDBACK_SCREENSHOT_SUBMISSION_CREATED`
- `BETA_FEEDBACK_CRASH_SUBMISSION_CREATED`

Feedback runs are not complete just because an agent exits cleanly or a build is
published. The listener records clean Codex exits as `fixed_unconfirmed`; leave
the item in that state until the affected tester confirms the newer TestFlight
build fixes the reported behavior, then mark it `confirmed`. The internal
feedback-fix lane intentionally notifies `Spoonjoy Internal` testers so the
reporter receives the fixed build promptly.

Validate the path after registration:

```bash
scripts/testflight-feedback-autopilot.mjs install-launchd

curl -fsS http://127.0.0.1:48973/health | jq .
curl -fsS https://spoonjoy-testflight-feedback.ouro.bot/health | jq .

scripts/testflight-feedback-autopilot.mjs smoke
scripts/testflight-feedback-autopilot.mjs ping
scripts/testflight-feedback-autopilot.mjs deliveries
scripts/testflight-feedback-autopilot.mjs doctor | jq \
  '{ok, health, handledInstanceIds, launchedEventIds, registeredWebhooks}'
scripts/testflight-feedback-autopilot.mjs status
scripts/testflight-feedback-autopilot.mjs status --plain

ouro event submit --agent slugger --source app-store-connect \
  --type betaFeedbackScreenshotSubmissionCreated \
  --id smoke-feedback-id \
  --summary "Spoonjoy TestFlight smoke" \
  --evidence /tmp/spoonjoy-testflight-smoke \
  --no-wake

scripts/apple-distribution-kit.sh asc get \
  --path /v1/apps/6787505444/webhooks \
  --json
```

`install-launchd` rewrites the listener, tunnel, and reconcile user agents to
the current checkout before bootstrapping them. `status` and `doctor` fail if a
plist points at a stale checkout, if the configured working directory is wrong,
or if the live listener is still running an older health contract.

The durable local jobs are launchd user agents:

- `com.spoonjoy.testflight-feedback-listener`
- `com.spoonjoy.testflight-feedback-tunnel`
- `com.spoonjoy.testflight-feedback-reconcile`

Check them with:

```bash
uid="$(id -u)"
launchctl print "gui/$uid/com.spoonjoy.testflight-feedback-listener"
launchctl print "gui/$uid/com.spoonjoy.testflight-feedback-tunnel"
launchctl print "gui/$uid/com.spoonjoy.testflight-feedback-reconcile"
```

The listener verifies Apple's `x-apple-signature` header by comparing the raw
request body against the configured secret using the documented
`hmacsha256=<hex>` HMAC-SHA256 format. If a delivery fails, inspect Apple-side
delivery records with:

```bash
scripts/testflight-feedback-autopilot.mjs deliveries \
  --since "$(date -u -v-24H '+%Y-%m-%dT%H:%M:%SZ')"
```

If Apple shows feedback that was not processed locally, reconcile it without a
Codex heartbeat:

```bash
scripts/testflight-feedback-autopilot.mjs reconcile --dry-run
scripts/testflight-feedback-autopilot.mjs reconcile
```

If a feedback item was processed but the downstream Codex run failed, make that
specific item retryable and launch it again:

```bash
scripts/testflight-feedback-autopilot.mjs retry --instance-id "$ASC_FEEDBACK_INSTANCE_ID"
```

Do not re-enable a Codex heartbeat poller for this lane unless both webhooks and
the local reconcile job are unavailable. Heartbeats spend agent turns even when
no feedback exists; this webhook-plus-reconcile path leaves Codex idle until
Apple emits or exposes a new feedback event.

## App Store screenshots

No agent takes App Store screenshots; CI makes them from the commit being released.

1. **Scenes:** dispatch "Store scenes" (`.github/workflows/store-scenes.yml`) from `main`, with `ref` set to the release commit or branch. `StoreScenesUITests` signs the App Store build in as the review demo account, whose kitchen is seeded from `distribution/app-store/review-demo-kitchen.json`, and photographs each set's scenes. The status bar reads 9:41 with full bars and battery, the locale is en_US, and the scene name sets the appearance (`-dark`). It runs on iPhone 6.9", iPhone 6.1" and iPad 13", one device at a time. The scenes are kept for 90 days as an artifact named by their scene key (`scripts/store-frames/scene-key.mjs`), which hashes the app's screens, the project's build settings, the scene test, the demo kitchen, how scenes are taken (this workflow and its simulator scripts) and the scene lists. A commit whose key already has scenes needs no Mac, so screens are photographed only when something on them changed.
2. **Frames:** `scripts/store-frames/render.mjs` puts each scene in its device frame with the caption from `distribution/app-store/frames/spec.json`, at the App Store's exact size and without alpha. It uses the app's own fonts and the Chromium pinned in `package-lock.json`, and loads nothing from the network. It also makes the iOS 27 product page header (3840x1646, no caption, because the App Store sets the app's name over it) and the search results art (3840x2560) from the iPhone 6.9" scenes, into `creative/`, where `listing.json`'s `creativeAssets` can name them. `--check` renders everything twice and fails unless every byte matches. The "Store frames" workflow tests it whenever the renderer or the spec changes.
3. **Upload:** "Stage App Store listing" finds the scenes for its commit's key, frames them twice, compares them, and uploads the frames. A set no scene makes yet keeps its checked-in screenshots in `distribution/app-store/screenshots/`: the Mac, and the iPhone Duo spread (a set's `keep` list). Without scenes for the key, staging uses the checked-in screenshots and warns, so a red Store scenes run never holds a release back. The key leaves out the version and build numbers, so a version bump alone reuses the last photographs.

Every caption must stay true of the build it ships with (Guideline 2.3). The first three shots of a set are the ones search results show, so they lead with cook mode, a recipe and the kitchen. One shot is in Dark Mode.

## TestFlight crash gate

"Submit for App Review" refuses a version unless its build has proven itself in TestFlight, so a launch crash like iOS 1.2's never needs an expedited review (only the Account Holder can ask for one). The gate runs in the dry run too, so the plan shows it.

- **The build** (`scripts/lib/testflight_crash_gate.rb`, read from App Store Connect): it was uploaded at least 12 hours ago, TestFlight counted no crash on it (`GET /v1/builds/{id}/metrics/betaBuildUsages`) and no tester sent crash feedback for it (`betaFeedbackCrashSubmissions`). A build nobody installed from TestFlight passes with its install count in the plan, because no Mac build had ever been installed and every Mac release was refused (#479). Xcode Organizer diagnostics are listed but never refuse.
- **The source commit** (iOS and BOTH, `scripts/require-launch-smoke.rb`): a dispatch of `launch-smoke.yml` on that commit where every device family's Launch smoke job passed (a pull request's run tests the merge, so it doesn't count). Launch smoke launches the Release app three times at the iPhone's 1 MB main-thread stack (#355). An iOS-only submission, like BOTH, must have the build TestFlight published from that commit attached, so the smoke checked is the build's own. Release branches don't run Launch smoke on push: dispatch `launch-smoke.yml` on the branch first. After TestFlight runs one main commit at a time and skips a commit main has moved past by the time it starts (a newer commit replaces a run still waiting), so many main commits get no Launch smoke there: push a branch at that commit and dispatch `launch-smoke.yml` on it. A Launch smoke refusal still shows the rest of the plan, then stops.
- **Override:** `crash_gate_override` with a reason submits anyway. The run summary records what the gate found and the reason. Use it only when the refusal is understood, for example a P0 fix nobody can install before review; phased release and the auto-pause watcher still stand behind it.

## Every green build reaches the App Store

Nobody sends a build to App Review. `.github/workflows/app-store.yml` runs after every TestFlight run and once an hour, and for iPhone and Mac in turn it sends the newest build that is fit for the App Store, with automatic release. A newer build replaces one still waiting for review. It uses apple-distribution-kit's `app-store` action; [its manual](https://github.com/ourostack/apple-distribution-kit/blob/main/docs/manual.md#every-green-build-reaches-the-app-store) says what each App Review state leads to.

- **Only a real rejection stops it.** The action opens an `app-review` issue with Apple's state and holds that platform's releases until the issue closes. Close it with the pull request that fixes it ("Fixes #n") and the first build containing the fix is sent; close it by hand after a listing fix or a reply to Apple and the newest build is sent. Anything else Apple refuses opens an "App Store release is stuck" issue that closes itself when the next run works. These issues are for agents. TestFlight carries on throughout.
- **Which build** (`scripts/app-store-candidate.rb`): a build TestFlight counted a crash on, or that a tester sent a crash report for, is left out, and the one before it is sent. See the decisions below.
- **What's New** (`scripts/lib/app_store_candidate.rb`): the tales in `changes/` that were added or changed between the commit of the build that is live and the commit of the build being sent, so each platform tells exactly what is new to the people who have it. Nothing is archived by hand for this. A `whatsNew` written in the listing since the live build wins over the tales. A build with no tale gets "Small fixes and polish."
- **Version numbers** come from the kit (`scripts/next-app-version.sh`), so a number Apple has closed is never reused.
- **Phased release** stays on (`version.phasedRelease` in the listing), and the phased release watch below still pauses a rollout that starts crashing.

### What was decided, and why (2026-12-22)

Ari asked that fixes reach the App Store without being sent ("keep the fixes flowing thru to app store"). Each older safeguard was checked for the job it does before it was kept or dropped.

- **The 12-hour TestFlight soak is gone.** It existed because iOS 1.2 crashed on launch for App Review and on real phones while every simulator check was green (#355), and TestFlight had counted those crashes. It held every fix back half a day, and it passed a build nobody had installed, so on most builds it proved nothing. What caught that class of crash since is Launch smoke at the iPhone's stack size, which now runs for every published commit before its build is recorded.
- **A crash TestFlight counted still keeps a build out.** That is the part of the gate that had evidence behind it, and it costs no waiting.
- **Launch smoke is part of "green".** A build whose commit failed it is never recorded, so it is never sent.
- **Phased release and its automatic pause stay.** They limit the harm of a crash that only real devices show.


TestFlight writes down each build that may go on to the App Store, and nothing else is sent from.

- **Launch smoke runs in the TestFlight run**, for the commit being published, beside the two publish jobs (`launch-smoke` in `testflight.yml`). After TestFlight used to run it, hours later and only when the commit was still main's head, so most published builds never had a result.
- **The record** (`record-builds` in `testflight.yml`, `scripts/testflight-builds.rb`): the iPhone and iPad build is recorded when it is on TestFlight and Launch smoke passed for its commit. The Mac build is recorded when Apple has called its upload valid; Launch smoke launches only the iOS app.
- **A record is a GitHub deployment** of the build's commit in the `testflight-builds` environment, with the platform and build number in its payload. It is not a tag, because GitHub refuses `GITHUB_TOKEN` a new ref at a commit whose workflow files differ from the ones it compares them with. `ruby scripts/testflight-builds.rb tags` turns the records into `testflight/ios/<build>` and `testflight/mac/<build>` tags in a clone, and `list` prints them. iPhone and Mac count builds separately, so each has its own tags.

## Phased release watch

Every version releases in phases over 7 days (`"phasedRelease": true` in `distribution/app-store/listing.json`; staging creates the phased release). `.github/workflows/phased-release-watch.yml` runs every half hour and pauses a rollout whose build starts crashing, so a bad build reaches few people while the fix goes through normal review.

- **Signals** (`scripts/lib/phased_release_watch.rb`): more TestFlight crashes (`betaBuildUsages`) or more TestFlight crash reports (`betaFeedbackCrashSubmissions`) on the build than when the watch first saw the rollout; on first sight, any crash report sent since the rollout started. These come only from TestFlight testers on that build, so they would not have caught 1.2.1, whose build TestFlight never saw crash. App Store crash counts come from the Analytics Reports API's "App Crashes" report: the ONGOING report request for Spoonjoy exists since 2026-11-15, and reading it is the next signal to add once its daily instances can be recorded.
- **What it touches:** only an `ACTIVE` phased release, re-read just before the `PATCH` to `PAUSED`. A rollout completed on purpose (`COMPLETE`), paused or not started is never changed, and it never resumes anything. When someone resumes a paused rollout, even one paused and resumed by hand between two runs (Apple's `totalPauseDuration` grows), the watch counts from the crashes and reports at that moment, so a deliberate resume is never paused again on old crashes. On first sight, a rollout that was paused before is not paused on old reports.
- **Issue:** one per rollout, `Phased release: <platform> <version>` (label `phased-release`); the counts live in a hidden marker in its body, and the issue closes when the rollout is `COMPLETE`. Closing it by hand restarts the watch from that moment's counts. One rollout's error doesn't stop the others; the run fails after checking them all.
- **Switch:** it writes to App Store Connect only when the repository variable `PHASED_RELEASE_AUTO_PAUSE` is `on` (`gh variable set PHASED_RELEASE_AUTO_PAUSE --body on`). Otherwise it comments once what it would pause, and turning the switch on then pauses on that finding.

## App Review

While any version is with App Review, check its state at the start of every session and after every long wait, not only CI. Apple announces a rejection only by email and in App Store Connect, so it can sit unseen for hours.

- **Watch:** `.github/workflows/app-review-watch.yml` runs every half hour. It keeps one issue per platform and version, titled `App Review: <platform> <version>` with the `app-review` label, and comments when the state changes. It closes the issue when the version is live. Look for open `app-review` issues before starting release work.
- **State:** run the App Store release workflow with action `status`. `REJECTED`, `METADATA_REJECTED` and `INVALID_BINARY` are rejections; the matching review submission reads `UNRESOLVED_ISSUES`. `PENDING_DEVELOPER_RELEASE` means approved and waiting for action `release`; with release type `AFTER_APPROVAL`, Apple releases it on its own.
- **Reason:** action `review-messages` lists review submissions and tries every Resolution Center route. With only the API key, the public API answers 404 and the web API answers 401 ([run 40384846591](https://github.com/spoonjoy/spoonjoy-apple/actions/runs/40384846591)), so the reason text needs a signed-in Apple ID web session. Borrow the operator's signed-in browser through the Playwright Extension and, from a page on `appstoreconnect.apple.com`, fetch `/iris/v1/resolutionCenterThreads?filter[reviewSubmission]=<submission id>` and then `/iris/v1/resolutionCenterThreads/<thread id>/resolutionCenterMessages?include=fromActor,rejections` (unofficial endpoints, observed in [App-Store-Connect-CLI #775](https://github.com/rudrankriyam/App-Store-Connect-CLI/issues/775)). Signing in is the operator's step; never type a password, and never print or store session cookies or the extension token. `apple-distribution-kit` documents the same recipe.
- **Resubmit:** fix, ship a new build through TestFlight, stage the listing, then run the submit workflow. The watch comments again when the version is waiting for review.
