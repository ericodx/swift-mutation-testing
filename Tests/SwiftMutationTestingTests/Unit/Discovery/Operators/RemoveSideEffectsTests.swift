import Testing

@testable import SwiftMutationTesting

@Suite("RemoveSideEffects")
struct RemoveSideEffectsTests {
    private let op = RemoveSideEffects()

    @Test("Given no function calls, when visited, then returns no mutations")
    func noFunctionCalls() {
        let source = makeParsedSource("func f() { let x = 1 }")
        #expect(op.mutations(in: source).isEmpty)
    }

    @Test("Given a standalone call among others, when visited, then produces one mutation")
    func standaloneFunctionCallProducesOneMutation() {
        let source = makeParsedSource("func f() { foo(); other() }")
        let result = op.mutations(in: source)
        #expect(result.count == 2)
        #expect(result[0].replacement == .removeStatement)
        #expect(result[0].mutatedText == "")
    }

    @Test("Given print call, when visited, then produces no mutation")
    func printCallIsIgnored() {
        let source = makeParsedSource(#"func f() { print("hello") }"#)
        #expect(op.mutations(in: source).isEmpty)
    }

    @Test("Given assert call, when visited, then produces no mutation")
    func assertCallIsIgnored() {
        let source = makeParsedSource("func f() { assert(x > 0) }")
        #expect(op.mutations(in: source).isEmpty)
    }

    @Test("Given fatalError call, when visited, then produces no mutation")
    func fatalErrorCallIsIgnored() {
        let source = makeParsedSource(#"func f() { fatalError("oops") }"#)
        #expect(op.mutations(in: source).isEmpty)
    }

    @Test("Given assignment with function call, when visited, then produces no mutation")
    func assignedFunctionCallIsIgnored() {
        let source = makeParsedSource("func f() { let x = foo() }")
        #expect(op.mutations(in: source).isEmpty)
    }

    @Test("Given multiple side-effectful calls, when visited, then produces one mutation per call")
    func multipleSideEffectCallsProduceSeparateMutations() {
        let source = makeParsedSource("func f() { bar(); baz() }")
        let result = op.mutations(in: source)
        #expect(result.count == 2)
    }

    @Test("Given side effect call, when visited, then mutation carries correct operator identifier")
    func mutationCarriesCorrectOperatorIdentifier() {
        let source = makeParsedSource("func f() { notify(); other() }")
        let result = op.mutations(in: source)
        #expect(result[0].operatorIdentifier == "RemoveSideEffects")
    }

    // MARK: - Removing the whole body

    @Test(
        "Given the call is the only statement of a body, when visited, then no mutation is produced",
        arguments: [
            "func f() { foo() }",
            "func f() -> Int { compute() }",
            "init() { setUp() }",
            "deinit { tearDown() }",
            "var x: Int { compute() }",
            "var y: Int { get { compute() } }",
            #"func f() -> [String] { digest.map { String(format: "%02x", $0) } }"#,
            "func f() { list.forEach { handle($0) } }",
            "func f(_ n: Int) { switch n { case 1: foo()\ndefault: bar() } }",
            "func f(_ n: Int) { switch n { case 1: bar()\ndefault: foo() } }",
        ]
    )
    func soleStatementOfABodyIsNotRemoved(code: String) {
        let removed = op.mutations(in: makeParsedSource(code)).map(\.description)
        #expect(removed.isEmpty)
    }

    @Test(
        "Given the call is the only statement of a control-flow block, when visited, then it is still removed",
        arguments: [
            "func f() { if cond { foo() }\nbar() }",
            "func f() { for x in xs { foo(x) }\nbar() }",
            "func f() { while cond { foo() }\nbar() }",
            "func f() { do { foo() }\nbar() }",
        ]
    )
    func soleStatementOfAControlFlowBlockIsStillRemoved(code: String) {
        let names = op.mutations(in: makeParsedSource(code)).map(\.description)
        #expect(names.contains { $0.hasPrefix("remove foo") })
    }

    @Test(
        "Given an initializer delegation, when visited, then it is never removed while the calls around it still are",
        arguments: [
            "class A: B { override init() { super.init(); foo() } }",
            "struct S { init() { self.init(x: 1); foo() } }",
        ]
    )
    func initializerDelegationIsNeverRemoved(code: String) {
        let removed = op.mutations(in: makeParsedSource(code)).map(\.description)
        #expect(removed.contains { $0.hasPrefix("remove foo") })
        #expect(!removed.contains { $0.contains(".init") })
    }

    @Test("Given a call that is the only statement in the file, when mutated, then it can still be removed")
    func aCallAloneAtTopLevelIsStillRemovable() {
        let source = makeParsedSource("notify()\n")

        let mutations = RemoveSideEffects().mutations(in: source)

        #expect(mutations.map(\.description) == ["remove notify()"])
    }

    @Test("Given a call with a comment above it, when mutated, then the point is the call and not the comment")
    func aCallIsReportedWhereItStartsNotWhereItsTriviaDoes() {
        let code = """
            func f() {
                // why we notify
                notify()
                other()
            }
            """
        let source = makeParsedSource(code)

        let mutation = RemoveSideEffects().mutations(in: source)[0]

        #expect((mutation.line, mutation.column) == (3, 5))
        let offset = code.utf8.index(code.utf8.startIndex, offsetBy: mutation.utf8Offset)

        #expect(offset == code.range(of: "notify()")?.lowerBound)
    }

    @Test("Given an excluded name, when discovered, then calls to it are not removed")
    func anExcludedNameKeepsItsCalls() {
        let source = makeParsedSource("func f() { track(1); analytics.track(2); other() }")

        let removed = RemoveSideEffects(excludedCalls: ["track"]).mutations(in: source).map(\.description)

        #expect(removed == ["remove other()"])
    }

    @Test("Given the name log, when the call is logger.log, then it is excluded, and catalog is not")
    func aNameMatchesTheLastComponentOfTheCallee() {
        let code = """
            func f() {
                log("a")
                logger.log("b")
                self.log("c")
                catalog()
                logger.logAll()
            }
            """

        let removed = RemoveSideEffects(excludedCalls: ["log"]).mutations(in: makeParsedSource(code)).map(\.description)

        #expect(removed == ["remove catalog()", "remove logger.logAll()"])
    }

    @Test("Given a dotted name, when the callee has another prefix, then it is not excluded")
    func aDottedNameMatchesTheWholeCallee() {
        let code = """
            func f() {
                Logger.log("a")
                Analytics.log("b")
                App.Logger.log("c")
                log("d")
            }
            """

        let removed = RemoveSideEffects(excludedCalls: ["Logger.log"]).mutations(in: makeParsedSource(code))
            .map(\.description)

        #expect(removed == ["remove Analytics.log()", "remove log()"])
    }

    @Test("Given user names, when discovered, then print stays excluded by the built-in list")
    func theBuiltInListIsKept() {
        let source = makeParsedSource(#"func f() { print("x"); fatalError("y"); log("z"); other() }"#)

        let removed = RemoveSideEffects(excludedCalls: ["log"]).mutations(in: source).map(\.description)

        #expect(removed == ["remove other()"])
    }

    @Test("Given no names, when discovered, then the mutants equal those of the operator with no options")
    func noNamesChangeNothing() {
        let source = makeParsedSource("func f() { log(1); logger.log(2); catalog(); print(3) }")

        let configured = OperatorRegistry.operators(named: ["RemoveSideEffects"]).flatMap { $0.mutations(in: source) }

        #expect(configured.map(\.description) == ["remove log()", "remove logger.log()", "remove catalog()"])
        #expect(configured.map(\.description) == RemoveSideEffects().mutations(in: source).map(\.description))
    }
}
