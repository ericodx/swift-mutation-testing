# Discovery Pipeline

← [Configuration](02-configuration.md) | Next: [Mutation Operators →](04-mutation-operators.md)

---

## Tests/…/TestSupport/DiscoveryPipeline.swift

```swift
struct DiscoveryPipeline: Sendable {
    func run(input: DiscoveryInput) async throws -> RunnerInput
}
```

The discovery phase in one call, kept in the test target's support files rather than in `Sources`, since no command uses it. `run` is `Planner.plan` followed by `PlanMaterializer.materialize` on the sources the planner just parsed: the six stages below, with a `Plan` in the middle (see [11 — Plans](11-plans.md)). The commands call the two halves themselves — `RunCommand` through `Planner.plan(for:)`, `run --plan` from a plan read from disk — so every flow shares one materialization; `DiscoveryPipeline` is what the tests drive.

```mermaid
flowchart TD
    subgraph PLANNER["Planner.plan"]
        FD[FileDiscoveryStage] --> PA[ParsingStage]
        PA --> MD["MutantDiscoveryStage\nOperatorRegistry.operators(named:options:)"]
        MD --> MI[MutantIndexingStage]
        MI --> PL[Plan]
    end
    subgraph MATERIALIZER["PlanMaterializer.materialize"]
        PL --> IX[IndexedMutationPoint per plan mutant]
        IX --> SC[SchematizationStage]
        IX --> IR[IncompatibleRewritingStage]
        SC & IR --> ORD["MutantID.ordered"]
    end
    IN[DiscoveryInput] --> FD
    ORD --> OUT[RunnerInput]
```

---

## Discovery/OperatorRegistry.swift

```swift
enum OperatorRegistry {
    static let allOperatorNames: [String]
    static let loopRiskyNames: Set<String>
    static func operatorNames(upTo tier: OperatorTier) -> [String]
    static func operators(named identifiers: [String], options: OperatorOptions = OperatorOptions()) -> [any MutationOperator]
    static var descriptions: [OperatorDescription] { get }
    static func description(named identifier: String) -> OperatorDescription?
}

struct OperatorDescription: Sendable, Equatable {
    let identifier: String
    let tier: OperatorTier
    let summary: String
    let explanation: String
    let isLoopRisky: Bool
}
```

Every mutation operator, in the order discovery runs them, with the tier it belongs to. The names are the operators' own `identifier`s, so the registry holds no second copy of them.

`allOperatorNames` is the ordered list of all registered operator identifiers. `ConfigurationFileWriter` uses it to populate the operators section of the generated YAML, and `Planner` and `BaselineScope` record it when the operator list is empty. `operatorNames(upTo:)` is the same list cut at a tier: the identifiers whose `OperatorTier` is at most the given one, in registry order. `loopRiskyNames` is the set of operators whose `isLoopRisky` is `true`, the default `InfiniteLoopFilter` leaves out of loop bodies. `operators(named:options:)` returns the operators to run, in registry order — every one for an empty list — each passed through `configured(with:)` so the ones that take options (`RemoveSideEffects` and its excluded calls) get them. `descriptions` is one `OperatorDescription` per entry, in registry order — identifier, tier, `summary`, `explanation` and `isLoopRisky`, read off the operator itself — and `description(named:)` the one with an identifier, `nil` for a name the registry does not have — its `tier` is how a caller learns the tier of one operator: `OperatorsCommand` prints them, and `SarifRuleCatalog` reads each rule's name and description from the same values, so the command, the SARIF rules and a run can never disagree about an operator.

**Operator registry** (registration order is fixed; the tier comes from the campaign in `Docs/OPERATORS.md`):

| Index | Identifier | Tier |
|---|---|---|
| 0 | `RelationalOperatorReplacement` | `experimental` |
| 1 | `BooleanLiteralReplacement` | `experimental` |
| 2 | `LogicalOperatorReplacement` | `default` |
| 3 | `ArithmeticOperatorReplacement` | `experimental` |
| 4 | `NegateConditional` | `default` |
| 5 | `SwapTernary` | `default` |
| 6 | `RemoveSideEffects` | `experimental` |
| 7 | `SwapRangeOperator` | `experimental` |
| 8 | `RemoveVoidFunctionBody` | `experimental` |
| 9 | `CompoundAssignmentReplacement` | `experimental` |
| 10 | `SwapSwitchCaseBodies` | `experimental` |

When `input.operators` is empty, all eleven operators are active; a run resolved through `ConfigurationResolver` gets the `default` tier's three unless told otherwise. Otherwise only the listed identifiers are used. `ConfigurationResolver` never passes an empty list — it passes the `--operator` names, or the tier's operators minus the disabled ones, and refuses a selection that leaves none — so the empty case is for callers that build a `DiscoveryInput` by hand.

---

## Discovery/OperatorTier.swift

```swift
enum OperatorTier: String, Sendable, CaseIterable, Comparable {
    case standard = "default"
    case experimental

    static let usage: String
    static let mergedConservative: String
}
```

The two tiers, ordered: `standard < experimental`. The first is `default` to users (`--operator-tier default`); the case is `standard` in Swift, where `default` is a keyword. A tier selects the operators up to it, so `default` is the smaller set and `experimental` holds every operator. A third tier, `conservative`, held the same operators as `default` from the first campaign to 2027-01-01 and was merged into it; `mergedConservative` is the usage error a run that still names it gets, from `ConfigurationResolver`.

---

## Discovery/Pipeline/DiscoveryInput.swift

```swift
struct DiscoveryInput: Sendable {
    let projectPath: String
    let projectType: ProjectType
    let timeout: Double
    let concurrency: Int
    let noCache: Bool
    let sourcesPath: String
    let excludePatterns: [String]
    let operators: [String]
    var excludeCalls: [String] = []
    var includePatterns: [String] = []
}
```

| Field | Description |
|---|---|
| `projectPath` | Absolute path to the project root (Xcode or SPM) |
| `projectType` | `ProjectType` — `.xcode(scheme:destination:)` or `.spm` |
| `timeout` | Per-mutant test timeout in seconds |
| `concurrency` | Number of parallel test workers |
| `noCache` | Disable result cache |
| `sourcesPath` | Root directory for Swift source file collection |
| `excludePatterns` | Globs or path fragments of files to skip (`PathPattern`) |
| `operators` | Active operator identifiers (empty = all) |
| `excludeCalls` | Calls `RemoveSideEffects` never removes; `Planner` turns them into `OperatorOptions` and records them in the plan's scope |
| `includePatterns` | Globs or path fragments (`PathPattern`); when any, only the files matching one of them are discovered |

---

## Discovery/Pipeline/FileDiscoveryStage.swift

```swift
struct FileDiscoveryStage: Sendable {
    init(warn: @escaping @Sendable (String) -> Void = StandardError.write)
    func run(input: DiscoveryInput) throws -> [SourceFile]
}
```

Recursively enumerates the directory tree under `input.sourcesPath` using `FileManager.enumerator`, skipping hidden files. Returns one `SourceFile` per discovered `.swift` file that reads as UTF-8; one that does not is skipped. When `sourcesPath` is a `.swift` file, it is the only one discovered, under the same exclusions, with its canonical path (`CanonicalPath`, the form the enumerator yields); any other file is refused.

**Fixed exclusions** (applied regardless of `excludePatterns`; the three ending in `.swift` match the end of the path, the others anywhere in it):

`/Tests/`, `/Mocks/`, `/Stubs/`, `/Fakes/`, `/TestHelpers/`, `/TestSupport/`, `Tests.swift`, `Mock.swift`, `Spec.swift`, `/.build/`, `/.swift-mutation-testing-derived-data/`, the cache directory (`/<CacheStore.directoryName>/`, `/.swift-mutation-testing-cache/`), `/DerivedData/`, the package manifests `/Package.swift` and `/Package@swift-` — a manifest is build configuration, not product code, and a mutation in it changes the build of every mutant — and `/Snippets/`, SwiftPM's directory for documentation snippets, which no test runs

Files matching any of `excludePatterns` are also excluded, through `PathPattern.matches` (below).

**Inclusions** come after every exclusion: when `includePatterns` is not empty, only the files left that match at least one pattern (`PathPattern.matches` again) are kept, so an `include` never brings back an excluded file. A pattern no remaining file matched is reported through `warn` as `Warning: --include '<pattern>' matched no files`; with nothing left the stage returns an empty list, and the command ends as it does for a scope without mutants.

Throws `FileDiscoveryError.sourcesPathNotFound` if `sourcesPath` does not exist, and `.sourcesPathNotSwift` if it is a file that is not Swift.

---

## Discovery/Pipeline/PathPattern.swift

```swift
enum PathPattern {
    static func matches(_ pattern: String, path: String, projectPath: String) -> Bool
    static func isGlob(_ pattern: String) -> Bool
}
```

How an `--exclude`, `exclude`, `--include` or `include` pattern matches a file. `isGlob` is true for a pattern with `*`, `?` or `[`; such a pattern is matched with `fnmatch(3)` without `FNM_PATHNAME` (so `*` and `**` cross directories) against the path relative to the project root (`ProjectRelativePath.make`), that path with a leading `/`, and the absolute path — any one matching is enough. Any other pattern is a fragment the absolute path must contain. Before, every pattern was a fragment, so the documented globs (`**/Generated/**`) matched nothing.

---

## Discovery/Pipeline/FileDiscoveryError.swift

```swift
enum FileDiscoveryError: Error, Equatable, Sendable, LocalizedError {
    case sourcesPathNotFound(String)
    case sourcesPathNotSwift(String)
    case noMutants(sourcesPath: String)
}
```

| Case | Payload | Condition |
|---|---|---|
| `sourcesPathNotFound` | `String` — the missing path | `sourcesPath` does not exist |
| `sourcesPathNotSwift` | `String` — the path | `sourcesPath` is a file but not a `.swift` file |
| `noMutants` | the sources path | discovery found no mutant (built with `noMutants(for:)` from a configuration, [01 — Entry Point](01-entry-point.md#clicommandsupportswift)); thrown by the entry point for `run` (but not for a shard of a plan, which may be empty) and for `plan`, so that a run over nothing ends with exit code 1 instead of a 100% score |

---

## Discovery/Pipeline/ParsingStage.swift

```swift
struct ParsingStage: Sendable {
    func run(sourceFiles: [SourceFile]) async -> [ParsedSource]
}
```

Parses each `SourceFile` into a SwiftSyntax AST with `Parser.parse(source:)`, one child task per file in a `withTaskGroup`, and wraps it in a `ParsedSource`. The parser recovers from any input, so every file comes back — a file with syntax errors has missing or unexpected nodes rather than no tree. The results arrive in completion order, not input order; every later stage looks sources up by path.

---

## Discovery/Pipeline/MutantDiscoveryStage.swift

```swift
struct MutantDiscoveryStage: Sendable {
    static let standardExclusions: [any MutationExclusion]  // SuppressionFilter, InfiniteLoopFilter, InactiveRegionFilter

    let operators: [any MutationOperator]
    let exclusions: [any MutationExclusion]

    init(operators: [any MutationOperator], exclusions: [any MutationExclusion] = Self.standardExclusions)
    func run(sources: [ParsedSource]) async -> [MutationPoint]
}
```

Applies all active operators concurrently across sources via `withTaskGroup`, one child task per source. For each source:

1. Collects mutation points from every operator, `mutations(in:)`
2. Hands them to each exclusion in turn — through `filter(_:in:)` with the whole `ParsedSource`, so `SuppressionFilter` reuses the file's converter — which drops the points inside its ranges: by default the suppressed declarations and lines, for the operators each directive names or for all (`SuppressionFilter`), then the `while`/`repeat` bodies for loop-risky operators (`InfiniteLoopFilter`), then the `#if` clauses the host build leaves out (`InactiveRegionFilter`)

A test can give the stage exclusions of its own.

Results are sorted by `filePath` then `utf8Offset` (`MutationPoint.inSourceOrder`).

---

## Discovery/Pipeline/MutantIndexingStage.swift

```swift
struct MutantIndexingStage: Sendable {
    func run(mutationPoints: [MutationPoint], sources: [ParsedSource], projectPath: String) -> [IndexedMutationPoint]
}
```

Assigns a globally unique sequential index to each mutation point (sorted by file path, then UTF-8 offset, with `MutationPoint.inSourceOrder` — the order `MutantDiscoveryStage` already returns them in, so the stage checks the order in one pass and sorts only points that come out of it) and classifies them as schematizable or incompatible with the file's `functionScopes` (`FunctionBodyScopes.isSchematizable(utf8Offset:)`; a point of a file not among the sources is incompatible). It also marks the points that sit in a `while` or `repeat` condition (`ParsedSource.loopConditions`), which `SlowestFirst` uses to start the mutants most likely to loop before the others on a run with no history. The index becomes the mutant ID, `MutantID.make(index:)`.

It also computes each mutant's `MutantFingerprint`, from the path relative to the project — one `ProjectRelativePath.Resolver` for the whole run, so the project root's symlinks are resolved once — the `DeclarationPath` at the offset and the `StatementContext` around it. The index is renumbered by any mutant added earlier in any file, so it cannot identify a mutant across runs of different code; the fingerprint can. Among mutants that share a file, declaration, operator, change and context — the same change at the same place in two identical statements of one declaration — the ordinal is their position in offset order.

---

## Discovery/Pipeline/MutantID.swift

```swift
enum MutantID {
    static let prefix = "swift-mutation-testing_"
    static func make(index: Int) -> String
    static func index(of id: String) -> Int?
    static func ordered<Item>(_ items: [Item], by id: (Item) -> String) -> [Item]
}
```

The one owner of the mutant id format, `swift-mutation-testing_<index>`: the id a mutant carries in reports, schemata and the environment that activates it. `make(index:)` builds it (`IndexedMutationPoint`, `SchemataGenerator`, `PlanMaterializer`, `Reproducer`); `index(of:)` reads the position back, `nil` for a string that is not a mutant id (`Reproducer`, `SchemaNarrower`); `ordered(_:by:)` sorts items by their mutants' positions, reading each id once, an id that names no position sorting first (`PlanMaterializer`, `RunCommand`, `SchemaBatches`).

---

## Discovery/Pipeline/MutationExclusion.swift

```swift
protocol MutationExclusion: Sendable {
    func ranges(in syntax: SourceFileSyntax) -> [Range<AbsolutePosition>]
    func ranges(in source: ParsedSource) -> [Range<AbsolutePosition>]
    func applies(to point: MutationPoint) -> Bool  // default: true
    func filter(_ mutationPoints: [MutationPoint], in source: ParsedSource) -> [MutationPoint]
}

extension MutationExclusion {
    func filter(_ mutationPoints: [MutationPoint], excluding ranges: [Range<AbsolutePosition>]) -> [MutationPoint]
}
```

A part of the source where some mutations must not be made. `ranges(in:)` finds the ranges — from the syntax alone, or from the whole `ParsedSource` when the exclusion can use what it carries, a form that defaults to the first; both are requirements, so an exclusion that overrides the `ParsedSource` form is dispatched to it. `filter(_:in:)` is the entry point `MutantDiscoveryStage` calls; by default it reads the `ParsedSource` form of `ranges(in:)` and hands the result to the shared `filter(_:excluding:)`, where `applies(to:)` says whether a point inside them is left out — every one is, unless the exclusion narrows it. The shared `filter` keeps a point when the exclusion does not apply to it or its `utf8Offset` lies in no range, and returns the points untouched when there are no ranges. `filter(_:in:)` is a requirement so that `SuppressionFilter`, whose ranges each carry the operators they suppress, can replace it: a range-per-operator decision does not fit `applies(to:)`, which sees the point but not the range. `SuppressionFilter`, `InfiniteLoopFilter` and `InactiveRegionFilter` conform — see [04 — Mutation Operators](04-mutation-operators.md).

---

## Discovery/Pipeline/DeclarationPath.swift

```swift
enum DeclarationPath {
    static let topLevel: String  // "<top-level>"
    static func of(utf8Offset: Int, in syntax: SourceFileSyntax) -> String
}
```

Names the declarations that enclose an offset, outermost first, joined with `.`: `Parser.parse(_:strict:)`, `Foo.init(bar:)`, `S.flag.get`, `Outer.Inner.f()`, `Array.f()` for an extension. It walks up from the token at the offset through its ancestors, naming functions (with their argument labels), initializers, subscripts, `deinit`, accessors, variables, and the types and extensions around them. Closures are transparent: a mutant inside a closure belongs to the function that contains it. A mutant in no declaration is `<top-level>`.

---

## Discovery/Pipeline/StatementContext.swift

```swift
enum StatementContext {
    static func of(utf8Offset: Int, in syntax: SourceFileSyntax) -> String
}
```

The statement around an offset, as text that survives reformatting and edits elsewhere: the innermost `CodeBlockItemSyntax`, `MemberBlockItemSyntax` or `SwitchCaseSyntax` that holds the token at the offset (the whole file when none does, an empty string when no token is there), with the contents of every nested code block, member block and switch case list erased by a `SyntaxRewriter`, then its tokens joined by one space. `let x = a   +  1 // note` gives `let x = a + 1`; the `>` of `if a > 1 { … }` gives `if a > 1 { }`, whatever the body holds; the `+` inside `xs.map { $0 + 1 }` gives `$0 + 1`, its own statement inside the closure, while the `>` of `xs.map { $0 + 1 }.count > 0` gives `xs . map { } . count > 0`; a literal in a `case true:` pattern gives `case true :`; the body of a `func f() { g() }` gives `func f ( ) { }`, since a declaration is the statement of its member or code block. Trivia is dropped with the tokens' text, so comments and line breaks do not count.

---

## Discovery/Pipeline/MutantFingerprint.swift

```swift
enum MutantFingerprint {
    static func make(
        relativePath: String, declarationPath: String, mutation: MutationPoint, context: String, ordinal: Int
    ) -> String
}
```

SHA-256 of the file path relative to the project, the declaration path, the operator, the original and mutated text, the statement context and the ordinal, truncated to 16 bytes and written as 32 hexadecimal characters.

| Change | Fingerprint |
|---|---|
| Lines inserted above, another declaration edited, the project cloned elsewhere | unchanged |
| Another statement of the declaration added, removed or edited — even one with the same change, which used to move the ordinal (#337) | unchanged |
| The statement reformatted, a comment added to it, the body of its `if` or closure edited | unchanged |
| The function or file renamed, the mutated expression edited, the statement around it edited | new — the mutant is reviewed as new |

The quality gate compares baselines by fingerprint ([10 — Quality Gate](10-quality-gate.md)), and `JsonReporter` writes it to each mutant.

---

## Discovery/Pipeline/IndexedMutationPoint.swift

```swift
struct IndexedMutationPoint: Sendable {
    let index: Int
    let mutation: MutationPoint
    let isSchematizable: Bool
    let fingerprint: String
    var isInLoopCondition = false
    var functionBodyStart: Int?

    var mutantID: String { get }
    func toDescriptor(mutatedContent: String?, sourceContentHash: String) -> MutantDescriptor
}
```

| Field | Description |
|---|---|
| `index` | Position in the run's ordering, assigned by `MutantIndexingStage` |
| `mutation` | The original mutation point |
| `mutantID` | `MutantID.make(index:)`, `"swift-mutation-testing_<index>"` — unique per run, and the value `__swiftMutationTestingID_<hash>` is compared against in the schema |
| `isSchematizable` | `true` if the mutation falls inside a function body (`ParsedSource.functionScopes`, collected by `TypeScopeVisitor`) |
| `fingerprint` | The mutant's `MutantFingerprint`, stable across runs |
| `functionBodyStart` | The `bodyStartOffset` of the innermost function body holding the mutation (`ParsedSource.functionScopes.innermostScope(containing:)`), the site the schema's `reached` call records and the coverage map is keyed by; `nil` for a point outside every body or made without a source |
| `isInLoopCondition` | `true` if the mutation falls inside the condition of a `while` or `repeat` loop (`ParsedSource.loopConditions`); `false` by default, so a point made without a source is not one |

---

## Discovery/Pipeline/SchematizationStage.swift

```swift
struct SchematizationStage: Sendable {
    func run(indexed: [IndexedMutationPoint], sources: [ParsedSource]) -> ([SchematizedFile], [MutantDescriptor])
}
```

Embeds all schematizable mutations into the source files via `SchemataGenerator`. Returns a tuple of schematized files and schematizable mutant descriptors. The `ImportStyle` is decided once for all the sources, and each file's descriptors carry its `MutantCacheKey.hash`.

```mermaid
flowchart TD
    IP["IndexedMutationPoint\nisSchematizable = true"] --> GROUP[group by file]
    SRC[ParsedSource list] --> IS["ImportStyle.of"]
    GROUP --> SCHEMA["SchemataGenerator.generate per file\n→ SchematizedFile"]
    IS --> SCHEMA
    GROUP --> DESC["toDescriptor\nmutatedContent nil, file hash"]
    SCHEMA & DESC --> RESULT["([SchematizedFile], [MutantDescriptor])"]
```

Every schematized file ends with `SupportDeclarations.perFile(for:)`, its own `__swiftMutationTestingID_<hash>`, appended by `SchemataGenerator` through `SupportDeclarations.appended(to:path:syntax:style:)` — see [05 — Schematization](05-schematization.md).

---

## Discovery/Pipeline/IncompatibleRewritingStage.swift

```swift
struct IncompatibleRewritingStage: Sendable {
    func run(indexed: [IndexedMutationPoint], sources: [ParsedSource]) -> [MutantDescriptor]
}
```

Produces full-file rewrites for mutants that cannot be schematized. Each incompatible mutation point is applied to the source via `MutationRewriter`, producing a complete replacement source file stored in `MutantDescriptor.mutatedSourceContent`. A file's content hash is computed once, for its first incompatible mutant; a point whose file is not among the sources is dropped.

---

## Discovery/Pipeline/SourceFile.swift

```swift
struct SourceFile: Sendable {
    let path: String
    let content: String
}
```

| Field | Description |
|---|---|
| `path` | Absolute path to the `.swift` file |
| `content` | Raw UTF-8 source text |

---

## Discovery/Pipeline/ParsedSource.swift

```swift
struct ParsedSource: Sendable {
    let file: SourceFile
    let syntax: SourceFileSyntax
    let locationConverter: SourceLocationConverter
    let functionScopes: FunctionBodyScopes
    let loopConditions: LoopConditions
    init(file: SourceFile, syntax: SourceFileSyntax)
}
```

| Field | Description |
|---|---|
| `file` | The source file with its raw text |
| `syntax` | SwiftSyntax AST root node |
| `locationConverter` | The file's offset-to-line converter, named after its path |
| `functionScopes` | Every function, initializer, deinitializer and accessor body (`TypeScopeVisitor`), as `FunctionBodyScopes` — see [05 — Schematization](05-schematization.md#discoveryschematizationtypescopevisitorswift) |
| `loopConditions` | The ranges of every `while` and `repeat` condition in the file, as `LoopConditions` |

`init` builds the last three once per file. Each operator visitor used to build its own `SourceLocationConverter` over the whole file, and the suppression filter one more; `MutantIndexingStage` and `SchemataGenerator` each walked the file again with `TypeScopeVisitor`. They all read these now. The seven operators still walk the file once each.

---

## Discovery/Pipeline/LoopConditions.swift

```swift
struct LoopConditions: Sendable {
    let ranges: [Range<AbsolutePosition>]
    init(in syntax: SourceFileSyntax)
    func contains(utf8Offset: Int) -> Bool
}
```

The ranges of every `while` condition list and `repeat … while` condition in a file, collected by one private `SyntaxVisitor` walk, and a lookup by offset. A `for … in` and an `if` are not loop conditions: the first ends with its sequence, the second does not loop. `InfiniteLoopFilter` is the other side of the same concern — it takes out the risky mutations of loop *bodies* — while this one only labels the ones in the *condition*, where a `<` turned `<=` or a negated test is what makes a loop never end; those are kept and run, early.

---

## Discovery/Pipeline/MutationPoint.swift

```swift
struct MutationPoint: Sendable {
    let operatorIdentifier: String
    let filePath: String
    let line: Int
    let column: Int
    let utf8Offset: Int
    let originalText: String
    let mutatedText: String
    let replacement: ReplacementKind
    let description: String

    static func inSourceOrder(_ lhs: MutationPoint, _ rhs: MutationPoint) -> Bool
}
```

Represents a single applicable mutation before schematization. `inSourceOrder` orders by `filePath`, then `utf8Offset` — the one ordering `MutantDiscoveryStage` sorts by and `MutantIndexingStage` checks.

| Field | Description |
|---|---|
| `filePath` | Absolute path to the source file |
| `line` | 1-based line number |
| `column` | 1-based column number |
| `utf8Offset` | Byte offset in UTF-8 encoded content |
| `originalText` | Token(s) before mutation |
| `mutatedText` | Token(s) after mutation |
| `operatorIdentifier` | Name of the operator that produced this point |
| `replacement` | Structural kind of the replacement |
| `description` | Written by the visitor: `"<original> → <mutated>"` for most operators, `remove <callee>()` and `swap ternary branches` for the other two; a plan stores it and `PlanMaterializer` passes it back |

---

## Discovery/Pipeline/MutantDescriptor.swift

```swift
struct MutantDescriptor: Sendable, Codable {
    let id: String
    let filePath: String
    let line: Int
    let column: Int
    let utf8Offset: Int
    let originalText: String
    let mutatedText: String
    let operatorIdentifier: String
    let replacementKind: ReplacementKind
    let description: String
    let isSchematizable: Bool
    var mutatedSourceContent: String?
    let sourceContentHash: String
    let fingerprint: String
    var isInLoopCondition = false
    var functionBodyStart: Int?
}
```

The canonical representation of a mutant carried through the execution pipeline and into reports.

| Field | Description |
|---|---|
| `id` | `"swift-mutation-testing_<index>"` — unique per run |
| `isSchematizable` | `true` if the mutation falls inside a function body |
| `mutatedSourceContent` | Complete source file with the mutation applied; `nil` for schematizable mutants. A `var`, so the executor's fallback can hand a schematizable mutant its rewritten file on a copy |
| `fingerprint` | Stable identity across runs — see `MutantFingerprint` |
| `functionBodyStart` | The innermost function body's start offset, from `IndexedMutationPoint`; `TestCoverage.key(for:)` makes the map key from it and the file path, and a descriptor without one is run as if no map existed |
| `isInLoopCondition` | `true` when the mutation sits in a `while` or `repeat` condition, from `IndexedMutationPoint`; a descriptor rebuilt from a plan without its sources (`PlanMaterializer.descriptor`) leaves it `false`, and such a descriptor never runs |

All position fields (`line`, `column`, `utf8Offset`) match those in the originating `MutationPoint`.

---

← [Configuration](02-configuration.md) | Next: [Mutation Operators →](04-mutation-operators.md)
