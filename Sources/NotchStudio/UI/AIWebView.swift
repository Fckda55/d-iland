import SwiftUI
import WebKit

enum AIProvider: String, CaseIterable, Identifiable {
    case gemini = "Gemini", deepSeek = "DeepSeek"
    var id: String { rawValue }
    var url: URL { URL(string: self == .gemini ? "https://gemini.google.com/app" : "https://chat.deepseek.com/")! }
}

/// One web view per provider, kept alive so collapsing the island does not restart a sign-in.
@MainActor
enum AIWebStore {
    private static var views: [AIProvider: WKWebView] = [:]
    static func view(for provider: AIProvider) -> WKWebView {
        if let view = views[provider] { return view }
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.load(URLRequest(url: provider.url))
        views[provider] = view
        return view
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
