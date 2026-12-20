import Foundation
import Testing

@testable import SwiftMutationTesting

@Suite("TestBundleInvocation — coverage")
struct TestBundleInvocationCoverageTests {
    private let invocation = TestBundleInvocation(
        bundleURL: URL(fileURLWithPath: "/sandbox/.build/out/Products/Debug/PkgTests.xctest"), framework: .xctest
    )
    private let reaching = [
        TestReference(library: .xctest, id: "PkgTests.AddTests/testAdd"),
        TestReference(library: .xctest, id: "PkgTests.AddTests/testMore"),
        TestReference(library: .swiftTesting, id: "PkgTests.AddSuite/plus()"),
    ]

    private func requests(
        _ tests: [TestReference], libraries: Set<TestingFramework> = [.xctest, .swiftTesting]
    ) -> [ProcessRequest] {
        invocation.requests(
            filter: "Ignored", mutantID: "m0", workingDirectory: URL(fileURLWithPath: "/sandbox"), timeout: 30,
            options: TestBundleInvocation.Options(libraries: libraries, reaching: tests)
        )
    }

    @Test("Given reaching tests of both libraries, when requests are built, then each library gets its own list")
    func eachLibraryGetsItsTests() throws {
        let built = requests(reaching)

        #expect(built.count == 2)
        let xctest = try #require(built.first { $0.arguments.first == "xctest" })
        #expect(xctest.arguments.contains("-XCTest"))
        #expect(xctest.arguments.contains("PkgTests.AddTests/testAdd,PkgTests.AddTests/testMore"))
        #expect(!xctest.arguments.contains("Ignored"))
        let swiftTesting = try #require(built.first { $0.arguments.first != "xctest" })
        #expect(swiftTesting.arguments.contains("^PkgTests\\.AddSuite\\/plus\\(\\)/"))
        #expect(!swiftTesting.arguments.contains("Ignored"))
    }

    @Test("Given reaching tests of one library only, when requests are built, then the other library is not run")
    func aLibraryWithNoReachingTestIsSkipped() {
        let built = requests(reaching.filter { $0.library == .xctest })

        #expect(built.map { $0.arguments.first } == ["xctest"])
    }

    @Test("Given no reaching test at all, when requests are built, then nothing runs")
    func noReachingTestRunsNothing() {
        #expect(requests([]).isEmpty)
    }

    @Test("Given several Swift Testing tests, when requests are built, then each is its own anchored filter")
    func everySwiftTestingTestIsAnAnchoredFilter() throws {
        let tests = [
            TestReference(library: .swiftTesting, id: "PkgTests.S/a()"),
            TestReference(library: .swiftTesting, id: "PkgTests.S/b(x:)"),
        ]

        let request = try #require(requests(tests).first)

        let arguments = request.arguments
        let filters = arguments.enumerated().filter { $1 == "--filter" }.map { arguments[$0.offset + 1] }
        #expect(filters == ["^PkgTests\\.S\\/a\\(\\)/", "^PkgTests\\.S\\/b\\(x:\\)/"])
    }

    @Test("Given collection, when requests are built, then each captures its output in the coverage file it names")
    func collectionSetsTheVariableAndTheEventStream() throws {
        let directory = URL(fileURLWithPath: "/coverage")
        let built = invocation.requests(
            filter: nil, mutantID: "", workingDirectory: URL(fileURLWithPath: "/sandbox"), timeout: 30,
            options: TestBundleInvocation.Options(coverageDirectory: directory)
        )

        #expect(built.count == 2)
        let files = built.map { $0.additionalEnvironment[SupportDeclarations.coverageEnvironmentVariable] }
        #expect(files.allSatisfy { $0?.hasPrefix("/coverage/coverage-") == true })
        #expect(built.map { $0.outputURL?.path } == files)
        #expect(Set(files).count == 2)
        let swiftTesting = try #require(built.first { $0.arguments.first != "xctest" })
        #expect(swiftTesting.arguments.contains("--no-parallel"))
        #expect(swiftTesting.arguments.contains("/dev/fd/2"))
        let xctest = try #require(built.first { $0.arguments.first == "xctest" })
        #expect(!xctest.arguments.contains("--no-parallel"))
    }

    @Test("Given no collection, when requests are built, then the variable is absent")
    func withoutCollectionTheVariableIsAbsent() {
        let built = invocation.requests(
            filter: nil, mutantID: "m0", workingDirectory: URL(fileURLWithPath: "/sandbox"), timeout: 30
        )

        #expect(built.allSatisfy { $0.additionalEnvironment[SupportDeclarations.coverageEnvironmentVariable] == nil })
    }
}

extension TestBundleInvocationCoverageTests {
    @Test("Given two libraries or bundles, when the first request takes seven seconds, then the second gets nineteen")
    func deadlineSharedByRequests() async throws {
        for mode in ["swiftFirst", "xctestFirst", "twoBundles"] {
            let launcher = DeadlineLauncher { _, index in .init(elapsed: index == 1 ? 7 : 0) }
            var fixture = try await DeadlineFixture(
                framework: mode == "xctestFirst" ? .xctest : .swiftTesting, launcher: launcher
            )
            defer { fixture.cleanUp() }
            fixture.useBothLibraries(separateBundles: mode == "twoBundles")
            _ = try await fixture.execute()
            let requests = await launcher.requests
            let swiftFilters = ["^CoreTests\\.S\\/a\\(\\)/", "^CoreTests\\.S\\/b\\(\\)/"]
            let xctestFilters = [mode == "twoBundles" ? "OtherTests.X/testX" : "CoreTests.X/testX"]
            let expected = mode == "xctestFirst" ? [xctestFilters, swiftFilters] : [swiftFilters, xctestFilters]
            #expect(requests.map(\.selectedTests) == expected)
            #expect(requests.map(\.timeout) == [26, 19])
            #expect(Set(requests.compactMap(\.markerPath)).count == 1)
        }
    }

    @Test(
        "Given one good test and one unroutable or untrusted test, when selected, then the whole attempt keeps 180 seconds"
    )
    func deadlineIncompleteRouting() async throws {
        for mode in ["bundle", "library", "absent", "ambiguous", "nonfinite", "overflow", "missing"] {
            var fixture = try await DeadlineFixture(count: 2)
            defer { fixture.cleanUp() }
            let core = fixture.context.bundles[0]
            let key = try #require(TestCoverage.key(for: fixture.mutants[0]))
            let b = mode == "absent" ? TestReference(library: .swiftTesting, id: "Gone.S/b()") : DeadlineFixture.b
            fixture.context.coverage?.sites[key] = [DeadlineFixture.a, b]
            let other = fixture.directory.appendingPathComponent("Other.xctest")
            switch mode {
            case "bundle": fixture.context.baselineDurations[other] = [b: 2]
            case "library": fixture.context.baselineDurations[core.url]?[TestReference(library: .xctest, id: b.id)] = 2
            case "ambiguous":
                fixture.context.bundles.append(core)
                fixture.context.baselineDurations[core.url]?[b] = 2
            case "nonfinite": fixture.context.baselineDurations[core.url]?[b] = .infinity
            case "overflow": fixture.context.baselineDurations[core.url]?[b] = .greatestFiniteMagnitude
            default: break
            }
            _ = try await fixture.execute()
            let requests = await fixture.launcher.requests
            #expect(requests.first?.timeout == 180)
            #expect(requests.last?.timeout == (mode == "ambiguous" ? 180 : 11))
        }
    }
}
