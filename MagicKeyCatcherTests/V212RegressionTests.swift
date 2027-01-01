import SwiftUI
import XCTest
@testable import MagicKeyCatcher

final class V212RegressionTests: XCTestCase {
    func testDuoLayoutWidthIncludesTheStatusRailInset() {
        let size = CGSize(width: 540, height: 700)
        let insets = EdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 84)
        XCTAssertEqual(DuoLayout.layoutWidth(size: size, safeAreaInsets: insets), 624)
        XCTAssertTrue(DuoLayout.usesSplitLayout(size: size, safeAreaInsets: insets))
        XCTAssertFalse(DuoLayout.usesSplitLayout(size: CGSize(width: 390, height: 844), safeAreaInsets: EdgeInsets()))
    }

    func testInfoPlistDeclaresSceneLaunchScreenAndAllOrientations() throws {
        let plist = try loadInfoPlist()
        let launch = try XCTUnwrap(plist["UILaunchScreen"] as? [String: Any])
        XCTAssertEqual(launch["UIColorName"] as? String, "LaunchBackground")
        XCTAssertNil(plist["UIRequiresFullScreen"], "UIRequiresFullScreen can letterbox a 27.1 Duo build")

        let scene = try XCTUnwrap(plist["UIApplicationSceneManifest"] as? [String: Any])
        XCTAssertNotNil(scene["UISceneConfigurations"], "A hand-written SwiftUI plist still needs UISceneConfigurations")

        let orientations = try XCTUnwrap(plist["UISupportedInterfaceOrientations"] as? [String])
        XCTAssertEqual(Set(orientations), Set([
            "UIInterfaceOrientationPortrait",
            "UIInterfaceOrientationPortraitUpsideDown",
            "UIInterfaceOrientationLandscapeLeft",
            "UIInterfaceOrientationLandscapeRight"
        ]))
    }

    func testBlankTerminatedPageIsRecoveredByLoadingAgain() {
        XCTAssertFalse(BrowserNavigationPolicy.shouldReloadAfterProcessTermination(reloads: 0))
        XCTAssertFalse(
            BrowserNavigationPolicy.shouldReloadAfterProcessTermination(
                reloads: BrowserNavigationPolicy.maxProcessReloads
            )
        )
    }

    @MainActor
    func testSecondSessionResetStillClearsPassesAndKeepsTheWatchlist() async {
        let suite = "mkc.v212.tests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        defer { defaults.removePersistentDomain(forName: suite) }

        let store = PersistenceStore(defaults: defaults)
        let model = AppModel(store: store, liveSession: false, activityLog: ActivityLog(defaults: defaults))
        model.addWatch(date: "2027-01-04", park: .either)
        model.session.ingestDetectionJSON("""
        {"signedIn": true, "loginRequired": false, "loginPage": false, "pageURL": "https://disneyland.disney.go.com/entry-reservation/add/select-party", "passes": [
          {"visualId": "pass-a", "sku": "81058R", "displayName": "Guest A", "passType": "imagine-key-pass"}
        ]}
        """)
        model.mergeDetectedPasses()
        XCTAssertFalse(model.passes.isEmpty)

        await model.clearSessionAndCookies(openSignIn: false)
        XCTAssertTrue(model.passes.isEmpty)
        XCTAssertEqual(model.watchlist.map(\.date), ["2027-01-04"])

        model.session.ingestDetectionJSON("""
        {"signedIn": true, "loginRequired": false, "loginPage": false, "pageURL": "https://disneyland.disney.go.com/entry-reservation/add/select-party", "passes": [
          {"visualId": "pass-a", "sku": "81058R", "displayName": "Guest A", "passType": "imagine-key-pass"}
        ]}
        """)
        model.mergeDetectedPasses()
        await model.clearSessionAndCookies(openSignIn: false)
        await model.clearSessionAndCookies(openSignIn: false)

        XCTAssertTrue(model.passes.isEmpty)
        XCTAssertTrue(model.session.detectedPasses.isEmpty)
        XCTAssertEqual(model.watchlist.map(\.date), ["2027-01-04"])
        XCTAssertEqual(store.loadWatchlist().map(\.date), ["2027-01-04"])
    }

    private func loadInfoPlist() throws -> [String: Any] {
        let url = URL(fileURLWithPath: #filePath)
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("MagicKeyCatcher/Info.plist")
        let data = try Data(contentsOf: url)
        let object = try PropertyListSerialization.propertyList(from: data, options: [], format: nil)
        return try XCTUnwrap(object as? [String: Any])
    }
}
