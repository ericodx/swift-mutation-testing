import Foundation
import Testing

@testable import SwiftMutationTesting

@Suite("ConfigurationResolver test launcher")
struct ConfigurationResolverTestLauncherTests {
    private let resolver = ConfigurationResolver(supportsXcode: true)

    @Test("Given --test-launcher with an absolute path, when resolved for a package, then the path is kept")
    func theCommandLineFlag() throws {
        let root = try Self.package()
        defer { FileHelpers.cleanup(root) }

        let result = try resolver.resolve(cliArguments: Self.arguments(root, "/opt/sandbox.sh"), fileValues: [:])

        #expect(result.build.testLauncher == "/opt/sandbox.sh")
    }

    @Test("Given the test-launcher key in the file, when resolved, then its path is kept")
    func theFileKey() throws {
        let root = try Self.package()
        defer { FileHelpers.cleanup(root) }

        let result = try resolver.resolve(
            cliArguments: Self.arguments(root), fileValues: ["test-launcher": "/opt/sandbox.sh"]
        )

        #expect(result.build.testLauncher == "/opt/sandbox.sh")
    }

    @Test("Given a launcher on the command line and in the file, when resolved, then the command line wins")
    func theCommandLineWins() throws {
        let root = try Self.package()
        defer { FileHelpers.cleanup(root) }

        let result = try resolver.resolve(
            cliArguments: Self.arguments(root, "/opt/a.sh"), fileValues: ["test-launcher": "/opt/b.sh"]
        )

        #expect(result.build.testLauncher == "/opt/a.sh")
    }

    @Test("Given a relative launcher, when resolved, then it is relative to the project")
    func relativeToTheProject() throws {
        let root = try Self.package()
        defer { FileHelpers.cleanup(root) }

        let result = try resolver.resolve(cliArguments: Self.arguments(root, "scripts/sandbox.sh"), fileValues: [:])

        #expect(result.build.testLauncher == root.appendingPathComponent("scripts/sandbox.sh").standardizedFileURL.path)
    }

    @Test("Given no launcher, when resolved, then there is none")
    func noneByDefault() throws {
        let root = try Self.package()
        defer { FileHelpers.cleanup(root) }

        let result = try resolver.resolve(cliArguments: Self.arguments(root), fileValues: [:])

        #expect(result.build.testLauncher == nil)
    }

    @Test("Given a launcher for an Xcode project, when resolved, then it is a usage error")
    func xcodeProjectsAreRefused() throws {
        let root = try XcodeContainerLocatorTests.root(["App.xcodeproj"])
        defer { FileHelpers.cleanup(root) }

        #expect(throws: UsageError(message: "--test-launcher applies to SwiftPM packages only")) {
            try resolver.resolve(
                cliArguments: ParsedArguments(
                    projectPath: root.path,
                    build: .init(scheme: "App", destination: "platform=macOS", testLauncher: "/opt/sandbox.sh")
                ),
                fileValues: [:]
            )
        }
    }

    @Test("Given the test-launcher key, when the file is checked, then it is a known key")
    func theKeyIsKnown() {
        #expect(ConfigurationResolver.fileKeys.contains("test-launcher"))
    }

    static func package() throws -> URL {
        let root = try FileHelpers.makeTemporaryDirectory()
        try "// swift-tools-version: 5.9".write(
            to: root.appendingPathComponent("Package.swift"), atomically: true, encoding: .utf8
        )
        return root
    }

    static func arguments(_ root: URL, _ testLauncher: String? = nil) -> ParsedArguments {
        ParsedArguments(projectPath: root.path, build: .init(testLauncher: testLauncher))
    }
}
