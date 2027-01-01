import Foundation

extension RunnerSummary {
    var formattedScore: String {
        Self.formatted(score)
    }

    var tierScoreLines: [String] {
        tierScores.map { "\($0.tier.scoreLabel): \(Self.formatted($0.score))" }
    }

    static func formatted(_ score: Double?) -> String {
        score.map { String(format: "%.1f%%", $0) } ?? "n/a"
    }
}
