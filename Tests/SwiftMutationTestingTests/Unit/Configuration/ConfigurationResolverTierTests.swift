import Testing

@testable import SwiftMutationTesting

@Suite("ConfigurationResolver tiers")
struct ConfigurationResolverTierTests {
    private let resolver = IsolatedResolver()

    @Test(
        "Given the merged tier conservative, when resolved from file or CLI, then the error says to use default",
        arguments: [
            (ParsedArguments(build: .init(scheme: "App", destination: "d")), ["operator-tier": "conservative"]),
            (
                ParsedArguments(
                    build: .init(scheme: "App", destination: "d"), filter: .init(operatorTier: "conservative")
                ), [:]
            ),
        ]
    )
    func theConservativeTierWasMergedIntoDefault(cli: ParsedArguments, fileValues: [String: String]) throws {
        let error = #expect(throws: UsageError.self) {
            try resolver.resolve(cliArguments: cli, fileValues: fileValues)
        }

        #expect(error?.message == "--operator-tier 'conservative' was merged into 'default'; use 'default'")
    }
}
