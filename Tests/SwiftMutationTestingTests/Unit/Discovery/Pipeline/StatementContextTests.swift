import SwiftParser
import SwiftSyntax
import Testing

@testable import SwiftMutationTesting

@Suite("StatementContext")
struct StatementContextTests {

    @Test(
        "Given an offset in a statement, when its context is taken, then it is the statement's tokens joined by a space",
        arguments: [
            ("func f(_ a: Int) -> Int {\n    let x = a   +  1 // note\n    return x\n}", "+", "let x = a + 1"),
            (
                "func f(_ a: Int) -> Int {\n    if a > 1 {\n        return 2\n    }\n    return 0\n}", "> 1",
                "if a > 1 { }"
            ),
            (
                "func f(_ xs: [Int]) -> Int {\n    xs.map { $0 + 1 }.count > 0 ? 1 : 0\n}", "> 0",
                "xs . map { } . count > 0 ? 1 : 0"
            ),
            ("func f(_ xs: [Int]) -> [Int] {\n    xs.map { $0 + 1 }\n}", "+", "$0 + 1"),
            ("struct S {\n    var x = 1 + 2\n}", "+", "var x = 1 + 2"),
            (
                "func f(_ a: Bool) -> Int {\n    switch a {\n    case true: return 1\n    case false: return 0\n    }\n}",
                "true", "case true :"
            ),
            ("func f() {\n    g()\n}", "{", "func f ( ) { }"),
            ("let a = 1 + 2", "+", "let a = 1 + 2"),
            (
                "func f() -> Int {\n    #if DEBUG\n    return 1 + 1\n    #else\n    return 2\n    #endif\n}", "+",
                "return 1 + 1"
            ),
        ]
    )
    func contextIsTheNormalisedStatement(code: String, needle: String, expected: String) throws {
        let syntax = Parser.parse(source: code)
        let offset = try #require(code.range(of: needle)).lowerBound.utf16Offset(in: code)

        #expect(StatementContext.of(utf8Offset: offset, in: syntax) == expected)
    }

    @Test("Given an offset past the end of the file, when its context is taken, then it is empty")
    func noTokenGivesAnEmptyContext() {
        let syntax = Parser.parse(source: "let a = 1")

        #expect(StatementContext.of(utf8Offset: 999, in: syntax) == "")
    }
}
