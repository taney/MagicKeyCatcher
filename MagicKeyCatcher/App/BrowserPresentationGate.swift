import Foundation

/// Tracks whether the Disney browser may close. Navigation, capture, polling,
/// and spurious SwiftUI/UIKit dismissals never count as a user close.
struct BrowserPresentationGate: Equatable {
    private(set) var isPresented = false
    private(set) var userRequestedClose = false
    private(set) var lastNavigationURL: String?

    mutating func present() {
        userRequestedClose = false
        isPresented = true
    }

    mutating func noteNavigation(url: String?) {
        lastNavigationURL = url
    }

    mutating func noteCaptureOrRefresh() {
        // Intentionally does not change presentation.
    }

    mutating func userDidClose() {
        userRequestedClose = true
        isPresented = false
    }

    /// Returns true when the browser must be shown again because the close was not user-initiated.
    mutating func presentationEnded() -> Bool {
        if userRequestedClose {
            isPresented = false
            return false
        }
        isPresented = true
        return true
    }
}
