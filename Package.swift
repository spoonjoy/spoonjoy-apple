// swift-tools-version: 6.2
import PackageDescription

let package = Package(
    name: "SpoonjoyApple",
    platforms: [
        .iOS(.v26),
        .macOS(.v26)
    ],
    products: [
        .library(name: "SpoonjoyCore", targets: ["SpoonjoyCore"]),
        .executable(name: "SpoonjoyNativeDogfood", targets: ["SpoonjoyNativeDogfood"]),
        .executable(name: "SpoonjoyScenarioVerifier", targets: ["SpoonjoyScenarioVerifier"]),
        .executable(name: "SpoonjoyJourneyRules", targets: ["SpoonjoyJourneyRules"]),
        // Ouro Reins: the phone shell driven headless with `ls` and `do`, over the fixture kitchen, with the network blocked.
        .executable(name: "spoonjoy-reins", targets: ["spoonjoy-reins"])
    ],
    // ouro-ui-apple, pinned exactly: Ouro HX (the shared Reduce Motion crossfade, haptic moments and cookbook colour
    // tokens), which the Xcode project pins the same way for the app targets; Ouro Reins (SpoonjoyReins, its journeys
    // and spoonjoy-reins); and, for tests only, the X-ray's claim set and checker (OuroAXTesting, ouro-ax-xray). Bump the
    // pin and config/xray-expected.json together. The pin is a release (`exact:`) or, until the release that carries a
    // change is tagged, the merge commit on ouro-ui-apple's main (`revision:`); both are exact.
    // Ouro Current (ourostack/ouro-ui, scripts/current) moves it to each new release by pull request, and moves a commit once
    // a release has it. No workflow writes the version down: the Ouro Feel checks read it here (scripts/ouro-ui-ref.rb).
    dependencies: [
        // 0.4.0: the cookbook theme's own tokens (every sj-* colour, radius, shadow and text role) and the font helper;
        // Ouro Reins; and Ouro Feel for the UI tests' feel checks, with its recorder loaded into the app by the UI tests
        // (no build of the app links it).
        .package(url: "https://github.com/ourostack/ouro-ui-apple.git", revision: "ce784ad6c0e7774bde546fe6822d24f03998f1e1")
    ],
    targets: [
        .target(
            name: "SpoonjoyCore",
            dependencies: [.product(name: "OuroHX", package: "ouro-ui-apple")],
            resources: [.copy("Fixtures")]
        ),
        .executableTarget(name: "SpoonjoyNativeDogfood", dependencies: ["SpoonjoyCore"]),
        .executableTarget(name: "SpoonjoyScenarioVerifier", dependencies: ["SpoonjoyCore"]),
        .executableTarget(name: "SpoonjoyJourneyRules", dependencies: ["SpoonjoyCore"]),
        // Ouro Reins: Spoonjoy's shell as nodes, the fixture kitchen, and the headless journeys.
        .target(
            name: "SpoonjoyReins",
            dependencies: ["SpoonjoyCore", .product(name: "OuroReins", package: "ouro-ui-apple")],
            resources: [.copy("Fixtures")]
        ),
        .executableTarget(name: "spoonjoy-reins", dependencies: ["SpoonjoyReins", .product(name: "OuroReins", package: "ouro-ui-apple")]),
        .testTarget(
            name: "SpoonjoyReinsTests",
            dependencies: ["SpoonjoyReins", "SpoonjoyCore", .product(name: "OuroReins", package: "ouro-ui-apple")]
        ),
        // Browser sign-in (Continue with Google or GitHub) with a fake sheet. Foundation only, so it also runs on an iOS
        // simulator (browser-sign-in-simulator.yml).
        .testTarget(
            name: "SpoonjoyBrowserSignInTests",
            dependencies: ["SpoonjoyCore"]
        ),
        // Spoonjoy's actions as Ouro UI core generates them from actions/spoonjoy.actions.mts; the apps compile the same
        // file. A target here so its refusal and intent parameters are tested as code, not as text.
        .target(
            name: "SpoonjoyActions",
            path: "actions/generated",
            exclude: ["OuroActionsReins.swift", "actions.json", "commands.json", "mcp.json", "web.ts", "webmcp.json"],
            sources: ["OuroActions.swift"]
        ),
        .testTarget(name: "SpoonjoyActionsTests", dependencies: ["SpoonjoyActions"]),
        // How the check before a Mac upload judges the app it opened. A target here so its tests can use a pretend app;
        // scripts/open-mac-app.sh compiles the same file.
        .target(name: "SpoonjoyMacOpenCheck", path: "scripts/open-mac-app", exclude: ["main.swift"]),
        .testTarget(name: "SpoonjoyMacOpenCheckTests", dependencies: ["SpoonjoyMacOpenCheck"]),
        // The browser sign-in sheet the apps compile. A target here so its tests drive it with a pretend sheet.
        .target(name: "SpoonjoyAppAuth", dependencies: ["SpoonjoyCore"], path: "Apps/Spoonjoy/Shared/Auth"),
        .testTarget(name: "SpoonjoyAppAuthTests", dependencies: ["SpoonjoyAppAuth", "SpoonjoyCore"]),
        .testTarget(
            name: "SpoonjoyCoreTests",
            dependencies: [
                "SpoonjoyCore",
                .product(name: "OuroHX", package: "ouro-ui-apple"),
                .product(name: "OuroAXTesting", package: "ouro-ui-apple")
            ]
        )
    ]
)

// The iOS simulator job (browser-sign-in-simulator.yml) builds the package's tests for iOS, where
// only SpoonjoyBrowserSignInTests compiles (the other test targets use AppKit and Process), so it sets
// SPOONJOY_IOS_SIMULATOR_TESTS=1 to leave them out, and the two targets whose folders that job doesn't copy.
if Context.environment["SPOONJOY_IOS_SIMULATOR_TESTS"] == "1" {
    package.targets.removeAll { ($0.type == .test && $0.name != "SpoonjoyBrowserSignInTests") || ["SpoonjoyMacOpenCheck", "SpoonjoyAppAuth"].contains($0.name) }
}
