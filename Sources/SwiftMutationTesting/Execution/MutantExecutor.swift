import Foundation

struct MutantExecutor: Sendable {

    struct Environment: Sendable {
        var sandboxFactory = SandboxFactory()
        var verifier = ApplicationVerifier()
        var testFilesHasher = TestFilesHasher()
        var reporter: (any ProgressReporter)?
        var timings = PhaseTimings()
        var now: @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now }
    }

    init(
        configuration: RunnerConfiguration,
        launcher: any ProcessLaunching,
        planJournal: PlanJournal? = nil,
        environment: Environment = Environment()
    ) {
        self.configuration = configuration
        self.launcher = launcher
        self.planJournal = planJournal
        self.environment = environment
    }

    private let configuration: RunnerConfiguration
    private let launcher: any ProcessLaunching
    private let planJournal: PlanJournal?
    private let environment: Environment

    private struct MutantRunContext {
        let deps: ExecutionDeps
        let input: RunnerInput
        let schema: SchemaSandbox
        let pool: SimulatorPool
        let artifact: BuildArtifact?
        let schemaBuildExcluded: [MutantDescriptor]
        let splitsOnSuiteFailure: Bool
    }

    private struct BatchState {
        let settingUp: Task<SimulatorPool, any Error>
        var checkedUnmutatedBuild = false
        var pool: SimulatorPool?

        func tearDown() async {
            if let pool {
                await pool.tearDown()
            } else if let pool = try? await settingUp.value {
                await pool.tearDown()
            }
        }
    }

    private struct BatchOutcome {
        var results: [ExecutionResult]
        var batches: [RunnerInput]
    }

    func execute(_ input: RunnerInput) async throws -> [ExecutionResult] {
        let reporter = environment.reporter ?? Self.progressReporter(for: configuration.reporting)

        let (cacheStore, metadata, testFiles) = try await prepareCacheStore(input: input)
        try await cacheStore.persist()
        try await cacheStore.persistMetadata(metadata)

        if let cached = await allCached(mutants: input.mutants, cacheStore: cacheStore) {
            await reporter.report(.loadedFromCache(results: cached))
            try await cacheStore.persist()
            try await cacheStore.persistMetadata(metadata)
            return cached
        }

        let deps = makeExecutionDeps(
            input: input, testFiles: testFiles, cacheStore: cacheStore, reporter: reporter
        )

        let sandbox = try await PhaseTimings.measure(.sandbox, in: deps.timings) {
            try await environment.sandboxFactory.create(
                projectPath: input.projectPath,
                schematizedFiles: input.schematizedFiles
            )
        }
        if !sandbox.isPersistent {
            SandboxCleaner.register(sandbox)
        }
        defer { SandboxCleaner.deregister() }

        let schema = SchemaSandbox(sandbox: sandbox, projectPath: input.projectPath, installed: input.schematizedFiles)
        let results: [ExecutionResult]
        do {
            results = try await run(input, in: schema, deps: deps, reporter: reporter)
        } catch {
            sandbox.release(keepingFor: configuration.build.reproduction)
            throw error
        }
        await PhaseTimings.measure(.teardown, in: deps.timings) {
            sandbox.release(keepingFor: configuration.build.reproduction)
        }
        try await cacheStore.persist()
        try await cacheStore.persistMetadata(metadata)

        return results
    }

    private func run(
        _ input: RunnerInput,
        in schema: SchemaSandbox,
        deps: ExecutionDeps,
        reporter: any ProgressReporter
    ) async throws -> [ExecutionResult] {
        let configuration = configuration
        let launcher = launcher
        var state = BatchState(
            settingUp: Task {
                let pool = try await SimulatorPool.make(for: configuration, launcher: launcher)
                try await pool.setUp()
                return pool
            }
        )

        do {
            let whole = try await runBatch(
                input, splitsOnSuiteFailure: true, schema: schema, deps: deps, state: &state
            )
            var results = whole.results

            for (offset, batch) in whole.batches.enumerated() {
                await reporter.report(
                    .schemaBatchStarted(index: offset + 1, count: whole.batches.count, limit: SchemaBatches().limit)
                )
                try await schema.install(batch.schematizedFiles)
                results += try await runBatch(
                    batch, splitsOnSuiteFailure: false, schema: schema, deps: deps, state: &state
                ).results
            }

            try Self.requireObservedActivation(in: results)
            await PhaseTimings.measure(.teardown, in: deps.timings) { await state.tearDown() }
            return results
        } catch {
            await state.tearDown()
            throw error
        }
    }

    private func runBatch(
        _ batch: RunnerInput,
        splitsOnSuiteFailure: Bool,
        schema: SchemaSandbox,
        deps: ExecutionDeps,
        state: inout BatchState
    ) async throws -> BatchOutcome {
        let sandbox = schema.sandbox
        try environment.verifier.verify(
            schematizedFiles: batch.schematizedFiles, mutants: batch.mutants,
            sandbox: sandbox, projectPath: batch.projectPath
        )

        let (artifact, schemaBuildExcluded) = try await buildArtifact(sandbox: sandbox, input: batch, deps: deps)
        if artifact == nil, !batch.mutants.isEmpty, !state.checkedUnmutatedBuild {
            try await PhaseTimings.measure(.unmutatedBuildCheck, in: deps.timings) {
                try await schema.restore()
                try await UnmutatedBuildCheck(configuration: configuration, stage: BuildStage(launcher: deps.launcher))
                    .verify(in: sandbox)
            }
            state.checkedUnmutatedBuild = true
        }

        let pool: SimulatorPool
        if let existing = state.pool {
            pool = existing
        } else {
            pool = try await awaitPool(state.settingUp, deps: deps)
            state.pool = pool
        }

        return try await runAllMutants(
            MutantRunContext(
                deps: deps,
                input: batch,
                schema: schema,
                pool: pool,
                artifact: artifact,
                schemaBuildExcluded: schemaBuildExcluded,
                splitsOnSuiteFailure: splitsOnSuiteFailure
            )
        )
    }

    private func awaitPool(
        _ settingUp: Task<SimulatorPool, any Error>, deps: ExecutionDeps
    ) async throws -> SimulatorPool {
        let pool = try await PhaseTimings.measure(.workers, in: deps.timings) { try await settingUp.value }
        await deps.reporter.report(.workersReady(count: pool.size, usesSimulators: pool.usesSimulators))
        return pool
    }

    private func prepareCacheStore(
        input: RunnerInput
    ) async throws -> (CacheStore, CacheStore.CacheMetadata, TestFilesHasher.Snapshot) {
        let cachePath = URL(fileURLWithPath: configuration.projectPath)
            .appendingPathComponent("\(CacheStore.directoryName)/results.json").path
        let cacheStore = CacheStore(
            storePath: cachePath, noCache: configuration.build.noCache, planJournal: planJournal
        )
        try await cacheStore.load()

        let selection = CacheTestSelection(configuration.build)
        if try await cacheStore.discard(unlessMadeWith: selection) {
            StandardError.write(
                "Note: the cache was made against other tests (another target, testing library, scheme, destination "
                    + "or xcodebuild arguments); every mutant will be tested again."
            )
        }

        let testFiles = environment.testFilesHasher.snapshot(projectPath: input.projectPath)
        let diff = try await cacheStore.changedTestFiles(current: testFiles.hashes)
        await cacheStore.invalidate(diff: diff)
        try await cacheStore.adoptCoverage(unless: diff, sourceHashes: input.sourceHashes, selection: selection)

        let metadata = CacheStore.CacheMetadata(
            testFileHashes: testFiles.hashes, testSelection: selection, sourceHashes: input.sourceHashes
        )
        return (cacheStore, metadata, testFiles)
    }

    private func makeExecutionDeps(
        input: RunnerInput,
        testFiles: TestFilesHasher.Snapshot,
        cacheStore: CacheStore,
        reporter: any ProgressReporter
    ) -> ExecutionDeps {
        let mutantCount = input.mutants.count
        let counter = MutationCounter(total: mutantCount)
        let resolver = KillerTestFileResolver(
            testFilePaths: testFiles.paths, projectPath: input.projectPath, read: { testFiles.contents[$0] }
        )
        return ExecutionDeps(
            launcher: launcher, cacheStore: cacheStore, reporter: reporter,
            counter: counter, killerTestFileResolver: resolver,
            targetedSuites: TargetedSuites.declared(in: testFiles.paths, read: { testFiles.contents[$0] }),
            timings: environment.timings, now: environment.now
        )
    }

    private func runAllMutants(
        _ context: MutantRunContext
    ) async throws -> BatchOutcome {
        let deps = context.deps
        let input = context.input
        let schema = context.schema
        let pool = context.pool
        let artifact = context.artifact
        let schemaBuildExcluded = context.schemaBuildExcluded
        let schematizable = input.mutants.filter { $0.isSchematizable }
        let incompatible = input.mutants.filter { !$0.isSchematizable }

        var results: [ExecutionResult] = []
        var batches: [RunnerInput] = []

        var reroutedToIncompatible: [MutantDescriptor] = []
        var sourceCache: [String: String] = [:]
        let rewriter = MutationRewriter()

        func reroute(_ mutants: [MutantDescriptor]) async {
            for mutant in mutants {
                if let rerouted = rewriteForIncompatible(mutant, rewriter: rewriter, sourceCache: &sourceCache) {
                    reroutedToIncompatible.append(rerouted)
                } else {
                    let recorder = ResultRecorder(deps: deps, keepLogsPath: configuration.reporting.keepLogsPath)
                    results.append(await recorder.record(mutant, status: .unviable))
                }
            }
        }

        await reroute(schemaBuildExcluded)

        let excludedIDs = Set(schemaBuildExcluded.map(\.id))
        let testableSchematizable = schematizable.filter { !excludedIDs.contains($0.id) }

        if let artifact {
            if let context = try await baselineContext(artifact: artifact, in: context) {
                results += try await runNormal(deps: deps, context: context, schematizable: testableSchematizable)
            } else {
                let remaining = input.excluding(excludedIDs).keeping(testableSchematizable)
                let split = context.splitsOnSuiteFailure ? SchemaBatches().split(remaining) : [remaining]
                await deps.reporter.report(.schemaSuiteFailed(splitting: split.count > 1))
                if split.count > 1 {
                    batches = split
                } else {
                    await reroute(testableSchematizable)
                }
            }
        } else if !testableSchematizable.isEmpty {
            results += try await runFallback(
                deps: deps, input: input.excluding(excludedIDs), pool: pool, schema: schema
            )
        }

        results += try await runIncompatible(
            deps: deps, mutants: incompatible + reroutedToIncompatible, pool: pool, importStyle: input.importStyle,
            schema: schema
        )

        return BatchOutcome(results: results, batches: batches)
    }

    private func baselineContext(
        artifact: BuildArtifact,
        in run: MutantRunContext
    ) async throws -> TestExecutionContext? {
        let (schema, pool, deps) = (run.schema, run.pool, run.deps)
        let sandbox = schema.sandbox
        let start = Date()
        do {
            let excluded = Set(run.schemaBuildExcluded.map(\.id))
            let instrumented = TestCoverage.sites(of: run.input.mutants.filter { !excluded.contains($0.id) })
            let probed = try await probeBaseline(
                in: sandbox, deps: deps, collects: run.splitsOnSuiteFailure, instrumented: instrumented,
                reaching: await reachingTestsLeft(in: run)
            )
            var context = TestExecutionContext(
                artifact: artifact, sandbox: sandbox, pool: pool,
                configuration: configuration,
                bundles: probed.bundles,
                testFilter: probed.filter,
                targetedSuites: deps.targetedSuites,
                coverage: await deps.cacheStore.coverage,
                baselineDurations: probed.baselineDurations
            )
            if case .xcode = configuration.build.projectType {
                let collecting =
                    run.splitsOnSuiteFailure && !configuration.build.noCache
                    && !(context.coverage?.covers(instrumented) ?? false)
                let collected = try await TestExecutionStage(deps: deps)
                    .requireXcodeBaselineToPass(in: context, collectingCoverage: collecting)
                if var collected, !collected.isEmpty {
                    collected.measured = instrumented
                    await deps.cacheStore.storeCoverage(collected)
                    context.coverage = await deps.cacheStore.coverage
                }
            }
            await deps.timings.record(.baseline, start: start)
            return context
        } catch is BaselineError {
            await deps.timings.record(.baseline, start: start)
            try await PhaseTimings.measure(.unmutatedSuiteCheck, in: deps.timings) {
                try await schema.restore()
                try await UnmutatedSuiteCheck(configuration: configuration, deps: deps).verify(in: sandbox, pool: pool)
            }
            return nil
        }
    }

    private func reachingTestsLeft(in run: MutantRunContext) async -> [TestReference]? {
        guard case .spm = configuration.build.projectType, !configuration.build.noCache,
            let coverage = await run.deps.cacheStore.coverage
        else { return nil }
        let excluded = Set(run.schemaBuildExcluded.map(\.id))
        var reaching: [TestReference] = []
        for mutant in run.input.mutants where await run.deps.cacheStore.cachedResult(for: mutant) == nil {
            switch coverage.reach(of: mutant) {
            case .unreached where mutant.isSchematizable && !excluded.contains(mutant.id):
                continue
            case .tests(let tests) where mutant.isSchematizable && !excluded.contains(mutant.id):
                reaching += tests.filter { !reaching.contains($0) }
            default:
                return nil
            }
        }
        return reaching.isEmpty ? nil : reaching
    }

    private func probeBaseline(
        in sandbox: Sandbox, deps: ExecutionDeps, collects: Bool, instrumented: Set<String>,
        reaching: [TestReference]?
    ) async throws -> BaselineProbe.Probed {
        guard case .spm = configuration.build.projectType else {
            return BaselineProbe.Probed(filter: configuration.build.testTarget)
        }
        let known = await deps.cacheStore.coverage
        let collecting = collects && !configuration.build.noCache && !(known?.covers(instrumented) ?? false)
        FileHandle.standardError.write(
            Data("SMT_TRACE collects=\(collects) noCache=\(configuration.build.noCache) known=\(known != nil) instrumented=\(instrumented.count) collecting=\(collecting)\n".utf8))
        let probed = try await BaselineProbe(configuration: configuration, launcher: deps.launcher)
            .probeTestBundles(in: sandbox, collectingCoverage: collecting, reaching: collecting ? nil : reaching)
        if var coverage = probed.coverage, !coverage.isEmpty {
            coverage.measured = instrumented
            await deps.cacheStore.storeCoverage(coverage)
        }
        return probed
    }

    static func requireObservedActivation(in results: [ExecutionResult]) throws {
        let measured = results.filter { $0.activated != nil }
        let killed = measured.filter { $0.status.isKill }

        guard !killed.isEmpty, !measured.contains(where: { $0.activated == true }) else { return }

        throw IntegrityError.activationNeverObserved(killed: killed.count)
    }

    static func progressReporter(for reporting: RunnerConfiguration.ReportingOptions) -> any ProgressReporter {
        var reporters: [any ProgressReporter] = reporting.quiet ? [] : [ConsoleProgressReporter()]
        if reporting.diagnostics == .xcode {
            reporters.append(DiagnosticsProgressReporter())
        }
        switch reporters.count {
        case 0: return SilentProgressReporter()
        case 1: return reporters[0]
        default: return CompositeProgressReporter(reporters: reporters)
        }
    }

    private func allCached(
        mutants: [MutantDescriptor],
        cacheStore: CacheStore
    ) async -> [ExecutionResult]? {
        guard !mutants.isEmpty else { return nil }

        var results: [ExecutionResult] = []
        for mutant in mutants {
            guard let result = await cacheStore.cachedResult(for: mutant) else { return nil }
            results.append(result)
        }

        return results
    }

    private func buildArtifact(
        sandbox: Sandbox,
        input: RunnerInput,
        deps: ExecutionDeps
    ) async throws -> (BuildArtifact?, [MutantDescriptor]) {
        await deps.reporter.report(.buildStarted)
        let start = Date()
        let stage = BuildStage(launcher: deps.launcher)

        switch configuration.build.projectType {
        case .xcode(let scheme, let destination):
            do {
                let artifact = try await stage.build(
                    sandbox: sandbox,
                    arguments: configuration.build.xcodeArguments,
                    scheme: scheme,
                    destination: destination,
                    timeout: configuration.build.buildTimeout
                )
                await deps.timings.record(.schemaBuild, start: start)
                await deps.reporter.report(.buildFinished(duration: Date().timeIntervalSince(start)))
                return (artifact, [])
            } catch BuildError.compilationFailed(_) {
                await deps.timings.record(.schemaBuild, start: start)
                return (nil, [])
            }

        case .spm:
            do {
                let artifact = try await stage.buildSPM(
                    sandbox: sandbox,
                    timeout: configuration.build.buildTimeout
                )
                await deps.timings.record(.schemaBuild, start: start)
                await deps.reporter.report(.buildFinished(duration: Date().timeIntervalSince(start)))
                return (artifact, [])
            } catch BuildError.compilationFailed(let output) {
                await deps.timings.record(.schemaBuild, start: start)
                return try await SchemaNarrower(
                    stage: stage, reporter: deps.reporter, buildTimeout: configuration.build.buildTimeout,
                    timings: deps.timings
                ).narrow(after: output, sandbox: sandbox, input: input, start: start)
            }
        }
    }

    private func runNormal(
        deps: ExecutionDeps,
        context: TestExecutionContext,
        schematizable: [MutantDescriptor]
    ) async throws -> [ExecutionResult] {
        try await TestExecutionStage(deps: deps).execute(mutants: schematizable, in: context)
    }

    private func runFallback(
        deps: ExecutionDeps,
        input: RunnerInput,
        pool: SimulatorPool,
        schema: SchemaSandbox
    ) async throws -> [ExecutionResult] {
        try await FallbackExecutor(deps: deps, configuration: configuration)
            .execute(input: input, pool: pool, in: schema)
    }

    private func runIncompatible(
        deps: ExecutionDeps,
        mutants: [MutantDescriptor],
        pool: SimulatorPool,
        importStyle: ImportStyle,
        schema: SchemaSandbox
    ) async throws -> [ExecutionResult] {
        guard !mutants.isEmpty else { return [] }

        try await schema.restore()
        return try await IncompatibleMutantExecutor(
            deps: deps, sandboxFactory: environment.sandboxFactory, importStyle: importStyle
        )
        .execute(mutants, configuration: configuration, pool: pool, reusing: schema.sandbox)
    }

    private func rewriteForIncompatible(
        _ mutant: MutantDescriptor,
        rewriter: MutationRewriter,
        sourceCache: inout [String: String]
    ) -> MutantDescriptor? {
        let source: String
        if let cached = sourceCache[mutant.filePath] {
            source = cached
        } else {
            guard let loaded = try? String(contentsOfFile: mutant.filePath, encoding: .utf8) else {
                return nil
            }
            sourceCache[mutant.filePath] = loaded
            source = loaded
        }

        let content = rewriter.rewrite(source: source, applying: MutationPoint(mutant))
        guard content != source else { return nil }

        var rewritten = mutant
        rewritten.mutatedSourceContent = content
        return rewritten
    }

}

extension MutationPoint {
    init(_ descriptor: MutantDescriptor) {
        self.init(
            operatorIdentifier: descriptor.operatorIdentifier,
            filePath: descriptor.filePath,
            line: descriptor.line,
            column: descriptor.column,
            utf8Offset: descriptor.utf8Offset,
            originalText: descriptor.originalText,
            mutatedText: descriptor.mutatedText,
            replacement: descriptor.replacementKind,
            description: descriptor.description
        )
    }
}
