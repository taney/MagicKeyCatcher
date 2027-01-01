import XCTest
@testable import MagicKeyCatcher

final class V216RegressionTests: XCTestCase {
    func testWatchingTheSameDateMergesParkChoices() {
        let dl = WatchlistItem(date: "2027-01-05", parkPreference: .disneylandPark)
        let dca = WatchlistItem(date: "2027-01-05", parkPreference: .californiaAdventure)
        let either = WatchlistItem(date: "2027-01-05", parkPreference: .either)
        let merged = WatchlistMerge.merged([dl, dca, either])
        XCTAssertEqual(merged.count, 1)
        XCTAssertEqual(merged.first?.parkPreference, .either)
    }

    func testEitherWatchNamesTheParksThatAreAvailable() {
        XCTAssertEqual(WatchlistMerge.label(preference: .disneylandPark, availableParks: ["DLR_DP"]), "DL")
        XCTAssertEqual(WatchlistMerge.label(preference: .californiaAdventure, availableParks: ["DLR_CA"]), "DCA")
        XCTAssertEqual(
            WatchlistMerge.label(preference: .either, availableParks: ["DLR_CA", "DLR_DP"]),
            "DL + DCA available"
        )
        XCTAssertEqual(WatchlistMerge.label(preference: .either, availableParks: ["DLR_DP"]), "DL available")
        XCTAssertEqual(WatchlistMerge.label(preference: .either, availableParks: ["DLR_CA"]), "DCA available")
    }

    @MainActor
    func testAddWatchDoesNotDuplicateADate() {
        let suite = "mkc.v216.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }
        let model = AppModel(store: PersistenceStore(defaults: defaults), liveSession: false, activityLog: ActivityLog(defaults: defaults))
        model.addWatch(date: "2027-01-05", park: .disneylandPark)
        model.addWatch(date: "2027-01-05", park: .californiaAdventure)
        model.addWatch(date: "2027-01-05", park: .either)
        XCTAssertEqual(model.watchlist.count, 1)
        XCTAssertEqual(model.watchlist.first?.parkPreference, .either)
    }

    func testPartyScanIsBoundedAndDoesNotReloadAStoppedPage() {
        XCTAssertFalse(DisneySessionScripts.detectParty.contains("querySelectorAll('*')"))
        XCTAssertFalse(DisneySessionScripts.bootstrap.contains("querySelectorAll('*')"))
        XCTAssertTrue(DisneySessionScripts.detectParty.contains("visited > 400"))
        XCTAssertFalse(BrowserNavigationPolicy.shouldReloadAfterProcessTermination(reloads: 0))
    }

    @MainActor
    func testResetDoesNotNeedToExitTheApp() async {
        let session = DisneySessionController(liveWebViews: false)
        session.dataStoreResetter = LiveDisneyDataStore()
        DisneyWebsiteData.wipesDefaultStore = false
        await session.clearWebsiteDataAndReset()
        XCTAssertEqual(session.processTerminationCount, 0)
        XCTAssertFalse(session.isSignedIn)
        DisneyWebsiteData.wipesDefaultStore = true
    }
}
