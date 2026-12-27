import Foundation
import Testing

@Suite("Native mobile design contract")
struct NativeMobileDesignContractTests {
    @Test("system tab and navigation bars own Liquid Glass and the tab bar sets its own content inset")
    func systemTabChromeOwnsLiquidGlassAndCompactContentOwnsViewportInset() throws {
        let appPath = "Apps/Spoonjoy/iOS/SpoonjoyiOSApp.swift"
        let navigationPath = "Apps/Spoonjoy/Shared/AppShell/PlatformNavigationView.swift"
        let themePath = "Apps/Spoonjoy/Shared/Design/KitchenTableTheme.swift"
        let app = uncommentedSwift(try readRepoFile(appPath))
        let navigation = uncommentedSwift(try readRepoFile(navigationPath))
        let theme = uncommentedSwift(try readRepoFile(themePath))

        expectContent(
            app,
            in: appPath,
            forbids: [
                "configureChromeAppearance",
                "UITabBarAppearance",
                "UITabBar.appearance()",
                "SpoonjoyUIColor"
            ]
        )
        expectContent(
            navigation,
            in: navigationPath,
            contains: [
                ".tabBarMinimizeBehavior(.onScrollDown)",
                ".tabViewSearchActivation(focusesOnSelection ? .searchTabSelection : .automatic)"
            ],
            forbids: [
                ".toolbarBackground(.regularMaterial, for: .tabBar)",
                ".toolbarBackground(.visible, for: .tabBar)",
                ".toolbarBackground(KitchenTableTheme.page, for: .navigationBar)",
                ".safeAreaPadding(.bottom, KitchenTableTheme.compactTabBarContentInset)"
            ]
        )
        expectContent(
            theme,
            in: themePath,
            forbids: [
                "compactTabBarContentInset"
            ]
        )
    }

    @Test("wide regular-width screens open recipes and cook mode as a cookbook spread, with one seam for the fold")
    func wideRegularScreensOpenCookbookSpreads() throws {
        let navigationPath = "Apps/Spoonjoy/Shared/AppShell/PlatformNavigationView.swift"
        let recipePath = "Apps/Spoonjoy/Shared/Views/RecipeDetailView.swift"
        let cookPath = "Apps/Spoonjoy/Shared/Views/CookModeView.swift"
        let spreadPath = "Apps/Spoonjoy/Shared/Design/KitchenTableSpread.swift"
        let shoppingPanePath = "Apps/Spoonjoy/Shared/Views/ShoppingRecipeSourcesPane.swift"
        let themePath = "Apps/Spoonjoy/Shared/Design/KitchenTableTheme.swift"
        let docPath = "docs/native-design-language.md"
        let navigation = uncommentedSwift(try readRepoFile(navigationPath))
        let recipe = uncommentedSwift(try readRepoFile(recipePath))
        let cook = uncommentedSwift(try readRepoFile(cookPath))
        let spreadSource = try readRepoFile(spreadPath)
        let shoppingPane = uncommentedSwift(try readRepoFile(shoppingPanePath))
        let theme = uncommentedSwift(try readRepoFile(themePath))
        let doc = try readRepoFile(docPath)
        let hingeAPIs = ["onHingeChange", "ArrangementView", ".division"]

        expectContent(
            recipe,
            in: recipePath,
            contains: [
                "if usesCompactRecipeDock {\n            singlePageLayout",
                "SpreadLayoutReader(isRegularWidth: true, allowsTallSpread: Self.allowsTallSpread)",
                "recipeSpread(layout)",
                "RecipeSpreadIngredientIndex(stepSections: viewModel.stepSections)",
                "spreadSelection.toggle(stepID: stepID)",
                ".spreadPagePadding(.leading)",
                ".spreadPagePadding(.trailing)",
                "cookLogView(showsHeader: true)"
            ],
            forbids: hingeAPIs
        )
        expectContent(
            cook,
            in: cookPath,
            contains: [
                "if usesEmbeddedSpoonDock {",
                "cookModeSpread(layout)",
                "cookSpreadLeadingControls",
                "cookSpreadTrailingControls",
                "stepTimers: stepTimers,",
                "try await scheduleSystemTimer(timer, step: currentStep)"
            ],
            forbids: hingeAPIs
        )
        expectContent(
            spreadSource,
            in: spreadPath,
            contains: [
                "SpreadLayoutReader",
                "BookSpreadLayout.resolve(",
                "division: division",
                "SPOONJOY_IOS_27_1_SDK",
                "#available(iOS 27.1, *)",
                "proxy.reservedRegions(kind: .division, options: .includeInactive, layoutDirectionBehavior: .fixed)",
                ".onHingeChange { _, new in",
                "FoldRegionChoice.division(from: regions",
                "FoldRegionChoice.band(from: regions",
                "BookSpreadLayout.pageInsets(for: side)",
                "BookSpreadLayout.gutterShadowWidth",
                "KitchenTableTheme.foldShadow"
            ],
            forbids: ["UIHingeInteraction", "ArrangementView", "shadow(", "Image(\"paper"]
        )
        expectContent(
            navigation,
            in: navigationPath,
            contains: [
                "NavigationSplitView(columnVisibility: $splitColumnVisibility)",
                "BookSpreadLayout.hidesLibrarySidebar(route: navigation.route, windowLayout: windowLayout)",
                "splitColumnVisibility = hides ? .detailOnly : .automatic",
                "LibrarySidebar.cookbookEntries(cookbooks: contentState.cookbooks, currentChefID: contentState.currentChefID)",
                "DisclosureGroup(isExpanded: $isSidebarCookbookContentsExpanded)",
                "ShoppingWithRecipeSources(",
                "ShoppingRecipeSources.sources("
            ],
            forbids: hingeAPIs + [".sidebarAdaptable"]
        )
        expectContent(
            shoppingPane,
            in: shoppingPanePath,
            contains: [
                "if isCompact {\n            list()",
                "\"For these recipes\"",
                "openRecipe(source.id)"
            ]
        )
        expectContent(
            theme,
            in: themePath,
            contains: [
                "static let instructionBody = KitchenTypeRole.instructionBody.font",
                "static let cookInstruction = KitchenTypeRole.cookInstruction.font",
                "static let selectionWash = brass.opacity(0.09)"
            ],
            forbids: [".font(.system(size:"]
        )
        expectContent(
            doc,
            in: docPath,
            contains: [
                "## iPhone Duo Inner Screen",
                "**A recipe is a two-page spread.**",
                "**Cook mode uses the spread too.**",
                "**The library sidebar is a table of contents.**",
                "**Fold seam (iOS 27.1).**",
                "Reserved Region `.division`",
                "https://developer.apple.com/videos/play/tech-talks/111464/",
                "https://developer.apple.com/videos/play/tech-talks/111466/"
            ]
        )
    }

    @Test("desktop navigation gives labels room and cook mode removes the library shell")
    func desktopNavigationGivesLabelsRoomAndCookModeRemovesLibraryShell() throws {
        let navigationPath = "Apps/Spoonjoy/Shared/AppShell/PlatformNavigationView.swift"
        let navigation = uncommentedSwift(try readRepoFile(navigationPath))

        expectContent(
            navigation,
            in: navigationPath,
            contains: [
                "sidebar.navigationSplitViewColumnWidth(min: 280, ideal: 320, max: 380)",
                "navigation.route.isCookModeActive",
                "focusedCookModeShell",
                "showsToolbar: false",
                "showsSearchChrome: false"
            ],
            forbids: [
                ".navigationSplitViewColumnWidth(min: 240, ideal: 280)"
            ]
        )
    }

    @Test("compact root routes have one title owner and recipe actions are unambiguous")
    func compactRootRoutesHaveOneTitleOwnerAndRecipeActionsAreUnambiguous() throws {
        let themePath = "Apps/Spoonjoy/Shared/Design/KitchenTableTheme.swift"
        let navigationPath = "Apps/Spoonjoy/Shared/AppShell/PlatformNavigationView.swift"
        let recipesPath = "Apps/Spoonjoy/Shared/Views/RecipesView.swift"
        let cookbooksPath = "Apps/Spoonjoy/Shared/Views/CookbooksView.swift"
        let shoppingPath = "Apps/Spoonjoy/Shared/Views/ShoppingListView.swift"
        let recipeDetailPath = "Apps/Spoonjoy/Shared/Views/RecipeDetailView.swift"
        let theme = uncommentedSwift(try readRepoFile(themePath))
        let navigation = uncommentedSwift(try readRepoFile(navigationPath))
        let recipes = uncommentedSwift(try readRepoFile(recipesPath))
        let cookbooks = uncommentedSwift(try readRepoFile(cookbooksPath))
        let shopping = uncommentedSwift(try readRepoFile(shoppingPath))
        let recipeDetail = uncommentedSwift(try readRepoFile(recipeDetailPath))

        expectContent(theme, in: themePath, contains: ["hidesTitleInCompactNavigation"])
        expectContent(navigation, in: navigationPath, contains: [".environment(\\.spoonjoyCompactNavigation, true)"])
        expectContent(
            recipes,
            in: recipesPath,
            contains: [
                "hidesTitleInCompactNavigation: true",
                "state.resolvedEmptyState(overridingDefaultWith: emptyStateOverride)",
                "RecipeCatalogEmptyState.noSavedRecipes"
            ],
            forbids: [
                "emptyStateOverride ?? state.emptyState"
            ]
        )
        expectContent(cookbooks, in: cookbooksPath, contains: ["hidesTitleInCompactNavigation: true"])
        expectContent(shopping, in: shoppingPath, contains: ["hidesTitleInCompactNavigation: true"])
        expectContent(
            recipeDetail,
            in: recipeDetailPath,
            contains: [
                "Label(\"More\", systemImage: \"ellipsis\")",
                "ownerToolsMenuItems",
                "ToolbarItemGroup(placement: .primaryAction)"
            ]
        )
    }

    @Test("iPhone and iPad screen titles such as Cookbooks and Shopping List are large titles in the display role")
    func navigationBarLargeTitlesUseTheDisplayRole() throws {
        let appPath = "Apps/Spoonjoy/iOS/SpoonjoyiOSApp.swift"
        let fontsPath = "Apps/Spoonjoy/Shared/Design/SpoonjoyFonts.swift"
        let navigationPath = "Apps/Spoonjoy/Shared/AppShell/PlatformNavigationView.swift"
        let app = uncommentedSwift(try readRepoFile(appPath))
        let fonts = uncommentedSwift(try readRepoFile(fontsPath))
        let navigation = uncommentedSwift(try readRepoFile(navigationPath))

        expectContent(app, in: appPath, contains: ["SpoonjoyFonts.styleNavigationBarLargeTitles()"])
        expectContent(
            fonts,
            in: fontsPath,
            contains: [
                "UINavigationBar.appearance().largeTitleTextAttributes",
                "KitchenTypeRole.largeTitle.token",
                "UIFontMetrics(forTextStyle: .largeTitle).scaledFont(for:"
            ],
            forbids: [
                "UINavigationBar.appearance().titleTextAttributes",
                "UINavigationBarAppearance"
            ]
        )
        expectContent(
            navigation,
            in: navigationPath,
            contains: [
                ".navigationBarTitleDisplayMode(tab == .kitchen || dynamicTypeSize.isAccessibilitySize ? .inline : .large)",
                ".toolbar(removing: tab != .kitchen && dynamicTypeSize.isAccessibilitySize ? .title : nil)",
                "&& !dynamicTypeSize.isAccessibilitySize",
                ".navigationBarTitleDisplayMode(barShowsLargeTitle(for: route) ? .large : .inline)"
            ],
            forbids: [
                "tab == .shopping || tab == .kitchen ? .inline : .large"
            ]
        )
    }

    @Test("screenshot proof waits for terminal media and the route matrix covers iPad")
    func screenshotProofWaitsForTerminalMediaAndRouteMatrixCoversIPad() throws {
        let imagePath = "Apps/Spoonjoy/Shared/Components/RecipeCoverImage.swift"
        let proofPath = "Apps/Spoonjoy/Shared/Components/ScreenshotAccessibilityProofWriter.swift"
        let capturePath = "scripts/capture-native-screenshots.sh"
        let matrixPath = "scripts/capture-native-screenshot-matrix.sh"
        let image = uncommentedSwift(try readRepoFile(imagePath))
        let proof = uncommentedSwift(try readRepoFile(proofPath))
        let capture = try readRepoFile(capturePath)
        let matrix = try readRepoFile(matrixPath)

        expectContent(
            image,
            in: imagePath,
            contains: ["ScreenshotVisualReadiness"],
            forbids: ["ProgressView()"]
        )
        expectContent(
            proof,
            in: proofPath,
            contains: [
                "await ScreenshotVisualReadiness.waitForSettled()",
                "\"visualReadiness\"",
                "pendingMediaCount"
            ]
        )
        expectContent(
            capture,
            in: capturePath,
            contains: [
                "ios-tablet.png",
                "accessibility-proof-ipad.json",
                "expected_platform == \"ipad\"",
                "pendingMediaCount",
                "SPOONJOY_SCREENSHOT_IOS_BOOT_TIMEOUT_SECONDS",
                "SPOONJOY_SCREENSHOT_IPHONE_SIMULATOR_UDID",
                "SPOONJOY_SCREENSHOT_IPAD_SIMULATOR_UDID",
                "simulator boot readiness timeout",
                "--last 2m",
                "latest_front_display_event",
                "Spoonjoy stopped being the front display before screenshot capture",
                "Spoonjoy stopped being the front display during screenshot capture",
                "Front display did change",
                "distinct_color_buckets",
                "edge_ratio"
            ],
            forbids: [
                "registered as running before foreground pixel validation",
                "continuing to foreground/proof checks",
                "date -u '+%Y-%m-%d %H:%M:%S'",
                "--start \"$launched_at\"",
                "simctl shutdown all"
            ]
        )
        expectContent(
            matrix,
            in: matrixPath,
            contains: [
                "iosTabletScreenshot",
                "accessibility-proof-ipad.json",
                "SPOONJOY_SCREENSHOT_RESET_SIMULATOR_BETWEEN_ROUTES:-0"
            ],
            forbids: [
                "SPOONJOY_SCREENSHOT_RESET_SIMULATOR_BETWEEN_ROUTES:-1",
                "simctl shutdown all"
            ]
        )
    }

    @Test("shopping uses web-parity market controls and keeps its composer reachable")
    func shoppingUsesMarketControlsAndKeepsComposerReachable() throws {
        let receiptPath = "Apps/Spoonjoy/Shared/Components/ReceiptListView.swift"
        let shoppingPath = "Apps/Spoonjoy/Shared/Views/ShoppingListView.swift"
        let receipt = uncommentedSwift(try readRepoFile(receiptPath))
        let shopping = uncommentedSwift(try readRepoFile(shoppingPath))

        expectContent(
            receipt,
            in: receiptPath,
            contains: [
                "ShoppingPresentationSection",
                "already in basket",
                ".contextMenu",
                "ReceiptDeleteSwipeModifier {"
            ],
            forbids: [
                "Duplicates to review",
                "duplicateItemIDs",
                "Review duplicate",
                "return matchCount > 1 ? \"\\(matchCount) on receipt\" : nil",
                "isEnabled: !isDuplicateReview"
            ]
        )
        expectContent(
            shopping,
            in: shoppingPath,
            contains: [
                "shoppingModeStrip",
                "shoppingCategoryFilters",
                "shoppingReceiptComposer",
                "viewModel.presentation(mode: viewMode, activeCategory: activeCategory)",
                // Web's shopping list draws its empty states as Ouro's Empty, start-aligned and outlined.
                "OuroEmptyState(\n            state.title,\n            description: state.message,\n            alignment: .leading,\n            variant: .outline"
            ],
            forbids: [
                "if viewModel.shoppingReceiptState == nil {\n                shoppingReceiptComposer"
            ]
        )
    }

    @Test("compact iOS shell uses native tab and navigation bars")
    func compactIOSShellUsesNativeTabAndNavigationBars() throws {
        let navigationPath = "Apps/Spoonjoy/Shared/AppShell/PlatformNavigationView.swift"
        let toolbarPath = "Apps/Spoonjoy/Shared/AppShell/SpoonjoyToolbar.swift"
        let navigation = uncommentedSwift(try readRepoFile(navigationPath))
        let toolbar = uncommentedSwift(try readRepoFile(toolbarPath))

        expectContent(
            navigation,
            in: navigationPath,
            contains: [
                "@Environment(\\.horizontalSizeClass)",
                "private var usesCompactMobileShell: Bool",
                "compactMobileShell",
                "TabView(selection: compactTabSelection)",
                "Tab(\"Kitchen\", systemImage: \"house\", value: CompactTab.kitchen)",
                "Tab(\"Recipes\", systemImage: \"book\", value: CompactTab.recipes)",
                "Tab(\"Cookbooks\", systemImage: \"books.vertical\", value: CompactTab.cookbooks)",
                "Tab(\"Shopping\", systemImage: \"cart\", value: CompactTab.shopping)",
                "Tab(\"Search\", systemImage: \"magnifyingglass\", value: CompactTab.search, role: .search)",
                "NavigationStack(path: compactPath(for: tab))",
                "Button(\"Chefs\", systemImage: \"person.2\")",
                "Button(\"Settings\", systemImage: \"person.crop.circle\")",
                "compactKitchenToolbar",
                "ToolbarItem(placement: .topBarTrailing)",
                "compactOfflineStatusBar",
                "desktopClassShell",
                "NavigationSplitView",
                ".background(KitchenTableTheme.page.ignoresSafeArea())",
                ".navigationBarTitleDisplayMode(routeLeadsWithPhoto(navigation.route) || routeIsCookMode(navigation.route) || dynamicTypeSize.isAccessibilitySize ? .inline : .large)",
                ".navigationBarTitleDisplayMode(.inline)"
            ],
            forbids: [
                ".tabItem",
                "Image(systemName: \"ellipsis\")",
                "shell.more",
                "compactBackAction",
                ".toolbarBackground(KitchenTableTheme.page, for: .navigationBar)",
                "compactBottomChrome",
                ".safeAreaInset(edge: .bottom, spacing: 0)",
                "compactTabContent(for: .search)",
                "SpoonDock(context: spoonDockContext)",
                "shouldShowShellSpoonDock",
                "spoonDockContext"
            ]
        )

        expectContent(
            toolbar,
            in: toolbarPath,
            contains: [
                "SpoonjoyToolbar",
                "ShareActions"
            ],
            forbids: [
                "Button(\"Kitchen\")",
                "Button(\"Capture Draft\")",
                "Button(\"Settings\")"
            ]
        )
    }

    @Test("compact route pages reserve enough space for the floating native tab bar")
    func compactRoutePagesReserveEnoughSpaceForFloatingNativeTabBar() throws {
        let themePath = "Apps/Spoonjoy/Shared/Design/KitchenTableTheme.swift"
        let theme = uncommentedSwift(try readRepoFile(themePath))

        expectContent(
            theme,
            in: themePath,
            contains: [
                "static let compactDockReserve: CGFloat = 148",
                ".padding(.bottom, bottomReserve)"
            ]
        )
    }

    /// A page header's trailing control (New Cookbook, Edit) keeps its own width beside the title. A full-width
    /// button must not split the row with the subtitle and wrap its label onto two lines; when the row is too
    /// narrow, the header stacks it under the title instead, where it may span the column.
    @Test("Page headers never wrap a trailing control beside the title")
    func pageHeadersNeverWrapATrailingControlBesideTheTitle() throws {
        let themePath = "Apps/Spoonjoy/Shared/Design/KitchenTableTheme.swift"
        let theme = uncommentedSwift(try readRepoFile(themePath))

        expectContent(
            theme,
            in: themePath,
            contains: [
                "struct KitchenTableHeader<Trailing: View>: View",
                "Spacer(minLength: 12)\n                trailing()\n                    .fixedSize()"
            ]
        )
    }

    /// The rule runs under the header, so it never squeezes the title; when the title and its meta don't fit on one
    /// line, the meta drops under the title and the title wraps instead of ending in an ellipsis.
    @Test("Spoonjoy section headers keep titles legible before drawing dividers")
    func spoonjoySectionHeadersKeepTitlesLegibleBeforeDrawingDividers() throws {
        let headerPath = "Apps/Spoonjoy/Shared/Components/KitchenSectionHeader.swift"
        let header = uncommentedSwift(try readRepoFile(headerPath))

        expectContent(
            header,
            in: headerPath,
            contains: [
                "Text(title)",
                ".font(KitchenTableTheme.sectionTitle)",
                "ViewThatFits(in: .horizontal)",
                ".lineLimit(1)",
                ".fixedSize(horizontal: false, vertical: true)",
                "Rectangle()",
                ".frame(maxWidth: .infinity, maxHeight: 1)"
            ],
            forbids: [
                ".layoutPriority(-1)"
            ]
        )
    }

    @Test("SpoonDock is limited to cook mode handrail controls")
    func spoonDockIsLimitedToCookModeHandrailControls() throws {
        let dockPath = "Apps/Spoonjoy/Shared/AppShell/SpoonDock.swift"
        let dock = uncommentedSwift(try readRepoFile(dockPath))

        expectContent(
            dock,
            in: dockPath,
            contains: [
                "struct SpoonDock: View",
                "struct SpoonDockContext",
                "struct SpoonDockAction",
                "enum SpoonDockActionRole",
                "leftZone",
                "centerZone",
                "rightTools",
                ".accessibilityLabel",
                "static func cookMode(",
                "cookModeIconHandrail",
                "primaryIcon",
                "Back step",
                "Mark step",
                "Next step"
            ],
            forbids: [
                "static func kitchen(",
                "static func recipes(",
                "static func shoppingList(",
                "static func search(",
                "static func generic(",
                "title: \"Previous\"",
                "title: \"Done\""
            ]
        )
    }

    @Test("SpoonDock's stacked accessibility rows stay apart from each other's glass (#276)")
    func spoonDockAccessibilityRowsDoNotMergeGlass() throws {
        let dockPath = "Apps/Spoonjoy/Shared/AppShell/SpoonDock.swift"
        let dock = uncommentedSwift(try readRepoFile(dockPath))

        expectContent(
            dock,
            in: dockPath,
            contains: [
                "static let accessibilityRowSpacing: CGFloat = glassMergeSpacing * 2",
                "VStack(alignment: .leading, spacing: SpoonDockMetrics.accessibilityRowSpacing)"
            ],
            forbids: [
                "VStack(alignment: .leading, spacing: SpoonDockMetrics.itemSpacing)"
            ]
        )
    }

    @Test("SpoonDock is registered in both app targets")
    func spoonDockIsRegisteredInBothAppTargets() throws {
        let projectPath = "Spoonjoy.xcodeproj/project.pbxproj"
        let project = try readRepoFile(projectPath)

        expectContent(
            project,
            in: projectPath,
            contains: [
                "SpoonDock.swift",
                "SpoonDock.swift in Sources"
            ]
        )

        let sourceMembershipCount = project
            .components(separatedBy: .newlines)
            .filter { $0.contains("/* SpoonDock.swift in Sources */,") }
            .count
        #expect(sourceMembershipCount == 2, Comment(rawValue: "\(projectPath) should register SpoonDock.swift in iOS and macOS sources; found \(sourceMembershipCount)."))
    }

    @Test("cook mode uses system AlarmKit timers instead of an in-app countdown")
    func cookModeUsesSystemAlarmKitTimersInsteadOfAnInAppCountdown() throws {
        let cookModePath = "Apps/Spoonjoy/Shared/Views/CookModeView.swift"
        let viewModelPath = "Sources/SpoonjoyCore/AppState/ScreenViewModels.swift"
        let editorPath = "Apps/Spoonjoy/Shared/Views/RecipeEditorView.swift"
        let infoPath = "Apps/Spoonjoy/Shared/Info.plist"
        let cookMode = uncommentedSwift(try readRepoFile(cookModePath))
        let viewModel = uncommentedSwift(try readRepoFile(viewModelPath))
        let editor = uncommentedSwift(try readRepoFile(editorPath))
        let info = try readRepoFile(infoPath)

        expectContent(
            cookMode,
            in: cookModePath,
            contains: [
                "canImport(AlarmKit)",
                "import AlarmKit",
                "AlarmManager.shared.authorizationState",
                "AlarmManager.shared.requestAuthorization()",
                "AlarmManager.AlarmConfiguration",
                ".timer(duration:",
                "AlarmAttributes(",
                "SpoonjoyCookTimerMetadata",
                "CookModeSystemTimer",
                "timer.startButtonTitle",
                "if let timer = viewModel.systemTimer",
                "#else\n        unavailableCue\n#endif"
            ],
            forbids: [
                "Timer.publish(every:",
                "remainingSeconds",
                "isRunning",
                "Pause timer",
                "Reset timer",
                "Restart timer",
                "#else\n        EmptyView()\n#endif",
                "#if os(iOS)\n            if let timer = viewModel.systemTimer"
            ]
        )

        expectContent(
            viewModel,
            in: viewModelPath,
            contains: [
                "CookModeSystemTimerViewModel",
                "public var systemTimer: CookModeSystemTimerViewModel?",
                "durationMinutes",
                "Set \\(durationLabel) timer"
            ],
            forbids: [
                "CookModeTimerViewModel",
                "formattedRemainingTime",
                "remainingSeconds",
                "isRunning",
                "Pause timer",
                "Reset timer",
                "Restart timer"
            ]
        )

        expectContent(
            editor,
            in: editorPath,
            contains: [
                "Duration \\(step.duration ?? 0) min\"",
                "Duration: no set time",
                "in: 0...720, step: 1"
            ],
            forbids: [
                "Duration \\(step.duration ?? 0) seconds",
                "0...7200, step: 30"
            ]
        )

        expectContent(
            info,
            in: infoPath,
            contains: [
                "NSAlarmKitUsageDescription",
                "Spoonjoy can set system cooking timers for timed recipe steps."
            ]
        )
    }

    @Test("native recipe duration fixtures use API minutes rather than legacy seconds")
    func nativeRecipeDurationFixturesUseAPIMinutesRatherThanLegacySeconds() throws {
        let nativeBriefPath = "docs/native-design-language.md"
        let nativeBrief = try readRepoFile(nativeBriefPath)

        expectContent(
            nativeBrief,
            in: nativeBriefPath,
            contains: [
                "Treat recipe step `duration` as Spoonjoy API minutes everywhere"
            ]
        )

        let staleSecondsTokens = [
            "duration: 120",
            "duration: 180",
            "duration: 240",
            "duration: 300",
            "duration: 600",
            "duration: 7200",
            "\"duration\": 120",
            "\"duration\": 180",
            "\"duration\": 240",
            "\"duration\": 300",
            "\"duration\": 600",
            "\"duration\": 7200"
        ]

        for path in [
            "Tests/SpoonjoyCoreTests/RecipeEditorParityTests.swift",
            "Tests/SpoonjoyCoreTests/NativeLiveStoreTests.swift",
            "Tests/SpoonjoyCoreTests/NativeSyncEngineTests.swift"
        ] {
            expectContent(
                uncommentedSwift(try readRepoFile(path)),
                in: path,
                forbids: staleSecondsTokens
            )
        }
    }

    @Test("kitchen recipe index is a scroll-friendly object layout, not a nested List island")
    func kitchenRecipeIndexIsScrollFriendlyObjectLayout() throws {
        let kitchenPath = "Apps/Spoonjoy/Shared/Views/KitchenView.swift"
        let rowPath = "Apps/Spoonjoy/Shared/Components/RecipeIndexRow.swift"
        let kitchen = uncommentedSwift(try readRepoFile(kitchenPath))
        let row = uncommentedSwift(try readRepoFile(rowPath))

        expectContent(
            kitchen,
            in: kitchenPath,
            contains: [
                "LazyVStack",
                "ForEach(recipes, id: \\.id)",
                "RecipeIndexRowSeparator()",
                "RecipeIndexRow(recipe: recipe, namespace: namespace)"
            ],
            forbids: [
                "List(recipes",
                "struct KitchenRecipeIndexRow: View",
                ".frame(minHeight: 160)",
                "Text(\"Open\")"
            ]
        )
        expectContent(
            row,
            in: rowPath,
            contains: [
                "struct RecipeIndexRow: View",
                ".matchedTransitionSource(id: content.id, in: namespace)",
                ".accessibilityLabel(content.accessibilityLabel)",
                ".contextMenu",
                "if let shareURL = content.shareURL",
                "ShareLink(item: shareURL)",
                "Label(\"Add to list\"",
                "RecipeInitialTile(title: title)"
            ],
            forbids: [
                "Text(\"Open\")",
                ".font(.system(size:"
            ]
        )
    }

    @Test("TestFlight feedback polish removes clutter and placeholder overlap")
    func testFlightFeedbackPolishRemovesClutterAndPlaceholderOverlap() throws {
        let kitchenPath = "Apps/Spoonjoy/Shared/Views/KitchenView.swift"
        let recipesPath = "Apps/Spoonjoy/Shared/Views/RecipesView.swift"
        let detailPath = "Apps/Spoonjoy/Shared/Views/RecipeDetailView.swift"
        let spoonLogPath = "Apps/Spoonjoy/Shared/Views/SpoonCookLogView.swift"
        let capturePath = "Apps/Spoonjoy/Shared/Views/CaptureDraftView.swift"
        let coverPath = "Apps/Spoonjoy/Shared/Components/RecipeCoverImage.swift"
        let searchPath = "Apps/Spoonjoy/Shared/Views/SearchView.swift"
        let navigationPath = "Apps/Spoonjoy/Shared/AppShell/PlatformNavigationView.swift"
        let kitchen = uncommentedSwift(try readRepoFile(kitchenPath))
        let recipes = uncommentedSwift(try readRepoFile(recipesPath))
        let detail = uncommentedSwift(try readRepoFile(detailPath))
        let spoonLog = uncommentedSwift(try readRepoFile(spoonLogPath))
        let capture = uncommentedSwift(try readRepoFile(capturePath))
        let cover = uncommentedSwift(try readRepoFile(coverPath))
        let search = uncommentedSwift(try readRepoFile(searchPath))
        let navigation = uncommentedSwift(try readRepoFile(navigationPath))

        expectContent(
            kitchen,
            in: kitchenPath,
            contains: [
                "RecipeLead",
                "RecipeInitialTile(title: recipe.title)",
                "showsFallbackLabel: false",
                "Text(recipe.title)"
            ],
            forbids: [
                "let hasCoverImage = recipe.displayCoverImageURL != nil",
                ".frame(maxWidth: .infinity, minHeight: 210"
            ]
        )
        expectContent(
            recipes,
            in: recipesPath,
            contains: [
                "subtitle: nil",
                "showsFallbackLabel: false",
                "recipeIndex(rows: state.rows)",
                "RecipeIndexRow(row: row",
                "RecipeCoverPrefetcher.prefetch"
            ],
            forbids: [
                "Text(\"Open\")",
                "RecipeCatalogLead(row:",
                "row.servingsLabel,\n            row.coverProvenanceLabel"
            ]
        )
        expectContent(
            detail,
            in: detailPath,
            contains: [
                "KitchenTableLoadingStateView(",
                "title: loadingTitle ?? \"Loading recipe\"",
                "KitchenTableRouteErrorView(message: errorMessage",
                "errorMessage = failure.message",
                "RecipePageFailure.message(for: error)",
                "ownerToolsMenu"
            ],
            forbids: [
                "errorMessage = \"Recipe unavailable.\"",
                "Text(recipeID)",
                "note: ingredientIsChecked(ingredient.id) ? \"used\" : nil",
                "note: dependencyIsChecked(dependency.id) ? \"used\" : \"step output\"",
                "KitchenTableSection(title: \"Recipe maintenance\")"
            ]
        )
        // The page's failure copy lives in Core, where Ouro Reins' not-found page reads it too.
        let failurePath = "Sources/SpoonjoyCore/Features/RecipeCatalog/RecipePageFailure.swift"
        expectContent(
            try readRepoFile(failurePath),
            in: failurePath,
            contains: ["\"We couldn't load this recipe.\"", "\"We couldn't find this recipe.\""],
            forbids: ["\"Recipe unavailable.\""]
        )
        expectContent(
            spoonLog,
            in: spoonLogPath,
            contains: [
                "cookLogForm",
                "cookLogPhotoSlot",
                "cookLogActionBar",
                "Image(systemName: hasStagedPhoto ? \"photo.fill\" : \"photo.badge.plus\")",
                "if hasStagedPhoto",
                ".buttonStyle(.ouro(.solid, fullWidth: true))"
            ],
            forbids: [
                "Label(hasStagedPhoto ? \"Ready\" : \"Photo\"",
                "Label(hasStagedPhoto ? \"Photo Ready\" : \"Add Photo\"",
                "Label(\"Log\", systemImage: \"fork.knife\")",
                "Label(\"Log Cook\", systemImage: \"fork.knife\")",
                "Toggle(isOn: $useAsRecipeCover) {\n                    Label(\"Use as cover\""
            ]
        )
        expectContent(
            capture,
            in: capturePath,
            contains: [
                "KitchenTableSection(title: \"Import queue\")",
                "title: \"Capture\"",
                "agentImportStatus",
                "header\n            offlineStatus\n            agentImportStatus\n            if let currentDraft {\n                draftPreview(currentDraft)\n            }\n            entryPointLedger",
                "CaptureImportEntryPoint",
                "agentMCP",
                "appIntent",
                "ImportStatusPanel",
                "draftPreview(currentDraft)",
                "Submit import",
                "Retry when online",
                "Resolve import setup",
                "OfflineStatusView"
            ],
            forbids: [
                "eyebrow: \"Agent import\"",
                "MCP agent",
                "MCP agent imports",
                "Use the Spoonjoy MCP agent",
                "eyebrow: \"Ouro Draft\"",
                "eyebrow: \"Spoonjoy Capture\"",
                "title: \"Import Status\"",
                "Label(\"Local Draft\"",
                "manualCaptureInputs",
                "textCapture\n        sourceCapture\n        imageCapture",
                "CaptureDraft.localText(",
                "CaptureDraft.importURL(",
                "\"Send to Spoonjoy\"",
                "shareSheetComingSoon",
                "siriComingSoon",
                "cameraComingSoon",
                "photoLibraryComingSoon",
                "Future entry points are listed"
            ]
        )
        expectContent(
            cover,
            in: coverPath,
            contains: [
                "CachedAsyncImage(url: url, animation: imageAnimation)",
                ".transition(reduceMotion ? .identity : .opacity)",
                "KitchenTableNoPhotoView",
                "missingSubtitle",
                "trimmingCharacters(in: .whitespacesAndNewlines)",
                ".id(url.absoluteString)",
                "Photo not added",
                "compactMark",
                "mode == .loading || mode == .unavailable",
                "case .empty:",
                "Loading photo"
            ],
            forbids: [
                "fallbackFoodAssetName",
                "loadingFallbackAssetName",
                "RecipeFallback",
                "assetName:",
                "fallbackTexture",
                "ForEach(0..<4",
                "fork.knife.circle",
                "Text(title)"
            ]
        )
        expectContent(
            search,
            in: searchPath,
            contains: [
                "CachedAsyncImage(url: imageURL, animation: imageLoadingAnimation)",
                "KitchenTableImagePhaseView",
                ".transition(reduceMotion ? .identity : .opacity)"
            ],
            forbids: [
                "fallbackAssetName",
                "fallbackFoodAssetName",
                "RecipeFallback"
            ]
        )
        expectContent(
            navigation,
            in: navigationPath,
            contains: [
                "Button(\"Import queue\", systemImage: \"tray.and.arrow.down\")",
                "loadingTitle: recipeLoadingTitle(id: id)",
                "private func recipeLoadingTitle(id: String) -> String?"
            ],
            forbids: [
                "Label(\"Capture\", systemImage: \"camera\")"
            ]
        )
    }

    @Test("recipe detail actions wrap with mobile action flow instead of one overflowing HStack")
    func recipeDetailActionsWrapWithMobileActionFlow() throws {
        let detailPath = "Apps/Spoonjoy/Shared/Views/RecipeDetailView.swift"
        let detail = uncommentedSwift(try readRepoFile(detailPath))

        expectContent(
            detail,
            in: detailPath,
            contains: [
                "recipeMastheadActions",
                "recipeUtilityButtons",
                "@Environment(\\.horizontalSizeClass)",
                "usesCompactRecipeDock",
                "Menu",
                ".buttonStyle(.ouro(.solid, fullWidth: true))",
                ".recipeGlassCircle()",
                "Label(\"Cook\", systemImage: \"play.fill\")",
                "Label(\"Save\", systemImage: \"bookmark\")",
                "hasIngredientsInShoppingList ? \"In list\" : \"Add to list\"",
                "recipeServesControl"
            ],
            forbids: [
                "RecipeScaleSelector",
                "recipeHeaderControls",
                "HStack {\n                if hasAction(.startCooking)",
                "Stepper(value: $shoppingScaleFactor",
                ".frame(maxWidth: 220)",
                "ViewThatFits(in: .horizontal)",
                "GridRow",
                "recipeDockClearance"
            ]
        )
    }

    @Test("recipe detail follows web step language instead of invented receipt method copy")
    func recipeDetailFollowsWebStepLanguageInsteadOfInventedReceiptMethodCopy() throws {
        let detailPath = "Apps/Spoonjoy/Shared/Views/RecipeDetailView.swift"
        let detailModelPath = "Sources/SpoonjoyCore/Features/RecipeCatalog/RecipeDetailScreenViewModel.swift"
        let spoonLogPath = "Apps/Spoonjoy/Shared/Views/SpoonCookLogView.swift"
        let screenshotProofPath = "Apps/Spoonjoy/Shared/Components/ScreenshotAccessibilityProofWriter.swift"
        let detail = uncommentedSwift(try readRepoFile(detailPath))
        let detailModel = uncommentedSwift(try readRepoFile(detailModelPath))
        let spoonLog = uncommentedSwift(try readRepoFile(spoonLogPath))
        let screenshotProof = uncommentedSwift(try readRepoFile(screenshotProofPath))

        expectContent(
            detail,
            in: detailPath,
            contains: [
                "recipeServesControl",
                "RecipeServesPopover",
                "Label(\"Clear progress\", systemImage: \"arrow.counterclockwise\")",
                "isCookbookSaveSheetPresented",
                "Label(\"Save\", systemImage: \"bookmark\")",
                "stepsSection",
                "KitchenTableSection(eyebrow: \"Cook mode\", title: \"Steps\", meta: \"Tap ingredients as you go\")",
                "Text(\"Ingredients\")",
                "RecipeStepDurationCue",
                "RecipeStepChecklistRow",
                "RecipePageChecks(cook: pageCook)",
                "CookModeSessionCenter.shared.pageChecksChanged(",
                "RecipePageTimerTray(recipe: viewModel.recipe)",
                "Label(\"Cook\", systemImage: \"play.fill\")",
                "hasIngredientsInShoppingList ? \"In list\" : \"Add to list\"",
                "KitchenTableSection(title: \"Save to Cookbook\")"
            ],
            forbids: [
                "Ingredient Receipt",
                "KitchenTableSection(title: \"Method\")",
                "note: ingredientIsChecked",
                "cookbookSpread",
                "KitchenTableSection(title: \"Cookbooks\")",
                "KitchenTableSection(title: \"Cookbook Spread\")",
                "Save To Cookbook"
            ]
        )

        expectContent(
            spoonLog,
            in: spoonLogPath,
            contains: [
                "Text(\"Cooks\")"
            ],
            forbids: [
                "Text(\"Cook Log\")"
            ]
        )

        expectContent(
            detailModel,
            in: detailModelPath,
            contains: [
                "case steps",
                "RecipeDetailStepSection",
                "durationMinutes",
                "durationLabel",
                "RecipeDetailStepDependency",
                "stepSections = recipe.steps.map(RecipeDetailStepSection.init(step:))"
            ],
            forbids: [
                "ingredientReceipt",
                "RecipeDetailIngredientReceipt",
                "case method"
            ]
        )

        expectContent(
            screenshotProof,
            in: screenshotProofPath,
            contains: [
                "\"Cook\"",
                "\"Save\"",
                "\"Serves\"",
                "\"Clear progress\"",
                "\"Add to list\"",
                "\"Steps\"",
                "\"timer\"",
                "\"Cooks\"",
                "\"Ingredients\"",
                "\"RecipeServesPopover\"",
                "\"RecipeStepDurationCue\"",
                "\"RecipeStepChecklistRow\""
            ],
            forbids: [
                "Ingredient Receipt"
            ]
        )
    }

    @Test("recipe detail preserves web masthead structure and stable route states")
    func recipeDetailPreservesWebMastheadStructureAndStableRouteStates() throws {
        let detailPath = "Apps/Spoonjoy/Shared/Views/RecipeDetailView.swift"
        let proofPath = "Apps/Spoonjoy/Shared/Components/ScreenshotAccessibilityProofWriter.swift"
        let detail = uncommentedSwift(try readRepoFile(detailPath))
        let proof = uncommentedSwift(try readRepoFile(proofPath))

        expectContent(
            detail,
            in: detailPath,
            contains: [
                "private enum RecipeDetailRouteState",
                "case loading(snapshotTitle: String?)",
                "case loaded(RecipeDetailScreenViewModel)",
                "case missing(message: String)",
                "case failed(message: String)",
                "@OuroKeptState private var routeState: RecipeDetailRouteState",
                "let hasVisibleCurrentRecipe = routeState.currentViewModel?.id == recipeID",
                "if !hasVisibleCurrentRecipe",
                "private var recipeMasthead",
                "private func recipeHeroMedia(coverImageURL: URL?)",
                "viewModel.cover.hasRealCover ? viewModel.cover.imageURL : nil",
                "RecipeInitialTile(title: viewModel.title)",
                "private var recipeIdentityAndProvenance",
                "private var recipeByline",
                "viewModel.sourceLink",
                "private var recipeMastheadActions",
                "private var recipeMastheadLogCookAction",
                "viewModel.cover.hasRealCover",
                "Label(\"Log\", systemImage: \"fork.knife.circle\")",
                "RecipeHeroMetrics.sheetOverlap",
                "recipeServesControl",
                ".buttonStyle(.plain)",
                ".navigationTitle(\"Save to Cookbook\")"
            ],
            forbids: [
                ".navigationTitle(\"Save\")",
                "subtitle: viewModel.cover.noPhotoLabel",
                "Label(viewModel.cover.noPhotoLabel",
                "private var recipeNoPhotoStatus",
                "showsFallbackLabel: true",
                "private var recipeNoPhotoHeight"
            ]
        )

        expectContent(
            proof,
            in: proofPath,
            contains: [
                "\"RecipeDetailHeroMedia\"",
                "\"RecipeDetailMasthead\"",
                "\"recipeIdentityAndProvenance\"",
                "\"recipeMastheadActions\"",
                "\"recipeMastheadLogCookAction\""
            ]
        )
    }

    @Test("cook mode owns a compact SpoonDock handrail wired to step state")
    func cookModeOwnsCompactSpoonDockHandrail() throws {
        let cookPath = "Apps/Spoonjoy/Shared/Views/CookModeView.swift"
        let navigationPath = "Apps/Spoonjoy/Shared/AppShell/PlatformNavigationView.swift"
        let receiptPath = "Apps/Spoonjoy/Shared/Components/ReceiptListView.swift"
        let proofPath = "Apps/Spoonjoy/Shared/Components/ScreenshotAccessibilityProofWriter.swift"
        let capturePath = "scripts/capture-native-screenshots.sh"
        let validatorPath = "scripts/validate-design-review.rb"
        let cook = uncommentedSwift(try readRepoFile(cookPath))
        let navigation = uncommentedSwift(try readRepoFile(navigationPath))
        let receipt = uncommentedSwift(try readRepoFile(receiptPath))
        let proof = try readRepoFile(proofPath)
        let capture = try readRepoFile(capturePath)
        let validator = try readRepoFile(validatorPath)

        expectContent(
            cook,
            in: cookPath,
            contains: [
                "@Environment(\\.horizontalSizeClass)",
                "private var usesEmbeddedSpoonDock: Bool",
                "compactTaskHeader",
                "macOSCookModeCloseButton",
                "Button(action: close)",
                "Label(\"Close\", systemImage: \"xmark\")",
                ".accessibilityLabel(\"Close cook mode\")",
                "cookModeBottomActionRail",
                "currentStepCard",
                "stepProgressRail",
                ".safeAreaInset(edge: .bottom, spacing: 0)",
                "SpoonDock(",
                "SpoonDockContext.cookMode(",
                "previous: previous",
                "markComplete: markCurrentStepComplete",
                "next: advance",
                "canGoBack: canGoBack",
                "canAdvance: canAdvance",
                "markCurrentStepComplete",
                "Text(\"For this step · ",
                ".toggleStyle(.cookIngredient)",
                ".padding(.horizontal, KitchenTableTheme.pagePadding + 4)",
                ".background(KitchenTableTheme.page)",
                ".overlay(alignment: .top)"
            ],
            forbids: [
                ".padding()",
                "Hands free",
                "VStack(spacing: 10) {\n            Button(action: markCurrentStepComplete)",
                "Label(\"Recipe\", systemImage: \"text.book.closed\")"
            ]
        )

        expectContent(
            receipt,
            in: receiptPath,
            contains: [
                "struct LargeCheckToggleStyle",
                "extension ToggleStyle where Self == LargeCheckToggleStyle"
            ],
            forbids: [
                "private struct LargeCheckToggleStyle",
                "private extension ToggleStyle where Self == LargeCheckToggleStyle"
            ]
        )

        for (path, content) in [
            (proofPath, proof),
            (capturePath, capture),
            (validatorPath, validator)
        ] {
            expectContent(
                content,
                in: path,
                contains: [
                    "cookModeBottomActionRail",
                    "cookMoreMenu",
                    "CookTimerRingFace"
                ]
            )
        }

        expectContent(
            navigation,
            in: navigationPath,
            contains: [
                ".recipeDetail(_, .cook),"
            ],
            forbids: [
                "shouldShowShellSpoonDock",
                "SpoonDock(context: spoonDockContext)",
                "case .kitchen, .recipes, .recipeDetail(_, .cook), .capture, .unknownLink:"
            ]
        )
    }

    @Test("cook mode and cook log stay kitchen safe instead of crowded control chrome")
    func cookModeAndCookLogStayKitchenSafeInsteadOfCrowdedControlChrome() throws {
        let cookPath = "Apps/Spoonjoy/Shared/Views/CookModeView.swift"
        let controlsPath = "Apps/Spoonjoy/Shared/Components/KitchenSafeControls.swift"
        let dockPath = "Apps/Spoonjoy/Shared/AppShell/SpoonDock.swift"
        let recipeDetailPath = "Apps/Spoonjoy/Shared/Views/RecipeDetailView.swift"
        let spoonLogPath = "Apps/Spoonjoy/Shared/Views/SpoonCookLogView.swift"
        let proofPath = "Apps/Spoonjoy/Shared/Components/ScreenshotAccessibilityProofWriter.swift"
        let capturePath = "scripts/capture-native-screenshots.sh"
        let validatorPath = "scripts/validate-design-review.rb"
        let cook = uncommentedSwift(try readRepoFile(cookPath))
        let controls = uncommentedSwift(try readRepoFile(controlsPath))
        let dock = uncommentedSwift(try readRepoFile(dockPath))
        let recipeDetail = uncommentedSwift(try readRepoFile(recipeDetailPath))
        let spoonLog = uncommentedSwift(try readRepoFile(spoonLogPath))
        let proof = try readRepoFile(proofPath)
        let capture = try readRepoFile(capturePath)
        let validator = try readRepoFile(validatorPath)

        expectContent(
            cook,
            in: cookPath,
            contains: [
                "private var compactTaskHeader",
                "private var currentStepCard",
                "private var cookMoreMenu",
                "private var cookPager",
                "private func stepCard(",
                "private var cookContextHeader",
                "private var cookModeBottomActionRail",
                "private var stepProgressRail",
                "private var ingredientChecklistAnimation: Animation?",
                "KitchenTableTheme.Checklist.reorder(reduceMotion: accessibilityReduceMotion)",
                "private var ingredientChecklistTransaction: Transaction",
                "transaction.disablesAnimations = true",
                "withTransaction(ingredientChecklistTransaction)",
                ".animation(ingredientChecklistAnimation, value: model.ingredientChecklistRows)",
                "CookModeIngredientChecklistLabel(row: row)",
                "HStack(alignment: .firstTextBaseline, spacing: 10)",
                ".fixedSize(horizontal: false, vertical: true)",
                ".layoutPriority(1)",
                ".transition(.opacity.combined(with: .move(edge: .bottom)))"
            ],
            forbids: [
                "Button(\"Done\")",
                "Label(\"Previous\", systemImage: \"arrow.backward.circle\")",
                "Label(\"Add Ingredients\", systemImage: \"cart.badge.plus\")",
                "KitchenTableSection(title: \"Step Inputs\"",
                "KitchenTableSection(title: \"Step Ingredients\"",
                ".background(.background)",
                "RecipeStepDurationCue",
                "ScaleSelector(",
                "cookModeUtilitySheet",
                "Label(\"Set timer\""
            ]
        )

        expectContent(
            controls,
            in: controlsPath,
            contains: [
                "KitchenSafeControlDeck",
                "primaryStepAction",
                "secondaryStepActions",
                "Label(\"Mark done\", systemImage: \"checkmark.circle.fill\")"
            ],
            forbids: [
                "Label(\"Done\", systemImage: \"checkmark.circle.fill\")",
                "Label(\"Recipe\", systemImage: \"text.book.closed\")",
                ".buttonStyle(.bordered)",
                "ViewThatFits(in: .horizontal)"
            ]
        )

        expectContent(
            dock,
            in: dockPath,
            contains: [
                "title: \"Mark step\"",
                "subtitle: nil",
                "accessibilityHint: \"Mark this cooking step complete.\"",
                "case primaryIcon",
                "dockButton(context.centerZone, prominence: .primaryIcon)"
            ],
            forbids: [
                "title: \"Done\"",
                "title: \"Previous\"",
                "subtitle: stepTitle"
            ]
        )

        expectContent(
            recipeDetail,
            in: recipeDetailPath,
            contains: [
                "Label(\"More\", systemImage: \"ellipsis\")",
                ".accessibilityLabel(\"More\")",
                "ownerToolsMenuItems"
            ],
            forbids: [
                "Text(provenance)",
                "Label(\"Manage recipe\", systemImage: \"ellipsis.circle\")",
                ".background(KitchenTableTheme.photoOverlay"
            ]
        )

        expectContent(
            spoonLog,
            in: spoonLogPath,
            contains: [
                "private var cookLogForm",
                "private var cookLogPhotoSlot",
                "private var cookLogActionBar",
                "Image(systemName: hasStagedPhoto ? \"photo.fill\" : \"photo.badge.plus\")",
                ".buttonStyle(.ouro(.solid, fullWidth: true))",
                "accessibilityLabel(hasStagedPhoto ? \"Cook photo ready\" : \"Add cook photo\")"
            ],
            forbids: [
                "Label(hasStagedPhoto ? \"Ready\" : \"Photo\"",
                "Label(\"Log\", systemImage: \"fork.knife\")",
                ".buttonStyle(.borderedProminent)",
                ".controlSize(.large)",
                "ViewThatFits(in: .horizontal)",
                ".background(KitchenTableTheme.raised)"
            ]
        )

        expectContent(
            recipeDetail,
            in: recipeDetailPath,
            contains: [
                "screenshotCookLogFocusEnvironmentKey",
                "SPOONJOY_SCREENSHOT_RECIPE_DETAIL_FOCUS",
                "presentCookLogForScreenshotIfNeeded()",
                "private var cookLogSheet",
                "KitchenTablePage(maxContentWidth: 620, bottomReserve: 28)",
                ".frame(minWidth: 560, idealWidth: 620, maxWidth: 700, minHeight: 400, idealHeight: 440, maxHeight: 480)",
                "cookLogView(showsHeader: true)",
                "cookLogView(showsHeader: false)",
                "isCookLogSheetPresented = true"
            ]
        )

        expectContent(
            spoonLog,
            in: spoonLogPath,
            contains: [
                "let showsHeader: Bool",
                "showsHeader: Bool = true",
                "if showsHeader",
                "route: \"cook-log\"",
                "source: \"SpoonCookLogView\""
            ]
        )

        for (path, content) in [
            (proofPath, proof),
            (capturePath, capture),
            (validatorPath, validator)
        ] {
            expectContent(
                content,
                in: path,
                contains: [
                    "\"cook-log\"",
                    "SpoonCookLogView",
                    "cookLogForm",
                    "cookLogPhotoSlot",
                    "cookLogActionBar"
                ]
            )
        }
    }

    @Test("shopping list relies on native tab navigation instead of compact SpoonDock")
    func shoppingListReliesOnNativeTabNavigation() throws {
        let shoppingPath = "Apps/Spoonjoy/Shared/Views/ShoppingListView.swift"
        let navigationPath = "Apps/Spoonjoy/Shared/AppShell/PlatformNavigationView.swift"
        let proofPath = "Apps/Spoonjoy/Shared/Components/ScreenshotAccessibilityProofWriter.swift"
        let screenshotHarnessPath = "scripts/capture-native-screenshots.sh"
        let shopping = uncommentedSwift(try readRepoFile(shoppingPath))
        let navigation = uncommentedSwift(try readRepoFile(navigationPath))
        let proof = uncommentedSwift(try readRepoFile(proofPath))
        let screenshotHarness = try readRepoFile(screenshotHarnessPath)

        expectContent(
            shopping,
            in: shoppingPath,
            contains: [
                "@FocusState private var isItemFieldFocused",
                ".focused($isItemFieldFocused)",
                "shoppingHeaderTools",
                "Menu",
                "KitchenTableHeader(",
                "VStack(alignment: .leading, spacing: 10)"
            ],
            forbids: [
                "Button(role: .destructive) {\n                    clearAll()",
                "HStack(alignment: .firstTextBaseline, spacing: 10)",
                "ViewThatFits(in: .horizontal)",
                "usesEmbeddedSpoonDock",
                "SpoonDock(",
                "SpoonDockContext.shoppingList(",
                ".safeAreaInset(edge: .bottom)"
            ]
        )

        expectContent(
            navigation,
            in: navigationPath,
            contains: [
                "TabView(selection: compactTabSelection)",
                "Tab(\"Shopping\", systemImage: \"cart\", value: CompactTab.shopping)",
                "compactTabStack(for: .shopping)",
                ".settings,\n             .shoppingList,\n             .search:\n            true"
            ],
            forbids: [
                "openKitchen: { openRoute(.kitchen) }",
                "SpoonDockContext.shoppingList("
            ]
        )

        expectContent(
            proof,
            in: proofPath,
            contains: [
                "voiceOverLabels: [\"Shopping\", \"Kitchen\", \"Receipt actions\", \"Add to list\", \"Add from recipe\", \"Clear checked\"]"
            ]
        )
        expectContent(
            screenshotHarness,
            in: screenshotHarnessPath,
            contains: [
                "\"voiceOverLabels\" => [\"Shopping\", \"Kitchen\", \"Receipt actions\", \"Add to list\", \"Add from recipe\", \"Clear checked\"]"
            ]
        )
    }

    @Test("shopping workflow is an authored market receipt, not a generic form and toggle stack")
    func shoppingWorkflowIsAuthoredMarketReceiptNotGenericFormAndToggleStack() throws {
        let shoppingPath = "Apps/Spoonjoy/Shared/Views/ShoppingListView.swift"
        let receiptPath = "Apps/Spoonjoy/Shared/Components/ReceiptListView.swift"
        let viewModelPath = "Sources/SpoonjoyCore/Features/Shopping/ShoppingSurfaceViewModel.swift"
        let verifierPath = "Sources/SpoonjoyCore/Native/ScenarioVerifier.swift"
        let proofPath = "Apps/Spoonjoy/Shared/Components/ScreenshotAccessibilityProofWriter.swift"
        let screenshotHarnessPath = "scripts/capture-native-screenshots.sh"
        let shopping = uncommentedSwift(try readRepoFile(shoppingPath))
        let receipt = uncommentedSwift(try readRepoFile(receiptPath))
        let viewModel = uncommentedSwift(try readRepoFile(viewModelPath))
        let verifier = uncommentedSwift(try readRepoFile(verifierPath))
        let proof = uncommentedSwift(try readRepoFile(proofPath))
        let screenshotHarness = try readRepoFile(screenshotHarnessPath)

        expectContent(
            shopping,
            in: shoppingPath,
            contains: [
                "KitchenTablePage(",
                "private var shoppingRunHeader",
                "private var shoppingReceiptComposer",
                "private var shoppingReceiptState",
                "ShoppingReceiptStateView(state: receiptState, clearChecked: clearCompleted)",
                "state.action == .clearChecked",
                "receiptActionsMenu",
                "Clear checked",
                "Add from recipe"
            ],
            forbids: [
                // The composer carries the recipe action; the empty tile repeating it showed "Add a recipe" twice.
                "recipeActionTitle:",
                "actionTitle == \"Clear checked\"",
                "ContentUnavailableView(",
                "Label(\"List Actions\"",
                "TextField(\"Qty\"",
                "TextField(\"Unit\""
            ]
        )

        expectContent(
            receipt,
            in: receiptPath,
            contains: [
                "List {",
                "Section {",
                "private struct ShoppingReceiptRow",
                "ShoppingPresentationSection",
                "already in basket",
                ".accessibilityHint",
                ".toggleStyle(.largeCheck)",
                ".swipeActions"
            ],
            forbids: [
                "ScrollView",
                "LazyVStack",
                "Label(\"Done\", systemImage: \"checkmark\")"
            ]
        )

        expectContent(
            viewModel,
            in: viewModelPath,
            contains: [
                "ShoppingReceiptState",
                "shoppingRunSummary",
                "emptyReceiptState",
                "allCompleteState",
                "queuedReceiptState",
                "duplicateCountLabel"
            ],
            forbids: [
                "title: \"Load your shopping list\"",
                "title: \"Your shopping list is empty\""
            ]
        )

        expectContent(
            verifier,
            in: verifierPath,
            contains: [
                "\"List {\"",
                "\"Section {\"",
                "\"ShoppingReceiptRow\"",
                "\"shoppingModeStrip\"",
                "\"shoppingCategoryFilters\""
            ],
            forbids: [
                "\"List\", \"Section\""
            ]
        )

        expectContent(
            proof,
            in: proofPath,
            contains: [
                "voiceOverLabels: [\"Shopping\", \"Kitchen\", \"Receipt actions\", \"Add to list\", \"Add from recipe\", \"Clear checked\"]"
            ],
            forbids: [
                "voiceOverLabels: [\"Shopping\", \"Kitchen\", \"List Actions\", \"Add\", \"Clear checked\"]"
            ]
        )
        expectContent(
            screenshotHarness,
            in: screenshotHarnessPath,
            contains: [
                "\"shopping-list-empty\"",
                "\"shopping-list-all-complete\"",
                "\"shopping-list-duplicate\"",
                "\"shopping-list-conflict\"",
                "\"shopping-list-offline-queued\"",
                "\"voiceOverLabels\" => [\"Shopping\", \"Kitchen\", \"Receipt actions\", \"Add to list\", \"Add from recipe\", \"Clear checked\"]"
            ],
            forbids: [
                "\"voiceOverLabels\" => [\"Shopping\", \"Kitchen\", \"List Actions\", \"Add\", \"Clear checked\"]"
            ]
        )
    }

    @Test("shopping mutations expose localized pending retry recipe and accessibility behavior")
    func shoppingMutationFeedbackIsLocalizedAndAccessible() throws {
        let shoppingPath = "Apps/Spoonjoy/Shared/Views/ShoppingListView.swift"
        let receiptPath = "Apps/Spoonjoy/Shared/Components/ReceiptListView.swift"
        let shopping = uncommentedSwift(try readRepoFile(shoppingPath))
        let receipt = uncommentedSwift(try readRepoFile(receiptPath))

        expectContent(
            shopping,
            in: shoppingPath,
            contains: [
                "@State private var pendingItemIDs: Set<String>",
                "shoppingMutationFeedback: ShoppingMutationFeedback?",
                "Button(\"Retry\"",
                "@FocusState private var isRetryButtonFocused: Bool",
                "if hasRecipes",
                "Label(\"Add a recipe\", systemImage: \"plus\")"
            ],
            forbids: [
                "Label(\"Create a recipe\"",
                "Label(\"New recipe\""
            ]
        )

        expectContent(
            receipt,
            in: receiptPath,
            contains: [
                "pendingItemIDs: Set<String>",
                "ProgressView()",
                "AccessibilityNotification.Announcement",
                "isEffectivelyChecked"
            ]
        )
    }

    @Test("compact primary routes are native tab bar sections")
    func compactPrimaryRoutesAreNativeTabBarSections() throws {
        let navigationPath = "Apps/Spoonjoy/Shared/AppShell/PlatformNavigationView.swift"
        let navigation = uncommentedSwift(try readRepoFile(navigationPath))

        expectContent(
            navigation,
            in: navigationPath,
            contains: [
                "@State private var compactTabs: CompactTabNavigation",
                "updateShell { $0.followRoute(inSidebar: !usesCompactMobileShell) }",
                "CookSheetLayer(",
                "compactFullScreenContent(for: cookSheet.route)",
                "compactImmersiveRouteContent(for: route)",
                "private var compactTabSelection: Binding<CompactTab>",
                "compactTabStack(for: .kitchen)",
                "compactTabStack(for: .recipes)",
                "compactTabStack(for: .cookbooks)",
                "compactTabStack(for: .shopping)",
                "compactTabStack(for: .search)",
                "Text(\"Mine\").tag(AppRoute.recipes)",
                "Text(\"Saved\").tag(AppRoute.savedRecipes)",
                ".navigationDestination(for: AppRoute.self) { route in\n                    compactPushedPage(for: route, tab: tab, recipeZoom: zoom)"
            ],
            forbids: [
                "compactTabContent(for:",
                ".fullScreenCover(item: compactFullScreenRoute)",
                ".toolbar(navigation.route.isCookModeActive ? .hidden : .automatic, for: .tabBar)",
                "SpoonDockContext.recipes(",
                "SpoonDockContext.search(",
                "SpoonDockContext.generic(",
                "SpoonDockContext.kitchen("
            ]
        )
    }

    @Test("SpoonDock has narrow phone and Dynamic Type fallbacks")
    func spoonDockHasNarrowPhoneAndDynamicTypeFallbacks() throws {
        let dockPath = "Apps/Spoonjoy/Shared/AppShell/SpoonDock.swift"
        let dock = uncommentedSwift(try readRepoFile(dockPath))

        expectContent(
            dock,
            in: dockPath,
            contains: [
                "@Environment(\\.dynamicTypeSize)",
                "dynamicTypeSize.isAccessibilitySize",
                "ViewThatFits(in: .horizontal)",
                "adaptiveDock",
                "horizontalDock",
                "compactDock",
                "accessibilityDock",
                "layoutPriority",
                "role == .destructive"
            ],
            forbids: [
                ".frame(minWidth: 82",
                ".frame(minWidth: 132",
                ".frame(width: 48, height: 48)",
                ".frame(maxWidth: 372)"
            ]
        )
    }

    @Test("native palette is pinned to the current Spoonjoy web tokens")
    func nativePaletteIsPinnedToCurrentSpoonjoyWebTokens() throws {
        let themePath = "Apps/Spoonjoy/Shared/Design/KitchenTableTheme.swift"
        let theme = try readRepoFile(themePath)

        expectContent(
            theme,
            in: themePath,
            contains: [
                "static let bone = cookbookDay(.sjBone)",
                "static let paper = cookbookDay(.sjBoneLift)",
                "static let vellum = cookbookDay(.sjVellum)",
                "static let charcoal = cookbookDay(.sjCharcoal)",
                "static let inkMuted = cookbookDay(.sjCharcoalSoft)",
                "static let brass = cookbookDay(.sjBrass)",
                "static let action = cookbookDay(.sjAction)",
                "static let actionDeep = cookbookDay(.sjActionDeep)",
                "static let tomato = cookbookDay(.sjTomato)",
                "static let herb = cookbookDay(.sjHerb)",
                "onPhoto = dynamic(Day.bone, Night.onPhotoNight) // --sj-on-photo",
                "static let onPhotoMuted = dynamic(Day.onPhotoMuted, Night.onPhotoMutedNight)",
                "static let hairline = dynamic(Day.border, Night.borderNight)",
                "static let lineStrong = dynamic(Day.borderStrong, Night.borderStrongNight)",
                "static let photoCharcoal = cookbookDay(.sjPhotoCharcoal)",
                "static let pageNight = cookbookNight(.sjPage)",
                "static let onPhotoNight = cookbookNight(.sjOnPhoto)"
            ],
            forbids: [
                "Color(red: 0.97, green: 0.95, blue: 0.90)",
                "Color(red: 0.99, green: 0.98, blue: 0.94)",
                "webColor("
            ]
        )
    }

    @Test("AI placeholder covers do not render as native food photography")
    func aiPlaceholderCoversDoNotRenderAsNativeFoodPhotography() throws {
        let modelPath = "Sources/SpoonjoyCore/RecipeCookbook/RecipeCookbook.swift"
        let model = try readRepoFile(modelPath)
        let catalogPath = "Sources/SpoonjoyCore/Features/RecipeCatalog/RecipeCatalogViewModel.swift"
        let catalog = try readRepoFile(catalogPath)
        let detailPath = "Sources/SpoonjoyCore/Features/RecipeCatalog/RecipeDetailScreenViewModel.swift"
        let detail = try readRepoFile(detailPath)
        let coverComponentPath = "Apps/Spoonjoy/Shared/Components/RecipeCoverImage.swift"
        let coverComponent = uncommentedSwift(try readRepoFile(coverComponentPath))
        let cookbookViewPath = "Apps/Spoonjoy/Shared/Views/CookbooksView.swift"
        let cookbookView = uncommentedSwift(try readRepoFile(cookbookViewPath))
        let screenshotProofPath = "Apps/Spoonjoy/Shared/Components/ScreenshotAccessibilityProofWriter.swift"
        let screenshotProof = uncommentedSwift(try readRepoFile(screenshotProofPath))
        let liveRoutePaths = [
            "Apps/Spoonjoy/Shared/Views/KitchenView.swift",
            "Apps/Spoonjoy/Shared/Views/RecipeDetailView.swift",
            "Apps/Spoonjoy/Shared/Views/RecipesView.swift",
            "Apps/Spoonjoy/Shared/Views/CookbooksView.swift",
            "Apps/Spoonjoy/Shared/Views/ProfileView.swift"
        ]

        expectContent(
            model,
            in: modelPath,
            contains: [
                "public var displayCoverImageURL: URL?",
                "coverSourceType == .aiPlaceholder ? nil : coverImageURL",
                "public var displayCoverProvenanceLabel: String?",
                "displayCoverImageURL == nil ? nil : coverProvenanceLabel"
            ]
        )
        expectContent(catalog, in: catalogPath, contains: ["summary.displayCoverImageURL", "summary.displayCoverProvenanceLabel"])
        expectContent(detail, in: detailPath, contains: ["recipe.displayCoverImageURL", "recipe.displayCoverProvenanceLabel"])
        expectContent(
            coverComponent,
            in: coverComponentPath,
            contains: [
                "missingSubtitle",
                "trimmingCharacters(in: .whitespacesAndNewlines)",
                "KitchenTableNoPhotoView",
                "CachedAsyncImage(url: url, animation: imageAnimation)",
                ".id(url.absoluteString)",
                "KitchenTableTheme.raised",
                "KitchenTableTheme.vellum",
                "Photo not added",
                "photo.badge.plus",
                "mode == .loading || mode == .unavailable",
                "accessibilityLabel"
            ],
            forbids: [
                "LinearGradient(",
                "ForEach(0..<4",
                "fork.knife.circle",
                "bundledAssetName",
                "fallbackFoodAssetName",
                "loadingFallbackAssetName",
                "RecipeFallback",
                "LemonPantryPasta",
                "assetName:",
                "Circle().stroke(palette.accent",
                "fallbackTexture",
                "KitchenTableTheme.photoCharcoal"
            ]
        )
        expectContent(
            try readRepoFile("Apps/Spoonjoy/Shared/Views/RecipeDetailView.swift"),
            in: "Apps/Spoonjoy/Shared/Views/RecipeDetailView.swift",
            contains: [
                "viewModel.cover.hasRealCover ? viewModel.cover.imageURL : nil",
                "showsFallbackLabel: false"
            ],
            forbids: [
                "coverPlaceholderLabel",
                "Awaiting first chef photo",
                "Cover coming soon",
                "assetName:",
                "bundledAssetName(forRecipeID"
            ]
        )
        expectContent(
            cookbookView,
            in: cookbookViewPath,
            contains: [
                "CookbookCoverArt(row:",
                "CookbookCoverArt(cookbook:",
                "CookbookFallbackCover",
                "CookbookImageCover",
                "CookbookDetailHero"
            ],
            forbids: [
                "RecipeCoverImage(\n                    url: row.cover.primaryImageURL",
                "if let imageURL = row.cover.primaryImageURL {\n            VStack(alignment: .leading, spacing: 8) {"
            ]
        )
        expectContent(
            screenshotProof,
            in: screenshotProofPath,
            contains: [
                "\"media-aware contrast on real covers\"",
                "\"secondary text on bone\""
            ],
            forbids: [
                "\"white on photo overlay\""
            ]
        )
        expectContent(
            try readRepoFile("scripts/capture-native-screenshots.sh"),
            in: "scripts/capture-native-screenshots.sh",
            contains: [
                "\"media-aware contrast on real covers\"",
                "\"secondary text on bone\""
            ],
            forbids: [
                "\"white on photo overlay\""
            ]
        )
        for routePath in liveRoutePaths {
            expectContent(
                try readRepoFile(routePath),
                in: routePath,
                forbids: [
                    "bundledAssetName(forRecipeID",
                    "fallbackFoodAssetName",
                    "RecipeFallback",
                    "assetName:"
                ]
            )
        }
    }

    @Test("cookbook surfaces use authored shelf spread and native contents grammar")
    func cookbookSurfacesUseAuthoredShelfSpreadAndNativeContentsGrammar() throws {
        let cookbookPath = "Apps/Spoonjoy/Shared/Views/CookbooksView.swift"
        let proofPath = "Apps/Spoonjoy/Shared/Components/ScreenshotAccessibilityProofWriter.swift"
        let capturePath = "scripts/capture-native-screenshots.sh"
        let validatorPath = "scripts/validate-design-review.rb"
        let cookbook = uncommentedSwift(try readRepoFile(cookbookPath))
        let proof = uncommentedSwift(try readRepoFile(proofPath))
        let capture = try readRepoFile(capturePath)
        let validator = try readRepoFile(validatorPath)

        // Review round 1: a fixed point size ignores the chef's text size; every font here scales.
        #expect(cookbook.range(of: #"\.system\(size: *[0-9]"#, options: .regularExpression) == nil, "CookbooksView uses a fixed .system(size:)")

        expectContent(
            cookbook,
            in: cookbookPath,
            contains: [
                "private var usesCompactCookbookLayout",
                "private var cookbookPageBottomReserve",
                "private var cookbookShelf: some View",
                "LazyVGrid(columns: shelfColumns",
                "GridItem(.adaptive(minimum: 148, maximum: 220)",
                "private var usesWideShelf: Bool",
                "UIDevice.current.userInterfaceIdiom == .pad && horizontalSizeClass == .regular",
                "KitchenTablePage(maxContentWidth: shelfPageWidth",
                "usesWideShelf ? 1120 : 860",
                ".buttonStyle(.ouro(.solid, fullWidth: usesCompactCookbookLayout))",
                "GridItem(.adaptive(minimum: 200, maximum: 300)",
                "CookbookShelfBook(row: row)",
                "CookbookSpine",
                "CookbookCoverArt(row:",
                "CookbookCoverArt(cookbook:",
                "CookbookFallbackCover",
                "CookbookImageCover",
                "@ScaledMetric(relativeTo: .largeTitle) private var initialSize: CGFloat = 64",
                "KitchenTypeRole.displayTitle.fixedFont(size: min(initialSize, 88))",
                "title.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1)",
                "private var detailHeaderWidth",
                "private var detailShareAction",
                "HStack(alignment: .top, spacing: 28)",
                ".frame(width: detailHeaderWidth, alignment: .leading)",
                "private var detailCoverWidth",
                "ForEach(Array(viewModel.recipes.enumerated()), id: \\.element.id)",
                "CookbookRecipeIndexRow(\n                                recipe: recipe,\n                                ordinal: index + 1",
                "let firstVisibleID = visibleRecipeIDs.firstID(in: viewModel.recipes)",
                "private struct CookbookRecipeIndexRow",
                "OuroEmptyState(",
                "DisclosureGroup(isExpanded: $isOwnerToolsExpanded)",
                "Label(\"Owner tools\", systemImage: \"wrench.and.screwdriver\")",
                "Button(role: .destructive, action: remove)",
                ".accessibilityIdentifier(\"cookbook.recipe.remove\")"
            ],
            forbids: [
                // Review round 1: finding the first visible row inside the loop made the list quadratic.
                "recipe.id != visibleRecipeIDs.firstID(in:",
                "func padStart(",
                ".swipeActions",
                "private var leadCookbook",
                "private var cookbookLibrarySpread",
                "private var cookbookShelfStrip",
                "private var cookbookIndexRows",
                "ScrollView(.horizontal",
                "\"Spoonjoy cookbook\"",
                "title: \"\\(emptyState.title). \\(emptyState.message)\"",
                "RecipeCoverImage(\n                    url: row.cover.primaryImageURL",
                "Image(systemName: \"books.vertical\")\n                    .foregroundStyle(KitchenTableTheme.brass)",
                "Text(\"Owner Tools\")",
                "Label(\"Remove\", systemImage: \"minus.circle\")",
                "HStack(alignment: .bottom, spacing: 28) {\n                detailHeader",
                "HStack(alignment: .firstTextBaseline) {\n                    TextField(\"Title\""
            ]
        )

        expectContent(
            proof,
            in: proofPath,
            contains: [
                "\"Shelf\"",
                "\"Contents\"",
                "\"CookbookCoverArt\"",
                "\"CookbookRecipeIndexRow\"",
                "\"CookbookOwnerToolsDisclosure\""
            ]
        )
        expectContent(
            capture,
            in: capturePath,
            contains: [
                "\"cookbookShelfStrip\"",
                "\"cookbookLibrarySpread\"",
                "\"cookbookContentsIndex\"",
                "\"cookbookOwnerToolsDisclosure\""
            ]
        )
        expectContent(
            validator,
            in: validatorPath,
            contains: [
                "\"cookbookShelfStrip\"",
                "\"cookbookLibrarySpread\"",
                "\"cookbookContentsIndex\"",
                "\"cookbookOwnerToolsDisclosure\""
            ]
        )
    }

    @Test("shopping destructive actions stay behind confirmations")
    func shoppingDestructiveActionsStayBehindConfirmations() throws {
        let shoppingPath = "Apps/Spoonjoy/Shared/Views/ShoppingListView.swift"
        let shopping = uncommentedSwift(try readRepoFile(shoppingPath))

        expectContent(
            shopping,
            in: shoppingPath,
            contains: [
                "activeConfirmationDialog",
                "Button(dialog.prompt.confirmButtonTitle, role: dialog.prompt.isDestructive ? .destructive : nil)",
                "Button(\"Cancel\", role: .cancel)",
                "deleteItem(",
                "confirmation: .required",
                "clearCompleted(",
                "clearAll(",
                "confirmedAction(for action: ShoppingSurfaceAction)"
            ]
        )
    }

    @Test("compact tab routes use system navigation chrome without global searchable")
    func compactTabRoutesUseSystemNavigationChromeWithoutGlobalSearchable() throws {
        let navigationPath = "Apps/Spoonjoy/Shared/AppShell/PlatformNavigationView.swift"
        let navigation = uncommentedSwift(try readRepoFile(navigationPath))

        expectContent(
            navigation,
            in: navigationPath,
            contains: [
                "showsSearchChrome",
                "routeNavigationStack(spotlightPayload: spotlightPayload, showsToolbar: true, showsSearchChrome: true, pushes: true)",
                "searchableRouteNavigationStack",
                ".searchable(text: searchText, prompt: \"Search Spoonjoy\")",
                "routeKeepsSearchFocus",
                "if case .search = route",
                "compactMobileShell(spotlightPayload: spotlightPayload)",
                "ToolbarItem(placement: .topBarTrailing)"
            ],
            forbids: [
                "isSearchPresented",
                "placement: .toolbarPrincipal",
                "routeNavigationStack(spotlightPayload: spotlightPayload, showsToolbar: false, showsSearchChrome: false)"
            ]
        )
    }

    @Test("search uses native searchable chrome and captures typed scoped evidence")
    func searchUsesNativeSearchableChromeAndCapturesTypedScopedEvidence() throws {
        let searchPath = "Apps/Spoonjoy/Shared/Views/SearchView.swift"
        let capturePath = "scripts/capture-native-screenshots.sh"
        let matrixPath = "scripts/capture-native-screenshot-matrix.sh"
        let validatorPath = "scripts/validate-design-review.rb"
        let search = uncommentedSwift(try readRepoFile(searchPath))
        let capture = try readRepoFile(capturePath)
        let matrix = try readRepoFile(matrixPath)
        let validator = try readRepoFile(validatorPath)

        expectContent(
            search,
            in: searchPath,
            contains: [
                "ownsSearchField: !usesCompactNavigation",
                ".searchable(text: $text, placement: .navigationBarDrawer(displayMode: .always), prompt: \"Search Spoonjoy\")",
                "@FocusState private var isSearchFieldFocused",
                ".searchFocused(isFocused)",
                "isSearchFieldFocused = true",
                "SPOONJOY_SCREENSHOT_DISABLE_SEARCH_FOCUS",
                // The Mac keeps the system's scope bar; on iOS it floated over the page without making room and hid
                // "Results for …", so the scopes are a segmented picker in a bar of the page's own, as on the Recipes tab.
                ".searchScopes($scope)",
                ".safeAreaBar(edge: .top)",
                "Picker(\"Search in\", selection: searchScopeBinding)",
                ".pickerStyle(.segmented)",
                "scope: searchScopeBinding",
                "SearchSurfaceNativeChrome",
                // On an iPhone Duo held open like a book the bar's field would span the hinge, so there, and only there,
                // the left page has a field (spoonjoy-apple#654).
                "OuroTextField(\"Search Spoonjoy\", text: searchTextBinding, type: .search",
                "onSubmit(of: .search)",
                "searchScopeBinding"
            ],
            forbids: [
                "TextField(\"tomato beans\"",
                "visibleSearchField",
                " TextField(\"Search Spoonjoy\"",
                "SearchSurfaceContract.visibleSearchField",
                "ScrollView(.horizontal, showsIndicators: false)",
                "scopeLabel(scope)",
                "searchControls"
            ]
        )

        expectContent(
            capture,
            in: capturePath,
            contains: [
                "capture_surface_variant",
                "captureSignedOutSurface",
                "SignedOutSetupView",
                "search_capture_variant",
                "search-typed-results",
                "search-scoped-recipes",
                "search-scoped-cookbooks",
                "search-scoped-chefs",
                "search-scoped-shopping",
                "search-no-results",
                "expected_search_query",
                "expected_search_scope",
                "expected_search_route_identifier",
                "\"searchSurfaceVariant\" => search_capture_variant",
                "\"expectedQuery\" => expected_search_query",
                "\"expectedScope\" => expected_search_scope"
            ],
            forbids: [
                "proof.fetch(\"scope\") == \"all\"",
                "proof.fetch(\"query\") == \"\""
            ]
        )

        expectContent(
            matrix,
            in: matrixPath,
            contains: [
                "search-typed-results|search-typed-results|",
                "search-scoped-recipes|search-scoped-recipes|",
                "search-scoped-cookbooks|search-scoped-cookbooks|",
                "search-scoped-chefs|search-scoped-chefs|",
                "search-scoped-shopping|search-scoped-shopping|",
                "search-no-results|search-no-results|",
                "capture-empty|capture-empty|",
                "capture-draft|capture-draft|",
                "capture-offline-retry|capture-offline-retry|",
                "capture-provider-blocked|capture-provider-blocked|",
                "capture-signed-out|capture-signed-out|"
            ]
        )

        expectContent(
            validator,
            in: validatorPath,
            contains: [
                "searchSurfaceVariant",
                "EXPECTED_CAPTURE_VARIANTS",
                "captureSurfaceVariant",
                "captureSignedOutSurface",
                "expected_search_proof",
                "\"typed-results\"",
                "\"scoped-recipes\"",
                "\"scoped-cookbooks\"",
                "\"scoped-chefs\"",
                "\"scoped-shopping\"",
                "\"no-results\"",
                "proof[\"query\"] == expected[\"query\"]",
                "proof[\"scope\"] == expected[\"scope\"]"
            ],
            forbids: [
                "routeIdentifier must be search:all:",
                "query must be blank",
                "scope must be all"
            ]
        )
    }

    @Test("compact mobile routes do not duplicate large system titles above authored headers")
    func compactMobileRoutesDoNotDuplicateLargeSystemTitles() throws {
        let navigationPath = "Apps/Spoonjoy/Shared/AppShell/PlatformNavigationView.swift"
        let navigation = uncommentedSwift(try readRepoFile(navigationPath))

        expectContent(
            navigation,
            in: navigationPath,
            contains: [
                ".navigationBarTitleDisplayMode(.inline)"
            ],
            forbids: [
                ".navigationBarTitleDisplayMode(usesCompactMobileShell ? .inline : .large)"
            ]
        )
    }

    @Test("visual audit records all current feedback failures and no ready item can disappear")
    func visualAuditRecordsAllCurrentFeedbackFailuresAndNoReadyItemCanDisappear() throws {
        let auditPath = "codex-native/tasks/2026-07-07-2353-whole-native-ui-overhaul-visual-audit.md"
        let audit = try readRepoFile(auditPath)

        expectContent(
            audit,
            in: auditPath,
            contains: [
                "W1 | Compact shell",
                "W2 | Recipe detail",
                "W5 | Kitchen",
                "W6 | Kitchen/Cookbooks",
                "W9 | Whole app",
                "| Kitchen | Page masthead",
                "| Recipe detail | Web-parity `RecipeHeader`",
                "`Steps` using per-step `Ingredients`",
                "then `Cooks`",
                "| Cook mode | High-contrast task page",
                "| Shopping list | Receipt page",
                "| Signed out/loading/error | Branded Spoonjoy page"
            ]
        )
    }
}

private let mobileDesignRepoURL = URL(fileURLWithPath: FileManager.default.currentDirectoryPath)

private func readRepoFile(_ relativePath: String) throws -> String {
    try String(contentsOf: mobileDesignRepoURL.appendingPathComponent(relativePath), encoding: .utf8)
}

private func uncommentedSwift(_ content: String) -> String {
    content
        .replacingOccurrences(of: #"/\*.*?\*/"#, with: "", options: .regularExpression)
        .replacingOccurrences(of: #"(?m)//.*$"#, with: "", options: .regularExpression)
}

private func expectContent(
    _ content: String,
    in relativePath: String,
    contains requiredTokens: [String] = [],
    forbids forbiddenTokens: [String] = []
) {
    let missing = requiredTokens.filter { !content.contains($0) }
    let forbidden = forbiddenTokens.filter { content.contains($0) }
    #expect(missing.isEmpty, Comment(rawValue: "\(relativePath) missing tokens: \(missing.joined(separator: ", "))"))
    #expect(forbidden.isEmpty, Comment(rawValue: "\(relativePath) contains forbidden tokens: \(forbidden.joined(separator: ", "))"))
}
