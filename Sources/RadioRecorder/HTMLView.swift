import SwiftUI
import WebKit

struct HTMLView: NSViewRepresentable {
    let html: String

    func makeNSView(context: Context) -> WKWebView {
        let config = WKWebViewConfiguration()
        config.preferences.setValue(true, forKey: "allowFileAccessFromFileURLs")
        let webView = WKWebView(frame: .zero, configuration: config)
        webView.setValue(false, forKey: "drawsBackground")  // transparent background
        return webView
    }

    func updateNSView(_ webView: WKWebView, context: Context) {
        let isDark = NSApp.effectiveAppearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
        let textColor  = isDark ? "#e8e8e8" : "#1a1a1a"
        let linkColor  = isDark ? "#4da6ff" : "#0066cc"

        let styled = """
        <!DOCTYPE html>
        <html>
        <head>
        <meta charset="utf-8">
        <style>
          body {
            font-family: -apple-system, sans-serif;
            font-size: 13px;
            line-height: 1.6;
            color: \(textColor);
            background: transparent;
            margin: 0; padding: 0;
            word-wrap: break-word;
          }
          a { color: \(linkColor); text-decoration: none; }
          a:hover { text-decoration: underline; }
          img { max-width: 100%; height: auto; border-radius: 4px; }
          p { margin: 0 0 8px 0; }
          br + br { display: block; margin-top: 4px; content: ""; }
        </style>
        </head>
        <body>\(html)</body>
        </html>
        """
        webView.loadHTMLString(styled, baseURL: nil)
    }
}
