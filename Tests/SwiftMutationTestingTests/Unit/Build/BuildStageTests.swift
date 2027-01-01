import Foundation
import Testing

@testable import SwiftMutationTesting

@Suite("BuildStage")
struct BuildStageTests {
    @Test("Given successful build and xctestrun present, when build called, then returns BuildArtifact")
    func returnsArtifactOnSuccess() async throws {
        let projectDir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(projectDir) }

        let productsDir = projectDir.appendingPathComponent(".xmr-derived-data/Build/Products")
        try FileManager.default.createDirectory(at: productsDir, withIntermediateDirectories: true)

        let plistData = try PropertyListSerialization.data(
            fromPropertyList: ["__xctestrun_metadata__": ["FormatVersion": 1]],
            format: .xml,
            options: 0
        )
        try plistData.write(to: productsDir.appendingPathComponent("App.xctestrun"))

        let sandbox = Sandbox(rootURL: projectDir)
        let stage = BuildStage(launcher: MockProcessLauncher(exitCode: 0))

        let artifact = try await stage.build(
            sandbox: sandbox,
            arguments: [],
            scheme: "App",
            destination: "platform=macOS,arch=arm64",
            timeout: 60
        )

        #expect(artifact.derivedDataPath == projectDir.appendingPathComponent(".xmr-derived-data").path)
        #expect(artifact.xctestrunURL?.lastPathComponent == "App.xctestrun")
    }

    @Test("Given the build is killed by its timeout, when build called, then throws timedOut not compilationFailed")
    func throwsTimedOutWhenXcodeBuildIsKilledByTimeout() async throws {
        let projectDir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(projectDir) }

        let stage = BuildStage(launcher: MockProcessLauncher(exitCode: SPMResultParser.timedOutExitCode))

        await #expect(throws: BuildError.timedOut(seconds: 5, output: "")) {
            try await stage.build(
                sandbox: Sandbox(rootURL: projectDir),
                arguments: [],
                scheme: "App",
                destination: "platform=macOS",
                timeout: 5
            )
        }
    }

    @Test(
        "Given the SPM build is killed by its timeout, when buildSPM called, then throws timedOut not compilationFailed"
    )
    func throwsTimedOutWhenSPMBuildIsKilledByTimeout() async throws {
        let projectDir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(projectDir) }

        let stage = BuildStage(launcher: MockProcessLauncher(exitCode: SPMResultParser.timedOutExitCode))

        await #expect(throws: BuildError.timedOut(seconds: 5, output: "")) {
            try await stage.buildSPM(sandbox: Sandbox(rootURL: projectDir), timeout: 5)
        }
    }

    @Test("Given build failure, when build called, then throws compilationFailed")
    func throwsCompilationFailedOnNonZeroExitCode() async throws {
        let projectDir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(projectDir) }

        let sandbox = Sandbox(rootURL: projectDir)
        let stage = BuildStage(launcher: MockProcessLauncher(exitCode: 1))

        await #expect {
            try await stage.build(
                sandbox: sandbox,
                arguments: [],
                scheme: "App",
                destination: "platform=macOS,arch=arm64",
                timeout: 60
            )
        } throws: { error in
            guard case BuildError.compilationFailed = error else { return false }
            return true
        }
    }

    @Test("Given a workspace container, when build called, then -workspace and its relative path are passed")
    func usesWorkspaceFlagWhenXcworkspacePresent() async throws {
        let projectDir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(projectDir) }

        try FileManager.default.createDirectory(
            at: projectDir.appendingPathComponent("MyApp.xcworkspace"),
            withIntermediateDirectories: true
        )
        let productsDir = projectDir.appendingPathComponent(".xmr-derived-data/Build/Products")
        try FileManager.default.createDirectory(at: productsDir, withIntermediateDirectories: true)

        let plistData = try PropertyListSerialization.data(
            fromPropertyList: ["__xctestrun_metadata__": ["FormatVersion": 1]],
            format: .xml, options: 0
        )
        try plistData.write(to: productsDir.appendingPathComponent("App.xctestrun"))

        let sandbox = Sandbox(rootURL: projectDir)
        let launcher = RecordingProcessLauncher(responses: [(0, "")])
        let stage = BuildStage(launcher: launcher)

        let artifact = try await stage.build(
            sandbox: sandbox, arguments: XcodeContainer.workspace("App/MyApp.xcworkspace").arguments, scheme: "App",
            destination: "platform=macOS",
            timeout: 60
        )

        let arguments = try #require(await launcher.requests.first).arguments
        #expect(arguments.suffix(2) == ["-workspace", "App/MyApp.xcworkspace"])

        #expect(artifact.xctestrunURL?.lastPathComponent == "App.xctestrun")
    }

    @Test("Given a project container, when build called, then -project and its relative path are passed")
    func usesProjectFlagWhenXcodeprojPresent() async throws {
        let projectDir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(projectDir) }

        try FileManager.default.createDirectory(
            at: projectDir.appendingPathComponent("MyApp.xcodeproj"),
            withIntermediateDirectories: true
        )
        let productsDir = projectDir.appendingPathComponent(".xmr-derived-data/Build/Products")
        try FileManager.default.createDirectory(at: productsDir, withIntermediateDirectories: true)

        let plistData = try PropertyListSerialization.data(
            fromPropertyList: ["__xctestrun_metadata__": ["FormatVersion": 1]],
            format: .xml, options: 0
        )
        try plistData.write(to: productsDir.appendingPathComponent("App.xctestrun"))

        let sandbox = Sandbox(rootURL: projectDir)
        let launcher = RecordingProcessLauncher(responses: [(0, "")])
        let stage = BuildStage(launcher: launcher)

        let artifact = try await stage.build(
            sandbox: sandbox, arguments: XcodeContainer.project("App/MyApp.xcodeproj").arguments, scheme: "App",
            destination: "platform=macOS",
            timeout: 60
        )

        let arguments = try #require(await launcher.requests.first).arguments
        #expect(arguments.suffix(2) == ["-project", "App/MyApp.xcodeproj"])

        #expect(artifact.xctestrunURL?.lastPathComponent == "App.xctestrun")
    }

    @Test("Given xctestrun file with invalid plist data, when build called, then throws xctestrunNotFound")
    func throwsXctestrunNotFoundForInvalidPlist() async throws {
        let projectDir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(projectDir) }

        let productsDir = projectDir.appendingPathComponent(".xmr-derived-data/Build/Products")
        try FileManager.default.createDirectory(at: productsDir, withIntermediateDirectories: true)
        try Data("not a plist".utf8).write(to: productsDir.appendingPathComponent("App.xctestrun"))

        let sandbox = Sandbox(rootURL: projectDir)
        let stage = BuildStage(launcher: MockProcessLauncher(exitCode: 0))

        await #expect(throws: BuildError.xctestrunNotFound) {
            try await stage.build(
                sandbox: sandbox, arguments: [], scheme: "App", destination: "platform=macOS", timeout: 60
            )
        }
    }

    @Test("Given successful build but missing xctestrun, when build called, then throws xctestrunNotFound")
    func throwsXctestrunNotFoundWhenFileAbsent() async throws {
        let projectDir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(projectDir) }

        let productsDir = projectDir.appendingPathComponent(".xmr-derived-data/Build/Products")
        try FileManager.default.createDirectory(at: productsDir, withIntermediateDirectories: true)

        let sandbox = Sandbox(rootURL: projectDir)
        let stage = BuildStage(launcher: MockProcessLauncher(exitCode: 0))

        await #expect(throws: BuildError.xctestrunNotFound) {
            try await stage.build(
                sandbox: sandbox,
                arguments: [],
                scheme: "App",
                destination: "platform=macOS,arch=arm64",
                timeout: 60
            )
        }
    }

    @Test("Given successful SPM build, when buildSPM called, then returns artifact with nil xctestrunURL and plist")
    func spmBuildReturnsArtifactWithNilXctestrunAndPlist() async throws {
        let projectDir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(projectDir) }

        let sandbox = Sandbox(rootURL: projectDir)
        let stage = BuildStage(launcher: MockProcessLauncher(exitCode: 0))

        let artifact = try await stage.buildSPM(sandbox: sandbox, timeout: 60)

        #expect(artifact.derivedDataPath == projectDir.appendingPathComponent(".build").path)
        #expect(artifact.xctestrunURL == nil)
        #expect(artifact.plist == nil)
    }

    @Test("Given SPM build failure, when buildSPM called, then throws compilationFailed")
    func spmBuildFailureThrowsCompilationFailed() async throws {
        let projectDir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(projectDir) }

        let sandbox = Sandbox(rootURL: projectDir)
        let stage = BuildStage(launcher: MockProcessLauncher(exitCode: 1))

        await #expect {
            try await stage.buildSPM(sandbox: sandbox, timeout: 60)
        } throws: { error in
            guard case BuildError.compilationFailed = error else { return false }
            return true
        }
    }

    @Test("Given two xctestrun files and one default test plan, when build called, then the default plan's is chosen")
    func choosesTheDefaultTestPlanAmongSeveralXctestruns() async throws {
        let projectDir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(projectDir) }
        let productsDir = try Self.makeProductsDir(in: projectDir)
        try Self.writeXctestrun(plan: "Smoke", isDefault: false, named: "App_Smoke_macosx.xctestrun", in: productsDir)
        try Self.writeXctestrun(plan: "App", isDefault: true, named: "App_App_macosx.xctestrun", in: productsDir)

        let artifact = try await BuildStage(launcher: MockProcessLauncher(exitCode: 0)).build(
            sandbox: Sandbox(rootURL: projectDir), arguments: [], scheme: "App", destination: "platform=macOS",
            timeout: 60
        )

        #expect(artifact.xctestrunURL?.lastPathComponent == "App_App_macosx.xctestrun")
        #expect(artifact.plist?.testPlanName == "App")
    }

    @Test("Given -testPlan among the arguments, when build called, then that plan's file is chosen over the default")
    func choosesTheXctestrunOfTheNamedTestPlan() async throws {
        let projectDir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(projectDir) }
        let productsDir = try Self.makeProductsDir(in: projectDir)
        try Self.writeXctestrun(plan: "App", isDefault: true, named: "App_App_macosx.xctestrun", in: productsDir)
        try Self.writeXctestrun(plan: "Smoke", isDefault: false, named: "App_Smoke_macosx.xctestrun", in: productsDir)

        let artifact = try await BuildStage(launcher: MockProcessLauncher(exitCode: 0)).build(
            sandbox: Sandbox(rootURL: projectDir), arguments: ["-testPlan", "Smoke"], scheme: "App",
            destination: "platform=macOS", timeout: 60
        )

        #expect(artifact.xctestrunURL?.lastPathComponent == "App_Smoke_macosx.xctestrun")
    }

    @Test("Given two xctestrun files and no default test plan, when build called, then the run fails naming both")
    func failsNamingEveryXctestrunWhenNoneIsTheDefault() async throws {
        let projectDir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(projectDir) }
        let productsDir = try Self.makeProductsDir(in: projectDir)
        try Self.writeXctestrun(plan: "Smoke", isDefault: false, named: "App_Smoke_macosx.xctestrun", in: productsDir)
        try Self.writeXctestrun(plan: "Full", isDefault: false, named: "App_Full_macosx.xctestrun", in: productsDir)

        await #expect(
            throws: BuildError.severalXctestruns(names: ["App_Full_macosx.xctestrun", "App_Smoke_macosx.xctestrun"])
        ) {
            try await BuildStage(launcher: MockProcessLauncher(exitCode: 0)).build(
                sandbox: Sandbox(rootURL: projectDir), arguments: [], scheme: "App", destination: "platform=macOS",
                timeout: 60
            )
        }
    }

    @Test("Given a killed run's xctestrun left behind, when build called, then the build's own is chosen and it goes")
    func ignoresAndRemovesAPerMutantXctestrunLeftBehind() async throws {
        let projectDir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(projectDir) }
        let productsDir = try Self.makeProductsDir(in: projectDir)
        try Self.writeXctestrun(plan: "Smoke", isDefault: false, named: "App_Smoke_macosx.xctestrun", in: productsDir)
        let stray = BuildStage.perMutantXctestrunURL(in: productsDir)
        try Self.writeXctestrun(plan: "Smoke", isDefault: false, named: stray.lastPathComponent, in: productsDir)

        let artifact = try await BuildStage(launcher: MockProcessLauncher(exitCode: 0)).build(
            sandbox: Sandbox(rootURL: projectDir), arguments: [], scheme: "App", destination: "platform=macOS",
            timeout: 60
        )

        #expect(artifact.xctestrunURL?.lastPathComponent == "App_Smoke_macosx.xctestrun")
        #expect(!FileManager.default.fileExists(atPath: stray.path))
    }

    @Test("Given two build xctestruns, no default and a leftover, when build called, then only the build's are named")
    func namesOnlyTheBuildXctestrunsWhenALeftoverIsAmongThem() async throws {
        let projectDir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(projectDir) }
        let productsDir = try Self.makeProductsDir(in: projectDir)
        try Self.writeXctestrun(plan: "Smoke", isDefault: false, named: "App_Smoke_macosx.xctestrun", in: productsDir)
        try Self.writeXctestrun(plan: "Full", isDefault: false, named: "App_Full_macosx.xctestrun", in: productsDir)
        let stray = BuildStage.perMutantXctestrunURL(in: productsDir)
        try Self.writeXctestrun(plan: "Full", isDefault: true, named: stray.lastPathComponent, in: productsDir)

        await #expect(
            throws: BuildError.severalXctestruns(names: ["App_Full_macosx.xctestrun", "App_Smoke_macosx.xctestrun"])
        ) {
            try await BuildStage(launcher: MockProcessLauncher(exitCode: 0)).build(
                sandbox: Sandbox(rootURL: projectDir), arguments: [], scheme: "App", destination: "platform=macOS",
                timeout: 60
            )
        }
        #expect(!FileManager.default.fileExists(atPath: stray.path))
    }

    @Test(
        "Given xctestrun names, when asked which are per-mutant, then only a UUID name with the xctestrun extension is",
        arguments: [
            ("1DB568E2-FF91-4BED-8730-858671FD859D.xctestrun", true),
            ("CalcApp_macosx27.3-arm64.xctestrun", false),
            ("1DB568E2-FF91-4BED-8730-858671FD859D.xcresult", false),
            ("1DB568E2-FF91-4BED-8730-858671FD859D", false),
        ]
    )
    func tellsAPerMutantXctestrunByItsName(name: String, isPerMutant: Bool) {
        #expect(BuildStage.isPerMutantXctestrun(URL(fileURLWithPath: "/products/\(name)")) == isPerMutant)
    }

    private static func makeProductsDir(in projectDir: URL) throws -> URL {
        let productsDir = projectDir.appendingPathComponent(".xmr-derived-data/Build/Products")
        try FileManager.default.createDirectory(at: productsDir, withIntermediateDirectories: true)
        return productsDir
    }

    private static func writeXctestrun(plan: String, isDefault: Bool, named name: String, in directory: URL) throws {
        let plist: [String: Any] = [
            "__xctestrun_metadata__": ["FormatVersion": 2],
            "TestPlan": ["Name": plan, "IsDefault": isDefault],
            "TestConfigurations": [["Name": "Default", "TestTargets": [["BlueprintName": "AppTests"]]]],
        ]
        try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
            .write(to: directory.appendingPathComponent(name))
    }
}
