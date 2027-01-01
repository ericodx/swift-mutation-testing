import Testing

@testable import SwiftMutationTesting

@Suite("RunnerSummary tier scores")
struct RunnerSummaryTierTests {
    private static let standard = "NegateConditional"
    private static let experimental = "RemoveSideEffects"

    private static func mixed() -> RunnerSummary {
        RunnerSummary(
            results: [
                makeExecutionResult(status: .killed(by: "Suite.test"), operatorIdentifier: standard),
                makeExecutionResult(status: .killed(by: "Suite.test"), operatorIdentifier: standard),
                makeExecutionResult(status: .survived, operatorIdentifier: standard),
                makeExecutionResult(status: .unviable, operatorIdentifier: standard),
                makeExecutionResult(status: .survived, operatorIdentifier: experimental),
                makeExecutionResult(status: .noCoverage, operatorIdentifier: experimental),
                makeExecutionResult(status: .timeout, operatorIdentifier: experimental),
            ],
            totalDuration: 0
        )
    }

    @Test("Given results from default and experimental operators, when scored up to default, then only those count")
    func scoresUpToDefaultCountOnlyDefaultOperators() throws {
        let summary = Self.mixed()

        let score = try #require(summary.score(upTo: .standard))

        #expect(abs(score - 200.0 / 3.0) < 0.001)
    }

    @Test("Given the same results, when scored up to experimental, then it equals the overall score")
    func scoreUpToExperimentalIsTheOverallScore() {
        let summary = Self.mixed()

        #expect(summary.score(upTo: .experimental) == summary.score)
        #expect(summary.score == 50.0)
    }

    @Test("Given results of both tiers, when the tier scores are listed, then both tiers are there, default first")
    func tierScoresListBothTiers() {
        let summary = Self.mixed()

        #expect(summary.tierScores.map(\.tier) == [.standard, .experimental])
        #expect(summary.tierScores.map(\.score) == [summary.score(upTo: .standard), 50.0])
        #expect(summary.tierScoreLines == ["default tier: 66.7%", "experimental tier (all operators): 50.0%"])
    }

    @Test("Given results of one tier, when the tier scores are listed, then there is nothing to break down")
    func oneTierHasNoBreakdown() {
        let summary = RunnerSummary(
            results: [
                makeExecutionResult(status: .killed(by: "Suite.test"), operatorIdentifier: Self.standard),
                makeExecutionResult(status: .survived, operatorIdentifier: Self.standard),
            ],
            totalDuration: 0
        )

        #expect(summary.tierScores.isEmpty)
        #expect(summary.tierScoreLines.isEmpty)
    }

    @Test("Given an operator unknown to the registry, when scored, then it counts as experimental")
    func anUnknownOperatorIsExperimental() {
        let summary = RunnerSummary(
            results: [
                makeExecutionResult(status: .killed(by: "Suite.test"), operatorIdentifier: Self.standard),
                makeExecutionResult(status: .survived, operatorIdentifier: "SomeOldOperator"),
            ],
            totalDuration: 0
        )

        #expect(summary.score(upTo: .standard) == 100.0)
        #expect(summary.score(upTo: .experimental) == 50.0)
        #expect(summary.tierScores.map(\.tier) == [.standard, .experimental])
    }

    @Test("Given no valid results in a tier, when scored, then the score is nil")
    func aTierWithoutValidResultsHasNoScore() {
        let summary = RunnerSummary(
            results: [
                makeExecutionResult(status: .unviable, operatorIdentifier: Self.standard),
                makeExecutionResult(status: .killed(by: "Suite.test"), operatorIdentifier: Self.experimental),
            ],
            totalDuration: 0
        )

        #expect(summary.score(upTo: .standard) == nil)
        #expect(summary.tierScoreLines.first == "default tier: n/a")
    }
}
