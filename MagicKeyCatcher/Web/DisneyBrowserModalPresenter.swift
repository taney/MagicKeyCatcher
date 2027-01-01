import SwiftUI
import UIKit

/// Presents the Disney WKWebView in a UIKit modal so parent SwiftUI re-renders
/// from polling, capture, or calendar navigation cannot dismiss it.
struct DisneyBrowserModalPresenter: UIViewControllerRepresentable {
    var isPresented: Bool
    var bookingDate: String?
    var model: AppModel
    var session: DisneySessionController
    var onUserDismiss: () -> Void
    /// Incremented every time the user asks to open the Disney browser, so a tap
    /// retries presentation even when `isPresented` was already true.
    var presentationRequest: Int = 0

    func makeCoordinator() -> Coordinator {
        Coordinator(onUserDismiss: onUserDismiss)
    }

    func makeUIViewController(context: Context) -> UIViewController {
        let host = UIViewController()
        host.view.backgroundColor = .clear
        host.view.isUserInteractionEnabled = false
        return host
    }

    func updateUIViewController(_ host: UIViewController, context: Context) {
        context.coordinator.onUserDismiss = onUserDismiss
        context.coordinator.model = model
        context.coordinator.session = session
        context.coordinator.bookingDate = bookingDate
        if context.coordinator.lastSeenRequest != presentationRequest {
            context.coordinator.lastSeenRequest = presentationRequest
            context.coordinator.busyRetries = 0
            context.coordinator.droppedPresentationRetries = 0
        }
        context.coordinator.presentationRequest = presentationRequest

        if isPresented {
            context.coordinator.presentIfNeeded(from: host)
        } else {
            context.coordinator.userInitiatedDismiss = true
            context.coordinator.dismissIfNeeded(from: host)
        }
    }

    final class Coordinator: NSObject, UIAdaptivePresentationControllerDelegate {
        var onUserDismiss: () -> Void
        var model: AppModel?
        var session: DisneySessionController?
        var bookingDate: String?
        var presented: UIViewController?
        var userInitiatedDismiss = false
        static let browserIdentifier = "mkc.disneyBrowser"
        var presentationRequest = 0
        private var retryScheduled = false
        var droppedPresentationRetries = 0
        var busyRetries = 0
        var lastSeenRequest = -1

        init(onUserDismiss: @escaping () -> Void) {
            self.onUserDismiss = onUserDismiss
        }

        func presentIfNeeded(from host: UIViewController) {
            userInitiatedDismiss = false
            guard let model, let session else { return }
            if let presented, presented.presentingViewController != nil {
                return
            }
            // Present from the view controller that is actually on screen. The
            // zero-size background host can sit outside the presented hierarchy
            // (for example under the iPhone Duo tab layout), and UIKit silently
            // refuses `present` from a controller that is not in the window.
            guard let presenter = Self.topPresenter(startingFrom: host) else {
                scheduleRetry(from: host)
                return
            }
            if presenter.presentedViewController != nil || presenter.isBeingDismissed || presenter.isBeingPresented {
                scheduleRetry(from: host)
                return
            }

            let sheet = DisneyBrowserSheet(bookingDate: bookingDate)
                .environmentObject(model)
                .environmentObject(session)
            let controller = UIHostingController(rootView: sheet)
            controller.modalPresentationStyle = .pageSheet
            controller.restorationIdentifier = Self.browserIdentifier
            controller.presentationController?.delegate = self
            presented = controller
            presenter.present(controller, animated: true) { [weak self, weak controller] in
                controller?.presentationController?.delegate = self
            }
            // If UIKit dropped the presentation, try again shortly.
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { [weak self, weak controller, weak host] in
                guard let self, let controller, let host else { return }
                guard !self.userInitiatedDismiss, self.model?.isBrowserPresented == true else { return }
                if self.presented === controller, controller.presentingViewController == nil, !self.userInitiatedDismiss {
                    self.presented = nil
                    guard self.droppedPresentationRetries < 5 else { return }
                    self.droppedPresentationRetries += 1
                    self.presentIfNeeded(from: host)
                } else if controller.presentingViewController != nil {
                    self.droppedPresentationRetries = 0
                }
            }
        }

        private func scheduleRetry(from host: UIViewController) {
            guard !retryScheduled, busyRetries < 25 else { return }
            busyRetries += 1
            retryScheduled = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self, weak host] in
                guard let self else { return }
                self.retryScheduled = false
                guard let host, !self.userInitiatedDismiss, self.model?.isBrowserPresented == true else { return }
                self.presentIfNeeded(from: host)
            }
        }

        static func topPresenter(startingFrom host: UIViewController) -> UIViewController? {
            let window = host.view.window
                ?? UIApplication.shared.connectedScenes
                    .compactMap { $0 as? UIWindowScene }
                    .flatMap(\.windows)
                    .first(where: \.isKeyWindow)
            guard var top = window?.rootViewController ?? (host.view.window != nil ? host : nil) else {
                return nil
            }
            while let next = top.presentedViewController, !next.isBeingDismissed {
                top = next
            }
            return top
        }

        /// True when the Disney browser sheet is currently attached to the screen.
        static func isBrowserOnScreen() -> Bool {
            let windows = UIApplication.shared.connectedScenes
                .compactMap { $0 as? UIWindowScene }
                .flatMap(\.windows)
            for window in windows {
                var current = window.rootViewController
                while let controller = current {
                    if controller.restorationIdentifier == browserIdentifier {
                        return true
                    }
                    current = controller.presentedViewController
                }
            }
            return false
        }

        func dismissIfNeeded(from host: UIViewController) {
            guard userInitiatedDismiss else { return }
            retryScheduled = false
            busyRetries = 25
            droppedPresentationRetries = 5
            // The sheet is presented from the top on-screen controller, which may
            // not be this background host, so dismiss the sheet we presented.
            let controller = presented ?? host.presentedViewController
            presented = nil
            if let controller, controller.presentingViewController != nil {
                controller.dismiss(animated: true)
            }
        }

        func presentationControllerDidDismiss(_ presentationController: UIPresentationController) {
            presented = nil
            userInitiatedDismiss = true
            onUserDismiss()
        }

        func presentationControllerShouldDismiss(_ presentationController: UIPresentationController) -> Bool {
            true
        }
    }
}
