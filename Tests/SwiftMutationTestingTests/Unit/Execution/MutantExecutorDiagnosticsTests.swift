import Foundation
import Testing

@testable import SwiftMutationTesting

@Suite("MutantExecutor — diagnostics")
struct MutantExecutorDiagnosticsTests {
    @Test(
        "Given quiet and diagnostics options, when the reporter is chosen, then it is the matching one",
        arguments: [
            (false, nil, "ConsoleProgressReporter"),
            (true, nil, "SilentProgressReporter"),
            (true, DiagnosticsStyle.xcode, "DiagnosticsProgressReporter"),
            (false, DiagnosticsStyle.xcode, "CompositeProgressReporter"),
        ] as [(Bool, DiagnosticsStyle?, String)]
    )
    func theReporterFollowsTheOptions(quiet: Bool, diagnostics: DiagnosticsStyle?, kind: String) {
        let reporting = RunnerConfiguration.ReportingOptions(quiet: quiet, diagnostics: diagnostics)

        let reporter = MutantExecutor.progressReporter(for: reporting)

        #expect(String(describing: type(of: reporter)) == kind)
        if let composite = reporter as? CompositeProgressReporter {
            let kinds = composite.reporters.map { String(describing: type(of: $0)) }
            #expect(kinds == ["ConsoleProgressReporter", "DiagnosticsProgressReporter"])
        }
    }

    @Test("Given every verdict cached and quiet Xcode diagnostics, when executed, then the survivors are still printed")
    func cachedVerdictsStillProduceDiagnostics() async throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }
        let file = dir.appendingPathComponent("Sources/Foo.swift").path
        let mutants = (0 ..< 2).map { index in
            makeMutantDescriptor(
                id: "m\(index)", filePath: file, line: index + 1, column: 5, originalText: "true", mutatedText: "false",
                operatorIdentifier: "BooleanLiteralReplacement", replacementKind: .booleanLiteral,
                description: "true → false", isSchematizable: true, mutatedSourceContent: "let x = false",
                sourceContentHash: "hash-\(index)"
            )
        }
        let cacheDir = dir.appendingPathComponent(CacheStore.directoryName)
        try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        let cacheStore = CacheStore(storePath: cacheDir.appendingPathComponent("results.json").path)
        await cacheStore.store(status: .killed(by: "T"), for: MutantCacheKey.make(for: mutants[0]))
        await cacheStore.store(status: .survived, for: MutantCacheKey.make(for: mutants[1]))
        try await cacheStore.persist()
        try await cacheStore.persistMetadata(
            CacheStore.CacheMetadata(
                testFileHashes: [:],
                testSelection: CacheTestSelection(makeRunnerConfiguration(projectPath: dir.path).build)
            )
        )
        let executor = MutantExecutor(
            configuration: makeRunnerConfiguration(projectPath: dir.path, quiet: true, diagnostics: .xcode),
            launcher: MockProcessLauncher(exitCode: 1)
        )

        let output = await captureOutput {
            _ = try? await executor.execute(makeRunnerInput(projectPath: dir.path, mutants: mutants))
        }

        #expect(output == "\(file):2:5: warning: Mutant survived [BooleanLiteralReplacement]: true → false\n")
    }
}
