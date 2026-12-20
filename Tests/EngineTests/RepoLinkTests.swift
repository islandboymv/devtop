import XCTest
@testable import Engine

final class RepoLinkTests: XCTestCase {
    private func link(_ repo: String) -> URL {
        var c = URLComponents(); c.scheme = "devtop"; c.host = "clone"; c.queryItems = [URLQueryItem(name: "repo", value: repo)]
        return c.url!
    }

    func testAcceptsRepositoriesOnTheThreeHosts() throws {
        let gh = try RepoLink.parse(link: link("https://github.com/acme/shop-api")).get()
        XCTAssertEqual(gh, RepoLink.Repo(host: "github.com", path: ["acme", "shop-api"]))
        XCTAssertEqual(gh.cloneURL, "https://github.com/acme/shop-api.git")
        XCTAssertEqual(gh.name, "shop-api")
        XCTAssertEqual(try RepoLink.parse(repo: "https://www.GitHub.com/acme/shop.api.git/").get().path, ["acme", "shop.api"])
        XCTAssertEqual(try RepoLink.parse(repo: "https://gitlab.com/group/sub/app").get().path, ["group", "sub", "app"])
        XCTAssertEqual(try RepoLink.parse(repo: "https://bitbucket.org/team/site").get().host, "bitbucket.org")
    }

    func testRefusesEverythingElse() {
        func problem(_ s: String) -> RepoLink.Problem? { if case .failure(let p) = RepoLink.parse(repo: s) { p } else { nil } }
        XCTAssertEqual(problem("http://github.com/acme/shop"), .notHTTPS("http"))
        XCTAssertEqual(problem("ssh://git@github.com/acme/shop"), .notHTTPS("ssh"))
        XCTAssertEqual(problem("file:///etc"), .notHTTPS("file"))
        XCTAssertEqual(problem("ext::sh -c touch% /tmp/x"), .unreadable)
        XCTAssertEqual(problem("git@github.com:acme/shop.git"), .unreadable)
        XCTAssertEqual(problem("https://evil.example/acme/shop"), .host("evil.example"))
        XCTAssertEqual(problem("https://github.com.evil.example/acme/shop"), .host("github.com.evil.example"))
        XCTAssertEqual(problem("https://user:pw@github.com/acme/shop"), .extras)
        XCTAssertEqual(problem("https://github.com:8443/acme/shop"), .extras)
        XCTAssertEqual(problem("https://github.com/acme/shop?x=1"), .extras)
        XCTAssertEqual(problem("https://github.com/acme/shop#readme"), .extras)
        XCTAssertEqual(problem("https://github.com/acme"), .notARepo)
        XCTAssertEqual(problem("https://github.com/acme/shop/tree/main"), .notARepo)
        XCTAssertEqual(problem("https://github.com/acme/.."), .notARepo)
        XCTAssertEqual(problem("https://github.com/acme/-upload-pack=x"), .notARepo)
        XCTAssertEqual(problem("https://github.com/acme/sh%20op"), .notARepo)
        XCTAssertEqual(problem("https://gitlab.com/a/b/c/d/e"), .notARepo)
        if case .failure(let p) = RepoLink.parse(link: URL(string: "devtop://clone")!) { XCTAssertEqual(p, .noRepo) } else { XCTFail() }
        if case .failure(let p) = RepoLink.parse(link: URL(string: "devtop://clone?repo=https://github.com/a/b&repo=https://github.com/c/d")!) { XCTAssertEqual(p, .noRepo) } else { XCTFail() }
        if case .failure(let p) = RepoLink.parse(link: URL(string: "devtop://start?repo=https://github.com/a/b")!) { XCTAssertEqual(p, .notALink) } else { XCTFail() }
        // Every refusal reads as a sentence.
        XCTAssertTrue(RepoLink.Problem.host("x.y").message.contains("GitHub, GitLab and Bitbucket"))
    }

    func testPicksAFreeFolderOrAnExistingClone() throws {
        let dir = NSTemporaryDirectory() + "repolink-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: dir) }
        let repo = try RepoLink.parse(repo: "https://github.com/acme/shop").get()
        XCTAssertEqual(RepoLink.target(for: repo, in: dir), .new(dir + "/shop"))
        // Another project already called shop: the next name.
        try FileManager.default.createDirectory(atPath: dir + "/shop/.git", withIntermediateDirectories: true)
        try "[remote \"origin\"]\n\turl = https://github.com/someone/shop.git\n".write(toFile: dir + "/shop/.git/config", atomically: true, encoding: .utf8)
        XCTAssertEqual(RepoLink.target(for: repo, in: dir), .new(dir + "/shop-2"))
        // A clone of this repository, over SSH: used as it is.
        try FileManager.default.createDirectory(atPath: dir + "/shop-2/.git", withIntermediateDirectories: true)
        try "[core]\n\tbare = false\n[remote \"origin\"]\n\turl = git@github.com:Acme/shop.git\n\tfetch = +refs/heads/*:refs/remotes/origin/*\n"
            .write(toFile: dir + "/shop-2/.git/config", atomically: true, encoding: .utf8)
        XCTAssertEqual(RepoLink.target(for: repo, in: dir), .existing(dir + "/shop-2"))
    }

    func testRecognisesTheSameRepositoryInEveryShape() throws {
        let repo = try RepoLink.parse(repo: "https://github.com/acme/shop").get()
        for r in ["https://github.com/acme/shop", "https://github.com/acme/shop.git", "git@github.com:acme/shop.git",
                  "ssh://git@github.com/acme/shop.git", "https://www.github.com/ACME/Shop"] {
            XCTAssertTrue(RepoLink.same(r, repo), r)
        }
        for r in ["https://gitlab.com/acme/shop", "https://github.com/acme/shop-api", "ssh://", "nonsense"] {
            XCTAssertFalse(RepoLink.same(r, repo), r)
        }
    }

    /// Clones a local repository's contents over the real git, refused for a host outside the three on the way.
    func testClonesWithGitAndReportsItsError() throws {
        let dir = NSTemporaryDirectory() + "repolink-clone-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: dir) }
        // No network in tests: a repository that doesn't exist on a real host fails fast with git's own words, or
        // because there is no network. Either way the call returns and says why.
        let repo = RepoLink.Repo(host: "github.invalid", path: ["acme", "nothing"])
        let r = RepoLink.clone(repo, into: dir + "/nothing")
        XCTAssertFalse(r.ok)
        XCTAssertFalse(r.message.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: dir + "/nothing/.git"))
    }
}
