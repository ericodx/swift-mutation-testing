import Foundation

struct TestExecutionStage: Sendable {
    let deps: ExecutionDeps
    var processorCount = ProcessInfo.processInfo.processorCount

    static let loadedTimeoutFactor: Double = 2
    private static let perRequestOverhead: Double = 3
    private static let minimumMeasuredTimeout: Double = 10

    static func stragglerConcurrency(processors: Int, concurrency: Int) -> Int {
        max(1, min(concurrency, processors / 2))
    }

    func execute(
        mutants: [MutantDescriptor],
        in context: TestExecutionContext
    ) async throws -> [ExecutionResult] {
        let timeout = context.configuration.build.timeout
        let concurrency = context.configuration.build.concurrency
        var results: [ExecutionResult] = []
        var timedOut: [MutantDescriptor] = []
        var killedUnactivated: [MutantDescriptor] = []
        let ordered = SlowestFirst.order(mutants, durations: await deps.cacheStore.durations(for: mutants))
        let alone = await toMeasure(mutants, in: context) <= 1

        try await PhaseTimings.measure(.mutants, in: deps.timings) {
            try await forEach(
                ordered, concurrency: concurrency,
                run: { mutant in
                    try await self.attempt(
                        mutant, in: context, timeout: alone ? timeout : timeout * Self.loadedTimeoutFactor,
                        settlesTimeouts: alone
                    )
                },
                collect: { attempt in
                    switch attempt {
                    case .settled(let result):
                        results.append(result)
                    case .timedOut(let mutant):
                        timedOut.append(mutant)
                    case .killedUnactivated(let mutant):
                        killedUnactivated.append(mutant)
                    }
                }
            )
        }

        try await PhaseTimings.measure(.stragglers, in: deps.timings) {
            try await forEach(
                timedOut, concurrency: Self.stragglerConcurrency(processors: processorCount, concurrency: concurrency),
                run: { mutant in try await self.runAgain(mutant, in: context, timeout: timeout) },
                collect: { result in results.append(result) }
            )
        }

        try await PhaseTimings.measure(.unactivatedKills, in: deps.timings) {
            try await forEach(
                killedUnactivated, concurrency: 1,
                run: { mutant in try await self.runAgain(mutant, in: context, timeout: timeout) },
                collect: { result in results.append(result) }
            )
        }

        let position = Dictionary(mutants.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        return results.sorted { position[$0.descriptor.id, default: .max] < position[$1.descriptor.id, default: .max] }
    }

    private func forEach<Element, Outcome: Sendable>(
        _ elements: [Element],
        concurrency: Int,
        run: @escaping @Sendable (Element) async throws -> Outcome,
        collect: (Outcome) -> Void
    ) async throws where Element: Sendable {
        try await withThrowingTaskGroup(of: Outcome.self) { group in
            var activeTasks = 0
            var iterator = elements.makeIterator()

            while activeTasks < concurrency, let element = iterator.next() {
                group.addTask { try await run(element) }
                activeTasks += 1
            }

            for try await outcome in group {
                collect(outcome)

                if let next = iterator.next() {
                    group.addTask { try await run(next) }
                }
            }
        }
    }

    private enum Attempt: Sendable {
        case settled(ExecutionResult)
        case timedOut(MutantDescriptor)
        case killedUnactivated(MutantDescriptor)
    }

    private func toMeasure(_ mutants: [MutantDescriptor], in context: TestExecutionContext) async -> Int {
        var count = 0
        for mutant in mutants where context.coverage?.reach(of: mutant) != .unreached {
            if await deps.cacheStore.cachedResult(for: mutant) == nil { count += 1 }
            if count > 1 { break }
        }
        return count
    }

    private func attempt(
        _ mutant: MutantDescriptor,
        in context: TestExecutionContext,
        timeout: Double,
        settlesTimeouts: Bool
    ) async throws -> Attempt {
        if let cached = await recorder(in: context).cached(mutant) {
            return .settled(cached)
        }

        if context.coverage?.reach(of: mutant) == .unreached {
            return .settled(
                await recorder(in: context).record(mutant, status: .noCoverage, activated: false)
            )
        }

        let (outcome, launched) = try await measure(
            mutant, in: context, timeout: timeout, firstAttempt: !settlesTimeouts
        )

        if case .timedOut = outcome, !settlesTimeouts {
            return .timedOut(mutant)
        }

        if outcome.asExecutionStatus.isKill, !launched.activated {
            return .killedUnactivated(mutant)
        }

        return .settled(
            await recordResult(mutant: mutant, outcome: outcome, launched: launched, in: context)
        )
    }

    private func runAgain(
        _ mutant: MutantDescriptor,
        in context: TestExecutionContext,
        timeout: Double
    ) async throws -> ExecutionResult {
        let (outcome, launched) = try await measure(mutant, in: context, timeout: timeout)
        return await recordResult(mutant: mutant, outcome: outcome, launched: launched, in: context)
    }

    @discardableResult
    func requireXcodeBaselineToPass(
        in context: TestExecutionContext, collectingCoverage: Bool = false
    ) async throws -> TestCoverage? {
        guard let plist = context.artifact.plist else { return nil }

        let timeout = context.configuration.build.timeout
        let coverageFile = collectingCoverage ? Self.coverageFile(in: context.sandbox) : nil
        defer { coverageFile.map { try? FileManager.default.removeItem(at: $0) } }

        let launched = try await launchOnAnySlot(
            plistData: plist.activating("", coverageFile: coverageFile?.path), in: context, timeout: timeout,
            arguments: Self.onlyTesting(reaching: nil, testTarget: context.configuration.build.testTarget)
                + (collectingCoverage ? Self.serialTesting : [])
        )
        defer { try? FileManager.default.removeItem(atPath: launched.xcresultPath) }

        let records = coverageFile.flatMap { try? String(contentsOf: $0, encoding: .utf8) } ?? ""
        let output = records.isEmpty ? launched.output : launched.output + "\n" + records
        let outcome = try await ResultParser(launcher: deps.launcher).parse(
            exitCode: launched.exitCode,
            output: launched.output,
            xcresultPath: launched.xcresultPath,
            timeout: timeout
        )
        try BaselineProbe(configuration: context.configuration, launcher: deps.launcher)
            .requirePassing(outcome, output: output)

        guard collectingCoverage else { return nil }
        let targets = plist.targetNames()
        return CoverageOutputParser(xcodeTargets: targets).parse(output).resolvingTargets(
            identifiers: await ResultParser(launcher: deps.launcher)
                .testIdentifiers(xcresultPath: launched.xcresultPath, timeout: timeout),
            targets: Set(targets.values)
        )
    }

    static let serialTesting = ["-parallel-testing-enabled", "NO"]

    static func onlyTesting(reaching: [TestReference]?, testTarget: String?) -> [String] {
        if let reaching {
            let ids = reaching.map(\.id).filter { id in testTarget.map { id == $0 || id.hasPrefix($0 + "/") } ?? true }
            if !ids.isEmpty { return ids.flatMap { ["-only-testing", $0] } }
        }
        return testTarget.map { ["-only-testing", $0] } ?? []
    }

    private static func coverageFile(in sandbox: Sandbox) -> URL {
        let url = sandbox.rootURL.appendingPathComponent("coverage-\(UUID().uuidString).log")
        FileManager.default.createFile(atPath: url.path, contents: nil)
        return url
    }

    private func measure(
        _ mutant: MutantDescriptor,
        in context: TestExecutionContext,
        timeout: Double,
        firstAttempt: Bool = false
    ) async throws -> (TestRunOutcome, TestLaunchResult) {
        guard let plist = context.artifact.plist else {
            return try await measureSPM(mutant, in: context, timeout: timeout, firstAttempt: firstAttempt)
        }

        let marker = ActivationMarker(for: mutant.id, in: context.sandbox)
        let reaching = context.configuration.build.reproducing ? nil : context.coverage.reaching(mutant)
        var launched = try await launchOnAnySlot(
            plistData: plist.activating(mutant.id, activationFile: marker.path), in: context, timeout: timeout,
            arguments: Self.onlyTesting(reaching: reaching, testTarget: context.configuration.build.testTarget)
        )
        launched.activated = marker.wasWritten()

        let outcome = try await ResultParser(launcher: deps.launcher).parse(
            exitCode: launched.exitCode,
            output: launched.output,
            xcresultPath: launched.xcresultPath,
            timeout: timeout
        )
        try? FileManager.default.removeItem(atPath: launched.xcresultPath)

        return (outcome, launched)
    }

    private func measureSPM(
        _ mutant: MutantDescriptor,
        in context: TestExecutionContext,
        timeout: Double,
        firstAttempt: Bool
    ) async throws -> (TestRunOutcome, TestLaunchResult) {
        let slot = try await context.pool.acquire()

        do {
            let measured = try await measureSPMTargetedFirst(
                mutant, in: context, timeout: timeout, firstAttempt: firstAttempt
            )
            await context.pool.release(slot)
            return measured
        } catch {
            await context.pool.release(slot)
            throw error
        }
    }

    private func measureSPMTargetedFirst(
        _ mutant: MutantDescriptor,
        in context: TestExecutionContext,
        timeout: Double,
        firstAttempt: Bool
    ) async throws -> (TestRunOutcome, TestLaunchResult) {
        var activated = false

        if !context.configuration.build.reproducing, let reaching = context.coverage.reaching(mutant) {
            let marker = ActivationMarker(for: mutant.id, in: context.sandbox)
            var launched = try await launchSPM(
                mutant: mutant, in: context, timeout: timeout,
                run: SPMRun(
                    filter: nil, bundles: context.bundles, activationFile: marker.path,
                    reaching: reaching, useMeasuredLimit: firstAttempt
                )
            )
            let outcome = SPMResultParser().parse(exitCode: launched.exitCode, output: launched.output)
            launched.activated = marker.wasWritten()
            return (outcome, launched)
        }

        if !context.configuration.build.reproducing,
            let suite = TargetedSuites.suite(for: mutant.filePath, among: context.targetedSuites)
        {
            let marker = ActivationMarker(for: mutant.id, in: context.sandbox)
            var targeted = try await launchSPM(
                mutant: mutant, in: context, timeout: timeout,
                run: SPMRun(filter: suite.name, bundles: context.bundles(declaring: suite), activationFile: marker.path)
            )
            let outcome = SPMResultParser().parse(exitCode: targeted.exitCode, output: targeted.output)
            activated = marker.wasWritten()
            targeted.activated = activated

            if outcome.isDetected { return (outcome, targeted) }
        }

        let marker = ActivationMarker(for: mutant.id, in: context.sandbox)
        var launched = try await launchSPM(
            mutant: mutant, in: context, timeout: timeout,
            run: SPMRun(
                filter: context.testFilter, bundles: context.bundles, activationFile: marker.path
            )
        )
        let outcome = SPMResultParser().parse(exitCode: launched.exitCode, output: launched.output)
        launched.activated = marker.wasWritten() || activated
        return (outcome, launched)
    }

    private func recordResult(
        mutant: MutantDescriptor,
        outcome: TestRunOutcome,
        launched: TestLaunchResult,
        in context: TestExecutionContext
    ) async -> ExecutionResult {
        await recorder(in: context).record(
            mutant, status: Self.classify(context.qualified(outcome.asExecutionStatus), activated: launched.activated),
            duration: launched.duration, output: launched.output, activated: launched.activated
        )
    }

    private func recorder(in context: TestExecutionContext) -> ResultRecorder {
        ResultRecorder(deps: deps, keepLogsPath: context.configuration.reporting.keepLogsPath)
    }

    static func classify(_ status: ExecutionStatus, activated: Bool) -> ExecutionStatus {
        status == .survived && !activated ? .noCoverage : status
    }

    private struct SPMRun {
        let filter: String?
        let bundles: [TestBundle]
        let activationFile: String
        var reaching: [TestReference]?
        var useMeasuredLimit = false

        func reaching(in bundle: TestBundle) -> [TestReference]? {
            TestBundle.tests(reaching, in: bundle.name, among: Set(bundles.map(\.name)))
        }
    }

    private func launchSPM(
        mutant: MutantDescriptor,
        in context: TestExecutionContext,
        timeout: Double,
        run: SPMRun
    ) async throws -> TestLaunchResult {
        let start = deps.now()
        let (requests, limit) = spmPlan(mutant: mutant, in: context, timeout: timeout, run: run)
        let captured = try await self.run(requests, start: start, limit: limit)
        return TestLaunchResult(
            exitCode: captured.exitCode, output: captured.output, xcresultPath: "",
            duration: elapsedSeconds(since: start)
        )
    }

    private func spmPlan(
        mutant: MutantDescriptor,
        in context: TestExecutionContext,
        timeout: Double,
        run: SPMRun
    ) -> (requests: [ProcessRequest], limit: Double) {
        let build = context.configuration.build
        guard !run.bundles.isEmpty else {
            let request = ToolRequests.swiftTest(
                in: context.sandbox, filter: run.filter,
                environment: TestBundleInvocation.environment(mutantID: mutant.id, activationFile: run.activationFile),
                timeout: timeout
            )
            return ([build.reproducing ? request : request.stopping(at: .firstTestFailure)], timeout)
        }

        let selections = run.bundles.flatMap { bundle in
            TestBundleInvocation(
                bundleURL: bundle.url, framework: build.testingFramework, launcher: build.testLauncher,
                layout: bundle.layout, xctestListing: bundle.xctestListing
            )
                .selections(
                    filter: run.filter, mutantID: mutant.id, workingDirectory: context.sandbox.rootURL,
                    timeout: timeout,
                    options: TestBundleInvocation.Options(
                        libraries: bundle.libraries, stoppingAtFirstFailure: !build.reproducing,
                        activationFile: run.activationFile, reaching: run.reaching(in: bundle)
                    )
                )
        }
        let requests = selections.map(\.request)
        guard run.useMeasuredLimit, let reaching = run.reaching,
            let limit = measuredLimit(for: reaching, selections: selections, in: context)
        else {
            return (requests, timeout)
        }
        return (requests, limit)
    }

    private func measuredLimit(
        for reaching: [TestReference], selections: [TestBundleInvocation.Selection], in context: TestExecutionContext
    ) -> Double? {
        let build = context.configuration.build
        guard build.timeoutFactor > 0, !build.noCache, !context.baselineDurations.isEmpty,
            !selections.isEmpty else { return nil }

        var remaining = Set(reaching)
        var seconds = 0.0
        for selection in selections {
            guard let samples = context.baselineDurations[selection.bundleURL] else { return nil }
            for test in Set(selection.tests) {
                guard remaining.remove(test) != nil, let duration = samples[test],
                    duration.isFinite, duration > 0 else { return nil }
                seconds += duration
            }
        }
        let estimate = build.timeoutFactor * seconds + Self.perRequestOverhead * Double(selections.count)
        guard remaining.isEmpty, estimate.isFinite else { return nil }
        return min(build.timeout, max(Self.minimumMeasuredTimeout, estimate))
    }

    private func run(
        _ requests: [ProcessRequest], start: ContinuousClock.Instant, limit: Double
    ) async throws -> (exitCode: Int32, output: String) {
        var combined = ""

        for request in requests {
            try Task.checkCancellation()
            let remaining = limit - elapsedSeconds(since: start)
            guard remaining > 0 else {
                return (exitCode: SPMResultParser.timedOutExitCode, output: combined)
            }

            let captured = try await deps.launcher.launchCapturing(request.withTimeout(remaining))
            try Task.checkCancellation()
            guard captured.exitCode != TestBundleInvocation.noTestsExitCode else { continue }

            combined += combined.isEmpty ? captured.output : "\n" + captured.output

            guard captured.exitCode == 0 else { return (exitCode: captured.exitCode, output: combined) }
        }

        return (exitCode: 0, output: combined)
    }

    private func elapsedSeconds(since start: ContinuousClock.Instant) -> Double {
        start.duration(to: deps.now()) / .seconds(1)
    }

    private func launchOnAnySlot(
        plistData: Data,
        in context: TestExecutionContext,
        timeout: Double,
        arguments: [String]
    ) async throws -> TestLaunchResult {
        let slot = try await context.pool.acquire()
        do {
            let launched = try await launch(
                plistData: plistData, slot: slot, in: context, timeout: timeout, arguments: arguments
            )
            await context.pool.release(slot)
            return launched
        } catch {
            await context.pool.release(slot)
            throw error
        }
    }

    private func launch(
        plistData: Data,
        slot: SimulatorSlot,
        in context: TestExecutionContext,
        timeout: Double,
        arguments: [String]
    ) async throws -> TestLaunchResult {
        let baseURL =
            context.artifact.xctestrunURL?.deletingLastPathComponent()
            ?? context.sandbox.rootURL
        let xctestrunURL = baseURL.appendingPathComponent("\(UUID().uuidString).xctestrun")
        let xcresultPath = context.sandbox.rootURL
            .appendingPathComponent("\(UUID().uuidString).xcresult").path

        defer { try? FileManager.default.removeItem(at: xctestrunURL) }

        try plistData.write(to: xctestrunURL)

        let arguments =
            [
                "test-without-building",
                "-xctestrun", xctestrunURL.path,
                "-destination", slot.destination,
                "-resultBundlePath", xcresultPath,
                "-derivedDataPath", context.artifact.derivedDataPath,
            ] + ToolRequests.noTestDiagnostics + arguments
            + ToolRequests.withoutTestPlan(context.configuration.build.xcodebuildArguments)

        let start = Date()
        let captured = try await deps.launcher.launchCapturing(
            ToolRequests.xcodebuild(arguments, in: context.sandbox, timeout: timeout)
        )

        return TestLaunchResult(
            exitCode: captured.exitCode,
            output: captured.output,
            xcresultPath: xcresultPath,
            duration: Date().timeIntervalSince(start)
        )
    }
}
