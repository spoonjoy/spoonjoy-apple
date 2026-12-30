
/// Added by the throwaway probe for spoonjoy-apple#908: other ways to the Search crash of #654.
extension DuoFoldKeepsWorkJourney {
    /// Opened straight after typing, before results are waited for; shut; caret put back; opened a second time.
    func testProbeAOpensWhileSearchLoadsJourney() async throws {
        let journey = try await signedInOnTheClosedDuo(try JourneyAccounts.account(3))
        journey.openSearch()
        journey.search(for: "bread")
        try DuoHinge.set(.open)
        try capture("probe-a-1-opened-while-loading")
        assertStillRunning(journey, after: "opening the Duo straight after typing")
        try DuoHinge.set(.closed)
        try capture("probe-a-2-shut")
        assertStillRunning(journey, after: "shutting the Duo")
        journey.app.searchFields.firstMatch.tap()
        assertSearchHasTheCaret(journey)
        try DuoHinge.set(.open)
        try capture("probe-a-3-opened-again")
        assertStillRunning(journey, after: "opening the Duo a second time with the caret in Search")
    }

    /// Half opened with the caret in Search, then opened the rest of the way.
    func testProbeBHalfOpensFromSearchJourney() async throws {
        let journey = try await signedInOnTheClosedDuo(try JourneyAccounts.account(3))
        journey.openSearch()
        journey.app.searchFields.firstMatch.tap()
        assertSearchHasTheCaret(journey)
        try DuoHinge.set(.half)
        try capture("probe-b-1-half-open")
        assertStillRunning(journey, after: "half opening the Duo with the caret in Search")
        try DuoHinge.set(.open)
        try capture("probe-b-2-open")
        assertStillRunning(journey, after: "opening the Duo the rest of the way")
    }

    /// Search is used on the open Duo, which is then turned and shut with the caret still in the field.
    func testProbeCTurnsAndShutsFromSearchJourney() async throws {
        let journey = try await signedInOnTheClosedDuo(try JourneyAccounts.account(3))
        try DuoHinge.set(.open)
        journey.openSearch()
        journey.app.searchFields.firstMatch.tap()
        assertSearchHasTheCaret(journey)
        try capture("probe-c-1-open")
        try DuoHinge.rotateRight()
        try capture("probe-c-2-turned")
        assertStillRunning(journey, after: "turning the open Duo with the caret in Search")
        try DuoHinge.set(.closed)
        try capture("probe-c-3-shut")
        assertStillRunning(journey, after: "shutting the Duo with the caret in Search")
    }
}
