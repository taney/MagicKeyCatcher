import XCTest
@testable import MagicKeyCatcher

@MainActor
final class V211RegressionTests: XCTestCase {
    func testAutomaticBrowserLoadDoesNotRestartAnOpenDisneyPage() {
        let party = URL(string: "https://disneyland.disney.go.com/entry-reservation/add/select-party")!
        XCTAssertFalse(
            BrowserNavigationPolicy.shouldStartAutomaticLoad(
                currentURL: party,
                targetURL: party,
                isLoading: false,
                attempts: 0
            )
        )
        XCTAssertFalse(
            BrowserNavigationPolicy.shouldStartAutomaticLoad(
                currentURL: nil,
                targetURL: party,
                isLoading: true,
                attempts: 0
            )
        )
        XCTAssertFalse(
            BrowserNavigationPolicy.shouldStartAutomaticLoad(
                currentURL: nil,
                targetURL: party,
                isLoading: false,
                attempts: BrowserNavigationPolicy.maxAutomaticLoads
            )
        )
        XCTAssertTrue(
            BrowserNavigationPolicy.shouldStartAutomaticLoad(
                currentURL: nil,
                targetURL: party,
                isLoading: false,
                attempts: 0
            )
        )
    }

    func testProcessTerminationReloadStopsAfterTheCap() {
        XCTAssertFalse(BrowserNavigationPolicy.shouldReloadAfterProcessTermination(reloads: 0))
        XCTAssertFalse(BrowserNavigationPolicy.shouldReloadAfterProcessTermination(reloads: 1))
        XCTAssertFalse(
            BrowserNavigationPolicy.shouldReloadAfterProcessTermination(
                reloads: BrowserNavigationPolicy.maxProcessReloads
            )
        )
    }

    func testQuickBookWaitsForThePartyPageAndDoesNotUncheckOtherPasses() {
        let script = DisneySessionScripts.quickBook(visualIdsJSON: "[\"pass-1234\"]", date: "2027-01-04")
        XCTAssertTrue(script.contains("create your party"))
        XCTAssertTrue(script.contains("matchesPass"))
        XCTAssertTrue(script.contains("if (!match) { return; }"))
        XCTAssertFalse(script.contains("clickIfNeeded(box, match)"))
    }

    func testWatchlistSurvivesBrowserDismissAndRelaunch() {
        let suite = "mkc.v211.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = PersistenceStore(defaults: defaults)
        let model = AppModel(store: store, liveSession: false, activityLog: ActivityLog(defaults: defaults))
        model.addWatch(date: "2027-01-04", park: .either)
        XCTAssertEqual(model.watchlist.map(\.date), ["2027-01-04"])

        model.presentBrowser(bookingDate: "2027-01-04")
        model.dismissBrowserFromUser()
        model.handleBrowserDismissedByUser()
        model.preserveWatchlistAcrossBrowser()
        XCTAssertEqual(model.watchlist.map(\.date), ["2027-01-04"])
        XCTAssertEqual(store.loadWatchlist().map(\.date), ["2027-01-04"])

        let relaunched = AppModel(store: store, liveSession: false, activityLog: ActivityLog(defaults: defaults))
        XCTAssertEqual(relaunched.watchlist.map(\.date), ["2027-01-04"])
        XCTAssertEqual(relaunched.watchlist.first?.parkPreference, .either)
    }

    func testFutureWatchDateIsNotPrunedOnTheRecordedDay() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        let now = calendar.date(from: DateComponents(year: 2026, month: 12, day: 31, hour: 9))!
        let kept = WatchlistPruner.prune(
            [WatchlistItem(date: "2027-01-04", parkPreference: .either)],
            now: now
        )
        XCTAssertEqual(kept.map(\.date), ["2027-01-04"])
    }

    func testOpeningDisneySessionDoesNotKeepAPreviousQuickBookDate() {
        let suite = "mkc.v211.session.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(
            store: PersistenceStore(defaults: defaults),
            liveSession: false,
            activityLog: ActivityLog(defaults: defaults)
        )
        model.presentBrowser(bookingDate: "2027-01-04")
        XCTAssertEqual(model.bookingDate, "2027-01-04")
        model.openDisneySession()
        XCTAssertNil(model.bookingDate)
    }
}
