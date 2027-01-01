import WebKit
import XCTest
@testable import MagicKeyCatcher

@MainActor
final class V213ResetTests: XCTestCase {
    func testResetTwiceClearsCookiesAndDoesNotTerminateTheWebProcess() async throws {
        let suite = "mkc.v213.store.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let previousDefaults = DisneyWebsiteData.defaults
        let previousWipeDefault = DisneyWebsiteData.wipesDefaultStore
        DisneyWebsiteData.defaults = defaults
        // The test host already has web views on the default store. Wiping that
        // store from this test terminates the host process.
        DisneyWebsiteData.wipesDefaultStore = false
        _ = DisneyWebsiteData.adoptNewStore()
        defer {
            DisneyWebsiteData.defaults = previousDefaults
            DisneyWebsiteData.wipesDefaultStore = previousWipeDefault
            defaults.removePersistentDomain(forName: suite)
        }

        let session = DisneySessionController(liveWebViews: true)
        let cookie = try XCTUnwrap(HTTPCookie(properties: [
            .domain: "disneyland.disney.go.com",
            .path: "/",
            .name: "mkc_reset_probe",
            .value: "signed-in",
            .secure: "TRUE"
        ]))

        await session.setCookieForTesting(cookie)
        let planted = await session.cookieNamesForTesting()
        XCTAssertTrue(planted.contains("mkc_reset_probe"))

        await session.clearWebsiteDataAndReset()
        try await Task.sleep(nanoseconds: 1_500_000_000)
        let afterFirst = await session.cookieNamesForTesting()
        XCTAssertFalse(afterFirst.contains("mkc_reset_probe"))
        XCTAssertTrue(afterFirst.isEmpty, "Cookies remained after the first reset: \(afterFirst)")
        XCTAssertEqual(session.processTerminationCount, 0)
        XCTAssertNotNil(DisneyWebsiteData.currentIdentifier)

        await session.setCookieForTesting(cookie)
        let plantedAgain = await session.cookieNamesForTesting()
        XCTAssertTrue(plantedAgain.contains("mkc_reset_probe"))
        let firstIdentifier = DisneyWebsiteData.currentIdentifier

        await session.clearWebsiteDataAndReset()
        try await Task.sleep(nanoseconds: 1_500_000_000)
        let afterSecond = await session.cookieNamesForTesting()
        XCTAssertFalse(afterSecond.contains("mkc_reset_probe"))
        XCTAssertTrue(afterSecond.isEmpty, "Cookies remained after the second reset: \(afterSecond)")
        XCTAssertEqual(session.processTerminationCount, 0)
        XCTAssertNotEqual(DisneyWebsiteData.currentIdentifier, firstIdentifier)
    }
}
