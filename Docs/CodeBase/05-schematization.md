# Schematization

← [Mutation Operators](04-mutation-operators.md) | Next: [Sandbox & Build →](06-sandbox-build.md)

---

## Discovery/Schematization/SchemataGenerator.swift

```swift
struct SchemataGenerator: Sendable {
    func generate(
        source: ParsedSource, mutations: [(index: Int, point: MutationPoint)], importStyle: ImportStyle = .implicit
    ) -> SchemaGeneration

    private func groupByScope(_ mutations: [Entry], in scopes: FunctionBodyScopes)
        -> (groups: [ScopeGroup], discarded: [MutationPoint])
    private func apply(_ group: ScopeGroup, to bytes: inout [UInt8], edits: inout Edits, path: String)
        -> [MutationPoint]
    private func mappedRange(_ originalRange: Range<Int>, edits: Edits, in bytes: [UInt8]) -> Range<Int>?
    private func buildCases(for mutations: [Entry], in statementBytes: [UInt8], statementsStart: Int, edits: Edits)
        -> (cases: [SwitchCase], discarded: [MutationPoint])
    private func buildSwitchBody(cases: [SwitchCase], defaultStatements: String, scope: FunctionBodyScope, path: String)
        -> String
    private func branchBody(_ statements: String, shape: FunctionBodyShape, markerCall: String) -> String

    struct Edits {
        var isEmpty: Bool { get }
        func current(_ originalOffset: Int) -> Int
        mutating func record(start: Int, delta: Int)
    }
}
```

Rewrites a source file to embed all its schematizable mutations into `switch __swiftMutationTestingID_<hash>` blocks, the hash naming the file. Returns the complete rewritten source as `content`, and as `discarded` the mutations it could not place: a point inside no function body, a body whose statements could not be extracted, or a mutation whose text does not fit inside the body it belongs to, or every mutation of a body whose mapped range could not be replaced. A discarded mutation gets no `case`, so `ApplicationVerifier` finds it missing from the sandbox and stops the run rather than letting a mutant that is not in the build be judged. Every byte splice goes through `UTF8Splice`, which answers `nil` instead of trapping when a range falls outside the text or cuts through a character; a `nil` read or mutation is a discarded mutation, and a body whose replacement fails is left as it was.

`generate` is two steps: `groupByScope`, then `apply` per group. `groupByScope` takes the file's `functionScopes` from its `ParsedSource`, groups the mutations by the innermost function body holding each (`FunctionBodyScopes.innermostScope(containing:)`) — last body in the file first — and discards the ones no body holds. The whole file is one `[UInt8]` for the length of `generate`, decoded once at the end: each body's statements are read from it and each `switch` spliced into it in place, where every group used to encode the whole text to bytes and decode it back, twice. `Edits` maps an offset of the original file to the buffer: the bodies are rewritten from the last one back, so an edit only moves the offsets after its start, and since the edits are recorded with decreasing starts, `current` finds by binary search over the starts the first edit that begins before the offset, and the running totals give the sum of it and every later one, rather than filtering all of them. An edit is recorded only when its body was replaced, and its size change is measured against the body as it was in the buffer (`end - start`), not against the original body: a body that holds a nested body already rewritten has grown by that rewrite, and counting the growth again would push every offset after it — the end of a third, enclosing body and its mutations past the nested ones — too far, so that body would read past its own end or lose its cases. `apply(_:to:edits:path:)` takes one body: `mappedRange` maps its range through `Edits` and checks it with `UTF8Splice.isRange`, `buildCases` makes a case per mutation that fits — each mutation applied to a copy of the body's statement bytes through `UTF8Splice.replacing(from:to:in:with:)`, at its offset mapped by `Edits` — and, when at least one does, `buildSwitchBody` writes the `switch` (`branchBody` shapes each branch) and `apply` splices it into the buffer and records the edit. When no edit was recorded, the file's content is returned as it was, with no support block.

```mermaid
flowchart TD
    subgraph groupByScope
        A["source.functionScopes"] --> B["innermostScope(containing:) per mutation"]
        B -- no scope --> DISC["discarded"]
        B --> C["group by bodyStartOffset,<br>sort groups DESC"]
    end
    C --> BYTES["bytes = Array(content.utf8)<br>edits = Edits()"]
    BYTES --> D["for each group"]
    subgraph apply
        D --> E["read statements at<br>edits.current(offsets)"]
        E --> F["apply each mutation to<br>a copy of the statement bytes"]
        F --> G["build switch block<br>one case per mutant + default"]
    end
    E -- range or UTF-8 invalid --> DISC
    F -- splice fails --> DISC
    G --> H["splice switch into bytes<br>edits.record(start:delta:)"]
    H --> D
    D -- groups done --> EMPTY{"edits.isEmpty?"}
    EMPTY -- yes --> ORIG["original content"]
    EMPTY -- no --> I["decode bytes once<br>+ SupportDeclarations.appended"]
```

Groups are processed in reverse `bodyStartOffset` order so that a replacement only moves offsets after its start, which is what `Edits` relies on.

`Edits` maps both ends of a mutation. A getter's ternary can choose between two closures whose bodies have
already grown into switches. Swapping the branches replaces the whole rewritten ternary in that case. The
getter's `default` keeps both switches, each recording its own original UTF-8 offset.

**Generated switch structure**, for a body of statements:

```swift
{
switch __swiftMutationTestingID_<hash> {
case "swift-mutation-testing_<n>":
let _ = __SwiftMutationTesting_<hash>.activated()
<mutated statements>
default:
let _ = __SwiftMutationTesting_<hash>.reached(<body start>)
<original statements>
}
}
```

Every `case` starts by recording that it ran (`SupportDeclarations.activationCall(for:)`), and the `default:` by recording that the body was reached (`SupportDeclarations.reachedCall(for:site:)`, the site being the scope's `bodyStartOffset`), in the same three forms — `(…reached(n), <expression>\n).1` for a one-expression body, `let _ = …reached(n)` then `return …` for a value-returning conditional — which is what the baseline runs and the coverage map is made of. The scope's `FunctionBodyShape` decides how: a body that is one expression keeps each case a single expression, `(__SwiftMutationTesting_<hash>.activated(), <mutated expression>\n).1`, because such a body is an implicit return and the `switch` is then an expression. The `).1` goes on a line of its own because the body's statements end after their trailing trivia: a `// comment` after the expression would otherwise swallow it, and the file would not parse; a body that is one `if` or `switch` expression in a value-returning scope gets `return` in front of every branch, `default` included. A blank mutated body — a removed sole statement — records the activation alone. The reasoning is in [Architecture — Activation Marker](../Architecture/05-schematization.md#activation-marker).

Mutant IDs are `MutantID.make(index:)`, `"swift-mutation-testing_<index>"`, where `index` is the global sequential index assigned by `MutantIndexingStage`. Scopes are rewritten innermost first, and an enclosing scope reads its statements from the content already rewritten, with its offsets shifted by the edits inside it, so a nested function keeps its own `switch` inside every branch of the enclosing one. When at least one body was rewritten, the file ends with `SupportDeclarations.perFile(for:)`, appended by `SupportDeclarations.appended(to:path:syntax:style:)`.

---

## Discovery/Schematization/SchemaGeneration.swift

```swift
struct SchemaGeneration: Sendable {
    let content: String
    let discarded: [MutationPoint]
}
```

What `SchemataGenerator.generate` returns.

| Field | Description |
|---|---|
| `content` | The rewritten source with its support block, or the original content when no body was rewritten |
| `discarded` | The mutations that got no `case`: outside every function body, in a body whose statements could not be read or whose range could not be replaced, or whose splice failed |

`SchematizationStage` stores `content` as the file's `schematizedContent`, and `SchemaNarrower.regeneratedSchema` writes it over the sandbox copy, both wrapped by `LintSuppression`. A discarded mutant still gets its descriptor, so `ApplicationVerifier` finds its `case` missing and stops the run. A narrowed schema is not checked again, so `regeneratedSchema` answers `nil` when its generation discarded anything: the file is then built mutant by mutant instead of reporting a mutant with no `case` as `NoCoverage`.

---

## Discovery/Schematization/MutationRewriter.swift

```swift
struct MutationRewriter: Sendable {
    func rewrite(source: String, applying mutation: MutationPoint) -> String
}
```

Applies a single mutation to a complete source file via raw UTF-8 byte replacement. `IncompatibleRewritingStage` uses it for incompatible mutants, `MutantExecutor` for the mutants `SchemaNarrower` took out of the schema, and `Reproducer.diff(of:in:)` for the diff it prints.

Replaces the bytes `utf8Offset ..< utf8Offset + originalText.utf8.count` with `mutatedText` through `UTF8Splice.replacing`. When the splice answers `nil` — the range lies outside the source or cuts through a character — the source is returned unchanged.

---

## Discovery/Schematization/UTF8Splice.swift

```swift
enum UTF8Splice {
    static func replacing(from start: Int, to end: Int, in content: String, with replacement: String) -> String?
    static func inserting(_ text: String, at offset: Int, in content: String) -> String?
    static func isRange(from start: Int, to end: Int, in bytes: [UInt8]) -> Bool
    static func replacing(from start: Int, to end: Int, in bytes: [UInt8], with replacement: String) -> String?
}
```

Byte-range edits on a string's UTF-8 form, the unit SwiftSyntax offsets count in. Each answers `nil` when the range does not lie inside the string (`start >= 0`, `start <= end`, `end <= byteCount`) or the edit would leave bytes that are not UTF-8, and the caller decides what that means. `inserting` is `replacing` an empty range. The `[UInt8]` forms serve a caller that already holds the bytes — `SchemataGenerator` — so nothing is encoded again; `isRange` is the bounds check they share. `SchemataGenerator`, `MutationRewriter` and `ActivationInstrumenter` make every splice through it; none of them traps.

---

## Discovery/Schematization/TypeScopeVisitor.swift

```swift
final class TypeScopeVisitor: SyntaxVisitor {
    init()
    private(set) var scopes: [FunctionBodyScope]
    var functionScopes: FunctionBodyScopes { get }
}
```

Walks the AST (`.sourceAccurate`) and records a `FunctionBodyScope`, with its `FunctionBodyShape`, for every body of:

- `FunctionDeclSyntax`
- `InitializerDeclSyntax`
- `DeinitializerDeclSyntax`
- `AccessorDeclSyntax`

A declaration without a body records nothing. For a `VariableDeclSyntax` in a type's member list the visitor
also looks for a shorthand getter (`AccessorBlockSyntax` with `.getter`) and for closures in that getter or
the property's initializer, including the arguments of a call.

A getter or closure found that way gets a `.statements` scope only if it has a `return` with a value of its own. A return in
a `switch` case counts. A return in a nested function or closure belongs to that body alone. So in
`var check: () -> Bool { { return true } }` only the closure gets a scope. A bare initializer, a builder body
without a return and an implicit-return closure get none. The property scan skips attributes and macro expansions.

`functionScopes` wraps the scopes and excluded ranges in a `FunctionBodyScopes`, which `ParsedSource` keeps for
the file.

---

## Discovery/Schematization/FunctionBodyScopes.swift

```swift
struct FunctionBodyScopes: Sendable {
    let scopes: [FunctionBodyScope]
    init(scopes: [FunctionBodyScope], excludedRanges: [Range<Int>] = [])
    func isSchematizable(utf8Offset: Int) -> Bool
    func innermostScope(containing utf8Offset: Int) -> FunctionBodyScope?
}
```

The executable bodies of one file. `MutantIndexingStage` asks `isSchematizable(utf8Offset:)` to split the
mutants into schematizable and incompatible. It asks `innermostScope(containing:)` for the coverage site,
the same lookup `SchemataGenerator` uses to group the mutations.

`init` sorts the scopes and excluded ranges by start (the outer of two that start together first) and finds
each one's parent with a stack of the ranges still open. A lookup finds by binary search the last range starting
at or before the offset and climbs the parents until one holds it. That is a binary search plus the nesting
depth per mutant. The first match decides the answer, including `nil` for an excluded range.

The property declaration itself is excluded so a local type's property cannot inherit the surrounding function.
The visitor also excludes each whole closure and, when eligible, records a smaller scope for its statements.
In `return { [flag = true] in return flag }` the capture therefore gets no site even though the getter has one.
A mutation in the closure's statements activates when the closure is called.

---

## Discovery/Schematization/FunctionBodyScope.swift

```swift
struct FunctionBodyScope: Sendable {
    let bodyStartOffset: Int
    let bodyEndOffset: Int
    let statementsStartOffset: Int
    let statementsEndOffset: Int
    var shape: FunctionBodyShape
    var includesBraces: Bool { get }
}
```

UTF-8 byte offsets in the original file. The body range is what `SchemataGenerator` replaces. For a closure
it replaces only the statement list, leaving the braces, captures, parameters, effects and `in` in place.

| Field | Description |
|---|---|
| `bodyStartOffset` | Start of the braced body, or `statementsStartOffset` for a closure. Also the coverage site |
| `bodyEndOffset` | End of the braced body, or `statementsEndOffset` for a closure |
| `statementsStartOffset` | Start of the statement list, including its leading trivia |
| `statementsEndOffset` | End of the statement list, including its trailing trivia |
| `shape` | What the body is made of, see `FunctionBodyShape` |
| `includesBraces` | Whether the generator supplies the outer pair of braces around the switch |

---

## Discovery/Schematization/FunctionBodyShape.swift

```swift
enum FunctionBodyShape: Sendable, Equatable {
    case statements
    case expression
    case conditional(returnsValue: Bool)
}
```

| Case | Body | Recorded by `TypeScopeVisitor` when |
|---|---|---|
| `.statements` | zero, several, or one statement that is not an expression (`return x`) | anything else |
| `.expression` | exactly one expression in a body that returns a value, `{ a + b }` | the single item is an `ExprSyntax` other than `if`/`switch`, and the body is a function with a return type or a `get` accessor; a `Void` function, an `init`, a `deinit` or a setter with one expression — `{ print(1) }`, `{ self.init() }` — is `.statements`, since nothing is returned and `self.init` cannot sit inside a tuple |
| `.conditional(returnsValue:)` | exactly one `if` or `switch` *expression* | the single item is an `IfExprSyntax` or `SwitchExprSyntax` whose every branch is itself one expression (an `if` needs its `else`; a nested `if`/`switch` is checked the same way) — a `switch` whose cases `return` is a statement and the body is `.statements`; `returnsValue` is `true` for a function with a return type other than `Void`/`()` and for a `get` accessor, `false` for `init`, `deinit`, setters and observers |

`SchemataGenerator` uses the shape to place the activation call without breaking an implicit return.

---

## Discovery/Schematization/SchematizedFile.swift

```swift
struct SchematizedFile: Sendable, Codable {
    let originalPath: String
    let schematizedContent: String
}
```

| Field | Description |
|---|---|
| `originalPath` | Absolute path of the original source file |
| `schematizedContent` | Source text with all schematizable mutations embedded |

`schematizedContent` ends with `SupportDeclarations.perFile(for:)`, so the file declares the `__swiftMutationTestingID_<hash>` its schema reads. Nothing else in the sandbox declares it.

---

## Discovery/Schematization/SupportDeclarations.swift

```swift
enum SupportDeclarations {
    static func suffix(for path: String) -> String          // eight hex digits of SHA-256(path)
    static let identifierPrefix = "__swiftMutationTestingID_"
    static func identifier(for path: String) -> String      // "__swiftMutationTestingID_<suffix>"
    static func activationCall(for path: String) -> String  // "__SwiftMutationTesting_<suffix>.activated()"
    static func activatingCall(for path: String) -> String  // "__SwiftMutationTesting_<suffix>.activating"
    static let coverageEnvironmentVariable = "__SWIFT_MUTATION_TESTING_COVERAGE_FILE"
    static let coverageRedirectVariable = "__SWIFT_MUTATION_TESTING_COVERAGE_REDIRECT"
    static let reachedMarker = "__swiftMutationTestingReached"
    static func reachedCall(for path: String, site: Int) -> String  // "__SwiftMutationTesting_<suffix>.reached(<site>)"
    static func importLine(_ style: ImportStyle) -> String     // "import Foundation" or "internal import Foundation"
    static func appended(to content: String, path: String, syntax: SourceFileSyntax, style: ImportStyle) -> String
    static func perFile(for path: String) -> String
    private static func coverageSupport(suffix: String) -> String
}
```

The block `SchemataGenerator` appends to every file it changes, named after the file by `suffix(for:)`: a `@usableFromInline internal enum` whose `nonisolated static let id` reads `__SWIFT_MUTATION_TESTING_ACTIVE` from the environment once and whose `activated()` creates the file named by `__SWIFT_MUTATION_TESTING_ACTIVATION_FILE` the first time it is called (`activationRecorded` makes every later call a bool read), and a `@usableFromInline nonisolated internal var __swiftMutationTestingID_<suffix>` that returns the id. `reached(_ site: Int)` does nothing unless `__SWIFT_MUTATION_TESTING_COVERAGE_FILE` names a file it could open for appending (`coverageDescriptor`, opened once — and, when `__SWIFT_MUTATION_TESTING_COVERAGE_REDIRECT` is set as well, `dup2`'d over fd 2 at that moment, so that a test host whose stderr is a pipe, as under `xcodebuild`, writes its libraries' per-test lines into the same file from then on); then, under a lock, it compares the file's size (`fstat`) with the one it saw last — any write by someone else, a test library's start or end line on the stderr that is this same file, or another process's record, clears the set of sites recorded — and appends `__swiftMutationTestingReached <suffix>:<site>`, preceded by a newline so output left mid-line cannot swallow it, with one `write(2)` the first time a site is reached since the last such write, so a site is recorded once per test, by every process that inherited the variable, and hot functions cost one `Set` lookup and two cheap syscalls per call in the baseline only. The enum also has `activating<T>(_:)`, `@discardableResult`, which calls `activated()` and returns its argument; `ActivationInstrumenter` wraps the expressions of incompatible mutants in it. `identifier(for:)` is the name the generator writes after `switch` (`identifierPrefix` is how `SchemaNarrower` recognises such a line), `activationCall(for:)` the text of the call it writes into each `case`, `reachedCall(for:site:)` the one it writes into each `default`, and `activatingCall(for:)` the name of the wrapper. `coverageSupport(suffix:)` is the coverage half of the enum, from `coverageDescriptor` to `reached`, interpolated into `perFile`; the two variable names and `reachedMarker` are shared with the code that sets them (`TestBundleInvocation`) and reads the records (`CoverageOutputParser`). `perFile(for:)` is also what `ApplicationVerifier` looks for in each sandbox copy. The emitted block is shown in full in [Architecture — Per-file support declarations](../Architecture/05-schematization.md#per-file-support-declarations). The block carries no import: `importLine(_:)` goes above it only when the file does not already import Foundation, in the project's style. `appended(to:path:syntax:style:)` does both — `content`, a blank line, the optional import and the block, and a final newline — and is the one place `SchemataGenerator` and `ActivationInstrumenter` add the trailer.

## Discovery/Schematization/ActivationInstrumenter.swift

```swift
struct ActivationInstrumenter: Sendable {
    let importStyle: ImportStyle
    func instrument(_ mutant: MutantDescriptor) -> String?
}
```

Returns the mutant's `mutatedSourceContent` with a call that records activation, followed by `SupportDeclarations.perFile(for:)` and, when the file does not import Foundation, `importLine(importStyle)` above it — both through `SupportDeclarations.appended(to:path:syntax:style:)`. The insertion and the wrapping are `UTF8Splice` edits. `IncompatibleMutantExecutor` builds this copy first.

- **An expression mutation** is wrapped whole: the file is parsed, its operators folded with `OperatorTable.standardOperators`, and from the token at `utf8Offset` the first enclosing expression that covers the whole mutated text and can stand as an argument is wrapped in `activatingCall(for:)`. An operator, an assignment, an arrow, `&x`, `_`, a type or a pattern cannot, so the search goes on to its parent; folding makes that parent the operator's own `InfixOperatorExprSyntax`, not the whole sequence. The search stops at the statement or member that holds the mutation. The argument is the expression's own text (`trimmedDescription`) from the folded tree, spliced over the expression's range without its trivia.
- **A removed statement** (`.removeStatement`) gets `activationCall(for:)` in its place.
- **Swapped switch cases** (`.swapCaseBodies`) get `activationCall(for:)` and a `;` at the start of **both** bodies, found from the token at `utf8Offset`: its enclosing `SwitchCaseSyntax` and the next case of the list. With one marker only, a test that runs through the other case would count as not activating the mutant.
- **`nil`**, leaving the mutant unmeasured, when there is no content, no expression qualifies, a splice answers `nil`, or the mutation is inside an attribute, a macro expansion, an enum case (a raw value must stay a literal), or an `#if` condition.

## Discovery/Schematization/ImportStyle.swift

```swift
enum ImportStyle: String, Sendable, Equatable {
    case implicit
    case explicit

    static func of(_ sources: [ParsedSource]) -> ImportStyle
    static func of(_ syntax: SourceFileSyntax) -> ImportStyle
    static func importsFoundation(_ syntax: SourceFileSyntax) -> Bool
}
```

Whether a project puts access levels on its imports: `.explicit` when any import declaration in any source carries a modifier (`internal import`, `public import`, …), `.implicit` otherwise. `SchematizationStage` decides it once over every parsed source, `PlanMaterializer` stores it in `RunnerInput.importStyle`, `SchemaBatches` and the schema retry pass it to `SchemaNarrower.regeneratedSchema`, and `IncompatibleMutantExecutor` to `ActivationInstrumenter`. A bare import and an `internal import` of the same module in one target are rejected as ambiguous, so the import the generator adds must match the project — see [Architecture — Per-file support declarations](../Architecture/05-schematization.md#per-file-support-declarations). It is appended only when at least one schema was written, so a file whose mutations were all skipped is returned untouched. Both `of` and `importsFoundation` read the imports at the top level of the file and inside the active clauses of `#if` blocks, nested ones included; a clause `InactiveRegionExtractor` marks inactive is skipped, and the extractor runs only for a file that has a top-level `#if`. So `internal import Foundation` inside `#if canImport(Foundation)` counts as an explicit Foundation import and the file gets no second one. Why each part is what it is: [Architecture — Per-file support declarations](../Architecture/05-schematization.md#per-file-support-declarations).

---

← [Mutation Operators](04-mutation-operators.md) | Next: [Sandbox & Build →](06-sandbox-build.md)
