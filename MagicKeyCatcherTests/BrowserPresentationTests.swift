import XCTest
@testable import MagicKeyCatcher

@MainActor
final class BrowserPresentationTests: XCTestCase {
    private var defaults: UserDefaults!
    private var store: PersistenceStore!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        suiteName = "mkc.browser.tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
        store = PersistenceStore(defaults: defaults)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    func testPassDetectionDoesNotDismissPresentedBrowser() {
        let model = AppModel(store: store)
        model.presentBrowser()
        XCTAssertTrue(model.isBrowserPresented)

        model.session.ingestDetectionJSON(Self.fourPassDetectionJSON)
        model.mergeDetectedPasses()

        XCTAssertTrue(model.isBrowserPresented, "Pass discovery must not close the Disney sheet")
        XCTAssertEqual(model.passes.count, 4)
        XCTAssertTrue(model.session.isSignedIn)
    }

    func testCookieAndCalendarCaptureDoesNotDismissPresentedBrowser() async {
        let model = AppModel(store: store)
        model.presentBrowser()

        await CookieSync.syncFromWebView()
        await model.session.captureVisibleBrowserState()
        model.session.ingestDetectionJSON(Self.fourPassDetectionJSON)
        await model.refresh(reason: "poll")

        XCTAssertTrue(model.isBrowserPresented, "Cookie, session, and calendar capture must leave the sheet open")
    }

    func testSignedInCalendarSnapshotDoesNotDismissPresentedBrowser() {
        let model = AppModel(store: store)
        model.presentBrowser()
        model.session.ingestDetectionJSON(Self.fourPassDetectionJSON)
        model.mergeDetectedPasses()
        model.snapshot = AvailabilitySnapshot(
            fetchedAt: Date(),
            source: .verifiedSignedIn,
            signedIn: true,
            resultsByDate: [:],
            errorMessage: nil
        )
        model.statusMessage = "Verified against 4 signed-in passes."

        XCTAssertTrue(model.isBrowserPresented)
    }

    func testOnlyExplicitUserDismissClearsPresentationFlag() {
        let model = AppModel(store: store)
        model.presentBrowser(bookingDate: "2027-01-11")
        XCTAssertTrue(model.isBrowserPresented)

        model.session.ingestDetectionJSON(Self.fourPassDetectionJSON)
        model.mergeDetectedPasses()
        XCTAssertTrue(model.isBrowserPresented)

        model.dismissBrowserFromUser()
        XCTAssertFalse(model.isBrowserPresented)
    }

    private static let fourPassDetectionJSON = """
    {
      "signedIn": true,
      "loginRequired": false,
      "pageURL": "https://disneyland.disney.go.com/entry-reservation/add/select-party",
      "passes": [
        {"visualId": "pass-1", "sku": "SKU1", "displayName": "Guest 1", "passType": "Inspire"},
        {"visualId": "pass-2", "sku": "SKU1", "displayName": "Guest 2", "passType": "Inspire"},
        {"visualId": "pass-3", "sku": "SKU1", "displayName": "Guest 3", "passType": "Inspire"},
        {"visualId": "pass-4", "sku": "SKU1", "displayName": "Guest 4", "passType": "Inspire"}
      ]
    }
    """
}
