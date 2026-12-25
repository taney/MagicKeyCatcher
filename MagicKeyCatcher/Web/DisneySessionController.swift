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

    let liveWebViews: Bool
    private var storedSessionWebView: WKWebView?
    private var storedBrowserWebView: WKWebView?
    private var sessionLoadContinuation: CheckedContinuation<Void, Never>?
    private var browserLoadContinuation: CheckedContinuation<Void, Never>?
    private var browserIsVisible = false

    var sessionWebView: WKWebView {
        if let storedSessionWebView { return storedSessionWebView }
        let webView = Self.makeWebView(handler: self)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        storedSessionWebView = webView
        return webView
    }

    var browserWebView: WKWebView {
        if let storedBrowserWebView { return storedBrowserWebView }
        let webView = Self.makeWebView(handler: self)
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true
        storedBrowserWebView = webView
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
        if sessionWebView.url == nil && !browserIsVisible {
            sessionWebView.load(URLRequest(url: DisneyURLs.selectParty))
        }
    }

    func setBrowserVisible(_ visible: Bool) {
        browserIsVisible = visible
    }

    func noteNavigation(url: String?) {
        if let url, !url.isEmpty {
            lastPageURL = url
        }
    }

    /// Loads the reservation page only when the browser has no document yet.
    /// Never used as a side effect of login, cookie, pass, or calendar capture.
    func ensureBrowserReady() {
        guard liveWebViews else { return }
        if browserWebView.url == nil {
            browserWebView.load(URLRequest(url: DisneyURLs.selectParty))
        }
    }

    /// Wipes Disney cookies, local storage, caches, and databases, then resets the
    /// in-memory session so the next sign-in starts fresh.
    func clearWebsiteDataAndReset() async {
        detectedPasses = []
        isSignedIn = false
        loginRequired = false
        lastCaptureError = nil
        lastPageURL = DisneyURLs.selectParty.absoluteString
        captureDiagnostics = "Session cleared"
        syncStatus = "Sign in to sync passes"

        guard liveWebViews else { return }

        let dataStore = WKWebsiteDataStore.default()
        await dataStore.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
        let cookieStore = dataStore.httpCookieStore
        let remaining: [HTTPCookie] = await withCheckedContinuation { continuation in
            cookieStore.getAllCookies { continuation.resume(returning: $0) }
        }
        for cookie in remaining {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                cookieStore.delete(cookie) { continuation.resume() }
            }
        }
        if let cookies = HTTPCookieStorage.shared.cookies {
            for cookie in cookies {
                HTTPCookieStorage.shared.deleteCookie(cookie)
            }
        }
        URLCache.shared.removeAllCachedResponses()

        sessionWebView.stopLoading()
        browserWebView.stopLoading()
        sessionWebView.load(URLRequest(url: DisneyURLs.selectParty, cachePolicy: .reloadIgnoringLocalCacheData))
        browserWebView.load(URLRequest(url: DisneyURLs.selectParty, cachePolicy: .reloadIgnoringLocalCacheData))
    }

    /// Test seam: mark the session signed in without a live web view.
    func markSignedInForTesting() {
        isSignedIn = true
        loginRequired = false
    }

    func reloadBrowser() {
        guard liveWebViews else { return }
        browserWebView.load(URLRequest(url: DisneyURLs.selectParty))
    }

    func refreshPartyDetection() async {
        guard liveWebViews else { return }
        syncStatus = "Scanning page..."
        if browserWebView.url != nil {
            await scan(browserWebView)
            if !detectedPasses.isEmpty { return }
        }
        if sessionWebView.url == nil || loginRequired {
            sessionWebView.load(URLRequest(url: DisneyURLs.selectParty))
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
        guard liveWebViews else { return [] }
        if !browserIsVisible {
            prepareSession()
            await waitForSessionDocument()
        }
        await CookieSync.syncFromWebView()

        var calendars: [PassCalendar] = []
        for pass in passes {
            let days = try await fetchAvailability(for: [pass], startDate: startDate, endDate: endDate)
            calendars.append(
                PassCalendar(
                    visualId: pass.visualId,
                    sku: pass.sku,
                    days: Dictionary(uniqueKeysWithValues: days.map { ($0.date, $0) })
                )
            )
        }
        return calendars
    }

    func runQuickBook(visualIds: [String], date: String) async {
        guard liveWebViews else { return }
        ensureBrowserReady()
        await waitForBrowserDocument()
        let idsJSON = (try? String(data: JSONSerialization.data(withJSONObject: visualIds), encoding: .utf8)) ?? "[]"
        _ = try? await browserWebView.callAsyncJavaScript(
            "return await \(DisneySessionScripts.quickBook(visualIdsJSON: idsJSON, date: date))",
            arguments: [:],
            in: nil,
            contentWorld: .page
        )
        await captureVisibleBrowserState()
    }

    /// Test seam: apply a detection payload without touching sheet presentation.
    func ingestDetectionJSON(_ raw: String) {
        applyDetection(raw)
        updateSyncStatus()
    }

    func ingestAPIJSON(_ raw: String) {
        mergePasses(PassCaptureParser.parseAPIJSON(raw))
        updateSyncStatus()
    }

    func ingestPartyHTML(_ html: String) {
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
        do {
            if let raw = try await webView.evaluateJavaScript(DisneySessionScripts.detectParty) as? String {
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
            await CookieSync.syncFromWebView()
            let loginPage = pageLooksLikeLogin(webView.url) || (loginRequired && detectedPasses.isEmpty && pageLooksLikeLogin(webView.url))
            if loginPage && detectedPasses.isEmpty {
                isSignedIn = false
                loginRequired = true
            } else if !detectedPasses.isEmpty || isSignedIn || !pageLooksLikeLogin(webView.url) {
                // A failed background scan must not sign the user out while the
                // Disney document is still the reservation flow.
                if !detectedPasses.isEmpty || isSignedIn {
                    isSignedIn = true
                    loginRequired = false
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
        guard !passes.isEmpty else { return }
        let merged = PassCaptureParser.merge([detectedPasses, passes])
        if merged != detectedPasses {
            detectedPasses = merged
        }
        if !isSignedIn { isSignedIn = true }
        if loginRequired { loginRequired = false }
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
            return try await SignedInAvailabilityClient.shared.fetch(
                passes: passes,
                startDate: startDate,
                endDate: endDate
            )
        } catch {
            if let status = envelope?.status, status == 401 || status == 403 {
                let endpoint = envelope?.endpoint ?? "availability"
                throw AvailabilityCheckError.authenticationRequired(endpoint: "availability \(endpoint) via Disney session", status: status)
            }
            throw AvailabilityCheckError.wrap(error, endpoint: "signed-in availability")
        }
    }

    private func fetchAvailabilityInWebView(passes: [MagicKeyPass], startDate: String, endDate: String) async -> (status: Int, body: String, endpoint: String)? {
        guard liveWebViews else { return nil }
        let payload = AvailabilityRequestFactory.v3Payload(passes: passes, startDate: startDate, endDate: endDate)
        let payloadJSON = String(data: (try? JSONSerialization.data(withJSONObject: payload)) ?? Data(), encoding: .utf8) ?? "{}"
        let v2Query = AvailabilityRequestFactory.v2Query(passes: passes, startDate: startDate, endDate: endDate)
        let functionBody = DisneySessionScripts.fetchAvailability(payloadJSON: payloadJSON, v2Query: v2Query)
        let webView = browserIsVisible ? browserWebView : sessionWebView
        let raw = try? await webView.callAsyncJavaScript(
            "return await \(functionBody)",
            arguments: [:],
            in: nil,
            contentWorld: .page
        )
        return decodeEnvelope(raw)
    }

    private func parsedDays(_ envelope: (status: Int, body: String, endpoint: String)?) -> [DayAvailability]? {
        guard let envelope,
              envelope.status >= 200, envelope.status < 300,
              let data = envelope.body.data(using: .utf8),
              let days = try? AvailabilityParser.parse(data: data),
              !days.isEmpty else {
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

    private func decodeEnvelope(_ raw: Any?) -> (status: Int, body: String, endpoint: String)? {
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
        return (status, body, endpoint)
    }

    private func applyDetection(_ raw: Any?) {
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
                sessionLoadContinuation = continuation
            }
        }
        try? await Task.sleep(nanoseconds: 350_000_000)
    }

    private func waitForBrowserDocument() async {
        if browserWebView.isLoading {
            await withCheckedContinuation { continuation in
                browserLoadContinuation = continuation
            }
        }
        try? await Task.sleep(nanoseconds: 350_000_000)
    }

    private static func makeWebView(handler: WKScriptMessageHandler) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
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
            sessionLoadContinuation?.resume()
            sessionLoadContinuation = nil
            if !browserIsVisible {
                Task { await capture(from: sessionWebView) }
            }
        } else {
            browserLoadContinuation?.resume()
            browserLoadContinuation = nil
            Task { await captureVisibleBrowserState() }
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
        webView.reload()
    }

    private func resume(for webView: WKWebView) {
        if webView === storedSessionWebView {
            sessionLoadContinuation?.resume()
            sessionLoadContinuation = nil
        } else {
            browserLoadContinuation?.resume()
            browserLoadContinuation = nil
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
        if navigationAction.targetFrame == nil || navigationAction.targetFrame?.isMainFrame == false {
            webView.load(navigationAction.request)
        }
        return nil
    }
}

enum CookieSync {
    @MainActor
    static func syncFromWebView() async {
        let cookies: [HTTPCookie] = await withCheckedContinuation { continuation in
            WKWebsiteDataStore.default().httpCookieStore.getAllCookies { cookies in
                continuation.resume(returning: cookies)
            }
        }
        cookies.forEach { HTTPCookieStorage.shared.setCookie($0) }
    }

    @MainActor
    static func hasSignedInDisneyCookie() async -> Bool {
        let cookies: [HTTPCookie] = await withCheckedContinuation { continuation in
            WKWebsiteDataStore.default().httpCookieStore.getAllCookies { cookies in
                continuation.resume(returning: cookies)
            }
        }
        return PassCaptureParser.cookieIndicatesSignedIn(
            cookies.map { (name: $0.name, domain: $0.domain, value: $0.value) }
        )
    }
}

enum AvailabilityRequestFactory {
    static func v3Payload(passes: [MagicKeyPass], startDate: String, endDate: String) -> [String: Any] {
        let products: [[String: Any]] = Dictionary(grouping: passes, by: { $0.sku.isEmpty ? $0.visualId : $0.sku })
            .map { sku, grouped in
                ["sku": sku, "quantity": grouped.count]
            }
        let items: [[String: Any]] = passes.map { pass in
            [
                "sku": pass.sku.isEmpty ? pass.visualId : pass.sku,
                "visualId": pass.visualId,
                "quantity": 1
            ]
        }
        return [
            "startDate": startDate,
            "endDate": endDate,
            "enableNextYearPES": false,
            "products": products,
            "visualIds": passes.map(\.visualId),
            "items": items
        ]
    }

    static func v2Query(passes: [MagicKeyPass], startDate: String, endDate: String) -> String {
        var parts: [String] = []
        for pass in passes {
            if !pass.sku.isEmpty {
                parts.append("sku=\(pass.sku.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? pass.sku)")
            }
            parts.append("visualIds=\(pass.visualId.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? pass.visualId)")
        }
        parts.append("availabilitiesStartDate=\(startDate)")
        parts.append("availabilitiesEndDate=\(endDate)")
        return parts.joined(separator: "&")
    }
}
