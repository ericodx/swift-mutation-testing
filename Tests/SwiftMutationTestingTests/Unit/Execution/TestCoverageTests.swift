import Foundation
import Testing

@testable import SwiftMutationTesting

@Suite("TestCoverage")
struct TestCoverageTests {
    private let xctest = "Test Case '-[PkgTests.AddTests testAdd]' started."
    private let xctestPassed = "Test Case '-[PkgTests.AddTests testAdd]' passed (0.001 seconds)."
    private let record = SupportDeclarations.reachedMarker + " abcd1234:9"

    private func event(_ kind: String, _ id: String) -> String {
        "{\"kind\":\"event\",\"payload\":{\"instant\":{\"absolute\":1,\"since1970\":2},\"kind\":\"\(kind)\","
            + "\"messages\":[],\"testID\":\"\(id)\"},\"version\":0}"
    }

    @Test("Given records between an XCTest start and end, when parsed, then the site is reached by that test")
    func recordsInsideAnXCTestWindowBelongToIt() {
        let output = [xctest, record, record, xctestPassed, "Test Suite 'All tests' passed"].joined(separator: "\n")

        let coverage = CoverageOutputParser().parse(output)

        #expect(coverage.sites == ["abcd1234:9": [TestReference(library: .xctest, id: "PkgTests.AddTests/testAdd")]])
        #expect(coverage.outside.isEmpty)
    }

    @Test("Given records inside a Swift Testing test event window, when parsed, then the test id loses its location")
    func recordsInsideASwiftTestingWindowBelongToTheTest() {
        let id = "PkgTests.AddSuite/plus()/AddTests.swift:5:6"
        let output = [
            event("testStarted", "PkgTests.AddSuite"), event("testStarted", id), record, event("testEnded", id),
            event("testEnded", "PkgTests.AddSuite"),
        ].joined(separator: "\n")

        let coverage = CoverageOutputParser().parse(output)

        let test = TestReference(library: .swiftTesting, id: "PkgTests.AddSuite/plus()")
        #expect(coverage.sites == ["abcd1234:9": [test]])
    }

    @Test("Given records inside a top-level Swift Testing test, when parsed, then its id loses its location too")
    func recordsInsideATopLevelSwiftTestingTestBelongToIt() {
        let id = "PkgTests.plus()/AddTests.swift:13:2"
        let output = [event("testStarted", id), record, event("testEnded", id)].joined(separator: "\n")

        let coverage = CoverageOutputParser().parse(output)

        #expect(coverage.sites == ["abcd1234:9": [TestReference(library: .swiftTesting, id: "PkgTests.plus()")]])
    }

    @Test("Given a top-level test reached a site, when its filter is built, then it selects that test's full id")
    func filterOfATopLevelTestSelectsIt() throws {
        let id = "PkgTests.plus()/AddTests.swift:13:2"
        let output = [event("testStarted", id), record, event("testEnded", id)].joined(separator: "\n")
        let test = try #require(CoverageOutputParser().parse(output).sites["abcd1234:9"]?.first)

        let filter = try Regex(TestBundleInvocation.swiftTestingFilter(for: test.id))

        #expect(id.contains(filter))
        #expect(!"PkgTests.plusMore()/AddTests.swift:20:2".contains(filter))
    }

    @Test(
        "Given a finished XCTest bundle, when a Swift Testing-only target follows, then its test has no target yet",
        arguments: ["passed", "failed"]
    )
    func aFinishedBundleDoesNotNameTheNextTarget(_ result: String) {
        let parser = CoverageOutputParser(xcodeTargets: ["UnitTests": "UnitTests", "FeatureTests": "FeatureTests"])
        let output = [
            "Test Suite 'UnitTests.xctest' started", "Test Suite 'UnitTests.xctest' \(result)",
            "◇ Suite BarSuite started.", "◇ Test bar() started.", record, "✔ Test bar() passed after 0.001 seconds.",
        ].joined(separator: "\n")

        let coverage = parser.parse(output)

        #expect(coverage.sites["abcd1234:9"]?.map(\.id) == ["/BarSuite/bar()"])
    }

    @Test("Given a parameterized test, when a case starts and ends, then both records belong to the test")
    func caseLinesPreserveTheEnclosingTest() {
        let other = SupportDeclarations.reachedMarker + " abcd1234:40"
        let output = [
            "◇ Suite S started.", "◇ Test foo(x:) started.",
            "◇ Test case passing 1 argument x → 1 to foo(x:) started.", record,
            "✔ Test case passing 1 argument x → 1 to foo(x:) passed after 0.001 seconds.", other,
            "✔ Test foo(x:) passed after 0.002 seconds.",
        ].joined(separator: "\n")

        let coverage = CoverageOutputParser(xcodeTargets: [:]).parse(output)

        let test = TestReference(library: .swiftTesting, id: "/S/foo(x:)")
        #expect(coverage.sites == ["abcd1234:9": [test], "abcd1234:40": [test]])
        #expect(coverage.outside.isEmpty)
    }

    @Test("Given a record before any test and one after the last, when parsed, then the site is outside")
    func recordsOutsideEveryWindowAreOutside() {
        let other = SupportDeclarations.reachedMarker + " abcd1234:40"
        let output = [record, xctest, xctestPassed, other].joined(separator: "\n")

        let coverage = CoverageOutputParser().parse(output)

        #expect(coverage.outside == ["abcd1234:9", "abcd1234:40"])
        #expect(coverage.sites["abcd1234:9"] == [])
    }

    @Test("Given two tests reaching the same site, when parsed, then both are listed once each in order")
    func everyReachingTestIsListedOnce() {
        let second = "Test Case '-[PkgTests.AddTests testMore]' started."
        let output = [xctest, record, record, xctestPassed, second, record].joined(separator: "\n")

        let coverage = CoverageOutputParser().parse(output)

        #expect(
            coverage.sites["abcd1234:9"]?.map(\.id) == ["PkgTests.AddTests/testAdd", "PkgTests.AddTests/testMore"]
        )
    }

    @Test("Given a mutant, when its reach is asked, then an unlisted site is unreached and an outside one unknown")
    func reachOfAMutant() {
        let path = "/p/Sources/A.swift"
        let suffix = SupportDeclarations.suffix(for: path)
        let test = TestReference(library: .xctest, id: "PkgTests.ATests/testA")
        let coverage = TestCoverage(
            sites: [TestCoverage.key(suffix: suffix, site: 9): [test], TestCoverage.key(suffix: suffix, site: 40): []],
            outside: [TestCoverage.key(suffix: suffix, site: 40)],
            measured: Set([9, 40, 70].map { TestCoverage.key(suffix: suffix, site: $0) })
        )

        #expect(coverage.reach(of: makeMutantDescriptor(filePath: path, functionBodyStart: 9)) == .tests([test]))
        #expect(coverage.reach(of: makeMutantDescriptor(filePath: path, functionBodyStart: 40)) == .unknown)
        #expect(coverage.reach(of: makeMutantDescriptor(filePath: path, functionBodyStart: 70)) == .unreached)
        #expect(coverage.reach(of: makeMutantDescriptor(filePath: path)) == .unknown)
    }

    @Test("Given a map that never measured a function, when a mutant in it is placed, then its reach is unknown")
    func aFunctionTheMapNeverMeasuredIsUnknown() {
        let suffix = SupportDeclarations.suffix(for: "/p/Sources/A.swift")
        let test = TestReference(library: .swiftTesting, id: "PkgTests.S/a()")
        let coverage = TestCoverage(
            sites: [TestCoverage.key(suffix: suffix, site: 9): [test]],
            measured: [TestCoverage.key(suffix: suffix, site: 9), TestCoverage.key(suffix: suffix, site: 40)]
        )

        let path = "/p/Sources/A.swift"
        #expect(coverage.reach(of: makeMutantDescriptor(filePath: path, functionBodyStart: 40)) == .unreached)
        #expect(coverage.reach(of: makeMutantDescriptor(filePath: path, functionBodyStart: 70)) == .unknown)
        #expect(
            coverage.reach(of: makeMutantDescriptor(filePath: "/p/Sources/B.swift", functionBodyStart: 9)) == .unknown
        )
    }

    @Test("Given a map, when updated with a newer one, then the functions it measured are replaced, others kept")
    func updatingReplacesOnlyTheNewlyMeasuredFunctions() {
        let a = TestReference(library: .swiftTesting, id: "PkgTests.S/a()")
        let b = TestReference(library: .swiftTesting, id: "PkgTests.S/b()")
        let older = TestCoverage(
            sites: ["aa:1": [a], "aa:5": [a], "bb:1": [a], "bb:2": []], outside: ["aa:5", "bb:2"],
            measured: ["aa:1", "aa:5", "bb:1", "bb:2"]
        )
        let newer = TestCoverage(
            sites: ["bb:1": [b], "cc:3": [b]], outside: ["cc:3"], measured: ["bb:1", "bb:2", "cc:3"]
        )

        let updated = older.updated(with: newer)

        #expect(updated.sites == ["aa:1": [a], "aa:5": [a], "bb:1": [b], "cc:3": [b]])
        #expect(updated.outside == ["aa:5", "cc:3"])
        #expect(updated.measured == ["aa:1", "aa:5", "bb:1", "bb:2", "cc:3"])
    }

    @Test("Given two maps, when merged, then their tests are joined without duplicates and outside sites kept")
    func mergeJoinsTests() {
        let a = TestReference(library: .xctest, id: "T/a")
        let b = TestReference(library: .xctest, id: "T/b")
        var first = TestCoverage(sites: ["k:1": [a]], outside: ["k:2"])

        first.merge(TestCoverage(sites: ["k:1": [a, b], "k:3": []], outside: ["k:3"]))

        #expect(first.sites == ["k:1": [a, b], "k:3": []])
        #expect(first.outside == ["k:2", "k:3"])
    }

    @Test("Given a test reference, when its module is asked, then it is the part before the first dot")
    func moduleOfAReference() {
        #expect(TestReference(library: .xctest, id: "PkgTests.ATests/testA").module == "PkgTests")
        #expect(TestReference(library: .swiftTesting, id: "PkgTests.S/f()").module == "PkgTests")
        #expect(TestReference(library: .xctest, id: "ATests/testA").module == nil)
    }

    @Test("Given test ids, when the location is removed, then only a trailing file position goes")
    func testIDWithoutLocation() {
        #expect(CoverageOutputParser.testID(withoutLocation: "M.S/f()/S.swift:5:6") == "M.S/f()")
        #expect(CoverageOutputParser.testID(withoutLocation: "M.f()/S.swift:13:2") == "M.f()")
        #expect(CoverageOutputParser.testID(withoutLocation: "M.S/f(x:)") == "M.S/f(x:)")
        #expect(CoverageOutputParser.testID(withoutLocation: "M.S") == nil)
    }
}
