import Foundation
import Testing

@testable import SwiftMutationTesting

@Suite("Inconclusive verdicts", .serialized)
struct InconclusiveGateTests {
    @Test("Run and merge accept the YAML limit without a baseline and prefer an explicit zero")
    func resolvesInconclusiveLimit() throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }
        let values = ["scheme": "App", "destination": "platform=macOS", "max-inconclusive": "2"]
        let summary = RunnerSummary(results: [makeExecutionResult(status: .timeout, activated: true)], totalDuration: 0)
        let resolver = ConfigurationResolver(supportsXcode: true)
        #expect(ConfigurationResolver.fileKeys.contains("max-inconclusive"))

        for args in [["run", dir.path], ["merge", "part.json", "--project-path", dir.path]] {
            let parsed = try CommandLineParser().parse(args)
            let overridden = try CommandLineParser().parse(args + ["--max-inconclusive", "0"])
            let file = try resolver.resolve(cliArguments: parsed, fileValues: values)
            let cli = try resolver.resolve(cliArguments: overridden, fileValues: values)

            let fileGate = try #require(RunConclusion.evaluateGate(summary, configuration: file, baseline: nil))
            let cliGate = try #require(RunConclusion.evaluateGate(summary, configuration: cli, baseline: nil))
            #expect(fileGate.checks.map(\.summary) == ["1 inconclusive mutant (max 2)"])
            #expect(fileGate.passed)
            #expect(cliGate.checks.map(\.summary) == ["1 inconclusive mutant (max 0)"])
            #expect(!cliGate.passed)
        }
    }

    @Test(
        "Invalid CLI and YAML limits stop both commands before execution", .macOSOnly,
        arguments: ["-1", "1.5", "many", "\(Int.max)0", ""]
    )
    func rejectsInvalidInconclusiveLimit(value: String) async throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }
        let launcher = RecordingProcessLauncher(responses: [(0, "")])
        for inFile in [false, true] where !(inFile && value.isEmpty) {
            let config = "scheme: App\ndestination: platform=macOS\n" + (inFile ? "max-inconclusive: \(value)\n" : "")
            try FileHelpers.write(config, named: ConfigurationResolver.fileName, in: dir)
            let flags = inFile ? [] : ["--max-inconclusive"] + (value.isEmpty ? [] : [value])
            for args in [["run", dir.path], ["merge", "part.json", "--project-path", dir.path]] {
                #expect {
                    try SwiftMutationTesting.command(for: CommandLineParser().parse(args + flags), launcher: launcher)
                } throws: { error in
                    (error as? UsageError)?.message.contains("max-inconclusive") == true
                }
                let exit = await SwiftMutationTesting.run(args: args + flags, launcher: launcher)
                #expect(exit.rawValue == 1)
            }
        }
        #expect(await launcher.requests.isEmpty)
    }

    @Test(
        "A perfect score can fail the limit and both reports retain the decision",
        arguments: [(0, 2), (1, 2), (2, 0), (nil, 0)] as [(Int?, Int32)]
    )
    func gatesPerfectScore(limit: Int?, expectedExit: Int32) throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }
        let json = dir.appendingPathComponent("result.json")
        let markdown = dir.appendingPathComponent("summary.md")
        let flags = limit.map { ["--max-inconclusive", String($0)] } ?? []
        let parsed = try CommandLineParser().parse(
            ["run", dir.path, "--output", json.path, "--markdown-output", markdown.path] + flags
        )
        let configuration = try ConfigurationResolver(supportsXcode: true).resolve(
            cliArguments: parsed, fileValues: ["scheme": "App", "destination": "platform=macOS"]
        )
        var results = (1 ... 8).map {
            makeExecutionResult(id: "m\($0)", status: .killed(by: "test"), fingerprint: "f\($0)", activated: true)
        }
        results.append(makeExecutionResult(id: "m9", status: .timeout, fingerprint: "f9", activated: true))
        results.append(makeExecutionResult(id: "m10", status: .killedByCrash, fingerprint: "f10"))
        let summary = RunnerSummary(results: results, totalDuration: 0)
        let exit = try RunConclusion(configuration: configuration, baseline: nil).conclude(
            summary, identity: RunIdentity(planSha256: "plan", shard: nil)
        )

        #expect(summary.score == 100)
        #expect(exit.rawValue == expectedExit)
        let report = try JSONDecoder().decode(Report.self, from: Data(contentsOf: json))
        let trust = try #require(report.config.trust)
        #expect(trust.inconclusive == 2)
        #expect(trust.reasonCounts == ["timeout": 1, "activationUnknown": 1, "notActivated": 0])
        let text = try String(contentsOf: markdown, encoding: .utf8)
        #expect(text.contains("Mutation score: 100.0%"))
        #expect(text.contains("Inconclusive: 2 (timeout: 1, activationUnknown: 1, notActivated: 0)"))
        if let limit {
            let check = try #require(trust.check)
            #expect(check.count == 2)
            #expect(check.maximum == limit)
            #expect(check.passed == (expectedExit == 0))
            #expect(text.contains(expectedExit == 0 ? "Quality gate: passed" : "Quality gate: failed"))
            #expect(text.contains("2 inconclusive mutants (max \(limit))"))
        } else {
            #expect(trust.check == nil)
            #expect(!text.contains("Quality gate:"))
        }
    }

    @Test("Overlapping reasons count once and only measured nonactivation warns")
    func countsInconclusiveMutantsOnce() throws {
        let summary = RunnerSummary(results: [
            makeExecutionResult(id: "1", status: .timeout, activated: false),
            makeExecutionResult(id: "2", status: .timeout),
            makeExecutionResult(id: "3", status: .killed(by: "test")),
            makeExecutionResult(id: "4", status: .killedByCrash, activated: true),
            makeExecutionResult(id: "5", status: .killed(by: "test"), activated: false),
            makeExecutionResult(id: "6", status: .killedByCrash, activated: false),
        ], totalDuration: 0)

        let report = try writeReport(summary)
        #expect(report.config.trust?.inconclusive == 5)
        #expect(report.config.trust?.reasonCounts == ["timeout": 2, "activationUnknown": 2, "notActivated": 3])
        #expect(report.reasons == [
            "1": ["timeout", "notActivated"], "2": ["timeout", "activationUnknown"],
            "3": ["activationUnknown"], "4": [], "5": ["notActivated"], "6": ["notActivated"],
        ])
        #expect(summary.integrityWarnings.map(\.descriptor.id) == ["1", "5", "6"])
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }
        let parsed = try CommandLineParser().parse([
            dir.path, "--max-integrity-warnings", "2", "--max-inconclusive", "5",
        ])
        let configuration = try ConfigurationResolver(supportsXcode: true).resolve(
            cliArguments: parsed, fileValues: ["scheme": "App", "destination": "platform=macOS"]
        )
        let gate = try #require(RunConclusion.evaluateGate(summary, configuration: configuration, baseline: nil))
        #expect(gate.checks.map(\.passed) == [false, true])
        #expect(!gate.passed)
        #expect(TextReporter().format(summary).contains(
            "Inconclusive: 5 (timeout: 2, activationUnknown: 2, notActivated: 3)"))
    }

    @Test("Unreached code, a nonactivating pass, an unmeasured survivor and a compile error have no reasons")
    func excludesUndetectedAndUnviableMutants() throws {
        let summary = RunnerSummary(results: [
            makeExecutionResult(id: "1", status: .noCoverage),
            makeExecutionResult(id: "2", status: .noCoverage, activated: false),
            makeExecutionResult(id: "3", status: .survived),
            makeExecutionResult(id: "4", status: .unviable),
        ], totalDuration: 0)

        let report = try writeReport(summary)
        #expect(report.config.trust == nil)
        #expect(report.reasons == ["1": [], "2": [], "3": [], "4": []])
    }

    @Test("A run with no inconclusive mutant reports as it did before the limit existed")
    func cleanRunAddsNothing() throws {
        let summary = RunnerSummary(results: [
            makeExecutionResult(id: "1", status: .killed(by: "test"), activated: true),
            makeExecutionResult(id: "2", status: .survived, activated: true),
        ], totalDuration: 0)

        #expect(summary.inconclusiveLine == nil)
        #expect(!TextReporter().format(summary).contains("Inconclusive"))
        #expect(!MarkdownReporter(outputPath: "", projectRoot: "").format(summary).contains("Inconclusive"))
        let json = try rawReport(summary)
        #expect(!json.contains("trust"))
        #expect(!json.contains("inconclusiveReasons"))
    }

    @Test("A limit set on a clean run still records the check and its zero count")
    func limitOnCleanRunRecordsTheCheck() throws {
        let summary = RunnerSummary(results: [
            makeExecutionResult(id: "1", status: .killed(by: "test"), activated: true)
        ], totalDuration: 0)
        let gate = GateResult(checks: [.inconclusive(count: 0, maximum: 0)], newUndetected: [], fixedCount: nil)

        let report = try writeReport(summary, gate: gate)

        let trust = try #require(report.config.trust)
        #expect(trust.inconclusive == 0)
        #expect(trust.check?.passed == true)
    }

    private func rawReport(_ summary: RunnerSummary, gate: GateResult? = nil) throws -> String {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }
        let url = dir.appendingPathComponent("report.json")
        try JsonReporter(outputPath: url.path, projectRoot: dir.path).report(
            summary, identity: RunIdentity(planSha256: "plan", shard: nil), gate: gate
        )
        return try String(contentsOf: url, encoding: .utf8)
    }

    private func writeReport(_ summary: RunnerSummary, gate: GateResult? = nil) throws -> Report {
        try JSONDecoder().decode(Report.self, from: Data(rawReport(summary, gate: gate).utf8))
    }

    private struct Report: Decodable {
        struct Config: Decodable {
            let trust: Trust?
        }
        struct Trust: Decodable {
            let inconclusive: Int
            let reasonCounts: [String: Int]
            let check: Check?
        }
        struct Check: Decodable {
            let count: Int
            let maximum: Int
            let passed: Bool
        }
        struct File: Decodable {
            let mutants: [Mutant]
        }
        struct Mutant: Decodable {
            let id: String
            let inconclusiveReasons: [String]?
        }
        let config: Config
        let files: [String: File]
        var reasons: [String: [String]] {
            Dictionary(uniqueKeysWithValues: files.values.flatMap(\.mutants).map { ($0.id, $0.inconclusiveReasons ?? []) })
        }
    }
}
