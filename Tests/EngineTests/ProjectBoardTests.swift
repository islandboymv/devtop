import XCTest
@testable import Engine

final class ProjectBoardTests: XCTestCase {
    private func roots(_ b: ProjectBoard, _ all: [String], _ name: String? = nil) -> [String] { b.shelves(all).first { $0.category?.name == name }?.roots ?? [] }

    func testNothingArrangedIsDevtopsOrder() {
        let b = ProjectBoard()
        XCTAssertEqual(b.shelves(["b", "a"]).map(\.roots), [["b", "a"]]); XCTAssertNil(b.places())
    }
    /// A dropped card takes the place of the one it is dropped on, from either side.
    func testDropTakesThePlace() {
        var b = ProjectBoard(); let all = ["a", "b", "c", "d"]
        b.drop("a", on: "c", in: nil, shown: all); XCTAssertEqual(roots(b, all), ["b", "c", "a", "d"])
        b.drop("d", on: "b", in: nil, shown: roots(b, all)); XCTAssertEqual(roots(b, all), ["d", "b", "c", "a"])
        XCTAssertEqual(roots(b, ["a", "c", "b", "d"]), ["d", "b", "c", "a"], "starting one doesn't move it")
        b.unsort(nil); XCTAssertEqual(roots(b, all), all)
    }
    func testCategories() {
        var b = ProjectBoard(); let all = ["a", "b", "c", "d"]
        let work = b.add("Work", with: ["c"]), home = b.add("Home")
        XCTAssertEqual(roots(b, all, "Work"), ["c"]); XCTAssertEqual(roots(b, all), ["a", "b", "d"])
        b.drop("a", on: "c", in: work.id, shown: ["c"]); XCTAssertEqual(roots(b, all, "Work"), ["a", "c"])
        b.drop("a", on: nil, in: home.id, shown: []); XCTAssertEqual(roots(b, all, "Home"), ["a"]); XCTAssertEqual(roots(b, all, "Work"), ["c"])
        b.shift(home.id, by: -1); XCTAssertEqual(b.categories.map(\.name), ["Home", "Work"])
        b.shift(home.id, by: -1); XCTAssertEqual(b.categories.map(\.name), ["Home", "Work"])
        b.file("a", in: nil); XCTAssertNil(b.category(of: "a"))
        b.delete(work.id); XCTAssertEqual(Set(roots(b, all)), Set(all), "deleting a category loses no project")
    }
    /// Ticking several at once: new ones come from wherever they were, the rest keep their place.
    func testFillingACategory() {
        var b = ProjectBoard(); let all = ["a", "b", "c", "d"]
        let work = b.add("Work", with: ["c", "a"]), home = b.add("Home", with: ["d"])
        b.drop("a", on: "c", in: work.id, shown: ["c", "a"])
        b.fill(work.id, with: ["a", "b", "d"])
        XCTAssertEqual(roots(b, all, "Work"), ["a", "b", "d"]); XCTAssertEqual(roots(b, all, "Home"), []); XCTAssertEqual(roots(b, all), ["c"])
        b.fill("gone", with: ["a"]); XCTAssertEqual(roots(b, all, "Work"), ["a", "b", "d"])
        b.fill(home.id, with: []); XCTAssertEqual(roots(b, all), ["c"])
    }
    /// Sorting while a search hides some, or while one isn't running, keeps the hidden ones where they were.
    func testHiddenOnesKeepTheirPlace() {
        var b = ProjectBoard()
        b.drop("e", on: "a", in: nil, shown: ["a", "b", "c", "d", "e"]) // e a b c d
        b.drop("d", on: "a", in: nil, shown: ["a", "d"])
        let now = roots(b, ["a", "b", "c", "d", "e"])
        XCTAssertEqual(Set(now).count, 5); XCTAssertLessThan(now.firstIndex(of: "d")!, now.firstIndex(of: "a")!)
        XCTAssertEqual(now.firstIndex(of: "b")!, now.firstIndex(of: "a")! + 1); XCTAssertEqual(now.first, "e")
        XCTAssertEqual(roots(b, ["a", "b", "new"]).last, "new")
    }
    func testHiding() throws {
        var b = ProjectBoard(); let all = ["a", "b", "c"]
        let work = b.add("Work", with: all)
        b.hide(["b"])
        let s = b.shelves(all)[0]
        XCTAssertEqual(s.roots, ["a", "c"]); XCTAssertEqual(s.all, all); XCTAssertEqual(s.hidden, ["b"])
        b.drop("c", on: "a", in: work.id, shown: s.roots)
        XCTAssertEqual(roots(b, all, "Work"), ["c", "a"])
        b.hide(["b"], false); XCTAssertEqual(roots(b, all, "Work"), ["c", "a", "b"], "back in its place")
        b.hide(["a"]); b.delete(work.id); XCTAssertTrue(b.isHidden("a"), "deleting the category doesn't show it again")
        XCTAssertEqual(try JSONDecoder().decode(ProjectBoard.self, from: JSONEncoder().encode(b)), b)
    }
    /// A board saved by a Devtop without hiding keeps its categories.
    func testOlderBoardStillReads() throws {
        let old = #"{"categories":[{"id":"1","name":"Work","roots":["a"]}],"loose":["b"],"sorted":["1"]}"#
        let b = try JSONDecoder().decode(ProjectBoard.self, from: Data(old.utf8))
        XCTAssertEqual(b.categories.map(\.name), ["Work"]); XCTAssertFalse(b.isHidden("a"))
    }
    func testSavedAndRead() throws {
        var b = ProjectBoard(); let c = b.add("Work", with: ["a"]); b.fold(c.id); b.front("z")
        XCTAssertEqual(try JSONDecoder().decode(ProjectBoard.self, from: JSONEncoder().encode(b)), b)
    }
}
