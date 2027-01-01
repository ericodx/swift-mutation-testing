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
        let all = try await bundles(for: urls, in: sandbox)
        let names = Set(all.map(\.name))

        for bundle in all {
            let libraries = try await probeLibraries(
                of: bundle, in: sandbox, probed: &probed,
                reaching: TestBundle.tests(reaching, in: bundle.name, among: names)
            )
            if !libraries.isEmpty {
                probed.bundles.append(
                    TestBundle(url: bundle.url, libraries: libraries, xctestListing: bundle.xctestListing)
                )
            }
        }

        if probed.bundles.isEmpty {
            probed.bundles = all
        }
        return probed
    }

    func bundles(for urls: [URL], in sandbox: Sandbox) async throws -> [TestBundle] {
        var bundles: [TestBundle] = []
        for url in urls {
            let listing = TestProductLayout(of: url) == .executable ? try await listing(of: url, in: sandbox) : nil
            bundles.append(TestBundle(url: url, libraries: TestBundle.allLibraries, xctestListing: listing))
        }
        return bundles
    }

    private func listing(of productURL: URL, in sandbox: Sandbox) async throws -> [String]? {
        let request = TestBundleInvocation.listingRequest(
            of: productURL, workingDirectory: sandbox.rootURL, timeout: configuration.build.timeout
        )
        let captured = try await launcher.launchCapturing(request)
        guard captured.exitCode == 0 else { return nil }
        return TestBundleInvocation.parseListing(captured.output)
    }

    private func probeLibraries(
        of bundle: TestBundle,
        in sandbox: Sandbox,
        probed: inout Probed,
        reaching: [TestReference]?
    ) async throws -> Set<TestingFramework> {
        let bundleURL = bundle.url
        let invocation = TestBundleInvocation(
            bundleURL: bundleURL, framework: configuration.build.testingFramework,
            launcher: configuration.build.testLauncher, layout: bundle.layout, xctestListing: bundle.xctestListing
        )
        var present: Set<TestingFramework> = []

        for library in TestBundle.allLibraries {
            if library == .xctest, bundle.xctestListing?.isEmpty == true { continue }
            let streams = probed.coverage != nil && library == .swiftTesting && bundle.layout == .executable
            let stream = streams ? try CoverageStream.make(in: FileManager.default.temporaryDirectory) : nil
            defer { stream?.remove() }
            let requests = invocation.requests(
                filter: probed.filter,
                mutantID: "",
                workingDirectory: sandbox.rootURL,
                timeout: configuration.build.timeout,
                options: TestBundleInvocation.Options(
                    libraries: [library],
                    stoppingAtFirstFailure: false,
                    reaching: reaching,
                    coverageDirectory: probed.coverage == nil ? nil : FileManager.default.temporaryDirectory,
                    coverageStreamURL: stream?.url
                )
            )

            for request in requests {
                let drain = stream?.drain()
                var captured = try await launcher.launchCapturing(request)
                if let stream, let drain {
                    stream.release()
                    captured.output += "\n" + (await drain.value)
                }

                var trace = "SMT_TRACE probe \(bundle.name) \(library) layout=\(bundle.layout) "
                trace += "collecting=\(probed.coverage != nil) exit=\(captured.exitCode) bytes=\(captured.output.utf8.count) "
                let markerCount = captured.output.components(separatedBy: SupportDeclarations.reachedMarker).count - 1
                trace += "markers=\(markerCount) "
                trace += "env=\(request.additionalEnvironment[SupportDeclarations.coverageEnvironmentVariable] ?? "-") "
                trace += "out=\(request.outputURL?.path ?? "-") args=\(request.arguments) "
                let head = String(captured.output.prefix(400)).replacingOccurrences(of: "\n", with: "⏎")
                trace += "head=\(head)\n"
                FileHandle.standardError.write(Data(trace.utf8))
                guard !TestBundleInvocation.reportsNoTests(exitCode: captured.exitCode, output: captured.output)
                else { continue }

                try requireBaselineToPass(exitCode: captured.exitCode, output: captured.output)
                present.insert(library)
                guard probed.coverage != nil else { continue }
                let measure = configuration.build.timeoutFactor > 0 && !configuration.build.reproducing
                let parsed = CoverageOutputParser(xctestListing: bundle.xctestListing)
                    .parse(captured.output, measuring: measure ? library : nil)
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
