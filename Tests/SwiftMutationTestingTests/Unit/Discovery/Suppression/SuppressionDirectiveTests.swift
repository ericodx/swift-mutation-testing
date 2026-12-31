import Foundation
import Synchronization
import Testing

@testable import SwiftMutationTesting

@Suite("Suppression directives")
struct SuppressionDirectiveTests {
    private let stage = MutantDiscoveryStage(operators: [BooleanLiteralReplacement()])

    private let mixed = MutantDiscoveryStage(
        operators: [BooleanLiteralReplacement(), NegateConditional(), SwapTernary()]
    )

    private func survivingLines(_ code: String) async -> [Int] {
        await stage.run(sources: [makeParsedSource(code, path: "a.swift")]).map(\.line)
    }

    private func survivors(_ code: String, stage: MutantDiscoveryStage? = nil) async -> [String] {
        await (stage ?? mixed).run(sources: [makeParsedSource(code, path: "a.swift")])
            .map { "\($0.operatorIdentifier)@\($0.line)" }.sorted()
    }

    private func body(after comment: String) -> String {
        """
        \(comment)
        func f(flag: Bool) -> Int {
            let a = true
            if flag { return flag ? 1 : 2 }
            return 0
        }
        """
    }

    @Test(
        "Given the disable comment above a declaration, when discovered, then the declaration has no mutant",
        arguments: [
            "func suppressed() -> Bool { true }",
            "init() { let x = true }",
            "deinit { let x = true }",
            "subscript(i: Int) -> Bool { true }",
            "struct S { var x = true }",
            "final class C { var x = true }",
            "enum E { static let x = true }",
            "actor A { var x = true }",
            "extension Int { var flag: Bool { true } }",
            "var flag = true",
        ]
    )
    func theDisableCommentSuppressesTheDeclaration(declaration: String) async {
        let code = """
            struct Host {
                // swift-mutation-testing:disable
                \(declaration)
            }
            func kept() -> Bool { false }
            """

        #expect(await survivingLines(code) == [5])
    }

    @Test(
        "Given the disable comment with a reason after it and other comments around, when discovered, then it still applies"
    )
    func aReasonAfterTheDirectiveIsAllowed() async {
        let code = """
            /// Generated from the schema.
            // swift-mutation-testing:disable — generated code, covered upstream
            @inlinable
            func suppressed() -> Bool { true }
            func kept() -> Bool { false }
            """

        #expect(await survivingLines(code) == [5])
    }

    @Test("Given disable-next-line, when discovered, then only the next line loses its mutants")
    func disableNextLineSuppressesOneLine() async {
        let code = """
            func f() -> [Bool] {
                // swift-mutation-testing:disable-next-line
                let a = true
                let b = false
                return [a, b]
            }
            """

        #expect(await survivingLines(code) == [4])
    }

    @Test("Given disable-next-line as a trailing comment, when discovered, then the line after it is suppressed")
    func disableNextLineAsATrailingComment() async {
        let code = """
            let a = true // swift-mutation-testing:disable-next-line
            let b = false
            let c = true
            """

        #expect(await survivingLines(code) == [1, 3])
    }

    @Test("Given comments that only look like directives, when discovered, then nothing is suppressed")
    func lookalikesAreIgnored() async {
        let code = """
            // swift-mutation-testing:disabled
            func a() -> Bool { true }
            /* swift-mutation-testing:disable */
            func b() -> Bool { true }
            // see swift-mutation-testing:disable in the docs
            func c() -> Bool { true }
            """

        #expect(await survivingLines(code) == [2, 4, 6])
    }

    @Test("Given the attribute a project declared itself, when discovered, then it still suppresses")
    func theAttributeIsStillHonoured() async {
        let code = """
            @SwiftMutationTestingDisabled
            func suppressed() -> Bool { true }
            func kept() -> Bool { false }
            """

        #expect(await survivingLines(code) == [3])
    }

    @Test("Given disable with one operator name, when discovered, then only that operator is dropped in the declaration")
    func disableWithOneNameDropsOnlyThatOperator() async {
        let code = body(after: "// swift-mutation-testing:disable NegateConditional")

        #expect(await survivors(code) == ["BooleanLiteralReplacement@3", "SwapTernary@4"])
    }

    @Test(
        "Given disable with two names, when discovered, then both operators are dropped",
        arguments: ["NegateConditional, SwapTernary", "NegateConditional,SwapTernary", "NegateConditional SwapTernary"]
    )
    func disableWithTwoNamesDropsBoth(names: String) async {
        let code = body(after: "// swift-mutation-testing:disable \(names)")

        #expect(await survivors(code) == ["BooleanLiteralReplacement@3"])
    }

    @Test("Given disable-next-line with a name, when discovered, then other operators on the next line survive")
    func disableNextLineWithANameKeepsTheOtherOperators() async {
        let code = """
            func f(flag: Bool) -> Int {
                // swift-mutation-testing:disable-next-line NegateConditional
                if flag { return flag ? 1 : 2 }
                return 0
            }
            """

        #expect(await survivors(code) == ["SwapTernary@3"])
    }

    @Test("Given disable followed by a free-text reason, when discovered, then every operator is dropped")
    func aFreeTextReasonDropsEveryOperator() async {
        let code = body(after: "// swift-mutation-testing:disable flaky under load")

        #expect(await survivors(code) == [])
    }

    @Test("Given disable with a name followed by a reason, when discovered, then only the named operator is dropped")
    func aNameFollowedByAReasonDropsOnlyThatOperator() async {
        let code = body(after: "// swift-mutation-testing:disable NegateConditional causes a loop")

        #expect(await survivors(code) == ["BooleanLiteralReplacement@3", "SwapTernary@4"])
    }

    @Test("Given a name followed by a colon and a reason, when discovered, then only the named operator is dropped")
    func aColonEndsTheListOfNames() async {
        let code = body(after: "// swift-mutation-testing:disable SwapTernary: both branches are equivalent")

        #expect(await survivors(code) == ["BooleanLiteralReplacement@3", "NegateConditional@4"])
    }

    @Test("Given a name that is not an operator, when discovered, then it is the reason and every operator is dropped")
    func anUnknownNameIsPartOfTheReason() async {
        let code = body(after: "// swift-mutation-testing:disable logging")

        #expect(await survivors(code) == [])
    }

    @Test("Given a misspelled operator name, when discovered, then a warning names the closest one and all is dropped")
    func aMisspelledNameWarnsOnce() async {
        let warnings = Mutex<[String]>([])
        let stage = MutantDiscoveryStage(
            operators: [BooleanLiteralReplacement(), NegateConditional(), SwapTernary()],
            exclusions: [SuppressionFilter(warning: OnceWarning { line in warnings.withLock { $0.append(line) } })]
        )
        let code = """
            // swift-mutation-testing:disable NegateConditionl
            func f(flag: Bool) -> Int {
                let a = true
                // swift-mutation-testing:disable-next-line SwapTernery
                if flag { return flag ? 1 : 2 }
                return 0
            }
            """

        #expect(await survivors(code, stage: stage) == [])
        #expect(
            warnings.withLock { $0 } == [
                "Warning: unknown operator 'NegateConditionl' in a suppression directive; "
                    + "did you mean 'NegateConditional'?"
            ]
        )
    }

    @Test(
        "Given a reason that only looks like a name, when discovered, then nothing is suggested",
        arguments: ["Flaky under load", "negateConditional is wrong here", "Logging"]
    )
    func aReasonFarFromEveryNameDoesNotWarn(reason: String) async {
        let warnings = Mutex<[String]>([])
        let stage = MutantDiscoveryStage(
            operators: [BooleanLiteralReplacement()],
            exclusions: [SuppressionFilter(warning: OnceWarning { line in warnings.withLock { $0.append(line) } })]
        )
        let code = body(after: "// swift-mutation-testing:disable \(reason)")

        #expect(await survivors(code, stage: stage) == [])
        #expect(warnings.withLock { $0 } == [])
    }

    @Test("Given two directives on the same region, when discovered, then both sets are dropped")
    func twoDirectivesOnTheSameRegionAddUp() async {
        let code = """
            // swift-mutation-testing:disable NegateConditional
            func f(flag: Bool) -> Int {
                let a = true
                // swift-mutation-testing:disable-next-line SwapTernary
                if flag { return flag ? 1 : 2 }
                return flag ? 3 : 4
            }
            """

        #expect(await survivors(code) == ["BooleanLiteralReplacement@3", "SwapTernary@6"])
    }

    @Test("Given a block comment with a name, when discovered, then nothing is dropped")
    func aBlockCommentWithANameDoesNothing() async {
        let code = body(after: "/* swift-mutation-testing:disable NegateConditional */")

        #expect(await survivors(code) == ["BooleanLiteralReplacement@3", "NegateConditional@4", "SwapTernary@4"])
    }

    @Test("Given the legacy attribute, when discovered, then every operator is dropped")
    func theLegacyAttributeDropsEveryOperator() async {
        let code = body(after: "@SwiftMutationTestingDisabled")

        #expect(await survivors(code) == [])
    }

    @Test("Given a declaration suppressed by the comment, when the real compiler typechecks it, then it compiles")
    func theDirectiveCompiles() throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }
        let file = dir.appendingPathComponent("Suppressed.swift")
        try """
        // swift-mutation-testing:disable
        func suppressed() -> Bool { 1 < 2 }

        func partly() -> Bool {
            // swift-mutation-testing:disable-next-line
            let a = true
            return a
        }
        """.write(to: file, atomically: true, encoding: .utf8)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/xcrun")
        process.arguments = ["swiftc", "-typecheck", file.path]
        process.standardOutput = FileHandle.nullDevice
        process.standardError = FileHandle.nullDevice
        try process.run()
        process.waitUntilExit()

        #expect(process.terminationStatus == 0)
    }
}
