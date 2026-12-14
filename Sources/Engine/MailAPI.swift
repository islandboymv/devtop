import Foundation

/// Mail an app sends through a provider's HTTP API (Microsoft Graph, Resend, Postmark, SendGrid, Mailgun, SES…)
/// rather than SMTP, which Devtop's catcher can't receive. Found from env key names, package names and the
/// provider a transport setting picks; values are only ever matched against provider names, never shown.
enum MailAPI {
    struct Provider {
        let id: String, name: String
        /// Env keys that start with one of these belong to it (RESEND_API_KEY, POSTMARK_TOKEN).
        let keyPrefixes: [String]
        let npm: [String], composer: [String]
        /// A transport setting's value, or a DSN's scheme before any "+", that picks it (MAIL_MAILER=resend, ses+api://).
        let values: [String]
        /// The usual way to try it in development without reaching real inboxes, when there is a well-known one.
        let devOption: String?
    }

    static let providers: [Provider] = [
        .init(id: "graph", name: "Microsoft Graph", keyPrefixes: ["MS_GRAPH_", "MSGRAPH_", "MICROSOFT_GRAPH_", "GRAPH_"],
              npm: ["@microsoft/microsoft-graph-client", "@microsoft/msgraph-sdk", "@microsoft/msgraph-sdk-users"],
              composer: ["microsoft/microsoft-graph", "microsoft/microsoft-graph-core", "symfony/microsoft-graph-mailer"],
              values: ["graph", "msgraph", "microsoft-graph", "microsoftgraph", "microsoft_graph"], devOption: nil),
        .init(id: "resend", name: "Resend", keyPrefixes: ["RESEND_"], npm: ["resend"],
              composer: ["resend/resend-php", "resend/resend-laravel", "symfony/resend-mailer"], values: ["resend"],
              devOption: "Resend's test addresses (delivered@resend.dev, bounced@resend.dev) accept mail without delivering it to anyone"),
        .init(id: "postmark", name: "Postmark", keyPrefixes: ["POSTMARK_"], npm: ["postmark"],
              composer: ["wildbit/postmark-php", "symfony/postmark-mailer"], values: ["postmark"],
              devOption: "Postmark's test token POSTMARK_API_TEST accepts mail without sending it"),
        .init(id: "sendgrid", name: "SendGrid", keyPrefixes: ["SENDGRID_"], npm: ["@sendgrid/mail"],
              composer: ["sendgrid/sendgrid", "symfony/sendgrid-mailer"], values: ["sendgrid"],
              devOption: "SendGrid's sandbox mode (mail_settings.sandbox_mode) checks a message without sending it"),
        .init(id: "mailgun", name: "Mailgun", keyPrefixes: ["MAILGUN_"], npm: ["mailgun.js", "mailgun-js"],
              composer: ["mailgun/mailgun-php", "symfony/mailgun-mailer"], values: ["mailgun"],
              devOption: "Mailgun's test mode (o:testmode=yes) accepts a message without delivering it, and a sandbox domain only delivers to addresses you authorise"),
        .init(id: "ses", name: "Amazon SES", keyPrefixes: ["SES_", "AWS_SES_"], npm: ["@aws-sdk/client-ses", "@aws-sdk/client-sesv2"],
              composer: ["symfony/amazon-mailer"], values: ["ses", "sesv2", "ses-v2", "ses_v2"],
              devOption: "SES's mailbox simulator (success@simulator.amazonses.com) accepts mail without delivering it, and in the SES sandbox only verified addresses receive mail"),
        .init(id: "brevo", name: "Brevo", keyPrefixes: ["BREVO_", "SENDINBLUE_"], npm: ["@getbrevo/brevo", "sib-api-v3-sdk"],
              composer: ["getbrevo/brevo-php", "symfony/brevo-mailer", "symfony/sendinblue-mailer"], values: ["brevo", "sendinblue"], devOption: nil),
        .init(id: "mailjet", name: "Mailjet", keyPrefixes: ["MAILJET_"], npm: ["node-mailjet"],
              composer: ["mailjet/mailjet-apiv3-php", "symfony/mailjet-mailer"], values: ["mailjet"], devOption: nil),
        .init(id: "mailersend", name: "MailerSend", keyPrefixes: ["MAILERSEND_"], npm: ["mailersend"],
              composer: ["mailersend/mailersend", "mailersend/laravel-driver", "symfony/mailer-send-mailer"], values: ["mailersend"], devOption: nil),
        .init(id: "mandrill", name: "Mandrill", keyPrefixes: ["MANDRILL_"], npm: ["@mailchimp/mailchimp_transactional"],
              composer: ["mailchimp/transactional", "symfony/mailchimp-mailer"], values: ["mandrill", "mailchimp"], devOption: nil),
        .init(id: "sparkpost", name: "SparkPost", keyPrefixes: ["SPARKPOST_"], npm: ["sparkpost"],
              composer: ["symfony/sparkpost-mailer"], values: ["sparkpost"], devOption: nil),
    ]

    /// Packages that send over SMTP (they can, at least): with one of these the app has an SMTP path.
    static let smtpNpm = ["nodemailer", "emailjs", "smtp-client"]
    static let smtpComposer = ["symfony/mailer", "phpmailer/phpmailer", "swiftmailer/swiftmailer"]

    struct Found {
        let provider: Provider
        /// What gave it away: key names with their file, package names, the setting that picks it.
        var evidence: [String]
        /// The transport or DSN setting that picks it, when one does.
        var pickedBy: String?
    }
    struct Report {
        var found: [Found] = []
        /// What says the app can send over SMTP too: nodemailer, symfony/mailer.
        var smtpPackages: [String] = []
        var apiOnly: Bool { !found.isEmpty && smtpPackages.isEmpty }
        /// The providers in a sentence: "Resend's API", "Resend's and Postmark's APIs".
        var names: String {
            let n = found.map { $0.provider.name + "'s" }
            return n.count == 1 ? n[0] + " API" : n.dropLast().joined(separator: ", ") + " and " + n.last! + " APIs"
        }
    }

    /// The names of a package.json's dependencies (all kinds) or a composer.json's requirements.
    static func packages(_ dir: String) -> (npm: Set<String>, composer: Set<String>) {
        func deps(_ file: String, _ sections: [String]) -> Set<String> {
            guard let d = FileManager.default.contents(atPath: dir + "/" + file),
                  let o = try? JSONSerialization.jsonObject(with: d) as? [String: Any] else { return [] }
            return Set(sections.flatMap { (o[$0] as? [String: Any])?.keys.map { $0.lowercased() } ?? [] })
        }
        return (deps("package.json", ["dependencies", "devDependencies", "optionalDependencies", "peerDependencies"]),
                deps("composer.json", ["require", "require-dev"]))
    }

    /// The provider a transport value or URL picks: "resend", "graph", "ses+api://…" (only the scheme is looked at).
    static func provider(forValue raw: String) -> Provider? {
        var v = raw.trimmingCharacters(in: .whitespaces).lowercased()
        if let r = v.range(of: "://") { v = String(v[..<r.lowerBound]) }
        if let plus = v.firstIndex(of: "+") { v = String(v[..<plus]) }
        guard !v.isEmpty else { return nil }
        return providers.first { $0.values.contains(v) }
    }

    /// A value safe to name in an answer: a short word such as graph or ses+api. Anything longer could be a secret.
    static func shown(_ value: String) -> String? {
        value.count <= 40 && !value.isEmpty && value.allSatisfy { $0.isLetter || $0.isNumber || "+-_.".contains($0) } ? value : nil
    }

    /// What the app in `dir` sends mail through, from its env files (and its .env.example's key names) and packages.
    static func detect(_ dir: String, files: [MailEnv.File]) -> Report {
        var r = Report()
        var byID: [String: Found] = [:], order: [String] = []
        func add(_ p: Provider, _ evidence: String, pickedBy: String? = nil) {
            if byID[p.id] == nil { byID[p.id] = Found(provider: p, evidence: []); order.append(p.id) }
            if !byID[p.id]!.evidence.contains(evidence) { byID[p.id]!.evidence.append(evidence) }
            if let pickedBy, byID[p.id]!.pickedBy == nil { byID[p.id]!.pickedBy = pickedBy }
        }
        // A transport setting or DSN that picks a provider.
        for k in MailEnv.transportKeys + MailEnv.urlKeys.sorted() {
            guard let e = MailEnv.effective(files, k), let p = provider(forValue: e.value) else { continue }
            add(p, "\(k) (\(e.file))", pickedBy: k)
        }
        // Keys named after a provider, in the env files or the example.
        let example = [".env.example", ".env.local.example", ".env.sample", ".env.dist"].lazy
            .compactMap { n in (try? String(contentsOfFile: dir + "/" + n, encoding: .utf8)).map { (n, EnvSecrets.keys($0)) } }.first
        for (file, keys) in files.map({ ($0.name, $0.keys) }) + (example.map { [$0] } ?? []) {
            for k in keys where !k.hasPrefix("GRAPHQL") {
                guard let p = providers.first(where: { p in p.keyPrefixes.contains { k.hasPrefix($0) } }) else { continue }
                add(p, "\(k) (\(file))")
            }
        }
        let pk = packages(dir)
        for p in providers {
            for n in p.npm where pk.npm.contains(n) { add(p, "package \(n)") }
            for n in p.composer where pk.composer.contains(n) { add(p, "package \(n)") }
        }
        r.found = order.compactMap { byID[$0] }
        r.smtpPackages = smtpNpm.filter(pk.npm.contains) + smtpComposer.filter(pk.composer.contains)
        return r
    }
}
