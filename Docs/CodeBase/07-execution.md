# Execution

← [Sandbox & Build](06-sandbox-build.md) | Next: [Result Parsing & Cache →](08-result-parsing-cache.md)

---

## Execution/MutantExecutor.swift

```swift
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
    )
    func execute(_ input: RunnerInput) async throws -> [ExecutionResult]
    static func requireObservedActivation(in results: [ExecutionResult]) throws
}
```

Entry point for the execution pipeline. Orchestrates sandbox creation, build, simulator pool setup, and test execution for both schematizable and incompatible mutants. Supports both Xcode and SPM project types.

`Environment` holds the collaborators a run works through, each the real one unless a test hands in another. With no `reporter`, `progressReporter(for:)` builds one from the reporting options: a `ConsoleProgressReporter` unless `--quiet`, a `DiagnosticsProgressReporter` under `--diagnostics xcode`, both behind a `CompositeProgressReporter` when both apply, and a `SilentProgressReporter` when neither does. The all-cached shortcut reports `.loadedFromCache(results:)` with the verdicts themselves, so the diagnostics reporter prints the cached survivors too. The `sandboxFactory` is also the one `IncompatibleMutantExecutor` is given. `timings` is the `PhaseTimings` every phase of the run records into, handed on through `ExecutionDeps`; `RunCommand` passes its own so it can read the entries back for the summary.

The work that used to live inline here is split across types of its own: `SchemaNarrower` retries a schematized SPM build that does not compile, `UnmutatedBuildCheck` builds the unmutated project when the schema leaves no artifact, `BaselineProbe` runs the unmutated suite, `SimulatorPool.make(for:launcher:)` picks the pool, and every verdict goes through `ResultRecorder`. `execute` itself only prepares the cache, returns early when every mutant is cached, builds the `ExecutionDeps` — `TargetedSuites.declared(in:read:)` over the test files the cache snapshot already read — creates the sandbox — a kept slot of the project when the factory has `warm`, a throwaway one otherwise — registers it with `SandboxCleaner` only when it is a throwaway one (a kept sandbox is not removed on a signal; its lock dies with the process), wraps it in a `SchemaSandbox` that knows which schemas it holds, and persists the cache; the private `run(_:in:deps:reporter:)` runs every mutant against the whole schema through `runBatch` — which verifies the sandbox, builds it and runs the mutants of its input — then runs each schema batch that run asked for — installing its schemas in the sandbox (`SchemaSandbox.install`) first — the same way; the pool's `make` and `setUp` run in a task `run` starts before its first `runBatch` — cloning and booting simulators is CoreSimulator work, not compilation, so it overlaps the schema build — and `runBatch` awaits it once, after the first build that needs it (`awaitPool`, which times the wait as `workers` and reports `workersReady` where it did before; `BatchState.tearDown` awaits the task before tearing the pool down, so a build that fails first still leaves no clone behind), and activation is checked over every batch's results, the pool torn down whether it throws or not. The sandbox is released through `release(keepingFor:)`, which keeps it for a reproduction — timed as `teardown` when the run returns, untimed when it throws; the `defer` only deregisters it from `SandboxCleaner`. `prepareCacheStore` also adopts the coverage map `metadata.json` holds when no test file changed, `RunnerInput.sourceHashes` match and the test selection is the one it was measured against (`CacheStore.adoptCoverage`), and `baselineContext` has the baseline collect one when the store has none and the run is not `--no-cache` — only for the whole schema's run (`MutantRunContext.splitsOnSuiteFailure`), never for a batch, whose schema holds only some of the dispatches — through `probeBaseline` and `BaselineProbe` on the SPM path and through `requireXcodeBaselineToPass(in:collectingCoverage:)` on the Xcode one, and stores what it got unless it is empty; the context then carries `CacheStore.coverage`, whichever way it came.

```mermaid
flowchart TD
    IN["RunnerInput"] --> PREP["prepareCacheStore<br>granular invalidation"]
    PREP --> CACHE{"all results cached?"}
    CACHE -- yes --> RETURN["return cached results"]
    CACHE -- no --> DEPS["makeExecutionDeps<br>TargetedSuites.declared"]
    DEPS --> SANDBOX["SandboxFactory.create<br>schematized sandbox"]
    SANDBOX --> REG["SandboxCleaner.register<br>a throwaway sandbox only"]
    REG --> POOLTASK["Task: SimulatorPool.make, setUp<br>clones and boots while the build runs"]
    REG --> VERIFY["ApplicationVerifier.verify"]
    VERIFY -- "a mutant is missing" --> ABORTI["throw IntegrityError<br>run ends"]
    VERIFY -- "every mutant present" --> BUILD["BuildStage.build / buildSPM"]
    BUILD -- success --> POOL["await the pool task<br>report workersReady<br>first build only"]
    BUILD -- timedOut --> ABORT["throw BuildError<br>run ends"]
    BUILD -- "compilationFailed, Xcode" --> CLEAN{"SchemaSandbox.restore<br>UnmutatedBuildCheck<br>does the unmutated project<br>build, in the same sandbox?"}
    BUILD -- "compilationFailed, SPM" --> RETRY["SchemaNarrower.narrow<br>regenerate the schema without<br>the mutants the compiler blamed"]
    RETRY -- rebuilt --> POOL
    RETRY -- "nothing to exclude" --> CLEAN
    CLEAN -- yes --> POOL
    CLEAN -- no --> ABORTU["throw BaselineError.buildFailed<br>run ends"]
    POOL --> ART{"build artifact?"}
    ART -- "none, schematizable mutants left" --> FALLBACK["FallbackExecutor<br>one file at a time<br>in the schema sandbox"]
    ART -- "yes, SPM" --> PROBE{"SPM: BaselineProbe runs each<br>testing library once on the<br>unmutated sandbox"}
    PROBE -- "a library fails, crashes or hangs" --> SUITE{"SchemaSandbox.restore<br>UnmutatedSuiteCheck<br>does the suite pass on the<br>unmutated build, in the same sandbox?"}
    SUITE -- no --> ABORTB["throw BaselineError<br>run ends"]
    SUITE -- yes --> SPLIT{"SchemaBatches.split<br>whole schema, a function body<br>over 16 mutants?"}
    SPLIT -- yes --> BATCHES["report schemaSuiteFailed(splitting: true)<br>the batches join the queue"]
    SPLIT -- "no, or already a batch" --> REROUTE["report schemaSuiteFailed(splitting: false)<br>the mutants join the<br>incompatible path"]
    BATCHES --> INCOMPAT
    REROUTE --> INCOMPAT
    ART -- "yes, Xcode" --> XBASE{"TestExecutionStage runs the<br>unmutated .xctestrun once"}
    XBASE -- "fails, crashes or hangs" --> SUITE
    XBASE -- passes --> NORMAL
    PROBE -- passes --> NORMAL["TestExecutionStage<br>schematizable mutants"]
    NORMAL --> INCOMPAT["SchemaSandbox.restore<br>IncompatibleMutantExecutor<br>incompatible and rerouted mutants<br>the schema sandbox leads the warm ones"]
    FALLBACK --> INCOMPAT
    ART -- "none, nothing left" --> INCOMPAT
    INCOMPAT --> NEXT{"another batch?"}
    NEXT -- yes --> INSTALL["report schemaBatchStarted<br>SchemaSandbox.install<br>the batch's schemas"]
    INSTALL --> VERIFY
    NEXT -- no --> OBSERVED{"kills, but no mutant's<br>code ever seen running?"}
    OBSERVED -- yes --> ABORTI
    OBSERVED -- no --> TEARDOWN["pool.tearDown<br>sandbox.release(keepingFor:)<br>cacheStore.persist<br>SandboxCleaner.deregister"]
    TEARDOWN --> RESULTS[["[ExecutionResult]"]]
```

**Baseline validation:** before any mutant runs, the suite runs once with no mutant selected — the schema falls through to its `default` branch, so this is the original code. A kill verdict only means something if the same tests pass unmutated: a suite that already fails kills every mutant it reaches and produces a flattering score with nothing in the report to show it. Anything other than a passing suite throws `BaselineError` and ends the run. On SPM the run is `BaselineProbe`'s; on Xcode it is `TestExecutionStage.requireXcodeBaselineToPass`, which used to be missing: a failing suite killed every mutant there. Both decide through `BaselineProbe.requirePassing`.

**Normal path:** builds once, runs `TestExecutionStage` for all schematizable mutants in parallel, then re-runs any mutant that timed out, and any kill without activation, before reporting it.

**Schema batches:** each `case` of a function's dispatch holds a full copy of its body, and a debug build gives every copy's locals their own stack slots, so a function's frame grows with its mutant count: on Euclid, a local function of 6.1 KB took 471 KB with 79 mutants, and with its caller at 342 KB it overflowed the 512 KB stack of a `DispatchQueue.concurrentPerform` thread, killing the unmutated suite. Batches are built only on that symptom, a suite that fails against the whole schema and passes without it: splitting every run up front cost swift-cpd three more runs of its suite, 4% of the run, with nothing to fix. Then `SchemaBatches` splits what is left to test of the whole schema — its testable schematizable mutants, without the ones narrowing took out, which run one by one as before — into batches of at most `SchemaBatches.mutantsPerFunction` (16) mutants of any function body, so no frame grows past 17 times its size. Each batch rewrites its files in the same sandbox, so its build is incremental, and is checked, built, narrowed, baseline-tested and run on its own; a batch is never split again. `.schemaBatchStarted` names each batch.

**Suite that fails only against the schema:** when the unmutated suite fails, crashes or hangs against a schema build, `UnmutatedSuiteCheck` runs it against the unmutated project: the schema sandbox restored — every schema linked back to its original — and rebuilt incrementally. If it fails there too, that error ends the run, as it always did. If it passes, the schema is what broke it — a frame still too deep, for one — so the run reports `.schemaSuiteFailed` and, instead of ending with a `BaselineError` about a suite that is fine, tests the mutants another way: in schema batches when the whole schema fails and a function body holds more than 16 mutants, otherwise on the incompatible path, one build each. The check costs an incremental build and a run of the suite, only on that path; the next batch, or the incompatible path, writes what it needs over the restored sandbox, so nothing is written back after the check.

**Unmutated build:** when the schematized build leaves no artifact and the run has mutants, `UnmutatedBuildCheck` builds the unmutated project, once per run (a schema batch whose build also leaves no artifact does not repeat it), before any mutant is marked, in the schema sandbox restored to the originals and rebuilt incrementally — the fallback and the incompatible path that follow need it restored anyway. A project that does not build at all — a missing dependency, a plugin that cannot run, a broken file — would otherwise send every mutant to the fallback and the incompatible path, fail every build there, and report every mutant unviable: a run with nothing measured that read as a perfect score. The check ends the run with `BaselineError.buildFailed` instead. It costs an incremental build only on the path where the schema already failed; it used to build a clean sandbox cold.

**Fallback path:** triggered when `BuildStage` throws `compilationFailed` on the Xcode path, or on the SPM path when `SchemaNarrower` finds no mutant to blame, once `UnmutatedBuildCheck` has passed, and only when schematizable mutants remain besides the ones narrowing took out. Delegates to `FallbackExecutor`, which installs one schematized file at a time in the schema sandbox and rebuilds it incrementally. Mutants in files that still fail to compile are marked `.unviable`. The fallback gets `input.excluding(_:)` with the ids narrowing took out: those mutants already go to the incompatible path, and before this each of them got a second verdict from the fallback.

**Incompatible path:** always runs after the schematizable path, when there is a mutant for it. The schema sandbox is restored first and handed to `IncompatibleMutantExecutor` as its first warm sandbox, built incrementally where a clean one would be built cold; the sandbox stays `MutantExecutor`'s to release. Mutants `SchemaNarrower` took out of the schema join it, rewritten with `MutationRewriter` from the original file; one whose rewrite leaves the source unchanged is recorded `.unviable` through `ResultRecorder`.

**Integrity:** `ApplicationVerifier` runs right after the sandbox is created and before anything is built, and `requireObservedActivation(in:)` runs over the results: when at least one measured mutant was killed and no measured mutant recorded activation, the run ends with `IntegrityError.activationNeverObserved` — the marker cannot be written here, or the suite fails on its own, and either way no verdict can be trusted. The verifier is `Environment.verifier`, so a test can hand in another, and `requireObservedActivation(in:)` is static so a test can call it on its own.

```swift
extension MutationPoint {
    init(_ descriptor: MutantDescriptor)
}
```

Turns a descriptor back into the point `MutationRewriter` applies, field for field: operator, path, line, column, UTF-8 offset, original and mutated text, replacement kind and description. `MutantExecutor` uses it to rewrite a mutant narrowing took out of the schema from its original file, and `SchemaNarrower` to regenerate a narrowed file's schema without the mutants it excludes.

---

## Execution/SchemaNarrower.swift

```swift
struct SchemaNarrower: Sendable {
    let stage: BuildStage
    let reporter: any ProgressReporter
    let buildTimeout: Double
    var timings: PhaseTimings?

    func narrow(
        after output: String,
        sandbox: Sandbox,
        input: RunnerInput,
        start: Date,
        alreadyExcluded: [MutantDescriptor] = []
    ) async throws -> (BuildArtifact?, [MutantDescriptor])

    static func errorLocations(in output: String, under root: String) -> [(path: String, line: Int)]

    static func excludeProblematicMutants(
        sandboxPath: String,
        originalPath: String,
        errorOutput: String,
        mutantsInFile: [MutantDescriptor],
        importStyle: ImportStyle
    ) throws -> [MutantDescriptor]

    static func regeneratedSchema(
        originalPath: String, keeping mutants: [MutantDescriptor], importStyle: ImportStyle = .implicit
    ) -> String?
}
```

Narrows a schematized SPM build that does not compile. `narrow` reads the sandbox files the compiler blamed (`<sandbox>/….swift:<line>:`, through `errorLocations(in:under:)`, which `BuildStage.isStale` uses too), and for each one that maps back to a project file holding schematizable mutants — the mutants indexed by canonical path once per round, not resolved again for every blamed file — calls `excludeProblematicMutants`: from every error line it walks up to the nearest `case "<mutant id>":` and takes those mutants out. Only errors count: a line labelled `warning:`, `note:` or `remark:`, before its path or after its line and column, with or without colour codes, blames no mutant. A warning such as an unused value is common in a mutant's `case` and does not stop the build, and blaming it sent mutants that compile to a build of their own: on swift-cpd, 38 of the 48 mutants narrowing took out. Which warnings appear also depends on which compile jobs ran before the build stopped, so the excluded set changed from run to run. Only the dispatch's own lines count, the unindented `switch __swiftMutationTestingID_<suffix> {` and `default:`: a `switch` or `default:` in the user's code, copied into each mutant's `case`, is passed over, so an error on or under one is still blamed on its mutant. A local function inside a mutated function has a dispatch of its own, nested in every `case` of the enclosing one; going up, its `default:` opens a dispatch to skip and its `switch` closes it, and a `case` in between is not the one around the error. A dispatch's `switch` reached with none open ends the walk, since the error then sits above the dispatch's first `case`. An error under the outermost `default:` therefore blames no mutant. The closing braces are the exception, read by `DispatchEndings` from the parsed schema: the `}` that closes a dispatch's `switch`, and the `}` that closes the function, closure or accessor the dispatch ends, blame every `case` of that dispatch. That is where the compiler reports a `missing return` when one mutant's body falls off the end, and the line says nothing about which one, so the mutants of that function go and the rest of the file stays in the shared build. Walking up from there used to leave the dispatch and blame a `case` of the function above, or none, and the whole file was built one mutant at a time. Stopping at the first `switch` or `default:`, as the walk once did, blamed no mutant for any of these errors and excluded the whole file. `regeneratedSchema` rebuilds the file's schema from the original source with the mutants kept (reading each one's index with `MutantID.index(of:)`) and writes it over the sandbox copy, wrapped by `LintSuppression.wrapping`. It is given the mutants' own `filePath`, not the symlink-resolved path `narrow` matched the error against: the support block's suffix is a hash of the path the schema was generated for, and the coverage map's keys are made from the descriptors' paths, so a narrowed file regenerated under `/private/tmp/…` where the first schema said `/tmp/…` would record its reaches under a suffix no mutant has — on swift-cpd that made every mutant of the narrowed files `noCoverage`. A schema whose generation discarded a kept mutant counts as one that cannot be regenerated: `ApplicationVerifier` does not run again on a narrowed file, and that mutant would be tested against a build without its `case` and reported `NoCoverage`. When no error line lands in a mutant's `case`, or the schema cannot be regenerated, the sandbox file goes back to a symlink to the original (`SandboxLink.restore`) and every mutant of the file is excluded. A link that cannot be restored throws `IntegrityError.sourceNotRestored`, and a narrowed schema that cannot be written throws its write error: both used to be ignored, leaving the broken schema in the sandbox to fail every later build. It then reports `.schemaNarrowed`, builds again — each round recorded as `schemaNarrowing` in `timings`, from the rebuild's start — and recurses with what it has excluded so far, until a build compiles or no new mutant is blamed — then it answers no artifact, and `MutantExecutor` falls back to `FallbackExecutor`.

---

## Execution/DispatchEndings.swift

```swift
struct DispatchEndings {
    init(source: String)
    func mutantIDs(endingAt line: Int, among ids: Set<String>) -> Set<String>
}
```

Finds where a schema's dispatches end, so `SchemaNarrower.excludeProblematicMutants` can blame an error on a closing brace. It parses the schema once and collects every `switch` whose subject starts with `SupportDeclarations.identifierPrefix`, with the ids of its `case "<mutant id>":` labels. `mutantIDs(endingAt:among:)` answers the ids of every dispatch that ends on the given line, restricted to `ids`: a dispatch ends on the line of its `switch`'s closing `}`, and on the line of the `}` that closes the function, closure or accessor it is the last statement of (the walk up from the `switch` skips only statement wrappers, and the enclosing node's last token must be a `}`). An empty answer means the line closes no dispatch, and the caller walks up to the nearest `case` as before.

---

## Execution/UnmutatedBuildCheck.swift

```swift
struct UnmutatedBuildCheck: Sendable {
    let configuration: RunnerConfiguration
    let stage: BuildStage

    func verify(in sandbox: Sandbox) async throws
}
```

Builds the project without any mutation through `BuildStage.build` or `buildSPM`, in the sandbox it is given: `MutantExecutor` hands it the schema sandbox restored (`SchemaSandbox.restore`), so the build is incremental and no second sandbox is created, built cold and released. It used to make a clean sandbox of its own. `MutantExecutor` calls it only when the schematized build left no artifact and the run has mutants.

| Outcome | Result |
|---|---|
| The build succeeds | Returns; the fallback and incompatible paths decide which mutants are unviable |
| `BuildError.xctestrunNotFound` | Returns: the project compiled, which is all the check asks |
| `BuildError.compilationFailed(output:)` | Writes the output as `baseline.log` under `--keep-logs`, and throws `BaselineError.buildFailed(output:)` |
| `BuildError.timedOut` or any other error | Propagates, as a timed-out schematized build does |

---

## Execution/SchemaBatches.swift

```swift
struct SchemaBatches: Sendable {
    static let mutantsPerFunction = 16

    var limit = Self.mutantsPerFunction

    func split(_ input: RunnerInput) -> [RunnerInput]
}
```

Splits a run into schema builds that each hold at most `limit` mutants of any one function body. For every schematized file it parses the original source and groups the file's schematizable mutants by `FunctionBodyScopes.innermostScope(containing:)`, the scope `SchemataGenerator` gives each one its `case` in, ordered by `MutantID.ordered(_:by:)`; the n-th mutant of a scope goes to batch `n / limit`. A file whose every scope fits stays as it is, in the first batch. A file that splits gets each batch's schema from `SchemaNarrower.regeneratedSchema`; when any of them cannot be regenerated the file is not split, rather than losing that batch's mutants. The first batch also carries every incompatible mutant and every mutant of a file that did not split. With nothing to split, the result is `[input]`.

---

## Execution/SchemaInstaller.swift

```swift
struct SchemaInstaller: Sendable {
    let sandbox: Sandbox
    let projectPath: String

    func install(_ files: [SchematizedFile], replacing previous: [SchematizedFile]) throws
}
```

Puts a batch's schemas in the sandbox the previous batch built. Each file is written over its sandbox copy, wrapped by `LintSuppression.wrapping`, at the path `ApplicationVerifier` reads (the sandbox root plus the file's canonical path under the canonical project root), whatever is at the path removed first — a link to the original is removed, never written through; each file of `previous` the batch leaves out goes back to a link to its original through `SandboxLink.restore`. A file outside the project throws `IntegrityError.schemaNotApplied`. `SchemaSandbox` is the one caller.

---

## Execution/SchemaSandbox.swift

```swift
actor SchemaSandbox {
    nonisolated let sandbox: Sandbox
    private(set) var installed: [SchematizedFile]

    init(sandbox: Sandbox, projectPath: String, installed: [SchematizedFile])

    func install(_ files: [SchematizedFile]) throws
    func restore() throws
}
```

The schema sandbox of a run, with what it holds. `MutantExecutor` makes one around the sandbox `SandboxFactory.create(projectPath:schematizedFiles:)` filled with the whole schema, and every later state goes through it: `install` puts a set of schemas in place of whatever is installed — through `SchemaInstaller`, so the files the set leaves out are linked back — and `restore` installs nothing, which links every file back to its original: the unmutated project. The sandbox is then rebuilt incrementally by whoever needed the state, rather than a clean sandbox being created and built cold: `UnmutatedBuildCheck` and `UnmutatedSuiteCheck` after a `restore`, `FallbackExecutor` after installing one file at a time, `IncompatibleMutantExecutor` after a `restore`, as its first warm sandbox, and the next schema batch after installing its files. Nothing is written back after a check: the next step installs what it needs. An actor, since the fallback and the executor change it in turn; `sandbox` is `nonisolated` so the paths that only read the root need no `await`.

---

## Execution/UnmutatedSuiteCheck.swift

```swift
struct UnmutatedSuiteCheck: Sendable {
    let configuration: RunnerConfiguration
    let deps: ExecutionDeps

    func verify(in sandbox: Sandbox, pool: SimulatorPool) async throws
}
```

Runs the unmutated suite against a build of the project in the sandbox it is given — the schema sandbox restored by `MutantExecutor` (`SchemaSandbox.restore`), so the build is incremental; it used to create a clean sandbox, build it cold and release it. On SPM it is `BaselineProbe.probeTestBundles(in:)`; on Xcode `TestExecutionStage.requireXcodeBaselineToPass(in:)` on a slot of the pool. A build that does not compile throws `BaselineError.buildFailed`, written as `baseline.log` under `--keep-logs`; a failing suite throws the `BaselineError` the probe throws. `MutantExecutor` calls it only when the suite failed against a schema build, to tell a schema that broke the suite from a suite that was already broken.

---

## Execution/BaselineProbe.swift

```swift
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
    ) async throws -> Probed
    func bundles(for urls: [URL], in sandbox: Sandbox) async throws -> [TestBundle]

    func requirePassing(_ outcome: TestRunOutcome, output: String) throws
}
```

Runs the unmutated suite on the SPM path before any mutant: each test bundle with each testing library, or `swift test --skip-build` (`ToolRequests.swiftTest`) when the build left no bundle. Each request goes through `--test-launcher` when one is configured (`TestBundleInvocation.launcher`). A library that reports no tests is dropped from the bundle; one that has tests must pass them, or the run ends with a `BaselineError` (the output goes to the logs directory when `--keep-logs` is set). Returns the probed bundles and the filter `TestTargetSelection` settled on; when no bundle reported any test, every bundle is kept with both libraries. With `collectingCoverage` every request is built with a `coverageDirectory` (the temporary directory) — its output captured in the file the coverage variable names, Swift Testing serialized with its event stream on stderr — and each passing output is parsed by `CoverageOutputParser` and merged into `Probed.coverage`, with the per-test seconds it measured (unless `--timeout-factor 0` or a reproduction) kept in `Probed.baselineDurations` by bundle URL, which `TestExecutionContext` hands on for the measured first-pass limit; the `swift test` fallback collects nothing. See the probe under `TestExecutionStage` below for why it exists.

`bundles(for:in:)` turns the product URLs into `TestBundle`s before anything runs, and `FallbackExecutor` builds its list with it too. A product that is one executable file — the `<Package>PackageTests.xctest` SwiftPM builds on Linux — is asked for its XCTest tests with `-l` (`TestBundleInvocation.listingRequest`), and the qualified `Module.Class/test` ids it prints stay on the bundle as `xctestListing`; a bundle directory gets none. A product whose listing is empty is not probed with XCTest at all; one whose listing failed — a non-zero exit — is probed without selection and its ids stay as XCTest prints them. On that layout Swift Testing's event stream cannot share the capture file: the library opens `--event-stream-output-path` with `fopen`, so `/dev/fd/2` would start a new description at offset 0 and overwrite what was captured. The probe makes a `CoverageStream` — a FIFO in the temporary directory — names it as the event stream path and as the coverage file (`Options.coverageStreamURL`), drains it while the request runs and appends what it read to the captured console once the process has ended; the FIFO is removed when the bundle's probe is over. With `reaching`, each bundle runs `TestBundle.tests(_:in:among:)`: the tests of its own module and those whose module names no bundle, the rule the mutants' runs apply.

With `reaching`, each bundle runs only those of its module's tests, as the mutants' own coverage runs do. `MutantExecutor.reachingTestsLeft` passes them when a stored coverage map is adopted and every mutant of the batch left to run (not cached) is schematizable, kept in the schema and either unreached or reached by known tests: each of those verdicts then comes from its reaching tests alone, so only they need to pass unmutated. Any other mutant left — one of unknown reach, an incompatible one, one the schema build excluded — keeps the whole suite, as do a run that collects coverage, `--no-cache` and the Xcode path. An incremental run with one mutant left no longer runs the whole suite before it (measured: 64 s of a 169 s run, for a 66-mutant file with 65 verdicts cached).

`requirePassing` is the rule both paths apply to the unmutated run: a passing outcome returns; a timeout throws `didNotFinish`; anything else writes the output as `baseline.log` under `--keep-logs` and throws `testsFailed` with the tests the output names — or, when it names none, the test a `testsFailed` outcome carries, which on Xcode comes from the `.xcresult` bundle — and `runFailed` with the output when there is no name at all.

---

## Execution/ResultRecorder.swift

```swift
struct ResultRecorder: Sendable {
    let deps: ExecutionDeps
    let keepLogsPath: String?

    func cached(_ mutant: MutantDescriptor) async -> ExecutionResult?
    func record(
        _ mutant: MutantDescriptor,
        status: ExecutionStatus,
        duration: Double = 0,
        output: String = "",
        activated: Bool? = nil
    ) async -> ExecutionResult
    func finish(_ result: ExecutionResult) async
}
```

Where every verdict of a run goes, whichever path reached it. `record` writes the mutant's log (`MutantLogWriter`, when `--keep-logs` is set), resolves the killer test file for a kill, stores the verdict in the cache — which journals it, and the plan journal with it — then counts it and reports `.mutantFinished`. `cached` answers the cache's verdict through `CacheStore.cachedResult(for:)`, counted and reported as finished, or `nil`. `finish` only counts and reports.

`TestExecutionStage`, `FallbackExecutor`, `IncompatibleMutantExecutor` and `MutantExecutor` (for rerouted mutants that cannot be rewritten) all go through it; each used to repeat those steps, and not all of them. Since it, a fallback build failure and a mutant whose rewrite could not be applied leave a mutant log too — the fallback one carries the build error's description.

---

## Execution/ApplicationVerifier.swift

```swift
struct ApplicationVerifier: Sendable {
    var read: @Sendable (String) -> String? = { try? String(contentsOfFile: $0, encoding: .utf8) }

    func verify(
        schematizedFiles: [SchematizedFile],
        mutants: [MutantDescriptor],
        sandbox: Sandbox,
        projectPath: String
    ) throws
}
```

Proves, before the build, that the sandbox holds what discovery produced. For each schematized file, the original must lie inside the project and the sandbox copy — at the original's path relative to the project — must exist, differ from the original once `LintSuppression.unwrapping` has taken off the SwiftLint wrapper, and contain `SupportDeclarations.perFile(for:)` its path; otherwise `schemaNotApplied` or `supportMissing`. Then every schematizable mutant must have `case "<id>":` in its file's copy, and every incompatible mutant must have `mutatedSourceContent` that differs from its original file; the ones that fail are thrown together as `mutantsNotApplied`, each as `<id> (<file>:<line>)`. `MutantExecutor` runs it on the whole input and on each batch, and `FallbackExecutor` on each file it installs on its own in the schema sandbox. Each original is read, and each mutant path resolved, once per call however many mutants share the file. Every file is read through `read`, so a test can hand in the contents instead of writing them.

---

## Execution/IntegrityError.swift

```swift
enum IntegrityError: Error, Equatable, LocalizedError {
    case mutantsNotApplied(mutants: [String])
    case schemaNotApplied(path: String)
    case supportMissing(path: String)
    case activationNeverObserved(killed: Int)
    case sourceNotRestored(path: String)

    var errorDescription: String? { get }
}
```

Every case ends the run with exit code `1`. The descriptions name the mutants (the first ten, then a count) or the file, and say why the run stopped rather than reporting.

| Case | Thrown by |
|---|---|
| `mutantsNotApplied(mutants:)` | `ApplicationVerifier`: a schematizable mutant without its `case`, or an incompatible one whose content is missing or equals the original |
| `schemaNotApplied(path:)` | `ApplicationVerifier`: the sandbox copy is missing, unreadable, identical to the original, or the original lies outside the project |
| `supportMissing(path:)` | `ApplicationVerifier`: the copy lacks its `SupportDeclarations.perFile(for:)` block |
| `activationNeverObserved(killed:)` | `MutantExecutor.requireObservedActivation(in:)` |
| `sourceNotRestored(path:)` | `SandboxLink.restore(at:to:)`, from `IncompatibleMutantExecutor` and `SchemaNarrower` |

---

## Execution/ActivationMarker.swift

```swift
struct ActivationMarker: Sendable {
    static let environmentVariable: String  // "__SWIFT_MUTATION_TESTING_ACTIVATION_FILE"
    static let directoryName: String        // ".xmr-activation"

    let path: String

    init(for mutantID: String, in sandbox: Sandbox)
    func wasWritten() -> Bool
}
```

One marker per test run: `<sandbox>/.xmr-activation/<mutant id>-<UUID>`, created by the test process the first time the mutant's `case` runs, and read once by `wasWritten()`, which removes the file. `TestBundleInvocation.environment(mutantID:activationFile:)` puts the path in the test process's environment on the SPM path; `XCTestRunPlist.activating(_:activationFile:)` puts it in every test target's `EnvironmentVariables` on the Xcode path.

---

## Execution/ExecutionDeps.swift

```swift
struct ExecutionDeps: Sendable {
    let launcher: any ProcessLaunching
    let cacheStore: CacheStore
    let reporter: any ProgressReporter
    let counter: MutationCounter
    let killerTestFileResolver: KillerTestFileResolver
    var targetedSuites: [String: TargetedSuite] = [:]
    var timings = PhaseTimings()
    var now: @Sendable () -> ContinuousClock.Instant = { ContinuousClock.now }
}
```

Bundle of shared collaborators passed between `MutantExecutor` and the stage types. Avoids threading individual dependencies through every call site.

| Field | Description |
|---|---|
| `launcher` | Process runner used for every `swift`, `xcodebuild` and test bundle invocation |
| `cacheStore` | Shared actor for reading and writing result cache entries |
| `reporter` | Progress events sink (console or silent) |
| `counter` | Shared actor tracking the current mutant index |
| `killerTestFileResolver` | Maps killer test names to source file paths for granular cache invalidation |
| `targetedSuites` | The suites named after source files (`TargetedSuites.declared(in:read:)`), run first for a mutant of that file, on the SPM test pass and the incompatible SPM path |
| `now` | Monotonic clock for SwiftPM elapsed time and remaining budget |
| `timings` | The `PhaseTimings` every phase records into — `MutantExecutor.Environment`'s, so `RunCommand` reads the entries back; a fresh one in tests that do not ask |

---

## Execution/PhaseTimings.swift

```swift
enum RunPhase: String, Codable, CaseIterable, Sendable {
    case discovery, sandbox, schemaBuild, schemaNarrowing, unmutatedBuildCheck, workers, baseline,
        unmutatedSuiteCheck, mutants, stragglers, unactivatedKills, fallbackBuilds, warmSandboxes, incompatible,
        teardown
    var label: String
}

struct PhaseTiming: Codable, Equatable, Sendable {
    let phase: RunPhase
    let start: Date
    let duration: Double
}

actor PhaseTimings {
    private(set) var entries: [PhaseTiming]
    func record(_ phase: RunPhase, start: Date, end: Date = Date())
    static func measure<Value: Sendable>(
        _ phase: RunPhase, in timings: PhaseTimings?, _ work: () async throws -> Value
    ) async rethrows -> Value
}
```

The run's stopwatch. `record` appends one entry; `measure` runs `work`, records the phase around it whether it returns or throws, and passes the value or the error on — with `nil` timings it only runs the work, which is what `SchemaNarrower` gets when a test builds it without any. The entries are kept in the order they were recorded, one per run of a phase: a narrowing round, a schema batch's build and a fallback file's build each add their own, and `TimingReporter` sums them. The `RunPhase` cases are the order the table prints in, and `label` is the text it prints. See [Time by Phase](../Architecture/03-execution.md#time-by-phase) for which type records which phase.

## Execution/BaselineError.swift

```swift
enum BaselineError: Error, Equatable, LocalizedError {
    case testsFailed(tests: [String])
    case didNotFinish(seconds: Double)
    case runFailed(output: String)
    case buildFailed(output: String)

    var errorDescription: String? { get }
}
```

Thrown when the unmutated project does not build or does not pass its own tests, which ends the run: every mutant would otherwise be reported unviable, or killed by a failure that was already there.

| Case | Condition |
|---|---|
| `testsFailed(tests:)` | The probe ran the suite and named failing tests. The message lists them, and points out that tests run against a sandbox copy under the system temporary directory — a test deriving paths from `#filePath` can fail there while passing in place |
| `didNotFinish(seconds:)` | The probe hit `--timeout` |
| `runFailed(output:)` | The suite failed without naming a test — a crash, or a build problem the parser could not attribute |
| `buildFailed(output:)` | `UnmutatedBuildCheck`, or the build of `UnmutatedSuiteCheck`, could not build the unmutated project. The message carries the build output and asks for the project to build from the command line first |

---

## Execution/TestExecutionStage.swift

```swift
struct TestExecutionStage: Sendable {
    let deps: ExecutionDeps
    var processorCount = ProcessInfo.processInfo.processorCount

    static let loadedTimeoutFactor: Double = 2
    static func stragglerConcurrency(processors: Int, concurrency: Int) -> Int

    func execute(
        mutants: [MutantDescriptor],
        in context: TestExecutionContext
    ) async throws -> [ExecutionResult]

    @discardableResult
    func requireXcodeBaselineToPass(
        in context: TestExecutionContext, collectingCoverage: Bool = false
    ) async throws -> TestCoverage?
    static let serialTesting: [String]
    static func onlyTesting(reaching: [TestReference]?, testTarget: String?) -> [String]

    static func classify(_ status: ExecutionStatus, activated: Bool) -> ExecutionStatus
}
```

Runs each mutant's tests in parallel — `xcodebuild test-without-building` on the Xcode path (the artifact has a plist), the test bundles directly on the SPM one. With a map in the context, on either path, `attempt` settles a mutant whose body no test reached (`TestCoverage.reach(of:)` is `.unreached`) as `noCoverage`, not activated, before any slot is taken; on SPM `measureSPMTargetedFirst` runs a mutant with reaching tests against those alone — `SPMRun.reaching`, each bundle given the tests of its module by `SPMRun.reaching(in:)`, and every bundle the tests whose module names no bundle (a target whose name is no Swift identifier, as `My-Tests.xctest` holding module `My_Tests`, or an XCTest class with an Objective-C name) — dropping those, as it used to, launched nothing and reported the mutant NoCoverage — instead of the targeted suite and the whole suite, and on Xcode `measure` passes `onlyTesting(reaching:testTarget:)` to the launch: one `-only-testing <id>` per reaching test, kept to the ids under `--target` when it names a target (`Target` or `Target/…`), and the plain `-only-testing <target>` when none remain or there is no map; a mutant reached outside every test (`.unknown`) and a mutant with no body start take the path as before. The first pass takes the mutants in the order `SlowestFirst` gives them from the cache's last known durations (`CacheStore.durations(for:)`), not in source order; only the order changes, the passes and their limits are as below. The three passes below are three calls of one private `forEach(_:concurrency:run:collect:)`: a `withThrowingTaskGroup` that starts `concurrency` tasks and starts the next element as each finishes, and hands every outcome to `collect` on the calling task, so the results and the two retry lists are plain local arrays. `classify` turns a survivor whose activation marker was not written into `.noCoverage`; `IncompatibleMutantExecutor` classifies with it too.

A mutant whose run times out during that parallel pass is not recorded yet. Once the group has drained, every such mutant is run once more on half the machine's cores (`stragglerConcurrency`: `processorCount / 2`, never more than `concurrency`, never fewer than one), under the configured `--timeout`, and that second outcome is the one reported and cached. The parallel pass itself allows twice the configured timeout (`loadedTimeoutFactor`): a verdict that settles under load is the same verdict the mutant would get alone, so the wider limit only spares the second run, while a mutant that is still running at twice the limit is handed to the quieter pass, whose limit is the one the user asked for. When the pass has only one mutant to run — every other one cached or known to be unreached, as in a run over a few changed lines — nothing loads the machine but that mutant: it runs with the plain `--timeout`, and a timeout is its verdict at once, rather than costing twice the timeout and then the timeout again.

**First-pass limit.** `attempt` allows twice `--timeout` under load. Only a direct SwiftPM run of reaching tests can replace that limit. `TestBundleInvocation.selections` retains the bundle URL and references for each process. Every distinct reaching reference must occur in exactly one request and have a valid sample from this run. Otherwise the entire attempt keeps the loaded limit. This also covers reused maps, disabled timing (`--timeout-factor 0`), `--no-cache`, reproduction, suite guesses, split batches, file fallback, Xcode and a lone mutant left to run, which `attempt` runs once at the plain `--timeout` and whose timeout settles at once.

For a complete selection, multiply the sum of the distinct test seconds by the factor (default 4), add 3 seconds per request, take at least 10 seconds and cap at `--timeout` even below 10. The monotonic clock starts after slot acquisition, before request construction. Each child gets only the remaining budget. When the deadline has already passed before a request starts, nothing is launched and the run answers the timed-out exit code with the output so far. A guessed suite and the wider suite still have separate budgets.

**Confirmation.** Once the parallel pass drains, every timed-out mutant starts over at the full `--timeout` with a fresh marker. The retry width is `max(1, min(concurrency, processorCount / 2))`. Only this attempt reaches `ResultRecorder`. The SwiftPM loop checks cancellation before each launch and immediately after it returns, so a cancelled run throws `CancellationError` and releases its slot instead of recording the `-1` of a killed process as a timeout.

A mutant killed during the parallel pass without its activation marker is not recorded yet either. After the timeout pass, each such mutant runs once more, alone, one after another, under the configured `--timeout`, and that run's outcome is the one reported and cached. A flaky test usually passes the second time, and the mutant is then judged like any other run: survived, or `noCoverage` when its code still did not run. A kill that repeats without activation stays a kill, reported as an integrity warning. Kills that come from the timeout pass are not run a third time. Warnings are rare: over the campaign projects, 1 to 7 per run against 209 to 1275 mutants, under 1% of mutants, so the extra run costs little.

Measured on `swift-cpd` (944 tests), the suite takes 14s alone, 15s with 8 workers and 24s with 15 on a 12P+4E machine, so a 30s limit under 15 workers turned a third of all mutants into stragglers: each one cost its 30s in the parallel pass and was then run again in series, and the 26 mutants that time out for real cost the full limit twice. Doubling the loaded limit settles almost every straggler in the parallel pass. The second pass used to run a quarter of the workers; on a 16-core machine with 15 workers that is 3, and swift-cpd's 18 looping mutants took 6 rounds of 30 s — 211 of a 586 s run — while 13 cores sat idle, since a loop spins one core. Half the cores (8 there) keeps the other half free for the straggler and cuts the pass to 3 rounds; the 18 verdicts were checked at both widths before the change.

Before that pass, when the package was built to test bundles — one per test target — each bundle is run once with each testing library against the unmutated sandbox. That single run answers two questions at once. A library that reports no tests — exit 69 from SwiftPM's helper, or `Executed 0 tests` from `xctest` — is left out of every mutant's run: on a Swift Testing-only package that links swift-syntax, the `xctest` pass costs 13.8s just to load the bundle and find nothing, against 1.7s for the Swift Testing pass, and it used to run for every surviving mutant. And a library that does have tests must pass them: a failure, a crash or a timeout on the unmutated code ends the run with a `BaselineError` naming the tests, since nothing a mutant does afterwards could be attributed to the mutant. Before this the baseline was a separate `swift test --skip-build` of the whole suite followed by the probe — three runs of the suite to answer two questions. A bundle that reports no tests in either library is dropped from every mutant's run as well; the list that survives the probe, `[TestBundle]`, is fixed before the pass. When the package produced no bundle at all, `swift test --skip-build` is still the baseline, and both libraries are assumed present.

On the Xcode path the baseline is `requireXcodeBaselineToPass`, which `MutantExecutor` calls before `execute`: the artifact's `.xctestrun` activated with no mutant, run once through the same private `launch` as a mutant — so the same destination, `-only-testing` and extra arguments — on a slot it acquires and releases like any mutant (`launchOnAnySlot`, which `measure` shares), under `--timeout`. `ResultParser` reads the outcome, and `BaselineProbe.requirePassing` decides; the `.xcresult` bundle is removed after. It returns `nil` at once when the artifact has no plist, which is the SPM case. With `collectingCoverage` — the store has no map, the run is not `--no-cache`, the schema is whole — it creates `coverage-<UUID>.log` in the sandbox, names it in the plist with `__SWIFT_MUTATION_TESTING_COVERAGE_FILE` and sets `__SWIFT_MUTATION_TESTING_COVERAGE_REDIRECT` (`XCTestRunPlist.activating(_:activationFile:coverageFile:)`), adds `serialTesting` (`-parallel-testing-enabled NO`, since Swift Testing runs its tests concurrently inside the host under `xcodebuild`), and after the run parses `xcodebuild`'s output followed by the file's content — the host's lines before the support block redirected fd 2 are in the former, everything after in the latter — with `CoverageOutputParser(xcodeTargets: plist.targetNames())`, then resolves the ids the console left without a target (`TestCoverage.resolvingTargets`, from `ResultParser.testIdentifiers` on the baseline's `.xcresult` and the xctestrun's target names) and returns the map; `requirePassing` gets the same joined text so a failing test is still named. The file is removed with the result bundle.

`--target` on the SPM path names a test target: when a bundle carries that name, `TestTargetSelection` keeps only that bundle and passes no filter; when none does, every bundle runs with the name as the libraries' filter, as before. The probe runs the suite to the end; every mutant's run stops at its first failing test. See `ProcessRunner` in [09 — Reporting & Infrastructure](09-reporting-infrastructure.md) for how, and why it is safe.

**Targeted tests first.** On the SPM path a mutant in `Foo.swift` is first run against `FooTests` alone — `--filter FooTests` for Swift Testing, `-XCTest FooTests` for XCTest — and only if that neither kills it nor times out does the whole suite run. A kill in the targeted run is a kill in the full run, since the same test would fail there too, so the verdict is the full suite's by construction. A timeout ends the mutant's run too: the whole suite runs the same tests and would hang on the same code, and `Timeout` counts as detected like a kill, so the second run could only spend another `--timeout` to turn a `Timeout` into a `Killed`; the timed-out mutant still gets the quieter retry pass above, which runs the targeted suite again under the configured limit. A survivor, or a run that matched no test, falls through to the full run, which decides — the rest of the suite may still kill it. `TargetedSuites.declared(in:read:)` reads the test files once, before the pass — the paths and contents of the run's `TestFilesHasher.Snapshot`, not a second listing or a second read — and keeps only the names whose file declares a type of that name (`struct FooTests`, `final class FooTests: XCTestCase`, …), so a file named after a convention the project does not follow costs nothing: without that check every mutant would pay the helper's start-up — 1.7s on `swift-cpd` — to run zero tests. Measured on `swift-cpd` from the `killedBy` of a full run, 62% of kills (479 of 772) come from the file's own suite.

The targeted run goes to the bundle of the test target that declares the suite, read from the test file's `Tests/<Target>/` directory. When that cannot be told — a test file outside `Tests/<Target>/` — every bundle gets the filter, and the ones without the suite report no tests and cost one process launch each. The full run goes through every bundle in name order and stops at the first failing test, whichever bundle it is in.

**One mutant on the Xcode path:**

```mermaid
flowchart TD
    M["MutantDescriptor"] --> CACHED{"cache hit?"}
    CACHED -- yes --> REPORT["report progress, return cached result"]
    CACHED -- no --> REACH{"coverage map:<br>body reached by no test?"}
    REACH -- yes --> NOCOV["ResultRecorder.record<br>noCoverage, not activated<br>no xcodebuild"]
    REACH -- "no, or no map" --> PLIST["ActivationMarker<br>XCTestRunPlist.activating(mutantID, activationFile:)"]
    PLIST --> ACQUIRE["pool.acquire SimulatorSlot"]
    ACQUIRE --> LAUNCH["xcodebuild test-without-building<br>-xctestrun -destination -resultBundlePath<br>-derivedDataPath -collect-test-diagnostics never<br>-only-testing per reaching test, or the --target one<br>then the --xcodebuild-arg arguments, minus -testPlan"]
    LAUNCH --> RELEASE["pool.release slot<br>marker.wasWritten"]
    RELEASE --> PARSE["ResultParser.parse"]
    PARSE --> CLEANUP["delete .xcresult"]
    CLEANUP --> STORE["ResultRecorder.record<br>log, cache, progress"]
    STORE --> REPORT2["return ExecutionResult"]
```

A fresh `.xctestrun` file is written for each mutant (UUID-named by `BuildStage.perMutantXctestrunURL(in:)`, next to the build's own because the plist's `__TESTROOT__` paths resolve against the file's directory, deleted after launch; one a killed run leaves behind is removed by the next build, see `BuildStage`). The `.xcresult` bundle is deleted after `ResultParser` extracts failure details. A timeout or an unactivated kill is not recorded here but handed to the passes below. A reproduction ignores the map's reaching tests and passes only the `--target` one.

---

**The three passes:**

```mermaid
flowchart TD
    MUTANTS["[MutantDescriptor]"] --> GROUP["forEach<br>concurrency workers<br>measured limit or --timeout × loadedTimeoutFactor"]
    GROUP -- settled --> RESULTS["[ExecutionResult]"]
    GROUP -- "timed out under load" --> STRAGGLERS["stragglers"]
    STRAGGLERS --> AGAIN["forEach, run again<br>stragglerConcurrency: cores ÷ 2 workers<br>limit = --timeout"]
    AGAIN --> RESULTS
    GROUP -- "killed without activation" --> UNACTIVATED["unactivated kills"]
    UNACTIVATED --> ALONE["forEach, run again, alone<br>one worker<br>limit = --timeout"]
    ALONE --> RESULTS
```

**One mutant on the SPM path:**

```mermaid
flowchart TD
    M["MutantDescriptor"] --> CACHED{"cache hit?"}
    CACHED -- yes --> REPORT["report progress, cached result"]
    CACHED -- no --> REACH{"coverage map:<br>body reached by no test?"}
    REACH -- yes --> NOCOV["ResultRecorder.record<br>noCoverage, not activated<br>no test process"]
    REACH -- "no, or no map" --> SLOT["pool.acquire"]
    SLOT --> TESTS{"not reproducing, and the map<br>names the tests that reach the body?"}
    TESTS -- yes --> REACHING["run those tests alone<br>each bundle given its module's tests<br>stops at the first failure"]
    REACHING --> PARSE["SPMResultParser"]
    TESTS -- "no: no map, or reached outside every test" --> SUITE{"not reproducing, and a suite<br>named after the file?"}
    SUITE -- yes --> TARGETED["run that suite alone<br>bundles(declaring:)<br>stops at the first failure"]
    TARGETED -- "killed, crashed or timed out" --> PARSE
    TARGETED -- "survived, or no test matched" --> FULL["run the whole suite<br>every bundle, only the libraries the probe found<br>stops at the first failure"]
    SUITE -- no --> FULL
    FULL --> PARSE
    PARSE --> RELEASE["pool.release"]
    RELEASE --> STORE["ResultRecorder.record<br>log, cache, progress"]
    STORE --> REPORT2["ExecutionResult"]
```

As on the Xcode path, a timeout or an unactivated kill goes to the passes above instead of `ResultRecorder.record`.

## Execution/SlowestFirst.swift

```swift
enum SlowestFirst {
    static let loopingOperators: Set<String>
    static func order(_ mutants: [MutantDescriptor], durations: [Double?]) -> [MutantDescriptor]
    static func isLikelyToLoop(_ mutant: MutantDescriptor) -> Bool
}
```

The order of the first pass: the mutants with no known duration first — among them, a `NegateConditional` or `RelationalOperatorReplacement` in a loop condition (`isLikelyToLoop`, from `MutantDescriptor.isInLoopCondition`) before the rest — then the known ones, longest first; ties keep the source order. A known duration beats the heuristic, so a loop that finished in a second on the last run is not started early again. Scheduling the longest jobs first shortens the tail of a parallel pass: measured on `swift-cpd` with 15 workers, pass 1 took 154 s and ended the moment the last of its 18 looping mutants reached the limit — they sat in the middle of the source order, started around 150 s in and held a worker each until the end, while every other mutant was long done. The durations come from the cache (`CacheStore.durations(for:)`), where a timeout's is kept even though its verdict is not, and are all `nil` under `--no-cache` and on a first run, where the heuristic alone decides.

---

## Execution/TestExecutionContext.swift

```swift
struct TestExecutionContext: Sendable {
    let artifact: BuildArtifact
    let sandbox: Sandbox
    let pool: SimulatorPool
    let configuration: RunnerConfiguration
    var bundles: [TestBundle] = []
    var testFilter: String?
    var targetedSuites: [String: TargetedSuite] = [:]
    var coverage: TestCoverage?
    var baselineDurations: [URL: [TestReference: Double]] = [:]

    func bundles(declaring suite: TargetedSuite) -> [TestBundle]
    func qualified(_ status: ExecutionStatus) -> ExecutionStatus
}
```

Bundles the execution-time dependencies required by `TestExecutionStage` and the fallback path.

| Field | Description |
|---|---|
| `artifact` | Build output containing the `.xctestrun` plist |
| `sandbox` | The sandbox directory hosting derived data and temporary files |
| `pool` | Simulator slot pool for acquiring/releasing parallel slots |
| `configuration` | Full runner configuration (timeout, concurrency, testTarget, etc.) |
| `bundles` | The test bundles a mutant's run invokes, each with the libraries the probe found tests in — on Linux the one executable product, with the XCTest tests it listed. Empty when the package produced no bundle, in which case `swift test --skip-build` runs instead |
| `testFilter` | The filter of the SPM full run, as `TestTargetSelection` left it — `nil` when `--target` named a bundle. The Xcode path reads `--target` from `configuration` instead, as `-only-testing` |
| `targetedSuites` | The test suites that exist and are named after a source file, by name, each with the test target that declares it, so a mutant in `Foo.swift` can run `FooTests` first |
| `baselineDurations` | Seconds per test reference and bundle URL from this passing SwiftPM coverage probe. Empty on all other paths |
| `coverage` | The coverage map of the run, from `CacheStore.coverage` — adopted from `metadata.json` or collected by this run's whole-schema baseline — or `nil`: under `--no-cache`, when none was adopted and none collected (a schema batch never collects), and on the fallback path, whose context is built without one |

`bundles(declaring:)` picks the bundle named after the suite's test target, and every bundle when the target is unknown or no bundle matches. `qualified(_:)` gives a `.killed(by:)` whose name is the `Class.test` Linux's XCTest prints its module back, when exactly one listed test of the bundles is `Module.Class/test`; `TestExecutionStage.recordResult` applies it before `classify`, so a report names the same test on both platforms. Any other status, and an ambiguous or unlisted name, is returned as it is.

---

## Execution/TestLaunchResult.swift

```swift
struct TestLaunchResult: Sendable {
    let exitCode: Int32
    let output: String
    let xcresultPath: String
    let duration: Double
    var activated: Bool = false
}
```

Raw result from a single test run — `xcodebuild test-without-building`, or the bundle invocations of the SPM path.

| Field | Description |
|---|---|
| `exitCode` | Process exit code; `-1` means killed by timeout |
| `output` | Combined stdout + stderr |
| `xcresultPath` | Absolute path to the `.xcresult` bundle |
| `duration` | Wall-clock seconds from launch to termination |
| `activated` | Whether the mutant's `case` wrote its activation marker during this run (or, on the SPM path, during the targeted or the full run) |

---

## Execution/TestBundleInvocation.swift

```swift
struct TestBundleInvocation: Sendable {
    static let noTestsExitCode: Int32 = 69
    static let maximumArguments = 2_048
    static let maximumArgumentBytes = 512 * 1_024

    static let productsDirectory: String
    static func reportsNoTests(exitCode: Int32, output: String) -> Bool
    static func bundleURLs(in sandbox: Sandbox) -> [URL]
    static func listingRequest(of productURL: URL, workingDirectory: URL, timeout: Double) -> ProcessRequest
    static func parseListing(_ output: String) -> [String]
    static func tests(matching filter: String, in listing: [String]) -> [String]

    struct Options: Sendable {
        var libraries: Set<TestingFramework> = TestBundle.allLibraries
        var stoppingAtFirstFailure = true
        var activationFile: String?
        var reaching: [TestReference]?
        var coverageDirectory: URL?
        var coverageStreamURL: URL?
    }

    let bundleURL: URL
    let framework: TestingFramework
    var launcher: String?
    let layout: TestProductLayout
    var xctestListing: [String]?

    init(
        bundleURL: URL, framework: TestingFramework, launcher: String? = nil,
        layout: TestProductLayout? = nil, xctestListing: [String]? = nil
    )

    func requests(
        filter: String?,
        mutantID: String,
        workingDirectory: URL,
        timeout: Double,
        options: Options = Options()
    ) -> [ProcessRequest]

    struct Selection {
        let request: ProcessRequest
        let bundleURL: URL
        let tests: [TestReference]
    }

    func selections(
        filter: String?, mutantID: String, workingDirectory: URL, timeout: Double, options: Options
    ) -> [Selection]

    static func environment(
        mutantID: String, activationFile: String?, coverageFile: String? = nil
    ) -> [String: String]
    static func eventStreamArguments(to path: String) -> [String]
    static func tests(of library: TestingFramework, in reaching: [TestReference]) -> [String]
    static func swiftTestingFilter(for id: String) -> String
    static func collecting(_ request: ProcessRequest, in directory: URL) -> ProcessRequest
    static func launching(_ request: ProcessRequest, through launcher: String) -> ProcessRequest
}
```

`Options` holds what a caller may change from the defaults — the libraries to run, whether each request stops at the first failure, the activation marker, the reaching tests and the coverage directory — so `BaselineProbe` and `TestExecutionStage` name only what they set. With `reaching`, the given tests replace `filter`: the XCTest ones go to `xctest` as a comma-separated `-XCTest` list, the Swift Testing ones to the helper as one `--filter` each, `^` + the id escaped (`NSRegularExpression.escapedPattern`) + `/`, so `Suite/test()` does not also match `Suite/test2()` or a test case's location suffix; a library with no reaching test gets no request, and no reaching test at all means no request. A long list is split into several requests of the same library, each within `maximumArguments` (2048; a Swift Testing test takes two, `--filter` and its value, an XCTest list is one argument) and `maximumArgumentBytes` (512 KiB, counting the fixed arguments and a terminator per argument), so the command line never outgrows the system's limit; a single test too large for one request makes the library run unfiltered, as with no `reaching`. `selections` is `requests` with what each request carries beside it: the bundle URL and the reaching tests of its library, which `TestExecutionStage` uses to price the measured first-pass limit. With a `coverageDirectory`, every request is made `collecting`: its output is captured at a fresh `coverage-<UUID>.log` there (`ProcessRequest.outputURL`), `__SWIFT_MUTATION_TESTING_COVERAGE_FILE` names that same file, and the Swift Testing one gets `coverageEventStreamArguments` — `--no-parallel --event-stream-output-path /dev/fd/2 --event-stream-version 0` — so its `testStarted`/`testEnded` events, the schema's records and `xctest`'s own serial `Test Case` lines all land in the one file, in order.

Builds the process requests that run a package's test bundle directly, skipping `swift test`'s own build check. Two libraries per bundle, one request each — more when `reaching` is long enough to be split — ordered so the configured `--testing-framework` goes first:

| Library | Command |
|---|---|
| Swift Testing | `swiftpm-testing-helper --test-bundle-path <binary> <binary> --testing-library swift-testing [--filter <name>]` |
| XCTest | `xcrun xctest [-XCTest <name>] <bundle>` |
| Swift Testing, executable product | `<product> --testing-library swift-testing [--filter <name>]` |
| XCTest, executable product | `<product> [<Module.Class/test>…]` |

**`layout`** is `TestProductLayout(of: bundleURL)` unless the caller passes one: a directory is a macOS `.xctest` bundle, run through `xctest` and SwiftPM's helper; a regular file is the executable test product SwiftPM builds on Linux, which runs itself, with no `DYLD_*` variable. There XCTest takes each selected test as its own argument, and only the qualified `Module.Class/test` form selects anything — `Class/test` or `Class` runs zero tests — so with a filter the ids come from `xctestListing` (`tests(matching:)`: the filter names a module, a type, or `Module.Type`), and a filter no listed test matches makes no request; without a listing the filter is passed through as it is. `Options.coverageStreamURL` replaces the capture file for the Swift Testing request: its events and the coverage records go to that path and the request has no `outputURL`; the XCTest request of the same bundle keeps the file.

`environment(mutantID:activationFile:coverageFile:)` is what both requests, and the `swift test` fallback of `TestExecutionStage`, add to the inherited environment: `__SWIFT_MUTATION_TESTING_ACTIVE` carries the mutant id, and `ActivationMarker.environmentVariable` the marker path when there is one. With a `coverageFile` — only `XCTestRunPlist.activating`, for the Xcode baseline that collects the map, passes one — it also sets `__SWIFT_MUTATION_TESTING_COVERAGE_FILE` to it and `__SWIFT_MUTATION_TESTING_COVERAGE_REDIRECT` to `1`; the SPM requests set only the file, through `collecting`. The Swift Testing request adds `DYLD_FRAMEWORK_PATH` — the platform's `Library/Frameworks` and `Library/PrivateFrameworks`, since Xcode 26's `libXCTestSwiftSupport` finds `XCTestCore` only through the latter — and `DYLD_LIBRARY_PATH`, so the helper can load the bundle; the two lists are joined with `Uniquing.keepingFirst`, so a key the mutant's environment already sets is not overwritten.

**`launcher`** is `--test-launcher`, a program of the project that every test process starts through, for a package whose tests need a wrapper such as a sandbox or a resource limit. With one, `launching` turns each request into `<launcher> /usr/bin/env DYLD_FRAMEWORK_PATH=… DYLD_LIBRARY_PATH=… <helper or xcrun> <arguments>`: the loader variables become arguments because macOS removes `DYLD_*` from the environment of its own programs (`bash`, `sandbox-exec`), and the rest of the environment, the working directory, the timeout, the stop rule and the output file stay on the request. `BaselineProbe` and `TestExecutionStage` both pass it, so the probes and every mutant run alike. The build, the `swift test` fallback used when no bundle was found, and `IncompatibleMutantExecutor`, which runs `swift test`, do not go through it.

`bundleURLs(in:)` lists every `.xctest` entry under `productsDirectory`, `.build/debug` on every platform: the link SwiftPM keeps to the products of its build system, `out/Products/Debug` under Swift Build (Swift 6.4 on macOS) and `<triple>/debug` under the native one (Swift 6.3 and earlier, and Linux), read with `contentsOfDirectory(atPath:)`, since the URL variant returns nothing for the link on swift-corelibs — in name order: a bundle directory per test target on macOS, one executable product, `<Package>PackageTests.xctest`, on Linux. The order is what makes a run's output and its first failing test reproducible. `listingRequest(of:workingDirectory:timeout:)` is `<product> -l`, whose output `parseListing` reduces to the `Module.Class/test` lines (`XCTestIdentifier`), dropping the `Listing N tests in …:` header.

`reportsNoTests` recognises a library that has nothing to run — exit code 69 from SwiftPM's helper, or `Executed 0 tests` from `xctest` — which is what `BaselineProbe` uses to drop a library from every mutant's run. `Options.stoppingAtFirstFailure` attaches `OutputStopRule.firstTestFailure` to each request; the probe passes `false`, because its job is to run the suite to the end.

**`DeveloperToolchain`** — resolves the active developer directory once per process:

```swift
enum DeveloperToolchain {
    nonisolated(unsafe) static var developerPath: String

    static func resolveDeveloperPath(
        running executable: URL = URL(fileURLWithPath: "/usr/bin/xcode-select"),
        arguments: [String] = ["-p"]
    ) -> String

    static var testingHelperPath: String { get }
    static var frameworksPath: String { get }
    static var privateFrameworksPath: String { get }
    static var frameworkSearchPath: String { get }
    static var librariesPath: String { get }
}
```

`resolveDeveloperPath` takes the executable to run so a test can point it at something that fails or prints bytes that are not text; both return `""`, and the paths built from it simply do not resolve.

---

## Execution/CoverageStream.swift

```swift
struct CoverageStream: Sendable {
    let url: URL
    static func make(in directory: URL) throws -> CoverageStream
    func drain() -> Task<String, Never>
    func release()
    func remove()
}
```

A FIFO, `coverage-<UUID>.fifo` with mode 0600 in the given directory, that carries Swift Testing's event stream and the coverage records of an executable test product on Linux, where `/dev/fd/2` cannot be the event stream path (see `BaselineProbe`). `make` fails with `CocoaError(.fileWriteUnknown)` when `mkfifo` does. `drain` reads the FIFO on a utility queue, non-blocking, until a writer that connected has closed it, or until `release` is called and nothing is left to read — so a process that never opens it, or exits before writing, does not hang the probe — and the task's value is everything read, decoded as UTF-8. `remove` unlinks the FIFO; the probe calls it in a `defer`.

---

## Execution/TestCoverage.swift

```swift
struct TestReference: Hashable, Sendable, Codable { let library: TestingFramework; let id: String; var module: String? { get } }

struct TestCoverage: Sendable, Codable, Equatable {
    var sites: [String: [TestReference]] = [:]
    var outside: Set<String> = []
    var measured: Set<String> = []
    var isEmpty: Bool { get }
    static func sites(of mutants: [MutantDescriptor]) -> Set<String>
    func covers(_ keys: Set<String>) -> Bool
    func updated(with newer: TestCoverage) -> TestCoverage
    static func key(for mutant: MutantDescriptor) -> String?
    static func key(suffix: String, site: Int) -> String
    enum Reach: Sendable, Equatable { case unreached, unknown, tests([TestReference]) }
    func reach(of mutant: MutantDescriptor) -> Reach
    mutating func merge(_ other: TestCoverage)
    func resolvingTargets(identifiers: [String], targets: Set<String>) -> TestCoverage
}

extension TestCoverage? {
    func reaching(_ mutant: MutantDescriptor) -> [TestReference]?
}

struct CoverageOutputParser: Sendable {
    init(xcodeTargets: [String: String]? = nil, xctestListing: [String]? = nil)
    func parse(_ output: String) -> TestCoverage
    func parse(_ output: String, measuring library: TestingFramework?) -> (coverage: TestCoverage, durations: [TestReference: Double])
    static func testID(withoutLocation id: String) -> String?
}
```

The map a baseline run made: for each site — a function body, keyed `<file suffix>:<body start>` as the schema's `reached` call writes it — the tests that reached it, in the order they ran, as `TestReference`s whose `id` is what the library's filter takes (`Module.Suite/test` for XCTest, `Module.Suite/test()` for Swift Testing, its `module` the part before the first dot, which names the bundle — `nil` when a `/` comes before any dot, as in an Xcode `Target/…` id). `outside` holds the sites reached before the first test started or after the last ended — a global initializer run at load, a tear-down — and `reach(of:)` answers `.unknown` for them, as for a mutant with no `functionBodyStart`, so the mutant runs as it would without a map; `.unknown` too for a mutant whose site is not in `measured` — the keys of the functions that had a `reached` call compiled in when the map was collected, those with mutants in that run (`sites(of:)`, the mutants the schema build did not exclude), since the map knows nothing about any other function; `.unreached` for a measured site the map has no entry for; `.tests` otherwise. `covers(_:)` says whether the map measured every site a run instruments: when it did not, the baseline collects again, and `updated(with:)` takes the newer map's measured sites whole — their tests and outside marks — and keeps every other site, so a map collected over some functions of a package (a plan run in pieces, another selection of its mutants) grows function by function instead of being trusted for functions it never measured. `isEmpty` marks a collection that recorded nothing — a mock, a schema that never ran — and `MutantExecutor` neither stores nor uses such a map. `merge` joins the maps of several bundles and libraries. `reaching(_:)`, on an optional map, is what the test pass asks: the tests of `.tests`, or `nil` for no map, `.unknown`, `.unreached` or an empty list.

When collecting coverage for a whole SwiftPM schema, `BaselineProbe` measures only nonempty, passing requests. The parser pairs Swift Testing events by full `testID` and subtracts `instant.absolute` values in seconds. Nested cases share their function's outer interval. XCTest supplies seconds on each matching pass line, with a rounded `0.000` counted as 0.001. Missing, skipped, repeated, mismatched or invalid intervals discard the timing for that ID. The probe returns the table only after every library passes.

`CoverageOutputParser` walks the captured output line by line: a `Test Case '-[Module.Suite test]' started.` line opens an XCTest window and its `passed`/`failed` line closes it; a `{"kind":"event",…}` line of the Swift Testing event stream with `"kind":"testStarted"` and a `testID` holding a `/` opens a window for that test — the id without its trailing `/File.swift:line:column`, which a top-level `@Test func` outside any suite has too (`Module.test()/File.swift:line:column` becomes `Module.test()`) — and `testEnded` closes it; a suite's events, with no `/`, are passed over. A `__swiftMutationTestingReached <key>` line inside a window adds the window's test to the key once; outside every window it adds the key to `outside`. Order is all it needs: both libraries write to stderr unbuffered, stderr is the capture file, and the schema appends to that file by name, from the test process and from any child that inherited the variable.

On Linux XCTest prints `Test Case 'Class.test' started at <date>` and `Test Case 'Class.test' passed (<seconds> seconds)`, without the module and the `-[…]` wrapper; such a line opens and closes a window too (`linuxXCTestBoundary`). The window's test is the listing's qualified id for `Class/test` when `xctestListing` holds exactly one — when two modules declare the type, every candidate is recorded, the first as the window's test and the rest as `alternates`, since the output cannot tell them apart — or `Class/test` itself without a listing; a name with an empty or spaced part opens nothing. Its seconds come from the `passed (… seconds)` line: `0.0` is a rounded-down millisecond, counted as 0.001, and a bare `0` is invalid.

With `xcodeTargets` — the xctestrun's module and bundle names mapped to target names (`XCTestRunPlist.targetNames`) — the parser reads what an Xcode test host wrote with its fd 2 redirected to the records file, after removing the `XCTestOutputBarrier` tokens the runner glues to lines, and makes `-only-testing` identifiers: a `Test Suite '<Bundle>.xctest' started` line sets the current target (XCTest prints it only for a bundle with XCTest tests; without one the ids start with `/` and `TestCoverage.resolvingTargets(identifiers:targets:)` fills the target in from the `.xcresult`'s test identifiers — one id per target that has the path, the xctestrun's only target when none has it, dropped when several targets exist and none has it); an XCTest window is `Target/Class/test`, the module of `-[Module.Class test]` mapped to its target (the current bundle, or the module itself, when the map has no entry); a Swift Testing window opens on `◇ Test f() started.` and closes on the `✔`/`✘`/`⏭ Test …` line that says `passed after`, `failed after` or `skipped` (a `recorded an issue` line does not close it), its id `Target/` + the suites opened by `◇ Suite X started.` and not yet closed by a `✔`/`✘ Suite X …` line + `f()`; `◇ Test run started.` is not a test. A display-named test (`◇ Test "name" started.`) has no function name, so its window is its enclosing suite's id, or the target's at top level, and a display-named suite (`◇ Suite "name" started.`) ends the path, so tests under it are the last named ancestor's: never fewer tests than reach the site. `TestExecutionStage.onlyTesting` turns these ids into arguments.

---

## Execution/TestBundle.swift

```swift
enum TestProductLayout: Sendable, Equatable {
    case bundle
    case executable
    init(of url: URL)
}

struct XCTestIdentifier {
    let scope: Substring
    let module: Substring
    let type: Substring
    let method: Substring
    init?(_ id: String)
    var unqualified: String { get }
    func matches(_ filter: String) -> Bool
}

struct TestBundle: Sendable, Equatable {
    static let allLibraries: Set<TestingFramework>

    let url: URL
    var libraries: Set<TestingFramework>
    let layout: TestProductLayout
    var xctestListing: [String]?
    var name: String { get }

    init(url: URL, libraries: Set<TestingFramework>, xctestListing: [String]? = nil)
    static func tests(_ reaching: [TestReference]?, in name: String, among names: Set<String>) -> [TestReference]?
}
```

`TestProductLayout(of:)` reads what is on disk: a directory — or nothing yet — is a `.bundle`, the macOS `.xctest` with its `Contents/MacOS` binary; a regular file is an `.executable`, the one test product SwiftPM builds on Linux. `XCTestIdentifier` splits a `Module.Outer.Inner/method` id as the Linux product lists it: `scope` is everything before the `/`, `module` its first component, `type` its last, `unqualified` is `Inner/method`, the form XCTest's own output gives, and `matches` says whether a `--target` filter — a module, a type or the whole scope — selects it.

One built test bundle and the libraries a mutant's run invokes it with, its `layout`, and on the executable layout the XCTest tests the probe listed with `-l` (`xctestListing`: `nil` when the listing failed or the product is a bundle, empty when the product has no XCTest test). `tests(_:in:among:)` is the reaching rule both the probe and the mutants' runs apply: a bundle runs the tests of its own module and those whose module names no bundle. `name` is the bundle's file name without `.xctest`, which is the test target's name; `TestTargetSelection` and `TestExecutionContext.bundles(declaring:)` match on it. The fallback path, which does not probe, builds the same kind of list from the bundles `TestTargetSelection` keeps, each with `allLibraries`, and so does `BaselineProbe` when no bundle reported any test.

---

## Execution/TargetedSuite.swift

```swift
struct TargetedSuite: Sendable, Hashable {
    let name: String
    let testTarget: String?
}
```

One suite named after a source file, as `TargetedSuites.declared(in:read:)` found it.

| Field | Description |
|---|---|
| `name` | The test file's name without `.swift`, which is also the type it declares — `FooTests`. Passed as `--filter` to Swift Testing and `-XCTest` to XCTest |
| `testTarget` | The directory under `Tests/` that holds the file, the test target and so the bundle name; `nil` when the file is not laid out that way, and every bundle gets the filter |

---

## Execution/TargetedSuites.swift

```swift
enum TargetedSuites {
    static let suffix = "Tests"
    static let testsDirectory = "Tests"

    static func declared(
        in testFilePaths: [String],
        read: (String) -> String? = { try? String(contentsOfFile: $0, encoding: .utf8) }
    ) -> [String: TargetedSuite]
    static func suite(for sourcePath: String, among suites: [String: TargetedSuite]) -> TargetedSuite?
    static func testTarget(of testFilePath: String) -> String?
}
```

Answers "which test suite is named after this source file, if any, and which test target declares it". `declared(in:read:)` reads the project's test files once, before the test pass — `MutantExecutor` passes the run's `TestFilesHasher.Snapshot` contents as `read`, so not from disk again — and the result travels in `ExecutionDeps.targetedSuites` to both the test pass and the incompatible SPM path. Of the files whose name ends in `Tests`, it keeps the name of each one that *declares a type of its own name* — the text contains `struct FooTests`, `class FooTests` (so `final class FooTests: XCTestCase`), `actor FooTests` or `enum FooTests`. A file named `FooTests.swift` that declares `FooSpecs` does not count, and neither does a file that cannot be read as text. `testTarget(of:)` is the directory right under the last `Tests` component of the path — `CoreATests` for `Tests/CoreATests/FooTests.swift` — and `nil` for a test file that is not laid out that way.

That check is what makes the feature free for projects that do not follow the convention: `suite(for:among:)` — the suite keyed by the source file's name plus `Tests` — returns `nil`, no targeted run is attempted, and no mutant pays the test helper's start-up to run zero tests.

---

## Execution/TestTargetSelection.swift

```swift
struct TestTargetSelection: Sendable {
    let bundleURLs: [URL]
    let filter: String?

    static func make(target: String?, bundleURLs: [URL]) -> TestTargetSelection
}
```

What `--target` means on the SPM path. When a bundle's `TestBundle.name` equals the target, the selection is that bundle alone with no filter; otherwise — no target, or no bundle of that name — it is every bundle with the target, possibly `nil`, as the libraries' filter. `BaselineProbe` and `FallbackExecutor` both start from it, so the probe, the test pass and the fallback run the same tests.

---

## Execution/FallbackExecutor.swift

```swift
struct FallbackExecutor: Sendable {
    let deps: ExecutionDeps
    let configuration: RunnerConfiguration

    func execute(
        input: RunnerInput,
        pool: SimulatorPool,
        in schema: SchemaSandbox
    ) async throws -> [ExecutionResult]
}
```

When the baseline build for all schematized files fails (`BuildError.compilationFailed`) and the unmutated project builds, `MutantExecutor` delegates to `FallbackExecutor`. This executor rebuilds one schematized file at a time, in the schema sandbox.

```mermaid
flowchart TD
    FILES["[SchematizedFile]"] --> LOOP["for each file with schematizable mutants"]
    LOOP --> CACHED{"every mutant of the file cached?"}
    CACHED -- yes --> FINISH["ResultRecorder.finish each"]
    CACHED -- no --> SF["SchemaSandbox.install<br>this file's schema alone"]
    SF --> VERIFY["ApplicationVerifier.verify"]
    VERIFY --> BS["BuildStage<br>incremental"]
    BS -- success --> SEL["TestTargetSelection<br>every bundle with both libraries"]
    SEL --> TES["TestExecutionStage<br>test mutants in this file"]
    BS -- compilationFailed --> UNVIABLE["mark all mutants in file .unviable"]
    BS -- timedOut --> STOP["rethrow: the run stops, nothing recorded"]
    BS -- "any other error" --> THROW["rethrow: the run stops, nothing recorded"]
    TES --> LOOP
    UNVIABLE --> LOOP
    LOOP -- "no file left" --> RESTORE["SchemaSandbox.restore"]
```

For each schematized file, installs that file's schematization alone in the schema sandbox (`SchemaSandbox.install`, which links the previous file back), verifies it with `ApplicationVerifier`, builds it incrementally (Xcode or SPM), and runs the test suite against its mutants; when every file is done the sandbox is restored, every file linked back, for the incompatible path. It used to create a sandbox per file with a `SandboxFactory()` of its own and build each one cold. A file whose mutants are all cached is not built: each cached verdict is reported through `ResultRecorder.finish`. The test pass here runs without a baseline, without targeted suites and without the coverage map: on SPM the bundles are those `TestTargetSelection` keeps, each with both libraries. The sandbox is `MutantExecutor`'s to release. Only the build error that says something about the mutants becomes their verdict: `BuildError.compilationFailed` marks every mutant of the file `.unviable`, each with a mutant log carrying the error's description. `BuildError.timedOut` used to mark them `.timeout`, which counts as detected: a fallback build compiles every mutant of the file at once, so it runs out of time because of the machine — a cold build, nine of them in parallel, a low `--build-timeout` — and not because of any one mutant, and a project whose fallback builds all timed out reported 100% (#176). It is rethrown now, as is every other error — a `CancellationError` from Ctrl-C, a launcher that could not start the build, `BuildError.xctestrunNotFound`, a failed read — so it ends the run instead of being recorded: verdicts reach the cache and the plan journal as soon as they are known, and a run resumed after an interruption would otherwise reuse `unviable` verdicts no build ever gave. Cached verdicts are read through `CacheStore.cachedResult(for:)` and every verdict is recorded through `ResultRecorder`.

---

## Execution/IncompatibleMutantExecutor.swift

```swift
struct IncompatibleMutantExecutor: Sendable {
    let deps: ExecutionDeps
    let sandboxFactory: SandboxFactory
    var importStyle: ImportStyle = .implicit

    static let warmSandboxShare = 2
    static let outsideProjectMessage: String

    func execute(
        _ mutants: [MutantDescriptor],
        configuration: RunnerConfiguration,
        pool: SimulatorPool,
        reusing sandbox: Sandbox? = nil
    ) async throws -> [ExecutionResult]

    func record(_ verdict: Verdict, mutant: MutantDescriptor, configuration: RunnerConfiguration) async -> ExecutionResult
    func storeAndReport(
        mutant: MutantDescriptor,
        sandbox: Sandbox?,
        keepLogsPath: String?,
        buildOutput: String = ""
    ) async -> ExecutionResult
    func rejectTimedOut(_ build: (exitCode: Int32, output: String), configuration: RunnerConfiguration) throws

    struct WarmMutant: Sendable {
        let index: Int
        let mutant: MutantDescriptor
        let content: String
    }

    struct WarmOutcome: Sendable {
        let slot: Int
        let build: (exitCode: Int32, output: String)
        let readyAt: Date?
        let results: [(Int, ExecutionResult)]
    }

    func separateViable(
        _ mutants: [MutantDescriptor], configuration: RunnerConfiguration
    ) async -> ([Int: ExecutionResult], [WarmMutant])
    func runOnWarmSandboxes(
        _ viable: [WarmMutant],
        width: Int,
        configuration: RunnerConfiguration,
        worker: @escaping @Sendable (Int, MutantQueue) async throws -> WarmOutcome
    ) async throws -> [(Int, ExecutionResult)]
    func drain(
        _ queue: MutantQueue, running run: (WarmMutant) async throws -> ExecutionResult
    ) async throws -> [(Int, ExecutionResult)]

    struct Verdict {
        let status: ExecutionStatus
        let output: String
        let duration: Double
        let activated: Bool?
        var buildFailed = false
        var isUnactivatedKill: Bool { get }
        init(raw: ExecutionStatus, output: String, duration: Double, marker: ActivationMarker?)
    }
}
```

Handles mutants that cannot be schematized, and the ones `SchemaNarrower` took out of the schema. `execute` answers every cached mutant first (`ResultRecorder.cached(_:)`), then hands the rest to the SPM path below or to `runXcode` (`IncompatibleMutantExecutor+Xcode.swift`), with the sandbox to reuse: `MutantExecutor` passes the schema sandbox restored to the unmutated project, and it becomes the first warm sandbox on either path, rebuilt incrementally where the clean ones are built cold, and left for `MutantExecutor` to release where the clean ones are released here. Both paths report a mutant without `mutatedSourceContent` unviable before any sandbox is touched, and, in a warm sandbox, a mutant whose file lies outside the project unviable with `outsideProjectMessage` before anything is written: the path would otherwise land on the sandbox root.

**Activation.** Both paths first build the copy `ActivationInstrumenter(importStyle:)` returns, and test it with an activation marker: the environment variable on the SPM path, the same name behind `TEST_RUNNER_` (`testRunnerPrefix`) on the Xcode path, since `xcodebuild` hands those to the test runner without the prefix. `Verdict` reads the marker and classifies the result like a schematized mutant's (`TestExecutionStage.classify`), and a kill without activation (`isUnactivatedKill`) is tested once more, without a rebuild, and judged by that run. When the instrumented copy fails to build, the plain `mutatedSourceContent` is built and tested instead, unmeasured (`activated == nil`): on the SPM path any failure but a timeout, on the Xcode path any build that fails (`buildFailed`). The same holds when the instrumenter returns `nil`. `MutantExecutor` passes the input's `importStyle`, so the import the instrumenter adds matches the project's. The activation is cached with the verdict.

`rejectTimedOut(_:configuration:)` throws `BuildError.timedOut` for a build that ran out of time, which ends the run, on every build of this executor: the warm builds when none of them built, the SPM rebuild of a mutant, and the `build-for-testing` of a mutant on the Xcode path, warm or cold. A build that timed out used to record the mutant `.timeout`, which counts as detected, for the same reason `FallbackExecutor` no longer does. Any other failed build is recorded `.unviable` with the build output by `storeAndReport`, or, on the Xcode path, rebuilt from the plain copy. Cache hits come from `ResultRecorder.cached(_:)`, and every verdict — including a mutation that could not be applied and a failed build — is recorded through `ResultRecorder.record`, by `record(_:mutant:configuration:)` or `storeAndReport`.

```mermaid
flowchart TD
    MUTANTS["incompatible and rerouted mutants"] --> CACHE{"ResultRecorder.cached?"}
    CACHE -- hit --> CACHED["cached result"]
    CACHE -- miss --> CONTENT{"mutatedSourceContent?"}
    CONTENT -- nil --> NA[".unviable: could not be applied"]
    CONTENT -- present --> PT{"project type"}
    PT -- ".xcode, reproducing" --> COLD["runXcodeCold<br>a sandbox and a cold build per attempt<br>xcodeWidth at a time"]
    PT -- ".xcode" --> XWARM["xcodeWidth XcodeWorkers<br>pool slot + the reused sandbox or createClean(disablingSwiftLint: true)<br>one build-for-testing each"]
    XWARM -- "none built" --> XUNVIABLE["every mutant unviable<br>with that build's output<br>a timed-out build stops the run"]
    XWARM --> XDEAL["each worker that built takes<br>the next WarmMutant from the MutantQueue"]
    XDEAL --> XWRITE["write instrumented copy over the link<br>incremental build-for-testing"]
    XWRITE -- built --> LAUNCH["test-without-building<br>-collect-test-diagnostics never"]
    XWRITE -- "build failed" --> XPLAIN["write plain copy<br>incremental build, test, unmeasured"]
    LAUNCH --> PARSE["TestResultResolver"]
    XPLAIN --> PARSE
    PARSE --> XRESTORE["SandboxLink.restore<br>remove .xcresult"]
    PT -- ".spm" --> WARM["warmSandboxes<br>concurrency ÷ 2: the reused sandbox, then createClean ones<br>swift build --build-tests in parallel"]
    WARM -- "none built" --> ALLUNVIABLE["every mutant unviable<br>with that build's output<br>a timed-out build stops the run"]
    WARM --> DEAL["each sandbox that built takes<br>the next WarmMutant from the MutantQueue"]
    DEAL --> WRITE["write instrumented copy<br>incremental swift build --build-tests"]
    WRITE -- built --> TESTS["targeted suite, then swift test<br>each stopped at the first failure"]
    WRITE -- "build failed, not a timeout" --> SPLAIN["write plain copy<br>rebuild, unmeasured"]
    SPLAIN --> TESTS
    TESTS --> SPMPARSE["SPMResultParser"]
    SPMPARSE --> SRESTORE["SandboxLink.restore"]
    XRESTORE --> STORE["ResultRecorder.record<br>results in input order"]
    SRESTORE --> STORE
    COLD --> STORE
```

**SPM path:** Uses warm sandboxes — the reused one first, then clean ones from `SandboxFactory.createClean(projectPath:)` — each built once with `swift build --build-tests` (`ToolRequests.swiftBuildTests`) so that every mutant after the first costs an incremental rebuild rather than a cold one; the reused sandbox's first build is incremental too. For each mutant, writes the mutated source content, wrapped by `LintSuppression.wrapping`, directly into its sandbox — over the sandbox's symlink to the file, removing `.build/manifests` before each build — rebuilds, runs the tests, and restores the original file — the sandbox's symlink to it — through `SandboxLink.restore(at:to:)`. The tests run the way a schematized mutant's do without a coverage map — the map is not used here: the file's own suite first (`TargetedSuites`, handed down by `MutantExecutor` as `targetedSuites`), then — when that neither kills, crashes nor times out — `swift test` over the test target, each run stopped at its first failing test (`OutputStopRule.firstTestFailure`). A reproduction skips the targeted run and lets the whole suite finish. The incompatible path used to run the whole suite to its end for every mutant, killed or not. The restore used to be a `try?` in a `defer`: when re-linking failed, the file was simply gone from the sandbox and every later mutant of that worker failed to build and was cached `unviable`. A failed restore now throws `IntegrityError.sourceNotRestored` and ends the run. Each warm sandbox this executor created is released through `release(keepingFor:)` when its worker is done, so a reproduction keeps them; the reused one is not, since `MutantExecutor` owns it.

The number of sandboxes is half of `--concurrency` (`warmSandboxShare`, never fewer than one, never more than there are mutants). It was a quarter while every sandbox after the first was built cold on every run — a rebuild and a test run each spread over several cores, so four cold builds at once were a load the machine noticed; the sandboxes are now kept between runs (`WarmSandboxes`), so from the second run on each one's warm-up build is incremental and more of them is cheap. Both paths share the shape: `separateViable` reports the mutants without content unviable and turns the rest into `WarmMutant`s with their input index; `runOnWarmSandboxes` puts them in a `MutantQueue`, starts one worker task per sandbox and settles the outcomes. A worker creates or reuses its sandbox, builds it, and — the build having passed — `drain`s the queue, running one mutant at a time until it is empty; its `WarmOutcome` carries the build, the instant it was ready and what it ran. A worker whose warm build failed never takes a mutant, and only when none built, the queue still full, are the mutants reported unviable with the first worker's build output — a timed-out one stops the run. The mutants used to be dealt round-robin after every warm build had finished, which left the reused sandbox, ready in seconds, idle for the half minute the cold ones needed, and left a worker that drew the slow mutants finishing last; now the first sandbox ready starts at once and the others join as they finish building. Results come back in input order whatever the completion order.

The timing follows the overlap: `warmSandboxes` runs from the start to the instant the first sandbox was ready, `incompatible` from there to the end, the slower warm builds counted under the latter, so the two still add up; when no sandbox built, only `warmSandboxes` is recorded. Measured on `swift-cpd`, nine incompatible mutants took 118s of a 176s subset run when they ran one after another in a single sandbox — the first 26s for the cold build, then 9s each — which is what made this worth parallelising.

---

## Execution/MutantQueue.swift

```swift
actor MutantQueue {
    init(_ mutants: [IncompatibleMutantExecutor.WarmMutant])
    func next() -> IncompatibleMutantExecutor.WarmMutant?
    func drain() -> [IncompatibleMutantExecutor.WarmMutant]
}
```

The queue the warm sandboxes take incompatible mutants from. `next` hands out the mutants in input order, one per call, and `nil` once they are gone; `drain` hands out whatever is left at once and empties the queue, which is how the executor reports every mutant unviable when no sandbox built. Being an actor, two workers never get the same mutant. See `IncompatibleMutantExecutor` above for who takes from it and when.

---

## Execution/IncompatibleMutantExecutor+Xcode.swift

```swift
extension IncompatibleMutantExecutor {
    static let testRunnerPrefix: String

    func runXcode(
        _ mutants: [MutantDescriptor],
        scheme: String,
        configuration: RunnerConfiguration,
        pool: SimulatorPool,
        reusing sandbox: Sandbox?
    ) async throws -> [ExecutionResult]

    func runXcodeCold(
        _ mutants: [MutantDescriptor],
        scheme: String,
        configuration: RunnerConfiguration,
        pool: SimulatorPool
    ) async throws -> [ExecutionResult]

    static func xcodeWidth(concurrency: Int, poolSize: Int, mutantCount: Int) -> Int

    struct XcodeWorker: Sendable {
        let sandbox: Sandbox
        let slot: SimulatorSlot
        let scheme: String
    }
}
```

The Xcode path: warm sandboxes, as on the SPM path. `xcodeWidth(concurrency:poolSize:mutantCount:)` workers — half of `--concurrency` (`warmSandboxShare`), never more than the pool has slots nor than there are mutants, never fewer than one — are made in parallel through `runOnWarmSandboxes`: each worker takes a pool slot for as long as it runs and runs one `build-for-testing` for that slot's destination — the first worker in the sandbox given to reuse, the schema sandbox restored, incrementally; the others in a clean sandbox each with its SwiftLint phases off (`SandboxFactory.createClean(projectPath:disablingSwiftLint:)`), cold. A worker whose warm build passed becomes an `XcodeWorker` and drains the `MutantQueue` from that moment, while the others may still be building; for each mutant, the worker writes the instrumented copy, wrapped by `LintSuppression.wrapping`, over the sandbox's link to the file, rebuilds incrementally and runs `test-without-building` (with `-only-testing` when `--target` is set and `-parallel-testing-enabled NO`), and on a failed build writes the plain copy and builds again; then it puts the link back with `SandboxLink.restore` and removes the result bundles. When no warm build passes, every mutant is unviable with that build's output, as on SPM. Results come back in input order, by the `WarmMutant` index. A worker releases its slot and removes its sandbox — unless it is the reused one — when the queue is empty, or when it fails, warming or running a mutant, before the error ends the pass and the other workers with it.

Restoring the link is what makes reuse correct, and it was checked before relying on it: Xcode's build system notices that the path now resolves to an older file and recompiles it, so the next mutant — in that file or another — does not run against the previous mutant's object. `XcodeWarmSandboxIntegrationTests` pins it on `CalcApp`: a killed mutant of `Calculator.swift`, then a mutant of `Validator.swift` that survives only if `Calculator.swift` is back to the original, then another killed one; without the restore the second is killed.

A reproduction keeps the earlier path (`runXcodeCold`): a sandbox of its own per attempt (`SandboxFactory.create(projectPath:mutatedFilePath:mutatedContent:)`), kept for inspection through `release(keepingFor:)`, with a cold build each — at most `xcodeWidth` mutants at a time, each taking a pool slot for its build and test.

**Measured.** On a benchmark copy of `CalcApp` — 300 generated source files added to the framework so that a build has something to do (a cold `build-for-testing` about 6 s on a 16-core machine, an incremental one after a one-file change about 2.8 s), Swift Testing tests, and 11 incompatible mutants in one file of `static let` initialisers, the other files excluded from mutation — each version ran three times end to end with `--operator-tier experimental --timeout 300 --no-cache`, every run reaching the same 7 killed, 2 survived and 2 no-coverage verdicts. "Phase" is the time from the first worker ready to the last verdict; medians of three:

| Destination | Version | Incompatible phase | Whole run |
|---|---|---|---|
| macOS (concurrency resolves to 1) | one cold sandbox per mutant, in turn | 129.3 s | 140.2 s |
| macOS | warm sandbox | 57.7 s (−55%) | 66.8 s (−52%) |
| iOS Simulator, `--concurrency 8` (2 workers) | one cold sandbox per mutant, in turn | 177.6 s | 229.7 s |
| iOS Simulator | cold sandboxes, 2 at a time | 105.0 s (−41%) | 128.1 s |
| iOS Simulator | warm sandboxes, 2 workers | 76.8 s (−57%) | 100.5 s (−56%) |

All three versions had `-collect-test-diagnostics never` for the comparison. `.github/scripts/xcode-incompatible-benchmark/benchmark.swift` makes the fixture (`fixture`), times a version (`run`), prints the table (`summarize`) and times the steps below with `xcodebuild` alone (`timings`); its header gives the worktree recipe for comparing versions and the patch an older one needs for the diagnostics flag. The fixture's cold build is short; on a project whose build takes minutes the cold build each mutant used to pay dominates even more, while the incremental rebuild grows only with the mutated file and what depends on it.

The build and the `test-without-building` run come from `ToolRequests` and share its derived data directory, `.xmr-derived-data` (this path used `.derived-data` before). Every `test-without-building`, here and in `TestExecutionStage`, passes `-collect-test-diagnostics never` (`ToolRequests.noTestDiagnostics`): by default `xcodebuild` collects a sysdiagnose-like report whenever a test fails, which the tool never reads. On the iOS Simulator that made each failing run take twice as long (20.7 s against 8.5 s on the benchmark fixture) and now and then hang — one in three in that measurement, with no other run alongside, and close to ten minutes before `xcodebuild` gave up in another — so that killed mutants came back as timeouts after the full limit. The flag predates every Xcode the tool can be built with — `swift-tools-version: 6.2` needs Xcode 26, and Apple documented `-collect-test-diagnostics never` on its developer forums in September 2022, in the Xcode 14 days — so it also holds when the tool drives an older Xcode chosen with `xcode-select`. It was checked on both test paths with Xcode 27: on the iOS Simulator every `test-without-building` of a schematized run (`-xctestrun`) and of an incompatible one carried it, with no timeout.

A failed build and a test run are both resolved through `TestResultResolver` (`ResultParser` for Xcode), each with a fresh `<UUID>.xcresult` path in the sandbox.

---

## Simulator/SimulatorPool.swift

```swift
actor SimulatorPool {
    init(baseUDID: String?, size: Int, destination: String, launcher: any ProcessLaunching)
    nonisolated let size: Int
    nonisolated var usesSimulators: Bool { get }
    func setUp() async throws
    func acquire() async throws -> SimulatorSlot
    func release(_ slot: SimulatorSlot) async
    func cancelPending(id: UUID)
    func tearDown() async
    static func orphanedClones(in listOutput: String, isAlive: (pid_t) -> Bool) -> [String]
    static func cloneTimeout(dataSize: Int64?) -> Double
}
```

Manages a fixed-size pool of simulator slots for parallel test execution. `MutantExecutor` makes it and runs `setUp` in a task started before the schema build, so the clones are made and booted while the build runs; see `SimulatorPool+Make.swift` below.

| Destination | `setUp` behaviour | `tearDown` behaviour |
|---|---|---|
| `platform=macOS`, SPM, or another destination that needs no simulator | Creates `size` plain slots (empty UDID, the configured destination) | No-op |
| iOS / tvOS / watchOS Simulator | Sweeps orphaned clones, shuts the base simulator down, sizes its data (`SimulatorManager.dataSize`), clones it `size` times one after another (`CloneName.make`) and boots each clone; each slot's destination is the original `platform=` with `id=<clone>` | Shuts down and deletes each clone |

**The clones are made one at a time.** `simctl clone` copies the base device's `data` directory, and clones run in parallel share that copy: eight clones of a 5 GB base take 80 s each and all end together, where one alone takes 11 s. Cloning sequentially costs the same total and gives each clone a timeout that means what it says: `cloneTimeout(dataSize:)` is a minute plus half a minute per GB of the base's data (60 s for a base that cannot be sized, 219 s for 5.3 GB), where a flat minute shared by eight parallel copies failed from about five clones of a 5 GB base. Each clone's UDID is recorded as its `simctl clone` returns, a failed clone stops the rest from being made, and the error carries the base's data size (`cloneFailed(udid:dataSize:)`). If any clone or boot fails, `setUp` runs `tearDown` before rethrowing, so a pool that fails part-way leaves no `XMR-<pid>-<session>-<n>` device behind — the caller only tears down a pool whose `setUp` succeeded.

**The clones' first boot.** `waitForBooted` returns when CoreSimulator reports the clone `Booted`, a few seconds after `simctl boot`; the boot finishes (`simctl bootstatus`) 40–70 s later, and eight clones booting at once keep the machine fully busy for one to four minutes after that — first-boot work of every clone, whatever its base's history, and a second boot of settled clones is lighter but not free. The pool does not wait for it: a wait would cost the storm's own length, which is what the first mutants lose to it anyway, and no reliable signal says when a machine has settled. `ConsoleProgressReporter` says so under the readiness line instead.

**Clones left by other runs.** A run killed with `SIGKILL` or a crash never reaches `tearDown`, and its clones stay registered with CoreSimulator, booted ones still holding memory. Before cloning, `setUp` lists the devices and shuts down and deletes every one `orphanedClones(in:isAlive:)` names, called with `ProcessTree.isAlive`: a clone whose name carries the pid of a process that is gone (`CloneName.isOrphaned`), or one in the `XMR-<session>-<n>` form clones had before the pid was part of the name. The pid is what makes this safe: sweeping every `XMR-*` device would delete the simulators of another run in progress, the mistake the sandbox sweep once made (#86). A device list that cannot be read skips the sweep.

`usesSimulators` reports whether slots are simulator clones. On SPM the plain slots are what bound the parallel test runs to `--concurrency`. On an Xcode destination that needs no simulator every `xcodebuild` runs against the same machine, so `ConfigurationResolver.effectiveConcurrency` resolves concurrency down to 1 there, and `size` with it; it does the same under `--testing-framework xctest`.

`acquire()` returns an available slot immediately or suspends the caller until one is released. The suspension is wrapped with `withTaskCancellationHandler`: when the waiting task is cancelled, `cancelPending(id:)` removes its entry and resumes it with `CancellationError`, so a cancelled waiter neither hangs nor later swallows a released slot.

`release(_:)` resumes the oldest pending `acquire()` waiter, or returns the slot to the available pool if no waiters exist.

---

## Simulator/SimulatorPool+Make.swift

```swift
extension SimulatorPool {
    static func make(for configuration: RunnerConfiguration, launcher: any ProcessLaunching) async throws -> SimulatorPool
}
```

Builds the pool a run's destination needs: the Xcode destination, or `platform=macOS` for a package; plain slots (`baseUDID: nil`) when `SimulatorManager.requiresSimulatorPool(for:)` says no, otherwise clones of the base simulator `resolveBaseUDID(for:)` finds. `size` is the configured concurrency. The pool is not set up here: `MutantExecutor.run` calls `make` and `setUp()` in a task it starts before the first schema build, so the clones are made and booted while the build runs, and awaits that task after the build.

---

## Simulator/CloneName.swift

```swift
enum CloneName {
    static let prefix: String   // "XMR-"
    static func make(session: String, index: Int, pid: pid_t = getpid()) -> String
    static func isOrphaned(_ name: String, isAlive: (pid_t) -> Bool) -> Bool
}
```

Names a simulator clone `XMR-<pid>-<session>-<index>`, the session being eight lowercase hex characters fixed per pool, and tells whether a device so named was left by a run that is gone. `isOrphaned` takes `isAlive` with no default, so every caller says how a pid is checked — `SimulatorPool` passes `ProcessTree.isAlive`, the tests a stub. A current-form name is orphaned when its positive pid is not alive; a pre-pid `XMR-<session>-<index>` name always is, since it has no owner to ask. A name that does not match either form is never orphaned, so a device the tool did not create is never touched.

---

## Simulator/SimulatorSlot.swift

```swift
struct SimulatorSlot: Sendable {
    let udid: String
    let destination: String
}
```

| Field | Description |
|---|---|
| `udid` | Clone UDID for simulator slots; `""` for a plain slot |
| `destination` | The destination string passed to `xcodebuild` for this slot |

---

## Simulator/SimulatorManager.swift

```swift
struct SimulatorManager: Sendable {
    let launcher: any ProcessLaunching
    static func requiresSimulatorPool(for destination: String) -> Bool
    func resolveBaseUDID(for destination: String) async throws -> String
    func waitForBooted(
        udid: String,
        maxAttempts: Int = 60,
        sleepDuration: Duration = .milliseconds(500)
    ) async throws
    func dataSize(of udid: String) async -> Int64?
}
```

Provides simulator lifecycle utilities.

`dataSize(of:)` reads the device's `dataPath` from `xcrun simctl list devices --json` and runs `du -sk` on it, returning the bytes `simctl clone` will copy — 1.3 s for 5.3 GB in 29 000 files — or `nil` when the device is not listed, has no data path, or `du` fails; `SimulatorPool.cloneTimeout` treats `nil` as nothing to copy.

`requiresSimulatorPool(for:)` returns `false` when the destination contains `platform=macOS`; otherwise `true` when it contains `Simulator` or names no `platform=` at all, and `false` for any other platform, such as a device.

`resolveBaseUDID(for:)` takes `id=<udid>` from the destination string as it is; with only `name=<name>`, it looks the name up in `xcrun simctl list devices --json` and returns the first device of that name. Neither form, or a name no device has, throws `SimulatorError.deviceNotFound`.

`waitForBooted(udid:maxAttempts:sleepDuration:)` polls `xcrun simctl list devices --json` up to `maxAttempts` times, `sleepDuration` apart, until the simulator state is `Booted` — 30 seconds with the defaults — and throws `SimulatorError.bootTimeout` otherwise.

---

## Simulator/SimulatorError.swift

```swift
enum SimulatorError: Error, LocalizedError {
    case deviceNotFound(destination: String)
    case bootTimeout(udid: String)
    case cloneFailed(udid: String, dataSize: Int64? = nil)

    var errorDescription: String? { get }
    static func gigabytes(_ bytes: Int64) -> String
}
```

Conforms to `LocalizedError` to provide structured error descriptions that propagate through generic `catch` blocks.

| Case | Condition |
|---|---|
| `deviceNotFound` | No simulator matching the destination string |
| `bootTimeout` | Simulator did not reach `Booted` state within the polling window |
| `cloneFailed` | `xcrun simctl clone` returned a non-zero exit code or ran past its timeout; `udid` is the base simulator's, and `dataSize`, when the base could be sized, makes the message name how much data every clone copies and suggest `xcrun simctl erase <udid>` or a dedicated device; `gigabytes` formats the size, one decimal (`5.3 GB`) |

---

## Execution/MutationCounter.swift

```swift
actor MutationCounter {
    init(total: Int)
    nonisolated let total: Int
    private(set) var completed: Int
    func increment() -> Int
}
```

Tracks execution progress across concurrent tasks. `total` is set once at construction and accessed without actor isolation. `increment()` returns the new index after incrementing (1-based), used to format `"<index>/<total>"` progress lines.

---

## Execution/RunnerInput.swift

```swift
struct RunnerInput: Sendable {
    let projectPath: String
    let projectType: ProjectType
    let timeout: Double
    let concurrency: Int
    let noCache: Bool
    let schematizedFiles: [SchematizedFile]
    let mutants: [MutantDescriptor]
    var importStyle: ImportStyle = .implicit
    var sourceHashes: [String: String] = [:]
}
```

The value produced by `PlanMaterializer` and consumed by `MutantExecutor`.

| Field | Description |
|---|---|
| `schematizedFiles` | One entry per source file containing schematizable mutations, each ending with its own support declarations |
| `mutants` | All mutants, sorted by global index; `isSchematizable` distinguishes the two populations |
| `sourceHashes` | Project-relative path → SHA-256 of every source file of the plan (`PlanMaterializer` fills it from `plan.files`); `CacheStore.adoptCoverage` compares them with the ones the stored coverage map was made against, and `excluding`, `keeping` and `SchemaBatches.split` carry them along |

### Execution/RunnerInput+Excluding.swift

```swift
extension RunnerInput {
    func excluding(_ ids: Set<String>) -> RunnerInput
    func keeping(_ kept: [MutantDescriptor]) -> RunnerInput
}
```

The same input without the mutants of `ids`, for the fallback after `SchemaNarrower` gives up. A file left with no schematizable mutant is dropped. A file that keeps some gets its schema made again from the original source with `SchemaNarrower.regeneratedSchema` and only those mutants, so the excluded `case` that broke the build is not built again. When that schema cannot be made, the file keeps the schema it had. With no ids, the input comes back as it is. `keeping` replaces the mutants and keeps the files as they are: `MutantExecutor` uses it, after `excluding`, to hand `SchemaBatches.split` only the testable schematizable mutants of a run whose suite failed against the schema.

---

## Execution/ExecutionResult.swift

```swift
struct ExecutionResult: Sendable, Codable {
    let descriptor: MutantDescriptor
    let status: ExecutionStatus
    let testDuration: Double
    let killerTestFile: String?
    let activated: Bool?
    let fromCache: Bool
}
```

| Field | Description |
|---|---|
| `descriptor` | The mutant that was tested |
| `status` | Outcome of the test run |
| `testDuration` | Wall-clock seconds for the test-without-building invocation; `0` for cache hits |
| `killerTestFile` | Source file path of the test that killed this mutant; `nil` for non-killed statuses and cache hits without metadata |
| `activated` | Whether the mutated code ran: `true`, `false`, or `nil` when it was not measured — a mutant the instrumenter could not reach or whose instrumented copy did not build, and unviable ones, which never ran |
| `fromCache` | `true` when the verdict was replayed from the cache rather than tested in this run; counted by the summaries' `Verdicts from cache` line |

---

## Execution/ExecutionStatus.swift

```swift
enum ExecutionStatus: Sendable, Equatable {
    case killed(by: String)
    case killedByCrash
    case survived
    case unviable
    case timeout
    case noCoverage

    var isKill: Bool { get }
}
```

`isKill` is `true` for `killed(by:)` and `killedByCrash`. `TestExecutionStage` and `IncompatibleMutantExecutor` use it to find a kill without activation, and `MutantExecutor.requireObservedActivation(in:)` to count the kills.

| Case | Condition |
|---|---|
| `killed(by:)` | Tests failed; `by` contains the test name or failure message |
| `killedByCrash` | Process crashed (fatal error, EXC_BAD_INSTRUCTION) |
| `survived` | Tests passed with the mutation active |
| `unviable` | Mutant could not be compiled |
| `timeout` | Test process was killed by the timeout handler (exit code `-1`) |
| `noCoverage` | No test exercised the mutated code |

Uses custom `Codable` encoding with `kind` / `by` keys to preserve the associated value of `killed(by:)` across cache serialisation.

---

← [Sandbox & Build](06-sandbox-build.md) | Next: [Result Parsing & Cache →](08-result-parsing-cache.md)
