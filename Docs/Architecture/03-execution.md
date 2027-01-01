# Execution Pipeline

← [Discovery Pipeline](02-discovery.md) | Next: [Configuration →](04-configuration.md)

---

## Design

`MutantExecutor` is the entry point for the execution pipeline. It separates mutants into two populations — schematizable and incompatible — and routes each through the appropriate path. The executor supports both Xcode (`xcodebuild`) and SPM (`swift build` and the built test bundles) project types via `ProjectType`. Reports are not its job: it returns `[ExecutionResult]`, and the command that called it hands them to `RunConclusion`.

```mermaid
flowchart TD
    IN[RunnerInput] --> PREP["prepareCacheStore\nsnapshot the test files once · granular invalidation\nadopt a valid coverage map"]
    PREP --> ALLCACHED{every mutant cached?}
    ALLCACHED -- yes --> RETURN[return cached results]
    ALLCACHED -- no --> SF["SandboxFactory.create\nschema sandbox: a kept warm slot,\nor a throwaway one SandboxCleaner registers"]
    SF --> POOLTASK["Task: SimulatorPool.make · setUp\none slot per worker, clones booted\nwhile the build runs"]
    SF --> VERIFY{"ApplicationVerifier\nevery mutant in the sandbox?"}
    VERIFY -- no --> INTEGRITY[throw IntegrityError]
    VERIFY -- yes --> BS["BuildStage\nbuild-for-testing or swift build --build-tests"]
    BS -- "SPM: compilationFailed" --> NARROW["SchemaNarrower\nnarrow the schema, rebuild"]
    BS -- built --> POOL
    NARROW -- rebuilt --> POOL
    NARROW -- "gave up" --> CLEAN{"UnmutatedBuildCheck\nunmutated project builds?"}
    BS -- "Xcode: compilationFailed" --> CLEAN
    BS -- "timedOut, no .xctestrun" --> ABORTB[the run ends]
    CLEAN -- yes --> POOL
    CLEAN -- no --> ABORTU["throw BaselineError.buildFailed"]
    POOLTASK --> POOL["await the pool task\nfirst build only"]
    POOL --> ART{schema built?}
    ART -- "yes, SPM" --> PROBE["BaselineProbe\neach test bundle and library once"]
    ART -- "yes, Xcode" --> XBASE["TestExecutionStage\nunmutated test-without-building once"]
    PROBE -- fails --> SUITE{"UnmutatedSuiteCheck\nschema sandbox restored:\ndoes the suite pass unmutated?"}
    XBASE -- fails --> SUITE
    SUITE -- no --> ABORT[throw BaselineError]
    SUITE -- "yes, whole schema, a body over 16 mutants" --> BATCHES["SchemaBatches\neach batch run like the whole schema\nafter this round"]
    SUITE -- "yes, otherwise" --> IME
    PROBE -- passes --> TES["TestExecutionStage\nthree passes, see below"]
    XBASE -- passes --> TES
    ART -- "no, schematizable mutants left" --> FBP["FallbackExecutor\none file at a time in the schema sandbox"]
    ART -- "no, nothing left" --> IME
    NARROW -- "excluded mutants, rewritten whole-file" --> IME
    TES --> IME["IncompatibleMutantExecutor\nschema sandbox restored + warm sandboxes\nincremental rebuild per mutant"]
    FBP --> IME
    BATCHES --> IME
    IME --> NEXT{another batch?}
    NEXT -- "yes: SchemaSandbox.install" --> VERIFY
    NEXT -- no --> OBS{"kills, and no activation\never observed?"}
    OBS -- yes --> NEVER["throw IntegrityError.activationNeverObserved"]
    OBS -- no --> DOWN["pool.tearDown · sandbox released\nCacheStore.persist · SandboxCleaner.deregister"]
    DOWN --> OUT["[ExecutionResult]"]
```

Every verdict on the way — cached, `noCoverage` without a launch, tested, `unviable` — goes through `ResultRecorder` (log, `CacheStore`, plan journal, progress). The incompatible path runs after the schematizable one in every round, with the mutants the round rerouted; the schema batches, when the suite asked for them, come after it.

**Platform-specific code.** Everything that differs between macOS and Linux sits behind a type of `Sources/SwiftMutationTesting/Platform/` or an `#if` in the one type that needs it ([Platform files](../CodeBase/09-reporting-infrastructure.md#platformsystemcallsswift)): `HostPlatform` decides at compile time that Xcode projects are refused off macOS; `ProcessTree` reads the process table through `DarwinProcessInspector` (`sysctl`) or `LinuxProcessInspector` (`/proc`); `SHA256` is the package's own, since CryptoKit is Apple-only; `SleepInhibitor` is a no-op off macOS. The execution path differs in the test product — a `.xctest` bundle run through `xctest` and SwiftPM's helper on macOS, one executable product run directly on Linux, each with the result shapes its XCTest prints — and in how Swift Testing's event stream is captured there (a FIFO rather than `/dev/fd/2`); both are described with `TestBundleInvocation`, `CoverageStream` and `TestCoverage` below.

## SandboxFactory

Creates an isolated copy of the project in `$TMPDIR/swift-mutation-testing/xmr-<pid>-<UUID>/` (`SandboxName`) — once per run for the schema sandbox, and once for each warm sandbox the incompatible path adds beside it — or, for a `run`, refreshes one the project keeps between runs, `warm-<project key>-<slot>/` (`WarmSandboxes`), so the build on top of it is incremental. Supports both Xcode and SPM projects. The copy runs on a dispatch queue rather than the cooperative pool, since it is blocking file-system work.

**Factory methods:**
- `create(projectPath:schematizedFiles:)` — full sandbox with schematized files: the schema sandbox, the one sandbox of a run that is not a reproduction
- `createClean(projectPath:disablingSwiftLint:)` — clean sandbox without mutations: the warm sandboxes of `IncompatibleMutantExecutor` after the first, SPM and Xcode (the Xcode ones with SwiftLint disabled)
- `create(projectPath:mutatedFilePath:mutatedContent:)` — sandbox with a single mutated file: the cold sandbox of an incompatible Xcode mutant under `reproduce`

**Copy strategy:**
- Skips `.build`, `DerivedData`, and directories prefixed with `.xmr-`
- For `.xcodeproj`: creates fresh `xcuserdata`, copies `xcshareddata`, symlinks everything else; a workspace's `xcshareddata` is copied too
- For source files being replaced (schematized or mutated): writes the new content directly, wrapped in `// swiftlint:disable all` and `// swiftlint:enable all` (`LintSuppression`) so a SwiftLint build tool plugin, which no pbxproj patch reaches, does not fail the build on generated identifiers; `SchemaNarrower` and `IncompatibleMutantExecutor` wrap what they write the same way
- For unchanged `.swift` files, and files that are symlinks in the project: creates symlinks to the originals (fast, space-efficient)
- For every other unchanged file: copies it, keeping its modification date — `actool` rejects a symlinked `icon.json` or layer image, and a folder reference copied into an app bundle keeps its links, which escape the bundle and make the simulator refuse the install (`InvalidSymlink`)
- `create(projectPath:schematizedFiles:)`, and `createClean` when asked, disable SwiftLint `PBXShellScriptBuildPhase` entries by patching the `project.pbxproj` of **every** `.xcodeproj` in the sandbox, at any depth — a workspace's projects included; `.build`, `DerivedData`, `Pods`, `.xmr-derived-data`, `.derived-data`, symlinked directories and the inside of an `.xcodeproj` or `.xcworkspace` are not looked into

The original project is never touched. When execution completes, `Sandbox.release(keepingFor:)` removes the entire `xmr-*` directory — unless the run is a reproduction, which keeps it and prints its path.

**Kept sandboxes.** A `run` claims the project's slots instead: slot 0 for the schema sandbox, the next ones for the warm sandboxes of the incompatible path, each `$TMPDIR/swift-mutation-testing/warm-<sha256 of the resolved project path, 16 hex digits>-<n>/`, held by an exclusive `flock` on its `lock` file for the length of the run — the kernel drops it when the process ends, so a crashed run leaves nothing stale, and two runs of the same project at once take disjoint slots. The factory prunes the slot down to `.build`, `.xmr-derived-data`, the lock and the schematized files whose content did not change (those keep their modification date, so an unchanged schema does not recompile), recreates every link and directory, and the build on top is incremental: on swift-cpd a refreshed sandbox whose sources did not change builds in 2.2 s against 16.6 s cold. Release only unlocks; the directory stays. A kept sandbox whose build fails for a reason that is not a compile error in one of its files — no `error:` under its root — has `.build` and `.xmr-derived-data` removed and is built once more cold (`BuildStage.run`). `--no-warm-sandbox` (or `no-warm-sandbox: true`) removes the project's slots before the run and uses throwaway sandboxes; the orphan sweep leaves `warm-*` alone, and macOS purges what `$TMPDIR` has not used for three days. `reproduce` keeps its cold sandbox as before.

Right after the sandbox is created, and before anything is built, `ApplicationVerifier` checks that it holds every mutant: each schematized copy, without its SwiftLint wrapper, differs from its original and ends with the per-file support declarations, each schematizable mutant has its `case` in the copy, and each incompatible mutant has content that differs from the original. A mutant that did not make it ends the run with `IntegrityError` — a verdict on a mutation that is not in the build says nothing. See [Application Check](05-schematization.md#application-check).

## SandboxCleaner

Handles cleanup of orphaned sandbox directories and signal-based cleanup of the active sandbox.

**Orphaned cleanup (`removeOrphaned`):** Called through `SandboxCleaner.clearLeftovers()` by `RunCommand` just before `MutantExecutor` runs, and by `ReproduceCommand` — never on the `--version`, `--help`, `init`, `plan` or `merge` paths. Scans `$TMPDIR/swift-mutation-testing/` (or a provided directory) for directories prefixed with `xmr-` and removes the ones whose owning process is gone. This cleans up sandboxes from previous interrupted runs that were never cleaned up normally. The same sweep then removes the kept `warm-` slots whose project no longer exists (`WarmSandboxes.removeAbandoned`): each slot records its project's canonical path when claimed, and a slot whose recorded path is gone, or that has no record and no link that still resolves, goes unless a live run holds its lock.

**Orphaned processes (`OrphanedProcessReaper`):** Runs right before the directory sweep. Lists the processes of the current user, reads each one's arguments (`sysctl(KERN_PROCARGS2)` on macOS, `/proc/<pid>/cmdline` on Linux), and kills — with its descendants — any process whose arguments point into an `xmr-<pid>-<UUID>` sandbox whose owner is gone. This is what cleans up after a run that could not clean up itself: killed with `SIGKILL`, or crashed, while a mutant was stuck in a loop. It works from the arguments rather than the directory because the sandbox may already have been deleted while the test binary kept running.

**Signal cleanup (`installSignalHandlers`):** Called first thing in `main`. For `SIGINT`, `SIGTERM` and `SIGHUP` it replaces the default action with a handler that does nothing, and installs a `DispatchSource` signal source per signal on a global queue; the source's event handler runs `terminate`, which kills every test process group still in flight (`ProcessGroupRegistry`), removes the active sandbox directory (if registered) and calls `_exit(1)`. The work runs as ordinary code on a dispatch queue rather than inside a C signal handler, so it is not limited to async-signal-safe calls. Test processes lead their own process groups, so without this a terminal's Ctrl-C would end the tool and leave a looping mutant running. The active path lives in `SandboxRegistry` as a C string behind an `Atomic`, and every operation takes the pointer out with a single exchange, so the signal path and a normal deregister never free it twice.

**Lifecycle:** `MutantExecutor` calls `register(sandbox)` after creating a throwaway sandbox — a kept warm one is not registered, since a signal must not remove it and its lock dies with the process — and `deregister()` when `execute` returns or throws. This ensures the signal handler always has the correct path.

## BuildStage

Runs a single build for all schematizable mutants. Each mutant adds a copy of its function's body to the function's frame in a debug build, and a deep enough frame overflows a secondary thread's stack; when the unmutated suite fails against that build but passes against a clean unmutated one, the schema is built again in batches (`SchemaBatches`) holding at most 16 mutants of any function body. The batches rewrite their files in the same sandbox, so their builds are incremental. A run whose suite passes against the whole schema builds once, however many mutants a body holds.

That sandbox is the only one a run creates with the schema, and the only one it builds cold. `SchemaSandbox` keeps track of which schemas are in it: `install` writes a batch's files over the copies and links the files it leaves out back to their originals, `restore` links every file back. The unmutated checks, the fallback and the incompatible path all run in it, restored to the unmutated project and rebuilt incrementally, instead of each building a clean sandbox of its own cold — on swift-cpd 8.7 s against 17.6 s, and far more on a project that compiles swift-syntax from source. Only the warm sandboxes the incompatible path adds beside it are still built cold.

**Xcode path:** `xcodebuild build-for-testing` → remove the UUID-named `.xctestrun` files a killed run left in `Build/Products`, then choose the build's own (the one of the `-testPlan` plan when the arguments name one, else the only one, else the default test plan's) → parse plist → `BuildArtifact`

**SPM path:** `swift build --build-tests` → `BuildArtifact` (no `.xctestrun` needed)

```mermaid
flowchart TD
    A{ProjectType?}
    A -- .xcode --> B["xcodebuild build-for-testing\n-scheme -destination -derivedDataPath\n-workspace or -project"]
    A -- .spm --> C["swift build --build-tests"]
    B --> D{Exit code?}
    C --> D
    D -- "0, SPM" --> E[BuildArtifact]
    D -- "0, Xcode" --> X{".xctestrun found?"}
    X -- "one, or the named or default plan's" --> E
    X -- no --> XN[throw BuildError.xctestrunNotFound]
    X -- "several, none the default" --> XS[throw BuildError.severalXctestruns]
    D -- "-1, timed out" --> T[throw BuildError.timedOut]
    D -- other --> F[throw BuildError.compilationFailed]
```

| | |
|---|---|
| Input | `Sandbox`, project type, the resolved `XcodeContainer`, `--build-timeout` |
| Output | `BuildArtifact` — derived data path + `.xctestrun` URL and plist (Xcode) or the sandbox's `.build` (SPM) |

The container's relative path is passed as `-workspace` or `-project`, from the sandbox root. The same arguments go to the per-mutant `xcodebuild` calls of `IncompatibleMutantExecutor`, which used to pass none and so built whatever `xcodebuild` found on its own.

**`ToolRequests`** builds every `swift` and `xcodebuild` request of a run — `swift build --build-tests`, `swift test --skip-build [--filter]`, `xcodebuild build-for-testing` and the other `xcodebuild` calls — so the schematized, fallback, incompatible and baseline paths build and test a sandbox the same way, with one derived data directory, `<sandbox>/.xmr-derived-data`. The incompatible Xcode path used `.derived-data` before. Every `xcodebuild test-without-building` also passes `ToolRequests.noTestDiagnostics`, `-collect-test-diagnostics never`, so no run of a mutant pays for diagnostics nobody reads, and every `build-for-testing` passes `ToolRequests.skipPackageValidation`, `-skipPackagePluginValidation -skipMacroValidation`, so a package's build tool plugins and macros run without the trust prompt a headless build cannot answer. Every build also skips the index store nobody reads in a sandbox — `--disable-index-store` on `swift build`, `COMPILER_INDEX_STORE_ENABLE=NO` on `build-for-testing`, placed before the user's `--xcodebuild-arg` settings because `xcodebuild` takes the last value of a repeated setting, so a user's wins — which took 1.1 s off a 15 s cold build of swift-cpd and 1.3 s off a 5.4 s one of the CalcApp fixture; `--skip-update`, a shared module cache (`swift build` under Swift Build keeps its own `ModuleCache.noindex` and ignores `-module-cache-path`), `DEBUG_INFORMATION_FORMAT=dwarf`, `ONLY_ACTIVE_ARCH=YES` and `-skipPackageUpdates` measured nothing and are not passed.

`BuildError` conforms to `LocalizedError`, providing structured error descriptions. On `BuildError.compilationFailed`, `MutantExecutor` hands an SPM build to `SchemaNarrower`, which takes out the mutants whose `case` the compiler blamed, regenerates their files' schemas and rebuilds until the build compiles. A compiler error on the closing brace of a dispatch, or of the block that holds it, blames every mutant of that dispatch (`DispatchEndings`), so only that function leaves the shared build; any other error line blames the nearest `case` above it. The mutants it took out are rewritten as whole-file mutants (`MutationRewriter`) and run on the incompatible path, or recorded `unviable` when the rewrite changes nothing. When it can blame no `case` it gives up — and on the Xcode path a failed build always does. `UnmutatedBuildCheck` then links the schema sandbox's files back to the originals and builds it again, incrementally: if that fails too, the project itself does not build, and the run ends with `BaselineError.buildFailed` and the build's output instead of reporting every mutant unviable. Otherwise `FallbackExecutor` takes over with per-file rebuilds rather than aborting. A build that times out or yields no `.xctestrun`, or several with no default test plan among them, and any other thrown error, propagate up and end the run.

## SimulatorPool

`SimulatorPool` is an `actor` that manages a pool of worker slots for parallel test execution, one per resolved worker (`--concurrency`). `SimulatorPool.make(for:launcher:)` picks the pool from the configuration's destination: simulator clones when `SimulatorManager.requiresSimulatorPool(for:)` says so — a destination naming a `Simulator` platform, or no platform at all — plain slots otherwise. The pool is made and set up in a task `MutantExecutor` starts before the schema build, so cloning and booting the simulators overlaps the build; the run awaits it after the first build (the `workers` phase) and shares it with every path: normal, fallback and incompatible.

| Destination | Behaviour |
|---|---|
| `platform=macOS`, and every SPM run | One plain slot per worker, no simulator; `setUp` creates the slots and `tearDown` is a no-op |
| iOS / tvOS / watchOS / visionOS simulator | Removes orphaned clones, shuts the base simulator down, clones it N times (one per worker) one after another — parallel clones share the copy of the base's data, so a timeout per clone that grows with that data (a minute plus half a minute per GB) replaces a flat minute that a 5 GB base ran past — and boots each clone on `setUp`; shuts down and deletes the clones on `tearDown`, and on a failed `setUp` |

**The pool size is the worker count.** `ConfigurationResolver.effectiveConcurrency` resolves `--concurrency` before the pool is made: an SPM run keeps the requested count, and an Xcode run keeps it only for a destination that needs a simulator pool and a testing framework other than XCTest — one worker otherwise — rather than reporting a number the run will not honour. `usesSimulators` lets the reporter say "worker" instead of claiming simulators that do not exist.

**Clone names.** Each clone is named `XMR-<pid>-<session>-<n>` (`CloneName`): the tool's process id, an eight-hex-digit session id per pool, and the slot index. Before cloning, `setUp` lists the simulators (`simctl list devices --json`) and deletes every clone whose owning process is gone — or that carries the older `XMR-<session>-<n>` name, which has no owner to ask — so a run that was killed before its `tearDown` does not leave simulators behind for good.

`acquire()` returns an available `SimulatorSlot` or suspends the caller until one is released. A `withTaskCancellationHandler` wraps the suspension — if the owning task is cancelled, the slot is released immediately to avoid a permanent deadlock.

`SimulatorError` conforms to `LocalizedError` and covers three failure modes: `deviceNotFound(destination:)`, `bootTimeout(udid:)`, and `cloneFailed(udid:dataSize:)`, whose message names the base's data size when it is known and suggests `xcrun simctl erase` or a dedicated device. Each provides a structured `errorDescription` for diagnostics.

## Baseline Validation

Before the first mutant runs, the suite is run once with no mutant selected. `__swiftMutationTestingID_<hash>` is empty, so every schema falls through to its `default` branch and the original code executes.

The run continues only if that suite passes, or if it fails only against the schema: a suite that fails against a schema build is run again against the unmutated project (`UnmutatedSuiteCheck`) — the schema sandbox with its files linked back, rebuilt incrementally — and when it passes there the schema is built again in batches if a function body holds more than 16 mutants, or the mutants are built one by one on the incompatible path, instead of the run ending. A suite that already fails without a mutation kills every mutant it reaches, so every verdict it produces is worthless — and nothing in the report would reveal it. `BaselineProbe` throws `BaselineError` instead, naming the failing tests, the timeout that stopped the suite, or the output it failed with (written to `baseline.log` under `--keep-logs`).

**The baseline and the library probe are the same run.** A package builds one test bundle per test target. Each bundle is invoked once with each testing library against the unmutated sandbox, and that single invocation answers both questions: a bundle and library reporting no tests — exit 69 from SwiftPM's helper, `Executed 0 tests` from `xctest` — is dropped from every mutant's run, and one that does have tests must pass them. A bundle with tests in neither library is dropped altogether, unless no bundle has any, in which case every bundle keeps both libraries. Only when no bundle was produced does the baseline fall back to a separate `swift test --skip-build`. On Linux SwiftPM builds one executable test product, `<Package>PackageTests.xctest`, instead of bundle directories; it is listed as the one bundle (`TestProductLayout.executable`), asked for its XCTest tests with `-l` before the baseline, and probed and run the same way, the product running itself in place of `xctest` and the helper. `--target` naming a bundle narrows the run to that bundle (`TestTargetSelection`); otherwise it is passed on as a filter. The probe runs the suite to the end; mutants stop at their first failing test.

**On Xcode the baseline is one `test-without-building`.** `TestExecutionStage.requireXcodeBaselineToPass` runs the built `.xctestrun` once, with no mutant selected, on a slot of the pool, so it uses the destination, `--target` (`-only-testing`) and `--xcodebuild-arg` arguments every mutant's run uses, under `--timeout`. Its outcome is read as a mutant's is, from the `.xcresult` bundle or the output, and `BaselineProbe.requirePassing` applies the same rule as on SPM: the failing tests named from the output, or from the `.xcresult` when the output names none, the timeout, or the output. There is no library probe here: `xcodebuild` runs both libraries itself. The baseline costs one run of the suite, which an Xcode run used to skip, leaving a failing suite to kill every mutant.

## TestExecutionStage

Runs each mutant's tests in parallel via `withThrowingTaskGroup` — `xcodebuild test-without-building` on the Xcode path, the test bundles directly on the SPM one — in three passes. The first pass starts with the mutants the cache remembers as slowest (`SlowestFirst`): the ones never tested first — a `NegateConditional` or `RelationalOperatorReplacement` mutant in a `while` or `repeat` condition before the rest, since that is what loops — then the rest by their last known duration, longest first. The longest jobs first shortens the tail of the pass; nothing else about the passes changes.

```mermaid
flowchart TD
    MUTANTS["[MutantDescriptor]"] --> TG
    subgraph TG["pass 1 — withThrowingTaskGroup (concurrency N, measured limit or timeout × 2; the timeout alone when one mutant is left to measure)"]
        T1["Task: mutant 1\nacquire slot → reaching tests, or targeted suite then full suite → release"] & T2["Task: mutant 2"] & T3["Task: mutant N"]
    end
    TG -- settled --> RESULTS["[ExecutionResult]"]
    TG -- still running at the limit --> SG
    subgraph SG["pass 2 — the stragglers (cores ÷ 2, limit = timeout)"]
        S1["Task: straggler 1"] & S2["Task: straggler M"]
    end
    SG --> RESULTS
    TG -- killed without activation --> RG
    subgraph RG["pass 3 — kills without activation (one at a time, limit = timeout)"]
        R1["Task: unactivated kill 1"] --> R2["Task: unactivated kill K"]
    end
    RG --> RESULTS
```

**Per-mutant execution, Xcode path:**

1. Check cache — return cached result immediately if `noCache` is false and a match exists (`ResultRecorder.cached`, which reads `CacheStore.cachedResult(for:)`)
2. With a coverage map, a mutant whose function body no test reached is recorded `noCoverage`, not activated, without any `xcodebuild`, as on SPM
3. Activate the mutant: `XCTestRunPlist.activating(_:activationFile:coverageFile:)` injects the mutant ID and the activation marker path into the `EnvironmentVariables` of every test target, in a fresh `.xctestrun` copy
4. Acquire a simulator slot from the pool
5. Run `xcodebuild test-without-building -xctestrun <path> -destination <slot> -resultBundlePath <xcresult> -derivedDataPath <dir> -collect-test-diagnostics never [-only-testing <id>…] [--xcodebuild-arg …]` — the `--xcodebuild-arg` arguments without `-testPlan` and its value (`ToolRequests.withoutTestPlan`), which only a call that takes a scheme accepts; the plan was chosen when the build's `.xctestrun` was — with a coverage map, one `-only-testing` per test that reaches the mutant's function body (`TestExecutionStage.onlyTesting`), kept to the `--target` target when one is set; without a map, for a body reached outside every test, or in a reproduction, `-only-testing <target>` when `--target` is set, as before
6. Release the simulator slot
7. Parse the result via `ResultParser`, then delete the `.xcresult` bundle
8. Record the verdict through `ResultRecorder`: mutant log, `CacheStore`, plan journal, progress

**Per-mutant execution, SPM path:** the mutant id travels in the environment rather than in a plist, and the bundle is invoked directly instead of through `swift test`. When the run has a coverage map (below), a mutant runs **only the tests that reach its function body**, in the bundles of their modules, the XCTest ones as one comma-separated `-XCTest` list and the Swift Testing ones as one anchored `--filter` each — on Linux the XCTest ones as one qualified `Module.Class/test` argument each, the only form the product's filter accepts, which is why the probe lists the product's tests first — stopping at the first failing test; a mutant whose body no test reached is `noCoverage` without any test process — the verdict the activation marker would give — and a mutant whose body was reached outside every test, before the first or after the last, runs as below. Without a map, two things happen before the whole suite is asked:

1. If a suite is named after the mutated file — `FooTests` for `Foo.swift`, and it declares a type of that name (`TargetedSuites`, read from the run's one snapshot of the test files) — it runs alone first, in the bundle of the test target that declares it. A failure, crash or timeout ends that attempt and skips the wider suite because the whole suite would hang on the same code, and a timeout is detected as a kill is.
2. Otherwise, or if that run let the mutant live, the whole suite runs: every bundle in name order, each with only the libraries the probe found tests in, stopping at the first failing test.

Either run stops at its first failing test: a mutant is killed by one test, and `TestOutputParser` reports that one; on Linux, where XCTest names it `Class.test`, `TestExecutionContext.qualified` gives it its module back from the product's listing when the name is unambiguous. See `ProcessRunner` in [09 — Reporting & Infrastructure](../CodeBase/09-reporting-infrastructure.md) for the mechanism. A reproduction skips the targeted suite and runs everything to the end.

**Batches and the launcher.** A library's request is built from the tests it must run (`TestBundleInvocation.filterBatches`). A list too long for one process is split into batches that run in turn, at most 2,048 arguments and 512 KiB of them, so a Swift Testing batch holds up to (2,048 − the fixed arguments) ÷ 2 filters; one test id too large for a batch runs the library's whole bundle instead. The libraries of a bundle run in the order of `--testing-framework`, the preferred one first. With `--test-launcher` every one of these requests — the baseline's probes and each mutant's — starts through that program as `<launcher> /usr/bin/env DYLD_…=… <xcrun or swiftpm-testing-helper> <arguments>`: macOS removes `DYLD_*` from the environment of its own programs, so the loader variables become arguments. The build, the `swift test` that runs when no bundle was built, and the `swift test` runs of `IncompatibleMutantExecutor` do not go through it.

**The coverage map.** The baseline is where the map comes from: when the cache holds no map valid for this run — none yet, a test file added, modified or removed, or any source file of the plan changed, since an edited caller can make a test reach code it did not reach before — the baseline runs serialized — `xctest` is serial, and Swift Testing gets `--no-parallel` with its event stream (`--event-stream-output-path`, version 0) written to its stderr as `/dev/fd/2` on macOS, and on Linux to a FIFO the probe drains and appends to the console afterwards (`CoverageStream`), since the library opens that path with `fopen` and `/dev/fd/2` would start a new description at offset 0 and overwrite the capture — with `__SWIFT_MUTATION_TESTING_COVERAGE_FILE` naming the very file the test process's output is captured in (`ProcessRequest.outputURL`), opened for appending by everyone. In collection mode the `default:` branch of every schema dispatch — the branch the baseline runs — appends one `__swiftMutationTestingReached <file suffix>:<body start>` line to that file the first time it runs within the current test (`SupportDeclarations.perFile`), from the test process or from any process it spawns with its environment, since a test that runs the product as a subprocess reaches code that way; both libraries write their own per-test lines to stderr unbuffered, and stderr is that file, so the records sit in order between `Test Case '-[…]' started.`/`passed` and the `testStarted`/`testEnded` events; `CoverageOutputParser` joins them by that order, with no clock. The map (`TestCoverage`) records the function bodies it measured as well as the tests that reached them, so a mutant whose body it did not measure has an unknown reach and runs as if there were no map; a baseline that finds the stored map not covering every body of the schema collects again, and a new map is merged into the stored one (`TestCoverage.updated(with:)`). It goes to `metadata.json` with the hashes of the sources it was made against, and the next run that changed nothing adopts it and runs its baseline parallel as before — and, when every mutant still to be tested is schematizable and has a known reach, only the tests that reach them, since the rest cannot decide any verdict (`MutantExecutor.reachingTestsLeft`; SPM, not under `--no-cache`). `--no-cache` collects nothing and uses nothing; a schema batch never collects, since its schema holds only part of the dispatches, and uses only a map a whole-schema run made. What the map cannot see: a function run once in a test whose result is memoized — a `static let`, a cache — and read by later tests; those later tests do not run against its mutants.

**The coverage map on Xcode.** The same baseline collects it: when the store holds no valid map and the run is not `--no-cache`, `requireXcodeBaselineToPass` runs the plain `.xctestrun` with `__SWIFT_MUTATION_TESTING_COVERAGE_FILE` naming a `coverage-<UUID>.log` in the sandbox and `__SWIFT_MUTATION_TESTING_COVERAGE_REDIRECT` set — both reach the test host through the plist's `EnvironmentVariables`, like the mutant id — and with `-parallel-testing-enabled NO`, since Swift Testing runs its tests concurrently inside the host under `xcodebuild` and the console would interleave. The host's stderr is a pipe to `xcodebuild`, whose size never changes, so the schema's support block `dup2`s the records file over fd 2 at the first reach: from then on XCTest's `Test Case '-[…]' started.` lines and Swift Testing's console lines (`◇ Suite Outer started.`, `◇ Test add() started.`, `✔ Test add() passed after …`) land in that file, in order with the records, and its size grows per line as on SPM; what the host wrote before the redirect is in `xcodebuild`'s captured output, so the parser reads the output followed by the file, after stripping the `XCTestOutputBarrier` tokens the runner glues to lines. `CoverageOutputParser(xcodeTargets:)` makes `-only-testing` identifiers from them: `Target/Class/test` for XCTest (the module of `-[Module.Class test]` mapped to the target through the xctestrun's `ProductModuleName` → `BlueprintName`), `Target/Suite/…/test()` for Swift Testing from the suite lines opened and closed around the test, the target being the bundle of the enclosing `Test Suite '<Bundle>.xctest' started` line — a line XCTest prints only for a bundle that has XCTest tests, so a Swift Testing-only bundle leaves its ids without a target (`/Suite/test()`), and `TestCoverage.resolvingTargets` fills them in from the baseline's own `.xcresult`, whose test identifiers (`test://com.apple.xcode/<scheme>/<Target>/<path>`, read by `XCResultParser.testIdentifiers`) name every test with its target: a path found under two targets becomes one id per target, one found nowhere takes the xctestrun's only target, or is dropped when there are several — never a guess that could run fewer tests than reach the site. A test or suite declared with a display name shows no function or type name on the console, so a display-named test counts as its enclosing suite (or the whole target at top level) and a test under a display-named suite as the last named ancestor — a mutant they reach runs that suite, never fewer tests than reach it. The map is stored and adopted exactly as on SPM; a baseline that reuses a map runs parallel, as before.

Both paths hand each test process an activation marker path. A passing suite whose marker was never written is reported as `noCoverage` rather than `survived`; a kill without the marker is run once more, and a kill or a timeout without the marker in the final run keeps its verdict and becomes an integrity warning. See [Activation Marker](05-schematization.md#activation-marker).

**First attempt.** On SwiftPM, a successful whole-schema baseline that collects coverage also supplies test durations for this run. The executor uses the actual bundle and library requests for each mutant. When each reaching test has one unambiguous measurement, the requests share `min(timeout, max(10, timeout-factor × total test seconds + 3 × request count))` seconds. The factor defaults to 4. Setting it to 0 keeps the usual first-pass limit of twice `--timeout`, as do a reused coverage map, missing timings, unknown reach, reproduction, split batches, file fallback and Xcode.

**Confirmation.** The first expiry sets the mutant aside — unless at most one mutant is left to measure (not cached, not unreached by the map): then the first pass already runs it alone under the full `--timeout`, and its timeout is final. Once the parallel pass drains, the executor retries each timeout from scratch with a fresh activation marker and the full `--timeout`, even if the first limit reached that cap. The retry pass uses half the machine's cores, with at least one worker and at most `--concurrency`. Only the final attempt supplies the verdict, activation, log and duration.

**Shared files.** An SPM run's workers run the same bundles from one sandbox, with the same working directory, temporary directory and `#filePath` paths, so a test that writes a file at a fixed path can fail because a copy of it in another worker removed or rewrote that file. When the mutated code ran, such a failure is a kill like any other, and nothing reruns it; the run cannot tell it from a real one.

**Rerun of kills without activation.** A mutant killed in the first pass without its marker is set aside too (a crash counts as a kill here). After the timeout pass, each one runs once more, alone, under the configured `--timeout`, and that run decides. A flaky test usually passes the second time; a kill that repeats without activation is systematic and stays an integrity warning.

**Dynamic concurrency:** each pass seeds its workers, then adds one new task for each completed task, keeping exactly that many active at all times.

## FallbackExecutor

When the build for all schematized files fails and cannot be narrowed (`BuildError.compilationFailed`), `MutantExecutor` delegates to `FallbackExecutor`. This executor rebuilds one schematized file at a time — if one file causes a compilation error, the others can still be tested.

```mermaid
flowchart TD
    FILES["[SchematizedFile]"] --> LOOP["For each file"]
    LOOP --> CACHED{"every mutant\nof the file cached?"}
    CACHED -- yes --> DONE[cached results]
    CACHED -- no --> SF["SchemaSandbox.install\nthis file's schema alone"]
    SF --> AV[ApplicationVerifier]
    AV --> BS["BuildStage\nincremental"]
    BS -- success --> TES["TestExecutionStage\ntest mutants in this file"]
    BS -- compilationFailed --> UNVIABLE["Mark all mutants in file\n.unviable"]
    BS -- timedOut --> STOP["the run stops"]
    TES --> LOOP
    UNVIABLE --> LOOP
    LOOP -- done --> RESTORE["SchemaSandbox.restore"]
```

For each schematized file, `FallbackExecutor` installs that file's schematization alone in the schema sandbox — the previous file goes back to its link — checks it, builds it incrementally, and runs the test suite against its mutants, through the same three passes and the shared pool; every file is linked back at the end. It used to create a sandbox per file and build each one cold. Files whose builds fail to compile have all their mutants marked as `.unviable`, each with a mutant log holding the build error. A build that times out ends the run with `BuildError.timedOut`: the file holds all its mutants at once, so running out of time says nothing about any of them, and recording them `.timeout` would count them as detected. Any other error — cancellation included — is rethrown and recorded as no verdict, since the journal would carry it into a resumed run. Verdicts are recorded through `ResultRecorder`.

## IncompatibleMutantExecutor

Handles mutants that cannot be schematized — mutations outside function bodies (e.g. in stored property initializers or global scope) — and the mutants `SchemaNarrower` took out of the schema. Each incompatible mutant requires its own rebuild before its tests can run, which makes these the most expensive mutants in a run. Both project types therefore run them in **warm sandboxes**: unmutated copies of the project, each built once up front, so that every mutant after the first costs an incremental rebuild rather than a cold one. The first warm sandbox is the schema sandbox, its files linked back to the originals and rebuilt incrementally; the others are clean copies built cold. The mutants wait in a queue (`MutantQueue`), and each sandbox starts taking from it the moment its own warm build succeeds, so the schema sandbox runs the first mutants while the clean ones are still building, and a sandbox that drew a slow mutant simply takes fewer.

```mermaid
flowchart TD
    MUTANT["MutantDescriptor\nisSchematizable = false"] --> CACHE{cached?}
    CACHE -- yes --> REC[ResultRecorder]
    CACHE -- no --> PT{ProjectType?}
    PT -- .xcode --> REPRO{reproduce?}
    REPRO -- yes --> COLD["one cold sandbox per attempt\nSandboxFactory.create(mutatedFilePath:)"]
    REPRO -- no --> XW["xcodeWidth warm workers\neach: pool slot + build-for-testing\nthe schema sandbox first, then createClean"]
    PT -- .spm --> SW["warm sandboxes\nconcurrency ÷ 2, swift build --build-tests\nthe schema sandbox first, then createClean"]
    XW -- none built --> UNVIABLE[".unviable\nwith the warm build's output\n(a timed-out build stops the run)"]
    SW -- none built --> UNVIABLE
    XW --> DEAL["each sandbox that built takes\nthe next mutant from the MutantQueue"]
    SW --> DEAL
    DEAL --> WRITE["write mutated file\nincremental rebuild → tests → restore"]
    COLD --> REC
    WRITE --> REC
    UNVIABLE --> REC
```

Cache hits and every verdict — a mutation that could not be applied and a failed build included — go through `ResultRecorder`, as on the other paths.

**Activation:** each mutant is first built with a call that records when its mutated code runs, and tested with the activation marker, so an unreached survivor is `noCoverage` and a kill without activation is run once more, as on the schematized path. If that copy does not build, the plain mutant is built and tested unmeasured. See [Activation Marker](05-schematization.md#activation-marker).

**Xcode path:** `xcodeWidth` workers — half of `--concurrency`, never more than the pool's slots or the mutants, never fewer than one. Each worker acquires a pool slot and runs `build-for-testing` for the slot's destination, the workers in parallel: the first in the schema sandbox `MutantExecutor` hands over restored, incrementally, the others in a clean sandbox each (`createClean`, SwiftLint disabled), cold. A worker whose warm build succeeded takes mutants from the queue, one at a time, until it is empty, starting as soon as its own build is done; for each, the mutated source is written into the worker's sandbox, `build-for-testing` rebuilds incrementally, `xcodebuild test-without-building` runs with `-parallel-testing-enabled NO` and `-collect-test-diagnostics never`, and the original file is restored and the `.xcresult` bundles removed. Each worker gives its slot back to the pool and removes its clean sandbox when the queue is empty; the schema sandbox stays for `MutantExecutor` to release. Under `reproduce`, each attempt instead builds in a cold sandbox of its own (`SandboxFactory.create(projectPath:mutatedFilePath:mutatedContent:)`), which the reproduction keeps.

**SPM path:** half of `--concurrency` warm sandboxes, never fewer than one and never more than there are mutants, built in parallel: the schema sandbox restored, then clean ones (`SandboxFactory.createClean(projectPath:)`) for the rest. Each sandbox that built takes mutants from the queue as soon as its own build is done; for each, the mutated source is written into its sandbox, the package is rebuilt, and `swift test --skip-build` runs the file's own suite first — `FooTests` for `Foo.swift`, as on the schematized path — then, unless that one killed the mutant or timed out, the whole suite, each stopping at the first failing test; the original file is then restored.

On both paths a sandbox whose warm build failed never takes a mutant, and only when none built are the mutants reported unviable with that build's output (a warm build that times out ends the run with `BuildError.timedOut`). Results come back in input order whatever the order the sandboxes finished them in.

## TestResultResolver

`TestResultResolver` determines the `TestRunOutcome` of a completed test run. It delegates to the appropriate parser based on project type; `TestExecutionStage` and the SPM incompatible path call the parsers directly.

```mermaid
flowchart TD
    TLR[TestLaunchResult] --> TR[TestResultResolver]
    TR -- .xcode --> RP["ResultParser\nxcresulttool, then output parsing"]
    TR -- .spm --> SP["SPMResultParser\noutput-only parsing"]
    RP --> OUT[TestRunOutcome]
    SP --> OUT
```

**Xcode path (`ResultParser`):** On a non-zero exit, reads the `.xcresult` bundle via `xcresulttool get test-results tests` for the failing test; when that cannot be read, it falls back to the XCTest and Swift Testing failure patterns in stdout/stderr (`TestOutputParser`). The caller deletes the bundle afterwards.

**SPM path (`SPMResultParser`):** Parses exit code and stdout/stderr output only (no `.xcresult` bundles). Uses `TestOutputParser` to detect failure patterns.

| Condition | Outcome |
|---|---|
| Exit code `-1` (killed by timeout) | `.timedOut` |
| Exit code `0` | `.testsSucceeded` (survived) |
| Exit code non-zero + test failure pattern | `.testsFailed(failingTest:)` (killed) |
| Exit code non-zero + a fatal error, or test output with no failure | `.crashed` |
| Exit code non-zero + empty output (SPM) | `.crashed` |
| Exit code non-zero + no test output at all | `.unviable` |

**Failure patterns detected:**

| Framework | Pattern |
|---|---|
| XCTest | `Test Case '-[…]' failed` |
| Swift Testing | `Test "…" failed`, `Test "…" recorded an issue` (a known issue is not a failure) |

## CacheStore

`CacheStore` is an `actor` that persists `ExecutionStatus` results across runs, keyed by `MutantCacheKey`. It supports granular per-file cache invalidation.

```
MutantCacheKey
├── filePath           — source file path
├── fileContentHash    — SHA-256 of the unmutated source file content
├── operatorIdentifier — mutation operator name
├── utf8Offset         — mutation position
├── originalText       — token before mutation
└── mutatedText        — token after mutation
```

Cache is stored at `<project>/.swift-mutation-testing-cache/results.json`, with its metadata (`metadata.json`: test file hashes, test selection, format version, and the coverage map with the source hashes it was made against) beside it. A cached result is used only if `noCache` is false; under `--no-cache` nothing is read or written. A timeout is never cached as a verdict: it says as much about the machine as about the mutant. Its duration is kept, like every verdict's, for the next run to start it early.

**Granular invalidation:** Instead of invalidating the entire cache when any test file changes, `CacheStore` tracks which test file killed each mutant via `killerTestFile` metadata. On each run, `MutantExecutor.prepareCacheStore` takes one snapshot of the test files (`TestFilesHasher.snapshot`: their paths, contents and per-file hashes) — the same snapshot later feeds `KillerTestFileResolver` and `TargetedSuites`, so no test file is read twice — compares the hashes against the stored ones via `changedTestFiles(current:)` to produce a `TestFileDiff`, and calls `invalidate(diff:)` with status-aware rules:

| Change | `.killed` | `.survived` / `.noCoverage` / `.killedByCrash` | `.unviable` |
|---|---|---|---|
| Test file **added** | kept | invalidated | kept (permanent) |
| Test file **modified** | invalidated if killer matches | invalidated | kept (permanent) |
| Test file **removed** | invalidated if killer matches | invalidated | kept (permanent) |

A kill with no recorded killer file is invalidated by any change. `.unviable` is permanent because it is a property of the mutant: a mutant that does not compile stays uncompilable however the tests change. Everything else is a statement about what happened when the tests ran, and is re-measured — including `.killedByCrash`, which used to be grouped with `.unviable` and so could never be cleared once recorded.

Each entry also remembers whether the mutated code ran, so a cached `noCoverage` stays `noCoverage` and a cached kill without activation is still reported as a warning. The format is versioned (`formatVersion` 6: 2 added activation, 3 measured it for incompatible mutants, 4 drops the `unviable` verdicts recorded while a SwiftLint build tool plugin failed the build on generated code, 5 keeps every verdict's duration, a timeout's included, for `SlowestFirst`, 6 drops coverage maps that kept a top-level Swift Testing test's source location in its ids or did not record the functions they measured, with the `noCoverage` verdicts they produced); a cache in another format is discarded once, with a warning. Every stored verdict is also appended to `journal.jsonl`, so an interrupted run loses none; see [Resuming](06-plans.md#resuming).

**Test selection:** the metadata also records what the tests ran against — the Xcode scheme, destination, container and extra `xcodebuild` arguments, `--test-launcher`, `--target` and the testing library (`CacheTestSelection`). When a run's selection differs from the cache's, every cached verdict and the journal are discarded first, with a note on stderr: a verdict from one test target says nothing about another. The console and Markdown summaries show `Verdicts from cache: N of M` whenever some verdicts were reused, so a reused verdict is never invisible.

Source changes are handled separately, by the key rather than by the diff: `MutantCacheKey.fileContentHash` is the hash of the unmutated file, so editing the code under test produces different keys and the old verdicts are simply not found.

`KillerTestFileResolver` maps test names back to source file paths by matching XCTest class names and Swift Testing function names against the project's test file list.

## ResultRecorder

Every verdict, whichever path reached it, goes through `ResultRecorder.record(...)`: the mutant's log (`MutantLogWriter`, under `--keep-logs`), the cache and its journal — and the plan journal of a planned run — the killer test file, the progress count and the `mutantFinished` event. A cached verdict comes back through `cached(_:)`, counted and reported the same way. Before it, each executor repeated those steps and some skipped the log: a fallback build failure or a mutation that could not be applied now leaves a mutant log like any other verdict.

## Reporting

### Progress Reporting

`ConsoleProgressReporter` (actor) streams discovery, build, worker and per-mutant events (`RunnerEvent`) to stdout during execution. `SilentProgressReporter` is a no-op substitute used when `--quiet` is active. `DiagnosticsProgressReporter` prints one `path:line:column: warning: …` line per undetected mutant as its verdict arrives, for `--diagnostics xcode`; when both are wanted, `CompositeProgressReporter` hands every event to each in turn (`MutantExecutor.progressReporter(for:)`).

### Final Reports

`RunnerSummary` aggregates all `ExecutionResult` values and computes the mutation score. It also counts the mutants whose detection is not proven — a final timeout, or a kill without confirmed activation — which `--max-inconclusive` limits (a mutant counts once, whatever its reasons: `timeout`, `activationUnknown` when the activation was not measured, `notActivated`). `RunConclusion` prints it with `TextReporter`, prints the time by phase (`TimingReporter`) under `--timing` and writes it as `timing.json` under `--keep-logs`, evaluates the quality gate, has `ReportWriter` write the requested files, then prints the gate (`GateReporter`) and writes `--write-baseline`.

### Time by Phase

`PhaseTimings` (actor) is the run's stopwatch, carried in `ExecutionDeps` and in `MutantExecutor.Environment`. Each phase records an entry — `PhaseTiming`: the `RunPhase`, its start and its duration — where it happens, so a phase that runs more than once has one entry per run:

| Phase | Recorded by |
|---|---|
| `discovery` | `RunCommand`, from the discovery's duration |
| `sandbox`, `teardown` | `MutantExecutor` — the schematized sandbox; the pool's `tearDown` and the sandbox's release |
| `schemaBuild` | `MutantExecutor.buildArtifact` — the first build of a schema, whether it compiles or not; once per batch |
| `schemaNarrowing` | `SchemaNarrower` — one entry per round, from the blame to the end of that round's rebuild |
| `unmutatedBuildCheck`, `unmutatedSuiteCheck` | `MutantExecutor`, around each check |
| `workers` | `MutantExecutor.awaitPool` — the time the run waited for the pool, whose `make` and `setUp` run in a task started before the schema build; near zero when the clones booted while the build ran |
| `baseline` | `MutantExecutor.baselineContext` — the probe, or the Xcode baseline |
| `mutants`, `stragglers`, `unactivatedKills` | `TestExecutionStage.execute` — its three passes, wherever it is called from |
| `fallbackBuilds` | `FallbackExecutor` — each file's install, check and build; its tests are the three passes above |
| `warmSandboxes`, `incompatible` | `IncompatibleMutantExecutor` — the warm builds until the first sandbox is ready, the restored schema sandbox's incremental one included, then the mutants, the other warm builds overlapping them; when no sandbox builds the whole wait is `warmSandboxes`; a reproduction's cold Xcode builds count as `incompatible` |

The phases are disjoint, so they add up — the warm builds that outlast the first ready sandbox are counted under `incompatible`, not twice: `TimingReporter` sums each phase's entries, lists them in `RunPhase` order with the count of entries when there is more than one, and closes with `Other`, the part of `RunnerSummary.totalDuration` no phase accounts for. Discovery is listed first but left out of `Other`, since `totalDuration` starts after it. `timing.json` holds the total and every entry.

**Score formula:**

```
detected   = killed + killedByCrash + timedOut
undetected = survived + noCoverage
score      = detected / (detected + undetected) × 100   (none, printed n/a, when nothing is testable)
```

When the results span more than one operator tier, every report also shows the cumulative score of each tier (`RunnerSummary.score(upTo:)`), the last being the overall score; the gate compares the overall score alone.

| Reporter | Format | Activated by |
|---|---|---|
| `TextReporter` | Human-readable console summary | Always |
| `JsonReporter` | Stryker mutation-testing-report schema, plus the run's identity and, for several tiers, `scoreByTier` in `config`, and each mutant's `fingerprint` and `activated` | `--output <path>` |
| `HtmlReporter` | HTML dashboard: score, the score by tier for several tiers, totals, a row per file | `--html-output <path>` |
| `SonarReporter` | SonarQube generic issue import format: survivors `MAJOR`, no-coverage `MINOR` | `--sonar-output <path>` |
| `SarifReporter` | SARIF 2.1.0 of the undetected mutants, one rule per operator, for GitHub code scanning (at most 25,000 results) | `--sarif-output <path>` |
| `MarkdownReporter` | Markdown summary, with the quality gate, for CI job summaries | `--markdown-output <path>` |

`ReportWriter` writes every requested report file from one table (`ReportFormat`: label, flag, file key) and warns through `StandardError` when one cannot be written. Every reporter is given the project root, and the JSON, HTML, Sonar and SARIF reporters resolve it once per report (`ProjectRelativePath.Resolver`) rather than once per mutant; the paths in every file are project-relative, with no leading slash. The HTML report escapes every value it embeds. Columns are 1-based UTF-8 columns: the JSON and Sonar end column adds the UTF-8 byte length of the original text, and SARIF converts both to the UTF-16 columns its consumers expect.

## Concurrency Model

| Component | Model |
|---|---|
| `SimulatorPool` | `actor` — manages slot availability and pending acquire requests |
| `CacheStore` | `actor` — serialises reads and writes to the result cache |
| `MutationCounter` | `actor` — tracks the current progress index |
| `ConsoleProgressReporter` | `actor` — serialises output to stdout |
| `TestExecutionStage` | `withThrowingTaskGroup` — N tasks, dynamically refilled |
| `IncompatibleMutantExecutor` | `withThrowingTaskGroup` — one task per warm sandbox, each taking the next mutant from the shared queue until it is empty |
| `MutantQueue` | `actor` — hands each incompatible mutant to exactly one warm sandbox |
| `SchemaSandbox` | `actor` — what the schema sandbox holds, changed in turn by the batches, the checks, the fallback and the incompatible path |
| `PhaseTimings` | `actor` — collects the phase entries from every task |
| `WarmSandboxes` | an exclusive `flock` per kept slot, held for the run, so two runs of a project never share one |
| `ProcessRunner` | `withTaskCancellationHandler` + `withCheckedThrowingContinuation` — kills process on cancel |
| `SPMProcessLauncher` | `RunnerLaunching` (`ProcessLaunching`) conformance backed by `ProcessRunner`; on timeout it kills the process group and the descendants `ProcessTree` snapshotted before the first signal |
| `XcodeProcessLauncher` | `RunnerLaunching` conformance backed by `ProcessRunner`; on timeout it stops and kills the descendants outside the process group (`SWBBuildService` and its compilers), then `SIGTERM` to the group, escalated to `SIGKILL` (`TimeoutEscalation`) |
| `SandboxFactory` | copies the project on a global dispatch queue, off the cooperative pool |
| `SandboxCleaner` | one `DispatchSource` signal source per handled signal, on a global queue |
| `SandboxRegistry` | `Atomic` holding a C string for the signal path; each operation takes the pointer out with one `exchange` |
| `ProcessGroupRegistry` | Fixed array of `Atomic<pid_t>` slots holding the test process groups in flight; the signal path kills them with no lock taken |
| All data types | `Sendable` value types — safe to cross actor boundaries |

---

← [Discovery Pipeline](02-discovery.md) | Next: [Configuration →](04-configuration.md)
