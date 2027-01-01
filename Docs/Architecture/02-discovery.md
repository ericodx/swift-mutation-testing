# Discovery Pipeline

← [Overview](01-overview.md) | Next: [Execution Pipeline →](03-execution.md)

---

## Design

The discovery pipeline is a **linear chain of stages**. Each stage receives an immutable input and produces an immutable output; only the first reads the file system. A run is `Planner` followed by `PlanMaterializer`: `Planner` runs the first four stages and writes their result down as a [plan](06-plans.md), and `PlanMaterializer` runs the two schematization stages over it.

```mermaid
flowchart TD
    IN[DiscoveryInput] --> FD
    subgraph Planner
        FD[FileDiscoveryStage] --> PA[ParsingStage]
        PA --> MD[MutantDiscoveryStage]
        MD --> MI[MutantIndexingStage]
    end
    MI --> PLAN[Plan + parsed sources]
    subgraph PlanMaterializer
        IX[IndexedMutationPoint per plan mutant]
        SC[SchematizationStage]
        IR[IncompatibleRewritingStage]
        ORD[MutantID.ordered]
    end
    PLAN --> IX
    IX --> SC
    IX --> IR
    SC --> ORD
    IR --> ORD
    ORD --> OUT[RunnerInput]
```

`PlanMaterializer` does not take the indexed points from `Planner`: it rebuilds one `IndexedMutationPoint` per mutant of the plan, from the plan's fields and the parsed source of its file, so a run from a plan read from disk and a run that has just planned go through the same code. The two stages' descriptors are then put back in id order.

## Stages

### FileDiscoveryStage

Collects Swift source files under the configured sources path.

| | |
|---|---|
| Input | `DiscoveryInput` — project path, sources path, exclude and include patterns |
| Output | `[SourceFile]` — path + raw text content |

Traverses the directory tree recursively, skipping hidden files. The sources path may also be a single `.swift` file; a path that does not exist, or a file that is not Swift, is a `FileDiscoveryError`. Excludes files matching any `--exclude` pattern (`PathPattern`) — a glob against the path relative to the project root, or a fragment of the path — and a fixed list of test-only and build locations: paths containing `/Tests/`, `/Mocks/`, `/Stubs/`, `/Fakes/`, `/TestHelpers/`, `/TestSupport/`, `/Snippets/`, `/.build/`, `/.swift-mutation-testing-derived-data/`, `/DerivedData/` or the cache directory, file names ending in `Tests.swift`, `Mock.swift` or `Spec.swift`, and package manifests. When `--include` names any pattern, only the files left that match one of them are kept, and a pattern no file matched is reported as a warning. Each discovered file is read into a `SourceFile` value.

### ParsingStage

Parses each source file into a SwiftSyntax AST. Runs concurrently across files in a task group.

| | |
|---|---|
| Input | `[SourceFile]` |
| Output | `[ParsedSource]` — `SourceFile` + `SourceFileSyntax` tree + location converter + function scopes + loop conditions |

SwiftParser recovers from syntax errors, so every file yields a `ParsedSource`. Building one does the per-file work every later stage shares, once: a `SourceLocationConverter` that the operators' visitors use for line and column, the file's `FunctionBodyScopes`, collected by `TypeScopeVisitor`, that indexing and schematization use, and its `LoopConditions`, the ranges of every `while` and `repeat` condition, that indexing uses. The results come back in completion order; every later stage looks a source up by its path.

### MutantDiscoveryStage

Applies mutation operators to each parsed source and collects mutation points. Runs concurrently across files.

| | |
|---|---|
| Input | `[ParsedSource]`, resolved `[any MutationOperator]` |
| Output | `[MutationPoint]` — file path, position, original text, mutated text, operator |

Each operator walks the AST with its own visitor and emits a `MutationPoint` for every applicable node. The points of each file then pass through the stage's exclusions in turn — suppression, infinite-loop prevention and inactive `#if` branches, below — each a `MutationExclusion` that names the ranges it covers and the points it applies to. Points are collected from all operators and all files, then returned as one list in source order (file path, then UTF-8 offset).

### MutantIndexingStage

Assigns unique sequential IDs to each mutation point and classifies them as schematizable or incompatible.

| | |
|---|---|
| Input | `[MutationPoint]`, `[ParsedSource]`, project path |
| Output | `[IndexedMutationPoint]` — mutation point + index + schematizable flag + fingerprint + loop-condition flag + enclosing body start |

Each mutation point receives an index, a zero-based global counter over the points in source order, and its ID is `swift-mutation-testing_<index>`. `MutantID` is the one place that builds, reads and orders that format. A point is schematizable when it falls inside a function body: `ParsedSource.functionScopes.isSchematizable(utf8Offset:)` answers it from the scopes collected at parse time. Each point also records the `bodyStartOffset` of the innermost body that holds it (`functionBodyStart`), the site its body's `reached` call reports and the coverage map is keyed by, and whether it sits in a `while` or `repeat` condition (`isInLoopCondition`), which `SlowestFirst` uses to start a `NegateConditional` or `RelationalOperatorReplacement` mutant there, the kind most likely to loop, before the other mutants with no recorded duration. The indexed points are consumed by the plan and the next two stages.

The ID is only unique within one run: a mutant added earlier in any file renumbers every later one. Each point therefore also gets a **fingerprint** (`MutantFingerprint`) — a hash of its project-relative file, the declaration that contains it (`DeclarationPath`, e.g. `Parser.parse(_:)`), its operator, its change, the statement around it with nested blocks erased and whitespace normalised (`StatementContext`), and an ordinal that tells apart the same change in two identical statements of one declaration — which stays the same when other code moves or changes, other statements of the declaration included. The quality gate matches baselines by fingerprint, and plans, shards and merges identify mutants by it.

### SchematizationStage

Embeds all schematizable mutations into the source files via `SchemataGenerator`, producing `SchematizedFile` values and `MutantDescriptor` values for the execution pipeline.

| | |
|---|---|
| Input | `[IndexedMutationPoint]`, `[ParsedSource]` |
| Output | `[SchematizedFile]`, `[MutantDescriptor]` — schematized files and schematizable mutant descriptors |

For each file, the stage processes only the schematizable indexed points. Mutations are embedded into the source via `SchemataGenerator`, which rewrites function bodies to contain `switch __swiftMutationTestingID_<hash>` blocks, the hash naming the file, splicing them into the file's UTF-8 bytes. The import style of the support block (`ImportStyle`) is decided once over all sources. See [Schematization](05-schematization.md) for a detailed breakdown.

### IncompatibleRewritingStage

Produces full-file rewrites for mutants that cannot be schematized (mutations outside function bodies, such as stored property initializers or global-scope expressions).

| | |
|---|---|
| Input | `[IndexedMutationPoint]`, `[ParsedSource]` |
| Output | `[MutantDescriptor]` — incompatible mutant descriptors with pre-computed `mutatedSourceContent` |

Each incompatible mutation point is applied to the source via `MutationRewriter`, producing a complete replacement source file stored in `MutantDescriptor.mutatedSourceContent`. These mutants are executed later by `IncompatibleMutantExecutor`, each requiring its own rebuild + test cycle.

## Mutation Operators

All operators implement the `MutationOperator` protocol and are registered in `OperatorRegistry`, each with its tier. Each is a `VisitorOperator` over a dedicated visitor that extends `MutationSyntaxVisitor` and conforms to `OperatorVisitor`; the visitor declares the operator's name, its description and whether it is loop-risky, and the rest of the tool — configuration, tiers, SARIF rules, the infinite-loop filter — reads those from the operator rather than from lists of its own.

| Operator | Tier | What it mutates | Example |
|---|---|---|---|
| `RelationalOperatorReplacement` | experimental | Comparison operators, each to a boundary and an opposite variant; equality to its negation; not the name of an operator declaration nor the `==` of a `where` requirement | `>` → `>=` and `<`, `>=` → `>` and `<=`, `<` → `<=` and `>`, `<=` → `<` and `>=`, `==` → `!=`, `!=` → `==` |
| `BooleanLiteralReplacement` | experimental | Boolean literals, except in a `switch` case pattern no other case covers and the `true` of `while true` | `true` → `false`, `false` → `true` |
| `LogicalOperatorReplacement` | default | Logical connectives | `&&` → `\|\|`, `\|\|` → `&&` |
| `ArithmeticOperatorReplacement` | experimental | Arithmetic operators, except `+`/`-` next to a string literal and the `*` of an availability argument | `+` → `-`, `-` → `+`, `*` → `/`, `/` → `*`, `%` → `*` |
| `NegateConditional` | default | Expression conditions of `if`, `guard` and `while` (not `if let`, `case` patterns, `#available` or the `true` of `while true`) | `condition` → `!(condition)` |
| `SwapTernary` | default | Ternary branches, unless the two are identical | `a ? b : c` → `a ? c : b` |
| `RemoveSideEffects` | experimental | Standalone function call statements, except a deny-list (`print`, `assert`, `fatalError`, `super.init`, …), the sole statement of a body or of a `guard` `else`, and the sole or last statement of an `#if` clause, `if` arm or body that yields a value | `doSomething()` → *(removed)* |
| `SwapRangeOperator` | experimental | Range operators between two operands, in loops, subscripts, `case` patterns, arguments and assignments; partial ranges (`...5`, `5...`, `..<5`) and the bare `...` of `xs[...]` are left alone | `...` → `..<`, `..<` → `...` |
| `RemoveVoidFunctionBody` | experimental | The whole body of a function with no return value (or `-> Void`, `-> ()`), one statement included; not `init`, `deinit`, accessors, closures, `@discardableResult` or `rethrows` | `func save(_ x: Item) { db.persist(x) }` → `func save(_ x: Item) { }` |
| `CompoundAssignmentReplacement` | experimental | Compound assignments, except `+=`/`-=` next to a string, array or dictionary literal, `*=`/`/=` by the literal `0`, and the `*` of an availability argument | `+=` → `-=`, `-=` → `+=`, `*=` → `/=`, `/=` → `*=` |
| `SwapSwitchCaseBodies` | experimental | The bodies of two adjacent `switch` cases, each with one pattern that binds nothing, no `where`, no `fallthrough`, a non-empty body and a body different from the other's; `default` takes no part | `case .a: x()` / `case .b: y()` → `case .a: y()` / `case .b: x()` |

The tiers are ordered `default` < `experimental`, and a tier runs every operator at or below it. `--operator` names the operators to run, whatever their tier. Without it, the operators of `--operator-tier` run — `default` unless configured otherwise — minus those named by `--disable-mutator` or set `active: false` under `mutators:`. The tiers and the measurements behind them are in [`Docs/OPERATORS.md`](../OPERATORS.md).

## Suppression

Mutations are suppressed with comments, which need nothing declared in the user's project: `// swift-mutation-testing:disable` above a declaration suppresses the declaration, and `// swift-mutation-testing:disable-next-line` suppresses the line after it. Either may name the operators it applies to — `// swift-mutation-testing:disable RemoveSideEffects, SwapTernary` — and a directive with no name, or whose first word is not an operator identifier, applies to every operator. `SuppressionDirective` parses a comment into its kind and its operators; `SuppressionAnnotationExtractor` walks the file and records a `SuppressedRange` — the range and the operators, `nil` for all — for every suppressed declaration and line; and `SuppressionFilter` removes any `MutationPoint` falling inside a range whose operators include its own, before the points reach `MutantIndexingStage`. A capitalised first word within two edits of an identifier is reported once per run as a probable typo, through an `OnceWarning`. The `@SwiftMutationTestingDisabled` attribute the documentation used to recommend is still honoured, but Swift only accepts it where the project declares it, so it is no longer the documented way.

## Infinite-loop prevention

`ArithmeticOperatorReplacement`, `CompoundAssignmentReplacement` and `RemoveSideEffects` can turn a terminating loop into one that never ends — by flipping the step that moves an index towards its bound, or by deleting the statement that advances it. A mutant like that does not fail the tests, it hangs them, and the run pays the full `--timeout` for a `Timeout` verdict that says nothing about the suite.

`InfiniteLoopBodyExtractor` collects the body range of every `while` and `repeat`, and `InfiniteLoopFilter` drops the points of those three operators — the ones that declare themselves loop-risky — that fall inside one. `for` loops are left alone: they iterate a sequence, and neither operator can make that sequence infinite. The filter runs right after suppression, inside `MutantDiscoveryStage`.

## Inactive `#if` branches

A mutant in a branch the host build leaves out — `#if os(Windows)` anywhere; on a macOS host `#if canImport(Glibc)` and the `#else` of `#if canImport(Darwin)` — compiles to nothing, so no test can reach it and it can only survive. `InactiveRegionExtractor` asks SwiftIfConfig, with `HostBuildConfiguration` describing the macOS build the tool runs, which clauses of each file are not active, and `InactiveRegionFilter` drops every point inside one. An `#if` the configuration cannot decide — a `canImport` of a module outside its curated lists — keeps all of its clauses: the filter errs towards keeping a mutant, never towards dropping a real one. It runs last in `MutantDiscoveryStage`, after the infinite-loop filter.

## Data Structures

```
DiscoveryInput
├── projectPath       — project root (Xcode or SPM)
├── projectType       — ProjectType (.xcode or .spm)
├── timeout, concurrency, noCache
├── sourcesPath       — root (or single file) for Swift file discovery
├── excludePatterns   — globs or path fragments to skip
└── operators         — list of active operator identifiers

SourceFile
├── path              — absolute path to the .swift file
└── content           — raw source text

ParsedSource
├── file              — SourceFile
├── syntax            — SourceFileSyntax (SwiftSyntax AST)
├── locationConverter — SourceLocationConverter, built once per file
├── functionScopes    — FunctionBodyScopes, collected once per file by TypeScopeVisitor
└── loopConditions    — LoopConditions, the while/repeat condition ranges of the file

MutationPoint
├── operatorIdentifier
├── filePath          — absolute source file path
├── line, column      — 1-based position
├── utf8Offset        — byte offset in UTF-8 encoded content
├── originalText      — token(s) before mutation
├── mutatedText       — token(s) after mutation
├── replacement       — ReplacementKind enum
└── description       — human-readable mutation description

IndexedMutationPoint
├── index             — global position in source order; mutantID = MutantID.make(index:)
├── mutation          — MutationPoint
├── isSchematizable   — whether the mutation is inside a function body
├── fingerprint       — MutantFingerprint, stable across unrelated edits
├── isInLoopCondition — whether the mutation is in a while/repeat condition
└── functionBodyStart — bodyStartOffset of the innermost enclosing body, nil outside every body

MutantDescriptor
├── id                — unique ID (swift-mutation-testing_<index>)
├── filePath          — absolute source file path
├── line, column      — 1-based position
├── utf8Offset        — byte offset
├── originalText      — token(s) before mutation
├── mutatedText       — token(s) after mutation
├── operatorIdentifier
├── replacementKind   — ReplacementKind enum
├── description       — human-readable mutation description
├── isSchematizable   — schematizable or incompatible
├── mutatedSourceContent — pre-computed full source (incompatible only)
├── sourceContentHash — SHA-256 of the unmutated file, part of the cache key
├── fingerprint
├── isInLoopCondition — from IndexedMutationPoint, read by SlowestFirst
└── functionBodyStart — from IndexedMutationPoint, the coverage map key with the file's hash

RunnerInput
├── projectPath
├── projectType       — ProjectType (.xcode or .spm)
├── timeout, concurrency, noCache
├── schematizedFiles  — [SchematizedFile] (one per modified source file, each ending with its own support declarations)
├── mutants           — [MutantDescriptor] (all mutants, schematizable and incompatible, in id order)
├── importStyle       — ImportStyle, for a schema regenerated later (batches, narrowing) and for instrumenting incompatible mutants
└── sourceHashes      — project-relative path → SHA-256 of every planned file, which a stored coverage map must match to be reused
```

---

← [Overview](01-overview.md) | Next: [Execution Pipeline →](03-execution.md)
