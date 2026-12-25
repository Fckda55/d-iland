import SwiftUI
import WebKit

enum AIProvider: String, CaseIterable, Identifiable {
    case chatGPT = "ChatGPT", claude = "Claude"
    var id: Self { self }
    var url: URL { URL(string: self == .chatGPT ? "https://chatgpt.com/" : "https://claude.ai/new")! }
    var domains: [String] { self == .chatGPT ? ["chatgpt.com", "openai.com"] : ["claude.ai", "anthropic.com"] }
}

/// One web view per service, kept alive so closing the island does not restart a sign-in or a chat.
@MainActor
enum AIWebStore {
    private static var views: [AIProvider: WKWebView] = [:]
    private static let popups = PopupHandler()

    static func view(for provider: AIProvider) -> WKWebView {
        if let view = views[provider] { return view }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        let view = WKWebView(frame: .zero, configuration: configuration)
        // Present as Safari: some sign-in pages refuse unknown embedded browsers.
        view.customUserAgent = "Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Safari/605.1.15"
        view.uiDelegate = popups
        view.allowsBackForwardNavigationGestures = true
        view.load(URLRequest(url: provider.url))
        views[provider] = view
        return view
    }

    /// Whether the service is writing an answer right now; nil when its page has not been opened.
    static func isAnswering(_ provider: AIProvider) async -> Bool? {
        guard let view = views[provider] else { return nil }
        let script = """
        !!document.querySelector('[data-testid="stop-button"],[data-is-streaming="true"],button[aria-label^="Stop"],button[aria-label^="Останов"],button[aria-label^="Прерв"]')
        """
        return try? await view.evaluateJavaScript(script) as? Bool
    }

    static func reload(_ provider: AIProvider) { view(for: provider).load(URLRequest(url: provider.url)) }

    /// Removes the cookies and storage of both services, which signs out of them.
    static func signOut(completion: @escaping () -> Void) {
        let store = WKWebsiteDataStore.default()
        let domains = AIProvider.allCases.flatMap(\.domains)
        store.fetchDataRecords(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes()) { records in
            let matching = records.filter { record in domains.contains { record.displayName.hasSuffix($0) } }
            store.removeData(ofTypes: WKWebsiteDataStore.allWebsiteDataTypes(), for: matching) {
                for provider in AIProvider.allCases where views[provider] != nil { reload(provider) }
                completion()
            }
        }
    }
}

/// Sign-in buttons that open a new window load in the same view instead of doing nothing.
@MainActor
private final class PopupHandler: NSObject, WKUIDelegate {
    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        webView.load(navigationAction.request)
        return nil
    }
}

struct AIWebView: NSViewRepresentable {
    let provider: AIProvider
    func makeNSView(context: Context) -> NSView { NSView() }
    func updateNSView(_ container: NSView, context: Context) {
        let web = AIWebStore.view(for: provider)
        guard web.superview !== container else { return }
        container.subviews.forEach { $0.removeFromSuperview() }
        web.frame = container.bounds
        web.autoresizingMask = [.width, .height]
        container.addSubview(web)
    }
}
