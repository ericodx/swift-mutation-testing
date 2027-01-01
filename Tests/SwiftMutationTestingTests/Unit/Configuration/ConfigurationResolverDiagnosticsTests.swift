import Testing

@testable import SwiftMutationTesting

@Suite("ConfigurationResolver diagnostics")
struct ConfigurationResolverDiagnosticsTests {
    @Test("Given --diagnostics xcode, when resolved, then the style is xcode")
    func fromTheCLI() throws {
        #expect(try resolve(cli: "xcode", fileValues: [:]).reporting.diagnostics == .xcode)
    }

    @Test("Given diagnostics: xcode in the file, when resolved, then the style is xcode")
    func fromTheFile() throws {
        #expect(try resolve(fileValues: ["diagnostics": "xcode"]).reporting.diagnostics == .xcode)
    }

    @Test("Given no diagnostics anywhere, when resolved, then there is none")
    func defaultsToNone() throws {
        #expect(try resolve(fileValues: [:]).reporting.diagnostics == nil)
    }

    @Test("Given an unknown style on the CLI or in the file, when resolved, then it is a usage error naming the styles")
    func anUnknownStyleIsRefused() {
        #expect(throws: UsageError(message: "--diagnostics must be 'xcode'")) {
            try resolve(cli: "github", fileValues: [:])
        }
        #expect(throws: UsageError(message: "--diagnostics must be 'xcode'")) {
            try resolve(cli: "xcode", fileValues: ["diagnostics": "github"])
        }
    }

    @Test("Given an empty diagnostics in the file, when resolved, then it is refused like the other keys")
    func anEmptyValueIsRefused() {
        #expect(throws: UsageError(message: "diagnostics in .swift-mutation-testing.yml must have a value")) {
            try resolve(fileValues: ["diagnostics": ""])
        }
    }

    // MARK: - Private

    private func resolve(cli: String? = nil, fileValues: [String: String]) throws -> RunnerConfiguration {
        try ConfigurationResolver(supportsXcode: true).resolve(
            cliArguments: ParsedArguments(
                projectPath: "/tmp", build: .init(scheme: "App", destination: "platform=macOS"),
                reporting: .init(diagnostics: cli)
            ),
            fileValues: fileValues
        )
    }
}
