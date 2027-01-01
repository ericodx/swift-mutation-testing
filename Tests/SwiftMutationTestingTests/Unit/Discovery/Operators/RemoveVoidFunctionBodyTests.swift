import Testing

@testable import SwiftMutationTesting

@Suite("RemoveVoidFunctionBody")
struct RemoveVoidFunctionBodyTests {
    private let op = RemoveVoidFunctionBody()

    @Test("Given a void function with several statements, when mutated, then one mutant empties the body")
    func severalStatementsBecomeOneMutant() {
        let code =
            "final class Store {\n    var items: [Int] = []\n    func reset() {\n"
            + "        items = []\n        items.reserveCapacity(4)\n    }\n}"
        let source = makeParsedSource(code)

        let result = op.mutations(in: source)

        #expect(result.count == 1)
        #expect(result[0].originalText == "items = []\n        items.reserveCapacity(4)")
        #expect(result[0].mutatedText == "")
        #expect(result[0].replacement == .removeStatement)
        #expect(result[0].description == "empty the body of reset()")
        #expect(result[0].operatorIdentifier == "RemoveVoidFunctionBody")
        #expect(result[0].line == 4)
        #expect(result[0].column == 9)
    }

    @Test("Given a void function with one call, when mutated, then a mutant is produced, unlike RemoveSideEffects")
    func aSingleCallIsAMutant() {
        let source = makeParsedSource("func save(_ x: Int) { persist(x) }")

        #expect(op.mutations(in: source).map(\.originalText) == ["persist(x)"])
        #expect(RemoveSideEffects().mutations(in: source).isEmpty)
    }

    @Test(
        "Given an explicit Void return, when mutated, then a mutant is produced",
        arguments: [
            "func f() -> Void { run() }", "func f() -> () { run() }",
            "func f() async throws -> Void { try await run() }",
        ]
    )
    func anExplicitVoidReturnIsMutated(code: String) {
        #expect(op.mutations(in: makeParsedSource(code)).count == 1)
    }

    @Test(
        "Given a function that returns a value or Never, when mutated, then no mutant is produced",
        arguments: [
            "func f() -> Int { 1 }", "func f() -> Never { fatalError() }", "func f() -> Void? { nil }",
            "func f() -> (Int, Int) { (1, 2) }", "func f<T>(_ t: T) -> T { t }",
        ]
    )
    func aReturningFunctionIsNotMutated(code: String) {
        #expect(op.mutations(in: makeParsedSource(code)).isEmpty)
    }

    @Test("Given an init, a deinit, accessors and a closure, when mutated, then no mutant is produced")
    func initDeinitAccessorsAndClosuresAreNotMutated() {
        let code = """
            final class C {
                var x = 0 { didSet { log() } willSet { log() } }
                var y: Int { get { x } set { x = newValue } }
                let run: () -> Void = { log() }
                init() { log() }
                deinit { log() }
            }
            """

        #expect(op.mutations(in: makeParsedSource(code)).isEmpty)
    }

    @Test(
        "Given discardableResult or rethrows, when mutated, then no mutant is produced",
        arguments: [
            "@discardableResult func f() { run() }",
            "func f(_ body: () throws -> Void) rethrows { try body() }",
        ]
    )
    func discardableResultAndRethrowsAreNotMutated(code: String) {
        #expect(op.mutations(in: makeParsedSource(code)).isEmpty)
    }

    @Test("Given an empty body, when mutated, then no mutant is produced")
    func anEmptyBodyIsNotMutated() {
        #expect(op.mutations(in: makeParsedSource("func f() {}\nfunc g() {\n    \n}")).isEmpty)
    }

    @Test("Given a nested function, when mutated, then both the inner and the outer produce a mutant")
    func nestedFunctionsEachProduceAMutant() {
        let source = makeParsedSource("func outer() {\n    func inner() { a() }\n    inner()\n}")

        let result = op.mutations(in: source)

        #expect(result.map(\.description) == ["empty the body of outer()", "empty the body of inner()"])
        #expect(result[0].originalText == "func inner() { a() }\n    inner()")
        #expect(result[1].originalText == "a()")
    }

    @Test("Given comments around and between statements, when mutated, then the span keeps only the inner ones")
    func theSpanIsTheExactTextOfTheStatements() {
        let code = "func f() {\n    // before\n    a()\n    // between\n    b() // after\n    // trailing line\n}"
        let source = makeParsedSource(code)

        let result = op.mutations(in: source)

        let span = "a()\n    // between\n    b()"
        #expect(result.map(\.originalText) == [span])
        let start = code.utf8.index(code.utf8.startIndex, offsetBy: result[0].utf8Offset)
        let end = code.utf8.index(start, offsetBy: span.utf8.count)
        #expect(String(code.utf8[start ..< end]) == span)
    }

    @Test("Given a throwing function and one with a where clause, when mutated, then both produce a mutant")
    func throwingAndGenericFunctionsAreMutated() {
        let code = "func f() throws { try a() }\nfunc g<T>(_ t: T) where T: Equatable { use(t) }"

        #expect(
            op.mutations(in: makeParsedSource(code)).map(\.description) == [
                "empty the body of f()", "empty the body of g()",
            ])
    }

    @Test("Given the operator, when its metadata is read, then it is not loop-risky and describes itself")
    func theOperatorDescribesItself() {
        #expect(op.identifier == "RemoveVoidFunctionBody")
        #expect(op.summary == "Remove the body of a Void function")
        #expect(op.explanation.contains("observes what the function does"))
        #expect(!op.isLoopRisky)
    }
}
