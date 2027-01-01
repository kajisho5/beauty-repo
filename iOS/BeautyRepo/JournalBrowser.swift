import SwiftUI
import UIKit
import WebKit
import AVFoundation

/// Only the local, versioned journal can invoke device services. External links
/// go to the user's browser and never inherit the journal's script handlers.
struct JournalBrowser: UIViewRepresentable {
    @Binding var state: PageState
    @Binding var showPrivacy: Bool

    static var entry: URL? {
        Bundle.main.url(forResource: "index", withExtension: "html", subdirectory: "Web")
    }

    static func isLocal(_ url: URL?) -> Bool {
        guard let url, url.isFileURL, let entry else { return false }
        return url.resolvingSymlinksInPath().path == entry.resolvingSymlinksInPath().path
    }

    func makeCoordinator() -> Coordinator {
        Coordinator(state: $state, showPrivacy: $showPrivacy)
    }

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        configuration.defaultWebpagePreferences.allowsContentJavaScript = true
        let controller = configuration.userContentController
        controller.addScriptMessageHandler(context.coordinator, contentWorld: .page, name: "privacy")
        controller.addScriptMessageHandler(context.coordinator, contentWorld: .page, name: "draft")
        DeviceActions.install(in: controller)
        let browser = WKWebView(frame: .zero, configuration: configuration)
        browser.uiDelegate = context.coordinator
        browser.navigationDelegate = context.coordinator
        browser.scrollView.contentInsetAdjustmentBehavior = .never
        browser.scrollView.isScrollEnabled = false
        browser.scrollView.bounces = false
        browser.allowsBackForwardNavigationGestures = false
        browser.allowsLinkPreview = false
        browser.isOpaque = false
        browser.backgroundColor = .white
        if let file = Self.entry {
            browser.loadFileURL(file, allowingReadAccessTo: file.deletingLastPathComponent())
        } else {
            let coordinator = context.coordinator
            DispatchQueue.main.async { coordinator.state.wrappedValue = .failed }
        }
        return browser
    }

    func updateUIView(_ browser: WKWebView, context: Context) {}

    static func dismantleUIView(_ browser: WKWebView, coordinator: Coordinator) {
        browser.stopLoading()
        browser.navigationDelegate = nil
        browser.uiDelegate = nil
        let controller = browser.configuration.userContentController
        for name in ["draft", "privacy", "deviceActions"] {
            controller.removeScriptMessageHandler(forName: name, contentWorld: .page)
        }
        controller.removeAllUserScripts()
        browser.setCameraCaptureState(.none, completionHandler: nil)
    }

    @MainActor
    final class Coordinator: NSObject, WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandlerWithReply {
        let state: Binding<PageState>
        let showPrivacy: Binding<Bool>

        init(state: Binding<PageState>, showPrivacy: Binding<Bool>) {
            self.state = state
            self.showPrivacy = showPrivacy
            super.init()
        }

        func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
            guard JournalBrowser.isLocal(webView.url) else { return }
            state.wrappedValue = .ready
        }

        func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
            if (error as NSError).code != NSURLErrorCancelled { state.wrappedValue = .failed }
        }

        func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!,
                     withError error: Error) {
            if (error as NSError).code != NSURLErrorCancelled { state.wrappedValue = .failed }
        }

        func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
            state.wrappedValue = .failed
        }

        private func external(_ action: WKNavigationAction, from webView: WKWebView) {
            guard JournalBrowser.isLocal(webView.url), action.sourceFrame.isMainFrame,
                  let url = action.request.url, let scheme = url.scheme?.lowercased(),
                  ["https", "http"].contains(scheme), url.user == nil, url.password == nil,
                  let host = url.host, !host.isEmpty else { return }
            UIApplication.shared.open(url, options: [:], completionHandler: nil)
        }

        func webView(_ webView: WKWebView, decidePolicyFor navigationAction: WKNavigationAction,
                     decisionHandler: @escaping @MainActor @Sendable (WKNavigationActionPolicy) -> Void) {
            if navigationAction.targetFrame?.isMainFrame == true,
               JournalBrowser.isLocal(navigationAction.request.url) {
                decisionHandler(.allow)
                return
            }
            if navigationAction.targetFrame == nil || navigationAction.navigationType == .linkActivated {
                external(navigationAction, from: webView)
            }
            decisionHandler(.cancel)
        }

        func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration,
                     for navigationAction: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
            if navigationAction.targetFrame == nil { external(navigationAction, from: webView) }
            return nil
        }

        func webView(_ webView: WKWebView, requestMediaCapturePermissionFor origin: WKSecurityOrigin,
                     initiatedByFrame frame: WKFrameInfo, type: WKMediaCaptureType,
                     decisionHandler: @escaping @MainActor @Sendable (WKPermissionDecision) -> Void) {
            guard type == .camera, frame.isMainFrame, JournalBrowser.isLocal(webView.url),
                  JournalBrowser.isLocal(frame.request.url) else {
                decisionHandler(.deny)
                return
            }
            Task { @MainActor in
                let allowed = await AVCaptureDevice.requestAccess(for: .video)
                decisionHandler(allowed && JournalBrowser.isLocal(webView.url) ? .grant : .deny)
            }
        }

        func userContentController(_ userContentController: WKUserContentController,
                                   didReceive message: WKScriptMessage,
                                   replyHandler: @escaping @MainActor @Sendable (Any?, String?) -> Void) {
            guard message.frameInfo.isMainFrame, JournalBrowser.isLocal(message.webView?.url) else {
                return replyHandler(nil, "この画面では操作できません。")
            }
            switch message.name {
            case "privacy":
                showPrivacy.wrappedValue = true
                replyHandler(true, nil)
            case "draft":
                guard let memo = message.body as? String, memo.utf8.count <= 32_768 else {
                    return replyHandler(nil, "メモを短くしてください。")
                }
                Task { @MainActor in
                    let result = await ReportAssistant.suggest(memo)
                    let response: [String: Any] = ["body": result.body, "generated": result.generated]
                    replyHandler(response, nil)
                }
            default:
                replyHandler(nil, "操作を確認してください。")
            }
        }
    }
}
