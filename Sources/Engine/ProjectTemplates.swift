import Foundation

/// Starting points for a new project. Each is made by the framework's own generator, then pinned to one port so it
/// never drifts onto another project's.
public struct ProjectTemplate: Sendable, Identifiable, Equatable {
    public let id: String, name: String, detail: String, icon: String
    /// Grouping in the starter picker: JavaScript, PHP, Python, Ruby, Go, Other.
    public let language: String
    /// Run in the parent folder; `{name}` is the new folder.
    public let create: String
    /// The stack command; `{port}` is filled in.
    public let run: String
    /// In package.json, the dev script as generated and as pinned (`{port}` filled in).
    public let pin: (from: String, to: String)?
    /// What the generator needs on the PATH.
    public let needs: [String]
    public let laravel: Bool
    /// The framework names Devtop reports for a project made with it, so a developer's own projects rank it.
    public let detects: [String]
    public static func == (a: Self, b: Self) -> Bool { a.id == b.id }

    public init(id: String, name: String, detail: String, icon: String, language: String, create: String, run: String,
                pin: (from: String, to: String)? = nil, needs: [String], laravel: Bool = false, detects: [String] = []) {
        self.id = id; self.name = name; self.detail = detail; self.icon = icon; self.language = language; self.create = create
        self.run = run; self.pin = pin; self.needs = needs; self.laravel = laravel; self.detects = detects.isEmpty ? [name] : detects
    }

    /// Every starter, most widely used first within each language. Each generator runs without questions.
    public static let all: [ProjectTemplate] = [
        .init(id: "next", name: "Next.js", detail: "React with the App Router, TypeScript and Tailwind", icon: "n.square", language: "JavaScript",
              create: "npx --yes create-next-app@latest {name} --ts --eslint --tailwind --app --src-dir --use-npm --import-alias '@/*' --yes",
              run: "npm run dev", pin: (#""dev": "next dev"#, #""dev": "next dev -p {port}"#), needs: ["node"], detects: ["Next.js", "Payload"]),
        .init(id: "vite", name: "Vite + React", detail: "A React single-page app with TypeScript", icon: "bolt.square", language: "JavaScript",
              create: "npm create --yes vite@latest {name} -- --template react-ts && cd {name} && npm install",
              run: "npm run dev", pin: (#""dev": "vite"#, #""dev": "vite --port {port} --strictPort"#), needs: ["node"], detects: ["Vite", "React"]),
        .init(id: "nuxt", name: "Nuxt", detail: "Vue with file-based routing and server routes", icon: "n.circle", language: "JavaScript",
              create: "npx --yes nuxi@latest init {name} --packageManager npm --no-gitInit --template minimal --no-modules",
              run: "npm run dev", pin: (#""dev": "nuxt dev"#, #""dev": "nuxt dev --port {port}"#), needs: ["node"]),
        .init(id: "sveltekit", name: "SvelteKit", detail: "Svelte with routing, TypeScript, minimal", icon: "s.square", language: "JavaScript",
              create: "npx --yes sv@latest create {name} --template minimal --types ts --no-add-ons --install npm",
              run: "npm run dev", pin: (#""dev": "vite dev"#, #""dev": "vite dev --port {port} --strictPort"#), needs: ["node"], detects: ["SvelteKit", "Svelte"]),
        .init(id: "astro", name: "Astro", detail: "A content site, minimal starter", icon: "sparkles", language: "JavaScript",
              create: "npm create --yes astro@latest {name} -- --template minimal --install --no-git --yes",
              run: "npm run dev", pin: (#""dev": "astro dev"#, #""dev": "astro dev --port {port}"#), needs: ["node"]),
        .init(id: "react-router", name: "React Router", detail: "Full-stack React, the successor to Remix", icon: "r.square", language: "JavaScript",
              create: "npx --yes create-react-router@latest {name} --yes --no-git-init --install",
              run: "npm run dev", pin: (#""dev": "react-router dev"#, #""dev": "react-router dev --port {port}"#), needs: ["node"], detects: ["Remix", "React Router"]),
        .init(id: "express", name: "Express", detail: "A small Node API", icon: "server.rack", language: "JavaScript",
              create: #"mkdir {name} && cd {name} && npm init -y >/dev/null && npm install express cors && printf '%s\n' "const express = require('express');" "const cors = require('cors');" "const app = express();" "// The websites that may call this from a browser, set by Devtop." "app.use(cors({ origin: (process.env.FRONTEND_URL || '').split(',').filter(Boolean) }));" "app.use(express.json());" "app.get('/', (req, res) => res.json({ ok: true }));" "const port = process.env.PORT || 3000;" "app.listen(port, () => console.log('Listening on ' + port));" > index.js && npm pkg set scripts.dev='node --watch index.js'"#,
              run: "PORT={port} npm run dev", needs: ["node"], detects: ["Express", "Node.js"]),
        .init(id: "nest", name: "NestJS", detail: "A structured TypeScript API", icon: "building.columns", language: "JavaScript",
              create: "npx --yes @nestjs/cli@latest new {name} --package-manager npm --skip-git",
              run: "PORT={port} npm run start:dev", needs: ["node"]),
        .init(id: "expo", name: "Expo", detail: "A phone app for iOS and Android with React Native", icon: "iphone", language: "JavaScript",
              create: "npx --yes create-expo-app@latest {name} --yes --template default",
              run: "npx expo start --port {port}", needs: ["node"]),
        .init(id: "laravel", name: "Laravel", detail: "PHP with its first-party starter", icon: "l.square", language: "PHP",
              create: "composer create-project --no-interaction laravel/laravel {name}",
              run: "php artisan serve --port={port}", needs: ["php", "composer"], laravel: true),
        .init(id: "symfony", name: "Symfony", detail: "The Symfony skeleton, ready to add bundles", icon: "s.circle", language: "PHP",
              create: "composer create-project --no-interaction symfony/skeleton {name}",
              run: "php -S 127.0.0.1:{port} -t public", needs: ["php", "composer"]),
        .init(id: "django", name: "Django", detail: "Python with its own virtual environment", icon: "d.square", language: "Python",
              create: "mkdir {name} && cd {name} && python3 -m venv .venv && .venv/bin/pip install -q django && .venv/bin/django-admin startproject config . && .venv/bin/pip freeze > requirements.txt",
              run: ".venv/bin/python manage.py runserver {port}", needs: ["python3"]),
        .init(id: "fastapi", name: "FastAPI", detail: "A Python API with its own virtual environment", icon: "p.square", language: "Python",
              create: #"mkdir {name} && cd {name} && python3 -m venv .venv && .venv/bin/pip install -q fastapi 'uvicorn[standard]' && printf '%s\n' 'import os' '' 'from fastapi import FastAPI' 'from fastapi.middleware.cors import CORSMiddleware' '' 'app = FastAPI()' '# The websites that may call this from a browser, set by Devtop.' 'origins = [o for o in os.getenv("FRONTEND_URL", "").split(",") if o]' 'app.add_middleware(CORSMiddleware, allow_origins=origins, allow_methods=["*"], allow_headers=["*"])' '' '' '@app.get("/")' 'def home():' '    return {"ok": True}' > main.py && .venv/bin/pip freeze > requirements.txt"#,
              run: ".venv/bin/uvicorn main:app --reload --port {port}", needs: ["python3"]),
        .init(id: "rails", name: "Rails", detail: "Ruby on Rails, the minimal setup", icon: "tram", language: "Ruby",
              // Where gems put their commands, which is often not on the PATH; macOS's own `rails` only says to install it.
              create: "\"$(ruby -e 'print Gem.bindir')/rails\" new {name} --skip-git --minimal",
              run: "bin/rails server -p {port}", needs: ["rails"]),
        .init(id: "go", name: "Go", detail: "A web server on the standard library", icon: "g.square", language: "Go",
              create: #"mkdir {name} && cd {name} && go mod init {name} && printf '%s\n' 'package main' '' 'import (' '    "fmt"' '    "net/http"' '    "os"' ')' '' 'func main() {' '    http.HandleFunc("/", func(w http.ResponseWriter, r *http.Request) { fmt.Fprintln(w, "ok") })' '    port := os.Getenv("PORT")' '    if port == "" {' '        port = "8080"' '    }' '    fmt.Println("Listening on " + port)' '    http.ListenAndServe(":"+port, nil)' '}' > main.go && gofmt -w main.go"#,
              run: "PORT={port} go run .", needs: ["go"], detects: ["Go", "Gin", "Echo", "Fiber", "chi"]),
    ]
    public enum Kind: String, Sendable { case web, api, mobile }
    /// What it makes: a website, something behind one, or a phone app. Laravel and Rails can be either; beside a website they are its API.
    public var kind: Kind {
        switch id { case "express", "nest", "laravel", "symfony", "django", "fastapi", "rails", "go": .api; case "expo": .mobile; default: .web }
    }
    /// Its logo in Simple Icons, when it has one.
    public var logo: String? {
        ["next": "nextdotjs", "vite": "vite", "nuxt": "nuxt", "sveltekit": "svelte", "astro": "astro", "react-router": "react", "express": "express", "nest": "nestjs", "laravel": "laravel",
         "symfony": "symfony", "django": "django", "fastapi": "fastapi", "rails": "rubyonrails", "go": "go", "expo": "expo"][id]
    }
    /// The setting a page reads its API's address from. Frameworks only pass names like these on to the browser.
    public var apiKey: String? {
        ["next": "NEXT_PUBLIC_API_URL", "vite": "VITE_API_URL", "react-router": "VITE_API_URL", "nuxt": "NUXT_PUBLIC_API_URL", "sveltekit": "PUBLIC_API_URL", "astro": "PUBLIC_API_URL", "expo": "EXPO_PUBLIC_API_URL"][id]
    }
    /// The six shown before a developer has said what they use and Devtop has found nothing of theirs.
    public static let defaults = ["next", "vite", "astro", "laravel", "express", "fastapi"]

    /// Any generator the developer types. Run in the parent folder, it must make the folder `{name}`.
    public static func custom(create: String, run: String) -> ProjectTemplate {
        .init(id: "custom", name: "Custom command", detail: "Your own generator", icon: "terminal", language: "Other",
              create: create, run: run, needs: [])
    }

    /// The starters to show first: the ones the developer chose, else the ones their projects use (most used first),
    /// else the defaults.
    public static func preferred(chosen: [String]?, used: [String: Int]) -> [ProjectTemplate] {
        if let chosen, !chosen.isEmpty { return all.filter { chosen.contains($0.id) } }
        let ranked = all.map { t in (t, t.detects.reduce(0) { $0 + (used[$1] ?? 0) }) }.filter { $0.1 > 0 }
            .sorted { $0.1 > $1.1 }.map(\.0)
        return ranked.isEmpty ? all.filter { defaults.contains($0.id) } : Array(ranked.prefix(6))
    }

    public func command(_ name: String) -> String { create.replacingOccurrences(of: "{name}", with: Shell.quote(name)) }
    public func runCommand(_ port: UInt16) -> String { run.replacingOccurrences(of: "{port}", with: String(port)) }

    /// Pins the dev script to the port in package.json. True when it changed.
    public func pinPort(root: String, port: UInt16) -> Bool {
        guard let pin, let text = try? String(contentsOfFile: root + "/package.json", encoding: .utf8), text.contains(pin.from) else { return false }
        let to = pin.to.replacingOccurrences(of: "{port}", with: String(port))
        // Only the exact generated script, so a closing quote follows; nothing else in the file changes.
        let out = text.replacingOccurrences(of: pin.from + "\"", with: to + "\"")
        return (try? out.write(toFile: root + "/package.json", atomically: true, encoding: .utf8)) != nil && out != text
    }

    /// Folder names the generators accept: lowercase letters, digits and hyphens.
    public static func validName(_ s: String) -> Bool {
        !s.isEmpty && s.count <= 60 && s.first!.isLetter && s.allSatisfy { ($0.isASCII && ($0.isLowercase || $0.isNumber)) || $0 == "-" } && !s.hasSuffix("-")
    }
}

/// Which command-line tools this Mac has, found the way a terminal finds them (nvm, Herd, asdf, mise, Homebrew…).
public enum ToolCheck {
    /// One shell for all of them, "ruby" meaning one new enough for Rails. Rails is run rather than looked up: macOS ships a `rails` stub that only says to
    /// install it.
    public static func available(_ tools: Set<String>) -> Set<String> {
        guard !tools.isEmpty else { return [] }
        let probes = tools.sorted().map { t in
            t == "rails" ? "\"$(ruby -e 'print Gem.bindir' 2>/dev/null)/rails\" -v 2>/dev/null </dev/null | grep -qE '^Rails [0-9]' && echo rails"
                : t == "ruby" ? "ruby -e 'exit((RUBY_VERSION.split(\".\").map(&:to_i) <=> [3, 2]) >= 0)' 2>/dev/null && echo ruby" // new enough for Rails
                         : "command -v \(Shell.quote(t)) >/dev/null 2>&1 && echo \(Shell.quote(t))"
        }.joined(separator: "; ")
        let p = Process(), out = Pipe()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh"); p.arguments = Shell.userArgs(probes)
        p.standardOutput = out; p.standardError = FileHandle.nullDevice; p.standardInput = FileHandle.nullDevice
        guard (try? p.run()) != nil else { return [] }
        let stop = DispatchWorkItem { [weak p] in if let p, p.isRunning { p.terminate() } }
        DispatchQueue.global().asyncAfter(deadline: .now() + 10, execute: stop)
        let d = out.fileHandleForReading.readDataToEndOfFile(); p.waitUntilExit(); stop.cancel()
        return Set(String(decoding: d, as: UTF8.self).split(separator: "\n").map(String.init)).intersection(tools)
    }
}
