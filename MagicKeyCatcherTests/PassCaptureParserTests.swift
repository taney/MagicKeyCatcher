import XCTest
@testable import MagicKeyCatcher

final class PassCaptureParserTests: XCTestCase {
    func testParsesCreateYourPartyHTMLWithVisualIds() {
        let passes = PassCaptureParser.parsePartyHTML(Fixtures.createYourPartyHTML)
        XCTAssertEqual(passes.count, 4)
        XCTAssertEqual(passes.map(\.displayName), ["Guest Alpha", "Guest Bravo", "Guest Charlie", "Guest Delta"])
        XCTAssertEqual(passes.map(\.visualId), ["VID1001", "VID1002", "VID1003", "VID1004"])
        XCTAssertEqual(passes.map(\.sku), ["MKSKU", "MKSKU", "MKSKU", "MKSKU"])
        XCTAssertTrue(passes.allSatisfy(\.isSelected))
    }

    func testParsesCreateYourPartyHTMLNamesWhenVisualIdsAreMissing() {
        let passes = PassCaptureParser.parsePartyHTML(Fixtures.createYourPartyNamesOnlyHTML)
        XCTAssertEqual(passes.count, 4)
        XCTAssertEqual(passes.first?.displayName, "Guest Alpha")
        XCTAssertTrue(passes.allSatisfy { $0.passType.contains("Key") || $0.displayName.hasPrefix("Guest") })
    }

    func testParsesPartyAPIResponse() {
        let passes = PassCaptureParser.parseAPIJSON(Fixtures.partyAPIJSON)
        XCTAssertEqual(passes.count, 4)
        XCTAssertEqual(passes.map(\.sku), ["MKSKU", "MKSKU", "MKSKU", "MKSKU"])
        XCTAssertEqual(passes.first?.displayName, "Guest Alpha")
        XCTAssertEqual(passes.last?.visualId, "VID1004")
    }

    func testVisiblePartyTextExtractsPassesWhenAgeLineSitsBetweenNameAndPass() {
        let passes = PassCaptureParser.parseVisiblePartyText(Fixtures.visiblePartyText)
        XCTAssertEqual(passes.map(\.displayName), ["Alice Nguyen", "Bob Nguyen", "Cara Nguyen", "Drew Nguyen"])
        XCTAssertFalse(passes.contains { name in
            ["Create Your Party", "Magic Key Pass", "Reservations Available"].contains { name.displayName.contains($0) }
        })
        XCTAssertEqual(passes.map(\.visualId), ["pass-7868", "pass-7869", "pass-7870", "pass-7416"])
        XCTAssertTrue(passes.allSatisfy { $0.passType.localizedCaseInsensitiveContains("Imagine Key") })
    }

    func testIframeAndShadowFallbackHTMLUsesVisiblePassText() {
        let passes = PassCaptureParser.parsePartyHTML(Fixtures.iframeShadowPartyHTML)
        XCTAssertEqual(passes.count, 2)
        XCTAssertEqual(passes.first?.displayName, "Alice Nguyen")
        XCTAssertEqual(passes.last?.visualId, "pass-7869")
    }

    func testNestedRequestJSONAndBarcodeFieldsAreCaptured() {
        let passes = PassCaptureParser.parseAPIJSON(Fixtures.nestedRequestJSON)
        XCTAssertEqual(passes.count, 2)
        XCTAssertEqual(passes.first?.displayName, "Alice Nguyen")
        XCTAssertEqual(passes.last?.displayName, "Bob Nguyen")
    }

    func testUnauthorizedPollDoesNotMarkSignedInWebViewExpired() {
        XCTAssertFalse(
            PassCaptureParser.sessionIsExpired(
                loginPageVisible: false,
                webViewShowsSignedInParty: true,
                httpStatus: 401
            )
        )
        XCTAssertFalse(
            PassCaptureParser.sessionIsExpired(
                loginPageVisible: false,
                webViewShowsSignedInParty: false,
                httpStatus: 401
            )
        )
        XCTAssertTrue(
            PassCaptureParser.sessionIsExpired(
                loginPageVisible: true,
                webViewShowsSignedInParty: false,
                httpStatus: 200
            )
        )
    }

    func testCookieSignedInDoesNotDependOnPassDiscovery() {
        XCTAssertTrue(
            PassCaptureParser.cookieIndicatesSignedIn([
                (name: "pep_oauth_token", domain: ".disney.go.com", value: "token")
            ])
        )
        XCTAssertFalse(
            PassCaptureParser.cookieIndicatesSignedIn([
                (name: "locale", domain: ".disney.go.com", value: "en_US")
            ])
        )
    }

    @MainActor
    func testDetectedPassesAreAutoSelectedAndPersisted() {
        let suite = "mkc.pass.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let store = PersistenceStore(defaults: defaults)
        let model = AppModel(store: store, liveSession: false)

        model.session.ingestAPIJSON(Fixtures.partyAPIJSON)
        model.useDetectedPasses()

        XCTAssertEqual(model.passes.count, 4)
        XCTAssertTrue(model.passes.allSatisfy(\.isSelected))
        XCTAssertEqual(store.loadPasses().count, 4)
        XCTAssertTrue(model.session.isSignedIn)
        defaults.removePersistentDomain(forName: suite)
    }
}
