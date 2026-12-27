import Testing

@testable import SwiftMutationTesting

@Suite("SchemaNarrower dispatch endings")
struct SchemaNarrowerDispatchEndingTests {
    typealias Fixture = SchemaNarrowerExclusionTests.SchematizedFixture

    @Test("Given an error on the closing brace of a function, when excluded, then only that function's mutants go")
    func anErrorOnTheFunctionBraceExcludesThatFunctionOnly() throws {
        let fixture = try Fixture(source: Fixture.twoFunctions)
        defer { fixture.cleanUp() }

        let excluded = try fixture.exclude(errorLine: try fixture.closingBrace(ofDispatch: 1, extra: 1))

        #expect(excluded.map(\.id) == [fixture.indexed[1].mutantID])
        #expect(try fixture.narrowedSchema().contains(fixture.indexed[0].mutantID))
        #expect(try !fixture.narrowedSchema().contains(fixture.indexed[1].mutantID))
    }

    @Test("Given an error on the closing brace of a dispatch, when excluded, then only that function's mutants go")
    func anErrorOnTheDispatchBraceExcludesThatFunctionOnly() throws {
        let fixture = try Fixture(source: Fixture.twoFunctions)
        defer { fixture.cleanUp() }

        let excluded = try fixture.exclude(errorLine: try fixture.closingBrace(ofDispatch: 0, extra: 0))

        #expect(excluded.map(\.id) == [fixture.indexed[0].mutantID])
        #expect(try fixture.narrowedSchema().contains(fixture.indexed[1].mutantID))
    }

    @Test("Given a function with several mutants, when its closing brace fails, then every one of them goes")
    func everyMutantOfTheFunctionGoes() throws {
        let fixture = try Fixture()
        defer { fixture.cleanUp() }

        let excluded = try fixture.exclude(errorLine: try fixture.closingBrace(ofDispatch: 0, extra: 1))

        #expect(excluded.map(\.id) == fixture.indexed.map(\.mutantID))
    }
}

extension SchemaNarrowerExclusionTests.SchematizedFixture {
    func closingBrace(ofDispatch index: Int, extra: Int) throws -> Int {
        let lines = schema.components(separatedBy: "\n")
        let dispatches = lines.indices.filter { lines[$0].hasPrefix("switch \(SupportDeclarations.identifierPrefix)") }
        let start = try #require(dispatches.dropFirst(index).first)
        let close = try #require(lines[start...].firstIndex { $0 == "}" })
        return close + 1 + extra
    }

    func narrowedSchema() throws -> String {
        try String(contentsOf: sandboxCopy, encoding: .utf8)
    }
}
