import UIKit
import SwiftUI
import WebKit

// MARK: - ナビゲーションポリシー（許可リスト方式）

enum XWebPolicy {
    static let composeURL = URL(string: "https://x.com/intent/tweet")!
    static let notificationsURL = URL(string: "https://x.com/notifications")!

    enum Decision {
        case allow
        case block(BlockReason)
    }

    enum BlockReason {
        /// /home や / などタイムライン系
        case timeline
        /// その他の禁止ページ（投稿詳細・検索・外部サイト等）
        case other
    }

    static func evaluate(_ url: URL) -> Decision {
        guard let host = url.host?.lowercased() else { return .block(.other) }

        if isXHost(host) {
            let path = normalizedPath(url)

            // 投稿専用フロー
            if path == "/intent/tweet" || path.hasPrefix("/intent/tweet/") { return .allow }
            if path.hasPrefix("/compose/") { return .allow }

            // ログイン・ログアウト
            if isLoginPath(path) { return .allow }

            // 通知ページ（このアプリで唯一許可する閲覧ページ）
            if path == "/notifications" { return .allow }

            // タイムライン系は明示的にブロック
            if path == "/home" || path == "/" || path.isEmpty { return .block(.timeline) }

            return .block(.other)
        }

        // ログインに必要な外部認証プロバイダ
        if host == "accounts.google.com" || host.hasPrefix("accounts.google.") ||
            host == "appleid.apple.com" || host == "accounts.youtube.com" {
            return .allow
        }

        // X の CDN（iframe・画像などのサブフレーム用）
        if host == "twimg.com" || host.hasSuffix(".twimg.com") { return .allow }

        return .block(.other)
    }

    static func isXHost(_ host: String) -> Bool {
        ["x.com", "www.x.com", "twitter.com", "www.twitter.com", "mobile.twitter.com"].contains(host)
    }

    static func isLoginPath(_ path: String) -> Bool {
        path == "/login" || path.hasPrefix("/i/flow/login") ||
        path == "/logout" || path.hasPrefix("/i/flow/logout") ||
        path.hasPrefix("/i/jf/")   // X の新しいログイン/オンボーディングフロー
    }

    static func isLoginFlow(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased(), isXHost(host) else { return false }
        return isLoginPath(normalizedPath(url))
    }

    static func isComposeURL(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased(), isXHost(host) else { return false }
        let path = normalizedPath(url)
        return path == "/intent/tweet" || path.hasPrefix("/compose/")
    }

    static func isNotificationsURL(_ url: URL) -> Bool {
        guard let host = url.host?.lowercased(), isXHost(host) else { return false }
        return normalizedPath(url) == "/notifications"
    }

    /// 末尾スラッシュを除いた小文字パス
    static func normalizedPath(_ url: URL) -> String {
        var path = url.path.lowercased()
        while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
        return path
    }
}

// MARK: - WebView コントローラ

@MainActor
final class PosterWebController: NSObject, ObservableObject,
                               WKNavigationDelegate, WKUIDelegate, WKScriptMessageHandler {

    enum CompletionOverlay: Equatable {
        case posted       // 投稿完了
        case loggedIn     // ログイン完了
        case blockedPage  // その他の禁止ページ
    }

    @Published var overlay: CompletionOverlay?
    @Published var currentURL: URL?
    @Published var estimatedProgress: Double = 0
    @Published var isLoading = false

    let webView: WKWebView

    private let messageProxy: ScriptMessageProxy
    private var urlObservation: NSKeyValueObservation?
    private var progressObservation: NSKeyValueObservation?
    private var loadingObservation: NSKeyValueObservation?

    private var sawLoginFlow = false   // 直前がログインフローだったか
    private var wasOnCompose = false   // 直前が投稿画面だったか（通知からの /home 誤判定防止）
    private var lastBlockAt: Date?     // JS フックと KVO の二重発火防止

    // Safari 相当の UA（埋め込み WebView 拒否を避けるため）
    private static let userAgent =
        "Mozilla/5.0 (iPhone; CPU iPhone OS 17_5 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/17.5 Mobile/15E148 Safari/604.1"

    init(dataStore: WKWebsiteDataStore) {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = dataStore   // ★ アカウントごとに Cookie を分離
        configuration.preferences.javaScriptCanOpenWindowsAutomatically = false
        configuration.allowsInlineMediaPlayback = true

        // SPA 対策: pushState / replaceState をフックしてネイティブへ URL 通知
        configuration.userContentController.addUserScript(
            WKUserScript(source: Self.spaHookJS, injectionTime: .atDocumentEnd, forMainFrameOnly: true)
        )
        // 「アプリで開く」バナーを隠す（ベストエフォート）
        configuration.userContentController.addUserScript(
            WKUserScript(source: Self.hideAppBannerJS, injectionTime: .atDocumentEnd, forMainFrameOnly: false)
        )

        let proxy = ScriptMessageProxy()
        configuration.userContentController.add(proxy, name: "urlChanged")

        webView = WKWebView(frame: .zero, configuration: configuration)
        messageProxy = proxy

        super.init()

        messageProxy.handler = self
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = false  // スワイプで TL に戻るのを防止
        webView.allowsLinkPreview = false                    // 長押しプレビューで TL が見えるのを防止
        webView.customUserAgent = Self.userAgent

        // バックアップ監視: URL / 進捗 / ローディング
        urlObservation = webView.observe(\.url, options: [.new]) { [weak self] _, change in
            guard let url = change.newValue ?? nil else { return }
            Task { @MainActor [weak self] in self?.handleURLChange(url) }
        }
        progressObservation = webView.observe(\.estimatedProgress, options: [.new]) { [weak self] _, change in
            let value = change.newValue ?? 0
            Task { @MainActor [weak self] in self?.estimatedProgress = value }
        }
        loadingObservation = webView.observe(\.isLoading, options: [.new]) { [weak self] _, change in
            let value = change.newValue ?? false
            Task { @MainActor [weak self] in self?.isLoading = value }
        }

        loadCompose()   // ★ 起動時に投稿専用 URL をロード（要件②）
    }

    // MARK: - ユーザー操作

    /// 再読み込みボタン: 新品の投稿画面に戻る（要件⑤）
    func reloadCompose() {
        overlay = nil
        loadCompose()
    }

    /// 🔔 ボタン: 通知ページ
    func openNotifications() {
        overlay = nil
        webView.load(URLRequest(url: XWebPolicy.notificationsURL))
    }

    /// 完了オーバーレイのボタン（投稿画面は裏で準備済み）
    func dismissOverlay() {
        overlay = nil
    }

    var isOnNotifications: Bool {
        currentURL.map { XWebPolicy.isNotificationsURL($0) } ?? false
    }

    private func loadCompose() {
        webView.load(URLRequest(url: XWebPolicy.composeURL))
    }

    // MARK: - URL 監視（SPA 対策の中核）

    private func handleURLChange(_ url: URL) {
        currentURL = url
        if XWebPolicy.isLoginFlow(url) { sawLoginFlow = true }
        if XWebPolicy.isComposeURL(url) { sawLoginFlow = false; wasOnCompose = true }
        if XWebPolicy.isNotificationsURL(url) { wasOnCompose = false }

        if case .block(let reason) = XWebPolicy.evaluate(url) {
            handleBlockedNavigation(reason: reason)
        }
    }

    private func handleBlockedNavigation(reason: XWebPolicy.BlockReason) {
        if overlay != nil { return }
        if let last = lastBlockAt, Date().timeIntervalSince(last) < 1.0 { return }
        lastBlockAt = Date()

        switch reason {
        case .timeline:
            if sawLoginFlow {
                overlay = .loggedIn
            } else {
                overlay = wasOnCompose ? .posted : .blockedPage
            }
        case .other:
            overlay = .blockedPage
        }
        sawLoginFlow = false

        // 裏側で投稿画面を再読み込みして準備（要件④）
        Task { @MainActor [weak self] in self?.loadCompose() }
    }

    // MARK: - WKNavigationDelegate

    func webView(_ webView: WKWebView,
                 decidePolicyFor navigationAction: WKNavigationAction,
                 decisionHandler: @escaping (WKNavigationActionPolicy) -> Void) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.cancel)
            return
        }

        if url.scheme == "about" {   // about:blank 等は許可
            decisionHandler(.allow)
            return
        }

        // 新規ウィンドウ（_blank / ポップアップ）は作らない。許可 URL なら同一 WebView で開く
        if navigationAction.targetFrame == nil {
            if case .allow = XWebPolicy.evaluate(url) {
                webView.load(navigationAction.request)
            }
            decisionHandler(.cancel)
            return
        }

        // 制限はメインフレームのみ（iframe 等の内部動作は許可）
        guard navigationAction.targetFrame?.isMainFrame == true else {
            decisionHandler(.allow)
            return
        }

        switch XWebPolicy.evaluate(url) {
        case .allow:
            if XWebPolicy.isLoginFlow(url) { sawLoginFlow = true }
            decisionHandler(.allow)
        case .block(let reason):
            decisionHandler(.cancel)          // ★ タイムラインへの遷移をここで遮断
            handleBlockedNavigation(reason: reason)
        }
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        if let url = webView.url, XWebPolicy.isComposeURL(url) {
            sawLoginFlow = false
            wasOnCompose = true
        }
    }

    func webView(_ webView: WKWebView,
                 didFailProvisionalNavigation navigation: WKNavigation!,
                 withError error: Error) {
        // ブロックによるキャンセル等はここでは何もしない（再読み込みボタンで復帰可能）
    }

    // MARK: - WKUIDelegate

    func webView(_ webView: WKWebView,
                 createWebViewWith configuration: WKWebViewConfiguration,
                 for navigationAction: WKNavigationAction,
                 windowFeatures: WKWindowFeatures) -> WKWebView? {
        nil   // ポップアップは生成しない
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptAlertPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping () -> Void) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler() })
        if !present(alert) { completionHandler() }
    }

    func webView(_ webView: WKWebView,
                 runJavaScriptConfirmPanelWithMessage message: String,
                 initiatedByFrame frame: WKFrameInfo,
                 completionHandler: @escaping (Bool) -> Void) {
        let alert = UIAlertController(title: nil, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in completionHandler(true) })
        alert.addAction(UIAlertAction(title: "キャンセル", style: .cancel) { _ in completionHandler(false) })
        if !present(alert) { completionHandler(false) }
    }

    private func present(_ alert: UIAlertController) -> Bool {
        guard let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene }).first,
              let root = scene.windows.first(where: { $0.isKeyWindow })?.rootViewController
                ?? scene.windows.first?.rootViewController
        else { return false }
        var top = root
        while let presented = top.presentedViewController { top = presented }
        top.present(alert, animated: true)
        return true
    }

    // MARK: - WKScriptMessageHandler（JS フックからの URL 通知）

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        guard message.name == "urlChanged",
              let href = message.body as? String,
              let url = URL(string: href) else { return }
        handleURLChange(url)
    }

    // MARK: - 注入スクリプト

    private static let spaHookJS = """
    (function () {
      if (window.__postOnlyHookInstalled) { return; }
      window.__postOnlyHookInstalled = true;
      function report() {
        try { window.webkit.messageHandlers.urlChanged.postMessage(location.href); } catch (e) {}
      }
      var originalPush = history.pushState;
      history.pushState = function () {
        var result = originalPush.apply(this, arguments);
        report();
        return result;
      };
      var originalReplace = history.replaceState;
      history.replaceState = function () {
        var result = originalReplace.apply(this, arguments);
        report();
        return result;
      };
      window.addEventListener('popstate', report);
      window.addEventListener('hashchange', report);
      report();
    })();
    """

    private static let hideAppBannerJS = """
    (function () {
      var style = document.createElement('style');
      style.textContent = '[data-testid="app-banner"] { display: none !important; }';
      document.documentElement.appendChild(style);
    })();
    """
}

/// WKUserContentController の強参照循環を避けるための weak プロキシ
@MainActor
final class ScriptMessageProxy: NSObject, WKScriptMessageHandler {
    weak var handler: (any WKScriptMessageHandler)?

    func userContentController(_ userContentController: WKUserContentController,
                               didReceive message: WKScriptMessage) {
        handler?.userContentController(userContentController, didReceive: message)
    }
}