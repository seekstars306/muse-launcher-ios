import SwiftUI
import WebKit

/// Mounts the currently active account's `WKWebView` inside a persistent container view
/// so switching accounts swaps subviews instantaneously without tearing down or reloading WebViews.
struct AccountWebViewContainer: UIViewRepresentable {
    let webView: WKWebView?

    func makeUIView(context: Context) -> UIView {
        let container = UIView()
        container.backgroundColor = .clear
        return container
    }

    func updateUIView(_ container: UIView, context: Context) {
        guard let target = webView else {
            container.subviews.forEach { $0.removeFromSuperview() }
            return
        }
        if container.subviews.first === target && container.subviews.count == 1 {
            return
        }
        container.subviews.forEach { $0.removeFromSuperview() }
        target.translatesAutoresizingMaskIntoConstraints = false
        container.addSubview(target)
        NSLayoutConstraint.activate([
            target.leadingAnchor.constraint(equalTo: container.leadingAnchor),
            target.trailingAnchor.constraint(equalTo: container.trailingAnchor),
            target.topAnchor.constraint(equalTo: container.topAnchor),
            target.bottomAnchor.constraint(equalTo: container.bottomAnchor)
        ])
    }
}

/// Dedicated sheet wrapper for OAuth / login popups sharing the parent account's `WKWebViewConfiguration`.
struct PopupWebViewSheet: View {
    let webView: WKWebView
    let title: String
    let onClose: () -> Void

    var body: some View {
        NavigationStack {
            AccountWebViewContainer(webView: webView)
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle(title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button(action: onClose) {
                            Image(systemName: "xmark")
                        }
                    }
                }
        }
    }
}
