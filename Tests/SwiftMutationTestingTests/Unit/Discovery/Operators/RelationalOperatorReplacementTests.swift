import Testing

@testable import SwiftMutationTesting

@Suite("RelationalOperatorReplacement")
struct RelationalOperatorReplacementTests {
    private let op = RelationalOperatorReplacement()

    @Test("Given no relational operators, when visited, then returns no mutations")
    func noRelationalOperators() {
        let source = makeParsedSource("func f() { let x = 1 + 2 }")
        #expect(op.mutations(in: source).isEmpty)
    }

    @Test("Given == operator, when visited, then produces one mutation to !=")
    func equalityProducesOneReplacement() {
        let source = makeParsedSource("func f() { if a == b {} }")
        let result = op.mutations(in: source)
        #expect(result.count == 1)
        #expect(result[0].originalText == "==")
        #expect(result[0].mutatedText == "!=")
        #expect(result[0].replacement == .binaryOperator)
    }

    @Test("Given != operator, when visited, then produces one mutation to ==")
    func inequalityProducesOneReplacement() {
        let source = makeParsedSource("func f() { if a != b {} }")
        let result = op.mutations(in: source)
        #expect(result.count == 1)
        #expect(result[0].originalText == "!=")
        #expect(result[0].mutatedText == "==")
    }

    @Test("Given > operator, when visited, then produces two mutations")
    func greaterThanProducesTwoReplacements() {
        let source = makeParsedSource("func f() { if a > b {} }")
        let result = op.mutations(in: source)
        #expect(result.count == 2)
        let mutated = Set(result.map(\.mutatedText))
        #expect(mutated == [">=", "<"])
    }

    @Test("Given >= operator, when visited, then produces two mutations")
    func greaterThanOrEqualProducesTwoReplacements() {
        let source = makeParsedSource("func f() { if a >= b {} }")
        let result = op.mutations(in: source)
        #expect(result.count == 2)
        let mutated = Set(result.map(\.mutatedText))
        #expect(mutated == [">", "<="])
    }

    @Test("Given < operator, when visited, then produces two mutations")
    func lessThanProducesTwoReplacements() {
        let source = makeParsedSource("func f() { if a < b {} }")
        let result = op.mutations(in: source)
        #expect(result.count == 2)
        let mutated = Set(result.map(\.mutatedText))
        #expect(mutated == ["<=", ">"])
    }

    @Test("Given multiple relational operators, when visited, then produces mutations for each")
    func multipleOperatorsProduceMutationsForEach() {
        let source = makeParsedSource("func f() { if a == b && c != d {} }")
        let result = op.mutations(in: source)
        #expect(result.count == 2)
    }

    @Test("Given relational operator, when visited, then mutation carries correct operator identifier")
    func mutationCarriesCorrectOperatorIdentifier() {
        let source = makeParsedSource("func f() { if a == b {} }")
        let result = op.mutations(in: source)
        #expect(result[0].operatorIdentifier == "RelationalOperatorReplacement")
    }

    @Test(
        "Given the operator is the name of an operator declaration, when visited, then it is not mutated",
        arguments: [
            "extension P { public static func < (lhs: P, rhs: P) -> Bool { lhs.v < rhs.v } }",
            "extension P { static func == (lhs: P, rhs: P) -> Bool { lhs.v == rhs.v } }",
            "func >= (lhs: P, rhs: P) -> Bool { lhs.v >= rhs.v }",
        ]
    )
    func anOperatorDeclarationNameIsNotMutated(code: String) {
        let result = op.mutations(in: makeParsedSource(code))
        #expect(result.allSatisfy { $0.column > 40 }, "only the operator in the body is mutated: \(result)")
        #expect(!result.isEmpty)
    }

    @Test(
        "Given == in a same-type requirement of a where clause, when visited, then it is not mutated",
        arguments: [
            "extension Array where Element == Int { func f() {} }",
            "extension Collection where Self == SubSequence { func f() {} }",
            "func f<S: Sequence>(_ s: S) where S.Element == Int? {}",
            "struct Box<T> where T: Equatable { func f<U>(_ u: U) where U == T {} }",
        ]
    )
    func aSameTypeRequirementIsNotMutated(code: String) {
        #expect(op.mutations(in: makeParsedSource(code)).isEmpty)
    }

    @Test("Given a conformance requirement next to a comparison, when visited, then only the comparison is mutated")
    func aComparisonInsideAConstrainedExtensionIsStillMutated() {
        let source = makeParsedSource("extension Array where Element == Int { var ok: Bool { count == 1 } }")

        let result = op.mutations(in: source)

        #expect(result.count == 1)
        #expect(result[0].originalText == "==")
        #expect(result[0].column > 50)
    }
}
