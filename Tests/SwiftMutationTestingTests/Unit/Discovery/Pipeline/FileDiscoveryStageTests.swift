import Foundation
import Synchronization
import Testing

@testable import SwiftMutationTesting

@Suite("FileDiscoveryStage")
struct FileDiscoveryStageTests {
    private let stage = FileDiscoveryStage()

    @Test("Given swift file in directory, when run, then returns it as SourceFile")
    func findsSwiftFile() throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }

        try FileHelpers.write("let x = 1", named: "Foo.swift", in: dir)

        let result = try stage.run(input: makeDiscoveryInput(projectPath: dir.path, sourcesPath: dir.path))

        #expect(result.count == 1)
        #expect(result[0].path.hasSuffix("Foo.swift"))
        #expect(result[0].content == "let x = 1")
    }

    @Test("Given non-swift file, when run, then ignores it")
    func ignoresNonSwiftFile() throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }

        try FileHelpers.write("hello", named: "README.md", in: dir)

        let result = try stage.run(input: makeDiscoveryInput(projectPath: dir.path, sourcesPath: dir.path))

        #expect(result.isEmpty)
    }

    @Test("Given file ending with Tests.swift, when run, then excludes it")
    func excludesTestsSuffix() throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }

        try FileHelpers.write("class T {}", named: "FooTests.swift", in: dir)
        try FileHelpers.write("class S {}", named: "Source.swift", in: dir)

        let result = try stage.run(input: makeDiscoveryInput(projectPath: dir.path, sourcesPath: dir.path))

        #expect(result.count == 1)
        #expect(result[0].path.hasSuffix("Source.swift"))
    }

    @Test("Given file inside /Tests/ directory, when run, then excludes it")
    func excludesTestsDirectory() throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }

        let testsDir = dir.appendingPathComponent("Tests")
        try FileManager.default.createDirectory(at: testsDir, withIntermediateDirectories: true)
        try FileHelpers.write("class T {}", named: "Foo.swift", in: testsDir)
        try FileHelpers.write("class S {}", named: "Source.swift", in: dir)

        let result = try stage.run(input: makeDiscoveryInput(projectPath: dir.path, sourcesPath: dir.path))

        #expect(result.count == 1)
        #expect(result[0].path.hasSuffix("Source.swift"))
    }

    @Test(
        "Given a package manifest, when run, then excludes it",
        arguments: ["Package.swift", "Package@swift-6.1.swift"]
    )
    func excludesPackageManifests(name: String) throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }
        try FileHelpers.write("let package = Package(name: \"P\")", named: name, in: dir)
        try FileHelpers.write("let x = 1", named: "Foo.swift", in: dir)

        let result = try stage.run(input: makeDiscoveryInput(projectPath: dir.path, sourcesPath: dir.path))

        #expect(result.map { URL(fileURLWithPath: $0.path).lastPathComponent } == ["Foo.swift"])
    }

    @Test("Given a file inside a Snippets directory, when run, then excludes it")
    func excludesSnippets() throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }
        let snippets = dir.appendingPathComponent("Snippets")
        try FileManager.default.createDirectory(at: snippets, withIntermediateDirectories: true)
        try FileHelpers.write("print(1)", named: "Snippets/basic-usage.swift", in: dir)
        try FileHelpers.write("let x = 1", named: "Foo.swift", in: dir)

        let result = try stage.run(input: makeDiscoveryInput(projectPath: dir.path, sourcesPath: dir.path))

        #expect(result.map { URL(fileURLWithPath: $0.path).lastPathComponent } == ["Foo.swift"])
    }

    @Test("Given file inside /.build/ directory, when run, then excludes it")
    func excludesBuildDirectory() throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }

        let buildDir = dir.appendingPathComponent(".build")
        try FileManager.default.createDirectory(at: buildDir, withIntermediateDirectories: true)
        try FileHelpers.write("let x = 1", named: "Artifact.swift", in: buildDir)
        try FileHelpers.write("let y = 2", named: "Source.swift", in: dir)

        let result = try stage.run(input: makeDiscoveryInput(projectPath: dir.path, sourcesPath: dir.path))

        #expect(result.count == 1)
        #expect(result[0].path.hasSuffix("Source.swift"))
    }

    @Test("Given file inside /.swift-mutation-testing-derived-data/, when run, then excludes it")
    func excludesDerivedDataDirectory() throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }

        let derivedDir =
            dir
            .appendingPathComponent(".swift-mutation-testing-derived-data")
            .appendingPathComponent("Build")
        try FileManager.default.createDirectory(at: derivedDir, withIntermediateDirectories: true)
        try FileHelpers.write("let x = 1", named: "GeneratedAssetSymbols.swift", in: derivedDir)
        try FileHelpers.write("let y = 2", named: "Source.swift", in: dir)

        let result = try stage.run(input: makeDiscoveryInput(projectPath: dir.path, sourcesPath: dir.path))

        #expect(result.count == 1)
        #expect(result[0].path.hasSuffix("Source.swift"))
    }

    @Test("Given file inside /.swift-mutation-testing-cache/, when run, then excludes it")
    func excludesCacheDirectory() throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }

        let cacheDir = dir.appendingPathComponent(".swift-mutation-testing-cache")
        try FileManager.default.createDirectory(at: cacheDir, withIntermediateDirectories: true)
        try FileHelpers.write("let x = 1", named: "Cached.swift", in: cacheDir)
        try FileHelpers.write("let y = 2", named: "Source.swift", in: dir)

        let result = try stage.run(input: makeDiscoveryInput(projectPath: dir.path, sourcesPath: dir.path))

        #expect(result.count == 1)
        #expect(result[0].path.hasSuffix("Source.swift"))
    }

    @Test("Given file inside /DerivedData/, when run, then excludes it")
    func excludesXcodeDerivedData() throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }

        let derivedData = dir.appendingPathComponent("DerivedData")
        try FileManager.default.createDirectory(at: derivedData, withIntermediateDirectories: true)
        try FileHelpers.write("let x = 1", named: "Generated.swift", in: derivedData)
        try FileHelpers.write("let y = 2", named: "Source.swift", in: dir)

        let result = try stage.run(input: makeDiscoveryInput(projectPath: dir.path, sourcesPath: dir.path))

        #expect(result.count == 1)
        #expect(result[0].path.hasSuffix("Source.swift"))
    }

    @Test("Given file ending with Mock.swift, when run, then excludes it")
    func excludesMockSuffix() throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }

        try FileHelpers.write("class M {}", named: "UserMock.swift", in: dir)
        try FileHelpers.write("class S {}", named: "Source.swift", in: dir)

        let result = try stage.run(input: makeDiscoveryInput(projectPath: dir.path, sourcesPath: dir.path))

        #expect(result.count == 1)
        #expect(result[0].path.hasSuffix("Source.swift"))
    }

    @Test("Given file ending with Spec.swift, when run, then excludes it")
    func excludesSpecSuffix() throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }

        try FileHelpers.write("class S {}", named: "UserSpec.swift", in: dir)
        try FileHelpers.write("class P {}", named: "Source.swift", in: dir)

        let result = try stage.run(input: makeDiscoveryInput(projectPath: dir.path, sourcesPath: dir.path))

        #expect(result.count == 1)
        #expect(result[0].path.hasSuffix("Source.swift"))
    }

    @Test("Given file inside /Mocks/ directory, when run, then excludes it")
    func excludesMocksDirectory() throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }

        let mocksDir = dir.appendingPathComponent("Mocks")
        try FileManager.default.createDirectory(at: mocksDir, withIntermediateDirectories: true)
        try FileHelpers.write("class M {}", named: "UserMock.swift", in: mocksDir)
        try FileHelpers.write("class S {}", named: "Source.swift", in: dir)

        let result = try stage.run(input: makeDiscoveryInput(projectPath: dir.path, sourcesPath: dir.path))

        #expect(result.count == 1)
        #expect(result[0].path.hasSuffix("Source.swift"))
    }

    @Test("Given file inside /Stubs/ directory, when run, then excludes it")
    func excludesStubsDirectory() throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }

        let stubsDir = dir.appendingPathComponent("Stubs")
        try FileManager.default.createDirectory(at: stubsDir, withIntermediateDirectories: true)
        try FileHelpers.write("class S {}", named: "NetworkStub.swift", in: stubsDir)
        try FileHelpers.write("class P {}", named: "Source.swift", in: dir)

        let result = try stage.run(input: makeDiscoveryInput(projectPath: dir.path, sourcesPath: dir.path))

        #expect(result.count == 1)
        #expect(result[0].path.hasSuffix("Source.swift"))
    }

    @Test("Given file inside /Fakes/ directory, when run, then excludes it")
    func excludesFakesDirectory() throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }

        let fakesDir = dir.appendingPathComponent("Fakes")
        try FileManager.default.createDirectory(at: fakesDir, withIntermediateDirectories: true)
        try FileHelpers.write("class F {}", named: "ServiceFake.swift", in: fakesDir)
        try FileHelpers.write("class P {}", named: "Source.swift", in: dir)

        let result = try stage.run(input: makeDiscoveryInput(projectPath: dir.path, sourcesPath: dir.path))

        #expect(result.count == 1)
        #expect(result[0].path.hasSuffix("Source.swift"))
    }

    @Test("Given file inside /TestHelpers/ directory, when run, then excludes it")
    func excludesTestHelpersDirectory() throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }

        let helpersDir = dir.appendingPathComponent("TestHelpers")
        try FileManager.default.createDirectory(at: helpersDir, withIntermediateDirectories: true)
        try FileHelpers.write("class H {}", named: "Helper.swift", in: helpersDir)
        try FileHelpers.write("class P {}", named: "Source.swift", in: dir)

        let result = try stage.run(input: makeDiscoveryInput(projectPath: dir.path, sourcesPath: dir.path))

        #expect(result.count == 1)
        #expect(result[0].path.hasSuffix("Source.swift"))
    }

    @Test("Given file inside /TestSupport/ directory, when run, then excludes it")
    func excludesTestSupportDirectory() throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }

        let supportDir = dir.appendingPathComponent("TestSupport")
        try FileManager.default.createDirectory(at: supportDir, withIntermediateDirectories: true)
        try FileHelpers.write("class H {}", named: "Support.swift", in: supportDir)
        try FileHelpers.write("class P {}", named: "Source.swift", in: dir)

        let result = try stage.run(input: makeDiscoveryInput(projectPath: dir.path, sourcesPath: dir.path))

        #expect(result.count == 1)
        #expect(result[0].path.hasSuffix("Source.swift"))
    }

    @Test("Given excludePatterns, when run, then excludes matching files")
    func respectsExcludePatterns() throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }

        let generatedDir = dir.appendingPathComponent("Generated")
        try FileManager.default.createDirectory(at: generatedDir, withIntermediateDirectories: true)
        try FileHelpers.write("let x = 1", named: "Model.swift", in: generatedDir)
        try FileHelpers.write("let y = 2", named: "Source.swift", in: dir)

        let input = makeDiscoveryInput(projectPath: dir.path, sourcesPath: dir.path, excludePatterns: ["/Generated/"])
        let result = try stage.run(input: input)

        #expect(result.count == 1)
        #expect(result[0].path.hasSuffix("Source.swift"))
    }

    @Test("Given swift file with invalid UTF-8 content, when run, then file is skipped")
    func skipsFileWithInvalidUTF8() throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }

        let invalidFile = dir.appendingPathComponent("Invalid.swift")
        let invalidBytes: [UInt8] = [0xFF, 0xFE, 0x00]
        try Data(invalidBytes).write(to: invalidFile)
        try FileHelpers.write("let x = 1", named: "Valid.swift", in: dir)

        let result = try stage.run(input: makeDiscoveryInput(projectPath: dir.path, sourcesPath: dir.path))

        #expect(result.count == 1)
        #expect(result[0].path.hasSuffix("Valid.swift"))
    }

    @Test("Given non-existent sources path, when run, then throws sourcesPathNotFound")
    func throwsWhenPathNotFound() {
        let input = makeDiscoveryInput(
            projectPath: "/nonexistent/path/that/does/not/exist", sourcesPath: "/nonexistent/path/that/does/not/exist")
        #expect(throws: FileDiscoveryError.sourcesPathNotFound("/nonexistent/path/that/does/not/exist")) {
            try stage.run(input: input)
        }
    }

    @Test("Given a .swift file as the sources path, when run, then that file alone is discovered")
    func aSingleFileIsDiscovered() throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }
        try FileHelpers.write("let x = 1", named: "Foo.swift", in: dir)
        try FileHelpers.write("let y = 2", named: "Bar.swift", in: dir)
        let file = dir.appendingPathComponent("Foo.swift").path

        let result = try stage.run(input: makeDiscoveryInput(projectPath: dir.path, sourcesPath: file))

        #expect(result.map(\.path) == [CanonicalPath.make(for: file)])
        #expect(result.first?.content == "let x = 1")
    }

    @Test("Given an excluded .swift file as the sources path, when run, then nothing is discovered")
    func aSingleExcludedFileIsNot() throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }
        try FileHelpers.write("let x = 1", named: "FooTests.swift", in: dir)
        try FileHelpers.write("let y = 2", named: "Generated.swift", in: dir)

        let tests = try stage.run(
            input: makeDiscoveryInput(
                projectPath: dir.path, sourcesPath: dir.appendingPathComponent("FooTests.swift").path)
        )
        let excluded = try stage.run(
            input: makeDiscoveryInput(
                projectPath: dir.path, sourcesPath: dir.appendingPathComponent("Generated.swift").path,
                excludePatterns: ["Generated"]
            )
        )

        #expect(tests.isEmpty)
        #expect(excluded.isEmpty)
    }

    @Test("Given a file that is not Swift as the sources path, when run, then it is refused")
    func aNonSwiftFileIsRefused() throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }
        try FileHelpers.write("{}", named: "Package.resolved", in: dir)
        let file = dir.appendingPathComponent("Package.resolved").path

        #expect(throws: FileDiscoveryError.sourcesPathNotSwift(file)) {
            try stage.run(input: makeDiscoveryInput(projectPath: dir.path, sourcesPath: file))
        }
    }

    @Test("Given an include pattern, when files are discovered, then only the matching files remain")
    func includeKeepsOnlyTheMatchingFiles() throws {
        let dir = try makeProject()
        defer { FileHelpers.cleanup(dir) }

        let result = try stage.run(
            input: makeDiscoveryInput(projectPath: dir.path, sourcesPath: dir.path, includePatterns: ["/Billing/"])
        )

        #expect(names(of: result) == ["Invoice.swift"])
    }

    @Test("Given an include glob that crosses directories, when discovered, then nested files match")
    func includeGlobsCrossDirectories() throws {
        let dir = try makeProject()
        defer { FileHelpers.cleanup(dir) }

        let result = try stage.run(
            input: makeDiscoveryInput(projectPath: dir.path, sourcesPath: dir.path, includePatterns: ["Sources/App/**"])
        )

        #expect(names(of: result) == ["Invoice.swift", "Main.swift"])
    }

    @Test("Given a file that matches include and exclude, when discovered, then it is excluded")
    func excludeWinsOverInclude() throws {
        let dir = try makeProject()
        defer { FileHelpers.cleanup(dir) }

        let result = try stage.run(
            input: makeDiscoveryInput(
                projectPath: dir.path, sourcesPath: dir.path, excludePatterns: ["/Billing/"],
                includePatterns: ["Sources/App/**"]
            )
        )

        #expect(names(of: result) == ["Main.swift"])
    }

    @Test("Given an include of a built-in exclusion such as a Tests directory, when discovered, then it stays excluded")
    func includeDoesNotOverrideTheFixedExclusions() throws {
        let dir = try makeProject()
        defer { FileHelpers.cleanup(dir) }
        let input = makeDiscoveryInput(projectPath: dir.path, sourcesPath: dir.path, includePatterns: ["/Tests/"])
        var result: [SourceFile]?

        let stderr = captureErrorsSync { result = try? stage.run(input: input) }

        #expect(result?.isEmpty == true)
        #expect(stderr == "Warning: --include '/Tests/' matched no files\n")
    }

    @Test("Given an include that matches nothing, when discovered, then a warning names the pattern")
    func anIncludeThatMatchesNothingWarns() throws {
        let dir = try makeProject()
        defer { FileHelpers.cleanup(dir) }
        let warnings = Mutex<[String]>([])
        let stage = FileDiscoveryStage(warn: { message in warnings.withLock { $0.append(message) } })

        let result = try stage.run(
            input: makeDiscoveryInput(
                projectPath: dir.path, sourcesPath: dir.path, includePatterns: ["/Billing/", "Sources/Missing/**"]
            )
        )

        #expect(names(of: result) == ["Invoice.swift"])
        #expect(warnings.withLock { $0 } == ["Warning: --include 'Sources/Missing/**' matched no files"])
    }

    @Test("Given include together with sources-path, when discovered, then include applies inside the root")
    func includeAppliesInsideTheSourcesPath() throws {
        let dir = try makeProject()
        defer { FileHelpers.cleanup(dir) }

        let result = try stage.run(
            input: makeDiscoveryInput(
                projectPath: dir.path, sourcesPath: dir.appendingPathComponent("Sources/Core").path,
                includePatterns: ["*.swift"]
            )
        )
        let single = try FileDiscoveryStage(warn: { _ in }).run(
            input: makeDiscoveryInput(
                projectPath: dir.path, sourcesPath: dir.appendingPathComponent("Sources/App/Main.swift").path,
                includePatterns: ["/Billing/"]
            )
        )

        #expect(names(of: result) == ["Engine.swift"])
        #expect(single.isEmpty)
    }

    @Test("Given no include pattern, when discovered, then nothing is warned and every file remains")
    func noIncludeMeansEverything() throws {
        let dir = try makeProject()
        defer { FileHelpers.cleanup(dir) }
        let warnings = Mutex<[String]>([])
        let stage = FileDiscoveryStage(warn: { message in warnings.withLock { $0.append(message) } })

        let result = try stage.run(input: makeDiscoveryInput(projectPath: dir.path, sourcesPath: dir.path))

        #expect(names(of: result) == ["Engine.swift", "Invoice.swift", "Main.swift"])
        #expect(warnings.withLock { $0.isEmpty })
    }

    @Test("Given the glob the docs and init suggest, when discovered, then the generated files are left out")
    func theDocumentedGlobExcludes() throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }
        let generated = dir.appendingPathComponent("Sources/App/Generated")
        try FileManager.default.createDirectory(at: generated, withIntermediateDirectories: true)
        try FileHelpers.write("let a = 1", named: "Model.swift", in: generated)
        try FileHelpers.write("let b = 2", named: "Main.swift", in: dir.appendingPathComponent("Sources/App"))

        let result = try stage.run(
            input: makeDiscoveryInput(
                projectPath: dir.path, sourcesPath: dir.path, excludePatterns: ["**/Generated/**"])
        )

        #expect(result.map { URL(fileURLWithPath: $0.path).lastPathComponent } == ["Main.swift"])
    }

    // MARK: - Fixture

    private func makeProject() throws -> URL {
        let dir = try FileHelpers.makeTemporaryDirectory()
        for folder in ["Sources/App/Billing", "Sources/Core", "Tests/AppTests"] {
            try FileManager.default.createDirectory(
                at: dir.appendingPathComponent(folder), withIntermediateDirectories: true
            )
        }
        try FileHelpers.write("let a = 1", named: "Sources/App/Main.swift", in: dir)
        try FileHelpers.write("let b = 2", named: "Sources/App/Billing/Invoice.swift", in: dir)
        try FileHelpers.write("let c = 3", named: "Sources/Core/Engine.swift", in: dir)
        try FileHelpers.write("let t = 4", named: "Tests/AppTests/MainTests.swift", in: dir)
        return dir
    }

    private func names(of files: [SourceFile]) -> [String] {
        files.map { URL(fileURLWithPath: $0.path).lastPathComponent }.sorted()
    }
}
