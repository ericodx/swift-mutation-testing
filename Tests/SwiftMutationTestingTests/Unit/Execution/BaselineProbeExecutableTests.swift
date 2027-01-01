import Foundation
import Testing

@testable import SwiftMutationTesting

@Suite("BaselineProbe — executable product")
struct BaselineProbeExecutableTests {
    private static let linuxXCTestOutput = """
        Test Suite 'All tests' started at 2027-01-01 14:57:04.718
        Test Case 'AddTests.testAdd' started at 2027-01-01 14:57:04.720

        \(SupportDeclarations.reachedMarker) abcd1234:9
        Test Case 'AddTests.testAdd' passed (0.125 seconds)
        Test Case 'AddTests.testMore' started at 2027-01-01 14:57:04.721
        Test Case 'AddTests.testMore' passed (0.0 seconds)
        \t Executed 2 tests, with 0 failures (0 unexpected) in 0.002 (0.002) seconds
        """

    private func probe(
        in dir: URL, launcher: any ProcessLaunching, collecting: Bool = true
    ) async throws -> BaselineProbe.Probed {
        try await BaselineProbe(configuration: makeRunnerConfiguration(projectType: .spm), launcher: launcher)
            .probeTestBundles(in: Sandbox(rootURL: dir), collectingCoverage: collecting)
    }

    @Test("Given a product, when probed, then its tests are listed once and the bundle keeps the listing")
    func theListingIsTakenOnceAndKept() async throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }
        let product = try ExecutableProductLauncher.createProduct(in: dir)
        let launcher = ExecutableProductLauncher(xctest: (0, Self.linuxXCTestOutput))

        let probed = try await probe(in: dir, launcher: launcher)

        #expect(await launcher.listings.count == 1)
        #expect(
            probed.bundles == [
                TestBundle(
                    url: product, libraries: [.xctest],
                    xctestListing: ["Pkg.AddTests/testAdd", "Pkg.AddTests/testMore"])
            ])
        #expect(probed.bundles.first?.layout == .executable)
        #expect(await launcher.xctestRuns.map(\.arguments) == [[]])
    }

    @Test("Given a product whose listing is empty, when probed, then XCTest never runs")
    func anEmptyListingSkipsXCTest() async throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }
        try ExecutableProductLauncher.createProduct(in: dir)
        let launcher = ExecutableProductLauncher(
            listing: [], swiftTesting: (0, "✔ Test run with 2 tests in 1 suite passed after 0.1 seconds.")
        )

        let probed = try await probe(in: dir, launcher: launcher)

        #expect(await launcher.xctestRuns.isEmpty)
        #expect(await launcher.swiftTestingRuns.count == 1)
        #expect(probed.bundles.map(\.libraries) == [[.swiftTesting]])
        #expect(probed.bundles.first?.xctestListing == [])
    }

    @Test(
        "Given a product that cannot list its tests, when probed, then XCTest runs unselected and the listing is unknown"
    )
    func aFailedListingLeavesXCTestUnselected() async throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }
        try ExecutableProductLauncher.createProduct(in: dir)
        let launcher = ExecutableProductLauncher(listing: nil, xctest: (0, Self.linuxXCTestOutput))

        let probed = try await probe(in: dir, launcher: launcher)

        #expect(await launcher.xctestRuns.map(\.arguments) == [[]])
        #expect(probed.bundles.first?.xctestListing == nil)
        #expect(probed.coverage?.sites["abcd1234:9"]?.map(\.id) == ["AddTests/testAdd"])
    }

    @Test("Given Linux XCTest output, when the baseline collects coverage, then sites and times carry qualified ids")
    func linuxCoverageIsQualified() async throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }
        let product = try ExecutableProductLauncher.createProduct(in: dir)
        let launcher = ExecutableProductLauncher(xctest: (0, Self.linuxXCTestOutput))

        let probed = try await probe(in: dir, launcher: launcher)

        let add = TestReference(library: .xctest, id: "Pkg.AddTests/testAdd")
        let more = TestReference(library: .xctest, id: "Pkg.AddTests/testMore")
        #expect(probed.coverage?.sites == ["abcd1234:9": [add]])
        #expect(probed.baselineDurations == [product: [add: 0.125, more: 0.001]])
        let xctest = try #require(await launcher.xctestRuns.first)
        #expect(xctest.additionalEnvironment[SupportDeclarations.coverageEnvironmentVariable] == xctest.outputURL?.path)
    }

    @Test(
        "Given coverage is collected, when Swift Testing is probed, then its events stream through a FIFO that is removed afterwards"
    )
    func swiftTestingStreamsThroughAFIFO() async throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }
        try ExecutableProductLauncher.createProduct(in: dir)
        let launcher = ExecutableProductLauncher(listing: [])

        _ = try await probe(in: dir, launcher: launcher)

        let request = try #require(await launcher.swiftTestingRuns.first)
        let path = try #require(request.additionalEnvironment[SupportDeclarations.coverageEnvironmentVariable])
        #expect(path.hasSuffix(".fifo"))
        #expect(request.arguments.contains(path))
        #expect(request.outputURL == nil)
        #expect(!FileManager.default.fileExists(atPath: path))
    }

    @Test("Given coverage is not collected, when Swift Testing is probed, then no stream and no coverage file are used")
    func noStreamWithoutCoverage() async throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }
        try ExecutableProductLauncher.createProduct(in: dir)
        let launcher = ExecutableProductLauncher(listing: [])

        let probed = try await probe(in: dir, launcher: launcher, collecting: false)

        let request = try #require(await launcher.swiftTestingRuns.first)
        #expect(request.additionalEnvironment[SupportDeclarations.coverageEnvironmentVariable] == nil)
        #expect(!request.arguments.contains("--event-stream-output-path"))
        #expect(probed.coverage == nil)
    }

    @Test(
        "Given product URLs, when bundles are made for a fallback run, then executables get a listing and folders do not"
    )
    func bundlesForAFallbackRun() async throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }
        let product = try ExecutableProductLauncher.createProduct(in: dir)
        let folder = dir.appendingPathComponent(TestBundleInvocation.productsDirectory).appendingPathComponent(
            "Other.xctest")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let launcher = ExecutableProductLauncher()

        let bundles = try await BaselineProbe(
            configuration: makeRunnerConfiguration(projectType: .spm), launcher: launcher
        )
        .bundles(for: [folder, product], in: Sandbox(rootURL: dir))

        #expect(bundles.map(\.xctestListing) == [nil, ["Pkg.AddTests/testAdd", "Pkg.AddTests/testMore"]])
        #expect(bundles.map(\.libraries) == [TestBundle.allLibraries, TestBundle.allLibraries])
        #expect(await launcher.listings.count == 1)
    }

    @Test(
        "Given a script standing in for the product, when the real runner probes it, then events and markers meet in the FIFO"
    )
    func aRealProcessStreamsEventsAndMarkers() async throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }
        let event = { (kind: String, time: Int) in
            #"{"kind":"event","payload":{"kind":"\#(kind)","testID":"Pkg.S/a()/F.swift:1:1","instant":{"absolute":\#(time)}}}"#
        }
        try ExecutableProductLauncher.createProduct(
            in: dir,
            contents: """
                #!/bin/sh
                [ "$1" = "-l" ] && exit 0
                out=""
                while [ $# -gt 0 ]; do [ "$1" = "--event-stream-output-path" ] && out="$2"; shift; done
                if [ -z "$out" ]; then echo "✔ Test run with 1 test in 1 suite passed after 0.1 seconds." >&2; exit 0; fi
                exec 3>"$out"
                printf '%s\\n' '\(event("testStarted", 1))' >&3
                printf '%s\\n' '\(SupportDeclarations.reachedMarker) abcd1234:9' >> "$\(SupportDeclarations.coverageEnvironmentVariable)"
                printf '%s\\n' '\(event("testEnded", 3))' >&3
                echo "✔ Test run with 1 test in 1 suite passed after 0.1 seconds." >&2
                """
        )

        let probed = try await probe(in: dir, launcher: SPMProcessLauncher())

        let test = TestReference(library: .swiftTesting, id: "Pkg.S/a()")
        #expect(probed.coverage?.sites == ["abcd1234:9": [test]])
        #expect(probed.bundles.map(\.libraries) == [[.swiftTesting]])
        #expect(probed.baselineDurations.values.first == [test: 2])
    }
}
