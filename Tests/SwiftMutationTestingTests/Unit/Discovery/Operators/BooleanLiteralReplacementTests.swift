import Testing

@testable import SwiftMutationTesting

@Suite("BooleanLiteralReplacement")
struct BooleanLiteralReplacementTests {
    private let op = BooleanLiteralReplacement()

    @Test("Given no boolean literals, when visited, then returns no mutations")
    func noBooleanLiterals() {
        let source = makeParsedSource("func f() { let x = 1 }")
        #expect(op.mutations(in: source).isEmpty)
    }

    @Test("Given true literal, when visited, then produces mutation to false")
    func trueMutatedToFalse() {
        let source = makeParsedSource("func f() { let x = true }")
        let result = op.mutations(in: source)
        #expect(result.count == 1)
        #expect(result[0].originalText == "true")
        #expect(result[0].mutatedText == "false")
        #expect(result[0].replacement == .booleanLiteral)
    }

    @Test("Given false literal, when visited, then produces mutation to true")
    func falseMutatedToTrue() {
        let source = makeParsedSource("func f() { let x = false }")
        let result = op.mutations(in: source)
        #expect(result.count == 1)
        #expect(result[0].originalText == "false")
        #expect(result[0].mutatedText == "true")
    }

    @Test("Given multiple boolean literals, when visited, then produces one mutation per literal")
    func multipleLiteralsProduceSeparateMutations() {
        let source = makeParsedSource("func f() { let a = true; let b = false }")
        let result = op.mutations(in: source)
        #expect(result.count == 2)
    }

    @Test("Given boolean literal, when visited, then mutation carries correct operator identifier")
    func mutationCarriesCorrectOperatorIdentifier() {
        let source = makeParsedSource("func f() { let x = true }")
        let result = op.mutations(in: source)
        #expect(result[0].operatorIdentifier == "BooleanLiteralReplacement")
    }

    @Test("Given an exhaustive switch over a tuple of booleans, when visited, then skips the literals in its patterns")
    func exhaustiveTupleSwitchPatternsAreSkipped() {
        let source = makeParsedSource(
            """
            func f(a: Bool, b: Bool) -> Int {
                switch (a, b) {
                case (true, true): return 0
                case (true, false): return 1
                case (false, true): return 2
                case (false, false): return 3
                }
            }
            """
        )
        #expect(op.mutations(in: source).isEmpty)
    }

    @Test(
        "Given an exhaustive switch over a boolean, when visited, then skips its patterns and keeps the literals in its bodies"
    )
    func exhaustiveBoolSwitchKeepsBodyLiterals() {
        let source = makeParsedSource(
            """
            func f(a: Bool) -> Bool {
                switch a {
                case true: return false
                case false: return true
                }
            }
            """
        )
        let result = op.mutations(in: source)
        #expect(result.count == 2)
        #expect(result.allSatisfy { $0.line == 3 || $0.line == 4 })
        #expect(result.map(\.originalText) == ["false", "true"])
    }

    @Test("Given an exhaustive switch whose patterns mix literals and wildcards, when visited, then skips the literals")
    func wildcardTuplePatternsAreSkipped() {
        let source = makeParsedSource(
            """
            func f(a: Bool, b: Bool, c: Bool) -> Int {
                switch (a, b, c) {
                case (false, true, false): return 0
                case (true, true, _): return 1
                case (false, true, true): return 2
                case (_, false, _): return 3
                }
            }
            """
        )
        #expect(op.mutations(in: source).isEmpty)
    }

    @Test(
        "Given a case pattern literal no other case covers, when visited, then it is skipped",
        arguments: [
            "func f(a: Bool, b: Bool) -> Int { switch (a, b) { case (true, true): return 0\ncase (true, false): return 1\n"
                + "case (false, _): return 2 } }",
            "func f(a: Bool?) -> Int { switch a { case true: return 0\ncase false: return 1\ncase nil: return 2 } }",
            "func f(a: Bool?) -> Int { switch a { case .some(false): return 0\ncase .some(true): return 1\ncase .none: return 2 } }",
            "func f(s: S) -> Int { switch s { case let (.element(i), .element(l), true), let (.separator(next: i), .element(l), false):"
                + " return i + l\ncase let (.element(i), _, false), let (.separator(next: i), _, true): return i } }",
            "func f(a: Bool, e: E) -> Int { switch (a, e) { case (true, .exclusive): return 0\ncase (true, .chooseFirst): return 1\n"
                + "case (false, _), (_, .chooseLast): return 2 } }",
        ]
    )
    func uncoveredCasePatternLiteralsAreSkipped(code: String) {
        let result = op.mutations(in: makeParsedSource(code))
        #expect(result.allSatisfy { $0.column < 20 }, "only a literal outside the patterns may remain: \(result)")
    }

    @Test(
        "Given a case pattern literal another case or a default covers, when visited, then it is mutated",
        arguments: [
            ("switch (a, b) { case (true, true): return 0\ndefault: return 1 }", 2),
            ("switch a { case true: return 0\n@unknown default: return 1 }", 1),
            ("switch (a, b) { case (true, true): return 0\ncase (_, _): return 1 }", 2),
            ("switch s { case .cond(returnsValue: true): return 0\ncase .expression, .cond: return 1 }", 1),
            ("switch s { case .cond(returnsValue: true): return 0\ncase let other: return 1 }", 1),
            ("switch (a, e) { case (true, .a): return 0\ncase (let x, .a): return 1\ncase (_, .b): return 2 }", 1),
            ("switch (a, e) { case (true, .a): return 0\ncase let (x, .a): return 1\ncase (_, .b): return 2 }", 1),
            ("switch a { case .some(true): return 0\ncase .some(_): return 1\ncase nil: return 2 }", 1),
            ("switch a { case true: return 0\ncase true: return 1\ncase false: return 2 }", 2),
            ("switch a { case true where flag: return 0\ncase true: return 1\ncase false: return 2 }", 1),
        ]
    )
    func coveredCasePatternLiteralsAreMutated(body: String, count: Int) {
        #expect(op.mutations(in: makeParsedSource("func f() -> Int { \(body) }")).count == count)
    }

    @Test(
        "Given the true of a while or repeat loop, when visited, then it is skipped",
        arguments: [
            "func f() { while true { step() } }",
            "func f() { repeat { step() } while true }",
        ]
    )
    func theTrueOfAnEndlessLoopIsSkipped(code: String) {
        #expect(op.mutations(in: makeParsedSource(code)).isEmpty)
    }

    @Test(
        "Given a literal in a loop condition that is not the bare true, when visited, then it is mutated",
        arguments: [
            "func f() { while false { step() } }",
            "func f() { repeat { step() } while false }",
            "func f(_ x: Bool) { while x == true { step() } }",
            "func f(_ x: Bool) { if true { step() } }",
        ]
    )
    func otherLoopLiteralsAreMutated(code: String) {
        #expect(op.mutations(in: makeParsedSource(code)).count == 1)
    }

    @Test("Given a boolean literal in a case's where clause, when visited, then mutates it")
    func whereClauseLiteralIsMutated() {
        let source = makeParsedSource(
            """
            func f(a: Bool, flag: Bool) -> Int {
                switch a {
                case true where flag == true: return 0
                case false: return 2
                }
            }
            """
        )
        let result = op.mutations(in: source)
        #expect(result.count == 1)
        #expect(result[0].line == 3)
        #expect(result[0].column > 20)
    }

    @Test("Given a pattern literal another case repeats, when visited, then it and its where clause mutate")
    func repeatedPatternWithWhereClauseIsMutated() {
        let source = makeParsedSource(
            """
            func f(a: Bool, flag: Bool) -> Int {
                switch a {
                case true where flag == true: return 0
                case true: return 1
                case false: return 2
                }
            }
            """
        )
        let result = op.mutations(in: source)
        #expect(result.count == 2)
        #expect(result.map(\.line) == [3, 3])
        #expect(result.map(\.originalText) == ["true", "true"])
        #expect(result[1].column > 20)
    }

    @Test("Given a boolean literal in an if case pattern, when visited, then mutates it")
    func ifCasePatternIsMutated() {
        let source = makeParsedSource("func f(a: Bool) { if case true = a { } }")
        #expect(op.mutations(in: source).count == 1)
    }
}
