import Foundation
import Testing

@testable import SwiftMutationTesting

@Suite("ResultMerger tier scores")
struct ResultMergerTierTests {
    private static let mutants = [
        Plan.Mutant(
            fingerprint: "f0", file: "Sources/A.swift", utf8Start: 0, utf8End: 1, line: 1, column: 1,
            operatorIdentifier: "SwapTernary", replacementKind: .swapTernary, original: "a", replacement: "b",
            description: "", schematizable: true
        ),
        Plan.Mutant(
            fingerprint: "f1", file: "Sources/A.swift", utf8Start: 2, utf8End: 3, line: 2, column: 1,
            operatorIdentifier: "RemoveSideEffects", replacementKind: .removeStatement, original: "c()",
            replacement: "",
            description: "", schematizable: true
        ),
    ]

    private static let plan = Plan(
        formatVersion: Plan.formatVersion, toolVersion: "0", project: Plan.Project(type: .spm, testTarget: nil),
        scope: Plan.Scope(
            sourcesPath: "Sources", excludePatterns: [], operators: ["SwapTernary", "RemoveSideEffects"]),
        files: [Plan.File(path: "Sources/A.swift", sha256: "ha")],
        mutants: mutants
    )

    @Test("Given shards of two tiers with stale tier scores, when merged, then the scores come from the merged results")
    func tierScoresAreRecomputedFromTheMergedResults() async throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }
        let planPath = dir.appendingPathComponent("plan.json").path
        try PlanStore().write(Self.plan, to: planPath)
        try FileHelpers.write("// Package", named: "Package.swift", in: dir)
        let first = try ResultMergerTests.writeResult(
            in: dir, name: "one.json", plan: Self.plan, verdicts: [(Self.mutants[0], .killed(by: "Suite.a"), true)]
        )
        let second = try ResultMergerTests.writeResult(
            in: dir, name: "two.json", plan: Self.plan, verdicts: [(Self.mutants[1], .survived, true)]
        )
        let stale = try String(contentsOfFile: first, encoding: .utf8)
            .replacingOccurrences(
                of: "\"config\" : {", with: "\"config\" : {\n    \"scoreByTier\" : { \"default\" : 1 },")
        try stale.write(toFile: first, atomically: true, encoding: .utf8)
        let output = dir.appendingPathComponent("merged.json").path

        let exit = await SwiftMutationTesting.run(args: [
            "merge", first, second, "--plan", planPath, "--project-path", dir.path, "--output", output,
        ])

        #expect(exit.rawValue == 0)
        let data = try Data(contentsOf: URL(fileURLWithPath: output))
        let json = try JSONSerialization.jsonObject(with: data) as? [String: Any]
        let byTier = (json?["config"] as? [String: Any])?["scoreByTier"] as? [String: Any]
        #expect(byTier?["default"] as? Double == 100.0)
        #expect(byTier?["experimental"] as? Double == 50.0)
        #expect(byTier?.count == 2)
    }
}
