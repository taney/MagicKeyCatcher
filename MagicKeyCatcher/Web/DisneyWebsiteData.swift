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
        _ = await awaitCallback(seconds: 6, fallback: false) { finish in
            WKWebsiteDataStore.remove(forIdentifier: identifier) { _ in
                finish(true)
            }
        }
    }

    static func wipe(_ store: WKWebsiteDataStore) async {
        _ = await awaitCallback(seconds: 8, fallback: false) { finish in
            store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast) {
                finish(true)
            }
        }
        let cookies = await allCookies(in: store)
        for cookie in cookies {
            await delete(cookie, from: store)
        }
        // A second pass catches cookies the first removal reported before the store settled.
        let remaining = await allCookies(in: store)
        for cookie in remaining {
            await delete(cookie, from: store)
        }
    }

    /// Resumes once. A WebKit callback that never arrives must not hang reset,
    /// and a late callback must not resume the same continuation twice.
    static func awaitCallback<T>(seconds: Double, fallback: T, start: (@escaping (T) -> Void) -> Void) async -> T {
        let box = CallbackBox<T>()
        return await withCheckedContinuation { continuation in
            box.attach(continuation)
            start { value in box.resume(value) }
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
                box.resume(fallback)
            }
        }
    }

    static func isDisneyCookie(_ cookie: HTTPCookie) -> Bool {
        let domain = cookie.domain.lowercased()
        return domain.contains("disney") || domain.contains("go.com")
    }

    static func allCookies(in store: WKWebsiteDataStore) async -> [HTTPCookie] {
        await awaitCallback(seconds: 4, fallback: []) { finish in
            store.httpCookieStore.getAllCookies { finish($0) }
        }
    }

    static func delete(_ cookie: HTTPCookie, from store: WKWebsiteDataStore) async {
        _ = await awaitCallback(seconds: 4, fallback: false) { finish in
            store.httpCookieStore.delete(cookie) { finish(true) }
        }
    }

    static func disneyCookieCount() async -> Int {
        let webCookies = await allCookies(in: activeStore())
        let shared = HTTPCookieStorage.shared.cookies ?? []
        let names = (webCookies + shared).filter(isDisneyCookie).map { "\($0.domain)|\($0.name)" }
        return Set(names).count
    }

    static func cookieNames() async -> [String] {
        await allCookies(in: activeStore()).map(\.name)
    }
}

/// One-shot continuation. Timeout and the WebKit callback can race.
private final class CallbackBox<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var continuation: CheckedContinuation<T, Never>?

    func attach(_ continuation: CheckedContinuation<T, Never>) {
        lock.lock()
        self.continuation = continuation
        lock.unlock()
    }

    func resume(_ value: T) {
        lock.lock()
        let continuation = self.continuation
        self.continuation = nil
        lock.unlock()
        continuation?.resume(returning: value)
    }
}
