import XCTest
@testable import MagicKeyCatcher

@MainActor
final class SessionWatchAndLogTests: XCTestCase {
    func testPassesAndWatchShareOneSignedInSession() {
        let suite = "mkc.session.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let model = AppModel(store: PersistenceStore(defaults: defaults), liveSession: false, activityLog: ActivityLog(defaults: defaults))

        XCTAssertFalse(model.hasActiveDisneySession)
        XCTAssertTrue(model.needsSignIn)
        XCTAssertEqual(model.sessionActiveLabel, "Sign In")

        model.session.ingestDetectionJSON("""
        {"signedIn": true, "loginRequired": false, "loginPage": false, "pageURL": "https://disneyland.disney.go.com/entry-reservation/add/select-party", "passes": [
          {"visualId": "pass-1", "sku": "SKU", "displayName": "Guest A", "passType": "Imagine Key"}
        ]}
        """)
        model.mergeDetectedPasses()

        XCTAssertTrue(model.session.isSignedIn)
        XCTAssertTrue(model.hasActiveDisneySession)
        XCTAssertFalse(model.needsSignIn)
        XCTAssertEqual(model.sessionActiveLabel, "Session active")
        defaults.removePersistentDomain(forName: suite)
    }

    func testPacificEveningKeepsTodayAndPrunesYesterday() {
        var components = DateComponents()
        components.calendar = Calendar(identifier: .gregorian)
        components.timeZone = TimeZone(secondsFromGMT: 0)
        components.year = 2026
        components.month = 12
        components.day = 23
        components.hour = 3
        components.minute = 35
        let now = components.date!

        XCTAssertEqual(ParkCalendar.todayString(now: now), "2026-12-22")

        let items = [
            WatchlistItem(date: "2026-12-21", parkPreference: .either),
            WatchlistItem(date: "2026-12-22", parkPreference: .either),
            WatchlistItem(date: "2027-01-04", parkPreference: .either)
        ]
        let pruned = WatchlistPruner.prune(items, now: now)
        XCTAssertEqual(pruned.map(\.date), ["2026-12-22", "2027-01-04"])
    }

    func testMonitorLineShowsCheckingAndIdleCountdown() {
        let last = Date(timeIntervalSince1970: 1_798_000_000)
        let now = last.addingTimeInterval(18)
        let next = now.addingTimeInterval(42)

        let checking = PollStatusFormatter.line(
            checking: true,
            dateCount: 2,
            verified: true,
            passCount: 4,
            lastCheck: last,
            nextPoll: next,
            now: now,
            detail: nil
        )
        XCTAssertEqual(checking, "Checking 2 dates (Verified · 4 passes)…")

        let idle = PollStatusFormatter.line(
            checking: false,
            dateCount: 2,
            verified: true,
            passCount: 4,
            lastCheck: last,
            nextPoll: next,
            now: now,
            detail: nil
        )
        XCTAssertTrue(idle.hasPrefix("Idle · Last check "))
        XCTAssertTrue(idle.contains("Next in 42s"))
        XCTAssertTrue(idle.contains("Verified (4 passes)"), idle)
    }

    func testActivityLogRingBufferRedactsSecrets() {
        let suite = "mkc.log.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let log = ActivityLog(defaults: defaults)

        log.record("Cookie: pep_oauth_token=super-secret-token")
        log.record("Authorization: Bearer abc.def.ghi")
        XCTAssertFalse(log.exportedText.contains("super-secret-token"), log.exportedText)
        XCTAssertFalse(log.exportedText.contains("abc.def.ghi"), log.exportedText)
        XCTAssertTrue(log.exportedText.contains("<redacted>"))

        for index in 0..<450 {
            log.record("event \(index)")
        }
        XCTAssertEqual(log.entries.count, ActivityLog.capacity)
        defaults.removePersistentDomain(forName: suite)
    }
}
