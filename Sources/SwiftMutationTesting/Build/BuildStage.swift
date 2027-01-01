import Foundation

struct BuildStage: Sendable {
    let launcher: any ProcessLaunching

    func build(
        sandbox: Sandbox,
        arguments: [String],
        scheme: String,
        destination: String,
        timeout: Double
    ) async throws -> BuildArtifact {
        let derivedDataURL = URL(fileURLWithPath: ToolRequests.derivedDataPath(in: sandbox))

        let (exitCode, buildOutput) = try await run(
            ToolRequests.buildForTesting(
                in: sandbox, scheme: scheme, destination: destination, arguments: arguments, timeout: timeout
            ),
            in: sandbox
        )

        guard exitCode != SPMResultParser.timedOutExitCode else {
            throw BuildError.timedOut(seconds: timeout, output: buildOutput)
        }

        guard exitCode == 0 else {
            throw BuildError.compilationFailed(output: buildOutput)
        }

        let productsURL = derivedDataURL.appendingPathComponent("Build/Products")
        let (xctestrunURL, plist) = try xctestrun(in: productsURL, testPlan: ToolRequests.testPlan(in: arguments))

        return BuildArtifact(
            derivedDataPath: derivedDataURL.path,
            xctestrunURL: xctestrunURL,
            plist: plist
        )
    }

    func buildSPM(
        sandbox: Sandbox,
        timeout: Double
    ) async throws -> BuildArtifact {
        let (exitCode, buildOutput) = try await run(
            ToolRequests.swiftBuildTests(in: sandbox, timeout: timeout), in: sandbox
        )

        guard exitCode != SPMResultParser.timedOutExitCode else {
            throw BuildError.timedOut(seconds: timeout, output: buildOutput)
        }

        guard exitCode == 0 else { throw BuildError.compilationFailed(output: buildOutput) }

        return BuildArtifact(
            derivedDataPath: sandbox.rootURL.appendingPathComponent(".build").path,
            xctestrunURL: nil,
            plist: nil
        )
    }

    func run(_ request: ProcessRequest, in sandbox: Sandbox) async throws -> (exitCode: Int32, output: String) {
        let first = try await launcher.launchCapturing(request)

        guard sandbox.isPersistent, Self.isStale(exitCode: first.exitCode, output: first.output, in: sandbox)
        else { return first }

        for name in WarmSandboxes.keptDirectories {
            try? FileManager.default.removeItem(at: sandbox.rootURL.appendingPathComponent(name))
        }
        return try await launcher.launchCapturing(request)
    }

    static func isStale(exitCode: Int32, output: String, in sandbox: Sandbox) -> Bool {
        guard exitCode != 0, exitCode != SPMResultParser.timedOutExitCode else { return false }
        let root = CanonicalPath.make(for: sandbox.rootURL.path)
        return SchemaNarrower.errorLocations(in: output, under: root).isEmpty
    }

    static func perMutantXctestrunURL(in directory: URL) -> URL {
        directory.appendingPathComponent("\(UUID().uuidString).xctestrun")
    }

    static func isPerMutantXctestrun(_ url: URL) -> Bool {
        url.pathExtension == "xctestrun" && UUID(uuidString: url.deletingPathExtension().lastPathComponent) != nil
    }

    private func xctestrun(in directory: URL, testPlan: String?) throws -> (URL, XCTestRunPlist) {
        let items =
            (try? FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil
            )) ?? []
        let xctestruns = items.filter { $0.pathExtension == "xctestrun" }
        for stray in xctestruns where Self.isPerMutantXctestrun(stray) {
            try? FileManager.default.removeItem(at: stray)
        }
        let candidates = xctestruns.filter { !Self.isPerMutantXctestrun($0) }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap { url in (try? Data(contentsOf: url)).flatMap(XCTestRunPlist.init).map { (url, $0) } }

        if let testPlan, let chosen = candidates.first(where: { $0.1.testPlanName == testPlan }) {
            return chosen
        }
        if candidates.count == 1, let only = candidates.first {
            return only
        }
        let defaults = candidates.filter(\.1.isDefaultTestPlan)
        if defaults.count == 1, let chosen = defaults.first {
            return chosen
        }
        guard candidates.isEmpty else {
            throw BuildError.severalXctestruns(names: candidates.map(\.0.lastPathComponent))
        }
        throw BuildError.xctestrunNotFound
    }
}
