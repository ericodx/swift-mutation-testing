import Foundation
import Testing

@testable import SwiftMutationTesting

@Suite("TestProductLayout")
struct TestProductLayoutTests {

    @Test(
        "Given a directory, a file and nothing at the path, when the layout is read, then only the file is executable"
    )
    func layoutFollowsWhatIsOnDisk() throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }
        let bundle = dir.appendingPathComponent("A.xctest")
        try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
        let product = dir.appendingPathComponent("B.xctest")
        try Data().write(to: product)

        #expect(TestProductLayout(of: bundle) == .bundle)
        #expect(TestProductLayout(of: product) == .executable)
        #expect(TestProductLayout(of: dir.appendingPathComponent("missing.xctest")) == .bundle)
        #expect(TestBundle(url: product, libraries: []).layout == .executable)
        #expect(TestBundle(url: bundle, libraries: []).layout == .bundle)
    }

    @Test(
        "Given XCTest ids, when parsed, then module, type and method are split and the last component is the type"
    )
    func identifierParts() throws {
        let id = try #require(XCTestIdentifier("Pkg.Outer.Inner/testIt"))

        #expect(id.module == "Pkg")
        #expect(id.scope == "Pkg.Outer.Inner")
        #expect(id.type == "Inner")
        #expect(id.method == "testIt")
        #expect(id.unqualified == "Inner/testIt")
        let unqualified = try #require(XCTestIdentifier("AddTests/testAdd"))
        #expect(unqualified.module == "AddTests")
        #expect(unqualified.type == "AddTests")
        #expect(XCTestIdentifier("/testAdd") == nil)
        #expect(XCTestIdentifier("Pkg.AddTests") == nil)
        #expect(XCTestIdentifier("Pkg.AddTests/") == nil)
    }

    @Test(
        "Given a filter, when matched against an id, then the module, the type or the whole scope select it",
        arguments: [("Pkg", true), ("AddTests", true), ("Pkg.AddTests", true), ("testAdd", false), ("Other", false)]
    )
    func identifierMatching(filter: String, matches: Bool) throws {
        let id = try #require(XCTestIdentifier("Pkg.AddTests/testAdd"))

        #expect(id.matches(filter) == matches)
    }

    @Test(
        "Given reaching tests, when placed in a bundle, then its own module's tests and tests of no known module come")
    func testsOfABundle() {
        let own = TestReference(library: .xctest, id: "CoreATests.A/testA")
        let other = TestReference(library: .xctest, id: "CoreBTests.B/testB")
        let unknown = TestReference(library: .swiftTesting, id: "Elsewhere.S/s()")
        let bare = TestReference(library: .swiftTesting, id: "s()")

        let placed = TestBundle.tests(
            [own, other, unknown, bare], in: "CoreATests", among: ["CoreATests", "CoreBTests"])

        #expect(placed == [own, unknown, bare])
        #expect(TestBundle.tests(nil, in: "CoreATests", among: ["CoreATests"]) == nil)
    }
}
