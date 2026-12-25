import XCTest
@testable import MagicKeyCatcher

final class PassDedupeAndAuthTests: XCTestCase {
    func testSlugAndVisibleImagineKeyCapturesCollapseToFourPasses() {
        let api = [
            pass(id: "998877667868", sku: "IMAGINE", name: "Alice Nguyen", type: "imagine-key-pass"),
            pass(id: "998877667869", sku: "IMAGINE", name: "Bob Nguyen", type: "imagine-key-pass"),
            pass(id: "998877667870", sku: "IMAGINE", name: "Cara Nguyen", type: "imagine-key-pass"),
            pass(id: "998877667416", sku: "IMAGINE", name: "Drew Nguyen", type: "imagine-key-pass")
        ]
        let visible = PassCaptureParser.parseVisiblePartyText(Fixtures.visiblePartyText)
        XCTAssertEqual(visible.count, 4)
        XCTAssertEqual(visible.map(\.visualId), ["pass-7868", "pass-7869", "pass-7870", "pass-7416"])

        let merged = PassCaptureParser.merge([api, visible])
        XCTAssertEqual(merged.count, 4)
        XCTAssertEqual(Set(merged.map(\.visualId)), Set(api.map(\.visualId)))
        XCTAssertEqual(merged.map(\.displayName), ["Alice Nguyen", "Bob Nguyen", "Cara Nguyen", "Drew Nguyen"])
        XCTAssertTrue(merged.allSatisfy { $0.sku == "IMAGINE" })
        XCTAssertTrue(merged.allSatisfy { $0.passType == "Imagine Key Pass" })
    }

    func testDetectionJSONDoesNotCountSlugAndDisplayNameTwice() {
        let raw = """
        {"signedIn": true, "loginRequired": false, "loginPage": false, "pageURL": "https://disneyland.disney.go.com/entry-reservation/add/select-party",
         "passes": [
           {"visualId": "998877667868", "sku": "IMAGINE", "displayName": "Alice Nguyen", "passType": "imagine-key-pass"},
           {"visualId": "998877667869", "sku": "IMAGINE", "displayName": "Bob Nguyen", "passType": "imagine-key-pass"},
           {"visualId": "998877667870", "sku": "IMAGINE", "displayName": "Cara Nguyen", "passType": "imagine-key-pass"},
           {"visualId": "998877667416", "sku": "IMAGINE", "displayName": "Drew Nguyen", "passType": "imagine-key-pass"},
           {"visualId": "pass-7868", "sku": "", "displayName": "Alice Nguyen", "passType": "Imagine Key Pass"},
           {"visualId": "pass-7869", "sku": "", "displayName": "Bob Nguyen", "passType": "Imagine Key Pass"},
           {"visualId": "pass-7870", "sku": "", "displayName": "Cara Nguyen", "passType": "Imagine Key Pass"},
           {"visualId": "pass-7416", "sku": "", "displayName": "Drew Nguyen", "passType": "Imagine Key Pass"}
         ],
         "pageText": ""}
        """
        let party = PassCaptureParser.parseDetectionJSON(raw)
        XCTAssertEqual(party?.passes.count, 4)
        XCTAssertEqual(party?.passes.map(\.visualId), ["998877667868", "998877667869", "998877667870", "998877667416"])
    }

    func testDistinctRealPassesWithTheSameGuestNameStaySeparate() {
        let passes = [
            pass(id: "VID1001", sku: "A", name: "Alice Nguyen", type: "Imagine Key Pass"),
            pass(id: "VID1002", sku: "B", name: "Alice Nguyen", type: "Imagine Key Pass")
        ]
        XCTAssertEqual(PassCaptureParser.deduplicated(passes).count, 2)
    }

    func testShortFixtureIdsAreNotTreatedAsVisibleSuffixes() {
        let passes = [
            pass(id: "pass-1", sku: "SKU", name: "Guest A", type: "Imagine Key"),
            pass(id: "pass-2", sku: "SKU", name: "Guest B", type: "Imagine Key")
        ]
        XCTAssertEqual(PassCaptureParser.deduplicated(passes).map(\.visualId), ["pass-1", "pass-2"])
        XCTAssertFalse(PassCaptureParser.isSyntheticVisualId("pass-1"))
        XCTAssertTrue(PassCaptureParser.isSyntheticVisualId("pass-7868"))
    }

    @MainActor
    func testStoredDuplicatePassesAreCollapsedOnLaunch() {
        let suite = "mkc.dedupe.launch.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let store = PersistenceStore(defaults: defaults)
        store.savePasses([
            pass(id: "998877667868", sku: "IMAGINE", name: "Alice Nguyen", type: "imagine-key-pass"),
            pass(id: "998877667869", sku: "IMAGINE", name: "Bob Nguyen", type: "imagine-key-pass"),
            pass(id: "998877667870", sku: "IMAGINE", name: "Cara Nguyen", type: "imagine-key-pass"),
            pass(id: "998877667416", sku: "IMAGINE", name: "Drew Nguyen", type: "imagine-key-pass"),
            pass(id: "pass-7868", sku: "", name: "Alice Nguyen", type: "Imagine Key Pass"),
            pass(id: "pass-7869", sku: "", name: "Bob Nguyen", type: "Imagine Key Pass"),
            pass(id: "pass-7870", sku: "", name: "Cara Nguyen", type: "Imagine Key Pass"),
            pass(id: "pass-7416", sku: "", name: "Drew Nguyen", type: "Imagine Key Pass")
        ])

        let model = AppModel(store: store, liveSession: false)
        XCTAssertEqual(model.passes.count, 4)
        XCTAssertEqual(store.loadPasses().count, 4)
        XCTAssertEqual(model.selectedPasses.count, 4)
        defaults.removePersistentDomain(forName: suite)
    }

    func testAuthenticationRequiredErrorNamesStatusAndEndpoint() {
        let raw = URLError(.userAuthenticationRequired)
        XCTAssertEqual((raw as NSError).code, -1013)
        let described = AvailabilityCheckError.describe(raw)
        XCTAssertFalse(described.contains("NSURLErrorDomain error -1013.)") && !described.contains("HTTP 401"), described)
        XCTAssertTrue(described.contains("HTTP 401"), described)
        XCTAssertTrue(described.contains("-1013"), described)
        XCTAssertTrue(described.localizedCaseInsensitiveContains("authentication required"), described)
        XCTAssertTrue(AvailabilityCheckError.isAuthenticationFailure(raw))

        let wrapped = AvailabilityCheckError.wrap(raw, endpoint: "availability v3")
        let message = AvailabilityCheckError.describe(wrapped)
        XCTAssertTrue(message.contains("availability v3"), message)
        XCTAssertTrue(message.contains("HTTP 401"), message)
        XCTAssertFalse(message == raw.localizedDescription)
    }

    func testHTTP401AvailabilityErrorIsNotTheRawURLSessionText() {
        let error = AvailabilityCheckError.authenticationRequired(endpoint: "availability v3", status: 401)
        XCTAssertTrue(error.message.contains("HTTP 401"))
        XCTAssertTrue(error.message.contains("availability v3"))
        XCTAssertTrue(error.authenticationFailure)
        XCTAssertNotEqual(error.localizedDescription, "The operation couldn’t be completed. (NSURLErrorDomain error -1013.)")
    }

    private func pass(id: String, sku: String, name: String, type: String) -> MagicKeyPass {
        MagicKeyPass(visualId: id, sku: sku, displayName: name, passType: type, isSelected: true)
    }
}
