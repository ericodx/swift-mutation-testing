import SwiftSyntax
import Testing

@testable import SwiftMutationTesting

@Suite("SuppressionFilter")
struct SuppressionFilterTests {
    private let filter = SuppressionFilter()
    private let extractor = SuppressionAnnotationExtractor()
    private let op = BooleanLiteralReplacement()
    private let both: [any MutationOperator] = [BooleanLiteralReplacement(), RelationalOperatorReplacement()]

    @Test("Given no suppressed ranges, when filtered, then returns all mutations")
    func noRangesReturnAllMutations() {
        let source = makeParsedSource("func f() { let x = true }")
        let mutations = op.mutations(in: source)
        let result = filter.filter(mutations, excluding: [] as [SuppressedRange])
        #expect(result.count == mutations.count)
    }

    @Test("Given a range for every operator, when filtered, then every mutation inside it is removed")
    func aRangeForEveryOperatorRemovesEveryMutation() {
        let source = makeParsedSource("func f(a: Int, b: Int) -> Bool { a < b && true }")
        let mutations = both.flatMap { $0.mutations(in: source) }
        let range = SuppressedRange(range: source.syntax.position ..< source.syntax.endPosition, operators: nil)

        #expect(filter.filter(mutations, excluding: [range]).isEmpty)
    }

    @Test("Given a range for one operator, when filtered, then only that operator's mutations inside it are removed")
    func aRangeForOneOperatorRemovesOnlyItsMutations() {
        let source = makeParsedSource("func f(a: Int, b: Int) -> Bool { a < b && true }")
        let mutations = both.flatMap { $0.mutations(in: source) }
        let range = SuppressedRange(
            range: source.syntax.position ..< source.syntax.endPosition, operators: ["BooleanLiteralReplacement"]
        )

        let result = filter.filter(mutations, excluding: [range])

        #expect(!result.isEmpty)
        #expect(result.allSatisfy { $0.operatorIdentifier == "RelationalOperatorReplacement" })
    }

    @Test("Given a mutation outside a range for its operator, when filtered, then it is kept")
    func aMutationOutsideTheRangeIsKept() {
        let source = makeParsedSource("func f() -> Bool { true }")
        let mutations = op.mutations(in: source)
        let prefix = AbsolutePosition(utf8Offset: 0) ..< AbsolutePosition(utf8Offset: 4)
        let range = SuppressedRange(range: prefix, operators: ["BooleanLiteralReplacement"])

        #expect(filter.filter(mutations, excluding: [range]).count == mutations.count)
    }

    @Test("Given a source, when filtered through the stage's entry point, then the named operators are honoured")
    func theStageEntryPointFiltersByOperator() {
        let source = makeParsedSource(
            """
            // swift-mutation-testing:disable BooleanLiteralReplacement
            func f(a: Int, b: Int) -> Bool { a < b && true }
            """
        )
        let mutations = both.flatMap { $0.mutations(in: source) }

        let result = filter.filter(mutations, in: source)

        #expect(!result.isEmpty)
        #expect(result.allSatisfy { $0.operatorIdentifier == "RelationalOperatorReplacement" })
    }

    @Test("Given annotated function with mutation, when filtered, then returns no mutations")
    func annotatedFunctionYieldsNoMutations() {
        let source = makeParsedSource("@SwiftMutationTestingDisabled func f() { let x = true }")
        let mutations = op.mutations(in: source)
        let ranges = extractor.extractSuppressedRanges(from: source.syntax)
        let result = filter.filter(mutations, excluding: ranges)
        #expect(result.isEmpty)
    }

    @Test("Given mixed code, when filtered, then returns only mutations outside suppressed scope")
    func mixedCodeReturnsMutationsOutsideSuppressionOnly() {
        let code = """
            @SwiftMutationTestingDisabled func suppressed() { let x = true }
            func active() { let y = false }
            """
        let source = makeParsedSource(code)
        let mutations = op.mutations(in: source)
        let ranges = extractor.extractSuppressedRanges(from: source.syntax)
        let result = filter.filter(mutations, excluding: ranges)
        #expect(result.count == 1)
        #expect(result[0].originalText == "false")
    }

    @Test("Given annotated type containing method, when filtered, then all mutations inside type are removed")
    func annotatedTypeRemovesAllInnerMutations() {
        let code = """
            @SwiftMutationTestingDisabled struct S {
                func a() { let x = true }
                func b() { let y = false }
            }
            """
        let source = makeParsedSource(code)
        let mutations = op.mutations(in: source)
        let ranges = extractor.extractSuppressedRanges(from: source.syntax)
        let result = filter.filter(mutations, excluding: ranges)
        #expect(result.isEmpty)
    }

    @Test("Given annotated method inside non-annotated type, when filtered, then removes only that method's mutations")
    func annotatedMethodInsideTypeRemovesOnlyThatMethod() {
        let code = """
            struct S {
                @SwiftMutationTestingDisabled func suppressed() { let x = true }
                func active() { let y = false }
            }
            """
        let source = makeParsedSource(code)
        let mutations = op.mutations(in: source)
        let ranges = extractor.extractSuppressedRanges(from: source.syntax)
        let result = filter.filter(mutations, excluding: ranges)
        #expect(result.count == 1)
        #expect(result[0].originalText == "false")
    }
}
