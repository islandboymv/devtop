import XCTest
@testable import Engine

final class TestRunsTests: XCTestCase {
    var dir = ""
    override func setUp() {
        dir = NSTemporaryDirectory() + "testruns-\(UUID().uuidString)"
        try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true)
    }
    override func tearDown() { try? FileManager.default.removeItem(atPath: dir) }
    func write(_ rel: String, _ text: String = "") {
        let p = dir + "/" + rel
        try? FileManager.default.createDirectory(atPath: (p as NSString).deletingLastPathComponent, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: p, contents: Data(text.utf8))
    }
    func folder(_ name: String) -> String { let d = dir + "/" + name; try? FileManager.default.createDirectory(atPath: d, withIntermediateDirectories: true); return d }

    // MARK: Detection

    func testDetectsEachRunner() {
        func plan(_ name: String, _ files: [String: String]) -> TestPlan? {
            for (f, t) in files { write(name + "/" + f, t) }
            return TestDetect.plan(in: folder(name))
        }
        XCTAssertEqual(plan("laravel", ["artisan": "", "composer.json": #"{"require":{"laravel/framework":"^11.0"}}"#])?.command, "php artisan test")
        XCTAssertEqual(plan("laravel", [:])?.tool, .artisan)
        XCTAssertEqual(plan("pest", ["composer.json": #"{"require-dev":{"pestphp/pest":"^2.0"}}"#])?.command, "vendor/bin/pest")
        XCTAssertEqual(plan("phpunit", ["composer.json": "{}", "phpunit.xml.dist": "<phpunit/>"])?.tool, .phpunit)
        let vitest = plan("web", ["package.json": #"{"scripts":{"test":"vitest run"}}"#, "pnpm-lock.yaml": "", "src/cart.test.ts": ""])
        XCTAssertEqual(vitest?.command, "pnpm test"); XCTAssertEqual(vitest?.tool, .vitest); XCTAssertEqual(vitest?.structured, true)
        XCTAssertEqual(plan("cra", ["package.json": #"{"scripts":{"test":"react-scripts test"}}"#, "src/App.test.js": ""])?.tool, .jest)
        let chained = plan("chain", ["package.json": #"{"scripts":{"test":"tsc && jest"}}"#, "__tests__/a.js": ""])
        // Set up, but nothing to run yet.
        XCTAssertNil(plan("bare", ["package.json": #"{"scripts":{"test":"vitest run"}}"#]))
        // A pnpm workspace's app runs with pnpm, and bun runs test files with no script.
        write("ws/pnpm-workspace.yaml", "packages: [apps/*]")
        XCTAssertEqual(plan("ws/apps/site", ["package.json": #"{"scripts":{"test":"vitest"}}"#, "a.spec.ts": ""])?.command, "pnpm test")
        XCTAssertEqual(plan("bunny", ["package.json": "{}", "bun.lock": "", "src/index.test.ts": ""])?.command, "bun test")
        XCTAssertEqual(chained?.tool, .jest); XCTAssertEqual(chained?.structured, false)
        XCTAssertNil(plan("placeholder", ["package.json": #"{"scripts":{"test":"echo \"Error: no test specified\" && exit 1"}}"#]))
        XCTAssertEqual(plan("py", ["pyproject.toml": "[tool.pytest.ini_options]\n", ".venv/bin/pytest": ""])?.command, ".venv/bin/pytest")
        XCTAssertEqual(plan("uvpy", ["conftest.py": "", "uv.lock": ""])?.command, "uv run pytest")
        XCTAssertEqual(plan("gosvc", ["go.mod": "module example.com/gosvc\n"])?.command, "go test ./...")
        XCTAssertEqual(plan("crate", ["Cargo.toml": "[package]\n"])?.command, "cargo test")
        XCTAssertEqual(plan("pkg", ["Package.swift": ""])?.command, "swift test")
        XCTAssertEqual(plan("rb", ["Gemfile": "gem 'rspec-rails'\n"])?.command, "bundle exec rspec")
        XCTAssertEqual(plan("rails", ["Gemfile": "gem 'rails'\n", "bin/rails": "", "test/models/.keep": ""])?.command, "bin/rails test")
        XCTAssertNil(plan("empty", ["README.md": "hi"]))
    }

    func testPlansCoverEachAppAndUseOverrides() {
        write("backend/artisan"); write("backend/composer.json", #"{"require":{"laravel/framework":"^11"}}"#)
        write("frontend/package.json", #"{"scripts":{"dev":"vite","test":"vitest"}}"#); write("frontend/src/a.test.ts")
        let plans = TestDetect.plans(dir, overrides: [:])
        XCTAssertEqual(plans.map(\.folder), ["backend", "frontend"])
        XCTAssertEqual(plans.map(\.command), ["php artisan test", "npm test"])
        // Playwright beside the frontend's Vitest is its own suite, run from its e2e folder.
        write("frontend/playwright.config.ts"); write("frontend/e2e/home.spec.ts")
        XCTAssertEqual(TestDetect.plans(dir, overrides: [:]).last?.command, "npx playwright test -c ../playwright.config.ts")
        XCTAssertEqual(TestDetect.plans(dir, overrides: [:]).last?.folder, "frontend/e2e")
        let own = TestDetect.plans(dir, overrides: ["backend": "vendor/bin/pest --parallel", "frontend": "npm test"])
        XCTAssertEqual(own[0].tool, .pest); XCTAssertTrue(own[0].custom)
        // The same "npm test" as detected keeps the script's runner.
        XCTAssertEqual(own[1].tool, .vitest)
        XCTAssertEqual(TestTool.guess("composer test"), .other)
        XCTAssertEqual(TestTool.guess("./vendor/bin/phpunit --testsuite Unit"), .phpunit)
        XCTAssertEqual(TestTool.guess("go test -race ./..."), .go)
    }

    func testOverridesPersist() {
        let was = TestFile.path
        TestFile.path = dir + "/test-commands.json"; defer { TestFile.path = was }
        TestFile.setCommand("vendor/bin/pest", root: "/w/shop", folder: "api")
        XCTAssertEqual(TestFile.commands()["/w/shop"]?["api"], "vendor/bin/pest")
        TestFile.setCommand("  ", root: "/w/shop", folder: "api")
        XCTAssertNil(TestFile.commands()["/w/shop"])
    }

    // MARK: Commands

    func testInvocationAddsReportsAndFilters() {
        let f = [TestFailure(name: "test_tax with data set #0", message: "", key: "test_tax"), TestFailure(name: "test_total", message: "", key: "test_total")]
        XCTAssertEqual(TestPlan(command: "php artisan test").invocation(report: "/tmp/r.xml", only: f),
                       "php artisan test --log-junit /tmp/r.xml --filter '/(?:test_tax|test_total)/'")
        XCTAssertEqual(TestPlan(command: "npm test", tool: .vitest).invocation(report: "/tmp/r.xml"),
                       "npm test -- --reporter=default --reporter=junit --outputFile.junit=/tmp/r.xml")
        XCTAssertEqual(TestPlan(command: "pnpm test", tool: .jest).invocation(report: "/tmp/r.json", only: [TestFailure(name: "cart adds", message: "", key: "adds (2)")]),
                       "pnpm test --json --outputFile=/tmp/r.json --testLocationInResults -t 'adds \\(2\\)'")
        XCTAssertEqual(TestPlan(command: "go test ./...").invocation(report: "", only: [TestFailure(name: "TestA/x", message: "", key: "TestA"), TestFailure(name: "TestB", message: "", key: "TestB")]),
                       "go test -json -run '^(TestA|TestB)$' ./...")
        XCTAssertEqual(TestPlan(command: "python3 -m pytest").invocation(report: "/tmp/r.xml", only: [TestFailure(name: "t", message: "", key: "tests/test_a.py::TestX::test_y")]),
                       "python3 -m pytest --junitxml=/tmp/r.xml -o junit_family=xunit1 tests/test_a.py::TestX::test_y")
        XCTAssertEqual(TestPlan(command: "cargo test").invocation(report: "", only: [TestFailure(name: "cart::tests::adds", message: "", key: "cart::tests::adds")]),
                       "cargo test -- --exact cart::tests::adds")
        XCTAssertEqual(TestPlan(command: "cargo test").invocation(report: ""), "cargo test")
        XCTAssertEqual(TestPlan(command: "bundle exec rspec").invocation(report: "/tmp/r.json", only: [TestFailure(name: "x", message: "", key: "spec/cart_spec.rb[1:2]")]),
                       "bundle exec rspec --format progress --format json --out /tmp/r.json 'spec/cart_spec.rb[1:2]'")
        XCTAssertEqual(TestPlan(command: "bin/rails test").invocation(report: "", only: [TestFailure(name: "x", message: "", key: "test/models/cart_test.rb:6")]),
                       "bin/rails test test/models/cart_test.rb:6")
        // A chained command runs as it is.
        let chained = TestPlan(command: "make db && vendor/bin/phpunit")
        XCTAssertFalse(chained.structured); XCTAssertFalse(chained.rerunsFailures)
        XCTAssertEqual(chained.invocation(report: "/tmp/r.xml"), "make db && vendor/bin/phpunit")
        XCTAssertFalse(TestPlan(command: "npm test", tool: .npm).rerunsFailures)
    }

    // MARK: Parsers

    func testPHPUnitJUnit() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <testsuites>
          <testsuite name="/w/shop/phpunit.xml" tests="4" assertions="4" errors="1" failures="1" skipped="1" time="0.052">
            <testsuite name="Feature" tests="4" assertions="4" errors="1" failures="1" skipped="1" time="0.052">
              <testsuite name="Tests\\Feature\\CheckoutTest" file="/w/shop/tests/Feature/CheckoutTest.php" tests="4" assertions="4" errors="1" failures="1" skipped="1" time="0.052">
                <testcase name="test_cart_total" file="/w/shop/tests/Feature/CheckoutTest.php" line="12" class="Tests\\Feature\\CheckoutTest" classname="Tests.Feature.CheckoutTest" assertions="1" time="0.011"/>
                <testcase name="test_discount_applies" file="/w/shop/tests/Feature/CheckoutTest.php" line="20" class="Tests\\Feature\\CheckoutTest" classname="Tests.Feature.CheckoutTest" assertions="1" time="0.009">
                  <failure type="PHPUnit\\Framework\\ExpectationFailedException">Tests\\Feature\\CheckoutTest::test_discount_applies
        Failed asserting that 90 matches expected 80.

        /w/shop/tests/Feature/CheckoutTest.php:24</failure>
                </testcase>
                <testcase name="test_tax with data set #0" file="/w/shop/tests/Feature/CheckoutTest.php" line="30" class="Tests\\Feature\\CheckoutTest" classname="Tests.Feature.CheckoutTest" assertions="0" time="0.004">
                  <error type="Error">Tests\\Feature\\CheckoutTest::test_tax with data set #0
        Error: Call to undefined method App\\Models\\Cart::tax()

        /w/shop/app/Models/Cart.php:40
        /w/shop/tests/Feature/CheckoutTest.php:33</error>
                </testcase>
                <testcase name="test_shipping" file="/w/shop/tests/Feature/CheckoutTest.php" line="38" class="Tests\\Feature\\CheckoutTest" classname="Tests.Feature.CheckoutTest" assertions="0" time="0.001">
                  <skipped/>
                </testcase>
              </testsuite>
            </testsuite>
          </testsuite>
        </testsuites>
        """
        let r = try XCTUnwrap(TestParse.report(tool: .phpunit, file: Data(xml.utf8), output: ""))
        XCTAssertEqual([r.passed, r.failed, r.skipped], [1, 2, 1])
        XCTAssertEqual(r.failures[0].name, "test_discount_applies")
        XCTAssertEqual(r.failures[0].message, "Failed asserting that 90 matches expected 80.")
        XCTAssertEqual(r.failures[0].file, "/w/shop/tests/Feature/CheckoutTest.php"); XCTAssertEqual(r.failures[0].line, 24)
        XCTAssertEqual(r.failures[1].key, "test_tax")
        XCTAssertEqual(r.failures[1].message, "Error: Call to undefined method App\\Models\\Cart::tax()")
        XCTAssertEqual(r.failures[1].line, 33) // the test's own line, not the app's
        XCTAssertEqual(r.failures[0].location(in: "/w/shop"), "tests/Feature/CheckoutTest.php:24")
        XCTAssertEqual(r.summary, "1 passed, 2 failed, 1 skipped")
    }

    func testPestJUnit() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8"?>
        <testsuites>
          <testsuite name="Tests\\Unit\\CartTest" file="tests/Unit/CartTest.php" tests="2" assertions="2" errors="0" failures="1" skipped="0" time="0.010">
            <testcase name="it adds items" file="tests/Unit/CartTest.php::it adds items" class="Tests\\Unit\\CartTest" classname="Tests.Unit.CartTest" assertions="1" time="0.003"/>
            <testcase name="it applies coupons" file="tests/Unit/CartTest.php::it applies coupons" class="Tests\\Unit\\CartTest" classname="Tests.Unit.CartTest" assertions="1" time="0.004">
              <failure type="PHPUnit\\Framework\\ExpectationFailedException">it applies coupons
        Failed asserting that 90 is identical to 80.
        at tests/Unit/CartTest.php:12</failure>
            </testcase>
          </testsuite>
        </testsuites>
        """
        let r = try XCTUnwrap(TestParse.report(tool: .pest, file: Data(xml.utf8), output: ""))
        XCTAssertEqual([r.passed, r.failed, r.skipped], [1, 1, 0])
        XCTAssertEqual(r.failures[0].file, "tests/Unit/CartTest.php"); XCTAssertEqual(r.failures[0].line, 12)
        XCTAssertEqual(r.failures[0].message, "Failed asserting that 90 is identical to 80.")
        XCTAssertEqual(r.failures[0].key, "it applies coupons")
    }

    func testVitestJUnit() throws {
        let xml = """
        <?xml version="1.0" encoding="UTF-8" ?>
        <testsuites name="vitest tests" tests="3" failures="1" errors="0" time="0.41">
            <testsuite name="src/cart.test.ts" timestamp="2026-12-13T09:00:00.000Z" hostname="mac" tests="3" failures="1" errors="0" skipped="1" time="0.012">
                <testcase classname="src/cart.test.ts" name="cart &gt; adds items" time="0.002">
                </testcase>
                <testcase classname="src/cart.test.ts" name="cart &gt; applies coupon" time="0.004">
                    <failure message="expected 90 to be 80 // Object.is equality" type="AssertionError">
        AssertionError: expected 90 to be 80 // Object.is equality
         ❯ src/cart.test.ts:14:25
                    </failure>
                </testcase>
                <testcase classname="src/cart.test.ts" name="cart &gt; later" time="0">
                    <skipped/>
                </testcase>
            </testsuite>
        </testsuites>
        """
        let r = try XCTUnwrap(TestParse.report(tool: .vitest, file: Data(xml.utf8), output: ""))
        XCTAssertEqual([r.passed, r.failed, r.skipped], [1, 1, 1])
        let f = r.failures[0]
        XCTAssertEqual(f.name, "cart > applies coupon"); XCTAssertEqual(f.key, "applies coupon")
        XCTAssertEqual(f.message, "expected 90 to be 80 // Object.is equality")
        XCTAssertEqual(f.file, "src/cart.test.ts"); XCTAssertEqual(f.line, 14)
    }

    func testPytestJUnit() throws {
        let xml = """
        <?xml version="1.0" encoding="utf-8"?><testsuites><testsuite name="pytest" errors="0" failures="1" skipped="1" tests="3" time="0.050" timestamp="2026-12-13T09:00:00" hostname="mac"><testcase classname="tests.test_prices.TestDiscount" file="tests/test_prices.py" line="8" name="test_half_off" time="0.001"><failure message="assert 45 == 50&#10; +  where 45 = discount(100, 0.5)">self = &lt;tests.test_prices.TestDiscount object at 0x104c1&gt;

            def test_half_off(self):
        &gt;       assert discount(100, 0.5) == 50
        E       assert 45 == 50

        tests/test_prices.py:10: AssertionError</failure></testcase><testcase classname="tests.test_prices" file="tests/test_prices.py" line="2" name="test_total" time="0.001" /><testcase classname="tests.test_prices" file="tests/test_prices.py" line="14" name="test_later" time="0.000"><skipped type="pytest.skip" message="later">tests/test_prices.py:15: later</skipped></testcase></testsuite></testsuites>
        """
        let r = try XCTUnwrap(TestParse.report(tool: .pytest, file: Data(xml.utf8), output: ""))
        XCTAssertEqual([r.passed, r.failed, r.skipped], [1, 1, 1])
        let f = r.failures[0]
        XCTAssertEqual(f.key, "tests/test_prices.py::TestDiscount::test_half_off")
        XCTAssertTrue(f.message.hasPrefix("assert 45 == 50"))
        XCTAssertEqual(f.file, "tests/test_prices.py"); XCTAssertEqual(f.line, 10)
    }

    func testJestJSON() throws {
        let json = #"""
        {"numFailedTests":2,"numPassedTests":1,"numPendingTests":1,"numTodoTests":0,"success":false,"startTime":1765616400000,
         "testResults":[
          {"name":"/w/shop/src/sum.test.js","status":"failed","message":"","startTime":1765616400100,"endTime":1765616400300,
           "assertionResults":[
            {"ancestorTitles":["sum"],"title":"adds","fullName":"sum adds","status":"passed","failureMessages":[],"location":{"line":3,"column":3}},
            {"ancestorTitles":["sum"],"title":"handles negatives","fullName":"sum handles negatives","status":"failed","location":{"line":6,"column":3},
             "failureMessages":["Error: expect(received).toBe(expected) // Object.is equality\n\nExpected: -1\nReceived: 1\n    at Object.<anonymous> (/w/shop/src/sum.test.js:7:18)\n    at Promise.then.completed (/w/shop/node_modules/jest-circus/build/utils.js:298:28)"]},
            {"ancestorTitles":["sum"],"title":"big numbers","fullName":"sum big numbers","status":"pending","failureMessages":[]}
           ]},
          {"name":"/w/shop/src/broken.test.js","status":"failed","message":"  ● Test suite failed to run\n\n    SyntaxError: /w/shop/src/broken.test.js: Unexpected token (4:10)\n","assertionResults":[]}
         ]}
        """#
        let r = try XCTUnwrap(TestParse.report(tool: .jest, file: Data(json.utf8), output: ""))
        XCTAssertEqual([r.passed, r.failed, r.skipped], [1, 2, 1])
        let f = r.failures[0]
        XCTAssertEqual(f.name, "sum handles negatives"); XCTAssertEqual(f.key, "handles negatives")
        XCTAssertEqual(f.file, "/w/shop/src/sum.test.js"); XCTAssertEqual(f.line, 7)
        XCTAssertTrue(f.message.hasPrefix("Error: expect(received).toBe(expected)"))
        XCTAssertEqual(r.failures[1].name, "broken.test.js")
        XCTAssertTrue(r.failures[1].message.contains("Test suite failed to run"))
    }

    func testGoJSON() throws {
        let p = #""Package":"example.com/shop/internal/cart""#
        let out = """
        {"Action":"start",\(p)}
        {"Action":"run",\(p),"Test":"TestTotal"}
        {"Action":"output",\(p),"Test":"TestTotal","Output":"=== RUN   TestTotal\\n"}
        {"Action":"output",\(p),"Test":"TestTotal","Output":"--- PASS: TestTotal (0.00s)\\n"}
        {"Action":"pass",\(p),"Test":"TestTotal","Elapsed":0}
        {"Action":"run",\(p),"Test":"TestDiscount"}
        {"Action":"run",\(p),"Test":"TestDiscount/half"}
        {"Action":"output",\(p),"Test":"TestDiscount/half","Output":"=== RUN   TestDiscount/half\\n"}
        {"Action":"output",\(p),"Test":"TestDiscount/half","Output":"    cart_test.go:21: got 45, want 50\\n"}
        {"Action":"output",\(p),"Test":"TestDiscount/half","Output":"--- FAIL: TestDiscount/half (0.00s)\\n"}
        {"Action":"fail",\(p),"Test":"TestDiscount/half","Elapsed":0}
        {"Action":"run",\(p),"Test":"TestDiscount/zero"}
        {"Action":"pass",\(p),"Test":"TestDiscount/zero","Elapsed":0}
        {"Action":"fail",\(p),"Test":"TestDiscount","Elapsed":0}
        {"Action":"run",\(p),"Test":"TestLater"}
        {"Action":"skip",\(p),"Test":"TestLater","Elapsed":0}
        {"Action":"output",\(p),"Output":"FAIL\\n"}
        {"Action":"fail",\(p),"Elapsed":0.01}
        {"ImportPath":"example.com/shop/api [example.com/shop/api.test]","Action":"build-output","Output":"# example.com/shop/api [example.com/shop/api.test]\\n"}
        {"ImportPath":"example.com/shop/api [example.com/shop/api.test]","Action":"build-output","Output":"api/handler.go:9:2: undefined: render\\n"}
        {"ImportPath":"example.com/shop/api [example.com/shop/api.test]","Action":"build-fail"}
        {"Action":"start","Package":"example.com/shop/api"}
        {"Action":"output","Package":"example.com/shop/api","Output":"FAIL\\texample.com/shop/api [build failed]\\n"}
        {"Action":"fail","Package":"example.com/shop/api","Elapsed":0,"FailedBuild":"example.com/shop/api [example.com/shop/api.test]"}
        """
        let r = try XCTUnwrap(TestParse.goJSON(out, module: "example.com/shop"))
        XCTAssertEqual([r.passed, r.failed, r.skipped], [2, 2, 1])
        let f = r.failures[0]
        XCTAssertEqual(f.name, "TestDiscount/half"); XCTAssertEqual(f.key, "TestDiscount")
        XCTAssertEqual(f.file, "internal/cart/cart_test.go"); XCTAssertEqual(f.line, 21)
        XCTAssertEqual(f.message, "got 45, want 50")
        let build = r.failures[1]
        XCTAssertEqual(build.name, "example.com/shop/api"); XCTAssertEqual(build.file, "api/handler.go"); XCTAssertEqual(build.line, 9)
        XCTAssertEqual(build.message, "api/handler.go:9:2: undefined: render")
        XCTAssertEqual(TestParse.display(#"{"Action":"output","Package":"x","Output":"ok  \tx\t0.01s\n"}"#, tool: .go), "ok  \tx\t0.01s")
        XCTAssertNil(TestParse.display(#"{"Action":"pass","Package":"x"}"#, tool: .go))
    }

    func testCargoText() throws {
        let out = """
           Compiling shop v0.1.0 (/w/shop)
            Finished `test` profile [unoptimized + debuginfo] target(s) in 0.52s
             Running unittests src/lib.rs (target/debug/deps/shop-1a2b3c)

        running 4 tests
        test cart::tests::adds ... ok
        test cart::tests::discount ... FAILED
        test cart::tests::legacy ... FAILED
        test cart::tests::slow ... ignored, takes a minute

        failures:

        ---- cart::tests::discount stdout ----

        thread 'cart::tests::discount' panicked at src/cart.rs:42:9:
        assertion `left == right` failed
          left: 45
         right: 50
        note: run with `RUST_BACKTRACE=1` environment variable to display a backtrace

        ---- cart::tests::legacy stdout ----
        thread 'cart::tests::legacy' panicked at 'no prices', src/cart.rs:60:5

        failures:
            cart::tests::discount
            cart::tests::legacy

        test result: FAILED. 1 passed; 2 failed; 1 ignored; 0 measured; 0 filtered out; finished in 0.00s

           Doc-tests shop

        running 1 test
        test src/lib.rs - total (line 5) ... ok

        test result: ok. 1 passed; 0 failed; 0 ignored; 0 measured; 0 filtered out; finished in 0.12s
        """
        let r = try XCTUnwrap(TestParse.cargo(out))
        XCTAssertEqual([r.passed, r.failed, r.skipped], [2, 2, 1])
        XCTAssertEqual(r.failures[0].file, "src/cart.rs"); XCTAssertEqual(r.failures[0].line, 42)
        XCTAssertTrue(r.failures[0].message.hasPrefix("assertion `left == right` failed"))
        XCTAssertEqual(r.failures[1].message, "no prices"); XCTAssertEqual(r.failures[1].line, 60)
        XCTAssertEqual(r.failures[1].key, "cart::tests::legacy")
    }

    func testSwiftText() throws {
        let out = """
        Building for debugging...
        Test Suite 'All tests' started at 2026-12-13 09:00:00.000.
        Test Case '-[ShopTests.CartTests testAdds]' started.
        Test Case '-[ShopTests.CartTests testAdds]' passed (0.001 seconds).
        Test Case '-[ShopTests.CartTests testDiscount]' started.
        /w/shop/Tests/ShopTests/CartTests.swift:18: error: -[ShopTests.CartTests testDiscount] : XCTAssertEqual failed: ("45") is not equal to ("50")
        Test Case '-[ShopTests.CartTests testDiscount]' failed (0.002 seconds).
        Test Case '-[ShopTests.CartTests testLater]' skipped (0.000 seconds).
        Executed 3 tests, with 1 test skipped and 1 failure (0 unexpected) in 0.003 (0.004) seconds
        ◇ Test run started.
        ◇ Test totals() started.
        ✔ Test totals() passed after 0.001 seconds.
        ✘ Test "Rounds prices" recorded an issue at PriceTests.swift:12:5: Expectation failed: (round(1.005) → 1.0) == 1.01
        ✘ Test "Rounds prices" failed after 0.002 seconds with 1 issue.
        ✘ Test run with 2 tests failed after 0.003 seconds with 1 issue.
        """
        let r = try XCTUnwrap(TestParse.swift(out))
        XCTAssertEqual([r.passed, r.failed, r.skipped], [2, 2, 1])
        XCTAssertEqual(r.failures[0].name, "testDiscount"); XCTAssertEqual(r.failures[0].key, "ShopTests.CartTests/testDiscount")
        XCTAssertEqual(r.failures[0].file, "/w/shop/Tests/ShopTests/CartTests.swift"); XCTAssertEqual(r.failures[0].line, 18)
        XCTAssertEqual(r.failures[1].name, "Rounds prices"); XCTAssertEqual(r.failures[1].file, "PriceTests.swift"); XCTAssertEqual(r.failures[1].line, 12)
        XCTAssertTrue(r.failures[1].message.hasPrefix("Expectation failed"))
    }

    func testRSpecJSON() throws {
        let json = #"""
        {"version":"3.13.0","examples":[
          {"id":"./spec/models/cart_spec.rb[1:1]","description":"adds items","full_description":"Cart adds items","status":"passed","file_path":"./spec/models/cart_spec.rb","line_number":4,"run_time":0.001},
          {"id":"./spec/models/cart_spec.rb[1:2]","description":"applies coupons","full_description":"Cart applies coupons","status":"failed","file_path":"./spec/models/cart_spec.rb","line_number":9,"run_time":0.002,
           "exception":{"class":"RSpec::Expectations::ExpectationNotMetError","message":"\nexpected: 80\n     got: 90\n\n(compared using ==)\n","backtrace":["/gems/rspec-support-3.13.1/lib/rspec/support.rb:110:in `block in <module:Support>'","./spec/models/cart_spec.rb:11:in `block (2 levels) in <top (required)>'"]}},
          {"id":"./spec/models/cart_spec.rb[1:3]","description":"later","full_description":"Cart later","status":"pending","file_path":"./spec/models/cart_spec.rb","line_number":14}
        ],"summary":{"duration":0.01,"example_count":3,"failure_count":1,"pending_count":1}}
        """#
        let r = try XCTUnwrap(TestParse.report(tool: .rspec, file: Data(json.utf8), output: ""))
        XCTAssertEqual([r.passed, r.failed, r.skipped], [1, 1, 1])
        let f = r.failures[0]
        XCTAssertEqual(f.name, "Cart applies coupons"); XCTAssertEqual(f.key, "spec/models/cart_spec.rb[1:2]")
        XCTAssertEqual(f.file, "spec/models/cart_spec.rb"); XCTAssertEqual(f.line, 11)
        XCTAssertTrue(f.message.hasPrefix("expected: 80"))
    }

    func testMinitestText() throws {
        let out = """
        Running 4 tests in a single process (parallelization threshold is 50)
        Run options: --seed 4242

        # Running:

        .F

        Failure:
        CartTest#test_applies_coupon [test/models/cart_test.rb:9]:
        Expected: 80
          Actual: 90


        bin/rails test test/models/cart_test.rb:6

        E

        Error:
        CartTest#test_tax:
        NoMethodError: undefined method `tax' for an instance of Cart
            app/models/cart.rb:12:in `total'
            test/models/cart_test.rb:15:in `block in <class:CartTest>'


        bin/rails test test/models/cart_test.rb:14

        S

        Finished in 0.051s, 78.4 runs/s, 39.2 assertions/s.
        4 runs, 2 assertions, 1 failures, 1 errors, 1 skips
        """
        let r = try XCTUnwrap(TestParse.minitest(out))
        XCTAssertEqual([r.passed, r.failed, r.skipped], [1, 2, 1])
        XCTAssertEqual(r.failures[0].name, "test_applies_coupon"); XCTAssertEqual(r.failures[0].suite, "CartTest")
        XCTAssertEqual(r.failures[0].file, "test/models/cart_test.rb"); XCTAssertEqual(r.failures[0].line, 9)
        XCTAssertEqual(r.failures[0].message, "Expected: 80\nActual: 90"); XCTAssertEqual(r.failures[0].key, "test/models/cart_test.rb:6")
        XCTAssertEqual(r.failures[1].file, "test/models/cart_test.rb"); XCTAssertEqual(r.failures[1].line, 15)
        XCTAssertEqual(r.failures[1].message, "NoMethodError: undefined method `tax' for an instance of Cart")
        XCTAssertEqual(r.failures[1].key, "test/models/cart_test.rb:14")
    }

    func testTextSummaries() {
        func c(_ s: String) -> [Int]? { TestParse.counts(s).map { [$0.passed, $0.failed, $0.skipped] } }
        XCTAssertEqual(c("  Tests:    1 failed, 2 skipped, 12 passed (31 assertions)\n  Duration: 0.42s"), [12, 1, 2])           // Pest / artisan test
        XCTAssertEqual(c("Test Suites: 1 failed, 2 passed, 3 total\nTests:       1 failed, 1 skipped, 9 passed, 11 total"), [9, 1, 1]) // Jest
        XCTAssertEqual(c(" Test Files  1 failed | 2 passed (3)\n      Tests  1 failed | 7 passed | 1 todo (9)"), [7, 1, 1])         // Vitest
        XCTAssertEqual(c("=========== 2 failed, 10 passed, 1 skipped, 1 error in 0.53s ==========="), [10, 3, 1])                // pytest
        XCTAssertEqual(c("OK (14 tests, 30 assertions)"), [14, 0, 0])                                                         // PHPUnit
        XCTAssertEqual(c("FAILURES!\nTests: 14, Assertions: 30, Failures: 2, Errors: 1, Skipped: 1."), [10, 3, 1])
        XCTAssertEqual(c("Ran 6 tests in 0.010s\n\nFAILED (failures=1, errors=1, skipped=1)"), [3, 2, 1])                    // unittest
        XCTAssertNil(c("Compiled successfully"))
    }

    func testResolvesFileNames() {
        write("Tests/ShopTests/PriceTests.swift"); write("src/cart.test.ts"); write(".build/x/PriceTests.swift")
        let r = TestReport(failed: 3, failures: [
            TestFailure(name: "a", message: "", file: "PriceTests.swift", line: 1, key: ""),
            TestFailure(name: "b", message: "", file: "./src/cart.test.ts", line: 2, key: ""),
            TestFailure(name: "c", message: "", file: "/elsewhere/x.php", line: 3, key: ""),
        ]).resolved(in: dir)
        XCTAssertEqual(r.failures.map(\.file), [dir + "/Tests/ShopTests/PriceTests.swift", dir + "/src/cart.test.ts", "/elsewhere/x.php"])
    }

    /// PHPUnit reads a delimited pattern as it is: "/" escaped once, "#2" and "@x" not taken for data-set picks.
    func testPHPUnitFilterKeepsSlashesHashesAndAts() {
        let only = [TestFailure(name: "a", message: "", key: "it handles a/b paths"), TestFailure(name: "b", message: "", key: "test_issue#12"),
                    TestFailure(name: "c", message: "", key: "test_mail@home"), TestFailure(name: "d", message: "", key: "it's (fine)")]
        XCTAssertEqual(TestPlan(command: "vendor/bin/pest").invocation(report: "/tmp/r.xml", only: only),
                       ##"vendor/bin/pest --log-junit /tmp/r.xml --filter '/(?:it handles a\/b paths|it\'\''s \(fine\)|test_issue\#12|test_mail\@home)/'"##)
        let pattern = TestPlan.phpFilter(only.map(\.key))
        // The pattern without its slashes, read as a regular expression, matches each name and nothing near it.
        let re = try! NSRegularExpression(pattern: "^" + String(pattern.dropFirst().dropLast()) + "$")
        for n in ["it handles a/b paths", "test_issue#12", "test_mail@home", "it's (fine)"] {
            XCTAssertNotNil(re.firstMatch(in: n, range: NSRange(n.startIndex..., in: n)), n)
        }
        XCTAssertNil(re.firstMatch(in: "test_issue#1", range: NSRange(location: 0, length: 12)))
    }

    func rerun(_ r: TestReport?, status: Int32 = 1) -> TestResult {
        TestResult(root: "/w/shop", folder: "", command: "x", started: Date(), seconds: 1, status: status, report: r, onlyFailed: true)
    }
    func fail(_ n: String, key: String? = nil) -> TestFailure { TestFailure(name: n, suite: "CartTest", message: "boom", key: key ?? n) }

    func testRerunOfFailuresMergesTestByTest() {
        let full = TestReport(passed: 10, failed: 3, skipped: 1, failures: [fail("a"), fail("b"), fail("c")])
        // a passes now, b fails again, c wasn't reported; the 40 tests the filter left out show as skipped.
        var now = TestReport(failures: [fail("b")])
        now.pass(suite: "CartTest", name: "a"); now.failed = 1; now.skipped = 40
        let m = rerun(now).merged(after: full)
        XCTAssertEqual([m.report!.passed, m.report!.failed, m.report!.skipped], [11, 2, 1])
        XCTAssertEqual(m.report!.failures.map(\.name), ["b", "c"])
        XCTAssertNil(m.report!.passedTests)
        XCTAssertNil(m.note)
        // A full run replaces what came before.
        var whole = rerun(now); whole.onlyFailed = false
        XCTAssertEqual(whole.merged(after: full).report, now)
    }

    func testRerunThatMatchesNothingKeepsTheEarlierFailures() {
        let full = TestReport(passed: 10, failed: 2, failures: [fail("a"), fail("b")])
        // The filter matched no test: nothing ran, nothing failed.
        let m = rerun(TestReport(skipped: 12, passedTests: []), status: 0).merged(after: full)
        XCTAssertEqual(m.report, full)
        XCTAssertFalse(m.ok)
        XCTAssertNotNil(m.note)
        XCTAssertNotNil(rerun(nil).merged(after: full).note)
    }

    func testRerunWithOnlyCountsUsesThePassCount() {
        let full = TestReport(passed: 5, failed: 2, failures: [fail("a", key: "test/a_test.rb:3"), fail("b", key: "test/a_test.rb:9")])
        let both = rerun(TestReport(passed: 2), status: 0).merged(after: full)
        XCTAssertEqual([both.report!.passed, both.report!.failed], [7, 0])
        XCTAssertTrue(both.ok)
        // Fewer passes than failures picked: which one passed is unknown, so both still count as failed.
        let one = rerun(TestReport(passed: 1, failed: 0), status: 0).merged(after: full)
        XCTAssertEqual(one.report, full)
    }

    func testFailuresWithoutKeysRunEverything() {
        let plan = TestPlan(command: "npx jest", tool: .jest)
        let fileFailed = TestFailure(name: "cart.test.ts", suite: "/w/shop/cart.test.ts", message: "SyntaxError", key: "")
        XCTAssertFalse(plan.filters([fileFailed]))
        XCTAssertFalse(plan.filters([fileFailed, fail("adds")]), "the file that didn't load would never run again")
        XCTAssertTrue(plan.filters([fail("adds"), fail("removes")]))
        XCTAssertFalse(TestPlan(command: "npm test", tool: .npm).filters([fail("adds")]))
        let job = TestJob(plan: TestPlan(command: "echo 'Tests: 3 passed'"), root: dir, only: [fileFailed])
        XCTAssertFalse(job.run().onlyFailed, "the whole suite ran: a full run")
    }

    func testPassingTestsAreNamedLikeTheirFailures() throws {
        let xml = #"<testsuites><testsuite name="s"><testcase name="test_a" class="CartTest"/><testcase name="test_b" class="CartTest"><failure>x</failure></testcase></testsuite></testsuites>"#
        let r = try XCTUnwrap(TestParse.junit(Data(xml.utf8)))
        XCTAssertEqual(r.passedTests, [TestReport.identity(suite: "CartTest", name: "test_a")])
        XCTAssertEqual(r.failures.first?.identity, TestReport.identity(suite: "CartTest", name: "test_b"))
        let s = try XCTUnwrap(TestParse.swift("Test Case '-[ShopTests.PriceTests testRounds]' passed (0.001 seconds).\n✔ Test \"Adds two numbers\" passed after 0.001 seconds.\n"))
        XCTAssertEqual(s.passedTests, ["ShopTests.PriceTests|testRounds", "|Adds two numbers"])
    }

    func testOnlyJestAndVitestAreToldTheyRunInCI() {
        // "Tests: 1 passed" when CI is true, "Tests: 0 passed" when it isn't set.
        let probe = "echo \"Tests: ${CI:-0} passed\" | sed 's/true/1/'"
        // CI runners set CI themselves; take it away so only what Devtop adds is seen.
        let had = ProcessInfo.processInfo.environment["CI"]
        unsetenv("CI"); defer { if let had { setenv("CI", had, 1) } }
        XCTAssertEqual(TestJob(plan: TestPlan(command: probe, tool: .jest, structured: false), root: dir).run().report?.passed, 1)
        XCTAssertEqual(TestJob(plan: TestPlan(command: probe, tool: .vitest, structured: false), root: dir).run().report?.passed, 1)
        XCTAssertEqual(TestJob(plan: TestPlan(command: probe, tool: .other), root: dir).run().report?.passed ?? 0, 0)
    }

    func testConcurrentSavesKeepEveryResult() {
        let old = TestFile.resultsPath
        TestFile.resultsPath = dir + "/results.json"
        defer { TestFile.resultsPath = old }
        DispatchQueue.concurrentPerform(iterations: 24) { i in
            TestFile.save(TestResult(root: "/w/mono", folder: "app\(i)", command: "x", started: Date(), seconds: 1, status: 0, report: TestReport(passed: i)))
        }
        XCTAssertEqual(TestFile.results().count, 24)
    }

    // MARK: Running

    func testRunsReportsAndCancels() throws {
        // A runner Devtop doesn't know, read from its summary line.
        let plan = TestPlan(command: "echo 'Tests:    1 failed, 2 passed'; exit 1")
        let lines = LockedLines()
        let r = TestJob(plan: plan, root: dir).run { lines.add($0) }
        XCTAssertEqual(r.status, 1); XCTAssertFalse(r.ok); XCTAssertFalse(r.cancelled)
        XCTAssertEqual(r.report?.failed, 1); XCTAssertEqual(r.report?.passed, 2)
        XCTAssertTrue(lines.all.contains("Tests:    1 failed, 2 passed"))

        let job = TestJob(plan: TestPlan(command: "sleep 30"), root: dir)
        DispatchQueue.global().asyncAfter(deadline: .now() + 1.5) { job.cancel() }
        let t = Date()
        let c = job.run()
        XCTAssertTrue(c.cancelled); XCTAssertNil(c.status); XCTAssertLessThan(Date().timeIntervalSince(t), 10)
    }
}

final class LockedLines: @unchecked Sendable {
    private let lock = NSLock(); private var lines: [String] = []
    func add(_ s: String) { lock.lock(); lines.append(s); lock.unlock() }
    var all: [String] { lock.lock(); defer { lock.unlock() }; return lines }
}

final class TestRunnerQuirksTests: XCTestCase {
    func testPestMessagesLoseTheNameInFrontOfThem() throws {
        let xml = """
        <testsuites><testsuite name="Tests\\PriceTest" file="tests/PriceTest.php">
        <testcase name="it prices two loaves" file="tests/PriceTest.php::it prices two loaves" class="Tests\\PriceTest" classname="Tests.PriceTest">
        <failure type="PHPUnit\\Framework\\ExpectationFailedException">it prices two loavesFailed asserting that 6 is identical to 5.
        at tests/PriceTest.php:3</failure></testcase></testsuite></testsuites>
        """
        let r = try XCTUnwrap(TestParse.junit(Data(xml.utf8)))
        XCTAssertEqual(r.failures.first?.message, "Failed asserting that 6 is identical to 5.")
        XCTAssertEqual(r.failures.first?.location(in: "/w/bakery"), "tests/PriceTest.php:3")
    }

    func testJestSuitesAreShownRelativeToTheProject() {
        let f = TestFailure(name: "price two loaves", suite: "/w/bakery/src/price.test.js", message: "", key: "two loaves")
        XCTAssertEqual(f.shownSuite(in: "/w/bakery"), "src/price.test.js")
        XCTAssertEqual(f.shownSuite(in: "/w/other"), "/w/bakery/src/price.test.js")
    }

    func testPytestInTheProjectsVirtualenvIsFoundWithoutAConfigFile() throws {
        let dir = NSTemporaryDirectory() + "pytest-\(UUID().uuidString)"
        defer { try? FileManager.default.removeItem(atPath: dir) }
        try FileManager.default.createDirectory(atPath: dir + "/.venv/bin", withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: dir + "/.venv/bin/pytest", contents: Data())
        FileManager.default.createFile(atPath: dir + "/test_price.py", contents: Data("def test_one(): pass\n".utf8))
        XCTAssertEqual(TestDetect.plans(dir).first?.command, ".venv/bin/pytest")
        XCTAssertEqual(TestDetect.plans(dir).first?.tool, .pytest)
    }

    // MARK: Following a run

    private func follow(_ tool: TestTool, _ text: String) -> TestLive {
        var l = TestLive(tool: tool)
        for line in text.components(separatedBy: "\n") { l.read(line) }
        return l
    }
    private func counts(_ l: TestLive) -> [Int] { [l.passed, l.failed, l.skipped] }

    func testFollowsLaravelAndPest() {
        let l = follow(.artisan, """
        $ php artisan test

           PASS  Tests\\Unit\\LoafTest
          ✓ rises for 2 hours                                                    0.07s
          ✓ is weighed ........................................................... 1.20s

           FAIL  Tests\\Feature\\OrderTest
          ⨯ an order is priced in 3 s                                            0.01s
          - paid by card → needs a key
          ! warns about old flour                                                0.02s
          ✓ empty
          ────────────────────────────────────────────────────────────────────
           FAILED  Tests\\Feature\\OrderTest > an order is priced
          ✓ quoted in the failure

          Tests:    1 failed, 1 skipped, 4 passed (9 assertions)
        """)
        XCTAssertEqual(counts(l), [4, 1, 1])
        XCTAssertEqual(l.suites.map(\.name), ["Tests\\Unit\\LoafTest", "Tests\\Feature\\OrderTest"])
        XCTAssertEqual(l.suites[0].tests.map(\.name), ["rises for 2 hours", "is weighed"])
        XCTAssertEqual(l.suites[0].seconds ?? 0, 1.27, accuracy: 0.001)
        XCTAssertEqual(l.failures.map(\.name), ["an order is priced in 3 s"])
    }

    func testFollowsTheOtherRunners() {
        let dots = follow(.phpunit, "PHPUnit 11.0\n\n..F.S..........  15 / 40 ( 37%)\n.......")
        XCTAssertEqual(counts(dots), [20, 1, 1]); XCTAssertEqual(dots.total, 40)
        let v = follow(.vitest, " ✓ src/oven.test.ts (3 tests) 12ms\n ❯ |web| src/till.test.ts (4 tests | 1 failed | 1 skipped) 1.5s\n   × adds tax 4ms\n\n⎯⎯ Failed Tests 1 ⎯⎯\n ✓ again.test.ts (9 tests) 1ms")
        XCTAssertEqual(counts(v), [5, 1, 1]); XCTAssertEqual(v.suites[1].name, "src/till.test.ts"); XCTAssertEqual(v.suites[1].seconds, 1.5); XCTAssertEqual(v.failures.map(\.name), ["adds tax"])
        let j = follow(.jest, "PASS src/oven.test.js (1.2 s)\n  oven\n    ✓ heats up (5 ms)\n    ○ skipped cools down\nFAIL src/till.test.js\n  ✕ adds tax (2 ms)\n  ● till › adds tax\n    - Expected\n    ✓ not a test\nTest Suites: 1 failed")
        XCTAssertEqual(counts(j), [1, 1, 1]); XCTAssertEqual(j.suites[0].tests.map(\.name), ["heats up", "cools down"])
        let p = follow(.pytest, "collected 9 items\n\ntests/test_oven.py ..F.s  [ 55%]\ntests/test_till.py ....  [100%]\n\n=== FAILURES ===\n....")
        XCTAssertEqual(counts(p), [7, 1, 1]); XCTAssertEqual(p.total, 9)
        XCTAssertEqual(counts(follow(.pytest, "tests/test_oven.py::test_heat[a b] PASSED [ 50%]\ntests/test_oven.py::test_cool FAILED [100%]")), [1, 1, 0])
        let g = follow(.go, "=== RUN   TestHeat\n--- PASS: TestHeat (0.02s)\n--- FAIL: TestCool (0.00s)\nFAIL\nFAIL\texample.com/oven\t0.31s\n--- SKIP: TestTill (0.00s)\nok  \texample.com/till\t(cached)")
        XCTAssertEqual(counts(g), [1, 1, 1]); XCTAssertEqual(g.suites.map(\.name), ["example.com/oven", "example.com/till"]); XCTAssertEqual(g.suites[0].seconds, 0.31)
        let c = follow(.cargo, "running 3 tests\ntest oven::tests::heats ... ok\ntest oven::tests::cools ... FAILED\ntest smoke ... ignored")
        XCTAssertEqual(counts(c), [1, 1, 1]); XCTAssertEqual(c.total, 3); XCTAssertEqual(c.suites.map(\.name), ["oven::tests", "tests"])
        let s = follow(.swift, "Test Case '-[OvenTests.HeatTests testHeats]' passed (0.003 seconds).\nTest Case 'HeatTests.testCools' failed (0.1 seconds)\n✔ Test \"Till adds up\" passed after 0.001 seconds.\n✔ Test run with 1 test passed after 0.001 seconds.")
        XCTAssertEqual(counts(s), [2, 1, 0])
        // Other output is left alone.
        XCTAssertEqual(follow(.other, "Building…\nDone in 3s").done, 0)
        XCTAssertEqual(follow(.artisan, "Deprecated: thing\n  - not a test").done, 0)
    }

    /// A re-run of the failures is written over the full run, file by file.
    func testARerunUpdatesTheFiles() {
        var full = TestReport(passed: 1, failed: 1, failures: [TestFailure(name: "b", suite: "S", message: "", key: "b")])
        full.suites = [TestSuiteRun(name: "S", tests: [.init(name: "a", state: .passed, seconds: 1), .init(name: "b", state: .failed)])]
        var now = TestReport(passed: 1, passedTests: ["S|b"]); now.suites = [TestSuiteRun(name: "S", tests: [.init(name: "b", state: .passed, seconds: 2)])]
        let m = TestResult(root: "/r", folder: "", command: "t", started: Date(), seconds: 1, status: 0, report: now, onlyFailed: true).merged(after: full)
        XCTAssertEqual(m.report?.suites?.first?.passed, 2); XCTAssertEqual(m.report?.suites?.first?.failed, 0); XCTAssertEqual(m.report?.suites?.first?.seconds, 3)
    }
}
