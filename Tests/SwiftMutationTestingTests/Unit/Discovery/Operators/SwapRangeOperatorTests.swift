import Testing

@testable import SwiftMutationTesting

@Suite("SwapRangeOperator")
struct SwapRangeOperatorTests {
    private let op = SwapRangeOperator()

    @Test("Given a closed range in a for loop, when mutated, then it becomes a half-open range")
    func aClosedRangeBecomesHalfOpen() {
        let source = makeParsedSource("func f(_ n: Int) { for i in 1...n { _ = i } }")

        let result = op.mutations(in: source)

        #expect(result.count == 1)
        #expect(result[0].originalText == "...")
        #expect(result[0].mutatedText == "..<")
        #expect(result[0].replacement == .binaryOperator)
        #expect(result[0].description == "... → ..<")
        #expect(result[0].operatorIdentifier == "SwapRangeOperator")
    }

    @Test("Given a half-open range, when mutated, then it becomes a closed range")
    func aHalfOpenRangeBecomesClosed() {
        let source = makeParsedSource("func f(_ n: Int) { for i in 0..<n { _ = i } }")

        let result = op.mutations(in: source)

        #expect(result.map(\.originalText) == ["..<"])
        #expect(result.map(\.mutatedText) == ["..."])
        #expect(result[0].description == "..< → ...")
    }

    @Test("Given a range used as a subscript, when mutated, then the operator is swapped")
    func aSubscriptRangeIsSwapped() {
        let source = makeParsedSource("func f(_ xs: [Int]) -> ArraySlice<Int> { xs[1...3] }")

        let result = op.mutations(in: source)

        #expect(result.map(\.mutatedText) == ["..<"])
        #expect(result[0].utf8Offset == "func f(_ xs: [Int]) -> ArraySlice<Int> { xs[1".utf8.count)
        #expect(result[0].column == "func f(_ xs: [Int]) -> ArraySlice<Int> { xs[1".count + 1)
    }

    @Test("Given a range in a switch case pattern, when mutated, then the operator is swapped")
    func aCasePatternRangeIsSwapped() {
        let source = makeParsedSource(
            "func f(_ s: Int) -> String { switch s { case 90...100: return \"A\"\n"
                + "case 0..<90: return \"B\"\ndefault: return \"?\" } }"
        )

        let result = op.mutations(in: source)

        #expect(result.map(\.originalText) == ["...", "..<"])
        #expect(result.map(\.line) == [1, 2])
    }

    @Test(
        "Given a partial range, when mutated, then no mutant is produced",
        arguments: [
            "func f(_ xs: [Int]) -> ArraySlice<Int> { xs[1...] }",
            "func f(_ xs: [Int]) -> ArraySlice<Int> { xs[...5] }",
            "func f(_ xs: [Int]) -> ArraySlice<Int> { xs[..<5] }",
            "func f(_ xs: Int...) -> Int { xs.count }",
            "func f(_ xs: [Int]) -> ArraySlice<Int> { xs[...] }",
            "func f(_ xs: [Int]) -> ArraySlice<Int> { xs[(...)] }",
        ]
    )
    func aPartialRangeProducesNothing(code: String) {
        #expect(op.mutations(in: makeParsedSource(code)).isEmpty)
    }

    @Test("Given two ranges on one line, when mutated, then each produces its own mutant with distinct columns")
    func twoRangesOnOneLineAreTwoMutants() {
        let source = makeParsedSource("func f(_ n: Int) -> Int { (1...n).count + (0..<n).count }")

        let result = op.mutations(in: source)

        #expect(result.map(\.originalText) == ["...", "..<"])
        #expect(result.map(\.line) == [1, 1])
        #expect(result[0].column < result[1].column)
        #expect(result[0].utf8Offset < result[1].utf8Offset)
    }

    @Test("Given string and Character ranges, when mutated, then they are mutated like numeric ones")
    func stringAndCharacterRangesAreMutated() {
        let source = makeParsedSource(
            "func f() -> Bool { let letters = \"a\"...\"z\"; let c: Character = \"m\"; "
                + "return (\"a\"..<\"n\").contains(c) && letters.contains(\"q\") }"
        )

        let result = op.mutations(in: source)

        #expect(result.map(\.mutatedText) == ["..<", "..."])
    }

    @Test("Given a range inside an inactive #if region, when discovered through the stage, then it is dropped")
    func aRangeInAnInactiveRegionIsDropped() async {
        let stage = MutantDiscoveryStage(operators: [SwapRangeOperator()])
        let code = """
            #if os(Windows)
            func windows(_ n: Int) { for i in 0...n { _ = i } }
            #else
            func other(_ n: Int) { for i in 0..<n { _ = i } }
            #endif
            """

        let result = await stage.run(sources: [makeParsedSource(code, path: "a.swift")])

        #expect(result.map(\.originalText) == ["..<"])
    }

    @Test("Given the operator, when its metadata is read, then it is not loop-risky and describes itself")
    func theOperatorDescribesItself() {
        #expect(op.identifier == "SwapRangeOperator")
        #expect(op.summary == "Swap closed and half-open ranges")
        #expect(op.explanation.contains("last element of the range"))
        #expect(!op.isLoopRisky)
    }
}
