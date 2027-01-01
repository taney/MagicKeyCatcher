import Foundation

/// Decides whether the Disney browser may start a new document load.
/// A load is skipped when the web view is already on that page, already loading,
/// or has used up its automatic attempt budget.
enum BrowserNavigationPolicy {
    static let maxAutomaticLoads = 2
    static let maxProcessReloads = 1

    static func normalized(_ url: URL?) -> String {
        guard let url else { return "" }
        var value = url.absoluteString.lowercased()
        if let hash = value.firstIndex(of: "#") {
            value = String(value[..<hash])
        }
        while value.hasSuffix("/") {
            value.removeLast()
        }
        return value
    }

    static func isSameDocument(_ current: URL?, _ target: URL) -> Bool {
        let left = normalized(current)
        let right = normalized(target)
        return !left.isEmpty && left == right
    }

    /// Automatic loads (first open, recovery) must not restart a page that is
    /// already showing or still loading, and must stop after `maxAutomaticLoads`.
    static func shouldStartAutomaticLoad(
        currentURL: URL?,
        targetURL: URL,
        isLoading: Bool,
        attempts: Int
    ) -> Bool {
        if attempts >= maxAutomaticLoads { return false }
        if isLoading { return false }
        if isSameDocument(currentURL, targetURL) { return false }
        if let currentURL, currentURL.absoluteString != "about:blank", !normalized(currentURL).isEmpty {
            // A Disney document is already present. Do not replace it just
            // because the sheet opened again.
            if currentURL.host?.contains("disney") == true { return false }
        }
        return true
    }

    /// A terminated party page stays on the stopped message. Reloading it
    /// immediately hits the same crash and hides the page the user was using.
    static func shouldReloadAfterProcessTermination(reloads: Int) -> Bool {
        _ = reloads
        return false
    }
}
