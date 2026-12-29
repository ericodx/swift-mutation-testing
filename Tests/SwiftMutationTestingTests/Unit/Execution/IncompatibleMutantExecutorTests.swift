import Foundation
import Testing

@testable import SwiftMutationTesting

@Suite("IncompatibleMutantExecutor")
struct IncompatibleMutantExecutorTests {
    @Test("Given 3 mutants with content, when execute called, then 3 results are returned in order")
    func executeReturnsAllResultsInOrder() async throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }

        let executor = makeIncompatibleMutantExecutor(in: dir, exitCode: 1)
        let pool = makeSimulatorPool()
        try await pool.setUp()

        let mutants = (0 ..< 3).map {
            makeMutantDescriptor(
                id: "m\($0)",
                originalText: "a + b",
                mutatedText: "a - b",
                operatorIdentifier: "binaryOperator",
                description: "Replace + with -",
                mutatedSourceContent: "let x = \($0)",
                sourceContentHash: "test-hash",
                fingerprint: "fingerprint"
            )
        }

        let results = try await executor.execute(
            mutants,
            configuration: makeRunnerConfiguration(projectPath: dir.path),
            pool: pool
        )

        #expect(results.count == 3)
        #expect(results.map(\.descriptor.id) == ["m0", "m1", "m2"])
    }

    @Test("Given mutant without content, when execute called, then returns unviable without building")
    func nilContentReturnsUnviable() async throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }

        let executor = makeIncompatibleMutantExecutor(in: dir, exitCode: 0)
        let pool = makeSimulatorPool()
        try await pool.setUp()

        let mutant = makeMutantDescriptor(
            id: "m0",
            originalText: "a + b",
            mutatedText: "a - b",
            operatorIdentifier: "binaryOperator",
            description: "Replace + with -",
            mutatedSourceContent: nil,
            sourceContentHash: "test-hash",
            fingerprint: "fingerprint"
        )

        let results = try await executor.execute(
            [mutant],
            configuration: makeRunnerConfiguration(projectPath: dir.path),
            pool: pool
        )

        #expect(results.first?.status == .unviable)
    }

    @Test("Given build failure, when execute called, then returns unviable")
    func buildFailureReturnsUnviable() async throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }

        let executor = makeIncompatibleMutantExecutor(in: dir, exitCode: 1)
        let pool = makeSimulatorPool()
        try await pool.setUp()

        let mutant = makeMutantDescriptor(
            id: "m0",
            originalText: "a + b",
            mutatedText: "a - b",
            operatorIdentifier: "binaryOperator",
            description: "Replace + with -",
            mutatedSourceContent: "let x = 1",
            sourceContentHash: "test-hash",
            fingerprint: "fingerprint"
        )

        let results = try await executor.execute(
            [mutant],
            configuration: makeRunnerConfiguration(projectPath: dir.path),
            pool: pool
        )

        #expect(results.first?.status == .unviable)
    }

    @Test("Given noCache, when a mutant is already cached, then it is retested rather than replayed")
    func noCacheStoreRetestsCachedMutant() async throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }

        let storePath = dir.appendingPathComponent("cache.json").path
        let pool = makeSimulatorPool()
        try await pool.setUp()
        let sourceFile = dir.appendingPathComponent("Foo.swift")
        try "let x = 0".write(to: sourceFile, atomically: true, encoding: .utf8)

        let mutant = makeMutantDescriptor(
            id: "m0",
            filePath: sourceFile.path,
            originalText: "a + b",
            mutatedText: "a - b",
            operatorIdentifier: "binaryOperator",
            description: "Replace + with -",
            mutatedSourceContent: "let x = 1",
            sourceContentHash: "test-hash",
            fingerprint: "fingerprint"
        )
        let configuration = makeRunnerConfiguration(projectPath: dir.path)

        let cached = try await execute(
            mutant, in: dir, storePath: storePath, noCache: false,
            launcher: MockProcessLauncher(exitCode: 1), configuration: configuration, pool: pool
        )
        #expect(cached.first?.status == .unviable)

        let fresh = try await execute(
            mutant, in: dir, storePath: storePath, noCache: true,
            launcher: MockProcessLauncher(exitCode: 0), configuration: configuration, pool: pool
        )

        #expect(fresh.first?.status == .survived)
    }

    private func execute(
        _ mutant: MutantDescriptor,
        in dir: URL,
        storePath: String,
        noCache: Bool,
        launcher: any ProcessLaunching,
        configuration: RunnerConfiguration,
        pool: SimulatorPool
    ) async throws -> [ExecutionResult] {
        let store = CacheStore(storePath: storePath, noCache: noCache)
        try await store.load()

        let executor = IncompatibleMutantExecutor(
            deps: ExecutionDeps(
                launcher: launcher,
                cacheStore: store,
                reporter: MockProgressReporter(),
                counter: MutationCounter(total: 1),
                killerTestFileResolver: KillerTestFileResolver(testFilePaths: [], projectPath: "/tmp")
            ),
            sandboxFactory: SandboxFactory()
        )

        let results = try await executor.execute([mutant], configuration: configuration, pool: pool)
        try await store.persist()
        return results
    }

    @Test("Given configuration with testTarget, when execute called, then testTarget is applied")
    func configurationWithTestTargetExecutesSuccessfully() async throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }

        let pool = makeSimulatorPool()
        try await pool.setUp()
        let config = makeRunnerConfiguration(projectPath: dir.path, testTarget: "AppTests")
        let executor = IncompatibleMutantExecutor(
            deps: makeExecutionDeps(
                launcher: MockProcessLauncher(exitCode: 1),
                cacheStorePath: dir.appendingPathComponent("cache.json").path
            ),
            sandboxFactory: SandboxFactory()
        )

        let mutant = makeMutantDescriptor(
            id: "m0",
            originalText: "a + b",
            mutatedText: "a - b",
            operatorIdentifier: "binaryOperator",
            description: "Replace + with -",
            mutatedSourceContent: "let x = 1",
            sourceContentHash: "test-hash",
            fingerprint: "fingerprint"
        )

        let results = try await executor.execute(
            [mutant],
            configuration: config,
            pool: pool
        )
        #expect(results.count == 1)
    }

    @Test("Given mutant already in cache, when execute called again with invalid path, then returns cached result")
    func cachedMutantReturnsCachedStatus() async throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }

        let cacheStore = CacheStore(storePath: dir.appendingPathComponent("cache.json").path)
        let pool = makeSimulatorPool()
        try await pool.setUp()

        let mutant = makeMutantDescriptor(
            id: "m0",
            originalText: "a + b",
            mutatedText: "a - b",
            operatorIdentifier: "binaryOperator",
            description: "Replace + with -",
            mutatedSourceContent: "let x = 1",
            sourceContentHash: "test-hash",
            fingerprint: "fingerprint"
        )

        let firstExecutor = IncompatibleMutantExecutor(
            deps: ExecutionDeps(
                launcher: MockProcessLauncher(exitCode: 1),
                cacheStore: cacheStore,
                reporter: MockProgressReporter(),
                counter: MutationCounter(total: 1),
                killerTestFileResolver: KillerTestFileResolver(testFilePaths: [], projectPath: "/tmp")
            ),
            sandboxFactory: SandboxFactory()
        )
        _ = try await firstExecutor.execute(
            [mutant],
            configuration: makeRunnerConfiguration(projectPath: dir.path),
            pool: pool
        )

        let secondExecutor = IncompatibleMutantExecutor(
            deps: ExecutionDeps(
                launcher: MockProcessLauncher(exitCode: 1),
                cacheStore: cacheStore,
                reporter: MockProgressReporter(),
                counter: MutationCounter(total: 1),
                killerTestFileResolver: KillerTestFileResolver(testFilePaths: [], projectPath: "/tmp")
            ),
            sandboxFactory: SandboxFactory()
        )
        let results = try await secondExecutor.execute(
            [mutant],
            configuration: makeRunnerConfiguration(projectPath: "/non/existent/path"),
            pool: pool
        )

        #expect(results.first?.status == .unviable)
    }

    @Test("Given launcher throws during test run, when execute called, then error is propagated")
    func launchThrowsPropagatesError() async throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }

        let executor = IncompatibleMutantExecutor(
            deps: makeExecutionDeps(
                launcher: MockProcessLauncher(exitCode: 0, throwsOnCapture: true),
                cacheStorePath: dir.appendingPathComponent("cache.json").path
            ),
            sandboxFactory: SandboxFactory()
        )
        let pool = makeSimulatorPool()
        try await pool.setUp()

        let mutant = makeMutantDescriptor(
            id: "m0",
            originalText: "a + b",
            mutatedText: "a - b",
            operatorIdentifier: "binaryOperator",
            description: "Replace + with -",
            mutatedSourceContent: "let x = 1",
            sourceContentHash: "test-hash",
            fingerprint: "fingerprint"
        )

        await #expect(throws: (any Error).self) {
            try await executor.execute(
                [mutant],
                configuration: makeRunnerConfiguration(projectPath: dir.path),
                pool: pool
            )
        }
    }

    @Test("Given SPM project type and exit code 0, when execute called, then mutant survived")
    func spmExitCodeZeroProducesSurvivedStatus() async throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }

        let sourceFile = dir.appendingPathComponent("Foo.swift")
        try "let x = true".write(to: sourceFile, atomically: true, encoding: .utf8)

        let executor = makeIncompatibleMutantExecutorSPM(in: dir, launcher: MockProcessLauncher(exitCode: 0))
        let pool = makeSimulatorPool()
        try await pool.setUp()

        let mutant = makeMutantDescriptor(
            id: "m0",
            filePath: sourceFile.path,
            originalText: "a + b",
            mutatedText: "a - b",
            operatorIdentifier: "binaryOperator",
            description: "Replace + with -",
            mutatedSourceContent: "let x = 1",
            sourceContentHash: "test-hash",
            fingerprint: "fingerprint"
        )

        let results = try await executor.execute(
            [mutant],
            configuration: makeRunnerConfiguration(projectPath: dir.path, projectType: .spm),
            pool: pool
        )

        #expect(results.first?.status == .survived)
    }

    @Test("Given SPM project type and mutant without content, when execute called, then it is unviable")
    func spmNilContentMutantIsUnviable() async throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }

        let sourceFile = dir.appendingPathComponent("Foo.swift")
        try "let x = true".write(to: sourceFile, atomically: true, encoding: .utf8)

        let executor = makeIncompatibleMutantExecutorSPM(in: dir, launcher: MockProcessLauncher(exitCode: 0))
        let pool = makeSimulatorPool()
        try await pool.setUp()

        let mutant = makeMutantDescriptor(
            id: "m0",
            filePath: sourceFile.path,
            originalText: "a + b",
            mutatedText: "a - b",
            operatorIdentifier: "binaryOperator",
            description: "Replace + with -",
            mutatedSourceContent: nil,
            sourceContentHash: "test-hash",
            fingerprint: "fingerprint"
        )

        let results = try await executor.execute(
            [mutant],
            configuration: makeRunnerConfiguration(projectPath: dir.path, projectType: .spm),
            pool: pool
        )

        #expect(results.count == 1)
        #expect(results.first?.status == .unviable)
    }

    @Test("Given SPM project type and both a content-less and a viable mutant, when execute called, then both report")
    func spmNilContentMutantDoesNotBlockViableOne() async throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }

        let sourceFile = dir.appendingPathComponent("Foo.swift")
        try "let x = true".write(to: sourceFile, atomically: true, encoding: .utf8)

        let executor = makeIncompatibleMutantExecutorSPM(in: dir, launcher: MockProcessLauncher(exitCode: 0))
        let pool = makeSimulatorPool()
        try await pool.setUp()

        let withoutContent = makeMutantDescriptor(
            id: "m0",
            filePath: sourceFile.path,
            originalText: "a + b",
            mutatedText: "a - b",
            operatorIdentifier: "binaryOperator",
            description: "Replace + with -",
            mutatedSourceContent: nil,
            sourceContentHash: "test-hash",
            fingerprint: "fingerprint"
        )
        let withContent = makeMutantDescriptor(
            id: "m1",
            filePath: sourceFile.path,
            originalText: "a + b",
            mutatedText: "a * b",
            operatorIdentifier: "binaryOperator",
            description: "Replace + with *",
            mutatedSourceContent: "let x = 1",
            sourceContentHash: "test-hash",
            fingerprint: "fingerprint"
        )

        let results = try await executor.execute(
            [withoutContent, withContent],
            configuration: makeRunnerConfiguration(projectPath: dir.path, projectType: .spm),
            pool: pool
        )

        #expect(results.count == 2)
        #expect(results.first(where: { $0.descriptor.id == "m0" })?.status == .unviable)
        #expect(results.first(where: { $0.descriptor.id == "m1" })?.status == .survived)
    }

    @Test("Given keep-logs, when a mutant is unviable, then the failing build's output is written")
    func unviableMutantWritesItsBuildOutput() async throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }

        let sourceFile = dir.appendingPathComponent("Foo.swift")
        try "let x = true".write(to: sourceFile, atomically: true, encoding: .utf8)
        let logs = dir.appendingPathComponent("logs")

        let executor = makeIncompatibleMutantExecutorSPM(
            in: dir,
            launcher: MockProcessLauncher(exitCode: 1, output: "error: cannot convert value of type")
        )
        let pool = makeSimulatorPool()
        try await pool.setUp()

        let results = try await executor.execute(
            [makeMutantDescriptor(id: "m0", filePath: sourceFile.path, mutatedSourceContent: "let x = 1")],
            configuration: makeRunnerConfiguration(
                projectPath: dir.path, projectType: .spm, keepLogsPath: logs.path
            ),
            pool: pool
        )

        #expect(results.first?.status == .unviable)

        let log = try String(contentsOf: logs.appendingPathComponent("m0.log"), encoding: .utf8)
        #expect(log.contains("Unviable"))
        #expect(log.contains("error: cannot convert value of type"))
    }

    @Test("Given keep-logs and a mutation that could not be applied, when execute called, then the log says so")
    func unappliedMutationSaysSoInTheLog() async throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }

        let logs = dir.appendingPathComponent("logs")
        let executor = makeIncompatibleMutantExecutorSPM(in: dir, launcher: MockProcessLauncher(exitCode: 0))
        let pool = makeSimulatorPool()
        try await pool.setUp()

        _ = try await executor.execute(
            [makeMutantDescriptor(id: "m0", mutatedSourceContent: nil)],
            configuration: makeRunnerConfiguration(
                projectPath: dir.path, projectType: .spm, keepLogsPath: logs.path
            ),
            pool: pool
        )

        let log = try String(contentsOf: logs.appendingPathComponent("m0.log"), encoding: .utf8)
        #expect(log.contains("could not be applied"))
    }

    @Test("Given SPM project type and exit code 1 with failure output, when execute called, then mutant is killed")
    func spmExitCodeOneWithFailureOutputProducesKilledStatus() async throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }

        let sourceFile = dir.appendingPathComponent("Foo.swift")
        try "let x = true".write(to: sourceFile, atomically: true, encoding: .utf8)

        let output = #"Test "myTest" failed after 0.001 seconds."#
        let executor = makeIncompatibleMutantExecutorSPM(
            in: dir, launcher: SPMBuildSuccessTestFailureMock(failureOutput: output))
        let pool = makeSimulatorPool()
        try await pool.setUp()

        let mutant = makeMutantDescriptor(
            id: "m0",
            filePath: sourceFile.path,
            originalText: "a + b",
            mutatedText: "a - b",
            operatorIdentifier: "binaryOperator",
            description: "Replace + with -",
            mutatedSourceContent: "let x = 1",
            sourceContentHash: "test-hash",
            fingerprint: "fingerprint"
        )

        let results = try await executor.execute(
            [mutant],
            configuration: makeRunnerConfiguration(projectPath: dir.path, projectType: .spm),
            pool: pool
        )

        #expect(results.first?.status == .killed(by: "myTest"))
    }

    @Test("Given SPM project type and initial build failure, when execute called, then all viable mutants are unviable")
    func spmInitialBuildFailureMarksAllUnviable() async throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }

        let sourceFile = dir.appendingPathComponent("Foo.swift")
        try "let x = true".write(to: sourceFile, atomically: true, encoding: .utf8)

        let executor = makeIncompatibleMutantExecutorSPM(in: dir, launcher: MockProcessLauncher(exitCode: 1))
        let pool = makeSimulatorPool()
        try await pool.setUp()

        let mutants = [
            makeMutantDescriptor(
                id: "m0",
                filePath: sourceFile.path,
                originalText: "a + b",
                mutatedText: "a - b",
                operatorIdentifier: "binaryOperator",
                description: "Replace + with -",
                mutatedSourceContent: "let x = false",
                sourceContentHash: "test-hash",
                fingerprint: "fingerprint"
            ),
            makeMutantDescriptor(
                id: "m1",
                filePath: sourceFile.path,
                originalText: "a + b",
                mutatedText: "a - b",
                operatorIdentifier: "binaryOperator",
                description: "Replace + with -",
                mutatedSourceContent: "let x = 0",
                sourceContentHash: "test-hash",
                fingerprint: "fingerprint"
            ),
        ]

        let results = try await executor.execute(
            mutants,
            configuration: makeRunnerConfiguration(projectPath: dir.path, projectType: .spm),
            pool: pool
        )

        #expect(results.count == 2)
        #expect(results.allSatisfy { $0.status == .unviable })
    }

    @Test("Given SPM project type with testTarget, when execute called, then filter is applied")
    func spmTestTargetFilterIsApplied() async throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }

        let sourceFile = dir.appendingPathComponent("Foo.swift")
        try "let x = true".write(to: sourceFile, atomically: true, encoding: .utf8)

        let output = #"Test "myTest" failed after 0.001 seconds."#
        let executor = makeIncompatibleMutantExecutorSPM(
            in: dir, launcher: SPMBuildSuccessTestFailureMock(failureOutput: output))
        let pool = makeSimulatorPool()
        try await pool.setUp()

        let config = makeRunnerConfiguration(
            projectPath: dir.path,
            projectType: .spm,
            testTarget: "FooTests"
        )

        let mutant = makeMutantDescriptor(
            id: "m0",
            filePath: sourceFile.path,
            originalText: "a + b",
            mutatedText: "a - b",
            operatorIdentifier: "binaryOperator",
            description: "Replace + with -",
            mutatedSourceContent: "let x = 1",
            sourceContentHash: "test-hash",
            fingerprint: "fingerprint"
        )

        let results = try await executor.execute(
            [mutant],
            configuration: config,
            pool: pool
        )

        #expect(results.count == 1)
    }

    @Test("Given SPM project type and per-mutant build failure, when execute called, then mutant is unviable")
    func spmPerMutantBuildFailureReturnsUnviable() async throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }

        let sourceFile = dir.appendingPathComponent("Foo.swift")
        try "let x = true".write(to: sourceFile, atomically: true, encoding: .utf8)

        let executor = makeIncompatibleMutantExecutorSPM(
            in: dir, launcher: SPMInitialBuildSuccessThenFailMock())
        let pool = makeSimulatorPool()
        try await pool.setUp()

        let mutant = makeMutantDescriptor(
            id: "m0",
            filePath: sourceFile.path,
            originalText: "a + b",
            mutatedText: "a - b",
            operatorIdentifier: "binaryOperator",
            description: "Replace + with -",
            mutatedSourceContent: "let x = INVALID",
            sourceContentHash: "test-hash",
            fingerprint: "fingerprint"
        )

        let results = try await executor.execute(
            [mutant],
            configuration: makeRunnerConfiguration(projectPath: dir.path, projectType: .spm),
            pool: pool
        )

        #expect(results.first?.status == .unviable)
    }

    @Test("Given an Xcode mutant, when run, then the build and the test are separate commands with their own timeouts")
    func xcodeRunSplitsBuildAndTestWithSeparateTimeouts() async throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }

        let sourceFile = dir.appendingPathComponent("Foo.swift")
        try "let x = 1".write(to: sourceFile, atomically: true, encoding: .utf8)

        let pool = makeSimulatorPool()
        try await pool.setUp()

        let launcher = RecordingProcessLauncher(responses: [(0, ""), (0, "")])
        let configuration = makeRunnerConfiguration(
            projectPath: dir.path, timeout: 30, buildTimeout: 240
        )

        let mutant = makeMutantDescriptor(
            id: "m0",
            filePath: sourceFile.path,
            originalText: "1",
            mutatedText: "2",
            operatorIdentifier: "ArithmeticOperatorReplacement",
            description: "1 → 2",
            isSchematizable: false,
            mutatedSourceContent: "let x = 2"
        )

        _ = try await IncompatibleMutantExecutor(
            deps: makeExecutionDeps(
                launcher: launcher,
                cacheStorePath: dir.appendingPathComponent("cache.json").path
            ),
            sandboxFactory: SandboxFactory()
        ).execute([mutant], configuration: configuration, pool: pool)

        let build = await launcher.recorded(commandStartingWith: "build-for-testing")
        let test = await launcher.recorded(commandStartingWith: "test-without-building")

        #expect(build?.timeout == 240)
        #expect(test?.timeout == 30)
        #expect(await launcher.requests.allSatisfy { $0.arguments.first != "test" })
    }

    @Test("Given the Xcode build times out, when run, then the run stops and the test is never launched")
    func xcodeBuildTimeoutStopsTheRun() async throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }

        let sourceFile = dir.appendingPathComponent("Foo.swift")
        try "let x = 1".write(to: sourceFile, atomically: true, encoding: .utf8)

        let pool = makeSimulatorPool()
        try await pool.setUp()

        let launcher = RecordingProcessLauncher(
            responses: [(SPMResultParser.timedOutExitCode, "")]
        )

        let mutant = makeMutantDescriptor(
            id: "m0",
            filePath: sourceFile.path,
            originalText: "1",
            mutatedText: "2",
            operatorIdentifier: "ArithmeticOperatorReplacement",
            description: "1 → 2",
            isSchematizable: false,
            mutatedSourceContent: "let x = 2"
        )

        await #expect(throws: BuildError.timedOut(seconds: 0, output: "")) {
            _ = try await IncompatibleMutantExecutor(
                deps: makeExecutionDeps(
                    launcher: launcher,
                    cacheStorePath: dir.appendingPathComponent("cache.json").path
                ),
                sandboxFactory: SandboxFactory()
            ).execute([mutant], configuration: makeRunnerConfiguration(projectPath: dir.path), pool: pool)
        }

        #expect(await launcher.recorded(commandStartingWith: "test-without-building") == nil)
    }

    @Test("Given the warm Xcode build succeeds but a mutant's build times out, when run, then the run stops")
    func xcodePerMutantBuildTimeoutStopsTheRun() async throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }

        let sourceFile = dir.appendingPathComponent("Foo.swift")
        try "let x = 1".write(to: sourceFile, atomically: true, encoding: .utf8)

        let pool = makeSimulatorPool()
        try await pool.setUp()

        let launcher = RecordingProcessLauncher(
            responses: [(0, ""), (SPMResultParser.timedOutExitCode, "")]
        )

        let mutant = makeMutantDescriptor(
            id: "m0",
            filePath: sourceFile.path,
            originalText: "1",
            mutatedText: "2",
            operatorIdentifier: "ArithmeticOperatorReplacement",
            description: "1 → 2",
            isSchematizable: false,
            mutatedSourceContent: "let x = 2"
        )

        let deps = makeExecutionDeps(
            launcher: launcher,
            cacheStorePath: dir.appendingPathComponent("cache.json").path
        )

        await #expect(throws: BuildError.timedOut(seconds: 0, output: "")) {
            _ = try await IncompatibleMutantExecutor(deps: deps, sandboxFactory: SandboxFactory())
                .execute([mutant], configuration: makeRunnerConfiguration(projectPath: dir.path), pool: pool)
        }

        #expect(await launcher.recorded(commandStartingWith: "test-without-building") == nil)
        #expect(await deps.cacheStore.result(for: MutantCacheKey.make(for: mutant)) == nil)
    }

    @Test("Given an SPM build that times out, when execute called, then the run stops and nothing is cached")
    func spmBuildTimeoutStopsTheRun() async throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }

        let sourceFile = dir.appendingPathComponent("Foo.swift")
        try "let x = 1".write(to: sourceFile, atomically: true, encoding: .utf8)

        let pool = makeSimulatorPool()
        try await pool.setUp()

        let deps = makeExecutionDeps(
            launcher: MockProcessLauncher(exitCode: SPMResultParser.timedOutExitCode),
            cacheStorePath: dir.appendingPathComponent("cache.json").path
        )

        let mutant = makeMutantDescriptor(
            id: "m0",
            filePath: sourceFile.path,
            originalText: "1",
            mutatedText: "2",
            operatorIdentifier: "ArithmeticOperatorReplacement",
            description: "1 → 2",
            isSchematizable: false,
            mutatedSourceContent: "let x = 2"
        )

        await #expect(throws: BuildError.timedOut(seconds: 0, output: "")) {
            _ = try await IncompatibleMutantExecutor(deps: deps, sandboxFactory: SandboxFactory())
                .execute(
                    [mutant],
                    configuration: makeRunnerConfiguration(projectPath: dir.path, projectType: .spm),
                    pool: pool
                )
        }

        #expect(await deps.cacheStore.result(for: MutantCacheKey.make(for: mutant)) == nil)
    }

    @Test(
        "Given SPM incompatible mutants, when execute called, then builds use the build timeout and tests use the test timeout"
    )
    func spmIncompatibleBuildsUseBuildTimeout() async throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }

        let sourceFile = dir.appendingPathComponent("Foo.swift")
        try "let x = 1".write(to: sourceFile, atomically: true, encoding: .utf8)

        let pool = makeSimulatorPool()
        try await pool.setUp()

        let launcher = RecordingProcessLauncher(responses: [(0, "")])
        let mutant = makeMutantDescriptor(
            id: "m0",
            filePath: sourceFile.path,
            originalText: "1",
            mutatedText: "2",
            operatorIdentifier: "ArithmeticOperatorReplacement",
            description: "1 → 2",
            isSchematizable: false,
            mutatedSourceContent: "let x = 2"
        )

        _ = try await IncompatibleMutantExecutor(
            deps: makeExecutionDeps(
                launcher: launcher,
                cacheStorePath: dir.appendingPathComponent("cache.json").path
            ),
            sandboxFactory: SandboxFactory()
        ).execute(
            [mutant],
            configuration: makeRunnerConfiguration(
                projectPath: dir.path, projectType: .spm, timeout: 30, buildTimeout: 240
            ),
            pool: pool
        )

        let buildTimeouts = await launcher.timeouts(forCommandStartingWith: "build")
        let testTimeouts = await launcher.timeouts(forCommandStartingWith: "test")

        #expect(buildTimeouts.count >= 2)
        #expect(buildTimeouts.allSatisfy { $0 == 240 })
        #expect(!testTimeouts.isEmpty)
        #expect(testTimeouts.allSatisfy { $0 == 30 })
    }

    @Test(
        "Given the shared build succeeds but a per-mutant build times out, then the run stops and nothing is cached"
    )
    func perMutantBuildTimeoutStopsTheRun() async throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }

        let sourceFile = dir.appendingPathComponent("Foo.swift")
        try "let x = 1".write(to: sourceFile, atomically: true, encoding: .utf8)

        let pool = makeSimulatorPool()
        try await pool.setUp()

        let deps = makeExecutionDeps(
            launcher: SPMPerMutantBuildTimeoutMock(),
            cacheStorePath: dir.appendingPathComponent("cache.json").path
        )

        let mutant = makeMutantDescriptor(
            id: "m0",
            filePath: sourceFile.path,
            originalText: "1",
            mutatedText: "2",
            operatorIdentifier: "ArithmeticOperatorReplacement",
            description: "1 → 2",
            isSchematizable: false,
            mutatedSourceContent: "let x = 2"
        )

        await #expect(throws: BuildError.timedOut(seconds: 0, output: "")) {
            _ = try await IncompatibleMutantExecutor(deps: deps, sandboxFactory: SandboxFactory())
                .execute(
                    [mutant],
                    configuration: makeRunnerConfiguration(projectPath: dir.path, projectType: .spm),
                    pool: pool
                )
        }

        #expect(await deps.cacheStore.result(for: MutantCacheKey.make(for: mutant)) == nil)
    }

    @Test("Given a testTarget and a build that succeeds, when run, then only-testing is applied to the test command")
    func xcodeTestTargetIsAppliedToTheTestCommand() async throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }

        let sourceFile = dir.appendingPathComponent("Foo.swift")
        try "let x = 1".write(to: sourceFile, atomically: true, encoding: .utf8)

        let pool = makeSimulatorPool()
        try await pool.setUp()

        let launcher = RecordingProcessLauncher(responses: [(0, ""), (0, "")])
        let mutant = makeMutantDescriptor(
            id: "m0",
            filePath: sourceFile.path,
            originalText: "1",
            mutatedText: "2",
            operatorIdentifier: "ArithmeticOperatorReplacement",
            description: "1 → 2",
            isSchematizable: false,
            mutatedSourceContent: "let x = 2"
        )

        _ = try await IncompatibleMutantExecutor(
            deps: makeExecutionDeps(
                launcher: launcher,
                cacheStorePath: dir.appendingPathComponent("cache.json").path
            ),
            sandboxFactory: SandboxFactory()
        ).execute(
            [mutant],
            configuration: makeRunnerConfiguration(projectPath: dir.path, testTarget: "AppTests"),
            pool: pool
        )

        let build = await launcher.recorded(commandStartingWith: "build-for-testing")
        let test = await launcher.recorded(commandStartingWith: "test-without-building")

        #expect(test?.arguments.contains("-only-testing") == true)
        #expect(test?.arguments.contains("AppTests") == true)
        #expect(build?.arguments.contains("-only-testing") == false)
    }

    @Test("Given four workers and four incompatible mutants, when executed, then two warm sandboxes share the work")
    func incompatibleMutantsAreSpreadOverWarmSandboxes() async throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }
        try "let x = 1".write(to: dir.appendingPathComponent("Foo.swift"), atomically: true, encoding: .utf8)

        let launcher = WarmSandboxLauncher(warmBuildsEndTogether: true, testRunsStartTogether: true)
        let executor = makeIncompatibleMutantExecutorSPM(in: dir, launcher: launcher)
        let pool = makeSimulatorPool()
        try await pool.setUp()

        let results = try await executor.execute(
            fourIncompatibleMutants(in: dir),
            configuration: makeRunnerConfiguration(projectPath: dir.path, projectType: .spm, concurrency: 4),
            pool: pool
        )

        #expect(results.map(\.descriptor.id) == ["m0", "m1", "m2", "m3"])
        #expect(results.allSatisfy { $0.status == .survived })
        #expect(await launcher.buildRoots.count == 2)
        #expect(await launcher.maxInFlightBuilds == 2)
        #expect(await launcher.testRunsByRoot.count == 2)
        #expect(await launcher.testRunsByRoot.values.reduce(0, +) == 4)
    }

    @Test("Given a warm sandbox whose build fails, when executed, then the others carry all the mutants")
    func aWarmSandboxThatFailsToBuildIsLeftOut() async throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }
        try "let x = 1".write(to: dir.appendingPathComponent("Foo.swift"), atomically: true, encoding: .utf8)

        let launcher = WarmSandboxLauncher(failsWarmBuildsAfterTheFirstRoot: true)
        let executor = makeIncompatibleMutantExecutorSPM(in: dir, launcher: launcher)
        let pool = makeSimulatorPool()
        try await pool.setUp()

        let results = try await executor.execute(
            fourIncompatibleMutants(in: dir),
            configuration: makeRunnerConfiguration(projectPath: dir.path, projectType: .spm, concurrency: 4),
            pool: pool
        )

        #expect(results.map(\.status) == [.survived, .survived, .survived, .survived])
        #expect(await launcher.testRunsByRoot.count == 1)
        #expect(await launcher.testRunsByRoot.values.first == 4)
    }

    @Test("Given every warm sandbox fails to build, when executed, then every mutant is unviable")
    func whenNoWarmSandboxBuildsEveryMutantIsUnviable() async throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }
        try "let x = 1".write(to: dir.appendingPathComponent("Foo.swift"), atomically: true, encoding: .utf8)

        let launcher = WarmSandboxLauncher(failsEveryBuild: true)
        let executor = makeIncompatibleMutantExecutorSPM(in: dir, launcher: launcher)
        let pool = makeSimulatorPool()
        try await pool.setUp()

        let results = try await executor.execute(
            fourIncompatibleMutants(in: dir),
            configuration: makeRunnerConfiguration(projectPath: dir.path, projectType: .spm, concurrency: 4),
            pool: pool
        )

        #expect(results.map(\.status) == [.unviable, .unviable, .unviable, .unviable])
        #expect(await launcher.testRunsByRoot.isEmpty)
    }

    @Test("Given a sandbox to reuse and four workers, when executed, then it is the first warm sandbox and survives")
    func aReusedSandboxIsTheFirstWarmSandbox() async throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }
        try "let x = 1".write(to: dir.appendingPathComponent("Foo.swift"), atomically: true, encoding: .utf8)
        let reused = try await SandboxFactory().createClean(projectPath: dir.path)
        defer { try? reused.cleanup() }

        let launcher = WarmSandboxLauncher(warmBuildsEndTogether: true, testRunsStartTogether: true)
        let executor = makeIncompatibleMutantExecutorSPM(in: dir, launcher: launcher)
        let pool = makeSimulatorPool()
        try await pool.setUp()

        let results = try await executor.execute(
            fourIncompatibleMutants(in: dir),
            configuration: makeRunnerConfiguration(projectPath: dir.path, projectType: .spm, concurrency: 4),
            pool: pool,
            reusing: reused
        )

        #expect(results.allSatisfy { $0.status == .survived })
        #expect(await launcher.buildRoots.count == 2)
        #expect(await launcher.buildRoots.contains(reused.rootURL.path))
        #expect(await launcher.testRunsByRoot.count == 2)
        #expect(await launcher.testRunsByRoot.values.reduce(0, +) == 4)
        #expect(FileManager.default.fileExists(atPath: reused.rootURL.path))
        let fooIsLink =
            try reused.rootURL.appendingPathComponent("Foo.swift")
            .resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink
        #expect(fooIsLink == true)
    }

    private func fourIncompatibleMutants(in dir: URL) -> [MutantDescriptor] {
        (0 ..< 4).map {
            makeMutantDescriptor(
                id: "m\($0)",
                filePath: dir.appendingPathComponent("Foo.swift").path,
                utf8Offset: $0,
                mutatedSourceContent: "let x = \($0 + 10)",
                sourceContentHash: "test-hash",
                fingerprint: "fingerprint"
            )
        }
    }

    @Test(
        "Given a project container, when an incompatible mutant is built and tested, then both calls name the project")
    func incompatibleBuildsUseTheContainer() async throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }
        let sourceFile = dir.appendingPathComponent("Foo.swift")
        try "let x = 1".write(to: sourceFile, atomically: true, encoding: .utf8)
        let pool = makeSimulatorPool()
        try await pool.setUp()
        let launcher = RecordingProcessLauncher(responses: [(0, ""), (0, "")])
        var configuration = makeRunnerConfiguration(projectPath: dir.path)
        configuration.build.xcodeContainer = .project("Core/Core.xcodeproj")
        let mutant = makeMutantDescriptor(
            id: "m0", filePath: sourceFile.path, originalText: "1", mutatedText: "2",
            operatorIdentifier: "ArithmeticOperatorReplacement", description: "1 → 2", isSchematizable: false,
            mutatedSourceContent: "let x = 2"
        )

        _ = try await IncompatibleMutantExecutor(
            deps: makeExecutionDeps(launcher: launcher, cacheStorePath: dir.appendingPathComponent("cache.json").path),
            sandboxFactory: SandboxFactory()
        ).execute([mutant], configuration: configuration, pool: pool)

        let build = try #require(await launcher.recorded(commandStartingWith: "build-for-testing"))
        let test = try #require(await launcher.recorded(commandStartingWith: "test-without-building"))
        #expect(build.arguments.suffix(2) == ["-project", "Core/Core.xcodeproj"])
        #expect(test.arguments.suffix(2) == ["-project", "Core/Core.xcodeproj"])
    }
}
