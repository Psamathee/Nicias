import AppKit
import WebKit

extension PaletteController {
    func ensureSearchFocus() {
        if let editor = searchField.currentEditor(), panel.firstResponder === editor { return }
        panel.makeFirstResponder(searchField)
        if let editor = searchField.currentEditor() {
            let len = (searchField.stringValue as NSString).length
            editor.selectedRange = NSRange(location: len, length: 0)
        }
    }

    private func makeWebView() -> WKWebView {
        let webConfig = WKWebViewConfiguration()
        webConfig.websiteDataStore = .nonPersistent()
        let wv = WKWebView(frame: .zero, configuration: webConfig)
        wv.translatesAutoresizingMaskIntoConstraints = false
        wv.wantsLayer = true
        wv.layer?.backgroundColor = NSColor.clear.cgColor
        wv.underPageBackgroundColor = .clear
        wv.setValue(false, forKey: "drawsBackground")
        wv.navigationDelegate = self
        previewContainer.addSubview(wv)
        NSLayoutConstraint.activate([
            wv.leadingAnchor.constraint(equalTo: previewContainer.leadingAnchor, constant: 1),
            wv.trailingAnchor.constraint(equalTo: previewContainer.trailingAnchor),
            wv.topAnchor.constraint(equalTo: previewContainer.topAnchor),
            wv.bottomAnchor.constraint(equalTo: previewContainer.bottomAnchor)
        ])
        return wv
    }

    func closePreview(updateFrame: Bool = true) {
        guard previewVisible else { return }
        previewVisible = false
        previewContentHeight = 0
        previewContainer.isHidden = true
        previewWidthConstraint.constant = 0
        previewMeasurement?.cancel()
        previewMeasurement = nil
        previewNavigation = nil
        webView?.navigationDelegate = nil
        webView?.stopLoading()
        webView?.removeFromSuperview()
        webView = nil
        musicPreview.isHidden = true
        musicArtworkTask?.cancel()
        musicArtworkTask = nil
        musicArtworkGeneration += 1
        lastPreviewItemID = nil
        if updateFrame { updatePanelFrame() }
    }

    func togglePreview() {
        if musicMode || (query.isPending && !previewVisible) { return }
        guard let item = activeItem else { return }
        guard item.command == nil, item.arg != nil || item.previewHTML != nil else {
            NSSound.beep()
            return
        }
        if previewVisible {
            closePreview()
            ensureSearchFocus()
            return
        }
        previewVisible = true
        previewContainer.isHidden = false
        previewWidthConstraint.constant = previewWidth
        musicPreview.isHidden = true
        webView = makeWebView()
        updatePanelFrame()
        refreshPreviewIfVisible(force: true)
        ensureSearchFocus()
    }

    func refreshPreviewIfVisible(force: Bool = false) {
        if musicMode {
            refreshMusicPreview()
            return
        }
        guard previewVisible, let item = activeItem else { return }
        if !force && lastPreviewItemID == item.id { return }
        lastPreviewItemID = item.id
        let html: String
        if item.command != nil || (!item.valid && item.arg == nil && item.previewHTML == nil) {
            html = HTMLTemplate.simple(title: item.title, subtitle: "提示", body: item.subtitle)
        } else {
            html = item.previewHTML ?? HTMLTemplate.simple(title: item.title, subtitle: item.subtitle, body: item.arg ?? item.title)
        }
        previewContentHeight = 0
        previewMeasurement?.cancel()
        previewNavigation = webView?.loadHTMLString(darkPreviewHTML(html), baseURL: item.previewBaseURL)
    }

    /// Applies the panel's unified translucent dark/white typography over dictionary HTML
    /// (which ships its own light-theme CSS) while keeping images and structure intact.
    private func darkPreviewHTML(_ html: String) -> String {
        let style = """
        <meta name="color-scheme" content="dark">
        <style id="nicias-preview-dark">
        html, body { background: transparent !important; color: #f5f5f7 !important; }
        html { color-scheme: dark; }
        body { -webkit-font-smoothing: antialiased; overflow-x: hidden; padding-bottom: 20px !important; }
        body, body * { color: #f5f5f7 !important; background-color: transparent !important; border-color: rgba(255,255,255,0.16) !important; }
        a { color: #7cc4ff !important; }
        img, video, svg, canvas { background: transparent !important; max-width: 100% !important; height: auto !important; }
        pre, code { background: rgba(255,255,255,0.08) !important; }
        table, th, td { border-color: rgba(255,255,255,0.16) !important; }
        ::selection { background: rgba(10,132,255,0.45); color: #ffffff; }
        </style>
        """
        let lower = html.lowercased()
        if let range = lower.range(of: "</head>") {
            let idx = html.index(html.startIndex, offsetBy: lower.distance(from: lower.startIndex, to: range.lowerBound))
            var out = html
            out.insert(contentsOf: style, at: idx)
            return out
        }
        if let range = lower.range(of: "</body>") {
            let idx = html.index(html.startIndex, offsetBy: lower.distance(from: lower.startIndex, to: range.lowerBound))
            var out = html
            out.insert(contentsOf: style, at: idx)
            return out
        }
        return style + html
    }

    private func measurePreviewHeight(for navigation: WKNavigation) async {
        guard previewVisible, let webView, previewNavigation === navigation else { return }
        let js = """
        (function() {
          var b = document.body, h = document.documentElement;
          if (!b && !h) return 0;
          return Math.ceil(Math.max(
            b ? b.scrollHeight : 0,
            h ? h.scrollHeight : 0,
            b ? b.offsetHeight : 0,
            h ? h.offsetHeight : 0
          ));
        })();
        """
        let result = try? await webView.evaluateJavaScript(js)
        guard !Task.isCancelled, previewVisible, previewNavigation === navigation else { return }
        let measured = CGFloat((result as? NSNumber)?.doubleValue ?? 0)
        guard measured > 0, abs(measured - previewContentHeight) > 1 else { return }
        previewContentHeight = measured
        updatePanelFrame()
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        guard let navigation, navigation === previewNavigation, webView === self.webView else { return }
        previewMeasurement?.cancel()
        previewMeasurement = Task { [weak self] in
            for pause in [120, 330] {
                do { try await Task.sleep(for: .milliseconds(pause)) } catch { return }
                await self?.measurePreviewHeight(for: navigation)
            }
        }
    }
}
