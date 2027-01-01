import WebKit
import XCTest
@testable import MagicKeyCatcher

final class V218RegressionTests: XCTestCase {
    func testCalendarFilterListsEitherOnce() {
        XCTAssertEqual(CalendarParkFilter.choices.map(\.shortName), ["DL", "DCA", "Either"])
        XCTAssertEqual(Set(CalendarParkFilter.choices.map(\.rawValue)).count, 3)
    }

    @MainActor
    func testResetBlocksPollsUntilTheWipeFinishes() async {
        let suite = "mkc.v218.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let log = ActivityLog(defaults: defaults)
        let model = AppModel(store: PersistenceStore(defaults: defaults), liveSession: false, activityLog: log)
        model.isClearingSession = true
        await model.refresh(reason: "foreground")
        XCTAssertTrue(log.exportedText.contains("Skipped poll · reset in progress"))
        XCTAssertFalse(log.exportedText.contains("Poll start"))
    }

    @MainActor
    func testWebsiteDataWipeClearsCookiesAndRecords() async throws {
        let store = WKWebsiteDataStore.nonPersistent()
        let cookie = try XCTUnwrap(HTTPCookie(properties: [
            .domain: "disneyland.disney.go.com",
            .path: "/",
            .name: "mkc_reset_probe",
            .value: "signed-in",
            .secure: "TRUE"
        ]))
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            store.httpCookieStore.setCookie(cookie) { continuation.resume() }
        }

        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = store
        let webView = WKWebView(frame: CGRect(x: 0, y: 0, width: 320, height: 480), configuration: configuration)
        webView.loadHTMLString("<html><body>party</body></html>", baseURL: URL(string: "https://disneyland.disney.go.com/"))
        try await Task.sleep(nanoseconds: 800_000_000)
        _ = try await webView.evaluateJavaScript("localStorage.setItem('mkc-reset', 'session'); sessionStorage.setItem('mkc-reset', 'session'); true")

        let before = await DisneyWebsiteData.allCookies(in: store)
        XCTAssertTrue(before.contains { $0.name == "mkc_reset_probe" })

        await DisneyWebsiteData.wipe(store)

        let after = await DisneyWebsiteData.allCookies(in: store)
        XCTAssertTrue(after.isEmpty, "Cookies remained after wipe: \(after.map(\.name))")
        let records = await store.dataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes())
        XCTAssertTrue(records.isEmpty, "Website data remained after wipe: \(records.map(\.displayName))")
        _ = webView
    }
}
