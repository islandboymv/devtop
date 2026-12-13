import Engine
import Foundation

/// The few pages devtopd shows itself: its status page, an unknown name, and an app that isn't answering.
enum Pages {
    static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "\"", with: "&quot;")
    }

    static func shell(title: String, tone: String, heading: String, body: String) -> String {
        """
        <!doctype html><html lang="en"><head><meta charset="utf-8"><meta name="viewport" content="width=device-width,initial-scale=1">
        <title>\(escape(title))</title><meta name="color-scheme" content="light dark"><style>
        :root{--bg:#f5f5f7;--card:#fff;--ink:#1d1d1f;--dim:#6e6e73;--line:#e5e5ea;--tone:\(tone)}
        @media (prefers-color-scheme:dark){:root{--bg:#161618;--card:#202023;--ink:#f5f5f7;--dim:#a1a1a6;--line:#333336}}
        *{box-sizing:border-box}body{margin:0;min-height:100vh;display:grid;place-items:center;background:var(--bg);color:var(--ink);
        font:15px/1.5 -apple-system,BlinkMacSystemFont,"SF Pro Text",system-ui,sans-serif;padding:24px}
        main{max-width:560px;width:100%;background:var(--card);border:1px solid var(--line);border-radius:18px;padding:28px 30px}
        .brand{display:flex;align-items:center;gap:10px}.brand img{width:32px;height:32px;border-radius:8px}
        .dot{display:inline-block;width:9px;height:9px;border-radius:50%;background:var(--tone);margin-left:auto}
        h1{font-size:22px;margin:6px 0 10px;letter-spacing:-.01em}p{margin:8px 0;color:var(--dim)}code{font:13px ui-monospace,SFMono-Regular,Menlo,monospace;
        color:var(--ink);background:var(--bg);padding:2px 6px;border-radius:6px}.brand{font-size:13px;color:var(--dim);font-weight:600}.brand span.tag{font-weight:500}
        </style></head><body><main><div class="brand"><img src="data:image/png;base64,\(PageIcon.png)" alt="">Devtop<span class="dot" title="\(escape(title))"></span></div><h1>\(heading)</h1>\(body)</main></body></html>
        """
    }

    static func status(host: String, secure: Bool, routes: Int) -> String {
        shell(title: "Devtop local domains", tone: "#30d158", heading: "Local domains are working",
              body: "<p>This page comes from Devtop on this Mac, over <code>\(secure ? "HTTPS" : "HTTP")</code>.</p>"
                + "<p>Devtop answers for \(routes) domain\(routes == 1 ? "" : "s"). Open Devtop › Domains to add more.</p>")
    }

    static func unknown(host: String) -> String {
        shell(title: "\(host) isn't set up", tone: "#ff9f0a", heading: "\(escape(host)) isn't set up in Devtop",
              body: "<p>This name reaches Devtop on this Mac, but no project or domain uses it.</p>"
                + "<p>Add it in Devtop › Domains, or give a project this domain from its card on Projects.</p>")
    }

    static func off(route: DomainRoute) -> String {
        shell(title: "\(route.domain) is switched off", tone: "#8e8e93", heading: "\(escape(route.sampleHost)) is switched off",
              body: "<p>Devtop keeps this domain's settings but isn't answering it right now.</p>"
                + "<p>Switch it on in Devtop › Domains, then reload this page.</p>")
    }

    static func unreachable(route: DomainRoute, target: String, reason: String) -> String {
        let project = route.project.map { ($0 as NSString).lastPathComponent }
        let hint = project.map { "<p>Start <b>\(escape($0))</b> from its card on Devtop › Projects. If it sleeps when idle, Devtop is starting it now.</p>" }
            ?? "<p>Start the app that should answer on <code>\(escape(target))</code>.</p>"
        // A local app may be starting (or being woken): check again every few seconds, for a minute.
        let reload = DomainName.isLoopback(URLComponents(string: target)?.host ?? "")
            ? "<p>This page reloads by itself when it answers.</p><script>let n=0;const t=setInterval(()=>{if(++n>20)return clearInterval(t);fetch(location.href,{method:'HEAD',cache:'no-store'}).then(r=>{if(r.status!==502)location.reload()}).catch(()=>{})},3000)</script>"
            : ""
        return shell(title: "\(route.domain) isn't answering", tone: "#ff453a", heading: "\(escape(route.sampleHost)) isn't answering",
                     body: "<p>\(escape(reason))</p><p>This domain goes to <code>\(escape(target))</code>.</p>" + hint + reload)
    }
}
