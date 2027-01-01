import Darwin
import Foundation
import WebKit

@MainActor
final class DisneySessionController: NSObject, ObservableObject {
    @Published private(set) var isSignedIn = false
    @Published private(set) var loginRequired = false
    @Published private(set) var detectedPasses: [MagicKeyPass] = []
    @Published private(set) var lastPageURL: String = DisneyURLs.selectParty.absoluteString
    @Published private(set) var syncStatus = "Waiting for Disney session"
    @Published private(set) var lastCaptureError: String?
    @Published private(set) var captureDiagnostics = "No scan yet"
    @Published private(set) var webViewEpoch = 0
    @Published private(set) var lastAvailabilityDiagnostic: AvailabilityDiagnostic?
    /// Set by AppModel so Quick Book and web-process failures land in the copied debug log.
    var diagnosticHandler: ((String) -> Void)?
    /// Incremented when a Disney web view's content process dies. Reset tests read this.
    private(set) var processTerminationCount = 0

    let liveWebViews: Bool
    /// Test seam: return party calendars without touching WebKit or Disney.
    var availabilityFetchOverride: (([MagicKeyPass], String, String) async throws -> [PassCalendar])?
    /// Test seam: replace the WebKit data-store wipe with a fake.
    var dataStoreResetter: DisneyDataStoreResetting = LiveDisneyDataStore()
    /// Counts web views retired before a reset wipe. Tests read this.
    private(set) var retiredWebViewCount = 0
    private var storedSessionWebView: WKWebView?
    private var storedBrowserWebView: WKWebView?
    private var sessionLoadContinuation: CheckedContinuation<Void, Never>?
    private var browserLoadContinuation: CheckedContinuation<Void, Never>?
    private var browserIsVisible = false
    private var captureGeneration = 0
    private var acceptsPassCapture = true
    private var browserAutomaticLoads = 0
    private var browserProcessReloads = 0
    private var browserLoadInFlight = false
    private var quickBookInFlight = false
    private var quickBookGeneration = 0
    /// After a reset, the browser must open the Disney login page, not select-party.
    private(set) var expectsFreshSignIn = false
    private var browserCaptureScheduled = false
    private var webViewsSuspended = false
    private var resetPlaceholderWebView: WKWebView?
    private var sessionContentController: WKUserContentController?
    private var browserContentController: WKUserContentController?

    var sessionWebView: WKWebView {
        if let storedSessionWebView { return storedSessionWebView }
        if webViewsSuspended { return resetPlaceholder() }
        let webView = Self.makeWebView(handler: self)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        storedSessionWebView = webView
        sessionContentController = webView.configuration.userContentController
        return webView
    }

    var browserWebView: WKWebView {
        if let storedBrowserWebView { return storedBrowserWebView }
        if webViewsSuspended { return resetPlaceholder() }
        let webView = Self.makeWebView(handler: self)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        storedBrowserWebView = webView
        browserContentController = webView.configuration.userContentController
        return webView
    }

    private func resetPlaceholder() -> WKWebView {
        if let resetPlaceholderWebView { return resetPlaceholderWebView }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.isOpaque = false
        webView.backgroundColor = .clear
        resetPlaceholderWebView = webView
        return webView
    }

    init(liveWebViews: Bool = true) {
        self.liveWebViews = liveWebViews
        super.init()
        if liveWebViews {
            _ = sessionWebView
            _ = browserWebView
        }
    }

    func prepareSession() {
        guard liveWebViews else { return }
        // The visible browser already holds the reservation page. Loading the
        // same SPA in the hidden view doubles memory and can kill both pages.
        if browserIsVisible { return }
        if sessionWebView.url == nil && !sessionWebView.isLoading {
            sessionWebView.load(URLRequest(url: DisneyURLs.selectParty))
        }
    }

    func setBrowserVisible(_ visible: Bool) {
        browserIsVisible = visible
        if visible {
            browserAutomaticLoads = 0
        }
    }

    func noteNavigation(url: String?) {
        if let url, !url.isEmpty {
            lastPageURL = url
        }
    }

    /// Loads the reservation page only when the browser has no Disney document yet.
    /// Never reloads a page that is already open or still loading, and never used
    /// as a side effect of login, cookie, pass, or calendar capture.
    func ensureBrowserReady() {
        guard liveWebViews else { return }
        let target = expectsFreshSignIn || loginRequired ? DisneyURLs.login : DisneyURLs.selectParty
        guard BrowserNavigationPolicy.shouldStartAutomaticLoad(
            currentURL: browserWebView.url,
            targetURL: target,
            isLoading: browserWebView.isLoading || browserLoadInFlight,
            attempts: browserAutomaticLoads
        ) else { return }
        browserAutomaticLoads += 1
        browserLoadInFlight = true
        browserWebView.load(URLRequest(url: target, cachePolicy: .reloadIgnoringLocalCacheData))
    }

    /// Waits until the visible Disney document has finished loading and the SPA
    /// has had a moment to render. Does not navigate.
    func waitUntilBrowserSettled() async {
        guard liveWebViews else { return }
        await waitForBrowserDocument()
        for _ in 0..<12 {
            if !browserWebView.isLoading { break }
            try? await Task.sleep(nanoseconds: 250_000_000)
        }
        try? await Task.sleep(nanoseconds: 600_000_000)
        if !browserWebView.isLoading {
            browserLoadInFlight = false
        }
    }

    /// Wipes Disney cookies, local storage, caches, and databases, then resets the
    /// in-memory session so the next sign-in starts fresh.
    func clearWebsiteDataAndReset() async {
        captureGeneration += 1
        acceptsPassCapture = false
        detectedPasses = []
        isSignedIn = false
        loginRequired = true
        lastCaptureError = nil
        lastPageURL = DisneyURLs.login.absoluteString
        lastAvailabilityDiagnostic = nil
        captureDiagnostics = "Session cleared"
        syncStatus = "Sign in to sync passes"
        expectsFreshSignIn = true
        cancelQuickBook()

        // Offline tests inject a fake resetter. Without one, they must not touch
        // the process-wide WebKit store.
        let usesFakeResetter = !(dataStoreResetter is LiveDisneyDataStore)
        guard liveWebViews || usesFakeResetter else {
            acceptsPassCapture = true
            return
        }

        let cookiesBefore = await dataStoreResetter.disneyCookieCount()
        diagnosticHandler?("Reset · Disney cookies before wipe · \(cookiesBefore)")

        if liveWebViews {
            // Tear down on the main actor before any store wipe. A store removal
            // while a web view, delegate, or message handler is still attached
            // can terminate the app.
            webViewsSuspended = true
            let retiring = [storedSessionWebView, storedBrowserWebView, resetPlaceholderWebView].compactMap { $0 }
            retiredWebViewCount += retiring.count
            diagnosticHandler?("Reset · stopping \(retiring.count) web views · memory \(ProcessMemory.footprintMB()) MB")
            tearDownWebViews()
            resetPlaceholderWebView = nil
            webViewEpoch += 1
            await Task.yield()
            try? await Task.sleep(nanoseconds: 500_000_000)
            retiring.forEach { webView in
                webView.stopLoading()
                webView.removeFromSuperview()
            }
        } else {
            retiredWebViewCount += 2
        }

        let previousIdentifier = dataStoreResetter.currentIdentifier
        // Always wipe the default store and the identified store the Disney
        // web views used. An upgrade can still be signed in on the default store.
        if dataStoreResetter.wipesDefaultStore {
            await dataStoreResetter.wipeDefaultStore()
        }
        if let previousIdentifier {
            await dataStoreResetter.wipeIdentifiedStore(previousIdentifier)
        }
        clearAppCookieState()
        if liveWebViews {
            DisneyWebsiteData.releaseRetainedStore()
        }
        if let previousIdentifier {
            await dataStoreResetter.removeIdentifiedStore(previousIdentifier)
        }
        _ = dataStoreResetter.adoptNewStore()
        let cookiesAfter = await dataStoreResetter.disneyCookieCount()
        diagnosticHandler?("Reset · cookies after wipe · \(cookiesAfter)")
        diagnosticHandler?("Reset · client token cache cleared")

        if liveWebViews {
            try? await Task.sleep(nanoseconds: 350_000_000)
            webViewsSuspended = false
            recreateWebViews()
            browserAutomaticLoads = 0
            browserProcessReloads = 0
            browserLoadInFlight = false
            quickBookInFlight = false
            // Only the hidden session page loads now. The visible browser loads
            // when the user opens sign-in, so two SPAs do not start together.
            sessionWebView.load(URLRequest(url: DisneyURLs.login, cachePolicy: .reloadIgnoringLocalCacheData))
            browserWebView.load(URLRequest(url: DisneyURLs.login, cachePolicy: .reloadIgnoringLocalCacheData))
            diagnosticHandler?("Reset · web stack relaunched · memory \(ProcessMemory.footprintMB()) MB")
        }
        acceptsPassCapture = true
    }

    private func clearAppCookieState() {
        if let cookies = HTTPCookieStorage.shared.cookies {
            for cookie in cookies {
                HTTPCookieStorage.shared.deleteCookie(cookie)
            }
        }
        HTTPCookieStorage.shared.removeCookies(since: .distantPast)
        URLCache.shared.removeAllCachedResponses()
        URLCache.shared.diskCapacity = URLCache.shared.diskCapacity
        let credentials = URLCredentialStorage.shared
        for (space, values) in credentials.allCredentials {
            for credential in values.values {
                credentials.remove(credential, for: space)
            }
        }
        SignedInAvailabilityClient.shared.clearCachedSession()
        PublicCalendarClient.shared.clearMemoryCache()
    }

    /// Stops an in-flight Quick Book so a late jump cannot reopen the sheet.
    func cancelQuickBook() {
        quickBookGeneration += 1
        quickBookInFlight = false
    }

    private func tearDownWebViews() {
        resumeSessionLoad()
        resumeBrowserLoad()
        retire(storedSessionWebView)
        retire(storedBrowserWebView)
        retire(resetPlaceholderWebView)
        storedSessionWebView = nil
        storedBrowserWebView = nil
    }

    private func retire(_ webView: WKWebView?) {
        guard let webView else { return }
        webView.stopLoading()
        let controller: WKUserContentController?
        if webView === storedSessionWebView {
            controller = sessionContentController
        } else if webView === storedBrowserWebView {
            controller = browserContentController
        } else {
            controller = webView.configuration.userContentController
        }
        controller?.removeScriptMessageHandler(forName: "mkcCapture")
        controller?.removeAllUserScripts()
        webView.navigationDelegate = nil
        webView.uiDelegate = nil
        webView.removeFromSuperview()
        if webView === storedSessionWebView { sessionContentController = nil }
        if webView === storedBrowserWebView { browserContentController = nil }
    }

    /// Test seam: plant a cookie in the active Disney data store.
    func setCookieForTesting(_ cookie: HTTPCookie) async {
        await dataStoreResetter.setCookie(cookie)
    }

    func cookieNamesForTesting() async -> [String] {
        await dataStoreResetter.cookieNames()
    }

    private func recreateWebViews() {
        _ = sessionWebView
        _ = browserWebView
        webViewEpoch += 1
    }

    /// Test seam: mark the session signed in without a live web view.
    func markSignedInForTesting() {
        isSignedIn = true
        loginRequired = false
    }

    func reloadBrowser() {
        guard liveWebViews else { return }
        // Reload must recover a blank or crashed page, including when the
        // previous load flag is stuck after a content-process termination.
        browserProcessReloads = 0
        browserLoadInFlight = true
        browserWebView.stopLoading()
        browserWebView.load(URLRequest(url: DisneyURLs.selectParty, cachePolicy: .reloadIgnoringLocalCacheData))
    }

    func refreshPartyDetection() async {
        guard liveWebViews else { return }
        // While Quick Book is driving the visible page, a background scan must
        // not evaluate scripts that race the party selection.
        if quickBookInFlight { return }
        syncStatus = "Scanning page..."
        if browserIsVisible, browserWebView.url != nil {
            await scan(browserWebView)
            return
        }
        if loginRequired || expectsFreshSignIn {
            // Reloading select-party here signs a leftover Disney session back in.
            let onLogin = sessionWebView.url?.path.contains("/login") == true
            if !onLogin && !sessionWebView.isLoading {
                sessionWebView.load(URLRequest(url: DisneyURLs.login, cachePolicy: .reloadIgnoringLocalCacheData))
            }
            await waitForSessionDocument()
            await scan(sessionWebView)
            return
        }
        if sessionWebView.url == nil {
            if !sessionWebView.isLoading {
                sessionWebView.load(URLRequest(url: DisneyURLs.selectParty))
            }
            await waitForSessionDocument()
        }
        await scan(sessionWebView)
    }

    func captureVisibleBrowserState() async {
        guard liveWebViews else { return }
        syncStatus = "Scanning page..."
        await scan(browserWebView.url != nil ? browserWebView : sessionWebView)
    }

    func scanPageNow() async {
        await captureVisibleBrowserState()
    }

    private func scan(_ webView: WKWebView) async {
        for attempt in 0..<5 {
            await capture(from: webView)
            if !detectedPasses.isEmpty { return }
            try? await Task.sleep(nanoseconds: UInt64(350_000_000 * (attempt + 1)))
        }
    }

    func fetchSignedInAvailability(passes: [MagicKeyPass], startDate: String, endDate: String) async throws -> [PassCalendar] {
        if let availabilityFetchOverride {
            let calendars = try await availabilityFetchOverride(passes, startDate, endDate)
            lastAvailabilityDiagnostic = AvailabilityDiagnostic(
                endpoint: "availability override",
                status: 200,
                tokenSource: .none,
                date: startDate,
                path: "/availability/api/v2/availabilities/",
                responseBytes: calendars.count,
                origin: "test"
            )
            return calendars
        }
        guard liveWebViews else { return [] }
        guard !passes.isEmpty else { return [] }
        prepareSession()
        await ensureSessionOnDisneyOrigin()
        await waitForSessionDocument()
        await CookieSync.syncFromWebView()

        // Query the whole selected party in one reservation request so a date is
        // open only when every selected pass can book together.
        let days = try await fetchAvailability(for: passes, startDate: startDate, endDate: endDate)
        return PartyAvailability.calendars(from: days, passes: passes)
    }

    func runQuickBook(visualIds: [String], date: String) async {
        guard liveWebViews else { return }
        guard !quickBookInFlight else { return }
        quickBookInFlight = true
        let generation = quickBookGeneration
        defer {
            if generation == quickBookGeneration {
                quickBookInFlight = false
            }
        }
        syncStatus = "Waiting for the party page…"
        diagnosticHandler?("Quick Book start · date \(date) · passes \(visualIds.count)")
        ensureBrowserReady()
        await waitUntilBrowserSettled()
        guard generation == quickBookGeneration, !Task.isCancelled else {
            diagnosticHandler?("Quick Book cancelled · sheet closed")
            return
        }
        let idsJSON = (try? String(data: JSONSerialization.data(withJSONObject: visualIds), encoding: .utf8)) ?? "[]"
        var raw: Any?
        do {
            raw = try await AsyncTimeout.run(seconds: 28, label: "Quick Book") {
                try await self.browserWebView.callAsyncJavaScript(
                    "return await \(DisneySessionScripts.quickBook(visualIdsJSON: idsJSON, date: date))",
                    arguments: [:],
                    in: nil,
                    contentWorld: .page
                )
            }
        } catch {
            raw = nil
            diagnosticHandler?("Quick Book script error · \(error.localizedDescription)")
        }
        guard generation == quickBookGeneration, !Task.isCancelled else {
            diagnosticHandler?("Quick Book cancelled · sheet closed")
            return
        }
        var result = Self.quickBookResult(raw)
        logQuickBookSteps(raw)
        if !result.ok {
            // A slow party page can finish after the first pass. Try once more
            // before leaving the user on Create Your Party.
            await waitUntilBrowserSettled()
            do {
                raw = try await AsyncTimeout.run(seconds: 28, label: "Quick Book retry") {
                    try await self.browserWebView.callAsyncJavaScript(
                        "return await \(DisneySessionScripts.quickBook(visualIdsJSON: idsJSON, date: date))",
                        arguments: [:],
                        in: nil,
                        contentWorld: .page
                    )
                }
                result = Self.quickBookResult(raw)
            } catch {
                diagnosticHandler?("Quick Book retry error · \(error.localizedDescription)")
                result = (false, "Could not jump automatically. Select the passes on this page, then continue.")
            }
            logQuickBookSteps(raw)
        }
        guard generation == quickBookGeneration, !Task.isCancelled else {
            diagnosticHandler?("Quick Book cancelled · sheet closed")
            return
        }
        await captureVisibleBrowserState()
        guard generation == quickBookGeneration else { return }
        if result.ok {
            syncStatus = "Jumped to \(date). Confirm the reservation on the Disney page."
            diagnosticHandler?("Quick Book finished · jumped to \(date)")
        } else {
            // Stay on the party page. Do not reload or navigate again.
            syncStatus = result.message
            diagnosticHandler?("Quick Book finished · \(result.message)")
        }
    }

    private func logQuickBookSteps(_ raw: Any?) {
        guard let text = raw as? String,
              let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return }
        let steps = json["steps"] as? [String] ?? []
        for step in steps.prefix(12) {
            diagnosticHandler?("Quick Book step · \(step)")
        }
        if let stage = json["stage"] as? String {
            diagnosticHandler?("Quick Book stage · \(stage)")
        }
    }

    private static func quickBookResult(_ raw: Any?) -> (ok: Bool, message: String) {
        let text: String
        if let string = raw as? String {
            text = string
        } else {
            return (false, "Could not jump automatically. Select the passes on this page, then continue.")
        }
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return (false, "Could not jump automatically. Select the passes on this page, then continue.")
        }
        let ok = (json["ok"] as? Bool) ?? false
        if ok { return (true, "") }
        let message = (json["message"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let message, !message.isEmpty { return (false, message) }
        return (false, "Could not jump automatically. Select the passes on this page, then continue.")
    }

    /// Test seam: apply a detection payload without touching sheet presentation.
    func ingestDetectionJSON(_ raw: String) {
        acceptsPassCapture = true
        applyDetection(raw)
        updateSyncStatus()
    }

    func ingestAPIJSON(_ raw: String) {
        acceptsPassCapture = true
        mergePasses(PassCaptureParser.parseAPIJSON(raw))
        updateSyncStatus()
    }

    func ingestPartyHTML(_ html: String) {
        acceptsPassCapture = true
        mergePasses(PassCaptureParser.parsePartyHTML(html))
        if !detectedPasses.isEmpty {
            isSignedIn = true
            loginRequired = false
        }
        updateSyncStatus()
    }

    func applyCookieSignedIn(_ signedIn: Bool) {
        if signedIn {
            isSignedIn = true
            loginRequired = false
        }
        updateSyncStatus()
    }

    private func capture(from webView: WKWebView) async {
        guard liveWebViews else { return }
        let generation = captureGeneration
        do {
            let rawValue = try await AsyncTimeout.run(seconds: CheckTimeouts.javaScript, label: "Disney party scan") {
                try await webView.evaluateJavaScript(DisneySessionScripts.detectParty)
            }
            guard generation == captureGeneration else { return }
            if let raw = rawValue as? String {
                applyDetection(raw)
            }
            var probeStatus: Int?
            if detectedPasses.isEmpty,
               let probe = try? await webView.callAsyncJavaScript(
                "return await \(DisneySessionScripts.probePartyAPIs)",
                arguments: [:],
                in: nil,
                contentWorld: .page
               ) as? String,
               let data = probe.data(using: .utf8),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                probeStatus = json["status"] as? Int
                let bodies = json["bodies"] as? [String] ?? []
                bodies.forEach { mergePasses(PassCaptureParser.parseAPIJSON($0)) }
            }
            guard generation == captureGeneration else { return }
            await CookieSync.syncFromWebView()
            let loginPage = pageLooksLikeLogin(webView.url) || (loginRequired && detectedPasses.isEmpty && pageLooksLikeLogin(webView.url))
            if loginPage && detectedPasses.isEmpty {
                isSignedIn = false
                loginRequired = true
            } else if expectsFreshSignIn && detectedPasses.isEmpty {
                // A reset stays signed out until the login page produces a new session.
                isSignedIn = false
                loginRequired = true
            } else if !detectedPasses.isEmpty || isSignedIn || !pageLooksLikeLogin(webView.url) {
                // A failed background scan must not sign the user out while the
                // Disney document is still the reservation flow.
                if !detectedPasses.isEmpty || isSignedIn {
                    isSignedIn = true
                    loginRequired = false
                    expectsFreshSignIn = false
                }
            }
            lastCaptureError = nil
            updateDiagnostics(url: webView.url, status: probeStatus)
            updateSyncStatus()
        } catch {
            lastCaptureError = error.localizedDescription
            updateDiagnostics(url: webView.url, status: nil)
            updateSyncStatus()
        }
    }

    private func pageLooksLikeLogin(_ url: URL?) -> Bool {
        let value = url?.absoluteString.lowercased() ?? ""
        return value.contains("login") || value.contains("signin") || value.contains("sign-in")
    }

    private func updateDiagnostics(url: URL?, status: Int?) {
        let host = url?.host ?? "unknown"
        let path = url?.path ?? ""
        let statusText = status.map(String.init) ?? "none"
        captureDiagnostics = "\(host)\(path) · passes \(detectedPasses.count) · HTTP \(statusText)"
    }

    private func mergePasses(_ passes: [MagicKeyPass]) {
        guard acceptsPassCapture else { return }
        guard !passes.isEmpty else { return }
        let merged = PassCaptureParser.merge([detectedPasses, passes])
        if merged != detectedPasses {
            detectedPasses = merged
        }
        if !isSignedIn { isSignedIn = true }
        if loginRequired { loginRequired = false }
        expectsFreshSignIn = false
    }

    private func fetchAvailability(for passes: [MagicKeyPass], startDate: String, endDate: String) async throws -> [DayAvailability] {
        var envelope = await fetchAvailabilityInWebView(passes: passes, startDate: startDate, endDate: endDate)
        if let days = parsedDays(envelope) {
            return days
        }

        if shouldRefreshSession(envelope) {
            await refreshSignedInSession()
            envelope = await fetchAvailabilityInWebView(passes: passes, startDate: startDate, endDate: endDate)
            if let days = parsedDays(envelope) {
                return days
            }
        }

        do {
            let days = try await SignedInAvailabilityClient.shared.fetch(
                passes: passes,
                startDate: startDate,
                endDate: endDate
            )
            if let diagnostic = SignedInAvailabilityClient.shared.lastDiagnostic {
                lastAvailabilityDiagnostic = diagnostic
            }
            guard VerifiedAvailabilityGate.accepts(status: SignedInAvailabilityClient.shared.lastDiagnostic?.status ?? 0, days: days) else {
                throw AvailabilityCheckError(
                    message: "Verified Pass Availability did not receive a per-park response.",
                    authenticationFailure: false
                )
            }
            diagnosticHandler?("Availability fallback · URLSession · HTTP \(SignedInAvailabilityClient.shared.lastDiagnostic?.status ?? 0) · days \(days.count)")
            return days
        } catch {
            if let status = envelope?.status, status == 401 || status == 403 {
                let endpoint = envelope?.endpoint ?? "availability"
                throw AvailabilityCheckError.authenticationRequired(endpoint: "availability \(endpoint) via Disney session", status: status)
            }
            throw AvailabilityCheckError.wrap(error, endpoint: "signed-in availability")
        }
    }

    /// Prefer the visible Disney page when it is already on the reservation
    /// origin. Otherwise use the hidden session page, and do not start a second
    /// copy of the party SPA while the browser is showing one.
    private func availabilityWebView() -> WKWebView {
        if browserIsVisible, browserWebView.url?.host == "disneyland.disney.go.com", !quickBookInFlight {
            return browserWebView
        }
        return sessionWebView
    }

    private func ensureSessionOnDisneyOrigin() async {
        guard liveWebViews else { return }
        let webView = availabilityWebView()
        let host = webView.url?.host ?? ""
        if host == "disneyland.disney.go.com", !webView.isLoading { return }
        if browserIsVisible { return }
        diagnosticHandler?("Availability · session page host \(host.isEmpty ? "none" : host) · reloading Disney reservation origin")
        sessionWebView.load(URLRequest(url: DisneyURLs.selectParty))
        await waitForSessionDocument()
    }

    private func fetchAvailabilityInWebView(passes: [MagicKeyPass], startDate: String, endDate: String) async -> (status: Int, body: String, endpoint: String)? {
        guard liveWebViews else { return nil }
        let payload = AvailabilityRequestFactory.v3Payload(passes: passes, startDate: startDate, endDate: endDate)
        let payloadJSON = String(data: (try? JSONSerialization.data(withJSONObject: payload)) ?? Data(), encoding: .utf8) ?? "{}"
        let v2Query = AvailabilityRequestFactory.v2Query(passes: passes, startDate: startDate, endDate: endDate)
        let functionBody = DisneySessionScripts.fetchAvailability(payloadJSON: payloadJSON, v2Query: v2Query)
        // Always use the hidden session document. Running the availability
        // script in the visible Quick Book page interrupted Disney's SPA and
        // restarted the reservation flow.
        let webView = availabilityWebView()
        let raw: Any?
        do {
            raw = try await AsyncTimeout.run(seconds: CheckTimeouts.javaScript, label: "Disney availability script") {
                try await webView.callAsyncJavaScript(
                    "return await \(functionBody)",
                    arguments: [:],
                    in: nil,
                    contentWorld: .page
                )
            }
        } catch {
            lastAvailabilityDiagnostic = AvailabilityDiagnostic(
                endpoint: "availability timeout via Disney session",
                status: 0,
                tokenSource: .none,
                date: startDate,
                path: webView.url?.path ?? "",
                errorName: "ScriptTimeout",
                responseBytes: 0,
                origin: webView.url?.host ?? ""
            )
            diagnosticHandler?(lastAvailabilityDiagnostic?.redactedLogLine(appVersion: AppVersion.marketing, build: AppVersion.build) ?? "Availability script timed out")
            return (0, error.localizedDescription, "timeout")
        }
        let envelope = decodeEnvelope(raw)
        if let envelope {
            let source = TokenSource(rawValue: envelope.tokenSource) ?? (envelope.authorized ? .clientToken : .none)
            lastAvailabilityDiagnostic = AvailabilityDiagnostic(
                endpoint: "availability \(envelope.endpoint) via Disney session",
                status: envelope.status,
                tokenSource: source,
                date: startDate,
                path: envelope.path,
                errorName: envelope.errorName,
                responseBytes: envelope.bytes,
                origin: envelope.origin
            )
            diagnosticHandler?(lastAvailabilityDiagnostic?.redactedLogLine(appVersion: AppVersion.marketing, build: AppVersion.build) ?? "")
        }
        return envelope.map { ($0.status, $0.body, $0.endpoint) }
    }

    private func parsedDays(_ envelope: (status: Int, body: String, endpoint: String)?) -> [DayAvailability]? {
        guard let envelope,
              envelope.status >= 200, envelope.status < 300,
              let data = envelope.body.data(using: .utf8),
              let days = try? AvailabilityParser.parse(data: data),
              VerifiedAvailabilityGate.accepts(status: envelope.status, days: days) else {
            return nil
        }
        return days
    }

    private func shouldRefreshSession(_ envelope: (status: Int, body: String, endpoint: String)?) -> Bool {
        guard let envelope else { return true }
        return envelope.status == 401 || envelope.status == 403 || envelope.status == 0
    }

    /// Reloads the hidden reservation document so WKWebView can renew cookies.
    /// Does not navigate the visible Disney browser out from under the user.
    private func refreshSignedInSession() async {
        guard liveWebViews else { return }
        await CookieSync.syncFromWebView()
        if browserIsVisible { return }
        sessionWebView.load(URLRequest(url: DisneyURLs.selectParty))
        await waitForSessionDocument()
        await CookieSync.syncFromWebView()
    }

    private func decodeEnvelope(_ raw: Any?) -> (status: Int, body: String, endpoint: String, tokenSource: String, authorized: Bool, path: String, errorName: String, bytes: Int, origin: String)? {
        let text: String
        if let string = raw as? String {
            text = string
        } else if let dict = raw as? [String: Any],
                  let data = try? JSONSerialization.data(withJSONObject: dict),
                  let string = String(data: data, encoding: .utf8) {
            text = string
        } else {
            return nil
        }
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return nil
        }
        let status = (json["status"] as? Int) ?? (json["status"] as? NSNumber)?.intValue ?? 0
        let body = json["body"] as? String ?? ""
        let endpoint = json["endpoint"] as? String ?? "availability"
        let tokenSource = json["tokenSource"] as? String ?? "none"
        let authorized = (json["authorized"] as? Bool) ?? false
        let path = json["path"] as? String ?? ""
        let errorName = json["errorName"] as? String ?? ""
        let bytes = (json["bytes"] as? Int) ?? (json["bytes"] as? NSNumber)?.intValue ?? body.utf8.count
        let origin = json["origin"] as? String ?? ""
        return (status, body, endpoint, tokenSource, authorized, path, errorName, bytes, origin)
    }

    private func applyDetection(_ raw: Any?) {
        guard acceptsPassCapture else { return }
        guard let string = raw as? String, let party = PassCaptureParser.parseDetectionJSON(string) else {
            return
        }
        if !party.pageURL.isEmpty {
            lastPageURL = party.pageURL
        }
        if party.loginRequired && party.passes.isEmpty && detectedPasses.isEmpty {
            loginRequired = true
            isSignedIn = false
        } else if party.signedIn || !party.passes.isEmpty {
            isSignedIn = true
            loginRequired = false
        }
        mergePasses(party.passes)
    }

    private func updateSyncStatus() {
        let next: String
        if !detectedPasses.isEmpty {
            next = "Found \(detectedPasses.count) pass\(detectedPasses.count == 1 ? "" : "es")"
        } else if loginRequired {
            next = "Sign in to sync passes"
        } else {
            next = "Scanning page..."
        }
        if syncStatus != next {
            syncStatus = next
        }
    }

    private func waitForSessionDocument() async {
        if sessionWebView.isLoading {
            await withCheckedContinuation { continuation in
                resumeSessionLoad()
                sessionLoadContinuation = continuation
                Task { [weak self] in
                    try? await Task.sleep(nanoseconds: UInt64(CheckTimeouts.documentLoad * 1_000_000_000))
                    self?.resumeSessionLoad()
                }
            }
        }
        try? await Task.sleep(nanoseconds: 350_000_000)
    }

    private func waitForBrowserDocument() async {
        if browserWebView.isLoading {
            await withCheckedContinuation { continuation in
                resumeBrowserLoad()
                browserLoadContinuation = continuation
                Task { [weak self] in
                    try? await Task.sleep(nanoseconds: UInt64(CheckTimeouts.documentLoad * 1_000_000_000))
                    self?.resumeBrowserLoad()
                }
            }
        }
        try? await Task.sleep(nanoseconds: 350_000_000)
    }

    private func resumeSessionLoad() {
        sessionLoadContinuation?.resume()
        sessionLoadContinuation = nil
    }

    private func resumeBrowserLoad() {
        browserLoadContinuation?.resume()
        browserLoadContinuation = nil
    }

    private static func makeWebView(handler: WKScriptMessageHandler) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = DisneyWebsiteData.activeStore()
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = true
        let userScript = WKUserScript(
            source: DisneySessionScripts.bootstrap,
            injectionTime: .atDocumentStart,
            forMainFrameOnly: false
        )
        configuration.userContentController.addUserScript(userScript)
        configuration.userContentController.add(handler, name: "mkcCapture")
        let webView = WKWebView(frame: .zero, configuration: configuration)
        webView.customUserAgent = "Mozilla/5.0 (iPhone; CPU iPhone OS 17_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.0 Mobile/15E148 Safari/604.1"
        return webView
    }
}

extension DisneySessionController: WKScriptMessageHandler {
    func userContentController(_ userContentController: WKUserContentController, didReceive message: WKScriptMessage) {
        guard message.name == "mkcCapture" else { return }
        guard acceptsPassCapture else { return }
        if let raw = message.body as? String {
            if let data = raw.data(using: .utf8),
               let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
                mergePasses(PassCaptureParser.parsePassMessage(json))
                if let text = json["pageText"] as? String {
                    mergePasses(PassCaptureParser.parseVisiblePartyText(text))
                }
                if let url = json["pageURL"] as? String, url != lastPageURL {
                    lastPageURL = url
                }
            }
            updateSyncStatus()
        }
    }
}

extension DisneySessionController: WKNavigationDelegate {
    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        noteNavigation(url: webView.url?.absoluteString)
        if webView === storedSessionWebView {
            resumeSessionLoad()
            if !browserIsVisible {
                Task { await capture(from: sessionWebView) }
            }
        } else {
            browserLoadInFlight = false
            resumeBrowserLoad()
            diagnosticHandler?("Disney page finished · memory \(ProcessMemory.footprintMB()) MB · \(webView.url?.path ?? "")")
            scheduleBrowserCapture()
        }
    }

    func webView(_ webView: WKWebView, didCommit navigation: WKNavigation!) {
        noteNavigation(url: webView.url?.absoluteString)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        resume(for: webView)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        resume(for: webView)
    }

    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        processTerminationCount += 1
        let which = webView === storedBrowserWebView ? "browser" : (webView === storedSessionWebView ? "session" : "other")
        let url = webView.url?.absoluteString ?? "none"
        diagnosticHandler?("WebContent process terminated · \(which) · count \(processTerminationCount) · quickBook \(quickBookInFlight) · memory \(ProcessMemory.footprintMB()) MB · url \(url)")
        guard !webViewsSuspended else { return }
        // Do not reload automatically. The party page was dying again on the
        // reload, and the user needs the stopped page to stay put until Reload.
        if webView === storedBrowserWebView {
            browserLoadInFlight = false
            syncStatus = "Disney page stopped. Tap Reload to try again."
        }
    }

    private func scheduleBrowserCapture() {
        guard !browserCaptureScheduled else { return }
        browserCaptureScheduled = true
        Task { [weak self] in
            // Let Create Your Party finish rendering before the bounded scan.
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            guard let self else { return }
            self.browserCaptureScheduled = false
            guard !self.quickBookInFlight else { return }
            await self.captureVisibleBrowserState()
        }
    }

    private func resume(for webView: WKWebView) {
        if webView === storedSessionWebView {
            resumeSessionLoad()
        } else {
            browserLoadInFlight = false
            resumeBrowserLoad()
        }
    }
}

extension DisneySessionController: WKUIDelegate {
    func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        // Only adopt a main-frame popup. Loading subframe requests into this
        // web view replaced the reservation page and restarted the flow.
        if navigationAction.targetFrame == nil, let target = navigationAction.request.url,
           !BrowserNavigationPolicy.isSameDocument(webView.url, target) {
            webView.load(navigationAction.request)
        }
        return nil
    }
}

enum ProcessMemory {
    static func footprintMB() -> Int {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) { pointer in
            pointer.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { rebound in
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), rebound, &count)
            }
        }
        guard result == KERN_SUCCESS else { return -1 }
        return Int(info.phys_footprint / 1_048_576)
    }
}

enum CookieSync {
    @MainActor
    static func syncFromWebView() async {
        let cookies = await DisneyWebsiteData.allCookies(in: DisneyWebsiteData.activeStore())
        cookies.forEach { HTTPCookieStorage.shared.setCookie($0) }
    }

    @MainActor
    static func hasSignedInDisneyCookie() async -> Bool {
        let cookies = await DisneyWebsiteData.allCookies(in: DisneyWebsiteData.activeStore())
        return PassCaptureParser.cookieIndicatesSignedIn(
            cookies.map { (name: $0.name, domain: $0.domain, value: $0.value) }
        )
    }
}

enum AvailabilityRequestFactory {
    static func v3Payload(passes: [MagicKeyPass], startDate: String, endDate: String) -> [String: Any] {
        let products: [[String: Any]] = Dictionary(grouping: passes.filter { !$0.sku.isEmpty }, by: \.sku)
            .map { sku, grouped in
                ["sku": sku, "quantity": grouped.count]
            }
        return [
            "startDate": startDate,
            "endDate": endDate,
            "products": products,
            "visualIds": passes.map(\.visualId)
        ]
    }

    /// Disney's reservation page calls GET availability v2 with start-date, end-date,
    /// sku or product-types, and visual-ids. The older availabilitiesStartDate /
    /// visualIds query is rejected and is not what the signed-in page sends.
    static func v2Query(passes: [MagicKeyPass], startDate: String, endDate: String) -> String {
        var parts = ["start-date=\(startDate)", "end-date=\(endDate)"]
        let skus = Array(Set(passes.map(\.sku).filter { !$0.isEmpty })).sorted()
        if skus.isEmpty {
            let product = passes.compactMap { CalendarAvailability.productType(from: $0.passType) }.first ?? "imagine-key-pass"
            parts.append("product-types=\(product)")
        } else {
            for sku in skus {
                parts.append("sku=\(sku.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? sku)")
            }
        }
        for pass in passes {
            parts.append("visual-ids=\(pass.visualId.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? pass.visualId)")
        }
        return parts.joined(separator: "&")
    }
}
