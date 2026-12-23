//
//  JobHunterrWebViewController.swift
//  JobHunterriOS
//
//  Native WebKit Controller matching Android MainActivity.java functionality:
//  - Domain restriction for jobhunterr.com
//  - External intent handling via SFSafariViewController / system open
//  - Session cookie persistence
//  - Native pull-to-refresh
//  - File uploads & downloads
//  - Edge-to-edge layout & status bar color matching #3A262E
//

import UIKit
import WebKit
import SafariServices

public protocol JobHunterrWebViewControllerDelegate: AnyObject {
    func webViewController(_ controller: JobHunterrWebViewController, didUpdateLoadingProgress progress: Double)
    func webViewController(_ controller: JobHunterrWebViewController, didFailWithNetworkError error: Error)
}

public class JobHunterrWebViewController: UIViewController, WKNavigationDelegate, WKUIDelegate, WKDownloadDelegate {
    
    // MARK: - Properties
    public private(set) var webView: WKWebView!
    public weak var delegate: JobHunterrWebViewControllerDelegate?
    
    private let refreshControl = UIRefreshControl()
    private var progressObserver: NSKeyValueObservation?
    private var activeDownloads = [WKDownload: URL]()
    
    // MARK: - Status Bar Appearance
    public override var preferredStatusBarStyle: UIStatusBarStyle {
        return .lightContent
    }
    
    // MARK: - Lifecycle
    public override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = Theme.statusBarColor
        
        setupWebView()
        setupRefreshControl()
        setupProgressObserver()
        
        // Restore session cookies and load initial URL
        SessionCookieManager.shared.restoreCookies(to: webView) { [weak self] in
            self?.loadInitialURL()
        }
    }
    
    deinit {
        progressObserver?.invalidate()
    }
    
    // MARK: - WebView Setup
    private func setupWebView() {
        let configuration = WKWebViewConfiguration()
        configuration.allowsInlineMediaPlayback = true
        configuration.mediaTypesRequiringUserActionForPlayback = []
        
        // Enable JavaScript and modern preferences
        let preferences = WKPreferences()
        preferences.javaScriptCanOpenWindowsAutomatically = true
        configuration.preferences = preferences
        
        let webpagePreferences = WKWebpagePreferences()
        webpagePreferences.allowsContentJavaScript = true
        configuration.defaultWebpagePreferences = webpagePreferences
        
        // Persistent process pool for shared authentication cookies
        configuration.processPool = WKProcessPool()
        
        // Enforce App Store compliance guards (Guidelines 2.3.10, 3.1.1, 5.1.1(v))
        let complianceScript = """
        (function() {
            var style = document.createElement('style');
            style.textContent = [
                'a[href*="play.google.com"]',
                'img[src*="google-play" i]',
                'img[src*="playstore" i]',
                'img[alt*="Google Play" i]',
                'a[href*="/pricing" i]',
                'a[href*="pricing.php" i]',
                'a[href*="employer_register" i]',
                'a[href*="employer-register" i]',
                'a[href*="employer_signup" i]',
                'a[href*="employer-signup" i]',
                'a[href*="company_register" i]',
                'a[href*="company-register" i]',
                'a[href*="recruiter_register" i]',
                'a[href*="recruiter-register" i]'
            ].join(', ') + ' { display: none !important; }';
            (document.head || document.documentElement).appendChild(style);

            function applyComplianceGuards() {
                var nodes = document.querySelectorAll('input, select, textarea');
                for (var i = 0; i < nodes.length; i++) {
                    var el = nodes[i];
                    var key = ((el.name || '') + ' ' + (el.id || '') + ' ' + (el.placeholder || '')).toLowerCase();
                    if (/(phone|mobile|dob|birth|gender|experience|qualification)/.test(key)) {
                        el.removeAttribute('required');
                    }
                }

                var links = document.querySelectorAll('a, button');
                for (var j = 0; j < links.length; j++) {
                    var link = links[j];
                    var href = (link.getAttribute('href') || '').toLowerCase();
                    var text = (link.textContent || '').replace(/\\s+/g, ' ').trim().toLowerCase();
                    var isBizHref = /(employer|company|recruiter|organization|business)/.test(href) && /(register|signup|sign-up|sign_up)/.test(href);
                    var isBizText = /^(employer|company|recruiter|business)\\s*(register|registration|sign\\s*up)$/.test(text);
                    if (isBizHref || isBizText) {
                        link.style.setProperty('display', 'none', 'important');
                    }
                }

                var headings = document.querySelectorAll('h1, h2, h3, h4');
                var headingText = '';
                for (var h = 0; h < headings.length; h++) {
                    headingText += ' ' + (headings[h].textContent || '').replace(/\\s+/g, ' ').trim().toLowerCase();
                }
                var urlText = window.location.href.toLowerCase();
                var isEmployerLogin = headingText.indexOf('employer login') !== -1 || (urlText.indexOf('employer') !== -1 && urlText.indexOf('login') !== -1);
                if (isEmployerLogin) {
                    var candidates = document.querySelectorAll('p, div, span, li');
                    for (var k = 0; k < candidates.length; k++) {
                        var box = candidates[k];
                        if (box.querySelector('input, form')) continue;
                        var boxText = (box.textContent || '').replace(/\\s+/g, ' ').trim().toLowerCase();
                        if (boxText.indexOf("don't have an account") !== -1 || boxText.indexOf('dont have an account') !== -1 || (boxText.length < 60 && /(sign\\s*up|register\\s*now|create\\s*account)/.test(boxText) && box.querySelector('a'))) {
                            box.style.setProperty('display', 'none', 'important');
                        }
                    }
                }

                var isEmployerRegUrl = /(employer|company|recruiter|organization|business)/.test(urlText) && /(register|signup|sign-up|sign_up)/.test(urlText);
                var isEmployerRegHeading = headingText.indexOf('employer register') !== -1 || headingText.indexOf('company register') !== -1;
                var forms = document.querySelectorAll('form');
                for (var f = 0; f < forms.length; f++) {
                    var form = forms[f];
                    var ft = (form.innerText || '').toLowerCase();
                    if (isEmployerRegUrl || isEmployerRegHeading || ft.indexOf('subscription plan') !== -1 || (ft.indexOf('company name') !== -1 && ft.indexOf('company logo') !== -1)) {
                        form.style.setProperty('display', 'none', 'important');
                        if (form.parentNode && !form.parentNode.querySelector('.jh-ios-notice')) {
                            var msg = document.createElement('div');
                            msg.className = 'jh-ios-notice';
                            msg.style.cssText = 'padding:20px;margin:20px auto;max-width:420px;background:#f8fafc;border:1px solid #cbd5e1;border-radius:12px;text-align:center;font-family:-apple-system,sans-serif;color:#1e293b;font-size:15px;line-height:1.5;';
                            msg.textContent = 'Employer accounts are provisioned by your organization administrator. Existing employers can sign in using Employer Login.';
                            form.parentNode.insertBefore(msg, form);
                        }
                    }
                }

                ensureAccountDeleteMenuLink();
                scrollToDeleteSectionIfRequested();
            }

            function findDeleteAccountTarget() {
                var btns = document.querySelectorAll('button, a');
                for (var i = 0; i < btns.length; i++) {
                    if (btns[i].classList && btns[i].classList.contains('jh-ios-delete-account-link')) continue;
                    var bt = (btns[i].textContent || '').replace(/\\s+/g, ' ').trim().toLowerCase();
                    if (bt.indexOf('request deletion code') !== -1 || bt === 'delete account') {
                        return btns[i].closest('section, article, form, div[class*="card"], div[class*="box"], div') || btns[i];
                    }
                }
                var heads = document.querySelectorAll('h1, h2, h3, h4, h5, strong');
                for (var j = 0; j < heads.length; j++) {
                    var ht = (heads[j].textContent || '').replace(/\\s+/g, ' ').trim().toLowerCase();
                    if (ht === 'delete account') {
                        return heads[j].closest('section, article, div') || heads[j];
                    }
                }
                return null;
            }

            function scrollToDeleteSectionIfRequested() {
                var shouldScroll = false;
                try {
                    shouldScroll = window.location.hash === '#jh-delete-account' || sessionStorage.getItem('jh_scroll_delete') === '1';
                } catch (e) {
                    shouldScroll = window.location.hash === '#jh-delete-account';
                }
                if (!shouldScroll) return;
                var target = findDeleteAccountTarget();
                if (!target) return;
                try { sessionStorage.removeItem('jh_scroll_delete'); } catch (e) {}
                setTimeout(function() {
                    target.scrollIntoView({ behavior: 'smooth', block: 'center' });
                    var prevOutline = target.style.outline;
                    target.style.outline = '2px solid #ef4444';
                    setTimeout(function() { target.style.outline = prevOutline; }, 2200);
                }, 150);
            }

            function closeSidebarDrawerIfOpen(refEl) {
                var container = refEl ? (refEl.closest('aside, nav, [class*="sidebar" i], [class*="drawer" i]') || document) : document;
                var closeBtns = container.querySelectorAll('button, a, span');
                for (var i = 0; i < closeBtns.length; i++) {
                    var b = closeBtns[i];
                    var txt = (b.textContent || '').trim();
                    var aria = (b.getAttribute('aria-label') || '').toLowerCase();
                    if (txt === '×' || txt === '✕' || aria.indexOf('close') !== -1) {
                        b.click();
                        return;
                    }
                }
            }

            function replaceLabelText(el, newLabel) {
                var walker = document.createTreeWalker(el, NodeFilter.SHOW_TEXT, null, false);
                var lastTextNode = null;
                var node;
                while ((node = walker.nextNode())) {
                    if (node.nodeValue && node.nodeValue.trim().length > 0) {
                        lastTextNode = node;
                    }
                }
                if (lastTextNode) {
                    var lead = /^\\s*/.exec(lastTextNode.nodeValue)[0];
                    lastTextNode.nodeValue = lead + newLabel;
                } else {
                    el.textContent = newLabel;
                }
                var svg = el.querySelector('svg');
                if (svg) {
                    svg.setAttribute('viewBox', '0 0 24 24');
                    svg.innerHTML = '<path stroke="currentColor" stroke-width="2" stroke-linecap="round" stroke-linejoin="round" fill="none" d="M3 6h18M8 6V4h8v2m-9 0l1 14h8l1-14M10 11v6M14 11v6"/>';
                }
            }

            function ensureAccountDeleteMenuLink() {
                var allLinks = document.querySelectorAll('a, button');
                var targets = [];
                for (var i = 0; i < allLinks.length; i++) {
                    var el = allLinks[i];
                    if (el.classList && el.classList.contains('jh-ios-delete-account-link')) continue;
                    var txt = (el.textContent || '').replace(/\\s+/g, ' ').trim().toLowerCase();
                    if (txt === 'delete account') return;
                    if (txt === 'logout' || txt === 'log out') {
                        targets.push(el);
                    }
                }
                if (targets.length === 0) return;

                for (var t = 0; t < targets.length; t++) {
                    var logoutLink = targets[t];
                    if (logoutLink.getAttribute('data-jh-delete-added') === '1') continue;
                    logoutLink.setAttribute('data-jh-delete-added', '1');

                    var parentItem = logoutLink.parentElement;
                    var isListItem = parentItem && parentItem.tagName && parentItem.tagName.toLowerCase() === 'li';
                    var clonedWrapper = isListItem ? parentItem.cloneNode(true) : logoutLink.cloneNode(true);
                    var clonedLink = isListItem ? (clonedWrapper.querySelector('a, button') || clonedWrapper) : clonedWrapper;

                    clonedLink.classList.add('jh-ios-delete-account-link');
                    clonedLink.removeAttribute('data-jh-delete-added');
                    if (clonedLink.tagName && clonedLink.tagName.toLowerCase() === 'a') {
                        clonedLink.setAttribute('href', '/user/Dashboard#jh-delete-account');
                    }
                    clonedLink.style.setProperty('color', '#fca5a5', 'important');
                    replaceLabelText(clonedLink, 'Delete Account');

                    clonedLink.addEventListener('click', function(e) {
                        e.preventDefault();
                        e.stopPropagation();
                        closeSidebarDrawerIfOpen(this);
                        var target = findDeleteAccountTarget();
                        if (target) {
                            setTimeout(function() {
                                target.scrollIntoView({ behavior: 'smooth', block: 'center' });
                                var prevOutline = target.style.outline;
                                target.style.outline = '2px solid #ef4444';
                                setTimeout(function() { target.style.outline = prevOutline; }, 2200);
                            }, 150);
                        } else {
                            try { sessionStorage.setItem('jh_scroll_delete', '1'); } catch (err) {}
                            window.location.href = 'https://jobhunterr.com/user/Dashboard#jh-delete-account';
                        }
                    });

                    if (isListItem && parentItem.parentNode) {
                        parentItem.parentNode.insertBefore(clonedWrapper, parentItem);
                    } else if (logoutLink.parentNode) {
                        logoutLink.parentNode.insertBefore(clonedLink, logoutLink);
                    }
                }
            }

            if (document.readyState === 'loading') {
                document.addEventListener('DOMContentLoaded', applyComplianceGuards);
            } else {
                applyComplianceGuards();
            }
            if (typeof MutationObserver !== 'undefined' && document.documentElement) {
                var timer = null;
                var observer = new MutationObserver(function() {
                    if (timer) clearTimeout(timer);
                    timer = setTimeout(applyComplianceGuards, 50);
                });
                observer.observe(document.documentElement, { childList: true, subtree: true });
            }
        })();
        """
        let userScript = WKUserScript(source: complianceScript, injectionTime: .atDocumentEnd, forMainFrameOnly: false)
        configuration.userContentController.addUserScript(userScript)
        
        webView = WKWebView(frame: .zero, configuration: configuration)
        webView.translatesAutoresizingMaskIntoConstraints = false
        webView.navigationDelegate = self
        webView.uiDelegate = self
        webView.allowsBackForwardNavigationGestures = true // Native swipe back/forward
        webView.scrollView.bounces = true
        webView.scrollView.alwaysBounceVertical = true
        webView.backgroundColor = Theme.statusBarColor
        webView.isOpaque = true
        
        // Append custom user agent
        let currentUA = webView.customUserAgent ?? ""
        webView.customUserAgent = currentUA.isEmpty ? AppConfiguration.customUserAgentSuffix : "\(currentUA) \(AppConfiguration.customUserAgentSuffix)"
        
        view.addSubview(webView)
        
        // Pin edge-to-edge matching Android's EdgeToEdge.enable(this)
        NSLayoutConstraint.activate([
            webView.topAnchor.constraint(equalTo: view.topAnchor),
            webView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
            webView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
            webView.trailingAnchor.constraint(equalTo: view.trailingAnchor)
        ])
    }
    
    // MARK: - Pull to Refresh
    private func setupRefreshControl() {
        refreshControl.tintColor = Theme.primaryColor
        refreshControl.addTarget(self, action: #selector(handleRefresh), for: .valueChanged)
        webView.scrollView.refreshControl = refreshControl
    }
    
    @objc private func handleRefresh() {
        webView.reload()
    }
    
    // MARK: - Progress Tracking
    private func setupProgressObserver() {
        progressObserver = webView.observe(\.estimatedProgress, options: [.new]) { [weak self] webView, _ in
            guard let self = self else { return }
            self.delegate?.webViewController(self, didUpdateLoadingProgress: webView.estimatedProgress)
        }
    }
    
    // MARK: - URL Navigation
    public func loadInitialURL() {
        let request = URLRequest(
            url: AppConfiguration.initialURL,
            cachePolicy: .useProtocolCachePolicy,
            timeoutInterval: 30.0
        )
        webView.load(request)
    }
    
    public func load(url: URL) {
        let request = URLRequest(url: url)
        webView.load(request)
    }
    
    public func reloadCurrentPage() {
        webView.reload()
    }
    
    public func goBackIfPossible() -> Bool {
        if webView.canGoBack {
            webView.goBack()
            return true
        }
        return false
    }
    
    // MARK: - WKNavigationDelegate
    
    public func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationAction: WKNavigationAction,
        decisionHandler: @escaping (WKNavigationActionPolicy) -> Void
    ) {
        guard let url = navigationAction.request.url else {
            decisionHandler(.allow)
            return
        }
        
        #if DEBUG
        print("[JobHunterr Navigation] Request URL: \(url.absoluteString)")
        #endif
        
        // 1. External native app schemes (tel:, mailto:, sms:, whatsapp:)
        if AppConfiguration.isExternalScheme(url: url) {
            UIApplication.shared.open(url, options: [:], completionHandler: nil)
            decisionHandler(.cancel)
            return
        }
        
        // 2. Allowed domain or safe web engine schemes: keep inside WKWebView
        if AppConfiguration.isInternal(url: url) {
            if AppConfiguration.isBlockedForAppStoreReview(url: url) {
                let alert = UIAlertController(
                    title: AppConfiguration.appName,
                    message: "Employer accounts are provisioned by your organization administrator. Existing employers can sign in using Employer Login.",
                    preferredStyle: .alert
                )
                alert.addAction(UIAlertAction(title: "OK", style: .default))
                present(alert, animated: true)
                decisionHandler(.cancel)
                return
            }
            decisionHandler(.allow)
            return
        }
        
        // 3. External web domain (e.g., social login, external job links):
        // Open via SFSafariViewController (for HTTP/HTTPS) or system browser matching Android Intent.ACTION_VIEW
        if let scheme = url.scheme?.lowercased(), scheme == "http" || scheme == "https" {
            let safariVC = SFSafariViewController(url: url)
            safariVC.preferredBarTintColor = Theme.statusBarColor
            safariVC.preferredControlTintColor = Theme.primaryColor
            safariVC.modalPresentationStyle = .pageSheet
            present(safariVC, animated: true)
            decisionHandler(.cancel)
            return
        } else {
            UIApplication.shared.open(url, options: [:], completionHandler: nil)
            decisionHandler(.cancel)
            return
        }
    }
    
    public func webView(
        _ webView: WKWebView,
        decidePolicyFor navigationResponse: WKNavigationResponse,
        decisionHandler: @escaping (WKNavigationResponsePolicy) -> Void
    ) {
        // Handle file downloads if content-disposition indicates attachment
        if #available(iOS 14.5, *) {
            if navigationResponse.canShowMIMEType == false {
                decisionHandler(.download)
                return
            }
        }
        decisionHandler(.allow)
    }
    
    // MARK: - WKDownload Delegation Hook
    @available(iOS 14.5, *)
    public func webView(_ webView: WKWebView, navigationResponse: WKNavigationResponse, didBecome download: WKDownload) {
        download.delegate = self
    }
    
    @available(iOS 14.5, *)
    public func webView(_ webView: WKWebView, navigationAction: WKNavigationAction, didBecome download: WKDownload) {
        download.delegate = self
    }
    
    public func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        refreshControl.endRefreshing()
        SessionCookieManager.shared.saveCookies(from: webView)
    }
    
    public func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        refreshControl.endRefreshing()
        handleNavigationError(error)
    }
    
    public func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        refreshControl.endRefreshing()
        handleNavigationError(error)
    }
    
    private func handleNavigationError(_ error: Error) {
        let nsError = error as NSError
        // Ignore cancelled requests
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorCancelled {
            return
        }
        
        // Notify delegate of connectivity loss
        if nsError.code == NSURLErrorNotConnectedToInternet ||
           nsError.code == NSURLErrorTimedOut ||
           nsError.code == NSURLErrorCannotFindHost ||
           nsError.code == NSURLErrorCannotConnectToHost {
            delegate?.webViewController(self, didFailWithNetworkError: error)
        }
    }
    
    // MARK: - WKUIDelegate (JS Dialogs & Windows)
    
    public func webView(
        _ webView: WKWebView,
        runJavaScriptAlertPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping () -> Void
    ) {
        let alert = UIAlertController(title: AppConfiguration.appName, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in
            completionHandler()
        })
        present(alert, animated: true)
    }
    
    public func webView(
        _ webView: WKWebView,
        runJavaScriptConfirmPanelWithMessage message: String,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping (Bool) -> Void
    ) {
        let alert = UIAlertController(title: AppConfiguration.appName, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in
            completionHandler(false)
        })
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in
            completionHandler(true)
        })
        present(alert, animated: true)
    }
    
    public func webView(
        _ webView: WKWebView,
        runJavaScriptTextInputPanelWithPrompt prompt: String,
        defaultText: String?,
        initiatedByFrame frame: WKFrameInfo,
        completionHandler: @escaping (String?) -> Void
    ) {
        let alert = UIAlertController(title: AppConfiguration.appName, message: prompt, preferredStyle: .alert)
        alert.addTextField { textField in
            textField.text = defaultText
        }
        alert.addAction(UIAlertAction(title: "Cancel", style: .cancel) { _ in
            completionHandler(nil)
        })
        alert.addAction(UIAlertAction(title: "OK", style: .default) { _ in
            completionHandler(alert.textFields?.first?.text)
        })
        present(alert, animated: true)
    }
    
    public func webView(
        _ webView: WKWebView,
        createWebViewWith configuration: WKWebViewConfiguration,
        for navigationAction: WKNavigationAction,
        windowFeatures: WKWindowFeatures
    ) -> WKWebView? {
        // Handle window.open and <a target="_blank"> inside the current webView
        if navigationAction.targetFrame == nil {
            webView.load(navigationAction.request)
        }
        return nil
    }
    
    // MARK: - WKDownloadDelegate (File Downloads for Resumes / Documents)
    
    @available(iOS 14.5, *)
    public func download(
        _ download: WKDownload,
        decideDestinationUsing response: URLResponse,
        suggestedFilename: String,
        completionHandler: @escaping (URL?) -> Void
    ) {
        let destination = FileDownloadManager.shared.destinationURL(for: suggestedFilename)
        activeDownloads[download] = destination
        completionHandler(destination)
    }
    
    @available(iOS 14.5, *)
    public func downloadDidFinish(_ download: WKDownload) {
        if let fileURL = activeDownloads[download] {
            FileDownloadManager.shared.presentShareSheet(for: fileURL, from: self)
            activeDownloads.removeValue(forKey: download)
        }
    }
    
    @available(iOS 14.5, *)
    public func download(_ download: WKDownload, didFailWithError error: Error, resumeData: Data?) {
        activeDownloads.removeValue(forKey: download)
        #if DEBUG
        print("[JobHunterr Download] Failed with error: \(error.localizedDescription)")
        #endif
    }
}
