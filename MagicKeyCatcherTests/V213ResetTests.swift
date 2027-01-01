import WebKit
import XCTest
@testable import MagicKeyCatcher

@MainActor
private final class FakeDisneyDataStore: DisneyDataStoreResetting {
    var currentIdentifier: UUID?
    var wipesDefaultStore = true
    private(set) var defaultWipeCount = 0
    private(set) var identifiedWipeCount = 0
    private(set) var removedIdentifiers: [UUID] = []
    private(set) var adoptedIdentifiers: [UUID] = []
    private var cookiesByStore: [String: Set<String>] = ["default": []]

    private var activeKey: String {
        currentIdentifier?.uuidString ?? "default"
    }

    func wipeDefaultStore() async {
        defaultWipeCount += 1
        cookiesByStore["default"] = []
    }

    func wipeIdentifiedStore(_ identifier: UUID) async {
        identifiedWipeCount += 1
        cookiesByStore[identifier.uuidString] = []
    }

    func removeIdentifiedStore(_ identifier: UUID) async {
        removedIdentifiers.append(identifier)
        cookiesByStore[identifier.uuidString] = nil
    }

    func adoptNewStore() -> UUID {
        let identifier = UUID()
        currentIdentifier = identifier
        adoptedIdentifiers.append(identifier)
        cookiesByStore[identifier.uuidString] = []
        return identifier
    }

    func cookieNames() async -> [String] {
        Array(cookiesByStore[activeKey] ?? [])
    }

    func disneyCookieCount() async -> Int {
        cookiesByStore[activeKey]?.count ?? 0
    }

    func setCookie(_ cookie: HTTPCookie) async {
        var names = cookiesByStore[activeKey] ?? []
        names.insert(cookie.name)
        cookiesByStore[activeKey] = names
    }
}

@MainActor
final class V213ResetTests: XCTestCase {
    func testResetTwiceClearsCookiesAndDoesNotTerminateTheWebProcess() async throws {
        let finished = expectation(description: "reset twice without WebKit")
        let store = FakeDisneyDataStore()
        let session = DisneySessionController(liveWebViews: false)
        session.dataStoreResetter = store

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
        let before = await session.dataStoreResetter.disneyCookieCount()
        XCTAssertGreaterThan(before, 0)

        await session.clearWebsiteDataAndReset()
        let after = await session.dataStoreResetter.disneyCookieCount()
        XCTAssertEqual(after, 0)
        let afterFirst = await session.cookieNamesForTesting()
        XCTAssertFalse(afterFirst.contains("mkc_reset_probe"))
        XCTAssertTrue(afterFirst.isEmpty, "Cookies remained after the first reset: \(afterFirst)")
        XCTAssertEqual(session.processTerminationCount, 0)
        XCTAssertEqual(session.retiredWebViewCount, 2)
        XCTAssertEqual(store.defaultWipeCount, 1)
        XCTAssertNotNil(store.currentIdentifier)

        await session.setCookieForTesting(cookie)
        let plantedAgain = await session.cookieNamesForTesting()
        XCTAssertTrue(plantedAgain.contains("mkc_reset_probe"))
        let firstIdentifier = try XCTUnwrap(store.currentIdentifier)

        await session.clearWebsiteDataAndReset()
        let afterSecond = await session.cookieNamesForTesting()
        XCTAssertFalse(afterSecond.contains("mkc_reset_probe"))
        XCTAssertTrue(afterSecond.isEmpty, "Cookies remained after the second reset: \(afterSecond)")
        XCTAssertEqual(session.processTerminationCount, 0)
        XCTAssertEqual(session.retiredWebViewCount, 4)
        XCTAssertEqual(store.defaultWipeCount, 2)
        // The first reset starts on the default store, so only the second reset
        // has an identified store to wipe and remove.
        XCTAssertEqual(store.identifiedWipeCount, 1)
        XCTAssertEqual(store.removedIdentifiers, [firstIdentifier])
        XCTAssertNotEqual(store.currentIdentifier, firstIdentifier)
        XCTAssertEqual(store.adoptedIdentifiers.count, 2)
        XCTAssertTrue(LiveDisneyDataStore().wipesDefaultStore, "Production reset must still wipe the default store")

        finished.fulfill()
        await fulfillment(of: [finished], timeout: 10)
    }
}
