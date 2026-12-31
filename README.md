<!-- spoonjoy:brand:start -->
<p align="center">
  <a href="https://spoonjoy.app"><picture>
    <source media="(max-width: 600px) and (prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/spoonjoy/.github/main/brand/headers/spoonjoy-apple-narrow-dark.webp">
    <source media="(max-width: 600px)" srcset="https://raw.githubusercontent.com/spoonjoy/.github/main/brand/headers/spoonjoy-apple-narrow-light.webp">
    <source media="(prefers-color-scheme: dark)" srcset="https://raw.githubusercontent.com/spoonjoy/.github/main/brand/headers/spoonjoy-apple-dark.webp">
    <img src="https://raw.githubusercontent.com/spoonjoy/.github/main/brand/headers/spoonjoy-apple-light.webp" alt="Spoonjoy on a Mac showing the kitchen, beside two iPhones: one in cook mode with a ten-minute timer, one on the Lemon Pantry Pasta recipe" width="100%">
  </picture></a>
</p>
<!-- spoonjoy:brand:end -->

# Spoonjoy for iPhone, iPad and Mac

The native SwiftUI app, with a cook mode that walks you through a recipe one step at a time.

[spoonjoy.app](https://spoonjoy.app) · [Web app and API](https://github.com/spoonjoy/spoonjoy-v2) · [API and MCP](https://spoonjoy.app/developers) · [Design language](docs/native-design-language.md) · [AGENTS.md](AGENTS.md)

**Start:** with Xcode 27, run the core tests with `swift test --disable-xctest --parallel`, then open `Spoonjoy.xcodeproj` and run the `Spoonjoy iOS` scheme ([Build and test](#build-and-test)).

Not on the App Store yet: the app is with App Review, and the open [`app-review` issues](https://github.com/spoonjoy/spoonjoy-apple/issues?q=is%3Aopen+label%3Aapp-review) show where each version stands. Until then, cook on [spoonjoy.app](https://spoonjoy.app).

Internal testers get every green build of `main` through TestFlight. The app talks to the Spoonjoy web app's `/api/v1` API and signs in through its OAuth flow; the web app and API live in [spoonjoy/spoonjoy-v2](https://github.com/spoonjoy/spoonjoy-v2). `AGENTS.md` holds the product intent and the working rules for agents.

## Layout

- `Sources/SpoonjoyCore/`: all app logic that does not need UIKit or AppKit (API client, auth, cache, offline queue, sync engine, view models, deep links). This is where logic goes so it can be unit tested.
- `Apps/Spoonjoy/Shared/`: SwiftUI views, app shell, design components, assets, `Info.plist` and entitlements shared by both platforms.
- `Apps/Spoonjoy/iOS/`, `Apps/Spoonjoy/macOS/`: the two app entry points.
- `Apps/Spoonjoy/LiveActivity/`: the cook-timer Live Activity and widget.
- `Apps/Spoonjoy/Journeys/`, `Apps/Spoonjoy/UITests/`: XCUITest journeys that drive the real app against the web QA environment, and the shopping UI tests.
- `Spoonjoy.xcodeproj`: the Xcode project (schemes `Spoonjoy iOS` and `Spoonjoy macOS`). `scripts/generate-xcode-project.rb` generates it.
- `Sources/SpoonjoyReins/`, `Sources/spoonjoy-reins/`, `Tests/SpoonjoyReinsTests/`: Ouro Reins, Spoonjoy's shell driven headless over the fixture kitchen with the network blocked, its command-line runner, and the headless journeys behind the `Reins journeys` step of the required `Swift tests` check.
- `ouro-check.json`, `walks/`: who has walked Spoonjoy for real and what they found, in [Ouro check's shape](https://ui.ouroboros.bot/docs/guardrails/#walked-evidence), with the transcripts.
- `Sources/SpoonjoyScenarioVerifier/`, `Sources/SpoonjoyJourneyRules/`, `Sources/SpoonjoyNativeDogfood/`: command-line tools: the scenario verifier, the lint for journey house rules, and the API dogfood client.
- `Tests/SpoonjoyCoreTests/`: Swift Testing suite for `SpoonjoyCore` and for the repository's own contracts.
- `scripts/`: Ruby and shell checks and tooling used by CI and by local validation.
- `docs/`: design language, Apple distribution, advisory policy and API dogfood notes.
- `distribution/`: TestFlight configuration read by the shared [apple-distribution-kit](https://github.com/ourostack/apple-distribution-kit).

## Requirements

Xcode 27 (CI pins `/Applications/Xcode_27.1.app`; 27.0 works locally but compiles out the iPhone Duo hinge code) and Ruby 3.3 with Bundler for the scripts (`bundle install`). The Debug and Release builds target iOS 27 and macOS 27; the `BootstrapDebug` configuration used below targets iOS 26.5 and macOS 26.2.

## Build and test

CI runs the unit tests with coverage and requires every line of `Sources/SpoonjoyCore` to be covered.

```sh
# Unit tests for SpoonjoyCore
swift test --disable-xctest --parallel

# Build the apps
xcodebuild -project Spoonjoy.xcodeproj -scheme "Spoonjoy iOS" -configuration BootstrapDebug \
  -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build
xcodebuild -project Spoonjoy.xcodeproj -scheme "Spoonjoy macOS" -configuration BootstrapDebug \
  -destination 'generic/platform=macOS' CODE_SIGNING_ALLOWED=NO build
```

UI journeys are validated in CI, not on your machine: they run against the QA mirror of the web app with disposable accounts (see `AGENTS.md`, section Validation). Local simulator runs are for writing code.

## CI

In short: a pull request runs its required checks, then auto-merges through the merge queue, which runs them all again; `main` runs Native, then TestFlight, then the optional checks. All workflows are in `.github/workflows/`. The jobs that need the iOS 27 SDK run on the scarce `xcode-27` runners and share the `.github/actions/select-xcode` composite action. `Swift tests` doesn't need it, so it runs on `macos-26-intel` with Xcode 26.x via `.github/actions/select-swift-toolchain`: GitHub often never places arm64 macOS jobs for this org (#333). `App bundle` runs on Ari's Mac when the run is trusted and at most one run is ahead of it there (two for the merge queue). A pull request's skips when that Mac has no room, because the merge queue builds it before it merges and hosted Macs are kept for TestFlight. And a merge queue run that finds that Mac free runs `Swift tests` there too, with Xcode 27 (`scripts/pick-mac-runner.rb`).

- `native.yml` (**Native**): runs on every pull request, in the merge queue and on every push to `main`. A push skips both Mac checks when the queue already passed them on the same commit. `Swift tests` builds the package once and runs every check that needs it from that build: the unit tests with coverage, the headless Reins journeys, the journey house rules and the native scenario verifier. Required checks on `main` are `Swift tests`, `App bundle` and `Contracts`, plus `Changelog fragment` from `changelog.yml`. `Ruby advisory scan` runs alongside them.
- Optional checks (`journeys.yml`, `feel.yml`, `beta-sdk.yml`, `app-intents-xray.yml`, `browser-sign-in-simulator.yml`) run on `main`, not on pull requests: `after-testflight.yml` runs them on main's head each time a TestFlight run finishes. One run at a time tests its commit to the end, even once main has moved on, and the newest commit waits for the next. To check a branch, start the one you need by hand: `gh workflow run journeys.yml --ref <branch> -f only=duo` (or `live`, `siri`, `parity`, `shopping`), or `gh workflow run feel.yml --ref <branch>`. Runs started by hand take turns in three lanes of their own, so they don't wait behind main's; the commit's hash picks the lane, so runs on one commit share it. To show that a new check catches a fault, run it on the branch without the fix, then with it. `scripts/test/optional_checks_wait_test.rb` keeps every macOS job but the required ones off pull requests. When a pull request closes, `pr-closed.yml` cancels its unfinished Native run.
- `journeys.yml` (**Journeys**): XCUITest against QA. **Live journeys** is the thin live layer (cook-session sync, the edit conflict, sign-in and blocked chefs, plus the UI and OS checks a headless test cannot make); headless Journeys in `SpoonjoyReinsTests` carry the rest. A network or launch failure is retried once on fresh accounts and reported as infrastructure in the job summary (`scripts/live-journeys.rb`); an assertion failure is never retried. **Parity capture** (iPhone and iPad) goes through the same wrapper and gets the same single retry on a rebooted simulator. Also runs the Duo journeys and shopping UI tests. Not a required check.
- `two-phones.yml` (**Two phones**): two people on two iPhone simulators at once, against QA. The cook logs the chef's recipe, and the chef has to see it on their own phone. It runs on `main` once a day. Three scheduled tries share the day, and the first to get a Mac is the day's walk. A cancelled run means no walk was needed or none got a Mac, never that one failed. A failed walk, three days without one, or a broken check before it opens an issue labelled `two-phones`, which closes when a walk passes (`scripts/daily-walks.rb`). It checks no push, because a GitHub runner's simulators can't get one. Not a required check.
- `self-hosted-server.yml` (**Self-hosted server**): the app on a Spoonjoy server someone runs themselves, built on the runner from spoonjoy-v2's `self-host/` folder. `self-hosted-daily.yml` (**Self-hosted server, daily**) runs it on `main` once a day, by the same rules as Two phones, with issues labelled `self-hosted-server`. Not a required check.
- `beta-sdk.yml` (**Beta SDK**): compiles the iOS app with every Xcode 27.1 or newer on one Mac, one after another (`scripts/build-beta-sdks.rb`), to catch API breakage early. Its summary gives each version's result. Not a required check.
- `app-intents-xray.yml` (**App Intents X-ray**): Ouro AX's X-ray, on `main` after TestFlight. First it lints the Siri AI app skills in `Apps/Spoonjoy/Shared/Skills.skillsbundle` (`ouro-ax-skills lint --strict`) and checks the App Intents metadata Xcode compiled, at the `ourostack/ouro-ui-apple` version `Package.swift` pins, against `config/xray-expected.json` (`ruby scripts/check-xray.rb <report.json>`). Then its behaviour stage runs the app's intents, signed in to QA. Not a required check.
- `browser-sign-in-simulator.yml` (**Browser sign-in on the iOS simulator**): Continue with Google or GitHub, with a fake sheet and then the live chain to accounts.google.com, on `main` after TestFlight. Not a required check.
- `changelog.yml` (**Changelog**): the `Changelog fragment` check. An app change needs a fragment in `changes/` or the `no-user-facing-change` label; it reruns on its own when a label changes, and checks every waiting fragment.
- `testflight.yml` (**TestFlight**): publishes to internal TestFlight after Native succeeds on a `main` push.
- `feel-each-build.yml` (**Feel of each build**): after a TestFlight run publishes, checks every screen of that build on all six current iPhones, one at a time in a Mac lane of their own. Not a required check; a red one is fixed on `main`, and a build that failed on a phone is not sent to the App Store. Beside it, the main pages are saved and compared with the last ones, and what grew goes in the run's summary.
- `store-scenes.yml` (**Store scenes**) and `store-frames.yml` (**Store frames**): Store scenes photographs the App Store scenes in the App Store build on the review demo kitchen, on demand at release and only when the screens changed. Store frames tests the deterministic frame renderer when it or its spec changes ([App Store screenshots](docs/apple-distribution.md#app-store-screenshots)). Not required checks.
- `app-store.yml` (**App Store**): sends every green TestFlight build of `main` to App Review by itself, on iPhone and Mac, with automatic release, and turns a rejection into an `app-review` issue ([how](docs/apple-distribution.md#every-green-build-reaches-the-app-store)). `app-store-preview.yml` shows what the listing would change on each App Store page, and only reads. `app-store-release.yml` reads a version's state and App Review's messages ([App Review](docs/apple-distribution.md#app-review)).

To X-ray a local build:

```sh
swift package resolve && swift build -c release --package-path .build/checkouts/ouro-ui-apple --product ouro-ax-xray
.build/checkouts/ouro-ui-apple/.build/release/ouro-ax-xray --app <Spoonjoy.app> --out <dir>
```

## Release

Every green Native run on `main` publishes that exact commit to the internal TestFlight group. Each build that is fit goes on to App Review and the App Store by itself, on iPhone and Mac. What to Test and the App Store's What's New are assembled from the changelog fragments in [`changes/`](changes/README.md). `docs/apple-distribution.md` describes the pipeline, the evidence it checks, and how to roll back with a manual dispatch.

`main` is the only thing that ships. A fix for a version App Review rejected merges to `main` like any other change, with "Fixes #<the `app-review` issue>", and the first build that contains it is sent ([App Review](docs/apple-distribution.md#app-review)). apple-distribution-kit numbers each build's version; the project's number is raised only to name a bigger release.

## License

Spoonjoy is source-available under the [Functional Source License, Version 1.1, MIT Future License](LICENSE.md) (FSL-1.1-MIT), copyright Ari Mendelow. You may read, run, modify and learn from the code for any purpose except offering a competing commercial product or service. Each release becomes available under the MIT license two years after it is published. The Ouro UI packages it builds on come from [ouro-ui-apple](https://github.com/ourostack/ouro-ui-apple), which is MIT-licensed.
