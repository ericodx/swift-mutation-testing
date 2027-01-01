# Quality Gate

← [Reporting & Infrastructure](09-reporting-infrastructure.md) | Next: [Plans →](11-plans.md)

---

The gate turns a run's result into a pass or fail. It is evaluated after the text summary (and the `--timing` phase table) and before the report files, so the Markdown summary and the JSON report can include it, and printed after them; a failed gate ends the run with `ExitCode.gateFailed` (`2`). It is inactive — and the run behaves as it did before the gate existed — unless a policy or a baseline is configured. The user-facing flow is in [Usage — Quality Gate](../USAGE.MD#quality-gate).

```mermaid
flowchart TD
    CFG["RunnerConfiguration.gate"] --> LOAD{"baselinePath?"}
    LOAD -- yes --> READ["BaselineStore.read"]
    READ --> SCOPE{"BaselineScope differences?"}
    SCOPE -- yes --> ERR["GateError.scopeMismatch, exit 1"]
    SCOPE -- no --> RUN["run mutants, TextReporter"]
    LOAD -- no --> RUN
    RUN --> TIMING["reportTiming: --timing table, timing.json under --keep-logs"]
    TIMING --> ACTIVE{"gate.isActive?"}
    ACTIVE -- yes --> EVAL["QualityGate.evaluate"]
    ACTIVE -- no --> REPORTS
    EVAL --> REPORTS["ReportWriter.write, Markdown and JSON include checks"]
    REPORTS --> HASGATE{"gate result?"}
    HASGATE -- yes --> REP["GateReporter.report"]
    HASGATE -- no --> WRITE
    REP --> WRITE{"writeBaselinePath?"}
    WRITE -- yes --> STORE["BaselineStore.write"]
    WRITE -- no --> CODE
    STORE --> CODE[".success, or .gateFailed when a check failed"]
```

The baseline is read and its scope checked before discovery, so a run that could never be compared stops before it spends any time. The steps live in `RunConclusion` (`CLI/RunConclusion.swift`): `loadBaseline` before the run, then `conclude` — text report, `reportTiming`, `evaluateGate`, `ReportWriter`, `applyGate` — after it, for `run` and `merge` alike (a merge has no phase timings, so `reportTiming` prints nothing for it). `gate.isActive` is `!policy.isEmpty || baselinePath != nil`. `applyGate` prints the gate, then writes the baseline when `--write-baseline` is given — whether the gate passed or not, and with no gate at all — and prints `  ✓ Baseline: <path>`. See [01 — Entry Point](01-entry-point.md#clirunconclusionswift).

---

## Gate/GatePolicy.swift

```swift
struct GatePolicy: Sendable, Equatable {
    var minScore: Double?
    var maxScoreDrop: Double?
    var maxNewSurvivors: Int?
    var maxIntegrityWarnings: Int?
    var maxInconclusive: Int?
    var isEmpty: Bool { get }
}
```

The five policies, each optional; `isEmpty` is true when none is set. `maxScoreDrop` and `maxNewSurvivors` need a baseline; `ConfigurationResolver` rejects them without one, and rejects a `minScore` outside 0…100 or a negative maximum, each with a `UsageError`. `maxIntegrityWarnings` and `maxInconclusive` do not; an empty `max-inconclusive` in the file is ignored like the other gate keys.

---

## Gate/QualityGate.swift

```swift
struct QualityGate: Sendable {
    func evaluate(_ summary: RunnerSummary, policy: GatePolicy, baseline: Baseline?, projectPath: String) -> GateResult
}
```

| Policy | Check | Fails when |
|---|---|---|
| `minScore` | `.minScore(score:minimum:)` | `summary.score < minScore`, or the run has no score |
| `maxScoreDrop` | `.scoreDrop(drop:maximum:)` | `baseline.score − summary.score > maxScoreDrop`, or the run has no score; a baseline without a score counts as no drop |
| `maxNewSurvivors` | `.newUndetected(count:maximum:)` | undetected mutants whose key is not in the baseline number more than `maxNewSurvivors` — the fingerprint, or for a baseline of format 1 the position (`Baseline.key(of:paths:)`, with `projectPath` resolving each mutant's file) |
| `maxIntegrityWarnings` | `.integrityWarnings(count:maximum:)` | `summary.integrityWarnings` — kills and timeouts whose mutated code never ran — number more than `maxIntegrityWarnings` |
| `maxInconclusive` | `.inconclusive(count:maximum:)` | `summary.inconclusiveCount` exceeds the maximum |

`ExecutionResult.inconclusiveReasons` derives [the reasons](../MUTATION-RESULTS.md#inconclusive-verdicts) from final status and activation. `RunnerSummary` counts each nonempty array once and tallies each reason separately. The `notActivated` reason also supplies the existing integrity warning list.

`ReportWriter` passes the evaluated gate to both reporters. JSON includes `config.trust.inconclusive` and `reasonCounts` when a mutant is inconclusive or a limit is set, and a per-mutant `inconclusiveReasons` only on the mutants that have one. Its optional `check` reflects the inconclusive check alone. Older shard reports can omit both `trust` and per-mutant `inconclusiveReasons`. `ResultMerger` reconstructs verdicts from status and activation, and the merged summary computes fresh counts independently of any reported reasons, totals or gate decisions.

"Undetected" is `RunnerSummary.undetected` — survived and no coverage — so a new mutant without coverage counts as a new survivor. Timeouts are detected, as in the score. A check that needs a baseline is skipped when there is none.

The score compared is `RunnerSummary.score`, over every operator that ran, whatever the tiers present; the score by tier of `RunnerSummary+Tiers.swift` is shown, not gated. `RunnerSummary.score` is `nil` when no mutant could be tested — every one unviable. The two score checks then carry `nil` (`.minScore(score: nil, …)`, `.scoreDrop(drop: nil, …)`) and fail: a run that measured nothing must not pass a gate that asks for a score.

With a baseline, the result also lists the new undetected mutants, sorted by file and line, and counts the baseline's mutants that are no longer undetected (`fixedCount`). Both are informational. The keys come from the baseline (`Baseline.keys()` for its side, `Baseline.key(of:paths:)` for each current mutant), so the gate itself does not know which identity a baseline uses.

---

## Gate/GateResult.swift

```swift
struct GateResult: Sendable {
    let checks: [Check]
    let newUndetected: [ExecutionResult]
    let fixedCount: Int?
    var passed: Bool { get }

    enum Check: Sendable, Equatable {
        case minScore(score: Double?, minimum: Double)
        case scoreDrop(drop: Double?, maximum: Double)
        case newUndetected(count: Int, maximum: Int)
        case integrityWarnings(count: Int, maximum: Int)
        case inconclusive(count: Int, maximum: Int)
        var passed: Bool { get }
    }
}
```

The gate passes when every check passes; with no checks it passes. `fixedCount` is `nil` without a baseline.

---

## Gate/Baseline.swift, BaselineScope.swift, BaselineEntry.swift

```swift
struct Baseline: Sendable, Codable, Equatable {
    static let formatVersion: Int
    static let readableVersions: ClosedRange<Int>
    let formatVersion: Int
    let toolVersion: String
    let createdAt: Date
    let score: Double?
    let scope: BaselineScope
    let undetected: [BaselineEntry]

    init(formatVersion: Int = Baseline.formatVersion, toolVersion: String, createdAt: Date, score: Double?,
         scope: BaselineScope, undetected: [BaselineEntry])
    init(summary: RunnerSummary, scope: BaselineScope, projectPath: String, toolVersion: String, createdAt: Date)
    var matchesByPosition: Bool { get }
    func keys() -> Set<String>
    func key(of descriptor: MutantDescriptor, paths: ProjectRelativePath.Resolver) -> String
}

struct BaselineScope: Sendable, Codable, Equatable {
    let operators: [String]
    let sourcesPath: String
    let excludePatterns: [String]
    let excludeCalls: [String]
    let includePatterns: [String]

    init(
        operators: [String], sourcesPath: String, excludePatterns: [String], excludeCalls: [String] = [],
        includePatterns: [String] = []
    )
    init(from decoder: any Decoder) throws
    init(configuration: RunnerConfiguration)
    func differences(from other: BaselineScope) -> [String]
}

struct BaselineEntry: Sendable, Codable, Equatable {
    let fingerprint: String
    let file: String
    let line: Int
    let operatorIdentifier: String
    let original: String
    let replacement: String
    let status: String

    enum CodingKeys: String, CodingKey
    var positionKey: String { get }
    static func positionKey(file: String, line: Int, operatorIdentifier: String, original: String, replacement: String) -> String
}
```

`Baseline.formatVersion` is `2` since the fingerprint took the statement's context as a part (#337); `readableVersions` is `1...2`. A baseline of format 1 carries fingerprints of the old scheme, none of which a current run produces, so it `matchesByPosition`: `keys()` are then the entries' `positionKey` — file, line, operator, original and replacement joined with `\u{0}` — and `key(of:paths:)` builds the same from a current mutant's descriptor, its file made project-relative by the resolver; for format 2 both are the fingerprint. The gate compares those keys, so the first run against an old baseline reports no survivor as new for having a new fingerprint; `--write-baseline` writes format 2, and `RunConclusion.loadBaseline` says so when it reads a format-1 file. `score` is `nil`, and left out of the file, when the run had no score; a file written before it could be absent still reads, since its score is a number. `BaselineEntry.operatorIdentifier` is encoded under the key `operator`, and `status` is `survived` or `noCoverage`.

A baseline is the undetected mutants of one run, meant to be committed. `init(summary:scope:projectPath:toolVersion:createdAt:)` builds one from `RunnerSummary.undetected` and its score, each entry's file relative to the project through a `ProjectRelativePath.Resolver`. Entries are sorted by file, line and fingerprint — the memberwise `init` sorts them, whatever builds it — and `BaselineStore` writes sorted keys, so its diff in a pull request is stable and readable. The gate reads `fingerprint` from a baseline of the current format; `file`, `line`, `operator`, `original` and `replacement` are there for the people reviewing the diff, and for matching a baseline of format 1.

`BaselineScope(configuration:)` records what the run covered: the operators (all of them, `OperatorRegistry.allOperatorNames`, when none is selected), the sources path relative to the project with both resolved through `CanonicalPath` (`.` for the project itself), the `exclude` patterns, the `exclude-calls` and the `include` patterns; the memberwise `init` sorts the four lists. `excludeCalls` and `includePatterns` are decoded with `decodeIfPresent`, an empty list when absent, so a baseline written before either field existed still reads and equals a run without them; the format version stays 1. A run over a subset of the files is not comparable to a baseline of the whole project — its fixed mutants and score drop would count files the run never saw — so a different `include` is refused like any other scope difference. `differences(from:)` names every field that differs as `<field>: <baseline's> → <this run's>`, and a non-empty result stops the run: a different scope turns out-of-scope mutants into "new survivors", or hides real ones.

---

## Gate/BaselineStore.swift

```swift
struct BaselineStore: Sendable {
    func read(from path: String) throws -> Baseline
    func write(_ baseline: Baseline, to path: String) throws
}
```

Both halves go through `VersionedJSON`, which `PlanStore` shares. `write` encodes with `VersionedJSON.encode(_:dates: .iso8601)` — pretty-printed JSON with sorted keys, no escaped slashes, ISO 8601 dates and a trailing newline — and writes it atomically. `read` is `VersionedJSON.read`: it decodes `formatVersion` first, and throws `GateError.unsupportedBaselineVersion` for any version outside `Baseline.readableVersions`, before trying the rest of the file; a missing file is `baselineNotFound`, an undecodable one `unreadableBaseline`. Dates are decoded as ISO 8601. `--baseline` given on the command line or in the configuration file is checked for existence earlier, by `ConfigurationResolver`, which throws a `UsageError` with the same wording; `baselineNotFound` is what a file removed between the two checks gets.

---

## Gate/GateError.swift

```swift
enum GateError: Error, Equatable, LocalizedError {
    case baselineNotFound(path: String)
    case unreadableBaseline(path: String)
    case unsupportedBaselineVersion(path: String, version: Int)
    case scopeMismatch(path: String, differences: [String])
}
```

Every case ends the run with exit code `1`, and each description says how to recover — usually by writing a new baseline with `--write-baseline`.

---

## Reporting/GateReporter.swift

```swift
struct GateReporter: Sendable {
    static let listedLimit: Int
    let projectRoot: String
    func report(_ result: GateResult)
    func format(_ result: GateResult) -> String
}
```

Prints the gate after the text summary:

```
Quality gate: FAILED
  ✓ score 90.4% ≥ 85.0%
  ✓ score drop 0.7 pts ≤ 2.0 pts
  ✗ 2 new undetected mutants (max 0)
      Sources/Cache.swift:12   RemoveSideEffects   remove store()
      Sources/Parser.swift:88   RelationalOperatorReplacement   < → <=
  ℹ 3 mutants detected now that were undetected in the baseline
```

The checks come in the order `QualityGate` adds them — minimum score, score drop, new undetected mutants, integrity warnings, inconclusive mutants — and the wording of each comes from `GateResult+Summary`, which `MarkdownReporter` shares. New undetected mutants are listed under their check, in the gate's file-and-line order, at most `listedLimit` (20) of them, followed by `and N more — see the report`; each line is the project-relative location, the operator and the mutation's description. The `ℹ` lines are `GateResult.notes`, also shared with `MarkdownReporter`: with a baseline but no `maxNewSurvivors`, the new undetected mutants as a count, and the count of baseline mutants detected now.

---

← [Reporting & Infrastructure](09-reporting-infrastructure.md) | Next: [Plans →](11-plans.md)
