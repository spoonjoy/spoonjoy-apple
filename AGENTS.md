# AGENTS.md — Spoonjoy Apple

This repo contains the native Spoonjoy app for iPhone, iPad and Mac.

## Start here

- Needs Xcode 27, and Ruby 3.3 with `bundle install` for the scripts ([Requirements](README.md#requirements)).
- Unit tests: `swift test --disable-xctest --parallel`. Build: `xcodebuild -project Spoonjoy.xcodeproj -scheme "Spoonjoy iOS" -configuration BootstrapDebug -destination 'generic/platform=iOS Simulator' CODE_SIGNING_ALLOWED=NO build`.
- The app talks to the web app's `/api/v1` API; the API and MCP server are described at [spoonjoy.app/developers](https://spoonjoy.app/developers), and their source is in [spoonjoy/spoonjoy-v2](https://github.com/spoonjoy/spoonjoy-v2).
- Layout, CI and release: [README.md](README.md#layout).

## Interfaces follow Ouro UI

**[Interfaces follow Ouro UI](https://github.com/ourostack/.github/blob/main/agents/interfaces-follow-ouro-ui.md).** Every screen a person uses is built from Ouro HX, every door an agent uses is declared once with `ouro-actions` and checked by the Ouro AX X-ray in CI, Ouro is taken from its release tags (never copied by hand) and kept within a day of them, and what Ouro lacks is fixed in Ouro first.

<!-- ouro-ui:bar -->
**The bar, for people and agents alike** ([design craft](https://ui.ouroboros.bot/docs/design-craft/#the-bar)): would the people who made the Mac and the iPhone ship it? Whenever you scope or design something a person or an agent meets (a screen, a menu, a setting, a command, an action, a tool, a line of output):

1. Start from the jobs people do, in their words. Read a reference product's items, a service's functions or an API's fields as evidence of jobs, never as the list to build.
2. Make the first cut restraint: for each thing, name the job it serves and ask what breaks if it goes; if nothing does, leave it out and say why. Give each job one way in, not one per item or function, and extend the one that exists before adding another.
3. Build what is left well, the basics people use daily among it, for the person and for agents, with a result that says what it did.
4. Write how fresh people or fresh agents doing a real job will prove it, and rerun them after each small change.
5. Before you show a scope or design, follow the [`the-bar` skill](.agents/skills/the-bar/SKILL.md): a fresh agent that didn't write it checks every item against these steps, and you fix what it finds.
6. Never write a page's own layout: start from [Ouro UI's start](https://ui.ouroboros.bot/docs/installing/#start-a-new-app), whose page brings its column, margins and type, and give it your brand through tokens. Before you open a pull request, run [Ouro check](https://ui.ouroboros.bot/docs/guardrails/#the-screen-check) on every page you touched, at a phone's sizes first, and fix what it finds instead of waiving it.

**Asked to create a new app, site or service, separate from this repository's own?** Open [what a new app starts with](https://github.com/ourostack/.github/blob/main/agents/new-app-stack.md) before you answer. In your first reply, name the choices it lists and say which of them, if any, it marks as still open, even if you also have to ask what the app does or where it goes; leave out only the parts you know it won't have. A new app doesn't take this repository's stack by default. Running, changing or splitting up what is already here isn't a new app.
<!-- /ouro-ui:bar -->

## Pull requests merge within 30 minutes

Spoonjoy follows ourostack's shared rule, [every PR merges within 30 minutes](https://github.com/ourostack/.github/blob/main/agents/prs-merge-within-30-minutes.md). Finish, review and validate on your branch first, then publish with `gh ouro-pr`, which turns auto-merge on so green means merged. When a PR here shows on the [PR clock](https://github.com/ourostack/.github/issues?q=is%3Aissue+is%3Aopen+label%3Apr-clock), act on it now: merge it if green, fix the cause if red (file an issue before any rerun), rebase it if conflicted, or close it with a reason if it isn't going anywhere.

## Product Intent

Spoonjoy Apple must justify being native. Do not build a thin web clone.

Native value should come from platform capabilities:

- SwiftUI iOS and macOS surfaces that feel at home on each platform.
- App Intents and Siri actions for recipes, shopping lists, cook mode, and cook logging.
- Spotlight indexing for recipes, cookbooks, shopping items, and cook history.
- Camera, Photos, OCR, barcode, and Foundation Models workflows for recipe capture and grocery use.
- Offline-capable recipe, cook mode, and shopping-list flows.
- Widgets, Watch, notifications, and lock-screen-adjacent surfaces where they make cooking or shopping materially better.

## Design Language

The app must feel native and still unmistakably Spoonjoy.

- Preserve the Spoonjoy web product language documented in [`spoonjoy-v2/docs/design-language.md`](https://github.com/spoonjoy/spoonjoy-v2/blob/main/docs/design-language.md).
- Treat the native translation in `docs/native-design-language.md` as the local design brief.
- Use native controls for navigation, lists, toolbars, sheets, search, share, edit mode, steppers, disclosure, and confirmations when they feel premium and platform-correct.
- Do not let default SwiftUI grouped screens erase Spoonjoy's authored cookbook feel.
- Food leads. Cards are only for real objects or overlays. No dashboard-neutral equal grids as the primary experience.

## Platform Baseline

- Target iOS 27 and macOS 27 forward.
- Use one SwiftUI project with shared domain/API/cache/App Intents code and separate iOS/macOS targets unless planning proves a split is necessary.
- Use the reverse-DNS namespace for `spoonjoy.app`; use `app.spoonjoy` for both the iOS and macOS apps, so one App Store record sells them together (universal purchase).
- Signing is live: every green commit of `main` ships to TestFlight through `testflight.yml` and goes on to App Review and the App Store by itself through `app-store.yml`. Nobody sends a build; see `docs/apple-distribution.md#every-green-build-reaches-the-app-store`.

## Work Suite Autopilot

- Human gates are waived by default.
- Plan before coding: with the work-suite skills, `$work-planner` writes the planning doc and turns it into a doing doc, and `$work-doer` carries the doing doc out unit by unit. Without them, write the plan in the task's doc first.
- Do not self-approve. When approval is needed, use unbiased harsh sub-agent reviewers.
- Ask the human only for true human-only blockers: credentials, billing/subscription changes, private account actions, unavailable hardware, secrets, destructive production operations with no safe staged path, or product decisions the user has not already delegated.
- A version is with App Review most of the time. Check for open `app-review` issues at the start of every session: a rejection holds that platform's releases until its issue closes, and it is an agent's to fix, never Ari's; see `docs/apple-distribution.md#app-review`.
- `main` is the only thing that ships. A fix for a rejection goes to `main` by pull request with "Fixes #<the app-review issue>", and the first build that contains it is sent. Each build takes its version number from apple-distribution-kit; raise the project's number only to name a bigger release.
- Completion standard is full moon: defer nothing that is part of the accepted scope. Use multiple atomic PRs until the app is complete and validated.

## Git Workflow

- Work on agent-scoped branches like `slugger/native-apple-bootstrap`.
- Keep commits atomic and push after each commit.
- Required checks on `main` are `Swift tests` (the unit tests, the headless Reins journeys and the native scenario verifier, from one build), `App bundle` and `Contracts` from Native, `Changelog fragment` from `changelog.yml`, `Actions drift` from `actions.yml`, and `private-details / guard` from `private-details.yml`.
- A pull request that changes what someone using the app could notice adds a changelog fragment in `changes/`: a short harrowing tale for What's New and one plain line for TestFlight ([changes/README.md](changes/README.md), voice in [docs/whats-new-voice.md](docs/whats-new-voice.md)). Every sentence must be true of the change. The `Changelog fragment` check (`changelog.yml`) fails an app change without one; label the pull request `no-user-facing-change` when nobody could notice it.
- A pull request runs only the required macOS checks; the optional ones run on `main` after TestFlight (enforced: `scripts/test/optional_checks_wait_test.rb`). To check a branch, start the one you need, such as `gh workflow run journeys.yml --ref <branch> -f only=duo`.

## Validation

Spoonjoy is built for agentic developers end to end, and so is its validation.

- **App behaviour is validated in CI, against the web QA mirror, not on your machine.** The QA mirror is `spoonjoy-v2-qa` (`https://spoonjoy-v2-qa.mendelow-studio.workers.dev`): its own Worker, D1, R2 and Durable Objects, in production mode. Native UI journeys run as XCUITests on GitHub's macOS runners (`.github/workflows/journeys.yml`) with the app pointed at QA. Each run creates two disposable `codex-native-*` accounts through QA's `/signup` (`scripts/journey-qa-accounts.sh`), rotates their passwords when the run ends, and QA's cleanup removes them after 3 hours; journeys never use the web personas. Journeys live in `Apps/Spoonjoy/Journeys/`, follow the house rules enforced by `swift run SpoonjoyJourneyRules Apps/Spoonjoy/Journeys .github/workflows/journeys.yml .github/workflows/self-hosted-server.yml .github/workflows/two-phones.yml scripts/journey-qa-accounts.sh scripts/self-hosted-journey-account.sh`, and failures are read from the `journeys-xcresult-*` artifact (`two-phones-*` for the two-phone walk). One journey runs against a self-hosted Spoonjoy server instead of QA: `.github/workflows/self-hosted-server.yml` builds spoonjoy-v2's `self-host/` server on the runner at `http://localhost:8080`, signs up one account there (`scripts/self-hosted-journey-account.sh`) and runs `SpoonjoySelfHostedJourneys` (`Apps/Spoonjoy/Journeys/SelfHosted/`). When one person's action must reach another person, cover it with two phones: `.github/workflows/two-phones.yml` runs `SpoonjoyTwoPhonesJourneys` (`Apps/Spoonjoy/Journeys/TwoPhones/`) on two simulators at once, one QA account each, once a day on `main`; a failed walk opens an issue labelled `two-phones`. It checks no push, because a GitHub runner's simulators can't get one. Local simulator runs are for writing code, not for proving it works.
- **On a Mac of ours, start a simulator with `sim-boot`, never plain `simctl boot`.** Run simulator tests in CI where you can. If one has to run on a Mac, use `sim-boot <udid> -- <command>`. It's in the desk, at `agent-capacity/_team/scripts/sim-boot`. It starts the simulator without services our tests don't need, keeps it up for your next run, and shuts it down once it's unused. Make one simulator and use it for every run, because a new one's first start costs the most. If a test needs a fresh app, uninstall the app, and run `xcrun simctl keychain <udid> reset` if it saves a sign-in. Without `sim-boot`, shut down what you started, however your script ends.
- **Test outcomes, not source text.** A check passes only when a real user action produces a result that survives relaunching the app or shows up on another screen. Scripts that only confirm a type name or string exists in a source file are not validation; replace them with behaviour tests as journeys land. Flaky is failing: no retry loops around taps. The one retry is the Live journeys job's second attempt after a network or launch failure (`scripts/lib/live_journey_failure.rb` decides the class); an assertion failure never gets one.
- **Every bug becomes a failing journey step first**, then a fix. Read failures from the CI artifacts (`.xcresult` bundles and screenshots).
- **A pull request that changes how the sync queue moves between states** (drain, parking, retry, id swaps) attaches a [`/statechart`](https://github.com/cursor/plugins/tree/main/pstack/skills/statechart) model of the changed flow as a review artifact, starting from [docs/statecharts/sync-drain](docs/statecharts/sync-drain/README.md), and turns each path that breaks a rule into a test.
- **Coverage is not validation.** Coverage reporting stays, but green coverage says nothing about whether a user can use the app.
- Native journeys run in CI: the headless `Reins journeys` (`SpoonjoyReinsTests`, a step of the required `Swift tests` check in `native.yml`) and the live XCUITest layer in `journeys.yml`. New work adds behaviour coverage there rather than more source-text contract scripts.
