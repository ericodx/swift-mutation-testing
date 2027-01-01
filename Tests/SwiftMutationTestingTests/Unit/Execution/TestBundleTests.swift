import Foundation
import Testing

@testable import SwiftMutationTesting

@Suite("TestBundle")
struct TestBundleTests {

    @Test("Given a bundle URL, when named, then the name is the file name without .xctest")
    func nameDropsTheExtension() {
        let url = URL(fileURLWithPath: "/s/.build/out/Products/Debug/CoreATests.xctest")

        let bundle = TestBundle(url: url, libraries: [])

        #expect(bundle.name == "CoreATests")
    }

    @Test("Given built bundles and other files, when the bundles are listed, then only the bundles come, in name order")
    func bundleURLsListEveryBundleInNameOrder() throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }
        let products = dir.appendingPathComponent(TestBundleInvocation.productsDirectory)
        for name in ["CoreBTests.xctest", "CoreATests.xctest", "notes.txt"] {
            try FileManager.default.createDirectory(
                at: products.appendingPathComponent(name), withIntermediateDirectories: true
            )
        }

        let bundles = TestBundleInvocation.bundleURLs(in: Sandbox(rootURL: dir))

        #expect(bundles.map(\.lastPathComponent) == ["CoreATests.xctest", "CoreBTests.xctest"])
    }

    @Test("Given a suite with a test target, when its bundles are asked for, then only that target's bundle is used")
    func contextPicksTheSuitesOwnBundle() {
        let context = makeContext(bundles: ["CoreATests", "CoreBTests"])

        let own = context.bundles(declaring: TargetedSuite(name: "AdderTests", testTarget: "CoreBTests"))

        #expect(own.map(\.name) == ["CoreBTests"])
    }

    @Test(
        "Given a suite without a known bundle, when its bundles are asked for, then every bundle is used",
        arguments: [nil, "Elsewhere"]
    )
    func contextFallsBackToEveryBundle(testTarget: String?) {
        let context = makeContext(bundles: ["CoreATests", "CoreBTests"])

        let all = context.bundles(declaring: TargetedSuite(name: "AdderTests", testTarget: testTarget))

        #expect(all.map(\.name) == ["CoreATests", "CoreBTests"])
    }

    private func makeContext(bundles: [String]) -> TestExecutionContext {
        TestExecutionContext(
            artifact: BuildArtifact(derivedDataPath: "/s/.build", xctestrunURL: nil, plist: nil),
            sandbox: Sandbox(rootURL: URL(fileURLWithPath: "/s")),
            pool: makeSimulatorPool(launcher: MockProcessLauncher(exitCode: 0)),
            configuration: makeRunnerConfiguration(projectType: .spm),
            bundles: bundles.map {
                TestBundle(url: URL(fileURLWithPath: "/s/.build/out/Products/Debug/\($0).xctest"), libraries: [])
            }
        )
    }
}

extension TestBundleTests {
    @Test("Given a listing, when a Linux XCTest killer is qualified, then it gains its module; other names stay")
    func qualifyingAKiller() {
        let bundle = TestBundle(
            url: URL(fileURLWithPath: "/s/.build/debug/PkgPackageTests.xctest"), libraries: [.xctest],
            xctestListing: ["A.AddTests/testAdd", "A.SubTests/testSub", "B.SubTests/testSub"]
        )
        let context = TestExecutionContext(
            artifact: BuildArtifact(derivedDataPath: "/s/.build", xctestrunURL: nil, plist: nil),
            sandbox: Sandbox(rootURL: URL(fileURLWithPath: "/s")),
            pool: makeSimulatorPool(launcher: MockProcessLauncher(exitCode: 0)),
            configuration: makeRunnerConfiguration(projectType: .spm),
            bundles: [bundle]
        )

        #expect(context.qualified(.killed(by: "AddTests.testAdd")) == .killed(by: "A.AddTests.testAdd"))
        #expect(context.qualified(.killed(by: "SubTests.testSub")) == .killed(by: "SubTests.testSub"))
        #expect(context.qualified(.killed(by: "Nope.testNope")) == .killed(by: "Nope.testNope"))
        #expect(context.qualified(.survived) == .survived)
    }
}
