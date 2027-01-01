import Testing

@testable import SwiftMutationTesting

@Suite("DiagnosticsProgressReporter", .serialized)
struct DiagnosticsProgressReporterTests {
    private let reporter = DiagnosticsProgressReporter()

    @Test("Given a survived mutant, when finished, then one warning line is printed in the Xcode format")
    func aSurvivorIsAWarning() async {
        let descriptor = makeMutantDescriptor(
            filePath: "/work/App/Sources/Calculator.swift", line: 12, column: 9, operatorIdentifier: "SwapTernary",
            description: "a ? b : c → a ? c : b"
        )

        let output = await captureOutput {
            await reporter.report(.mutantFinished(descriptor: descriptor, status: .survived, index: 1, total: 3))
        }

        #expect(
            output
                == "/work/App/Sources/Calculator.swift:12:9: warning: Mutant survived [SwapTernary]: "
                + "a ? b : c → a ? c : b\n"
        )
    }

    @Test("Given a mutant without coverage, when finished, then the line says it is not covered")
    func noCoverageIsAWarning() async {
        let descriptor = makeMutantDescriptor(filePath: "/work/App/Sources/Logic.swift", line: 2, column: 46)

        let output = await captureOutput {
            await reporter.report(.mutantFinished(descriptor: descriptor, status: .noCoverage, index: 1, total: 1))
        }

        #expect(
            output == "/work/App/Sources/Logic.swift:2:46: warning: Mutant not covered by any test "
                + "[ArithmeticOperatorReplacement]: + → -\n"
        )
    }

    @Test(
        "Given killed, timeout, crash and unviable mutants, when finished, then nothing is printed",
        arguments: [ExecutionStatus.killed(by: "t"), .killedByCrash, .timeout, .unviable]
    )
    func detectedAndUnviableMutantsAreSilent(status: ExecutionStatus) async {
        let descriptor = makeMutantDescriptor()

        let output = await captureOutput {
            await reporter.report(.mutantFinished(descriptor: descriptor, status: status, index: 1, total: 1))
        }

        #expect(output.isEmpty)
    }

    @Test("Given a description with line breaks and diagnostic keywords, when finished, then the line is one and plain")
    func theMessageStaysOneDiagnostic() async {
        let descriptor = makeMutantDescriptor(description: "remove log(\"error: x\",\n  \"note: y\")\nwarning: z")

        let output = await captureOutput {
            await reporter.report(.mutantFinished(descriptor: descriptor, status: .survived, index: 1, total: 1))
        }

        #expect(output.hasSuffix(": remove log(\"error x\",   \"note y\") warning z\n"))
        #expect(output.filter(\.isNewline).count == 1)
        #expect(!output.dropFirst(output.count - 40).contains("error:"))
    }

    @Test("Given verdicts loaded from the cache, when reported, then the undetected ones are printed in order")
    func cachedVerdictsArePrinted() async {
        let results = [
            makeExecutionResult(filePath: "/p/A.swift", line: 1, status: .killed(by: "t")),
            makeExecutionResult(filePath: "/p/B.swift", line: 2, status: .survived),
            makeExecutionResult(filePath: "/p/C.swift", line: 3, status: .noCoverage),
        ]

        let output = await captureOutput { await reporter.report(.loadedFromCache(results: results)) }

        let lines = output.split(separator: "\n")
        #expect(lines.count == 2)
        #expect(lines[0].hasPrefix("/p/B.swift:2:1: warning: Mutant survived"))
        #expect(lines[1].hasPrefix("/p/C.swift:3:1: warning: Mutant not covered by any test"))
    }

    @Test("Given every other event, when reported, then nothing is printed")
    func otherEventsAreSilent() async {
        let output = await captureOutput {
            await reporter.report(
                .discoveryFinished(mutantCount: 3, schematizableCount: 3, incompatibleCount: 0, duration: 1)
            )
            await reporter.report(.buildStarted)
            await reporter.report(.workersReady(count: 2, usesSimulators: false))
            await reporter.report(.mutantStarted(descriptor: makeMutantDescriptor(), index: 1, total: 1))
        }

        #expect(output.isEmpty)
    }
}
