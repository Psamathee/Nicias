import Foundation

func htmlEscape(_ s: String) -> String {
    s.replacingOccurrences(of: "&", with: "&amp;")
        .replacingOccurrences(of: "<", with: "&lt;")
        .replacingOccurrences(of: ">", with: "&gt;")
        .replacingOccurrences(of: "\"", with: "&quot;")
        .replacingOccurrences(of: "'", with: "&#39;")
}

enum HTMLTemplate {
    static func simple(title: String, subtitle: String, body: String) -> String {
        """
        <!DOCTYPE html><html lang="zh-CN"><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <style>
        body{font-family:-apple-system,"PingFang SC","Helvetica Neue",sans-serif;margin:0;padding:26px;background:#fff;color:#1a1a1a}
        .badge{display:inline-block;font-size:12px;font-weight:600;color:#fff;background:#4a6cf7;border-radius:4px;padding:3px 9px;margin-bottom:10px;letter-spacing:.4px}
        h1{font-size:22px;font-weight:700;line-height:1.45;margin:0 0 8px}
        .sub{font-size:13px;color:#777;margin:0 0 20px;line-height:1.5}
        .body{font-size:17px;line-height:1.75;color:#222;white-space:pre-wrap;word-break:break-word}
        </style></head><body>
        <span class="badge">\(htmlEscape(subtitle.isEmpty ? "Nicias" : subtitle))</span>
        <h1>\(htmlEscape(title))</h1>
        <div class="body">\(htmlEscape(body))</div>
        </body></html>
        """
    }
}
