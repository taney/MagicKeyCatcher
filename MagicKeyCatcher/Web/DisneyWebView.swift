import SwiftUI
import WebKit

struct DisneyWebView: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> WKWebView {
        webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

struct HiddenSessionWebView: UIViewRepresentable {
    let webView: WKWebView

    func makeUIView(context: Context) -> WKWebView {
        webView.isOpaque = false
        webView.backgroundColor = .clear
        return webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

struct DisneyBrowserWebView: UIViewRepresentable {
    let webView: WKWebView

    func makeCoordinator() -> Coordinator {
        Coordinator(webView: webView)
    }

    func makeUIView(context: Context) -> WKWebView {
        webView
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {
        // Keep the same WKWebView instance. Recreating or swapping it would
        // drop the Disney session and can collapse the presenting sheet.
        if uiView !== webView {
            return
        }
    }

    final class Coordinator {
        let webView: WKWebView
        init(webView: WKWebView) {
            self.webView = webView
        }
    }
}
