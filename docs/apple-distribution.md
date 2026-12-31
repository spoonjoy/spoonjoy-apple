# Apple Distribution

Spoonjoy Apple uses the shared `ourostack/apple-distribution-kit` contract for
Apple distribution planning and TestFlight publishing. The native app manifest
is `distribution/apple-distribution.json`; it targets the primary iOS bundle ID
`app.spoonjoy`.

Current scope:

- iOS/TestFlight internal beta publishing through `ourostack/apple-distribution-kit`.
- App Store releases for iPhone, iPad and Mac, [from every green build](#every-green-build-reaches-the-app-store).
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
answers the project's own `MARKETING_VERSION` until a version with that number
goes to App Review, and the next one up after that (1.3.1, then 1.3.2). The iPhone and Mac builds of a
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

`.github/workflows/testflight.yml` is continuous delivery for internal TestFlight. When a `Native` push run on `main` completes successfully, the workflow publishes that exact commit. It runs only for push runs of `main` in this repository, never for pull requests or forks, and its definition always comes from trusted `main`. If `main` has moved on by the time the run starts, it skips that commit with a step-summary note, because the newer commit's own `Native` run publishes it. Once such a run has started, it publishes even if `main` moves on while it waits for a Mac; only a rerun steps aside, when a newer run has already uploaded. A manual dispatch remains available for rollbacks and build-number overrides: run it from its trusted `main` definition and provide the full lowercase 40-character `source_sha`.

For an ordinary release, `source_sha` must equal the current `main` head. The
verifier checks out that exact SHA and requires a successful `Native` push run
whose head is that exact SHA. All protected jobs must be present and successful, there or, for the Mac jobs that run
skips, in the merge queue's run of the same SHA, or of the nearest commit before it when only files those jobs
can't read changed since: `Swift tests`, `App bundle` and `Contracts`
(`scripts/lib/green_commit.rb` holds both lists).

What to Test is worked out at publish time, for each platform on its own: the changelog lines added or
changed since that platform's last recorded build, then, under "Not on the App Store yet", the others
whose `testflight` line the platform's live version doesn't have (`changes/README.md`). App Store Connect says which
build is live. When that can't be read, or the live build has no record, the list is left out with a warning.
The builds are the deployments of the `testflight-builds` environment
(`scripts/lib/testflight_builds.rb`). With none recorded, every waiting line counts as new. An iPhone
build is recorded only once it passes Launch smoke, and one that wasn't is not counted from. The
iPhone's note goes to its testers and is kept with the run as
`testflight-release-candidate-note-<source_sha>-<run id>`. The Mac's is only kept, in the Mac job's
artifacts: the Mac upload doesn't send one yet.
The release fails closed when the Native run or a required job is missing, unsuccessful or mismatched,
or when the builds can't be read.

The workflow pins every external action to a full commit SHA, except Ouro UI for
Apple's `feel-phones.yml`: that follows its repository's `main` with read access
only, and runs the scripts of the version `Package.swift` pins at the commit being
released. An explicit rollback (`allow_rollback`) runs the version `main` pins
today instead, because an old build's version can lack scripts that workflow
needs. The check after each release (`feel-each-build.yml`) always runs today's
version, for the same reason. The TestFlight workflow's checkout of
`ourostack/apple-distribution-kit` is also pinned to an audited full commit SHA,
then built with pinned Node `22.17.1` from its lockfile under
`.ci/apple-distribution-kit`. The complete generated `dist/` tree must match the
audited aggregate SHA-256
`6663ef8ef53e749416c46d375bf6dc2c4330a0c5690a5acfb863a09061bd12c2`.
The `Ouro Feel` job, which opens every screen of that exact commit on an iPhone Duo
folded shut, and the `Build for TestFlight` job start together, so a release waits for a
Mac once. The build goes to Apple with no testers on it, and the job stops before
archiving if any TestFlight group is set to receive every build. The `Publish internal
TestFlight` job, on Linux, gives that build to Spoonjoy Internal only once Ouro Feel has
passed. If it fails, the build stays at Apple unused, its number is spent, and neither a
tester nor App Review gets it.

Each job runs the candidate verifier before it prepares App Store Connect credentials.
`Build for TestFlight` then takes the next build number, archives the exact source and
uploads the IPA. `Publish internal TestFlight` waits for Apple to mark the build `VALID`,
dry-runs and applies the internal publish, and verifies membership in `Spoonjoy Internal`.

Release-control scripts remain checked out at the trusted workflow's exact
`main` SHA. The selected app commit is checked out separately under
`release-source/`, so an explicit rollback changes the app source being built
without reverting the verifier or publish-control logic that authorizes it.

The GitHub-hosted runner trust boundary still includes the runner image, Xcode,
and the runner-provided `gh` client. The workflow uses `gh` only for read-only
GitHub evidence queries; source-changing actions,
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
`rollback_reason`. Also give
`rollback_notes`: the changelog says what is new and a rollback takes things away, so What to Test is
what you write there. The same successful Native run and required-job checks still apply; unrelated
commits, and rollbacks without a reason or notes, are rejected.

`rollback_notes` is rejected without `allow_rollback`, and
not used when `source_sha` is main's newest commit, which is an ordinary release. It cannot bypass a missing, failed, or superseded Native run.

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

The CI publish driver is `scripts/ci-publish-testflight.sh`: `build` archives and
uploads on the Mac, and `testers` hands the build out on Linux. It consumes the
verified source SHA and release-note artifact, materializes an ephemeral
distribution manifest with those exact notes, and records the provenance in the
publish summary. It fails the job if any of these validations fail:

- the checkout, selected SHA, or release-note SHA does not match;
- a TestFlight group is set to receive every build, because it would get one before Ouro Feel has passed it;
- the App Store Connect app for `app.spoonjoy` cannot be resolved;
- the uploaded build does not become `VALID`;
- the `Spoonjoy Internal` beta group cannot be resolved;
- `testflight publish --mode dry-run` reports blockers;
- `testflight publish --mode apply` fails;
- `/v1/betaGroups/$ASC_INTERNAL_GROUP_ID/builds` does not contain the build;
- `/v1/betaGroups/$ASC_INTERNAL_GROUP_ID/betaTesters` reports zero testers;
- `/v1/buildBetaDetails/$ASC_BUILD_BETA_DETAIL_ID` is not `IN_BETA_TESTING`.

### main is the only thing that ships

There are no release branches. A fix for a version App Review rejected merges to `main` with "Fixes #<the `app-review` issue>", and the first build that contains it is sent ([App Review](#app-review)). `release/<version>` branches existed to rebuild a version in review without the unreleased work on `main`; now every green build of `main` is released, so `main` holds no unreleased work to keep out. Native runs on pushes to `main` only, and TestFlight, the App Store workflow and Store scenes take no branch.

Publish only from green: TestFlight publishes a commit only after every required check passed on it, in its Native push run or in the merge queue's run of the same commit. The App Store workflow sends only builds TestFlight recorded, with the listing and the screenshots of the same commit.

### One project version, shared listing rules

`scripts/check-release-train.rb` runs in Contracts on every pull request and fails when:

- `MARKETING_VERSION` in `Spoonjoy.xcodeproj/project.pbxproj` or `scripts/generate-xcode-project.rb`, `version.versionString` in `listing.json`, or a channel's `store.version` in `apple-distribution.json` differ, or `listing.json`'s `mac` section sets its own `version.versionString`;
- a `whatsNew` is written in `listing.json` for one platform and left out for the other. Write it for both or for neither, or set `null` for a platform's first version;
- the privacy, support or marketing URL differs between the platforms.

That one number is only the floor each build's version is counted up from (`scripts/next-app-version.sh`). The iPhone and Mac builds are sent to App Review separately, so their live versions and states differ all the time. The daily "Release train drift" job compared them and kept an issue open while they differed; it is gone (2026-12-23), because that difference is now the normal state and the issue would never close.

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

Screenshots go with each build by themselves ([below](#app-store-screenshots)). The rest of the store art needs the API key too, not the App Store Connect website:

- **iPhone Duo screenshots.** Add a folder under `screenshots` with `"displayType": "APP_IPHONE_DUO"` and sizes `[2007, 2853]` (inner screen) and `[1398, 2034]` (outer screen). Apple's published 4.6 spec leaves Duo out, but the live API accepts `APP_IPHONE_DUO`, `IMESSAGE_APP_IPHONE_DUO` and preview type `IPHONE_DUO` (checked 2026-11-11).
- **Product page header and search results art** (iOS 27 creative assets). Name them in `listing.json` as `"creativeAssets": {"PRODUCT_PAGE_HEADER_ASSET": "creative/header.png", "APP_STORE_SEARCH_RESULTS_ASSET": "creative/search.png"}`, with paths relative to `distribution/app-store/screenshots`. The header is 5244x2950 or 3840x1646, and the search results art is 5244x2950 or 3:2 from 1920x1280 to 3840x2560, all without transparency. `scripts/stage-app-store-listing.rb` uploads each one to the app's Asset Library and places it on the version. It records the file's MD5 in the image's reference name, so an unchanged file is not uploaded again. The `mac` section takes its own `creativeAssets` and does not inherit the iOS ones. The App Store workflow doesn't send creative assets, and `listing.json` names none today.

## Mac App Store Build

The Mac app ships as the macOS platform of the same App Store record as the iPhone app (universal purchase), so both targets use the bundle ID `app.spoonjoy`. The Mac target signs with its own entitlements, `Apps/Spoonjoy/macOS/SpoonjoyMac.entitlements`, which turn on App Sandbox (the Mac App Store rejects apps without it), and it builds with the hardened runtime.

The `publish-mac-app-store` job in `.github/workflows/testflight.yml` runs beside the iPhone jobs for the same verified commit. A Mac failure never blocks the iPhone build:

1. `signing import` imports the same Apple Distribution identity. A separate step imports the Mac Installer Distribution identity, which signs the `.pkg`, from the repository secrets `MAC_INSTALLER_CERTIFICATE_P12_BASE64` and `MAC_INSTALLER_CERTIFICATE_PASSWORD` into its own temporary keychain. That certificate (`VW477JD8WC`) expires on 2027-10-25.
2. `signing profiles --profile-type MAC_APP_STORE` installs the `ADK CI Mac app.spoonjoy <certificate id>` profile and writes export options on top of `distribution/ExportOptions.mac-app-store.plist`, with the installer identity added.
3. `scripts/ci-publish-mac-app-store.sh` numbers the build after the newest `MAC_OS` build, runs `scripts/package-mac-app-store.sh` (which refuses an archive that is not sandboxed or not `app.spoonjoy`), opens the app with `scripts/open-mac-app.sh`, uploads with `altool --type macos` and waits until App Store Connect marks the build `VALID`.

`open-mac-app.sh` passes when the app shows a window, stays open for 20 seconds and quits when asked. A build that doesn't is never uploaded, so it is never recorded for the App Store. The app it opens is a copy signed for that Mac alone, because macOS won't open an App Store build that didn't come from the App Store, so push, associated domains and Sign in with Apple are off in it. What a failed app was doing, or its crash report, is in the run's `mac-app-store-publish-artifacts` under `open-mac-app`. The script opens and ends apps, so try changes to it on a hosted Mac.

The job itself sends nothing to App Review. The App Store workflow does that with the recorded build, [as for iPhone](#every-green-build-reaches-the-app-store).

## Feedback from testers

What testers send from TestFlight reaches Slugger by itself, the same way for every app on the App Store Connect team. Nothing in this repository runs for it. The webhooks are made by `scripts/appstore-hooks.ts` in [ourostack/ouro-work-substrate](https://github.com/ourostack/ouro-work-substrate/blob/main/docs/event-relay.md), and Slugger's own watch also asks Apple every 5 minutes.

A fix isn't confirmed when a build with it ships. It's confirmed when the tester who wrote says so.

## App Store screenshots

No agent takes App Store screenshots; CI makes them, with the captions of the commit being released.

1. **Scenes:** dispatch "Store scenes" (`.github/workflows/store-scenes.yml`) from `main`; it photographs main's head. `StoreScenesUITests` signs the App Store build in as the review demo account, whose kitchen is seeded from `distribution/app-store/review-demo-kitchen.json`, and photographs each set's scenes. The status bar reads 9:41 with full bars and battery, the locale is en_US, and the scene name sets the appearance (`-dark`). It runs on iPhone 6.9", iPhone 6.1" and iPad 13", one device at a time. The scenes are kept for 90 days as an artifact named by their scene key (`scripts/store-frames/scene-key.mjs`), which hashes the app's screens, the project's build settings, the scene test, the demo kitchen, how scenes are taken (this workflow and its simulator scripts) and the scene lists. A commit whose key already has scenes needs no Mac, so screens are photographed only when something on them changed.
2. **Frames:** `scripts/store-frames/render.mjs` puts each scene in its device frame with the caption from `distribution/app-store/frames/spec.json`, at the App Store's exact size and without alpha. It uses the app's own fonts and the Chromium pinned in `package-lock.json`, and loads nothing from the network. It also makes the iOS 27 product page header (3840x1646, no caption, because the App Store sets the app's name over it) and the search results art (3840x2560) from the iPhone 6.9" scenes, into `creative/`, where `listing.json`'s `creativeAssets` can name them. `--check` renders everything twice and fails unless every byte matches. The "Store frames" workflow tests it whenever the renderer or the spec changes.
3. **Upload:** the App Store workflow makes each platform's screenshots from the commit of the build it sends (`scripts/store-frames/release-pictures.mjs`), and the kit uploads a set only when it differs from Apple's. It frames the scenes photographed for that commit's key, or else the newest ones from a commit it contains, so a new caption goes out with the next build and needs no Mac. The iPhone Duo and the Mac are framed from scenes checked in under `distribution/app-store/frames/scenes/` (a set's `scenes_from`), so theirs change only when someone checks in new ones. For the Mac, dispatch "Mac capture" (`.github/workflows/mac-capture.yml`), which photographs the app's window on the same demo kitchen with no sign-in, and copy the `light-` shots you need from its `mac-capture` artifact into `scenes/mac/`.
4. **When the screens change,** the run warns that the photographs are older than the build, on its page, and still uses them: run Store scenes when they no longer show the app. A set with no photographs at all, because a caption names a new scene or the old ones expired, keeps Apple's pictures and holds nothing back. The workflow opens "App Store screenshots need new photographs" and closes it when they are there.

Every caption must stay true of the build it ships with (Guideline 2.3). The first three shots of a set are the ones search results show, so they lead with cook mode, a recipe and the kitchen. One shot is in Dark Mode.

## Every green build reaches the App Store

Nobody sends a build to App Review. `.github/workflows/app-store.yml` runs after every TestFlight run and once an hour, and for iPhone and Mac in turn it sends the newest build that is fit for the App Store, with automatic release. A version already with App Review keeps its place, and the newest build goes after it is live. It uses apple-distribution-kit's `app-store` action; [its manual](https://github.com/ourostack/apple-distribution-kit/blob/main/docs/manual.md#every-green-build-reaches-the-app-store) says what each App Review state leads to.

- **Only a real rejection stops it.** The action opens an `app-review` issue with Apple's state and holds that platform's releases until the issue closes. Close it with the pull request that fixes it ("Fixes #n") and the first build containing the fix is sent; close it by hand after a reply to Apple and the newest build is sent. Anything else Apple refuses opens an "App Store release is stuck" issue that closes itself when the next run works. These issues are for agents. TestFlight carries on throughout.
- **Which build** (`scripts/app-store-candidate.rb`): a build TestFlight counted a crash on, or that a tester sent a crash report for, is left out, and the one before it is sent. So is an iPhone build that failed "Feel of each build" on a phone, until that phone passes on a rerun. See the decisions below.
- **A crash on the build that is live opens an issue** ([#678](https://github.com/spoonjoy/spoonjoy-apple/issues/678)): the same hourly run asks TestFlight about the live build. A build with a crash is never sent, so one there is new. One issue per build. TestFlight only hears from testers. When a released build stops opening on anyone's device, the app tells the server, and the issue opens in `spoonjoy-v2`.
- **Internal testers get it too:** the run also puts that build in the app's internal TestFlight groups (`Spoonjoy Internal`), without a notification, if no internal tester has it yet. While an earlier version is with Apple, they can try the build before its turn; otherwise it goes to them and to App Review in the same run. A Mac upload joins no group by itself, so without this the crash check above had nothing to read on the Mac.
- **Privacy answers:** a build is kept back from App Review, though not from testers, if the `.xcprivacy` files in its commit declare data the App Store page's App Privacy answers don't cover, or if that page can't be read.
- **What's New** (`scripts/lib/app_store_candidate.rb`): the tales in `changes/` that were added or changed between the commit of the build that is live and the commit of the build being sent, so each platform tells exactly what is new to the people who have it, cut at the App Store's 4000 characters. A `whatsNew` written in the listing since the live build wins over the tales. A build with no tale gets "Small fixes and polish."
- **The listing and screenshots** ([#576](https://github.com/spoonjoy/spoonjoy-apple/issues/576)) go with the build, from the build's own commit, and only where they differ from Apple's: words, keywords, links, App Review details, categories, age rating and pictures. What both platforms share (name, subtitle, privacy link, categories, age rating, content rights) comes from the iPhone's listing only, so an older Mac build can't put it back. While a Mac version is with App Review Apple can't take those, so an iPhone version sent then leaves them out and a later one carries them. An iPhone version Apple rejected still names them, because they may be its fix: if Apple won't take one yet, it waits until the Mac review ends. `price`, `availability` and `creativeAssets` in `listing.json` are not sent.
- **If the listing or a picture can't be sent, that platform's version waits**, and the "App Store release is stuck" issue says why. Apple locks the page when a version is sent, so sending anyway would show an old or half-changed page until the version after. For an urgent fix, undo the listing change on `main` and the fix goes with the next build. A set with no photographs doesn't hold anything ([screenshots](#app-store-screenshots)).
- **See what the listing would change:** run App Store preview (`gh workflow run app-store-preview.yml`). It compares `listing.json` and the screenshots on `main` with each platform's page and shows both sides of every difference on the run's page. It only reads, needs no build, and never shows an App Review detail.
- **Retiring the tales** (`retire` in `app-store.yml`, `ruby scripts/changelog.rb retire`): once a tale is live on every platform it is for, word for word, the workflow opens a pull request, as the Ouro Current app and with auto-merge on, that deletes it from `changes/`. While that pull request is in the merge queue GitHub refuses changes to its branch, so the run leaves it alone and a later run takes out any other live tales. It deletes and never moves a tale, because git follows a move: an edit merged at the same time would land in the moved copy and never be told. What's New never depends on retiring, and a build that differs from the live one only in `changes/` is not sent.
- **Version numbers** come from the kit (`scripts/next-app-version.sh`), so a number Apple has closed is never reused.
- **Phased release** is off (`version.phasedRelease` in the listing), so a version reaches everyone as soon as Apple approves it. See the 26 December decision below.

### What was decided, and why (2026-12-22)

Ari asked that fixes reach the App Store without being sent ("keep the fixes flowing thru to app store"). Each older safeguard was checked for the job it does before it was kept or dropped.

- **The 12-hour TestFlight soak is gone.** It existed because iOS 1.2 crashed on launch for App Review and on real phones while every simulator check was green (#355), and TestFlight had counted those crashes. It held every fix back half a day, and it passed a build nobody had installed, so on most builds it proved nothing. What caught that class of crash since is Launch smoke at the iPhone's stack size, which now runs for every published commit before its build is recorded.
- **A crash TestFlight counted still keeps a build out.** That is the part of the gate that had evidence behind it, and it costs no waiting.
- **A phone that failed "Feel of each build" keeps an iPhone build out ([#758](https://github.com/spoonjoy/spoonjoy-apple/issues/758)).** A run that was cancelled or hasn't finished holds nothing back, because most are cancelled and few finish before the build is sent. So a build can still go to App Review before its phones are tested. Once a run has failed, a rerun that is waiting or was cancelled doesn't clear the failure; that phone passing does. Only a phone's own test counts: a job that never got a Mac, one whose runner broke, or the one that saves the pages, does not. If GitHub can't be read, nothing is sent and the next hour tries again.
- **Launch smoke is part of "green".** A build whose commit failed it is never recorded, so it is never sent.
- **Phased release and its automatic pause are gone (2026-12-26, [#676](https://github.com/spoonjoy/spoonjoy-apple/issues/676#issuecomment-8089581504)).** On 22 December they stayed, to limit the harm of a crash that only real devices show. They didn't do that here, and they held fixes back:
  - **The first days of a rollout reached nobody,** so a clean day proved nothing. Apple's daily download files show automatic updates to 1.3 and 1.3.1 only from day 5. Apple can leave small numbers out.
  - **The watch was slow and saw no App Store crashes.** It was set to run every half hour and ran a median of 6.7 hours apart. Apple's App Crashes report had no daily files yet ([#366](https://github.com/spoonjoy/spoonjoy-apple/issues/366)).
  - **Each version starts its own rollout,** so a new version every day or two kept people on automatic updates from getting any of them.
  - **The cost:** a crash that only real phones show now reaches everyone at once. Launch smoke still has to pass before a build is recorded, and a fix reaches everyone as soon as Apple approves it.
  - **Turn it back on when** the first day of a rollout would reach enough people to show a crash, and something reads App Store crashes within the hour.
- **One report of a rejection.** The action's `app-review` issues replace the App Review watch, which reported the same states in a second place every half hour.
- **Nobody archives the tales (2026-12-23).** The pull request that raised the project's version used to move the shipped tales to `changes/released/`, and a check refused a version change that left them behind. With the kit numbering each build nobody raises the version, so nothing moved them, and the check that the waiting tales fit one What's New (iPhone was at 2,277 of 4,000 characters) would soon have failed every pull request that added a tale, most of all while App Review held a platform. The workflow now retires them itself, that check and the version rule are gone, and What's New is cut at 4000 characters where it is assembled (`Changelog.whats_new`).
- **Sending by hand is gone.** "Submit for App Review", its crash-gate override and its Launch smoke lookup are deleted, so there is one way to the App Store and it is main.


TestFlight writes down each build that may go on to the App Store, and nothing else is sent from.

- **Launch smoke runs in the TestFlight run**, for the commit being published, beside the two publish jobs (`launch-smoke` in `testflight.yml`). After TestFlight used to run it, hours later and only when the commit was still main's head, so most published builds never had a result.
- **The record** (`record-builds` in `testflight.yml`, `scripts/testflight-builds.rb`): the iPhone and iPad build is recorded when it is on TestFlight and Launch smoke passed for its commit. The Mac build is recorded when Apple has called its upload valid, and it is uploaded only after the app has opened (`scripts/open-mac-app.sh`); Launch smoke launches only the iOS app.
- **A record is a GitHub deployment** of the build's commit in the `testflight-builds` environment, with the platform and build number in its payload. It is not a tag, because GitHub refuses `GITHUB_TOKEN` a new ref at a commit whose workflow files differ from the ones it compares them with. `ruby scripts/testflight-builds.rb tags` turns the records into `testflight/ios/<build>` and `testflight/mac/<build>` tags in a clone, and `list` prints them. iPhone and Mac count builds separately, so each has its own tags.

## App Review

A version is with App Review most of the time now, so check for open `app-review` issues at the start of every session and after every long wait, not only CI. Apple announces a rejection only by email and in App Store Connect; the issue is how it reaches agents.

- **Watch:** the App Store workflow runs every hour and after every TestFlight run. A rejection opens an issue titled `App Review rejected <platform> <version>` with the `app-review` label, and anything else Apple refuses opens "App Store release is stuck (<platform>)". Look for open `app-review` issues before starting release work.
- **State:** run the App Store release workflow with action `status`. `REJECTED`, `METADATA_REJECTED` and `INVALID_BINARY` are rejections; the matching review submission reads `UNRESOLVED_ISSUES`. `PENDING_DEVELOPER_RELEASE` means approved and waiting to be released, which the App Store workflow does on its next run; with release type `AFTER_APPROVAL`, Apple releases it on its own.
- **Reason:** action `review-messages` lists review submissions and tries every Resolution Center route. With only the API key, the public API answers 404 and the web API answers 401 ([run 40384846591](https://github.com/spoonjoy/spoonjoy-apple/actions/runs/40384846591)), so the reason text needs a signed-in Apple ID web session. Borrow the operator's signed-in browser through the Playwright Extension and, from a page on `appstoreconnect.apple.com`, fetch `/iris/v1/resolutionCenterThreads?filter[reviewSubmission]=<submission id>` and then `/iris/v1/resolutionCenterThreads/<thread id>/resolutionCenterMessages?include=fromActor,rejections` (unofficial endpoints, observed in [App-Store-Connect-CLI #775](https://github.com/rudrankriyam/App-Store-Connect-CLI/issues/775)). Signing in is the operator's step; never type a password, and never print or store session cookies or the extension token. `apple-distribution-kit` documents the same recipe.
- **Resubmit:** merge the fix to main with "Fixes #<the issue>" in the pull request, and the first build that contains it is sent. A listing fix goes the same way, because the listing comes from the build's commit. After a reply to Apple, close the issue by hand and the newest build is sent.
