# Result Parsing & Cache

← [Execution](07-execution.md) | Next: [Reporting & Infrastructure →](09-reporting-infrastructure.md)

---

## Execution/TestResultResolver.swift

```swift
struct TestResultResolver: Sendable {
    let launcher: any ProcessLaunching

    func resolve(
        launch: TestLaunchResult,
        projectType: ProjectType,
        timeout: TimeInterval
    ) async throws -> TestRunOutcome
}
```

Delegates to the appropriate parser based on project type:
- `.xcode` → `ResultParser` (xcresulttool + output parsing)
- `.spm` → `SPMResultParser` (output-only parsing)

---

## Execution/Parsing/ResultParser.swift

```swift
struct ResultParser: Sendable {
    let launcher: any ProcessLaunching

    func parse(
        exitCode: Int32,
        output: String,
        xcresultPath: String,
        timeout: Double
    ) async throws -> TestRunOutcome
    func testIdentifiers(xcresultPath: String, timeout: Double) async -> [String]
}
```

Determines the `TestRunOutcome` of a completed `xcodebuild` test invocation.

```mermaid
flowchart TD
    EC{"exit code?"} -->|"-1"| TO[".timedOut"]
    EC -->|"0"| SUCCESS[".testsSucceeded"]
    EC -->|"other"| TOOL["xcrun xcresulttool get test-results tests --path xcresultPath"]
    TOOL -->|"exit 0"| XCR["XCResultParser.parse(json)"]
    XCR -->|".killed(by:)"| KILLED[".testsFailed(failingTest:)"]
    XCR -->|".crashed"| CRASH[".crashed"]
    TOOL -->|"non-zero exit"| STDOUT["TestOutputParser.parse(output)"]
    STDOUT -->|".killed(by:)"| KILLED2[".testsFailed(failingTest:)"]
    STDOUT -->|".crashed"| CRASH2[".crashed"]
    STDOUT -->|".unviable"| UNVIABLE[".unviable"]
```

Exit code `-1` is the sentinel `ProcessRunner` returns when it ended the process itself, at the timeout or on cancellation. Exit code `0` is `.testsSucceeded` (survived). For any other exit code, `xcresulttool` is run through the launcher, with the same `timeout`, against the `.xcresult` bundle; when it succeeds, its JSON alone decides the outcome, and a bundle that names no failed test case is a crash. `TestOutputParser` over stdout/stderr is the fallback only when `xcresulttool` itself fails. The `xcrun` request runs from `/tmp` with its standard error discarded (`discardingStandardError()`).

`testIdentifiers(xcresultPath:timeout:)` runs the same `xcresulttool get test-results tests` request and returns `XCResultParser.testIdentifiers(in:)` over its output — every test case of the bundle as `<target>/<rest>` — or `[]` when the tool cannot be launched or exits non-zero. `TestExecutionStage.requireXcodeBaselineToPass` calls it after the baseline that collects coverage, so `TestCoverage.resolvingTargets(identifiers:targets:)` can fill in the target of the coverage ids the console left without one (see [07 — Execution](07-execution.md)).

---

## Execution/Parsing/TestRunOutcome.swift

```swift
enum TestRunOutcome: Sendable {
    case testsFailed(failingTest: String)
    case testsSucceeded
    case crashed
    case timedOut
    case buildFailed
    case unviable

    var isDetected: Bool { get }
    var asExecutionStatus: ExecutionStatus { get }
}
```

Intermediate result from `TestResultResolver`/`ResultParser`/`SPMResultParser`, converted to `ExecutionStatus` via `asExecutionStatus`.

| Case | Maps to |
|---|---|
| `testsFailed(failingTest:)` | `.killed(by: failingTest)` |
| `testsSucceeded` | `.survived` |
| `crashed` | `.killedByCrash` |
| `timedOut` | `.timeout` |
| `buildFailed` | `.unviable` |
| `unviable` | `.unviable` |

`isDetected` answers "did the tests detect the mutant" — true for `testsFailed`, `crashed` and `timedOut`, the outcomes the score counts as detected. `TestExecutionStage` and `IncompatibleMutantExecutor` use it to decide whether the targeted run already settled the verdict or the whole suite still has to run. It replaced `isKill`, which left out `timedOut`, so a mutant that hung in its own suite used to wait out a second `--timeout` in the whole suite (#183).

---

## Execution/Parsing/TestOutputParser.swift

```swift
struct TestOutputParser: Sendable {
    enum Result: Sendable {
        case killed(by: String)
        case crashed
        case unviable
    }

    func parse(_ output: String) -> Result
    func failingTests(in output: String) -> [String]
    func failingTest(in line: String) -> String?
}
```

Scans stdout/stderr for known failure and crash patterns: the whole verdict for an SPM run, and the fallback for an Xcode run when `xcresulttool` fails. `failingTest(in:)` reads one line, `failingTests(in:)` lists every failing test of an output once, in order, and `OutputStopRule.firstTestFailure` stops a run at the first line `failingTest(in:)` names a test from.

**Failure patterns detected:**

| Framework | Pattern |
|---|---|
| XCTest | `Test Case '-[…]' failed` (macOS), or `Test Case 'Class.test' failed` as Linux prints it, without the module and the `-[…]` wrapper; the SPM path then gives that name its module back from the product's test listing (`TestExecutionContext.qualified`), so the result and the cache hold `Module.Class.test` on both platforms |
| Swift Testing | `Test <name>` at the start of the line — after indentation and at most one status symbol (`✘`, `✗`, or the one it prints to a terminal) — followed by `recorded an issue` or `failed`; a line a test printed that mentions a failed test further in (`INFO: Test connect() failed, retrying`) names nothing, since it would otherwise stop a passing run and report its mutant killed |

Swift Testing names an individual test either by its display name in quotes — `Test "a check"` — or,
when it has none, by its function signature — `Test aCheck()`, `Test aCheck(value:)`. Both forms are
read, and both of the lines a failing test prints: one per issue as it records it, and the test's own
closing summary. Matching only `Test "…" failed`, as this used to, missed every parameterized test
(`Test "a check" with 2 test cases failed`) and every test without a display name, so the mutants
they caught were reported as `Crash` and left `killerTestFile` unresolved (issue #83).

The run's aggregate lines — `Suite "…" failed`, `Test run with 3 tests in 1 suite failed` — are
deliberately not matched: naming a suite or the whole run as the killing test would be worse than
naming nothing. A *known* issue is an expected failure and the test still passes, so `recorded a
known issue` is excluded too.

**Crash patterns detected:**

`Fatal error`, `EXC_BAD_INSTRUCTION`, `Precondition failed`, `*** Program crashed` (`crashMarkers`; the last two are what a Linux process prints for a failed `precondition` and for the Swift backtracer's report of a signal)

`parse(_:)` returns `.killed(by:)` with the name of the first failing test, read line by line. Without one it returns `.crashed` when a crash pattern appears or when the output shows that tests ran — `Test Suite`, `Test run started`, `Testing started`, `** TEST FAILED **`, `Executed`, `◇ Suite`, `Test run with` — and `.unviable` when it shows neither.

---

## Execution/Parsing/SPMResultParser.swift

```swift
struct SPMResultParser: Sendable {
    static let timedOutExitCode: Int32

    func parse(exitCode: Int32, output: String) -> TestRunOutcome
}
```

Parses SPM test results from exit code and stdout/stderr output only (no `.xcresult` bundles). Uses `TestOutputParser` to detect failure patterns.

| Condition | Outcome |
|---|---|
| Exit code `-1` (`timedOutExitCode`) | `.timedOut` |
| Exit code `0` | `.testsSucceeded` |
| Other + a failing test named | `.testsFailed(failingTest:)` |
| Other + a crash pattern or test output | `.crashed` |
| Other + empty output | `.crashed` |
| Other + non-empty output with neither | `.unviable` |

---

## Execution/Parsing/XCResultParser.swift

```swift
struct XCResultParser: Sendable {
    enum Result: Sendable {
        case killed(by: String)
        case crashed
    }

    func parse(_ json: String) -> Result
    static let identifierScheme: String
    func testIdentifiers(in json: String) -> [String]
}
```

Parses the JSON `xcresulttool get test-results tests` prints; `ResultParser` runs the tool and hands the output over. Walks the `testNodes` tree depth-first for the first node with `nodeType == "Test Case"` and `result == "Failed"`, and returns its `nodeIdentifier` as `.killed(by:)`. JSON that does not parse, has no `testNodes`, or names no failed test case is `.crashed`: the tests exited non-zero without a test failing.

`testIdentifiers(in:)` walks the same tree and collects the `nodeIdentifierURL` of every `Test Case` node, in order (a test case's children are not searched). A URL is kept only when it starts with `identifierScheme` (`"test://com.apple.xcode/"`); the scheme and the first path component after it are dropped, leaving `<target>/<class or suite>/<test>` — the form `-only-testing` takes. JSON that does not parse or has no `testNodes` gives `[]`.

---

## Cache/CacheTestSelection.swift

```swift
struct CacheTestSelection: Codable, Sendable, Equatable {
    let scheme: String?
    let destination: String?
    let container: String?
    let testTarget: String?
    let testingFramework: String
    let xcodebuildArguments: [String]?
    let testLauncher: String?
    init(_ build: RunnerConfiguration.BuildOptions)
}
```

What a cached verdict was tested against; `scheme` and `destination` are `nil` for a package. `xcodebuildArguments` is `nil` when there are none, so it is left out of the file and a cache written before the field existed still matches a run without arguments. `testLauncher` is the resolved `--test-launcher` path, `nil` without one, and works the same way. Stored in `CacheMetadata.testSelection`. See `discard(unlessMadeWith:)` below.

## Cache/CacheStore.swift

```swift
actor CacheStore {
    static let directoryName: String
    static let formatVersion: Int
    static let journalName: String

    struct CacheMetadata: Codable, Sendable {
        let formatVersion: Int
        let testFileHashes: [String: String]
        let testSelection: CacheTestSelection?
        let sourceHashes: [String: String]?
        var coverage: TestCoverage?
        init(testFileHashes: [String: String], testSelection: CacheTestSelection? = nil,
             sourceHashes: [String: String]? = nil, coverage: TestCoverage? = nil,
             formatVersion: Int = CacheStore.formatVersion)
    }
    private(set) var coverage: TestCoverage?
    func adoptCoverage(unless diff: TestFileDiff, sourceHashes: [String: String], selection: CacheTestSelection?) throws
    func storeCoverage(_ coverage: TestCoverage)

    init(
        storePath: String,
        noCache: Bool = false,
        planJournal: PlanJournal? = nil,
        fileSystem: FileSystem = FileSystem(),
        journalWarning: OnceWarning = OnceWarning()
    )
    func result(for key: MutantCacheKey) -> ExecutionStatus?
    func killerTestFile(for key: MutantCacheKey) -> String?
    func activated(for key: MutantCacheKey) -> Bool?
    func cachedResult(for mutant: MutantDescriptor) -> ExecutionResult?
    func durations(for mutants: [MutantDescriptor]) -> [Double?]
    func store(
        status: ExecutionStatus, for key: MutantCacheKey, killerTestFile: String? = nil, activated: Bool? = nil,
        duration: Double = 0
    )
    func load() throws
    func persist() throws
    func loadMetadata() throws -> CacheMetadata?
    func persistMetadata(_ metadata: CacheMetadata) throws
    func invalidate(diff: TestFileDiff)
    func discard(unlessMadeWith selection: CacheTestSelection) throws -> Bool
    func changedTestFiles(current: [String: String]) throws -> TestFileDiff
}
```

Persists execution results across runs with granular per-file invalidation. All reads and writes are serialised by the actor. Its existence checks, directory creation and removals go through the injected `FileSystem` (see [09 — Reporting & Infrastructure](09-reporting-infrastructure.md)).

| Constant | Value |
|---|---|
| `directoryName` | `".swift-mutation-testing-cache"` |
| `journalName` | `"journal.jsonl"` |
| `formatVersion` | `6` — bump whenever the shape of `results.json` or `metadata.json` changes, or the meaning of what it holds. `2` added `activated`, so caches written before the activation marker existed are discarded once; `3` discards caches whose incompatible mutants were stored before their activation was measured, which would otherwise keep reporting them as not measured; `4` discards caches holding `unviable` verdicts recorded while a SwiftLint build tool plugin failed the build on generated code — an `unviable` verdict is only retested when its file changes, so it would never have been corrected; `5` lets an entry carry a `duration` and no `status` at all, and lets a `timeout` entry stand in the file for its duration alone — a version that did not know that would replay the timeout as a verdict; `6` discards coverage maps that kept a top-level Swift Testing test's source location in its id, and those written without the set of functions they measured, together with the NoCoverage verdicts both produced, which would otherwise never run again while the tests are unchanged, or judged mutants of functions the map never measured unreached |

Cache is stored at `<project>/.swift-mutation-testing-cache/results.json` as a JSON array of the private `CacheEntry` values (key + status + killerTestFile + activated + duration), with `metadata.json` and the journal in the same directory. `metadata.json` also carries the run's coverage map (`coverage`, a `TestCoverage`) and the project-relative path → SHA-256 of every source file of the plan it was made against (`sourceHashes`, from `RunnerInput.sourceHashes`): `persistMetadata` writes the store's `coverage` into whatever metadata it is given, `storeCoverage` merges the map the baseline collected into the one the store holds (`TestCoverage.updated(with:)`: the newer map replaces the sites it measured and keeps the rest) unless `noCache`, and `adoptCoverage(unless:sourceHashes:selection:)` takes the stored map only when the test file diff is empty, the stored source hashes equal the current ones and the stored test selection equals the current one — any other change means a test may reach code it did not, so the map is made again by the next baseline. Both fields are optional, so a metadata file from before them still decodes and simply has no map. A `.timeout` is never cached as a verdict: `store` records it in the `PlanJournal`, if any, keeps only its duration, and the mutant is tested again on the next run.

**Baseline test times.** Only the current SwiftPM coverage probe supplies times for first-attempt limits. They stay in memory and expire with the execution context. Reusing a map keeps the usual first-pass limit of twice `--timeout`. A first expiry writes nothing. The full-limit confirmation supplies the final duration and journal entry, including for a confirmed timeout.

**Durations.** Every verdict's test duration is kept beside it, keyed like the verdict, and `durations(for:)` answers the last known one per mutant — `nil` for a mutant never tested, and for everything under `noCache`. `TestExecutionStage` orders its first pass by them, longest first (`SlowestFirst`), which is why a timeout's duration is worth keeping when its verdict is not: the mutants that loop are exactly the ones to start early. `apply` takes the duration of every entry and the verdict only of those with a status other than `.timeout`; `invalidate(diff:)` forgets verdicts and keeps durations, since a changed test does not make the last duration a worse guess than none; `discard(unlessMadeWith:)` and an unreadable cache drop both. `persist()` writes a verdict's entry with its duration and, for a key that has a duration and no verdict — a timeout, or a kill forgotten for its test — an entry with the duration and no status.

**The journal.** `store(…)` also appends the entry as one JSON line to `journal.jsonl` (`JSONLines.append`, the helper `PlanJournal` shares), next to `results.json`, the moment it is called — before any report, before `persist()`; a line that cannot be written is reported once through `journalWarning`. `load()` reads `results.json` and then replays the journal over it, the journal's verdicts winning, and does the replay even when `results.json` does not exist yet; a line cut short by a crash is skipped (`JSONLines.read`). `persist()` writes `results.json` and removes the journal. So a run that ends before `persist()` — `Ctrl+C`, a crash, a lost machine — leaves every verdict it reached, and the next `load()` starts from them. `MutantExecutor` writes the cache's metadata at the start of the run for the same reason: the journal must be read back against the test files it ran with. Under `noCache` nothing is journaled here; a `PlanJournal` given at init still records every verdict, timeouts included, since it is the progress of a planned run rather than a cache (see [11 — Plans](11-plans.md)). `store` takes the mutant's test `duration` for it.

`load()` on a missing cache file replays only the journal. `persist()` creates the directory if needed and writes atomically.

**A cache this version cannot read is discarded, not fatal.** `metadata.json` carries `formatVersion`. `load()` starts empty — verdicts, killer test files and activations alike, printing a warning through `StandardError` — when the metadata is there but undecodable or from another version (a metadata file with no version at all, as 1.4 and 1.5 wrote, counts as another version), or when `results.json` itself does not decode. `loadMetadata()` answers `nil` in the same cases, so `changedTestFiles` treats every test file as new. The next `persist()`/`persistMetadata(_:)` overwrites both files in the current format. `MutantExecutor.execute` writes them in that order as soon as the cache is prepared — the verdicts it kept after discarding, invalidating or reading an unreadable cache first, then the metadata describing them — so a run stopped before its end (a build failure, Ctrl-C) never leaves new metadata beside old verdicts, which the next run would otherwise read as current: a test-file change, another test selection or a format bump would be forgotten, and the verdicts it should have dropped reused. Errors reading the files from disk still propagate: those are not a stale cache, and hiding them would hide a broken project directory.

Up to 1.5.0 any decode failure ended the run. 1.4.0 added `filePath` to `MutantCacheKey`, so a cache written by 1.3 or earlier made every later run stop right after discovery with *"The data couldn't be read because it is missing"* — `DecodingError.keyNotFound` — until the user deleted the directory by hand. The cache only ever saves time: discarding it costs one full run, while refusing to run over it costs the user the tool.

**`noCache`:** constructed with `noCache: true` — from `--no-cache` or `no-cache: true` in the YAML — the store is inert. It reads nothing from disk, holds no verdict, and writes nothing back. The flag is honoured here rather than at each call site, so a run can neither replay a verdict nor leave one behind for the next run to replay.

**Granular invalidation methods:**

| Method | Description |
|---|---|
| `killerTestFile(for:)` | Returns the stored killer test file path for a cached entry |
| `activated(for:)` | Returns whether the mutated code ran when the cached verdict was recorded, `nil` when that was not measured |
| `cachedResult(for:)` | The whole cached verdict of a mutant — status, killer test file, activation — as an `ExecutionResult` with `fromCache: true` and `testDuration: 0`; `nil` on a miss. Every executor reads the cache through it (via `ResultRecorder.cached(_:)`) instead of assembling the result from the three lookups |
| `durations(for:)` | The last known test duration of each mutant, in the mutants' order; `nil` where none is known, and everywhere under `noCache` |
| `store(status:for:killerTestFile:activated:duration:)` | Stores an execution result with optional killer test file and activation metadata |
| `changedTestFiles(current:)` | Compares current per-file test hashes against stored metadata to produce a `TestFileDiff` |
| `invalidate(diff:)` | When the diff has changes: keeps `unviable` verdicts, keeps a kill unless its killer test file was modified or removed — or is unknown — and forgets every other verdict, since a new or changed test may now detect it |
| `persistMetadata(_:)` | Writes `CacheMetadata` (format version, test file hashes, test selection, source hashes, and the store's `coverage` in place of the one given) to disk alongside the results cache |
| `adoptCoverage(unless:sourceHashes:selection:)` | Takes the stored coverage map as `coverage` when the test file diff has no changes, the stored `sourceHashes` equal the given ones and the stored `testSelection` equals `selection` — a map measured against another target, scheme, destination, launcher or set of xcodebuild arguments names other tests; otherwise leaves `coverage` as it is |
| `storeCoverage(_:)` | Merges a map the baseline just collected into `coverage` (the newer map wins for the function bodies it measured); does nothing under `noCache` |
| `discard(unlessMadeWith:)` | Forgets every verdict, and the journal, when the stored metadata names another `CacheTestSelection`, or none; returns whether it did (`@discardableResult`). Without metadata, or with no verdict loaded, it keeps everything |

**The test selection.** A verdict says what one set of tests did to a mutant, and nothing about another set. `CacheTestSelection`, built from `RunnerConfiguration.BuildOptions`, records what the tests ran against: the Xcode scheme, destination, container and `--xcodebuild-arg` arguments, `--test-launcher`, `--target`, and the testing library. `MutantExecutor.prepareCacheStore` calls `discard(unlessMadeWith:)` right after `load()`, printing a note through `StandardError` when it discards, and the metadata written at the start of the run carries the selection, so an interrupted run's journal is tied to it too. Before this, a run with another `--target` replayed nearly every verdict of the previous one (#135). The selection stays out of `MutantCacheKey`: two targets cannot share one cache, but keying verdicts per target would make every lookup depend on the configuration, for a case — alternating targets over one cache — that a CI job avoids by caching per job.

---

## Cache/MutantCacheKey.swift

```swift
struct MutantCacheKey: Hashable, Sendable, Codable {
    let filePath: String
    let fileContentHash: String
    let operatorIdentifier: String
    let utf8Offset: Int
    let originalText: String
    let mutatedText: String

    static func hash(of content: String) -> String
    static func make(for mutant: MutantDescriptor) -> MutantCacheKey
}
```

SHA256-derived cache key; `hash(of:)` is `VersionedJSON.sha256(of:)` over the content's UTF-8. `fileContentHash` is the hash of the **unmutated file** the mutant was found in, carried on `MutantDescriptor.sourceContentHash` from discovery — so editing the code under test changes the key and the stale verdict is not replayed. It used to fall back to the file *path* for any mutant with no mutated source, which is every schematizable one.

`filePath` sits beside it because content alone would collide for two byte-identical files, whose mutants are not interchangeable — they compile into different places. Renaming a file therefore re-measures its mutants, which is the conservative direction to be wrong in.

Stable across test-only changes; those are handled granularly by `CacheStore.invalidate(diff:)`.

| Field | Source |
|---|---|
| `filePath` | `MutantDescriptor.filePath` |
| `fileContentHash` | `MutantDescriptor.sourceContentHash`: `hash(of:)` over the unmutated source file, for schematizable and incompatible mutants alike |
| `operatorIdentifier` | Operator name |
| `utf8Offset` | Mutation position |
| `originalText` | Token before mutation |
| `mutatedText` | Token after mutation |

`make(for:)` copies the six fields from the descriptor; it reads nothing from disk.

---

## Cache/TestFileDiff.swift

```swift
struct TestFileDiff: Sendable {
    let added: Set<String>
    let modified: Set<String>
    let removed: Set<String>
    var hasChanges: Bool
}
```

Represents changes to test files between cache runs. Produced by `CacheStore.changedTestFiles(current:)` and consumed by `CacheStore.invalidate(diff:)`.

| Field | Description |
|---|---|
| `added` | Test file paths present in current hashes but absent from stored metadata |
| `modified` | Test file paths present in both but with different content hashes |
| `removed` | Test file paths present in stored metadata but absent from current hashes |
| `hasChanges` | `true` when any of the three sets is non-empty |

---

## Cache/KillerTestFileResolver.swift

```swift
struct KillerTestFileResolver: Sendable {
    let testFilePaths: [String]

    init(testFilePaths: [String], projectPath: String, read: (String) -> String? = …)
    func resolve(testName: String) -> String?
    static func declaredFunctions(in content: String) -> [String]
    static func testTitles(in content: String) -> [String]
}
```

Maps killer test names back to their source file paths. Supports XCTest class names (e.g. `CalculatorTests`), Swift Testing function names (e.g. `addReturnsSum()`) and Swift Testing titles (`@Test("adds two numbers")`).

Resolution strategy: an XCTest name (`Class.method` or `Module.Class.method`) names the file called after its class, when exactly one test file has that name. Anything else, or an XCTest-shaped name with no such file, is looked up in two tables built once in `init`, each test file read a single time through `read` (by default as UTF-8, a file that cannot be read contributing nothing): `func <name>` declarations by name (`declaredFunctions(in:)`), and `@Test("…")` titles by their exact text (`testTitles(in:)`). A Swift Testing name is taken after its last `/` and matched by its base name — `aCheck(value:)` by `aCheck` — and failing that as a title. A name two files declare — a function name such as `emptyInput()` that two suites both use, or the same title — names no file, and so does a class file name found in two folders: the verdict is then stored without a killer test file and is retested when any test file changes, where naming one of the files would leave it standing when the other one, the real killer, changed. It used to read every test file for each killed mutant and take the first one that had any `@Test` and mentioned the name anywhere — in a call, a comment, another test's title — and a wrong file is a killed verdict that is not invalidated when its real test changes.

Candidates are absolute, since matching a suffix and reading a file both need a real path, but the result is returned **project-relative** via `ProjectRelativePath`. That is the form `TestFilesHasher.snapshot`'s `hashes` keys its hashes by, and `CacheStore.invalidate` compares the two directly — when they disagreed, no killed verdict was ever invalidated by an edit to the test that killed it.

---

← [Execution](07-execution.md) | Next: [Reporting & Infrastructure →](09-reporting-infrastructure.md)
