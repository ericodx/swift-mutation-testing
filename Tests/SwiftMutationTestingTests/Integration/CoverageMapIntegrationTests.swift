import Foundation
import Testing

@testable import SwiftMutationTesting

@Suite(.tags(.integration), .serialized, .notInsideAMutationRun)
struct CoverageMapIntegrationTests {

    @Test(
        "Given a package, when its baseline is collected, then every site is reached by the same tests on every platform",
        arguments: [
            (
                "CalcLibrary",
                [
                    "Calculator.swift:60": ["CalcLibraryTests.CalcLibraryTests/testAdd"],
                    "Calculator.swift:115": ["CalcLibraryTests.CalcLibraryTests/testSubtract"],
                    "Calculator.swift:163": ["CalcLibraryTests.CalcLibraryTests/testIsPositive"],
                    "Validator.swift:60": ["CalcLibraryTests.CalcLibraryTests/testIsInRange"],
                ]
            ),
            (
                "CalcModules",
                [
                    "Adder.swift:90": ["CoreATests.AdderTests/adds()"],
                    "Adder.swift:145": ["CoreATests.AdderTests/positive()"],
                    "Multiplier.swift:100": ["CoreBTests.MultiplierTests/multiplies()"],
                    "Multiplier.swift:151": ["CoreBTests.MultiplierTests/even()"],
                ]
            ),
        ]
    )
    func theMapIsTheSameOnEveryPlatform(fixtureName: String, expected: [String: [String]]) async throws {
        let fixture = try FixtureCopy.make(fixtureName)
        defer { fixture.remove() }
        let fixtureURL = fixture.url
        let configuration = makeRunnerConfiguration(
            projectPath: fixtureURL.path, projectType: .spm, timeout: 60, buildTimeout: 120, noCache: false
        )
        let input = try await DiscoveryPipeline().run(
            input: DiscoveryInput(
                projectPath: fixtureURL.path, projectType: .spm, timeout: 60, concurrency: 1, noCache: false,
                sourcesPath: fixtureURL.path, excludePatterns: [], operators: []
            )
        )

        let results = try await MutantExecutor(configuration: configuration, launcher: SPMProcessLauncher())
            .execute(input)

        let metadataURL = fixtureURL.appending(path: ".swift-mutation-testing-cache/metadata.json")
        let metadata = try JSONDecoder().decode(CacheStore.CacheMetadata.self, from: Data(contentsOf: metadataURL))
        let coverage = try #require(metadata.coverage)
        let suffixes = Dictionary(
            uniqueKeysWithValues: Set(input.mutants.map(\.filePath)).map {
                (SupportDeclarations.suffix(for: $0), URL(fileURLWithPath: $0).lastPathComponent)
            }
        )
        let sites = Dictionary(
            uniqueKeysWithValues: coverage.sites.map { key, tests -> (String, [String]) in
                let parts = key.split(separator: ":")
                return ("\(suffixes[String(parts[0])] ?? String(parts[0])):\(parts[1])", tests.map(\.id).sorted())
            }
        )

        #expect(sites == expected)
        #expect(coverage.outside.isEmpty)
        #expect(results.allSatisfy { $0.status != .noCoverage || $0.activated == false })
    }
}
