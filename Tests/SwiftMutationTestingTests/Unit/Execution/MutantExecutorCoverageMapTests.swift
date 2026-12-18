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

        func execute(
            launcher: CoverageLauncher, noCache: Bool = false, only ids: Set<String> = ["m0", "m1"],
            adding extra: [MutantDescriptor] = []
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
            let configuration = makeRunnerConfiguration(
                projectPath: directory.path, projectType: .spm, noCache: noCache
            )
            return try await MutantExecutor(configuration: configuration, launcher: launcher).execute(input)
        }
    }
}
