# Mutation Operators

← [Discovery Pipeline](03-discovery-pipeline.md) | Next: [Schematization →](05-schematization.md)

---

## Discovery/Operators/MutationOperator.swift

```swift
protocol MutationOperator: Sendable {
    var identifier: String { get }
    var summary: String { get }
    var explanation: String { get }
    var isLoopRisky: Bool { get }
    func mutations(in source: ParsedSource) -> [MutationPoint]
    func configured(with options: OperatorOptions) -> any MutationOperator  // default: self
}

struct OperatorOptions: Sendable, Equatable {
    var excludedCalls: Set<String> = []
}

protocol OperatorVisitor: MutationSyntaxVisitor {
    static var operatorIdentifier: String { get }
    static var summary: String { get }
    static var explanation: String { get }
    static var isLoopRisky: Bool { get }  // default: false
}

struct VisitorOperator<Visitor: OperatorVisitor>: MutationOperator {
    func mutations(in source: ParsedSource) -> [MutationPoint]
}

typealias RelationalOperatorReplacement = VisitorOperator<RelationalOperatorVisitor>
typealias BooleanLiteralReplacement = VisitorOperator<BooleanLiteralVisitor>
typealias LogicalOperatorReplacement = VisitorOperator<LogicalOperatorVisitor>
typealias ArithmeticOperatorReplacement = VisitorOperator<ArithmeticOperatorVisitor>
typealias NegateConditional = VisitorOperator<NegateConditionalVisitor>
typealias SwapTernary = VisitorOperator<SwapTernaryVisitor>

struct RemoveSideEffects: MutationOperator {
    var excludedCalls: Set<String> = []
}
```

All eleven mutation operators conform to `MutationOperator`, and ten are one generic type: `VisitorOperator` creates its visitor with `Visitor(source:)`, walks the AST once, and returns the collected mutation points. Each of those operator names is a typealias over it, so there is no file per operator; the sections below are named after the operators and describe their visitors. `RemoveSideEffects` is a type of its own because it is the one operator that takes configuration: it creates the same kind of visitor, hands it the `excludedCalls` and walks once.

`OperatorOptions` is what a run can configure on its operators — today only the calls `RemoveSideEffects` leaves alone. `OperatorRegistry.operators(named:options:)` passes it to every selected operator through `configured(with:)`, which returns the operator itself unless it overrides the default; `RemoveSideEffects` returns a copy carrying the set. The registry's entries themselves are built without options, so the identifiers, tiers and loop-risk flags do not depend on a run.

What an operator is comes from its visitor's statics, read through the operator:

| Member | Description |
|---|---|
| `identifier` | The name reports, configuration files and `--operator` use; each visitor also stamps it on its `MutationPoint`s |
| `summary` | A short title — the SARIF rule's `shortDescription` |
| `explanation` | What the operator changes and what a survivor usually means — the SARIF rule's `fullDescription` |
| `isLoopRisky` | Whether a mutation inside a loop body could keep the loop from ending; `true` for `ArithmeticOperatorReplacement`, `CompoundAssignmentReplacement` and `RemoveSideEffects` |

`OperatorRegistry` ([03 — Discovery Pipeline](03-discovery-pipeline.md)) holds the instances and exposes them as `OperatorDescription` values (`descriptions`, `description(named:)`), each carrying its tier; `SarifRuleCatalog` and the `operators` command read the names and descriptions from there, so adding an operator to the registry is all it takes for both to know it.

---

## Discovery/Operators/MutationSyntaxVisitor.swift

```swift
class MutationSyntaxVisitor: SyntaxVisitor {
    let filePath: String
    let locationConverter: SourceLocationConverter
    var mutations: [MutationPoint]

    required init(source: ParsedSource)
    override func visit(_ node: IfConfigClauseSyntax) -> SyntaxVisitorContinueKind
}
```

Every operator's visitor inherits one rule: the condition of an `#if`, `#elseif` or `#else` clause is never visited — `visit(_: IfConfigClauseSyntax)` walks the clause's elements itself and skips its children. It is a compile-time expression — `#if DEBUG && !os(Windows)`, `#elseif compiler(<6.1)` — whose `&&`, `||`, `<` and literals are not code that runs, and a mutation there changes what compiles instead of what executes. The clause's code is walked as usual, whichever branch the build will take; the points that fall in a branch the host build leaves out are dropped afterwards, by the filter in [Inactive `#if` branches](#inactive-if-branches).

Base class for all operator visitors, walking in `.sourceAccurate` mode. Subclasses override `visit(_:)` methods to detect applicable nodes and append `MutationPoint` values to `mutations`. The initializer is `required` so that `VisitorOperator` can create any subclass from its type. `locationConverter` is the source's own (`ParsedSource.locationConverter`), not one built per visitor.

| Field | Description |
|---|---|
| `filePath` | Passed into every `MutationPoint` |
| `locationConverter` | Converts `AbsolutePosition` to line/column |
| `mutations` | Accumulated mutation points; read after `walk(_:)` |

---

## Discovery/Operators/ReplacementKind.swift

```swift
enum ReplacementKind: String, Sendable, Codable {
    case binaryOperator
    case prefixOperator
    case booleanLiteral
    case swapTernary
    case removeStatement
    case wrapWithNegation
    case swapCaseBodies
}
```

Classifies the structural shape of the replacement, independent of the specific tokens involved.

| Case | Used by |
|---|---|
| `binaryOperator` | `RelationalOperatorReplacement`, `LogicalOperatorReplacement`, `ArithmeticOperatorReplacement`, `SwapRangeOperator`, `CompoundAssignmentReplacement` |
| `prefixOperator` | (reserved) |
| `booleanLiteral` | `BooleanLiteralReplacement` |
| `swapTernary` | `SwapTernary` |
| `removeStatement` | `RemoveSideEffects`, `RemoveVoidFunctionBody` |
| `wrapWithNegation` | `NegateConditional` |
| `swapCaseBodies` | `SwapSwitchCaseBodies` |

---

## RelationalOperatorReplacement

```swift
typealias RelationalOperatorReplacement = VisitorOperator<RelationalOperatorVisitor>

final class RelationalOperatorVisitor: MutationSyntaxVisitor, OperatorVisitor {
    static let operatorIdentifier: String
    static let summary: String
    static let explanation: String
    override func visit(_ token: TokenSyntax) -> SyntaxVisitorContinueKind
}
```

Replaces each comparison operator with its neighbours — the bound moved by one (`>` → `>=`) and the direction reversed (`>` → `<`), or equality negated. Each token may produce multiple `MutationPoint` values (one per replacement).

**Replacement table:**

| Original | Replacements |
|---|---|
| `>` | `>=`, `<` |
| `>=` | `>`, `<=` |
| `<` | `<=`, `>` |
| `<=` | `<`, `>=` |
| `==` | `!=` |
| `!=` | `==` |

Visitor: `RelationalOperatorVisitor` — visits every token whose kind is `.binaryOperator` with one of these spellings, reported at the token. Summary `Relational operator replacement`; `ReplacementKind.binaryOperator`; description `> → >=`.

Two positions are skipped because the mutant could only fail to compile (#328): the token that is the name of an operator declaration (`public static func < (lhs:rhs:)`, whose parent is a `FunctionDeclSyntax`: the declaration would declare another operator, or a duplicate) and the `==` of a same-type requirement (`where Element == Int`, `extension X where Self == SubSequence`, a `SameTypeRequirementSyntax`: `!=` is not a constraint). The operator's uses in the declaration's body, and a comparison inside a constrained extension, are still mutated.

---

## BooleanLiteralReplacement

```swift
typealias BooleanLiteralReplacement = VisitorOperator<BooleanLiteralVisitor>

final class BooleanLiteralVisitor: MutationSyntaxVisitor, OperatorVisitor {
    static let operatorIdentifier: String
    static let summary: String
    static let explanation: String
    override func visit(_ node: BooleanLiteralExprSyntax) -> SyntaxVisitorContinueKind
}
```

Flips `true` ↔ `false`.

Visitor: `BooleanLiteralVisitor` — visits `BooleanLiteralExprSyntax`, reported at its literal token. Summary `Boolean literal replacement`; `ReplacementKind.booleanLiteral`; description `true → false`.

Two positions are skipped because the mutant could only fail to compile (#328). A literal inside the pattern of a `switch` case (`case true:`, `case (true, _):`, `case .some(false):`, `case let (.element(i), true):`) when no other case of the switch covers the values that pattern matches: flipping it then leaves those values unmatched, the switch stops being exhaustive, and the mutant would break the shared schema build first. `PatternCoverage.covers` decides what covers: a `default` (or `@unknown default`), a wildcard or a `let` binding, a pattern that is textually the same, a tuple or enum payload whose every element covers the corresponding one (`_` and bindings cover anything), or an enum case written without its payload (`.conditional` covers `.conditional(returnsValue: true)`); a case with a `where` clause covers nothing. With a cover the flip compiles and changes which case runs, so the literal is mutated as before. Up to 1.8.1 only an exhaustive switch over booleans was recognised, and the third campaign found 39 unviable mutants in the patterns it let through. And the bare `true` of `while true` and `repeat … while true`, the rule `NegateConditional` uses. A literal in a case's `where` clause, in an `if case` pattern, in `while false` or in `while x == true` is still mutated.

---

## LogicalOperatorReplacement

```swift
typealias LogicalOperatorReplacement = VisitorOperator<LogicalOperatorVisitor>

final class LogicalOperatorVisitor: MutationSyntaxVisitor, OperatorVisitor {
    static let operatorIdentifier: String
    static let summary: String
    static let explanation: String
    override func visit(_ token: TokenSyntax) -> SyntaxVisitorContinueKind
}
```

Swaps `&&` ↔ `||`.

Visitor: `LogicalOperatorVisitor` — visits every `.binaryOperator` token spelled `&&` or `||`. Summary `Logical operator replacement`; `ReplacementKind.binaryOperator`; description `&& → ||`.

---

## ArithmeticOperatorReplacement

```swift
typealias ArithmeticOperatorReplacement = VisitorOperator<ArithmeticOperatorVisitor>

final class ArithmeticOperatorVisitor: MutationSyntaxVisitor, OperatorVisitor {
    static let operatorIdentifier: String
    static let summary: String
    static let explanation: String
    static let isLoopRisky: Bool
    override func visit(_ token: TokenSyntax) -> SyntaxVisitorContinueKind
}
```

Swaps arithmetic operators: `+` ↔ `-`, `*` ↔ `/`, `%` → `*`.

Skips `+` and `-` when either operand is a string literal, which would otherwise produce `"a" - "b"`. The check walks the token's enclosing expression list to find the operands; a `+` that is not part of a binary expression at all — an operator *declaration*, for instance — has no operands to inspect and is mutated like any other.

The `*` of an availability check, `#available(macOS 10.15, *)` or `@available(*, deprecated)`, is tokenized as a binary operator too; its parent is an `AvailabilityArgumentSyntax`, and the visitor leaves it alone.

Visitor: `ArithmeticOperatorVisitor` — visits every `.binaryOperator` token spelled `+`, `-`, `*`, `/` or `%`. Summary `Arithmetic operator replacement`; `ReplacementKind.binaryOperator`; description `+ → -`; loop-risky.

---

## NegateConditional

```swift
typealias NegateConditional = VisitorOperator<NegateConditionalVisitor>

final class NegateConditionalVisitor: MutationSyntaxVisitor, OperatorVisitor {
    static let operatorIdentifier: String
    static let summary: String
    static let explanation: String
    override func visit(_ node: ConditionElementSyntax) -> SyntaxVisitorContinueKind
}
```

Wraps a condition expression in `!()`.

Visitor: `NegateConditionalVisitor` — visits `ConditionElementSyntax` whose condition is an expression, so the conditions of `if`, `guard` and `while`; an optional binding (`if let`), a `case` pattern and an availability check are left alone, and so is the literal `true` of a `while`: a function that ends in `while true { … }` needs no `return` after it, and `while !(true)` makes the compiler ask for one, so that mutant never compiled. The point is at the expression's first token and its text is the trimmed expression. Summary `Negate conditional`; `ReplacementKind.wrapWithNegation`; description `x > 0 → !(x > 0)`.

---

## SwapTernary

```swift
typealias SwapTernary = VisitorOperator<SwapTernaryVisitor>

final class SwapTernaryVisitor: MutationSyntaxVisitor, OperatorVisitor {
    static let operatorIdentifier: String
    static let summary: String
    static let explanation: String
    override func visit(_ node: UnresolvedTernaryExprSyntax) -> SyntaxVisitorContinueKind
}
```

Swaps the true and false branches of a ternary expression.

The mutation is anchored on the **whole** ternary — condition, `?`, both branches — not on the condition alone. Anchoring on the condition turns `flag ? a : b` into `flag ? b : a ? a : b`, which either fails to compile or means something else entirely. In a chain (`a ? b : c ? d : e`) the visitor walks back to the nearest preceding ternary to find where its own condition starts, so each link swaps its own branches.

A ternary whose branches are identical is skipped at discovery: swapping them produces the same program, and an equivalent mutant can only ever be reported as survived.

The condition, the branches and the original text are joined from the expression list's elements; the first element's leading trivia is dropped, so a comment above the statement is not part of the mutation and the text starts where its offset says.

Visitor: `SwapTernaryVisitor` — visits `UnresolvedTernaryExprSyntax` inside an `ExprListSyntax` (SwiftSyntax leaves operators unfolded). Summary `Swap ternary`; `ReplacementKind.swapTernary`; description `swap ternary branches`.

---

## Discovery/Operators/PatternCoverage.swift

```swift
enum PatternCoverage {
    static func covers(_ general: PatternSyntax, _ specific: PatternSyntax) -> Bool
}
```

Whether the values a `switch` case pattern matches are all matched by another pattern of the same switch, decided on the syntax alone, for `BooleanLiteralVisitor`. A `let` wrapper is unwrapped on both sides and remembered: under it a bare identifier is a binding and covers anything. A wildcard, an identifier pattern, a `_` or a `let x` inside an expression pattern, and a textually identical expression cover; a tuple covers a tuple, and an enum payload a payload of the same case, when the labels agree and every element covers the one in the same position; an enum case without payload (`.conditional`) covers the same case with any payload. Anything else — a different literal, a different case, `nil` against `.some(…)` — does not.

---

## SwapRangeOperator

```swift
typealias SwapRangeOperator = VisitorOperator<SwapRangeOperatorVisitor>

final class SwapRangeOperatorVisitor: MutationSyntaxVisitor, OperatorVisitor {
    static let operatorIdentifier: String
    static let summary: String
    static let explanation: String
    override func visit(_ token: TokenSyntax) -> SyntaxVisitorContinueKind
}
```

Swaps the closed range operator for the half-open one and back: `...` → `..<`, `..<` → `...`. A survivor usually means the last element of the range is not verified.

Only a `.binaryOperator` token with an operand on each side is mutated (`OperandNeighbours.hasBothOperands`), which is what the lexer makes of `...` and `..<` between two operands, wherever they stand: a `for … in`, a subscript (`xs[1...3]`), a `case 1...5:` pattern, an argument, an assignment, a `String` or `Character` range. A partial range (`...5`, `5...`, `..<5`) is a prefix or postfix operator and is left alone, since swapping it would change its type; the `...` of a variadic parameter is an ellipsis token and never an operator; the bare `...` of `xs[...]` (`UnboundedRange`) is a binary operator token with no operands, and `[..<]` is not Swift, so it is left alone too (#328). A range typed `ClosedRange` explicitly does not compile with the other operator, and `SchemaNarrower` makes that mutant `unviable`.

Visitor: `SwapRangeOperatorVisitor` — follows `ArithmeticOperatorVisitor` with a two-entry replacement table. Summary `Swap closed and half-open ranges`; `ReplacementKind.binaryOperator`; description `<original> → <mutated>`. Not loop-risky: swapping a bound cannot keep a `while` from ending. Registered last, in the `experimental` tier, until a campaign measures it.

---

## RemoveSideEffects

```swift
struct RemoveSideEffects: MutationOperator {
    var excludedCalls: Set<String> = []
    func mutations(in source: ParsedSource) -> [MutationPoint]
    func configured(with options: OperatorOptions) -> any MutationOperator
}

final class RemoveSideEffectsVisitor: MutationSyntaxVisitor, OperatorVisitor {
    static let operatorIdentifier: String
    static let summary: String
    static let explanation: String
    static let isLoopRisky: Bool
    var excludedCalls: Set<String>
    override func visit(_ node: CodeBlockItemSyntax) -> SyntaxVisitorContinueKind
}
```

Removes standalone function call statements. Three things are never removed, each because removing them produces a mutant that cannot compile rather than one the tests could catch, and a fourth because the project asked:

**Deny-list:** `print`, `debugPrint`, `assert`, `assertionFailure`, `precondition`, `preconditionFailure`, `fatalError` — plus `super.init` and `self.init`, since an initializer that does not delegate does not compile.

**Excluded calls.** The names of `excludedCalls` (`--exclude-call`, `exclude-calls`) add to the deny-list and never replace it. A name matches when the callee's text equals it or ends with `.` followed by it: `log` matches `log`, `logger.log` and `self.log` but not `catalog` or `logger.logAll`; `Logger.log` matches `Logger.log` and `App.Logger.log` but not `Analytics.log`. One rule serves both the plain name and the dotted callee. The match is textual, on `calledExpression`, like the deny-list's.

**Sole statement of a body.** A call that is the only statement of a closure, an accessor block, a `switch` case, or the body of a function, initializer, deinitializer or accessor is left alone: removing it empties the body, and an empty `case` is a compile error for the whole file, not just for that mutant. `if`, `for`, `while`, `do` and `defer` bodies may be emptied and are still mutated.

**Sole statement of a block that must exit or yield a value** (#328). The only statement of a `guard … else { }` block (the block must not fall through) is left alone, and so is the only statement of an `#if` clause or of an arm of an `if` when that block yields a value: `yieldsAValue` says a statement list does when its owner is a computed property's accessor block or a `get` accessor, a function whose signature declares a result other than `Void` or `()`, a closure that declares such a result or is invoked on the spot as the initializer of a declaration (`let x: T = { … }()`), an `if` that is the initializer of a declaration, the operand of `return`, an `else if` of such an `if`, or the sole statement of a list that yields a value itself, or an `#if` that is the sole statement of such a list — through any nesting. An `#if` clause or an `if` arm in a `Void` body, or among other statements, is still mutated, as is the sole statement of a closure passed as an argument.

**Last statement of a body that yields a value** (#328). The last of several statements of a list that yields a value is left alone: it is the call that ends the body, typically one that never returns, and without it the body has no value. A body that yields none, and a call before the last statement, are still mutated.

**Inside a `while` or `repeat`.** Handled by the infinite-loop filter below, not by the operator itself.

Visitor: `RemoveSideEffectsVisitor` — visits `CodeBlockItemSyntax` whose expression is a function call, so a call behind `try` or `await` (a `TryExprSyntax` or `AwaitExprSyntax`) is not a candidate; the deny-list is matched against the called expression's text, which is how `super.init` and `self.init` are recognised. The reported line, column and offset come from the node's position after leading trivia, so a call preceded by a comment is reported at the call. Summary `Remove side effects`; `ReplacementKind.removeStatement`, mutated text empty; description `remove <callee>()`; loop-risky.

---

## RemoveVoidFunctionBody

```swift
typealias RemoveVoidFunctionBody = VisitorOperator<RemoveVoidFunctionBodyVisitor>

final class RemoveVoidFunctionBodyVisitor: MutationSyntaxVisitor, OperatorVisitor {
    static let operatorIdentifier: String
    static let summary: String
    static let explanation: String
    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind
}
```

Empties the body of a function that returns nothing: one mutant per `FunctionDeclSyntax` with a body of at least one statement and no return clause, or a `Void` or `()` one. A survivor usually means no test observes what the function does.

The mutation spans the statements exactly, from the first token of the first statement to the last token of the last, so a comment between statements is inside the span and one above the first or below the last is not; `mutatedText` is empty. A body of one statement counts, which is the gap `RemoveSideEffects` leaves with its `isSoleStatementOfBody` rule: on a one-call function the two operators now produce one mutant each, with the same effect and different fingerprints, and the campaign measures the overlap rather than discovery deduplicating it. Nested functions each get their own mutant, the outer span containing the inner.

Left alone: functions that return a value or `Never` (an empty body does not compile), `@discardableResult` and `rethrows` functions, and everything that is not a `FunctionDeclSyntax` (initializers, deinitializers, accessors, closures). `ReplacementKind.removeStatement` is reused, so `ActivationInstrumenter` inserts the activation call at the splice offset and the mutated body is the marker alone; in the schema the mutant's `case` holds the marker and nothing else.

Not loop-risky by its own rule, since it never touches a loop condition, but emptying a function can keep a caller's `while !done { step() }` from ending: such a mutant times out, bounded by `--timeout-factor` and confirmed at the full limit, and counts as inconclusive. Summary `Remove the body of a Void function`; description `empty the body of <name>()`. Registered last, in the `experimental` tier, until a campaign measures it.

---

## CompoundAssignmentReplacement

```swift
typealias CompoundAssignmentReplacement = VisitorOperator<CompoundAssignmentVisitor>

final class CompoundAssignmentVisitor: MutationSyntaxVisitor, OperatorVisitor {
    static let operatorIdentifier: String
    static let summary: String
    static let explanation: String
    static let isLoopRisky: Bool
    override func visit(_ token: TokenSyntax) -> SyntaxVisitorContinueKind
}
```

Swaps a compound assignment operator for its inverse: `+=` → `-=`, `-=` → `+=`, `*=` → `/=`, `/=` → `*=`. A survivor usually means the accumulated value is not asserted exactly.

A separate operator from `ArithmeticOperatorReplacement`, whose table never held the compound forms: the arithmetic operator has campaign data describing the mutants it produces today, and widening its table would change that set and the fingerprints of its mutants. Keeping the compound forms apart leaves that measurement valid and gives them a profile of their own.

Two guards keep out mutants that could only be `unviable`: `+=` and `-=` next to a string, array or dictionary literal (an interpolation is a string literal), since `-=` does not exist for those types; and `*=` or `/=` whose right operand is the literal `0`, since `/= 0` does not compile for integers. The `*` of an availability argument is skipped as in the arithmetic visitor. Both visitors find a neighbouring operand through `OperandNeighbours`, which walks the unfolded `ExprListSyntax` around the operator token. Discovery is syntactic: a `+=` on a `String` variable still produces a mutant, and `SchemaNarrower` makes it `unviable`.

Loop-risky: a compound assignment that moves a counter towards its bound (`i += 1`) turned into its inverse never gets there. The loop-condition rule applies where it fits; in a loop body the mutant runs and times out, bounded by `--timeout-factor`, and counts as inconclusive. Summary `Compound assignment replacement`; `ReplacementKind.binaryOperator`; description `<original> → <mutated>`. Registered last, in the `experimental` tier, until a campaign measures it.

---

## SwapSwitchCaseBodies

```swift
typealias SwapSwitchCaseBodies = VisitorOperator<SwapSwitchCaseBodiesVisitor>

final class SwapSwitchCaseBodiesVisitor: MutationSyntaxVisitor, OperatorVisitor {
    static let operatorIdentifier: String
    static let summary: String
    static let explanation: String
    required init(source: ParsedSource)
    override func visit(_ node: SwitchExprSyntax) -> SyntaxVisitorContinueKind
}
```

Swaps the bodies of two adjacent cases of a `switch`: one mutant per eligible adjacent pair, `default` excluded. A survivor usually means only one of the two cases is exercised, or neither outcome is checked.

A case is eligible when its label has one pattern, the pattern binds nothing (no `let` or `var` inside it) and has no `where` clause, its body is not empty and holds no `fallthrough`; a pair whose two bodies read the same produces nothing, since the swap would be the program itself. A case with several patterns is skipped: one body for several patterns changes what "swapping" means. Nested switches are each handled on their own, and a `switch` used as an expression is mutated like a statement, each body being one expression; when the two expressions differ in type the mutant does not compile and `SchemaNarrower` makes it `unviable`.

The mutation stays one contiguous splice: `utf8Offset` is the start of the first body, `originalText` runs from there to the end of the second body, label of the second case and the trivia between them included, and `mutatedText` is the second body, the same trivia and label, then the first body. The visitor keeps the file's UTF-8 bytes from `init(source:)` to copy that trivia exactly, so comments stay with the body they belong to and the text matches the file as plan validation requires. `ReplacementKind.swapCaseBodies` is its own kind because `ActivationInstrumenter` must mark **both** swapped bodies: a marker in one body only would report a test that runs through the other as "not activated". Summary `Swap the bodies of two adjacent switch cases`; description `swap the bodies of case <pattern> and case <pattern>`. Not loop-risky. Registered last, in the `experimental` tier, until a campaign measures it.

---

## Suppression

### Discovery/Suppression/SuppressedRange.swift

```swift
struct SuppressedRange: Equatable, Sendable {
    let range: Range<AbsolutePosition>
    let operators: Set<String>?
    func suppresses(_ point: MutationPoint) -> Bool
}
```

A stretch of a file where some operators may not mutate: `operators` names them, and `nil` means all of them. `suppresses(_:)` is true for a point whose `utf8Offset` lies in the range and whose `operatorIdentifier` is in the set, or in any set when there is none.

---

### Discovery/Suppression/SuppressionDirective.swift

```swift
struct SuppressionDirective: Equatable {
    enum Kind: String { case disable, disableNextLine }   // "swift-mutation-testing:disable", "…:disable-next-line"
    static let knownOperators: Set<String>                // OperatorRegistry.allOperatorNames
    static let unknownOperatorWarning: OnceWarning
    let kind: Kind
    let operators: Set<String>?
    static func parse(_ piece: TriviaPiece, warning: OnceWarning = unknownOperatorWarning) -> SuppressionDirective?
}
```

Reads one trivia piece. Only a `//` comment counts; its first word after `//` must be exactly one of the two directives, so a lookalike (`disabled`, a block comment, the word mid-sentence) parses to `nil`. The words after it, split on whitespace and commas, are consumed while each is a known operator identifier; the first word that is not ends the list, and it and the rest are the free reason. A name followed by a colon ends the list too, so `disable RemoveSideEffects: reason` names one operator. No name gives `operators == nil`: the directive applies to every operator, which is what every directive did before names were read.

The word that ends the list is checked for a typo: when it starts with a capital letter and lies within an edit distance of two (`EditDistance`) of a known identifier, `warning` is told `Warning: unknown operator 'X' in a suppression directive; did you mean 'Y'?`. The default is a process-wide `OnceWarning`, so a run prints it once however many files or directives trip it; `SuppressionFilter`, `SuppressionAnnotationExtractor` and `SuppressionVisitor` take another one for tests. A lowercase word, or one far from every identifier, is a reason and nothing is said.

---

### Discovery/Suppression/SuppressionAnnotationExtractor.swift

```swift
struct SuppressionAnnotationExtractor: Sendable {
    init(warning: OnceWarning = SuppressionDirective.unknownOperatorWarning)
    func extractSuppressedRanges(from syntax: SourceFileSyntax, converter: SourceLocationConverter? = nil) -> [SuppressedRange]
}
```

Delegates to `SuppressionVisitor` and returns the collected suppressed ranges, each with the operators it covers. The visitor needs a `SourceLocationConverter` to find lines; without one given, the extractor builds one over the syntax.

---

### Discovery/Suppression/SuppressionFilter.swift

```swift
struct SuppressionFilter: MutationExclusion {
    init(warning: OnceWarning = SuppressionDirective.unknownOperatorWarning)
    func ranges(in syntax: SourceFileSyntax) -> [Range<AbsolutePosition>]
    func ranges(in source: ParsedSource) -> [Range<AbsolutePosition>]
    func filter(_ mutationPoints: [MutationPoint], in source: ParsedSource) -> [MutationPoint]
    func filter(_ mutationPoints: [MutationPoint], excluding ranges: [SuppressedRange]) -> [MutationPoint]
}
```

A `MutationExclusion` whose ranges are the suppressed ones `SuppressionAnnotationExtractor` finds. It replaces the protocol's `filter(_:in:)`: the extractor is given the file's `locationConverter`, and every `MutationPoint` that some `SuppressedRange.suppresses` is removed — a point inside a range named for other operators stays. The two `ranges(in:)` forms still answer the bare ranges, operators dropped, for callers that only ask where suppression applies. `filter(_:excluding:)` with `[SuppressedRange]` returns the points untouched when there are none.

---

### Discovery/Suppression/SuppressionVisitor.swift

```swift
final class SuppressionVisitor: SyntaxVisitor {
    static let attributeName: String
    init(converter: SourceLocationConverter, warning: OnceWarning = SuppressionDirective.unknownOperatorWarning)
    private(set) var suppressedRanges: [SuppressedRange]
}
```

Records two kinds of range, each parsed by `SuppressionDirective.parse`:

- **A declaration** whose leading trivia holds a `disable` directive, or which carries the `@SwiftMutationTestingDisabled` attribute (`attributeName`; honoured for projects that declare it, Swift rejects it otherwise): the declaration from its first token to its last, trivia excluded, with the directive's operators — all of them for the attribute. Several directives over one declaration each add a range, so their operators add up. Its children are still visited, so a nested declaration or line adds its own range.
- **A line**: for every `disable-next-line` directive, in any token's leading or trailing trivia, the whole line after the comment's — from its first column to the start of the next — located with the `SourceLocationConverter`, with the directive's operators.

**Supported declaration kinds:**

`FunctionDeclSyntax`, `InitializerDeclSyntax`, `DeinitializerDeclSyntax`, `SubscriptDeclSyntax`, `ClassDeclSyntax`, `StructDeclSyntax`, `EnumDeclSyntax`, `ActorDeclSyntax`, `ExtensionDeclSyntax`, `VariableDeclSyntax`. Before the comments, initializers, `deinit`, subscripts and actors were not visited at all, though the documentation listed initializers.

---

## Infinite-loop prevention

Three operators can turn a terminating loop into one that never ends: `ArithmeticOperatorReplacement` and `CompoundAssignmentReplacement`, which can flip the step that moves an index towards its bound, and `RemoveSideEffects`, which can delete the statement that advances it. A mutant like that does not fail the tests — it hangs them, and the run pays the full `--timeout` for a verdict of `Timeout` that says nothing about the test suite.

Mutation points of those three operators — the ones whose `isLoopRisky` is `true`, collected in `OperatorRegistry.loopRiskyNames` — are therefore dropped at discovery when they fall inside the body of a `while` or a `repeat`. `for` loops are left alone: they iterate a sequence, and neither operator can make that sequence infinite.

### Discovery/InfiniteLoopPrevention/InfiniteLoopBodyVisitor.swift

```swift
final class InfiniteLoopBodyVisitor: SyntaxVisitor {
    init()
    private(set) var loopBodyRanges: [Range<AbsolutePosition>]
}
```

Collects the body range of every `WhileStmtSyntax` and `RepeatStmtSyntax`, nested ones included — the body's code block with its trivia, braces included. The `while` condition is outside it, so a mutation of the condition itself is kept.

### Discovery/InfiniteLoopPrevention/InfiniteLoopBodyExtractor.swift

```swift
struct InfiniteLoopBodyExtractor: Sendable {
    func extractLoopBodyRanges(from syntax: SourceFileSyntax) -> [Range<AbsolutePosition>]
}
```

Walks the file once with `InfiniteLoopBodyVisitor` and returns what it found.

### Discovery/InfiniteLoopPrevention/InfiniteLoopFilter.swift

```swift
struct InfiniteLoopFilter: MutationExclusion {
    var riskyOperators: Set<String> = OperatorRegistry.loopRiskyNames
    func ranges(in syntax: SourceFileSyntax) -> [Range<AbsolutePosition>]
    func applies(to point: MutationPoint) -> Bool
}
```

A `MutationExclusion` whose ranges are the loop bodies `InfiniteLoopBodyExtractor` finds, and which applies only to points of `riskyOperators`. The shared `filter` removes the points of the risky operators whose `utf8Offset` falls inside a collected range. Every other operator passes through untouched, and a file with no `while` or `repeat` returns its points unchanged without any range checks.

`MutantDiscoveryStage.standardExclusions` applies this after `SuppressionFilter`, so a suppressed region is never even considered.

---

## Inactive `#if` branches

A mutant inside an `#if os(Windows)` branch, or on a macOS host inside `#if canImport(Glibc)`, compiles to nothing: no test can reach it, it can only survive, and it would count against the operator for a flaw that is not the operator's. Those points are dropped at discovery. The decision of which clause is active is SwiftIfConfig's — the same module the compiler's tooling uses — given a description of the host build.

### Discovery/IfConfig/HostBuildConfiguration.swift

```swift
struct HostBuildConfiguration: BuildConfiguration {
    enum ImportError: Error { case undecidable(module: String) }

    static let modulesPresent: Set<String>
    static let modulesAbsent: Set<String>
    static let targetOSs: Set<String>
    static let targetRuntimes: Set<String>
    static let targetObjectFileFormats: Set<String>
    static var hostArchitecture: String
    static let hostCompilerVersion: VersionTuple
    init(compilerVersion: VersionTuple = Self.hostCompilerVersion)
}
```

The build the tool runs, chosen with `#if os(…)` when the tool itself is compiled: on macOS, `macOS`, the Objective-C runtime and Mach-O; on Linux, `Linux`, the native runtime and ELF; on both, the host architecture, `DEBUG` and `SWIFT_PACKAGE` set, `_multithreaded`, 64-bit pointers, language version 6 and the compiler the tool was built with. Everything but `canImport` is delegated to SwiftIfConfig's `StaticBuildConfiguration`. `canImport` is answered from two curated lists per platform — the host's C library, Foundation and the toolchain's modules present, the other platforms' C libraries and frameworks absent: `Darwin`, IOKit and the UI frameworks are present on macOS and absent on Linux, `Glibc` and the split Foundation modules the other way round — and throws `ImportError.undecidable` for any other module, which is the signal the extractor below reads as *undecidable*. `hostCompilerVersion` is the newest of 6.1 to 6.4 the building compiler satisfies, `hostArchitecture` `arm64` or `x86_64`. The type is not `Sendable`, so the extractor builds one per file.

### Discovery/IfConfig/InactiveRegionExtractor.swift

```swift
struct InactiveRegionExtractor: Sendable {
    let compilerVersion: VersionTuple
    init(compilerVersion: VersionTuple = HostBuildConfiguration.hostCompilerVersion)
    func extractInactiveRanges(from syntax: SourceFileSyntax) -> [Range<AbsolutePosition>]
    static func undecidableDeclarations(at errorPositions: [AbsolutePosition], among clauses: [IfConfigClauseSyntax]) -> Set<SyntaxIdentifier>?
}
```

Asks SwiftIfConfig for the configured regions of the file and returns the range of every clause that is not active — *inactive* ones and *unparsed* ones alike, the latter being the branches a `swift(…)` or `compiler(…)` check turns off. An `#if` whose condition cannot be decided — a `canImport` of a module in neither list, a malformed condition — keeps every one of its clauses, because SwiftIfConfig would otherwise take its `#else` for the active one; and should such an error not be traceable to a clause, the file keeps everything. `undecidableDeclarations` maps each error position to the `#if` whose clause condition holds it, `nil` when one maps to none. Dropping a real mutant is the error this code avoids.

### Discovery/IfConfig/InactiveRegionFilter.swift

```swift
struct InactiveRegionFilter: MutationExclusion {
    func ranges(in syntax: SourceFileSyntax) -> [Range<AbsolutePosition>]
}
```

A `MutationExclusion` whose ranges are the ones `InactiveRegionExtractor` returns. It keeps the default `applies(to:)`, so the shared `filter` removes any point whose `utf8Offset` falls inside a collected range, for every operator. `MutantDiscoveryStage.standardExclusions` applies it last, after the infinite-loop filter.

---

← [Discovery Pipeline](03-discovery-pipeline.md) | Next: [Schematization →](05-schematization.md)
