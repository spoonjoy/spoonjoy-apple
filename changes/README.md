# Changelog fragments

Every pull request that changes something a person using Spoonjoy could notice adds one fragment here: a short tale for the App Store's What's New and one plain line for TestFlight. Parallel pull requests never touch the same lines, and nobody writes release notes at release time.

The required `Changelog fragment` check fails a pull request that changes the app (`Apps/Spoonjoy/iOS`, `macOS`, `Shared`, `LiveActivity`, `Sources/SpoonjoyCore`, `Package.swift`, `Package.resolved`) without adding or editing a fragment. If nobody using the app could notice the change (a refactor, a test, a fix to an unreleased screen that a fragment already covers), label the pull request `no-user-facing-change` instead.

## Write one

Name the file after the change, such as `amber-after-dark.md`: lowercase letters, digits and hyphens. Then:

```markdown
---
testflight: At night, the main button on a screen (Cook, Start cooking, Next step, Add item) fills amber.
platforms: [ios, mac]
order: 30
---
After dark, the one button that matters, Cook or Next step, used to fade into a pale bone colour you had to hunt for. It now glows amber, like a pilot light, so you can find it with flour on your glasses.
```

- `testflight` (required): one plain line, at most 160 characters, saying what changed and where to look. Testers read it in TestFlight's What to Test. Front matter is read literally, one `key: value` per line, so a `#270` or a colon in it is just text.
- `platforms` (optional, default both): `ios` (iPhone and iPad), `mac`, or both. A tale for both must be true on both: the check refuses Lock Screen, Dynamic Island, Duo, hinge, tap, swipe, iPhone and iPad in a tale the Mac shows. A tale is told against the version people on that platform have now, so a change Mac users already have is `platforms: [ios]`.
- `order` (optional, default 50): where the tale sits in What's New, lowest first. Ties go by file name. Give the change people will care about most a low number.
- The body is the tale, in the voice of [docs/whats-new-voice.md](../docs/whats-new-voice.md). Plain text only: the App Store shows Markdown as stray symbols, so no headings, bold, links, backticks or `-` lists. Start a bullet with `•`.

A bigger release can also have one `kind: prologue` and one `kind: epilogue` per platform. They open and close What's New and have no `testflight` line.

Edit a fragment that is still waiting here when a later pull request changes the same feature. If it had already shipped, the edit tells it again in the next What's New; if git says the file was deleted meanwhile, keep your edited copy. `released/` holds what shipped up to 1.3.1; leave it alone.

`ruby scripts/changelog.rb validate` checks every waiting fragment. `ruby scripts/changelog.rb whats-new --platform IOS` (or `MAC_OS`) prints every waiting tale in the order the App Store would tell them.

## At release

Nothing here is written at release time, no model runs, and nobody moves a file.

- **TestFlight:** every green iPhone build of `main` gets What to Test at publish time (`scripts/verify-testflight-release-candidate.rb`): the lines for that platform added or changed since its last recorded build, then every other line the version live on that platform doesn't have. `ruby scripts/changelog.rb testflight-notes --since <commit>` prints one.
- **App Store:** the App Store workflow sends each platform's newest fit build with a What's New made of the tales added or changed since the build that is live on that platform: the prologue, the tales by `order` then name, then the epilogue, cut at the App Store's 4000 characters. A build with no tale says "Small fixes and polish." A `whatsNew` written in `listing.json` since the live build wins for that platform. See [docs/apple-distribution.md](../docs/apple-distribution.md#every-green-build-reaches-the-app-store).
- **Retiring:** once a tale is live on every platform it is for, word for word, the App Store workflow opens a pull request that deletes it (`ruby scripts/changelog.rb retire`); git keeps the words. A tale for both platforms waits here until both have it. What's New never depends on this: it only keeps this folder to what is still waiting.

The project's version number only names a bigger release; apple-distribution-kit numbers each build. Raising it asks nothing of this folder.
