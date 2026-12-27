import Foundation

struct BaselineProbe: Sendable {
    let configuration: RunnerConfiguration
    let launcher: any ProcessLaunching

    struct Probed: Sendable {
        var bundles: [TestBundle] = []
        var filter: String?
        var coverage: TestCoverage?
        var baselineDurations: [URL: [TestReference: Double]] = [:]
    }

    func probeTestBundles(
        in sandbox: Sandbox, collectingCoverage: Bool = false, reaching: [TestReference]? = nil
    ) async throws -> Probed {
        let selection = TestTargetSelection.make(
            target: configuration.build.testTarget, bundleURLs: TestBundleInvocation.bundleURLs(in: sandbox)
        )
        let urls = selection.bundleURLs

        guard !urls.isEmpty else {
            try await validateBaseline(running: swiftTestRequest(in: sandbox))
            return Probed(filter: selection.filter)
        }

        var probed = Probed(filter: selection.filter, coverage: collectingCoverage ? TestCoverage() : nil)

        for url in urls {
            let libraries = try await probeLibraries(
                of: url, in: sandbox, probed: &probed,
                reaching: reaching.map { tests in tests.filter { $0.module == Self.module(of: url) } }
            )
            if !libraries.isEmpty {
                probed.bundles.append(TestBundle(url: url, libraries: libraries))
            }
        }

        if probed.bundles.isEmpty {
            probed.bundles = urls.map { TestBundle(url: $0, libraries: TestBundle.allLibraries) }
        }
        return probed
    }

    private static func module(of bundleURL: URL) -> String {
        TestBundle(url: bundleURL, libraries: []).name
    }

    private func probeLibraries(
        of bundleURL: URL,
        in sandbox: Sandbox,
        probed: inout Probed,
        reaching: [TestReference]?
    ) async throws -> Set<TestingFramework> {
        let invocation = TestBundleInvocation(
            bundleURL: bundleURL, framework: configuration.build.testingFramework,
            launcher: configuration.build.testLauncher
        )
        var present: Set<TestingFramework> = []

        for library in TestBundle.allLibraries {
            let requests = invocation.requests(
                filter: probed.filter,
                mutantID: "",
                workingDirectory: sandbox.rootURL,
                timeout: configuration.build.timeout,
                options: TestBundleInvocation.Options(
                    libraries: [library],
                    stoppingAtFirstFailure: false,
                    reaching: reaching,
                    coverageDirectory: probed.coverage == nil ? nil : FileManager.default.temporaryDirectory
                )
            )

            for request in requests {
                let captured = try await launcher.launchCapturing(request)

                guard !TestBundleInvocation.reportsNoTests(exitCode: captured.exitCode, output: captured.output)
                else { continue }

                try requireBaselineToPass(exitCode: captured.exitCode, output: captured.output)
                present.insert(library)
                guard probed.coverage != nil else { continue }
                let measure = configuration.build.timeoutFactor > 0 && !configuration.build.reproducing
                let parsed = CoverageOutputParser().parse(captured.output, measuring: measure ? library : nil)
                probed.coverage?.merge(parsed.coverage)
                if !parsed.durations.isEmpty {
                    probed.baselineDurations[bundleURL, default: [:]].merge(parsed.durations) { first, _ in first }
                }
            }
        }

        return present
    }

    private func swiftTestRequest(in sandbox: Sandbox) -> ProcessRequest {
        ToolRequests.swiftTest(
            in: sandbox,
            filter: configuration.build.testTarget,
            environment: ["__SWIFT_MUTATION_TESTING_ACTIVE": ""],
            timeout: configuration.build.timeout
        )
    }

    private func validateBaseline(running request: ProcessRequest) async throws {
        let captured = try await launcher.launchCapturing(request)
        try requireBaselineToPass(exitCode: captured.exitCode, output: captured.output)
    }

    func requirePassing(_ outcome: TestRunOutcome, output: String) throws {
        switch outcome {
        case .testsSucceeded:
            return

        case .timedOut:
            throw BaselineError.didNotFinish(seconds: configuration.build.timeout)

        case .testsFailed, .crashed, .unviable, .buildFailed:
            MutantLogWriter(directory: configuration.reporting.keepLogsPath)?.write(baselineOutput: output)
            var failing = TestOutputParser().failingTests(in: output)
            if failing.isEmpty, case .testsFailed(let name) = outcome {
                failing = [name]
            }
            throw failing.isEmpty
                ? BaselineError.runFailed(output: output)
                : BaselineError.testsFailed(tests: failing)
        }
    }

    private func requireBaselineToPass(exitCode: Int32, output: String) throws {
        try requirePassing(SPMResultParser().parse(exitCode: exitCode, output: output), output: output)
    }
}
