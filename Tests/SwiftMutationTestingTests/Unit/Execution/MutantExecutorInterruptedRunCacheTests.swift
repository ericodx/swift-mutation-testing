import Foundation
import Testing

@testable import SwiftMutationTesting

@Suite("MutantExecutor — a run stopped before it ends")
struct MutantExecutorInterruptedRunCacheTests {
    @Test("Given a test file changed and the run stops early, when the next run starts, then no stale verdict returns")
    func aChangedTestFileStillInvalidatesAfterAStoppedRun() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        try await fixture.storeFirstRun(target: nil)
        try "@Suite struct S { @Test func b() {} }".write(to: fixture.testFile, atomically: true, encoding: .utf8)

        try await fixture.stopASecondRun(target: nil)

        #expect(try await fixture.verdictsANextRunWouldReuse(target: nil) == [nil, nil])
    }

    @Test("Given another test target and the run stops early, when the next run starts, then no stale verdict returns")
    func anotherTargetStillDiscardsAfterAStoppedRun() async throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }
        try await fixture.storeFirstRun(target: "UnitTests")

        try await fixture.stopASecondRun(target: "EndToEndTests")

        #expect(try await fixture.verdictsANextRunWouldReuse(target: "EndToEndTests") == [nil, nil])
    }

    // MARK: - Fixture

    private struct Fixture {
        let directory: URL
        let testFile: URL
        let mutants: [MutantDescriptor]

        init() throws {
            directory = try FileHelpers.makeTemporaryDirectory()
            testFile = directory.appendingPathComponent("Tests/CoreTests/STests.swift")
            try FileManager.default.createDirectory(
                at: testFile.deletingLastPathComponent(), withIntermediateDirectories: true
            )
            try "@Suite struct S { @Test func a() {} }".write(to: testFile, atomically: true, encoding: .utf8)
            mutants = ["let x = false", "let y = false"].enumerated().map { index, content in
                makeMutantDescriptor(
                    id: "m\(index)", originalText: "true", mutatedText: "false",
                    operatorIdentifier: "BooleanLiteralReplacement", replacementKind: .booleanLiteral,
                    isSchematizable: true, mutatedSourceContent: content, sourceContentHash: "hash-\(index)"
                )
            }
        }

        var storePath: String {
            directory.appendingPathComponent(CacheStore.directoryName).appendingPathComponent("results.json").path
        }

        func cleanUp() {
            FileHelpers.cleanup(directory)
        }

        func configuration(target: String?) -> RunnerConfiguration {
            makeRunnerConfiguration(projectPath: directory.path, testTarget: target)
        }

        func storeFirstRun(target: String?) async throws {
            try FileManager.default.createDirectory(
                atPath: URL(fileURLWithPath: storePath).deletingLastPathComponent().path,
                withIntermediateDirectories: true
            )
            let store = CacheStore(storePath: storePath)
            await store.store(status: .survived, for: MutantCacheKey.make(for: mutants[0]))
            await store.store(
                status: .killed(by: "S/a()"), for: MutantCacheKey.make(for: mutants[1]),
                killerTestFile: "Tests/CoreTests/STests.swift"
            )
            try await store.persist()
            try await store.persistMetadata(
                CacheStore.CacheMetadata(
                    testFileHashes: TestFilesHasher().snapshot(projectPath: directory.path).hashes,
                    testSelection: CacheTestSelection(configuration(target: target).build)
                )
            )
        }

        func stopASecondRun(target: String?) async throws {
            let executor = MutantExecutor(
                configuration: configuration(target: target), launcher: MockProcessLauncher(exitCode: 1)
            )
            await #expect(throws: (any Error).self) {
                try await executor.execute(makeRunnerInput(projectPath: directory.path, mutants: mutants))
            }
        }

        func verdictsANextRunWouldReuse(target: String?) async throws -> [ExecutionStatus?] {
            let store = CacheStore(storePath: storePath)
            try await store.load()
            _ = try await store.discard(unlessMadeWith: CacheTestSelection(configuration(target: target).build))
            let diff = try await store.changedTestFiles(
                current: TestFilesHasher().snapshot(projectPath: directory.path).hashes
            )
            await store.invalidate(diff: diff)
            var verdicts: [ExecutionStatus?] = []
            for mutant in mutants {
                verdicts.append(await store.result(for: MutantCacheKey.make(for: mutant)))
            }
            return verdicts
        }
    }
}
