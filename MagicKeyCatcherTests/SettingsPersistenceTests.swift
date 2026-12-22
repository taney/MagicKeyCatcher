import XCTest
@testable import MagicKeyCatcher

final class SettingsPersistenceTests: XCTestCase {
    private var defaults: UserDefaults!
    private var store: PersistenceStore!
    private var suiteName: String!

    override func setUp() {
        super.setUp()
        suiteName = "mkc.tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)
        defaults.removePersistentDomain(forName: suiteName)
        store = PersistenceStore(defaults: defaults)
    }

    override func tearDown() {
        defaults.removePersistentDomain(forName: suiteName)
        super.tearDown()
    }

    func testDefaultSettingsHaveEmptyCompanionURL() {
        let settings = store.loadSettings()
        XCTAssertEqual(settings.companionWatcherURL, "")
        XCTAssertNil(settings.sanitizedCompanionURL)
        XCTAssertEqual(settings.refreshInterval, .sixtySeconds)
        XCTAssertEqual(settings.appearance, .system)
        XCTAssertTrue(settings.selectAllPasses)
    }

    func testSettingsRoundTrip() {
        var settings = AppSettings.default
        settings.refreshInterval = .thirtySeconds
        settings.jitterSeconds = 5
        settings.appearance = .dark
        settings.companionWatcherURL = "https://watcher.example.test/health"
        settings.defaultParkPreference = .californiaAdventure
        settings.notificationsEnabled = false
        settings.selectedVisualIds = ["pass-1", "pass-2"]
        store.saveSettings(settings)

        let loaded = store.loadSettings()
        XCTAssertEqual(loaded, settings)
        XCTAssertEqual(loaded.sanitizedCompanionURL?.absoluteString, "https://watcher.example.test/health")
    }

    func testWatchlistAndPassesPersist() {
        let item = WatchlistItem(date: "2027-05-20", parkPreference: .either)
        store.saveWatchlist([item])
        XCTAssertEqual(store.loadWatchlist().first?.date, "2027-05-20")

        let passes = [
            MagicKeyPass(visualId: "pass-1", sku: "SKU1", displayName: "Guest 1", passType: "Inspire", isSelected: true),
            MagicKeyPass(visualId: "pass-2", sku: "SKU1", displayName: "Guest 2", passType: "Inspire", isSelected: false)
        ]
        store.savePasses(passes)
        XCTAssertEqual(store.loadPasses(), passes)
    }

    func testRejectsNonHTTPCompanionURL() {
        var settings = AppSettings.default
        settings.companionWatcherURL = "ftp://example.test"
        XCTAssertNil(settings.sanitizedCompanionURL)
    }
}
