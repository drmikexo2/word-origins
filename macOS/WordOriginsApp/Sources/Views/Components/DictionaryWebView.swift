import SwiftUI
import WebKit

/// Renders Word Origins entry HTML using the exact `WordOrigins.css` stylesheet,
/// adapting to macOS Light & Dark mode and intercepting `x-dictionary:` links in-app.
struct DictionaryWebView: NSViewRepresentable {
    let bodyHTML: String
    let css: String
    var compact: Bool = false
    var onReferenceClick: ((_ entryId: String, _ bundleId: String, _ displayTerm: String) -> Void)?
    var onExternalLink: ((URL) -> Void)?

    func makeCoordinator() -> Coordinator {
        Coordinator(onReferenceClick: onReferenceClick, onExternalLink: onExternalLink)
    }

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.websiteDataStore = .nonPersistent()
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.navigationDelegate = context.coordinator
        webView.setValue(false, forKey: "drawsBackground")
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        context.coordinator.onReferenceClick = onReferenceClick
        context.coordinator.onExternalLink = onExternalLink

        let document = buildDocument()
        if context.coordinator.lastLoadedHTML != document {
            context.coordinator.lastLoadedHTML = document
            webView.loadHTMLString(document, baseURL: nil)
        }
    }

    private func buildDocument() -> String {
        let compactOverride = compact
            ? """
            body { margin: 0.4em 0.6em 0.6em; padding: 0.2em 0.4em; font-size: 11pt; }
            .source { display: none; }
            """
            : """
            body { background: transparent; margin: 0.8em 1.2em 1.6em; }
            a.term { color: inherit; text-decoration: underline; text-decoration-color: color-mix(in srgb, currentColor 35%, transparent); text-underline-offset: 2px; }
            a.term:hover { text-decoration-color: currentColor; }
            """

        // Click bridge captures clicked link label so missing-pack prompts know the exact term.
        let linkClickScript = """
        <script>
        document.addEventListener('click', function(e) {
            const a = e.target.closest('a');
            if (!a) return;
            const href = a.getAttribute('href') || '';
            if (href.startsWith('x-dictionary:r:')) {
                e.preventDefault();
                const text = encodeURIComponent((a.textContent || '').trim());
                window.location.href = href + '?term=' + text;
            }
        });
        </script>
        """

        return """
        <!DOCTYPE html>
        <html>
        <head>
            <meta charset="utf-8">
            <meta name="color-scheme" content="light dark">
            <style>\(css)\n\(compactOverride)</style>
        </head>
        <body>\(bodyHTML)\(linkClickScript)</body>
        </html>
        """
    }

    final class Coordinator: NSObject, WKNavigationDelegate {
        var lastLoadedHTML: String = ""
        var onReferenceClick: ((_ entryId: String, _ bundleId: String, _ displayTerm: String) -> Void)?
        var onExternalLink: ((URL) -> Void)?

        init(
            onReferenceClick: ((_ entryId: String, _ bundleId: String, _ displayTerm: String) -> Void)?,
            onExternalLink: ((URL) -> Void)?
        ) {
            self.onReferenceClick = onReferenceClick
            self.onExternalLink = onExternalLink
        }

        func webView(
            _ webView: WKWebView,
            decidePolicyFor navigationAction: WKNavigationAction,
            decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void
        ) {
            guard let url = navigationAction.request.url else {
                decisionHandler(.allow)
                return
            }
            if url.absoluteString == "about:blank" {
                decisionHandler(.allow)
                return
            }
            if url.scheme == "x-dictionary" {
                decisionHandler(.cancel)
                let raw = url.absoluteString
                let parts = raw.split(separator: "?", maxSplits: 1)
                let base = String(parts[0])
                var term = ""
                if parts.count == 2,
                   let comps = URLComponents(string: "http://local?\(parts[1])"),
                   let value = comps.queryItems?.first(where: { $0.name == "term" })?.value {
                    term = value
                }
                let segments = base.split(separator: ":")
                if segments.count >= 4, segments[1] == "r" {
                    onReferenceClick?(String(segments[2]), String(segments[3]), term)
                }
                return
            }
            if url.scheme == "http" || url.scheme == "https" {
                decisionHandler(.cancel)
                if let onExternalLink {
                    onExternalLink(url)
                } else {
                    DictionaryAppLauncher.openExternalURL(url)
                }
                return
            }
            decisionHandler(.cancel)
        }
    }
}
