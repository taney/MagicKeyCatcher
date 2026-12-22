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

        init(onUserDismiss: @escaping () -> Void) {
            self.onUserDismiss = onUserDismiss
        }

        func presentIfNeeded(from host: UIViewController) {
            userInitiatedDismiss = false
            guard let model, let session else { return }
            if let presented, presented.presentingViewController != nil {
                return
            }
            guard host.presentedViewController == nil else { return }

            let sheet = DisneyBrowserSheet(bookingDate: bookingDate)
                .environmentObject(model)
                .environmentObject(session)
            let controller = UIHostingController(rootView: sheet)
            controller.modalPresentationStyle = .pageSheet
            controller.presentationController?.delegate = self
            presented = controller
            host.present(controller, animated: true)
        }

        func dismissIfNeeded(from host: UIViewController) {
            guard userInitiatedDismiss else { return }
            let controller = host.presentedViewController ?? presented
            presented = nil
            controller?.dismiss(animated: true)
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
