import Testing

@testable import SwiftMutationTesting

@Suite("MutantIndexingStage")
struct MutantIndexingStageTests {
    private let stage = MutantIndexingStage()

    @Test("Given empty mutation points, when run, then returns empty")
    func emptyMutationPointsReturnsEmpty() {
        let source = makeParsedSource("func f() { let x = 1 }", path: "a.swift")
        let result = stage.run(mutationPoints: [], sources: [source], projectPath: "/tmp")
        #expect(result.isEmpty)
    }

    @Test("Given mutation in function body, when run, then isSchematizable is true")
    func mutationInFunctionBodyIsSchematizable() {
        let source = makeParsedSource("func f() { let x = true }", path: "a.swift")
        let points = BooleanLiteralReplacement().mutations(in: source)
        let result = stage.run(mutationPoints: points, sources: [source], projectPath: "/tmp")
        #expect(result.allSatisfy { $0.isSchematizable })
    }

    @Test("Given a mutation in a while condition and one in its body, when run, then only the first is flagged")
    func aMutationInAWhileConditionIsFlagged() {
        let source = makeParsedSource("func f(_ n: Int) { var i = 0; while i < n { i = i + 1 } }", path: "a.swift")
        let relational = RelationalOperatorReplacement().mutations(in: source)
        let points = relational + ArithmeticOperatorReplacement().mutations(in: source)
        let result = stage.run(mutationPoints: points, sources: [source], projectPath: "/tmp")
        let flagged = result.filter(\.isInLoopCondition)
        let unflagged = result.filter { !$0.isInLoopCondition }
        #expect(!flagged.isEmpty)
        #expect(flagged.allSatisfy { $0.mutation.operatorIdentifier == "RelationalOperatorReplacement" })
        #expect(unflagged.contains { $0.mutation.operatorIdentifier == "ArithmeticOperatorReplacement" })
        let descriptors = result.map { $0.toDescriptor(mutatedContent: nil, sourceContentHash: "h") }
        #expect(result.map(\.isInLoopCondition) == descriptors.map(\.isInLoopCondition))
    }

    @Test("Given mutations in a function body, when run, then each carries the body's start and the descriptor too")
    func aMutationInAFunctionBodyCarriesTheBodyStart() {
        let source = makeParsedSource("let a = true\nfunc f() -> Bool { true }", path: "a.swift")
        let points = BooleanLiteralReplacement().mutations(in: source)
        let result = stage.run(mutationPoints: points, sources: [source], projectPath: "/tmp")
        #expect(result.map(\.functionBodyStart) == [nil, 30])
        let descriptors = result.map { $0.toDescriptor(mutatedContent: nil, sourceContentHash: "h") }
        #expect(descriptors.map(\.functionBodyStart) == [nil, 30])
    }

    @Test("Given mutations in property bodies, when indexed, then each shares its body's original UTF-8 site")
    func propertyBodySites() async throws {
        let source = makeParsedSource(PropertyBodyFixture.code)
        let sites = try PropertyBodyFixture.sites()
        let discovery = MutantDiscoveryStage(
            operators: [RelationalOperatorReplacement(), LogicalOperatorReplacement(), SwapTernary()]
        )
        let points = await discovery.run(sources: [source])

        let result = stage.run(mutationPoints: points, sources: [source], projectPath: "/tmp")

        let originals = [
            ">=", ">=", "&&", "<", "<",
            ">", ">", "value == self.limit ? .accept : .reject", "==",
            "&&",
        ]
        let expected: [Int?] = [
            sites.getter, sites.getter, sites.getter, sites.getter, sites.getter,
            sites.stored, sites.stored, sites.stored, sites.stored,
            sites.returned,
        ]
        #expect(result.map(\.mutation.originalText) == originals)
        #expect(result.allSatisfy { $0.isSchematizable })
        #expect(result.map(\.functionBodyStart) == expected)
        let descriptors = result.map { $0.toDescriptor(mutatedContent: nil, sourceContentHash: "h") }
        #expect(descriptors.map(\.functionBodyStart) == expected)
    }

    @Test("Given a getter explicitly returning a closure, when indexed, then the inner mutation uses the closure site")
    func returnedClosureUsesInnermostSite() {
        let prefix = "struct S { var check: () -> Bool "
        let body = "{ let flag = true; return { [flag] in "
        let source = makeParsedSource(prefix + body + "return flag && false } } }")
        let points = BooleanLiteralReplacement().mutations(in: source)
        let result = stage.run(mutationPoints: points, sources: [source], projectPath: "/tmp")

        #expect(result.map(\.isSchematizable) == [true, true])
        #expect(result.map(\.functionBodyStart) == [prefix.utf8.count, (prefix + body).utf8.count])
    }

    @Test(
        "Given an implicit return or capture, when indexed, then it cannot inherit the getter's site",
        arguments: PropertyBodyFixture.returnedClosures
    )
    func excludedClosurePartHasNoGetterSite(closure: String) {
        let source = makeParsedSource(PropertyBodyFixture.getter(returning: closure))
        let points = BooleanLiteralReplacement().mutations(in: source)
        let result = stage.run(mutationPoints: points, sources: [source], projectPath: "/tmp")

        #expect(result.map(\.isSchematizable) == [true, false])
        #expect(result.map(\.functionBodyStart) == ["struct S { var check: () -> Bool ".utf8.count, nil])
    }

    @Test("Given mutations in a capture and its closure, when indexed, then only the body gets a site")
    func captureExpressionHasNoSite() {
        let header = "struct S { let check = { [flag = true] in "
        let source = makeParsedSource(header + "return flag && false } }")
        let points = BooleanLiteralReplacement().mutations(in: source)
        let result = stage.run(mutationPoints: points, sources: [source], projectPath: "/tmp")

        #expect(result.map(\.isSchematizable) == [false, true])
        #expect(result.map(\.functionBodyStart) == [nil, header.utf8.count])
    }

    @Test("Given mutation at file scope, when run, then isSchematizable is false")
    func mutationAtFileScopeIsNotSchematizable() {
        let source = makeParsedSource("let x = true", path: "a.swift")
        let points = BooleanLiteralReplacement().mutations(in: source)
        let result = stage.run(mutationPoints: points, sources: [source], projectPath: "/tmp")
        #expect(result.allSatisfy { !$0.isSchematizable })
    }

    @Test("Given mutation points, when run, then indices are zero-based and sequential")
    func indicesAreZeroBasedAndSequential() {
        let source = makeParsedSource("func f() { let x = true }", path: "a.swift")
        let points = BooleanLiteralReplacement().mutations(in: source)
        let result = stage.run(mutationPoints: points, sources: [source], projectPath: "/tmp")
        for (pos, entry) in result.enumerated() {
            #expect(entry.index == pos)
        }
    }

    @Test("Given mutations across two files, when run, then sorted by file path then offset")
    func sortsByFilePathThenOffset() {
        let sourceA = makeParsedSource("func f() { let x = true }", path: "b.swift")
        let sourceB = makeParsedSource("func g() { let y = false }", path: "a.swift")
        let pointsA = BooleanLiteralReplacement().mutations(in: sourceA)
        let pointsB = BooleanLiteralReplacement().mutations(in: sourceB)
        let result = stage.run(mutationPoints: pointsA + pointsB, sources: [sourceA, sourceB], projectPath: "/tmp")

        #expect(result.count == 2)
        #expect(result[0].mutation.filePath == "a.swift")
        #expect(result[1].mutation.filePath == "b.swift")
    }

    @Test("Given mutation with filePath not in sources, when run, then isSchematizable defaults to false")
    func missingSourceDefaultsToNotSchematizable() {
        let source = makeParsedSource("func f() { let x = true }", path: "a.swift")
        let points = BooleanLiteralReplacement().mutations(in: source)
        let result = stage.run(mutationPoints: points, sources: [], projectPath: "/tmp")
        #expect(result.allSatisfy { !$0.isSchematizable })
    }

    @Test("Given points out of source order, when indexed, then they are numbered in source order all the same")
    func pointsOutOfOrderAreIndexedInSourceOrder() {
        let first = makeParsedSource("func f() { let x = true }", path: "a.swift")
        let second = makeParsedSource("func g() { let y = false }", path: "b.swift")
        let points =
            BooleanLiteralReplacement().mutations(in: first) + BooleanLiteralReplacement().mutations(in: second)

        let inOrder = stage.run(mutationPoints: points, sources: [first, second], projectPath: "/tmp")
        let reversed = stage.run(mutationPoints: points.reversed(), sources: [first, second], projectPath: "/tmp")

        #expect(inOrder.map(\.mutation.filePath) == ["a.swift", "b.swift"])
        #expect(reversed.map(\.mutation.filePath) == ["a.swift", "b.swift"])
        #expect(reversed.map(\.fingerprint) == inOrder.map(\.fingerprint))
    }
}
