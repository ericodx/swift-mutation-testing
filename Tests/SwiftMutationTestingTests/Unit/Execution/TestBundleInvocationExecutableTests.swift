import Foundation
import Testing

@testable import SwiftMutationTesting

@Suite("TestBundleInvocation — executable product")
struct TestBundleInvocationExecutableTests {
    private let product = URL(fileURLWithPath: "/sandbox/.build/debug/PkgPackageTests.xctest")
    private let listing = ["Pkg.AddTests/testAdd", "Pkg.AddTests/testMore", "Other.SubTests/testSub"]

    private func invocation(
        framework: TestingFramework = .xctest, listing: [String]? = nil, launcher: String? = nil
    ) -> TestBundleInvocation {
        TestBundleInvocation(
            bundleURL: product, framework: framework, launcher: launcher, layout: .executable, xctestListing: listing
        )
    }

    private func requests(
        _ invocation: TestBundleInvocation, filter: String? = nil, options: TestBundleInvocation.Options = .init()
    ) -> [ProcessRequest] {
        invocation.requests(
            filter: filter, mutantID: "m0", workingDirectory: URL(fileURLWithPath: "/sandbox"), timeout: 30,
            options: options
        )
    }

    @Test(
        "Given a products directory with files and folders, when the bundles are listed, then every .xctest entry comes"
    )
    func bundleURLsListFilesToo() throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }
        let products = dir.appendingPathComponent(TestBundleInvocation.productsDirectory)
        try FileManager.default.createDirectory(
            at: products.appendingPathComponent("Dir.xctest"), withIntermediateDirectories: true)
        try Data().write(to: products.appendingPathComponent("BPackageTests.xctest"))
        try Data().write(to: products.appendingPathComponent("notes.txt"))

        let found = TestBundleInvocation.bundleURLs(in: Sandbox(rootURL: dir))

        #expect(found.map(\.lastPathComponent) == ["BPackageTests.xctest", "Dir.xctest"])
    }

    @Test("Given a product, when its listing is requested and parsed, then only the test ids remain")
    func listingRequestAndParsing() {
        let request = TestBundleInvocation.listingRequest(
            of: product, workingDirectory: URL(fileURLWithPath: "/sandbox"), timeout: 30
        )

        #expect(request.executableURL == product)
        #expect(request.arguments == ["-l"])
        #expect(request.workingDirectoryURL.path == "/sandbox")
        let parsed = TestBundleInvocation.parseListing(
            "Listing 2 tests in debug.xctest:\n\n  Pkg.AddTests/testAdd\nPkg.AddTests/testMore\n\nnot a test\n"
        )
        #expect(parsed == ["Pkg.AddTests/testAdd", "Pkg.AddTests/testMore"])
        #expect(TestBundleInvocation.parseListing("Listing 0 tests in debug.xctest:\n\n").isEmpty)
    }

    @Test("Given no filter and no reaching tests, when XCTest runs, then the product runs alone without arguments")
    func xctestRunsTheWholeProduct() throws {
        let built = requests(invocation(), options: .init(libraries: [.xctest]))

        let request = try #require(built.first)
        #expect(built.count == 1)
        #expect(request.executableURL == product)
        #expect(request.arguments.isEmpty)
        #expect(request.additionalEnvironment["__SWIFT_MUTATION_TESTING_ACTIVE"] == "m0")
    }

    @Test("Given reaching tests, when XCTest runs, then each id is its own argument")
    func xctestReachingTestsAreSeparateArguments() throws {
        let reaching = [
            TestReference(library: .xctest, id: "Pkg.AddTests/testAdd"),
            TestReference(library: .xctest, id: "Pkg.AddTests/testMore"),
        ]

        let built = requests(invocation(), filter: "Ignored", options: .init(libraries: [.xctest], reaching: reaching))

        #expect(try #require(built.first).arguments == ["Pkg.AddTests/testAdd", "Pkg.AddTests/testMore"])
    }

    @Test(
        "Given a filter and a listing, when XCTest runs, then the ids of that module or type are selected",
        arguments: [
            ("Pkg", ["Pkg.AddTests/testAdd", "Pkg.AddTests/testMore"]), ("SubTests", ["Other.SubTests/testSub"]),
            ("Other.SubTests", ["Other.SubTests/testSub"]),
        ]
    )
    func xctestFilterSelectsFromTheListing(filter: String, expected: [String]) throws {
        let built = requests(invocation(listing: listing), filter: filter, options: .init(libraries: [.xctest]))

        #expect(try #require(built.first).arguments == expected)
    }

    @Test("Given a filter no listed test matches, when XCTest runs, then nothing runs")
    func xctestFilterWithoutMatchRunsNothing() {
        #expect(requests(invocation(listing: listing), filter: "Nope", options: .init(libraries: [.xctest])).isEmpty)
    }

    @Test("Given a filter and no listing, when XCTest runs, then the filter is passed as it is")
    func xctestFilterWithoutListingIsPassedThrough() throws {
        let built = requests(invocation(), filter: "Pkg.AddTests", options: .init(libraries: [.xctest]))

        #expect(try #require(built.first).arguments == ["Pkg.AddTests"])
    }

    @Test(
        "Given Swift Testing, when a request is built, then the product runs itself with the library flag and no loader paths"
    )
    func swiftTestingRunsTheProduct() throws {
        let built = requests(
            invocation(framework: .swiftTesting), filter: "Add", options: .init(libraries: [.swiftTesting]))

        let request = try #require(built.first)
        #expect(request.executableURL == product)
        #expect(request.arguments == ["--testing-library", "swift-testing", "--filter", "Add"])
        #expect(request.additionalEnvironment.keys.allSatisfy { !$0.hasPrefix("DYLD_") })
    }

    @Test(
        "Given a coverage directory, when Swift Testing runs, then the events go to stderr and the output to the coverage file"
    )
    func swiftTestingCoverageWithoutAStreamUsesTheFile() throws {
        let dir = URL(fileURLWithPath: "/cov")

        let built = requests(
            invocation(framework: .swiftTesting), options: .init(libraries: [.swiftTesting], coverageDirectory: dir)
        )

        let request = try #require(built.first)
        #expect(request.arguments.contains("/dev/fd/2"))
        let output = try #require(request.outputURL)
        #expect(output.deletingLastPathComponent().path == "/cov")
        #expect(request.additionalEnvironment[SupportDeclarations.coverageEnvironmentVariable] == output.path)
    }

    @Test(
        "Given a coverage stream, when Swift Testing runs, then events and markers go to the stream and XCTest keeps the file"
    )
    func aCoverageStreamCarriesEventsAndMarkers() throws {
        let stream = URL(fileURLWithPath: "/cov/coverage-1.fifo")
        let options = TestBundleInvocation.Options(
            libraries: [.xctest, .swiftTesting], coverageDirectory: URL(fileURLWithPath: "/cov"),
            coverageStreamURL: stream
        )

        let built = requests(invocation(listing: listing), options: options)

        let swiftTesting = try #require(built.first { $0.arguments.contains("--testing-library") })
        #expect(
            swiftTesting.arguments.suffix(5) == [
                "--no-parallel", "--event-stream-output-path", stream.path, "--event-stream-version", "0",
            ])
        #expect(swiftTesting.additionalEnvironment[SupportDeclarations.coverageEnvironmentVariable] == stream.path)
        #expect(swiftTesting.outputURL == nil)
        let xctest = try #require(built.first { !$0.arguments.contains("--testing-library") })
        let output = try #require(xctest.outputURL)
        #expect(xctest.additionalEnvironment[SupportDeclarations.coverageEnvironmentVariable] == output.path)
    }

    @Test("Given a launcher, when the product runs, then the launcher wraps the product itself")
    func aLauncherWrapsTheProduct() throws {
        let built = requests(invocation(launcher: "/usr/local/bin/wrap"), options: .init(libraries: [.xctest]))

        let request = try #require(built.first)
        #expect(request.executableURL.path == "/usr/local/bin/wrap")
        #expect(request.arguments == ["/usr/bin/env", product.path])
    }
}
