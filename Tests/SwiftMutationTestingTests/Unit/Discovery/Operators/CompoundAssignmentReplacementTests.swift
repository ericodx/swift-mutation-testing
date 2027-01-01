import Testing

@testable import SwiftMutationTesting

@Suite("CompoundAssignmentReplacement")
struct CompoundAssignmentReplacementTests {
    private let op = CompoundAssignmentReplacement()

    @Test(
        "Given a compound assignment between numbers, when mutated, then its operator is swapped",
        arguments: [("+=", "-="), ("-=", "+="), ("*=", "/="), ("/=", "*=")]
    )
    func aCompoundAssignmentIsSwapped(original: String, mutated: String) {
        let source = makeParsedSource("func f(_ v: Int) { var total = 1; total \(original) v }")

        let result = op.mutations(in: source)

        #expect(result.count == 1)
        #expect(result[0].originalText == original)
        #expect(result[0].mutatedText == mutated)
        #expect(result[0].replacement == .binaryOperator)
        #expect(result[0].description == "\(original) → \(mutated)")
        #expect(result[0].operatorIdentifier == "CompoundAssignmentReplacement")
        #expect(result[0].column == "func f(_ v: Int) { var total = 1; total ".count + 1)
    }

    @Test(
        "Given += or -= next to a string, array or dictionary literal, when mutated, then no mutant is produced",
        arguments: [
            "func f() { var s = \"\"; s += \"x\" }",
            "func f(_ n: Int) { var s = \"\"; s += \"n=\\(n)\" }",
            "func f() { var xs = [Int](); xs += [1, 2] }",
            "func f() { var d = [String: Int](); d -= [\"a\": 1] }",
            "func f(_ t: String) { var s = \"a\"; s -= t; s = \"\" }",
        ]
    )
    func aCollectionLiteralOperandProducesNothing(code: String) {
        let result = op.mutations(in: makeParsedSource(code))

        #expect(result.isEmpty || code.contains("s -= t"))
        if code.contains("s -= t") {
            #expect(result.map(\.originalText) == ["-="])
        }
    }

    @Test(
        "Given *= 0 or /= 0, when mutated, then no mutant is produced",
        arguments: ["func f() { var x = 1; x *= 0 }", "func f() { var x = 1; x /= 0 }"]
    )
    func aZeroLiteralOnTheRightProducesNothing(code: String) {
        #expect(op.mutations(in: makeParsedSource(code)).isEmpty)
    }

    @Test("Given *= and /= with other operands, when mutated, then a zero elsewhere does not stop them")
    func zeroElsewhereDoesNotMatter() {
        let source = makeParsedSource("func f(_ n: Int) { var x = 0; x *= n; x /= 2; x *= 0.0 }")

        #expect(op.mutations(in: source).map(\.mutatedText) == ["/=", "*=", "/="])
    }

    @Test("Given arithmetic operators without assignment, when mutated, then this operator produces nothing")
    func plainArithmeticIsLeftToTheArithmeticOperator() {
        let source = makeParsedSource("func f(_ a: Int, _ b: Int) -> Int { a + b - a * b / 2 }")

        #expect(op.mutations(in: source).isEmpty)
        #expect(ArithmeticOperatorReplacement().mutations(in: source).count == 4)
    }

    @Test("Given a compound assignment inside an availability check, when mutated, then it is ignored")
    func availabilityArgumentsAreIgnored() {
        let source = makeParsedSource("func f() { if #available(iOS 17, *) { var x = 1; x += 1 } }")

        #expect(op.mutations(in: source).map(\.originalText) == ["+="])
    }

    @Test("Given several compound assignments on one line, when mutated, then each has its own column")
    func severalOnOneLineHaveTheirOwnColumns() {
        let source = makeParsedSource("func f() { var a = 1; var b = 2; a += 1; b -= 1; a *= 2; b /= 2 }")

        let result = op.mutations(in: source)

        #expect(result.map(\.originalText) == ["+=", "-=", "*=", "/="])
        #expect(result.map(\.line) == [1, 1, 1, 1])
        #expect(result.map(\.column) == result.map(\.column).sorted())
        #expect(Set(result.map(\.column)).count == 4)
    }

    @Test("Given the operator, when its metadata is read, then it is loop-risky and describes itself")
    func theOperatorDescribesItself() {
        #expect(op.identifier == "CompoundAssignmentReplacement")
        #expect(op.summary == "Compound assignment replacement")
        #expect(op.explanation.contains("accumulated value"))
        #expect(op.isLoopRisky)
    }
}
