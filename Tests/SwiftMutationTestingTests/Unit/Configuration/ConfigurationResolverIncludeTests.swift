import Testing

@testable import SwiftMutationTesting

@Suite("ConfigurationResolver include")
struct ConfigurationResolverIncludeTests {
    @Test("Given include in the file as a comma-separated value, when resolved, then the list is split")
    func includeFromFile() throws {
        let result = try resolve(fileValues: ["include": "Sources/App/**, /Billing/"])

        #expect(result.filter.includePatterns == ["Sources/App/**", "/Billing/"])
    }

    @Test("Given --include on the CLI and a list in the file, when resolved, then the CLI wins")
    func includeFromTheCLIWins() throws {
        let result = try resolve(
            filter: .init(includePatterns: ["/Core/"]), fileValues: ["include": "Sources/App/**"]
        )

        #expect(result.filter.includePatterns == ["/Core/"])
    }

    @Test("Given no include anywhere, when resolved, then the list is empty")
    func includeDefaultsToNone() throws {
        #expect(try resolve(fileValues: [:]).filter.includePatterns.isEmpty)
    }

    @Test("Given an empty include in the file, when resolved, then it is refused like the other keys")
    func anEmptyIncludeIsRefused() {
        #expect(throws: UsageError(message: "include in .swift-mutation-testing.yml must have a value")) {
            try resolve(fileValues: ["include": ""])
        }
    }

    // MARK: - Private

    private func resolve(
        filter: ParsedArguments.FilterOptions = .init(), fileValues: [String: String]
    ) throws -> RunnerConfiguration {
        try ConfigurationResolver(supportsXcode: true).resolve(
            cliArguments: ParsedArguments(
                projectPath: "/tmp", build: .init(scheme: "App", destination: "platform=macOS"), filter: filter
            ),
            fileValues: fileValues
        )
    }
}
