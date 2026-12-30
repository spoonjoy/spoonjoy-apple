import AuthenticationServices
import Foundation
import Testing
@testable import SpoonjoyCore
@testable import SpoonjoyAppAuth

@MainActor
// Serialized: the tests post app-wide notifications that every live sign-in in the process observes.
@Suite("Web authentication session adapter contract", .serialized)
struct WebAuthenticationSessionAdapterContract {
    @Test("the system session wrapper passes prefersEphemeralWebBrowserSession straight to ASWebAuthenticationSession")
    func systemSessionPassesEphemeralThrough() {
        let url = URL(string: "https://spoonjoy.app/oauth/authorize?state=s")!
        let callback = ASWebAuthenticationSession.Callback.https(host: "spoonjoy.app", path: "/oauth/callback")
        let raw = ASWebAuthenticationSession(url: url, callback: callback) { _, _ in }
        let provider = ProbePresentationContextProvider()
        let wrapped = SpoonjoySystemWebAuthenticationSession(session: raw, presentationContextProvider: provider)
        raw.prefersEphemeralWebBrowserSession = true
        wrapped.prefersEphemeralWebBrowserSession = false
        #expect(raw.prefersEphemeralWebBrowserSession == false)
        #expect(wrapped.prefersEphemeralWebBrowserSession == false)
    }

    /// One browser sign-in sheet as NativeBrowserOAuthSignIn drives it, over a fake system session.
    @MainActor
    private final class SheetProbe {
        let factory = FakeSessionFactory()
        var presented: ObjectIdentifier?
        var appActive = true
        var events: [String] = []
        var sheet: SpoonjoyBrowserOAuthWebSession!

        init() {
            factory.onStart = { [unowned self] in self.events.append("start") }
            sheet = SpoonjoyBrowserOAuthWebSession(
                authorizationURL: URL(string: "https://spoonjoy.app/oauth/authorize?state=s")!,
                session: SpoonjoyWebAuthenticationSession(
                    callbackURL: URL(string: "https://spoonjoy.app/oauth/callback")!,
                    sessionFactory: factory.makeSession,
                    callbackHandler: { _ in }
                ),
                systemUIWatch: SpoonjoySystemUIWatch(
                    appIsActive: { [unowned self] in self.appActive },
                    presentedUI: { [unowned self] _ in
                        self.events.append("sample")
                        return self.presented
                    }
                )
            )
        }
    }

    @Test("the sheet takes its presented-view-controller baseline before the system session starts, non-ephemeral")
    func sheetBaselineBeforeStart() {
        let probe = SheetProbe()
        let host = NSObject()
        probe.presented = ObjectIdentifier(host)
        #expect(probe.sheet.start())
        #expect(probe.events == ["sample", "start"])
        #expect(probe.sheet.systemUIWatch.presentedAtStart == ObjectIdentifier(host))
        #expect(probe.factory.sessions.allSatisfy { !$0.prefersEphemeralWebBrowserSession })
        // The same view controller still presented at the cancel is not a new one.
        #expect(!probe.sheet.presentedViewController)
        #expect(!probe.sheet.systemUIAppeared)
        withExtendedLifetime(host) {}
    }

    @Test("the sheet sees each shown signal: inactive at start, resign active, a macOS sheet or key change")
    func sheetObservesShownSignals() async {
        let inactive = SheetProbe()
        inactive.appActive = false
        #expect(inactive.sheet.start())
        #expect(inactive.sheet.systemUIAppeared)

        for name in [NSApplication.willResignActiveNotification, NSWindow.willBeginSheetNotification, NSWindow.didResignKeyNotification] {
            let probe = SheetProbe()
            #expect(probe.sheet.start())
            #expect(!probe.sheet.systemUIAppeared)
            let systemSheet = NSObject()
            probe.presented = ObjectIdentifier(systemSheet)
            NotificationCenter.default.post(name: name, object: nil)
            await Task.yield()
            probe.presented = nil
            #expect(probe.sheet.systemUIAppeared, Comment(rawValue: name.rawValue))
            // Seen while the signal fired, so latched although it is gone by the cancel.
            #expect(probe.sheet.presentedViewController, Comment(rawValue: name.rawValue))
            withExtendedLifetime(systemSheet) {}
        }
    }

    @Test("system session keeps its presentation provider alive until start")
    func systemSessionKeepsItsPresentationProviderAliveUntilStart() throws {
        let url = URL(string: "https://spoonjoy.app/oauth/authorize?state=s")!
        let callback = ASWebAuthenticationSession.Callback.https(host: "spoonjoy.app", path: "/oauth/callback")

        // The bug: ASWebAuthenticationSession holds its provider weakly, so a provider that only
        // a local variable owned is gone once that scope ends, and start() returns false.
        let bare = ASWebAuthenticationSession(url: url, callback: callback) { _, _ in }
        do {
            let provider = ProbePresentationContextProvider()
            bare.presentationContextProvider = provider
        }
        #expect(bare.presentationContextProvider == nil)

        // The fix: the wrapper owns the provider, so it is still attached after the factory's scope ends.
        let wrapped: SpoonjoySystemWebAuthenticationSession
        do {
            let provider = ProbePresentationContextProvider()
            wrapped = SpoonjoySystemWebAuthenticationSession(
                session: ASWebAuthenticationSession(url: url, callback: callback) { _, _ in },
                presentationContextProvider: provider
            )
        }
        #expect(wrapped.attachedPresentationContextProvider != nil)
    }

    @Test("adapter configures exact HTTPS callback forwards callback and cancels")
    func adapterConfiguresExactHTTPSCallbackForwardsCallbackAndCancels() throws {
        let factory = FakeSessionFactory()
        var forwardedCallbacks: [URL] = []
        let adapter = SpoonjoyWebAuthenticationSession(
            callbackURL: URL(string: "https://spoonjoy.app/oauth/callback")!,
            sessionFactory: factory.makeSession,
            callbackHandler: { callbackURL in
                forwardedCallbacks.append(callbackURL)
            },
            cancellationHandler: { _ in
                Issue.record("Successful callback must not invoke cancellation handler")
            }
        )
        let authorizationURL = URL(string: "https://spoonjoy.app/oauth/authorize?client_id=cm_native_spoonjoy&state=state_123")!
        #expect(try adapter.start(authorizationURL: authorizationURL))
        #expect(factory.requests == [
            FakeSessionRequest(
                authorizationURL: authorizationURL,
                callback: .https(host: "spoonjoy.app", path: "/oauth/callback")
            )
        ])
        let session = try #require(factory.sessions.first)
        #expect(session.prefersEphemeralWebBrowserSession == false)
        #expect(session.startCount == 1)

        let callbackURL = URL(string: "https://spoonjoy.app/oauth/callback?code=oac_code&state=state_123")!
        factory.complete(with: callbackURL)
        #expect(forwardedCallbacks == [callbackURL])

        adapter.cancel()
        #expect(session.cancelCount == 1)
    }

    @Test("adapter clears active session when system start fails")
    func adapterClearsActiveSessionWhenSystemStartFails() throws {
        let factory = FakeSessionFactory(startResult: false)
        let adapter = SpoonjoyWebAuthenticationSession(
            callbackURL: URL(string: "https://spoonjoy.app/oauth/callback")!,
            sessionFactory: factory.makeSession,
            callbackHandler: { _ in },
            cancellationHandler: { _ in
                Issue.record("A start failure must not be reported as user cancellation")
            }
        )
        let authorizationURL = URL(string: "https://spoonjoy.app/oauth/authorize?client_id=cm_native_spoonjoy&state=state_123")!
        #expect(try !adapter.start(authorizationURL: authorizationURL))
        let session = try #require(factory.sessions.first)
        #expect(session.startCount == 1)

        adapter.cancel()
        #expect(session.cancelCount == 0)
    }

    @Test("adapter reports system cancellation without forwarding a callback")
    func adapterReportsSystemCancellationWithoutForwardingCallback() throws {
        let factory = FakeSessionFactory()
        var forwardedCallbacks: [URL] = []
        var cancellations = 0
        let adapter = SpoonjoyWebAuthenticationSession(
            callbackURL: URL(string: "https://spoonjoy.app/oauth/callback")!,
            sessionFactory: factory.makeSession,
            callbackHandler: { callbackURL in
                forwardedCallbacks.append(callbackURL)
            },
            cancellationHandler: { error in
                cancellations += 1
                #expect(error != nil)
            }
        )
        let authorizationURL = URL(string: "https://spoonjoy.app/oauth/authorize?client_id=cm_native_spoonjoy&state=state_123")!
        #expect(try adapter.start(authorizationURL: authorizationURL))
        factory.complete(with: nil, error: TestAuthenticationError.canceled)

        #expect(forwardedCallbacks.isEmpty)
        #expect(cancellations == 1)
    }
}

private enum TestAuthenticationError: Error {
    case canceled
}

private struct FakeSessionRequest: Equatable {
    let authorizationURL: URL
    let callback: SpoonjoyWebAuthenticationCallback
}

@MainActor
private final class FakeSessionFactory {
    private(set) var requests: [FakeSessionRequest] = []
    private(set) var sessions: [FakeWebAuthenticationSession] = []
    private var completionHandler: (@MainActor (URL?, Error?) -> Void)?
    private let startResult: Bool
    var onStart: (@MainActor () -> Void)?

    init(startResult: Bool = true) {
        self.startResult = startResult
    }

    func makeSession(
        authorizationURL: URL,
        callback: SpoonjoyWebAuthenticationCallback,
        completionHandler: @escaping @MainActor (URL?, Error?) -> Void
    ) -> any SpoonjoyWebAuthenticationSessionProtocol {
        requests.append(FakeSessionRequest(authorizationURL: authorizationURL, callback: callback))
        self.completionHandler = completionHandler
        let session = FakeWebAuthenticationSession(startResult: startResult)
        session.onStart = onStart
        sessions.append(session)
        return session
    }

    func complete(with url: URL?, error: Error? = nil) {
        completionHandler?(url, error)
    }
}

@MainActor
private final class FakeWebAuthenticationSession: SpoonjoyWebAuthenticationSessionProtocol {
    /// Starts true, so a test sees whether the adapter set it.
    var prefersEphemeralWebBrowserSession = true
    private(set) var startCount = 0
    private(set) var cancelCount = 0
    private let startResult: Bool

    var onStart: (@MainActor () -> Void)?

    init(startResult: Bool = true) {
        self.startResult = startResult
    }

    func start() -> Bool {
        startCount += 1
        onStart?()
        return startResult
    }

    func cancel() {
        cancelCount += 1
    }
}


final class ProbePresentationContextProvider: NSObject, ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        ASPresentationAnchor()
    }
}
