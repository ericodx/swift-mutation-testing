import Testing

@testable import SwiftMutationTesting

@Suite("OperatorsCommand")
struct OperatorsCommandTests {
    @Test("Given no name, when executed, then one line per operator shows its identifier, tier and summary in order")
    func listsEveryOperator() async throws {
        var exitCode: ExitCode?

        let output = await captureOutput { exitCode = try? await OperatorsCommand(name: nil).execute() }

        let lines = output.split(separator: "\n").map(String.init)
        #expect(exitCode == .success)
        #expect(lines.count == OperatorRegistry.allOperatorNames.count)
        for (line, description) in zip(lines, OperatorRegistry.descriptions) {
            let columns = line.split(separator: "  ", omittingEmptySubsequences: true).map {
                $0.trimmingCharacters(in: .whitespaces)
            }
            #expect(columns == [description.identifier, description.tier.rawValue, description.summary])
        }
    }

    @Test("Given an operator's name, when executed, then its tier, summary, explanation and loop risk are printed")
    func describesOneOperator() async throws {
        var exitCode: ExitCode?

        let output = await captureOutput {
            exitCode = try? await OperatorsCommand(name: "RemoveSideEffects").execute()
        }

        let description = try #require(OperatorRegistry.description(named: "RemoveSideEffects"))
        #expect(exitCode == .success)
        #expect(output.hasPrefix("RemoveSideEffects\n"))
        #expect(output.contains("Tier:         experimental\n"))
        #expect(output.contains("Summary:      \(description.summary)\n"))
        #expect(output.contains("Explanation:  \(description.explanation)\n"))
        #expect(output.contains("Loop-risky:   yes"))
        let swapTernary = try #require(OperatorRegistry.description(named: "SwapTernary"))
        #expect(OperatorsCommand.describe(swapTernary).hasSuffix("Loop-risky:   no"))
    }

    @Test("Given a name no operator has, when executed, then it is a usage error that points at the list")
    func anUnknownNameIsAUsageError() async {
        await #expect(
            throws: UsageError(message: "unknown operator 'Nope'; run 'swift-mutation-testing operators' to list them")
        ) {
            try await OperatorsCommand(name: "Nope").execute()
        }
    }

    @Test("Given the whole program, when run with operators, then the list is printed and the exit code is 0")
    func runsThroughTheEntryPoint() async {
        var exitCode: ExitCode?

        let output = await captureOutput { exitCode = await SwiftMutationTesting.run(args: ["operators"]) }

        #expect(exitCode == .success)
        #expect(output.contains("SwapTernary"))
    }
}
