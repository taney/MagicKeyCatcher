import Foundation
import WebKit

/// Owns the WebKit data store used by the Disney web views.
/// A missing identifier means the pre-reset default store, so an upgrade does
/// not sign the user out. Each reset moves to a new identified store and
/// deletes the previous one.
/// Reset steps that touch WebKit. Tests inject a fake so CI never waits on a
/// simulator data-store callback.
@MainActor
protocol DisneyDataStoreResetting: AnyObject {
    var currentIdentifier: UUID? { get }
    var wipesDefaultStore: Bool { get }
    func wipeDefaultStore() async
    func wipeIdentifiedStore(_ identifier: UUID) async
    func removeIdentifiedStore(_ identifier: UUID) async
    func adoptNewStore() -> UUID
    func cookieNames() async -> [String]
    func disneyCookieCount() async -> Int
    func setCookie(_ cookie: HTTPCookie) async
}

@MainActor
final class LiveDisneyDataStore: DisneyDataStoreResetting {
    var currentIdentifier: UUID? { DisneyWebsiteData.currentIdentifier }
    var wipesDefaultStore: Bool { DisneyWebsiteData.wipesDefaultStore }

    func wipeDefaultStore() async {
        await DisneyWebsiteData.wipe(WKWebsiteDataStore.default())
    }

    func wipeIdentifiedStore(_ identifier: UUID) async {
        // Wipe the retained store the web views actually used. A second
        // WKWebsiteDataStore(forIdentifier:) can miss data still held by the live store.
        let store = DisneyWebsiteData.currentIdentifier == identifier
            ? DisneyWebsiteData.activeStore()
            : WKWebsiteDataStore(forIdentifier: identifier)
        await DisneyWebsiteData.wipe(store)
    }

    func removeIdentifiedStore(_ identifier: UUID) async {
        await DisneyWebsiteData.removeStore(identifier: identifier)
    }

    func adoptNewStore() -> UUID {
        DisneyWebsiteData.adoptNewStore()
    }

    func cookieNames() async -> [String] {
        await DisneyWebsiteData.cookieNames()
    }

    func disneyCookieCount() async -> Int {
        await DisneyWebsiteData.disneyCookieCount()
    }

    func setCookie(_ cookie: HTTPCookie) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            DisneyWebsiteData.activeStore().httpCookieStore.setCookie(cookie) {
                continuation.resume()
            }
        }
    }
}

enum DisneyWebsiteData {
    static let identifierKey = "mkc.disney.datastore.id"
    static var defaults: UserDefaults = .standard
    /// The hosted unit-test app keeps its own web views on the default store.
    /// Tests that rotate an identified store set this false so that wipe cannot
    /// terminate the host process.
    static var wipesDefaultStore = true

    static var currentIdentifier: UUID? {
        guard let raw = defaults.string(forKey: identifierKey) else { return nil }
        return UUID(uuidString: raw)
    }

    /// One live store object. Creating a new `WKWebsiteDataStore(forIdentifier:)`
    /// and dropping it can kill the WebContent process that still uses that store.
    private static var retainedStore: WKWebsiteDataStore?
    private static var retainedIdentifier: UUID?
    private static var retainedDefault = false

    static func activeStore() -> WKWebsiteDataStore {
        if let currentIdentifier {
            if let retainedStore, retainedIdentifier == currentIdentifier {
                return retainedStore
            }
            let store = WKWebsiteDataStore(forIdentifier: currentIdentifier)
            retainedStore = store
            retainedIdentifier = currentIdentifier
            retainedDefault = false
            return store
        }
        if let retainedStore, retainedDefault {
            return retainedStore
        }
        let store = WKWebsiteDataStore.default()
        retainedStore = store
        retainedIdentifier = nil
        retainedDefault = true
        return store
    }

    /// Drop the retained store only after every web view using it is gone.
    static func releaseRetainedStore() {
        retainedStore = nil
        retainedIdentifier = nil
        retainedDefault = false
    }

    static func adoptNewStore() -> UUID {
        let identifier = UUID()
        defaults.set(identifier.uuidString, forKey: identifierKey)
        return identifier
    }

    static func removeStore(identifier: UUID) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            WKWebsiteDataStore.remove(forIdentifier: identifier) { _ in
                continuation.resume()
            }
        }
    }

    static func wipe(_ store: WKWebsiteDataStore) async {
        let finished = await withTaskGroup(of: Bool.self) { group in
            group.addTask { @MainActor in
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) {
                        continuation.resume()
                    }
                }
                return true
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: 8_000_000_000)
                return false
            }
            let first = await group.next() ?? false
            group.cancelAll()
            return first
        }
        if !finished {
            // The caller logs the timeout through the cookie count that follows.
        }
        let cookies = await allCookies(in: store)
        for cookie in cookies where isDisneyCookie(cookie) || true {
            await delete(cookie, from: store)
        }
        // A second pass catches cookies the first removal reported before the store settled.
        let remaining = await allCookies(in: store)
        for cookie in remaining {
            await delete(cookie, from: store)
        }
    }

    static func isDisneyCookie(_ cookie: HTTPCookie) -> Bool {
        let domain = cookie.domain.lowercased()
        return domain.contains("disney") || domain.contains("go.com")
    }

    static func allCookies(in store: WKWebsiteDataStore) async -> [HTTPCookie] {
        await withCheckedContinuation { continuation in
            store.httpCookieStore.getAllCookies { continuation.resume(returning: $0) }
        }
    }

    static func delete(_ cookie: HTTPCookie, from store: WKWebsiteDataStore) async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            store.httpCookieStore.delete(cookie) { continuation.resume() }
        }
    }

    static func disneyCookieCount() async -> Int {
        let webCookies = await allCookies(in: activeStore())
        let shared = HTTPCookieStorage.shared.cookies ?? []
        let names = (webCookies + shared).filter(isDisneyCookie).map { "\($0.domain)|\($0.name)" }
        return Set(names).count
    }

    static func cookieNames() async -> [String] {
        let cookies: [HTTPCookie] = await withCheckedContinuation { continuation in
            Task { @MainActor in
                activeStore().httpCookieStore.getAllCookies { continuation.resume(returning: $0) }
            }
        }
        return cookies.map(\.name)
    }
}
