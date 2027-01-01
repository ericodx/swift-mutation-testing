import Foundation
import Testing

@testable import SwiftMutationTesting

@Suite("MutantExecutor — coverage map")
struct MutantExecutorCoverageMapTests {
    @Test("Given a first run, when the baseline is collected, then each mutant runs only the tests reaching it")
    func mutantsRunOnlyTheirReachingTests() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let launcher = CoverageLauncher(
            sitesByTest: ["S/a()": [fixture.site(9)], "S/b()": [fixture.site(9), fixture.site(40)]], killers: ["S/b()"]
        )

        let results = try await fixture.execute(launcher: launcher)

        #expect(results.map(\.status) == [.killed(by: "S/b()"), .killed(by: "S/b()")])
        #expect(await launcher.baselines == [true])
        let filters = await launcher.runs.map(\.filters)
        #expect(filters[0] == ["^CoreTests\\.S\\/a\\(\\)/", "^CoreTests\\.S\\/b\\(\\)/"])
        #expect(filters[1] == ["^CoreTests\\.S\\/b\\(\\)/"])
    }

    @Test("Given a site no test reaches, when executed, then its mutant is noCoverage without a test run")
    func anUnreachedMutantIsNoCoverageWithoutRunning() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let launcher = CoverageLauncher(sitesByTest: ["S/a()": [fixture.site(9)]])

        let results = try await fixture.execute(launcher: launcher)

        #expect(results.map(\.status) == [.survived, .noCoverage])
        #expect(await launcher.runs.map(\.mutantID) == ["m0"])
    }

    @Test("Given a site reached outside any test, when executed, then its mutant runs as before, unfiltered")
    func aSiteReachedOutsideEveryTestRunsTheWholeSuite() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let launcher = CoverageLauncher(sitesByTest: ["S/a()": [fixture.site(9)]], outside: [fixture.site(40)])

        let results = try await fixture.execute(launcher: launcher)

        #expect(results.map(\.status) == [.survived, .survived])
        #expect(await launcher.runs.map(\.filters) == [["^CoreTests\\.S\\/a\\(\\)/"], []])
    }

    @Test("Given a map from an earlier run and nothing changed, when executed, then the baseline is not collected")
    func aStoredMapSparesTheCollection() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let launcher = CoverageLauncher(sitesByTest: ["S/a()": [fixture.site(9)]])
        _ = try await fixture.execute(launcher: launcher)
        let metadataURL = fixture.directory.appendingPathComponent(".swift-mutation-testing-cache/metadata.json")
        let metadata = try JSONDecoder().decode(CacheStore.CacheMetadata.self, from: Data(contentsOf: metadataURL))
        #expect(metadata.coverage?.sites[fixture.site(9)]?.map(\.id) == ["CoreTests.S/a()"])
        try fixture.forgetVerdicts()

        _ = try await fixture.execute(launcher: launcher)

        #expect(await launcher.baselines == [true, false])
        #expect(await launcher.runs.map(\.filters) == [["^CoreTests\\.S\\/a\\(\\)/"], ["^CoreTests\\.S\\/a\\(\\)/"]])
    }

    @Test("Given one mutant left uncached, when run, then the baseline runs only the tests reaching it")
    func theBaselineRunsOnlyTheTestsReachingTheMutantsLeft() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let launcher = CoverageLauncher(
            sitesByTest: ["S/a()": [fixture.site(9)], "S/b()": [fixture.site(40)], "S/c()": []]
        )
        _ = try await fixture.execute(launcher: launcher)
        let another = makeMutantDescriptor(
            id: "m3", filePath: fixture.sourceFile.path, utf8Offset: 46, isSchematizable: true, functionBodyStart: 40
        )

        _ = try await fixture.execute(launcher: launcher, adding: [another])

        #expect(await launcher.baselines == [true, false])
        #expect(await launcher.baselineFilters.last == ["^CoreTests\\.S\\/b\\(\\)/"])
    }

    @Test("Given a mutant left whose reach is unknown, when run, then the baseline runs the whole suite")
    func aMutantOfUnknownReachKeepsTheWholeBaseline() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let launcher = CoverageLauncher(sitesByTest: ["S/a()": [fixture.site(9)]], outside: [fixture.site(40)])
        _ = try await fixture.execute(launcher: launcher)
        try fixture.forgetVerdicts()

        _ = try await fixture.execute(launcher: launcher)

        #expect(await launcher.baselines == [true, false])
        #expect(await launcher.baselineFilters.last == [])
    }

    @Test("Given an incompatible mutant left, when run, then the baseline runs the whole suite")
    func anIncompatibleMutantKeepsTheWholeBaseline() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let launcher = CoverageLauncher(sitesByTest: ["S/a()": [fixture.site(9)], "S/b()": [fixture.site(40)]])
        _ = try await fixture.execute(launcher: launcher)
        try fixture.forgetVerdicts()
        let incompatible = makeMutantDescriptor(
            id: "m2", filePath: fixture.sourceFile.path, utf8Offset: 19, isSchematizable: false,
            mutatedSourceContent: "func f() { let x = false }\nfunc g() { let y = true }", functionBodyStart: 9
        )

        _ = try await fixture.execute(launcher: launcher, adding: [incompatible])

        #expect(await launcher.baselineFilters.dropFirst().first == [])
    }

    @Test("Given a reaching test that fails unmutated, when the narrowed baseline runs, then no mutant is killed")
    func aReachingTestFailingUnmutatedKillsNothing() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let first = CoverageLauncher(sitesByTest: ["S/a()": [fixture.site(9)], "S/b()": [fixture.site(40)]])
        _ = try await fixture.execute(launcher: first)
        try fixture.forgetVerdicts()
        let second = CoverageLauncher(
            sitesByTest: ["S/a()": [fixture.site(9)], "S/b()": [fixture.site(40)]], killers: ["S/a()"],
            failingUnmutated: ["S/a()"]
        )

        let results = try? await fixture.execute(launcher: second)

        #expect(await second.baselineFilters.first?.isEmpty == false)
        #expect(results?.contains { $0.status.isKill } != true)
    }

    @Test("Given a map from an earlier run, when a test file changed, then the baseline is collected again")
    func aChangedTestFileCollectsAgain() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let launcher = CoverageLauncher(sitesByTest: ["S/a()": [fixture.site(9)]])
        _ = try await fixture.execute(launcher: launcher)
        try "@Suite struct S { @Test func c() {} }".write(to: fixture.testFile, atomically: true, encoding: .utf8)

        _ = try await fixture.execute(launcher: launcher)

        #expect(await launcher.baselines == [true, true])
    }

    @Test("Given a map from a run that mutated only one file, when a run mutates another, then it collects again")
    func aMapForOtherFilesCollectsAgain() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let first = CoverageLauncher(sitesByTest: ["S/a()": [fixture.site(9)]])
        _ = try await fixture.execute(launcher: first, only: ["m0", "m1"])
        let second = CoverageLauncher(
            sitesByTest: ["S/b()": [fixture.site(9, in: fixture.otherFile)]], killers: ["S/b()"]
        )

        let results = try await fixture.execute(launcher: second, only: ["m2"])

        #expect(await second.baselines == [true])
        #expect(results.map(\.status) == [.killed(by: "S/b()")])
        #expect(await second.runs.map(\.filters) == [["^CoreTests\\.S\\/b\\(\\)/"]])
    }

    @Test("Given runs over other functions of one file, when a function measured first runs again, then it is reached")
    func aFunctionMeasuredEarlierKeepsItsTests() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let first = CoverageLauncher(sitesByTest: ["S/a()": [fixture.site(9)], "S/b()": [fixture.site(40)]])
        _ = try await fixture.execute(launcher: first, only: ["m0", "m1"])
        let second = CoverageLauncher(
            sitesByTest: ["S/a()": [fixture.site(9)], "S/b()": [fixture.site(9, in: fixture.otherFile)]]
        )
        _ = try await fixture.execute(launcher: second, only: ["m0", "m2"])
        try fixture.forgetVerdicts()
        let third = CoverageLauncher(sitesByTest: ["S/b()": [fixture.site(40)]], killers: ["S/b()"])

        let results = try await fixture.execute(launcher: third, only: ["m1"])

        #expect(await third.baselines == [false])
        #expect(results.map(\.status) == [.killed(by: "S/b()")])
    }

    @Test("Given a test target whose module name differs from its bundle, when executed, then its reaching tests run")
    func reachingTestsOfARenamedModuleRun() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let launcher = CoverageLauncher(
            sitesByTest: ["S/a()": [fixture.site(9)]], killers: ["S/a()"], bundle: "Core-Tests", module: "Core_Tests"
        )

        let results = try await fixture.execute(launcher: launcher)

        #expect(results.first?.status == .killed(by: "S/a()"))
        #expect(await launcher.runs.first?.filters == ["^Core_Tests\\.S\\/a\\(\\)/"])
    }

    @Test("Given --no-cache, when executed, then nothing is collected and every mutant runs as before")
    func noCacheRunsAsBefore() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let launcher = CoverageLauncher(sitesByTest: ["S/a()": [fixture.site(9)]])

        let results = try await fixture.execute(launcher: launcher, noCache: true)

        #expect(results.map(\.status) == [.survived, .survived])
        #expect(await launcher.baselines == [false])
        #expect(await launcher.runs.map(\.filters) == [[], []])
    }

    // MARK: - Fixture

    private struct Fixture {
        let directory: URL
        let sourceFile: URL
        let otherFile: URL
        let testFile: URL

        init() throws {
            directory = try FileHelpers.makeTemporaryDirectory()
            sourceFile = directory.appendingPathComponent("Sources/Core/A.swift")
            otherFile = directory.appendingPathComponent("Sources/Core/B.swift")
            testFile = directory.appendingPathComponent("Tests/CoreTests/STests.swift")
            for file in [sourceFile, otherFile, testFile] {
                try FileManager.default.createDirectory(
                    at: file.deletingLastPathComponent(), withIntermediateDirectories: true
                )
            }
            try "func f() { let x = true }\nfunc g() { let y = true }".write(
                to: sourceFile, atomically: true, encoding: .utf8
            )
            try "func h() { let z = true }".write(to: otherFile, atomically: true, encoding: .utf8)
            try "@Suite struct S { @Test func a() {} @Test func b() {} }".write(
                to: testFile, atomically: true, encoding: .utf8
            )
        }

        func site(_ bodyStart: Int, in file: URL? = nil) -> String {
            TestCoverage.key(suffix: SupportDeclarations.suffix(for: (file ?? sourceFile).path), site: bodyStart)
        }

        func forgetVerdicts() throws {
            let cache = directory.appendingPathComponent(".swift-mutation-testing-cache")
            try FileManager.default.removeItem(at: cache.appendingPathComponent("results.json"))
        }

        func cleanUp() {
            FileHelpers.cleanup(directory)
        }

        func resolve(yaml: String, flags: [String]) throws -> RunnerConfiguration {
            try FileHelpers.write("// Package.swift", named: "Package.swift", in: directory)
            try FileHelpers.write(yaml, named: ConfigurationResolver.fileName, in: directory)
            let cli = try CommandLineParser().parse(
                ["run", directory.path, "--timeout", "90", "--concurrency", "1", "--quiet"] + flags
            )
            return try ConfigurationResolver(supportsXcode: true).resolve(
                cliArguments: cli, fileValues: ConfigurationFileParser().parse(at: directory.path)
            )
        }

        func execute(
            launcher: any ProcessLaunching, noCache: Bool = false, only ids: Set<String> = ["m0", "m1"],
            adding extra: [MutantDescriptor] = [], configuration supplied: RunnerConfiguration? = nil
        ) async throws -> [ExecutionResult] {
            let mutants = (extra + [
                makeMutantDescriptor(
                    id: "m0", filePath: sourceFile.path, utf8Offset: 19, isSchematizable: true, functionBodyStart: 9
                ),
                makeMutantDescriptor(
                    id: "m1", filePath: sourceFile.path, utf8Offset: 45, isSchematizable: true, functionBodyStart: 40
                ),
                makeMutantDescriptor(
                    id: "m2", filePath: otherFile.path, utf8Offset: 19, isSchematizable: true, functionBodyStart: 9
                ),
            ].filter { ids.contains($0.id) }).sorted { $0.id < $1.id }
            let files = [sourceFile, otherFile].filter { file in mutants.contains { $0.filePath == file.path } }
            var input = makeRunnerInput(
                projectPath: directory.path,
                projectType: .spm,
                schematizedFiles: files.map {
                    SchematizedFile(originalPath: $0.path, schematizedContent: "let x = false")
                },
                mutants: mutants
            )
            input.sourceHashes = ["Sources/Core/A.swift": "h1", "Sources/Core/B.swift": "h2"]
            let configuration = supplied ?? makeRunnerConfiguration(
                projectPath: directory.path, projectType: .spm, timeout: 90, noCache: noCache
            )
            let clock = DeadlineClock()
            return try await MutantExecutor(
                configuration: configuration, launcher: launcher, environment: .init(now: clock.now)
            ).execute(input)
        }
    }
}

extension MutantExecutorCoverageMapTests {
    @Test("Given sites reached in two and six seconds, when both mutants run, then their filtered limits are 11 and 27")
    func deadlineColdBaseline() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let launcher = CoverageLauncher(
            sitesByTest: ["S/a()": [fixture.site(9), fixture.site(9)], "S/b()": [fixture.site(40)], "S/c()": []],
            durations: ["S/a()": 2, "S/b()": 6, "S/c()": 40]
        )
        _ = try await fixture.execute(launcher: launcher)
        let probes = await launcher.probes
        #expect(probes.map(\.timeout) == [90, 90])
        #expect(probes.allSatisfy { $0.stopRule == nil })
        #expect(probes.allSatisfy { $0.additionalEnvironment["__SWIFT_MUTATION_TESTING_ACTIVE"] == "" })
        #expect(probes.filter { $0.arguments.first == "xctest" }.count == 1)
        #expect(probes.filter { $0.arguments.contains("--no-parallel") }.count == 1)
        let launches = await launcher.launches
        #expect(launches.map(\.selectedTests) == [["^CoreTests\\.S\\/a\\(\\)/"], ["^CoreTests\\.S\\/b\\(\\)/"]])
        #expect(launches.map(\.timeout) == [11, 27])
        #expect(launches.allSatisfy { $0.stopRule == .firstTestFailure })
        let cached = try await fixture.execute(launcher: launcher)
        #expect(cached.allSatisfy { $0.fromCache })
        #expect(await launcher.probes.count == 2)
        #expect(await launcher.launches.count == 2)
    }

    @Test(
        "Given a three-second test, when the factor comes from defaults, YAML or CLI, then it also applies with a saved plan"
    )
    func deadlineFactorPrecedence() async throws {
        for saved in [false, true] {
            let cases: [(String, [String], Double)] = [
                ("", [], 15), ("timeout-factor: 6", [], 21), ("timeout-factor: 6", ["--timeout-factor", "2.5"], 10.5),
            ]
            for (yaml, flags, expected) in cases {
                let fixture = try Fixture()
                defer { fixture.cleanUp() }
                var configuration = try fixture.resolve(yaml: yaml, flags: flags)
                if saved {
                    let plan = Plan(
                        formatVersion: Plan.formatVersion, toolVersion: "1",
                        project: Plan.Project(type: .spm, testTarget: nil),
                        scope: Plan.Scope(sourcesPath: "Sources", excludePatterns: [], operators: []),
                        files: [], mutants: []
                    )
                    let path = fixture.directory.appendingPathComponent("plan.json").path
                    try PlanStore().write(plan, to: path)
                    configuration = try configuration.applyingPlan(at: path).1
                }
                let launcher = CoverageLauncher(
                    sitesByTest: ["S/a()": [fixture.site(9), fixture.site(40)]], durations: ["S/a()": 3]
                )
                _ = try await fixture.execute(launcher: launcher, configuration: configuration)
                #expect(await launcher.launches.map(\.timeout) == [expected, expected])
            }
        }
    }

    @Test("Given zero overriding YAML, when the cold run times out, then coverage remains and limits are 180 and 90")
    func deadlineDisabled() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        let config = try fixture.resolve(yaml: "timeout-factor: 6", flags: ["--timeout-factor", "0"])
        let launcher = CoverageLauncher(
            sitesByTest: ["S/a()": [fixture.site(9), fixture.site(40)]], durations: ["S/a()": 3], hangs: true
        )
        let results = try await fixture.execute(launcher: launcher, configuration: config)
        #expect(results.map(\.status) == [.timeout, .timeout])
        #expect(await launcher.launches.map(\.timeout) == [180, 180, 90, 90])
        #expect(await launcher.launches.allSatisfy { $0.selectedTests == ["^CoreTests\\.S\\/a\\(\\)/"] })
        #expect(await launcher.probes.filter { $0.arguments.contains("--event-stream-version") }.count == 1)
    }

    @Test("Given no cache or outside reach, when launched, then unfiltered attempts retain the loaded limit")
    func deadlineUnmeasuredRuns() async throws {
        for disabled in [false, true] {
            let fixture = try Fixture()
            defer { fixture.cleanUp() }
            let launcher = CoverageLauncher(
                sitesByTest: ["S/a()": [fixture.site(9)]], outside: [fixture.site(40)], durations: ["S/a()": 2]
            )
            _ = try await fixture.execute(launcher: launcher, noCache: disabled)
            let requests = await launcher.launches
            #expect(requests.map(\.timeout) == (disabled ? [180, 180] : [11, 180]))
            #expect(requests.last?.selectedTests == [])
            if disabled {
                #expect(await launcher.probes.allSatisfy { !$0.arguments.contains("--event-stream-version") })
                #expect(requests.allSatisfy { $0.selectedTests.isEmpty })
            }
        }
    }

    @Test(
        "Given one passing probe, when the next fails again on original sources, then the baseline error stops the run"
    )
    func deadlinePartialProbeFailure() async throws {
        for code in [Int32(1), -1] {
            let fixture = try Fixture()
            defer { fixture.cleanUp() }
            let site = fixture.site(9)
            let launcher = DeadlineLauncher { request, _ in
                if request.arguments.first == "build" {
                    let products = request.workingDirectoryURL.appendingPathComponent(TestBundleInvocation.productsDirectory)
                    for name in ["CoreTests", "LaterTests"] {
                        try FileManager.default.createDirectory(
                            at: products.appendingPathComponent("\(name).xctest"), withIntermediateDirectories: true
                        )
                    }
                    return .init()
                }
                if request.arguments.contains(where: { $0.contains("LaterTests.xctest") }) {
                    return .init(code: code, output: DeadlineFixture.failure)
                }
                if request.arguments.first == "xctest" { return .init(code: 69) }
                return .init(output: """
                    {"kind":"event","payload":{"testID":"CoreTests.S/a()","kind":"testStarted","instant":{"absolute":1}}}
                    \(SupportDeclarations.reachedMarker) \(site)
                    {"kind":"event","payload":{"testID":"CoreTests.S/a()","kind":"testEnded","instant":{"absolute":3}}}
                    """)
            }
            let error: BaselineError = code == -1 ? .didNotFinish(seconds: 90) : .testsFailed(tests: ["a()"])
            await #expect(throws: error) { try await fixture.execute(launcher: launcher) }
            let requests = await launcher.requests
            #expect(requests.filter { $0.arguments.first == "build" }.count == 2)
            #expect(requests.allSatisfy { $0.activeID.isEmpty })
            #expect(requests.filter { $0.arguments.contains("--event-stream-version") && $0.arguments.contains {
                $0.contains("CoreTests.xctest")
            } }.count == 1)
        }
    }

    @Test("Given an empty library, when the probe reports 69 or zero tests, then it contributes neither reach nor time")
    func deadlineEmptyLibrary() async throws {
        for code in [Int32(69), 0] {
            let fixture = try Fixture()
            defer { fixture.cleanUp() }
            let bundle = fixture.directory.appendingPathComponent("\(TestBundleInvocation.productsDirectory)/CoreTests.xctest")
            try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
            let launcher = DeadlineLauncher { request, _ in
                guard request.arguments.first == "xctest" else { return .init() }
                return .init(code: code, output: """
                    Test Case '-[CoreTests.X testX]' started.
                    \(SupportDeclarations.reachedMarker) site
                    Test Case '-[CoreTests.X testX]' passed (2.000 seconds).
                    \(code == 0 ? "Executed 0 tests" : "")
                    """)
            }
            let probe = BaselineProbe(configuration: makeRunnerConfiguration(projectType: .spm), launcher: launcher)
            let result = try await probe.probeTestBundles(
                in: Sandbox(rootURL: fixture.directory), collectingCoverage: true
            )
            #expect(result.coverage?.isEmpty == true)
            #expect(result.baselineDurations.values.allSatisfy { $0.isEmpty })
            #expect(result.bundles.first?.libraries == [.swiftTesting])
        }
    }
}
