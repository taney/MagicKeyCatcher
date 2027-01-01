import Foundation
import WebKit

/// Owns the WebKit data store used by the Disney web views.
/// A missing identifier means the pre-reset default store, so an upgrade does
/// not sign the user out. Each reset moves to a new identified store and
/// deletes the previous one.
enum DisneyWebsiteData {
    static let identifierKey = "mkc.disney.datastore.id"
    static var defaults: UserDefaults = .standard

    static var currentIdentifier: UUID? {
        guard let raw = defaults.string(forKey: identifierKey) else { return nil }
        return UUID(uuidString: raw)
    }

    static func activeStore() -> WKWebsiteDataStore {
        if let currentIdentifier {
            return WKWebsiteDataStore(forIdentifier: currentIdentifier)
        }
        return .default()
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
        await store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), modifiedSince: .distantPast)
        let cookies: [HTTPCookie] = await withCheckedContinuation { continuation in
            store.httpCookieStore.getAllCookies { continuation.resume(returning: $0) }
        }
        for cookie in cookies {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                store.httpCookieStore.delete(cookie) { continuation.resume() }
            }
        }
    }

    static func cookieNames() async -> [String] {
        let cookies: [HTTPCookie] = await withCheckedContinuation { continuation in
            activeStore().httpCookieStore.getAllCookies { continuation.resume(returning: $0) }
        }
        return cookies.map(\.name)
    }
}
