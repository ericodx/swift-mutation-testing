import Testing

@testable import SwiftMutationTesting

@Suite("SwapSwitchCaseBodies")
struct SwapSwitchCaseBodiesTests {
    private let op = SwapSwitchCaseBodies()

    private static let twoCases = """
        enum Mode { case fast, slow }
        func label(_ m: Mode) -> String {
            switch m {
            case .fast: return "F"
            case .slow: return "S"
            }
        }
        """

    @Test("Given a switch over an enum with two cases, when mutated, then the bodies are swapped")
    func twoCasesAreSwapped() {
        let source = makeParsedSource(Self.twoCases)

        let result = op.mutations(in: source)

        #expect(result.count == 1)
        #expect(result[0].originalText == "return \"F\"\n    case .slow: return \"S\"")
        #expect(result[0].mutatedText == "return \"S\"\n    case .slow: return \"F\"")
        #expect(result[0].replacement == .swapCaseBodies)
        #expect(result[0].description == "swap the bodies of case .fast and case .slow")
        #expect(result[0].operatorIdentifier == "SwapSwitchCaseBodies")
        #expect(result[0].line == 4)
        #expect(result[0].column == 17)
        let start = Self.twoCases.utf8.index(Self.twoCases.utf8.startIndex, offsetBy: result[0].utf8Offset)
        let end = Self.twoCases.utf8.index(start, offsetBy: result[0].originalText.utf8.count)
        #expect(String(Self.twoCases.utf8[start ..< end]) == result[0].originalText)
    }

    @Test("Given three cases, when mutated, then two mutants are produced, one per adjacent pair")
    func threeCasesGiveTwoPairs() {
        let source = makeParsedSource(
            "func f(_ m: Mode) -> Int { switch m { case .a: return 1\ncase .b: return 2\ncase .c: return 3 } }"
        )

        let result = op.mutations(in: source)

        #expect(
            result.map(\.description) == [
                "swap the bodies of case .a and case .b", "swap the bodies of case .b and case .c",
            ]
        )
        #expect(result[0].utf8Offset < result[1].utf8Offset)
    }

    @Test(
        "Given a case that binds, has a where, several patterns or a fallthrough, when mutated, then it is skipped",
        arguments: [
            "case .a(let x): return x\ncase .b: return 2\ncase .c: return 3",
            "case let .a(x): return x\ncase .b: return 2\ncase .c: return 3",
            "case .a where flag: return 1\ncase .b: return 2\ncase .c: return 3",
            "case .a, .d: return 1\ncase .b: return 2\ncase .c: return 3",
            "case .a: fallthrough\ncase .b: return 2\ncase .c: return 3",
        ]
    )
    func anIneligibleCaseTakesNoPart(cases: String) {
        let source = makeParsedSource("func f(_ m: Mode) -> Int { switch m { \(cases) } }")

        #expect(op.mutations(in: source).map(\.description) == ["swap the bodies of case .b and case .c"])
    }

    @Test("Given a default case, when mutated, then it does not take part")
    func defaultTakesNoPart() {
        let source = makeParsedSource(
            "func f(_ n: Int) -> Int { switch n { case 0: return 1\ncase 1: return 2\ndefault: return 3 } }"
        )

        #expect(op.mutations(in: source).map(\.description) == ["swap the bodies of case 0 and case 1"])
    }

    @Test("Given two cases with identical bodies, when mutated, then no mutant is produced")
    func identicalBodiesProduceNothing() {
        let source = makeParsedSource("func f(_ m: Mode) -> Int { switch m { case .a: return 1\ncase .b: return 1 } }")

        #expect(op.mutations(in: source).isEmpty)
    }

    @Test("Given an empty case body, when mutated, then no pair including it is produced")
    func anEmptyBodyTakesNoPart() {
        let source = makeParsedSource("func f(_ m: Mode) { switch m { case .a:\ncase .b: run()\ncase .c: stop() } }")

        #expect(op.mutations(in: source).map(\.description) == ["swap the bodies of case .b and case .c"])
    }

    @Test("Given a switch used as an expression, when mutated, then the expressions are swapped")
    func aSwitchExpressionIsSwapped() {
        let source = makeParsedSource(
            "func f(_ m: Mode) -> Int { let x = switch m { case .a: 1\ncase .b: 2 }; return x }"
        )

        let result = op.mutations(in: source)

        #expect(result.map(\.originalText) == ["1\ncase .b: 2"])
        #expect(result.map(\.mutatedText) == ["2\ncase .b: 1"])
    }

    @Test("Given nested switches, when mutated, then each switch is mutated independently")
    func nestedSwitchesAreIndependent() {
        let code = """
            func f(_ m: Mode, _ n: Mode) -> Int {
                switch m {
                case .a:
                    switch n { case .a: return 1
                    case .b: return 2 }
                case .b:
                    return 3
                }
            }
            """

        let result = op.mutations(in: makeParsedSource(code))

        #expect(result.count == 2)
        #expect(result.map(\.line) == [4, 4])
        #expect(result[0].originalText.hasPrefix("switch n {"))
        #expect(result[1].originalText == "return 1\n        case .b: return 2")
    }

    @Test("Given comments inside the bodies, when mutated, then each comment stays with its body")
    func commentsStayWithTheirBodies() {
        let code = """
            func f(_ m: Mode) {
                switch m {
                case .a:
                    start() // go
                    // then
                    log()
                case .b:
                    stop()
                }
            }
            """

        let result = op.mutations(in: makeParsedSource(code))

        #expect(result.count == 1)
        #expect(result[0].originalText == "start() // go\n        // then\n        log()\n    case .b:\n        stop()")
        #expect(result[0].mutatedText == "stop()\n    case .b:\n        start() // go\n        // then\n        log()")
    }

    @Test("Given the operator, when its metadata is read, then it is not loop-risky and describes itself")
    func theOperatorDescribesItself() {
        #expect(op.identifier == "SwapSwitchCaseBodies")
        #expect(op.summary == "Swap the bodies of two adjacent switch cases")
        #expect(op.explanation.contains("adjacent cases"))
        #expect(!op.isLoopRisky)
    }
}
