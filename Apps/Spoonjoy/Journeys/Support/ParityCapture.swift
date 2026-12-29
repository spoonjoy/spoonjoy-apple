import SpoonjoyCore
import UIKit
import XCTest

/// The native half of the web/native parity sheet (desk task spoonjoy/web-native-visual-parity, plan Task 4): the
/// canonical screens, each shot in light and dark as `parity-<screen>-<device>-<scheme>`, the names spoonjoy-v2's
/// parity.desktop.journey.ts gives the same screens on web. `scripts/parity-sheet.rb` pairs the two.
///
/// The account's kitchen mirrors the web QA chef's (spoonjoy-v2 scripts/seed-qa-kitchen.mjs): Lemon Herb Rice and a
/// tomato soup, a Weeknight Dinners cookbook holding the rice, and three items on the shopping list. ParityJourneys
/// shoots it on the iPhone and iPad; DuoCanonicalScreensJourney on the open Duo, through the posture driver.
@MainActor
struct ParityCapture {
    static let recipeTitle = "Lemon Herb Rice"
    static let soupTitle = "Roasted Tomato Soup"
    static let cookbookTitle = "Weeknight Dinners"
    /// The rice's last step folds in step 1's cooked rice; cook mode lists it under "For this step", as the web does.
    static let riceOutputUse = "Step 1: Cook the rice"
    static let shoppingItem = "jasmine rice"
    /// The Search page's own line naming the query. On an iPhone it is the only place the query shows: the field sits
    /// in the tab bar.
    static let searchResultsLine = "Results for lemon"
    /// Everyone's recipes' own subtitle: the page's rows are the same kind as My Recipes' and Saved's.
    static let everyoneRecipesLine = "Recent recipes from every kitchen"
    /// Chefs on a kitchen with no fellow chef, as the run's new account is.
    static let noFellowChefs = "No fellow chefs yet"
    /// The appearance change redraws the whole window; a shot taken at once can catch it half drawn.
    private static let schemeSettle: TimeInterval = 1.5

    struct Kitchen: Sendable {
        let recipeID: String
        let soupID: String
        let cookbookID: String
        let username: String
    }

    let journey: JourneyApp
    /// "iphone", "ipad" or "duo-open".
    let device: String
    /// Keeps one shot under the given name.
    let shoot: (String) throws -> Void

    /// "ipad" on an iPad, otherwise "iphone". The runner reports the phone idiom on an iPad, so the simulator model decides.
    static var deviceName: String {
        ParityShotDevice.name(
            simulatorModelIdentifier: ProcessInfo.processInfo.environment["SIMULATOR_MODEL_IDENTIFIER"],
            idiomIsPad: UIDevice.current.userInterfaceIdiom == .pad
        )
    }

    static func shotName(_ screen: String, device: String, scheme: String) -> String {
        "parity-\(screen)-\(device)-\(scheme)"
    }

    /// Makes the web QA chef's kitchen on this account, through QA as the connector or a share would.
    static func seed(_ account: JourneyAccount) async throws -> Kitchen {
        let qa = try await JourneyQAClient.signIn(account)
        let riceID = try await qa.createRecipe(title: recipeTitle, servings: "4", steps: riceSteps)
        let combine = try XCTUnwrap(riceSteps.last)
        // Creating a recipe sets no output uses, so the cooked rice goes on the last step here, before the soup is made,
        // so the soup stays the recipe updated last.
        try await qa.setOutputUses(of: combine, inRecipe: riceID)
        // In the web's seed (spoonjoy-v2 scripts/seed-qa-kitchen.mjs) the rice's last step folds in step 1's cooked rice. A
        // rice QA holds otherwise would put a different recipe beside the web's in the recipe, recipe-checked and
        // cook-finish shots, so the seed stops here, before any of them.
        if let mismatch = SeededRecipeReadback.mismatch(of: combine, among: riceSteps, in: try await qa.recipeAnswer(riceID)) {
            throw JourneyQAClientError.seededRecipe(mismatch)
        }
        let soupID = try await qa.createRecipe(title: soupTitle, servings: "4", steps: soupSteps)
        let weeknightID = try await qa.createCookbook(title: cookbookTitle)
        try await qa.addRecipe(riceID, toCookbook: weeknightID)
        let soupsID = try await qa.createCookbook(title: "Soups")
        try await qa.addRecipe(soupID, toCookbook: soupsID)
        try await qa.addShoppingItem(name: shoppingItem, quantity: 1, unit: "cup")
        try await qa.addShoppingItem(name: "lemon", quantity: 1, unit: "whole")
        try await qa.addShoppingItem(name: "parsley", quantity: 0.25, unit: "cup")
        return Kitchen(recipeID: riceID, soupID: soupID, cookbookID: weeknightID, username: account.username)
    }

    /// Shoots the screen as it stands in light, then in dark, and leaves the simulator light. On the iPad it then turns
    /// the iPad on its side and shoots the same screen again as `ipad-landscape`, so every iPad layout is seen both ways,
    /// and turns it back.
    func shootBothSchemes(_ screen: String) throws {
        try shootSchemes(screen, device: device)
        guard device == "ipad" else { return }
        Self.turn(.landscapeLeft)
        try shootSchemes(screen, device: "ipad-landscape")
        Self.turn(.portrait)
    }

    /// Shoots the screen in light and dark as it stands, without turning an iPad on its side.
    func shootPortraitSchemes(_ screen: String) throws {
        try shootSchemes(screen, device: device)
    }

    private func shootSchemes(_ screen: String, device: String) throws {
        Self.setAppearance(.light)
        try shoot(Self.shotName(screen, device: device, scheme: "light"))
        Self.setAppearance(.dark)
        try shoot(Self.shotName(screen, device: device, scheme: "dark"))
        XCUIDevice.shared.appearance = .light
        Self.post(.system)
    }

    /// Turns the device and lets the rotation and the relayout that follows it finish. It always sets the orientation:
    /// the simulator's reading of it can be stale, and a skipped turn back would leave every later shot sideways.
    static func turn(_ orientation: UIDeviceOrientation) {
        XCUIDevice.shared.orientation = orientation
        Thread.sleep(forTimeInterval: rotationSettle)
    }

    /// The rotation animation is about half a second; the relayout after it can run a moment longer.
    private static let rotationSettle: TimeInterval = 1.5

    /// Sets the simulator's appearance and tells the app to match, then lets it redraw. On CI the simulator setting
    /// alone left every dark shot identical to the light one (Journeys run 42481642383), so the app's own override,
    /// driven by `NativeJourneyAppearance`, is what makes the scheme certain.
    private static func setAppearance(_ appearance: NativeJourneyAppearance) {
        XCUIDevice.shared.appearance = appearance == .dark ? .dark : .light
        post(appearance)
        Thread.sleep(forTimeInterval: schemeSettle)
    }

    private static func post(_ appearance: NativeJourneyAppearance) {
        CFNotificationCenterPostNotification(
            CFNotificationCenterGetDarwinNotifyCenter(),
            CFNotificationName(appearance.notificationName as CFString),
            nil,
            nil,
            true
        )
    }

    func signInScreen() throws {
        wait(journey.element(JourneyID.passwordSignIn), "The signed-out screen is not showing.")
        try shootBothSchemes("sign-in")
    }

    /// Signs in through the form and waits for the app to leave the sign-in screen, then shoots the empty kitchen.
    ///
    /// Journeys run 43931150392 (#383) failed here as "the kitchen does not show its empty hero", but the app never
    /// got that far: the form said "Could not sign in" for the run's own new account, whose password the account
    /// script then used to sign in to QA. So a failed sign-in is named as one, with what QA says to the same
    /// credentials from the test runner, and is tried once more. Whether sign-in works is SignInJourney's subject;
    /// here it is only the way in to the screens.
    func signInToEmptyKitchen(_ account: JourneyAccount) async throws {
        journey.signIn(as: account.username, password: account.password)
        if formRejectedSignIn() {
            let firstStatus = signInStatus
            let runner = await runnerSignIn(account)
            XCTContext.runActivity(named: "The sign-in form said \"\(firstStatus)\"; \(runner). Signing in once more.") { _ in }
            journey.signIn(as: account.username, password: account.password)
            // The failure line stays until the app takes the new attempt; do not read the first attempt's answer.
            _ = journey.element(JourneyID.signInStatus, labelContaining: JourneyCopy.wrongPasswordStatus)
                .waitForNonExistence(timeout: JourneyApp.interactionTimeout)
            if formRejectedSignIn() {
                XCTFail(
                    "The sign-in form rejected the run's own account twice (\"\(signInStatus)\"); \(runner). "
                        + "The kitchen was never reached. Screen: \(journey.screen)"
                )
                return
            }
        }
        try emptyKitchen()
    }

    /// Waits for either the new account's kitchen or the sign-in form's failure line, and says whether it was the
    /// failure. Neither within the network timeout counts as not rejected, so `emptyKitchen` reports it.
    private func formRejectedSignIn() -> Bool {
        let outcome = journey.app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier == %@ OR (identifier == %@ AND label CONTAINS %@)",
            JourneyID.kitchenEmptyHero,
            JourneyID.signInStatus,
            JourneyCopy.wrongPasswordStatus
        )).firstMatch
        guard outcome.waitForExistence(timeout: JourneyApp.networkTimeout) else { return false }
        return !journey.element(JourneyID.kitchenEmptyHero).exists
            && journey.element(JourneyID.signInStatus, labelContaining: JourneyCopy.wrongPasswordStatus).exists
    }

    private var signInStatus: String {
        let status = journey.element(JourneyID.signInStatus)
        return status.exists ? status.label : "no status line"
    }

    /// What QA answers when the test runner signs in with the same credentials the form was given: it tells a
    /// problem in the app or simulator apart from one on QA.
    private func runnerSignIn(_ account: JourneyAccount) async -> String {
        do {
            _ = try await JourneyQAClient.signIn(account)
            return "the same credentials signed in to QA from the test runner"
        } catch {
            return "the test runner's sign-in to QA with the same credentials failed too (\(error))"
        }
    }

    func emptyKitchen() throws {
        wait(journey.element(JourneyID.kitchenEmptyHero), "The new account's kitchen does not show its empty hero.")
        try shootBothSchemes("kitchen-empty")
    }

    /// The kitchen leads with the recipe updated last, as spoonjoy.app's does: the soup, seeded after the rice. The rice
    /// is in Your recipes, below the first screen on the iPhone and the open Duo, where the lazy list has not made its
    /// row, so waiting for it failed every iPhone and Duo capture after #507 (Journeys run 49925730935).
    func kitchen() throws {
        journey.openLink(try link("kitchen"))
        wait(
            journey.element(JourneyID.kitchenRecipe, labelContaining: Self.soupTitle),
            "The kitchen does not lead with \(Self.soupTitle), the recipe updated last."
        )
        try shootBothSchemes("kitchen")
    }

    /// My Recipes, as the web capture's /my-recipes: both seeded recipes in the index. The index builds every row up front,
    /// so the rice has a row even where it sits below the first screen.
    func recipes() throws {
        journey.openLink(try link("recipes"))
        wait(journey.element(JourneyID.recipesRow, labelContaining: Self.soupTitle), "My Recipes does not list \(Self.soupTitle).")
        wait(journey.element(JourneyID.recipesRow, labelContaining: Self.recipeTitle), "My Recipes does not list \(Self.recipeTitle).")
        try shootBothSchemes("recipes")
    }

    func recipe(_ kitchen: Kitchen) throws {
        journey.openLink(try link("recipes/\(kitchen.recipeID)"))
        wait(journey.element(JourneyID.recipeDetailTitle, labelContaining: Self.recipeTitle), "The recipe page did not open.")
        // One page or two, the row for step 1's rice says what the web's says under it (spoonjoy-apple#818).
        wait(
            label(containing: "\(Self.riceOutputUse), Step output"),
            "The recipe page does not list \(Self.riceOutputUse) as a step output, as the web's does."
        )
        try shootBothSchemes("recipe")
    }

    /// The recipe page with jasmine rice checked: the checked row web and native both draw. Clear progress puts the
    /// page back, so the cook-mode shots start unchecked.
    func recipeChecked(_ kitchen: Kitchen) throws {
        journey.openLink(try link("recipes/\(kitchen.recipeID)"))
        let rice = journey.element(JourneyID.recipeDetailIngredient, labelContainingIgnoringCase: Self.shoppingItem)
        wait(rice, "The recipe page does not list \(Self.shoppingItem).")
        journey.swipeUpUntilHittable(rice)
        rice.tap()
        wait(journey.element(JourneyID.recipeDetailClearProgress), "Checking \(Self.shoppingItem) did not show Clear progress.")
        try shootBothSchemes("recipe-checked")
        // Clear progress sits in the Steps heading, above the row, so a long page may have scrolled it off the top
        // or into the status-bar strip above the navigation bar, where it still reads as hittable but a tap goes to
        // the status bar.
        let clear = journey.element(JourneyID.recipeDetailClearProgress)
        journey.scrollClearOfBars(clear)
        clear.tap()
        XCTAssertTrue(
            clear.waitForNonExistence(timeout: JourneyApp.interactionTimeout),
            "Clear progress did not clear the check. Screen: \(journey.screen)"
        )
    }

    func shopping() throws {
        journey.openLink(try link("shopping-list"))
        wait(label(containing: Self.shoppingItem), "The shopping list does not show \(Self.shoppingItem).")
        try shootBothSchemes("shopping")
    }

    func cookbooks() throws {
        journey.openLink(try link("cookbooks"))
        wait(journey.element(JourneyID.cookbookShelf), "The Cookbooks shelf did not open.")
        wait(label(containing: Self.cookbookTitle), "The Cookbooks shelf does not show \(Self.cookbookTitle).")
        try shootBothSchemes("cookbooks")
    }

    /// The plan with nothing planned, as the web's shot has it, once the week has been read.
    func plan() throws {
        journey.openLink(try link("plan"))
        wait(journey.element(JourneyID.planRoot), "The Plan page did not open.")
        XCTAssertTrue(
            journey.copy(JourneyCopy.planReading).waitForNonExistence(timeout: JourneyApp.networkTimeout),
            "The Plan page never read its week. Screen: \(journey.screen)"
        )
        try shootBothSchemes("plan")
    }

    func cookbook(_ kitchen: Kitchen) throws {
        journey.openLink(try link("cookbooks/\(kitchen.cookbookID)"))
        wait(journey.element(JourneyID.cookbookDetailHero), "The cookbook page did not open.")
        // At AX5 the hero fills the iPhone's first screen and the lazy list has not made the row yet (Journeys run
        // 42945229333), so swipe to it; at the default size it is already on screen and this does nothing.
        journey.swipeUpUntilHittable(label(containing: Self.recipeTitle))
        wait(label(containing: Self.recipeTitle), "The cookbook page does not list \(Self.recipeTitle).")
        try shootBothSchemes("cookbook")
    }

    func chef(_ kitchen: Kitchen) throws {
        journey.openLink(try link("users/\(kitchen.username)"))
        wait(label(containing: kitchen.username), "The chef page for \(kitchen.username) did not open.")
        // The kitchen's figures, the last of them Kitchen visitors, rest above a bottom tab bar before the page
        // scrolls, at every text size (at AX5 the last one sat under it, Journeys run 44976376606).
        let tabBar = journey.app.tabBars.firstMatch
        let visitors = journey.element(JourneyID.profileKitchenVisitors)
        if tabBar.exists, visitors.exists, tabBar.frame.minY > journey.app.frame.midY {
            XCTAssertLessThanOrEqual(visitors.frame.maxY, tabBar.frame.minY, "Kitchen visitors rests under the tab bar.")
        }
        try shootBothSchemes("chef")
    }

    /// Search for "lemon", as the web capture's /search?q=lemon, once Lemon Herb Rice is among the results. A search
    /// that opens with its words already in (this link, Siri's Search Spoonjoy) shows its results, as the web does: the
    /// keyboard stays down until the field is tapped. Checked after the shots, so a keyboard that rose late is in them.
    func search() throws {
        journey.openLink(try link("search?q=lemon"))
        wait(
            journey.element(JourneyID.searchResult, labelContaining: Self.recipeTitle),
            "Search for lemon does not list \(Self.recipeTitle)."
        )
        try shootBothSchemes("search")
        XCTAssertFalse(
            journey.app.keyboards.firstMatch.exists,
            "Search opened with a query raised the keyboard over its results. Screen: \(journey.screen)"
        )
        // The line naming the query lies clear of every control and reads whole. The system's scope bar floated over it
        // on every device without making room (Parity capture on main 45749984), and the layout audit compares no text
        // with controls, so those shots passed.
        let measured = try LayoutAuditCollector.measure(journey.app)
        let queryLines = measured.elements.filter { $0.role == .text && $0.label == Self.searchResultsLine }.map(\.frame)
        let crossing = measured.elements.filter { element in
            element.role == .interactive && queryLines.contains { element.frame.intersection($0) != nil }
        }
        XCTAssertFalse(queryLines.isEmpty, "Search for lemon has no \"\(Self.searchResultsLine)\" line. Screen: \(journey.screen)")
        XCTAssertEqual(crossing.map { "\($0.type) \"\($0.label)\"" }, [], "Controls lie over \"\(Self.searchResultsLine)\" on Search.")
        XCTAssertTrue(
            measured.drawnText.contains { $0.text.contains(Self.searchResultsLine) },
            "\"\(Self.searchResultsLine)\" can't be read on Search. Read: \(measured.drawnText.map(\.text))"
        )
    }

    /// Everyone's recipes, the web's /recipes: the newest public recipes on QA, so its rows are whoever saved a recipe
    /// last. Its subtitle shows the page is open; its rows are the same kind as My Recipes' and Saved's.
    func everyoneRecipes() throws {
        journey.openLink(try link("everyone-recipes"))
        wait(label(containing: Self.everyoneRecipesLine), "Everyone's recipes did not open.")
        wait(journey.element(JourneyID.recipesRow), "Everyone's recipes lists no recipe.")
        try shootBothSchemes("everyone-recipes")
    }

    /// Saved recipes, the web's /saved-recipes: both recipes, each in one of the kitchen's cookbooks. Everyone's
    /// subtitle goes first, so the rows found are Saved's, not Everyone's, which can list the same recipes.
    func savedRecipes() throws {
        journey.openLink(try link("saved-recipes"))
        XCTAssertTrue(
            label(containing: Self.everyoneRecipesLine).waitForNonExistence(timeout: JourneyApp.networkTimeout),
            "Saved recipes did not replace Everyone's recipes. Screen: \(journey.screen)"
        )
        wait(journey.element(JourneyID.recipesRow, labelContaining: Self.recipeTitle), "Saved recipes does not list \(Self.recipeTitle).")
        wait(journey.element(JourneyID.recipesRow, labelContaining: Self.soupTitle), "Saved recipes does not list \(Self.soupTitle).")
        try shootBothSchemes("saved-recipes")
    }

    /// Chefs, the web's /chefs. The run's new account has no fellow chef, so the page says so; the web's chef has one.
    func chefs() throws {
        journey.openLink(try link("chefs"))
        wait(label(containing: Self.noFellowChefs), "Chefs did not open on the new account's empty kitchen graph.")
        try shootBothSchemes("chefs")
    }

    /// The rice's editor, the web's /recipes/<id>/edit. Nothing is typed, so nothing is saved. No field takes the
    /// keyboard on opening, which would cover the page where the web's has none; checked after the shots, so a keyboard
    /// that rose late is in them.
    func recipeEditor(_ kitchen: Kitchen) throws {
        journey.openLink(try link("recipes/\(kitchen.recipeID)/edit"))
        journey.assertFieldValue(JourneyID.editorTitle, equals: Self.recipeTitle)
        try shootBothSchemes("recipe-edit")
        XCTAssertFalse(
            journey.app.keyboards.firstMatch.exists,
            "The recipe editor opened with the keyboard up. Screen: \(journey.screen)"
        )
    }

    /// Settings, the web's /account/settings, once it shows the account's email, as the web's does.
    func settings() throws {
        journey.openLink(try link("settings"))
        wait(journey.element(JourneyID.settingsProfileEmail), "Settings does not show the account's email.")
        try shootBothSchemes("settings")
    }

    /// Add to list sends the ingredients to Reminders, through the list picker sheet. Web has no sheet here.
    func addToListSheet(_ kitchen: Kitchen) throws {
        journey.openLink(try link("recipes/\(kitchen.recipeID)"))
        journey.tap(JourneyID.recipeDetailActions)
        journey.tap(JourneyID.recipeDetailRemindersSend)
        journey.allowRemindersAccessIfAsked()
        // The picker is a lazy List: at AX5 on iPhone its "new list" field is below the first screen and not made
        // yet (Journeys run 42948350953), so either of its rows proves it opened.
        let picker = journey.app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier IN %@",
            [JourneyID.remindersList, JourneyID.remindersNewListName]
        )).firstMatch
        wait(picker, "The Reminders list picker did not open.")
        try shootBothSchemes("sheet-add-to-list")
    }

    /// Cook mode on the recipe's first step, in whichever form the device gives it: the page, or the open spread.
    func cookStep(_ kitchen: Kitchen) throws {
        let cookLink = try link("recipes/\(kitchen.recipeID)/cook")
        journey.openLink(cookLink)
        wait(cookStepPage, "Cook mode did not open on a step.")
        try shootBothSchemes("cook-step")
        closeAndReopen(cookLink)
    }

    /// Cook mode opened from a link has its own way out on every device, as the web's Close does, and the link opens it
    /// again for the shots after this one. On a portrait iPad it showed neither Close nor Back
    /// (parity-cook-step-ipad-light, After TestFlight run 49925730935).
    private func closeAndReopen(_ cookLink: URL) {
        let close = journey.app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier IN %@",
            [JourneyID.cookClose, JourneyID.cookSpreadClose]
        )).firstMatch
        XCTAssertTrue(
            close.waitForExistence(timeout: JourneyApp.interactionTimeout) && close.isHittable,
            "Cook mode opened from a link shows no Close. Screen: \(journey.screen)"
        )
        close.tap()
        XCTAssertTrue(
            cookStepPage.waitForNonExistence(timeout: JourneyApp.interactionTimeout),
            "Close did not leave cook mode. Screen: \(journey.screen)"
        )
        journey.openLink(cookLink)
        wait(cookStepPage, "The link did not open cook mode again.")
    }

    private var cookStepPage: XCUIElement {
        journey.app.descendants(matching: .any).matching(NSPredicate(
            format: "identifier IN %@",
            [JourneyID.cookStepText, JourneyID.cookSpreadStepPage, JourneyID.cookTabletopStep]
        )).firstMatch
    }

    /// The cook journey both apps walk on matched screens (spoonjoy-v2's parity.desktop.journey.ts walks it on the web):
    /// check both of step 1's ingredients, which starts the step's timer after a moment; turn to step 2; turn back to
    /// step 1, where both are still checked and the timer still runs. Shot as cook-checked, cook-next and cook-back,
    /// upright only. Run after `cookStep`, on its page.
    func cookJourney() throws {
        let rice = journey.element(JourneyID.cookIngredient, labelContainingIgnoringCase: "jasmine rice")
        wait(rice, "Cook mode does not list the jasmine rice.")
        journey.swipeUpUntilHittable(rice)
        rice.tap()
        let stock = journey.element(JourneyID.cookIngredient, labelContainingIgnoringCase: "chicken stock")
        wait(stock, "Cook mode does not list the chicken stock.")
        journey.swipeUpUntilHittable(stock)
        stock.tap()
        wait(journey.element(JourneyID.cookTimerRunning), "Checking both of step 1's ingredients did not start its timer.")
        try shootPortraitSchemes("cook-checked")

        turnCookPage()
        wait(
            journey.element(JourneyID.cookStepText, labelContaining: Self.riceSteps[1].description),
            "Cook mode did not turn to step 2."
        )
        try shootPortraitSchemes("cook-next")

        turnCookPageBack()
        wait(
            journey.element(JourneyID.cookStepText, labelContaining: Self.riceSteps[0].description),
            "Cook mode did not turn back to step 1."
        )
        wait(journey.element(JourneyID.cookTimerRunning), "Step 1's timer stopped when cook mode turned to step 2 and back.")
        wait(
            journey.element(JourneyID.cookIngredient, labelContainingIgnoringCase: "jasmine rice"),
            "Step 1 lost its ingredients on the way back."
        )
        try shootPortraitSchemes("cook-back")
    }

    /// Cook mode's last step with Finish cooking in view (#276). A regular-width screen also shows the dock's Mark step;
    /// a compact iPhone has no dock, so Finish cooking at the end of the last page is how a cook marks it done.
    /// Run after `cookStep`.
    func cookFinish() throws {
        // Only the page on screen carries the step-text identifier; a neighbouring page's preview does not. The open
        // Duo's spread gives its step text no identifier, so there the last step is its right page showing that text
        // (Duo journeys failed on cook.step.text in After TestFlight run 51053517979).
        let lastInstruction = Self.riceSteps.last?.description ?? ""
        let lastStep = onCookSpread
            ? journey.element(JourneyID.cookSpreadStepPage, descendantLabelContaining: lastInstruction)
            : journey.element(JourneyID.cookStepText, labelContaining: lastInstruction)
        // The rice has three steps: two turns from the first.
        turnCookPage()
        turnCookPage()
        wait(lastStep, "Cook mode did not turn to the last step.")
        let finish = journey.element(JourneyID.cookFinish)
        wait(finish, "The last step has no Finish cooking.")
        // In the current step's "For this step" card, the open Duo's spread included: a match anywhere else on screen,
        // such as a neighbouring page, would pass without the last step listing it.
        wait(
            journey.element(JourneyID.cookStepCard, descendantLabelContaining: Self.riceOutputUse),
            "The last step's card does not list \(Self.riceOutputUse), as the web's does."
        )
        journey.swipeUpUntilHittable(finish)
        XCTAssertTrue(finish.isHittable, "Finish cooking cannot be reached on the last step. Screen: \(journey.screen)")
        try shootBothSchemes("cook-finish")
    }

    /// Turns cook mode to the next step: the dock's or the spread's Next where there is one, a swipe on a compact page.
    private func turnCookPage() {
        let dockNext = journey.element(JourneyID.cookDockNext)
        let spreadNext = journey.element(JourneyID.cookSpreadNext)
        let page = currentStepMarker
        let before = page.label
        if dockNext.exists {
            dockNext.tap()
        } else if spreadNext.exists {
            spreadNext.tap()
        } else {
            journey.element(JourneyID.cookPage).swipeLeft()
        }
        let turned = NSPredicate { _, _ in page.exists && page.label != before }
        _ = XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: turned, object: nil)], timeout: JourneyApp.interactionTimeout)
    }

    /// Turns cook mode back a step: the dock's or the spread's Back where there is one, a swipe on a compact page.
    private func turnCookPageBack() {
        let dockPrevious = journey.element(JourneyID.cookDockPrevious)
        let spreadBack = journey.element(JourneyID.cookSpreadBack)
        let page = currentStepMarker
        let before = page.label
        if dockPrevious.exists {
            dockPrevious.tap()
        } else if spreadBack.exists {
            spreadBack.tap()
        } else {
            journey.element(JourneyID.cookPage).swipeRight()
        }
        let turned = NSPredicate { _, _ in page.exists && page.label != before }
        _ = XCTWaiter().wait(for: [XCTNSPredicateExpectation(predicate: turned, object: nil)], timeout: JourneyApp.interactionTimeout)
    }

    /// What changes when cook mode turns a page: on a single page, the step's text; on the open Duo's spread, which gives
    /// its step text no identifier, the running head of its right page ("Step 2 of 3"). A single page's header line has
    /// the same identifier, so the running head counts only inside the spread.
    private var currentStepMarker: XCUIElement {
        onCookSpread
            ? journey.element(JourneyID.cookSpreadStepPage).descendants(matching: .any)
                .matching(identifier: JourneyID.cookStepMeta).firstMatch
            : journey.element(JourneyID.cookStepText)
    }

    /// The open Duo lays cook mode out as a spread, whose right page is `cookSpread.stepPage`; every other layout is a
    /// single page.
    private var onCookSpread: Bool {
        journey.element(JourneyID.cookSpreadStepPage).exists
    }

    /// On the iPad, the soup opened in a window of its own from its Kitchen row's menu: the second scene. Shot of the
    /// whole screen, upright only. Other devices have no such menu item here, so this does nothing there. The soup,
    /// because after cook mode the rice is the Kitchen's hero, which has no menu.
    func secondWindow(_ kitchen: Kitchen) throws {
        guard device == "ipad" else { return }
        journey.openLink(try link("kitchen"))
        let row = journey.element(JourneyID.kitchenRecipe, labelContaining: Self.soupTitle)
        // At AX5 the hero pushes the index below the first screen, and the row isn't in the tree until the page scrolls
        // to it: Journeys 44940158906 on the iPad showed the page at 0% of 2 with no soup row. Scroll first, then wait.
        if !row.waitForExistence(timeout: JourneyApp.interactionTimeout) {
            journey.swipeUpUntilHittable(row)
        }
        wait(row, "The kitchen does not list \(Self.soupTitle).")
        journey.swipeUpUntilHittable(row)
        row.press(forDuration: 1.2)
        let openInNewWindow = journey.copy(JourneyCopy.openInNewWindow)
        XCTAssertTrue(
            openInNewWindow.waitForExistence(timeout: JourneyApp.interactionTimeout),
            "The Kitchen row's menu has no Open in New Window on the iPad. Screen: \(journey.screen)"
        )
        openInNewWindow.tap()
        wait(journey.element(JourneyID.recipeDetailTitle, labelContaining: Self.soupTitle), "The new window is not the soup.")
        try shootPortraitSchemes("second-window")
        // A window the system has put behind the new one may stop reporting itself, so only the soup's own window is
        // required; the count goes in the failure message of the assertion above if that fails.
        let windows = journey.windowProbes
        XCTAssertTrue(
            windows.contains { $0.contains(kitchen.soupID) },
            "No window reports the soup's recipe page: \(windows). Screen: \(journey.screen)"
        )
    }

    /// The rice with nobody signed in: its page, whose sign-in line stands in for what an account does, then cook mode,
    /// then the sign-in screen's row back to that cook.
    func guestPages(_ kitchen: Kitchen, on journey: JourneyApp) throws {
        journey.openLink(try link("recipes/\(kitchen.recipeID)"))
        wait(journey.element(JourneyID.guestSignIn), "The link did not open the recipe with nobody signed in.")
        try shootBothSchemes("guest-recipe")
        journey.tap(JourneyID.recipeDetailCook)
        wait(journey.element(JourneyID.cookStepText), "Cook did not open cook mode with nobody signed in.")
        let rice = journey.element(JourneyID.cookIngredient, labelContainingIgnoringCase: Self.shoppingItem)
        wait(rice, "Cook mode does not list \(Self.shoppingItem).")
        journey.swipeUpUntilHittable(rice)
        rice.tap()
        try shootPortraitSchemes("guest-cook")
        journey.openLink(try link("shopping-list"))
        wait(journey.element(JourneyID.signedOutContinueCooking), "The sign-in screen does not offer the unfinished cook.")
        try shootPortraitSchemes("guest-continue")
    }

    private func link(_ path: String) throws -> URL {
        try XCTUnwrap(URL(string: "spoonjoy://\(path)"))
    }

    private func label(containing text: String) -> XCUIElement {
        journey.app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] %@", text)).firstMatch
    }

    private func wait(_ element: XCUIElement, _ message: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertTrue(
            element.waitForExistence(timeout: JourneyApp.networkTimeout),
            "\(message) Screen: \(journey.screen)",
            file: file,
            line: line
        )
    }

    private static let riceSteps = [
        RecipeStepDraft(
            stepNum: 1,
            stepTitle: "Cook the rice",
            description: "Simmer rice in stock until tender.",
            duration: 15,
            ingredients: [
                RecipeIngredientDraft(quantity: 1, unit: "cup", name: "jasmine rice"),
                RecipeIngredientDraft(quantity: 2, unit: "cup", name: "chicken stock")
            ],
            outputStepNums: []
        ),
        RecipeStepDraft(
            stepNum: 2,
            stepTitle: "Make the dressing",
            description: "Whisk lemon juice, zest and herbs.",
            duration: nil,
            ingredients: [
                RecipeIngredientDraft(quantity: 1, unit: "whole", name: "lemon"),
                RecipeIngredientDraft(quantity: 0.25, unit: "cup", name: "parsley")
            ],
            outputStepNums: []
        ),
        RecipeStepDraft(
            stepNum: 3,
            stepTitle: "Combine",
            description: "Fold the dressing through the cooked rice.",
            duration: nil,
            ingredients: [],
            outputStepNums: [1]
        )
    ]

    private static let soupSteps = [
        RecipeStepDraft(
            stepNum: 1,
            stepTitle: "Roast",
            description: "Roast tomatoes and garlic until blistered.",
            duration: nil,
            ingredients: [
                RecipeIngredientDraft(quantity: 6, unit: "whole", name: "tomato"),
                RecipeIngredientDraft(quantity: 4, unit: "clove", name: "garlic")
            ],
            outputStepNums: []
        ),
        RecipeStepDraft(
            stepNum: 2,
            stepTitle: "Blend",
            description: "Blend with stock until smooth.",
            duration: nil,
            ingredients: [RecipeIngredientDraft(quantity: 2, unit: "cup", name: "vegetable stock")],
            outputStepNums: []
        )
    ]
}
