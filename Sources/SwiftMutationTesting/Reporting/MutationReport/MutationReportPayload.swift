struct MutationReportPayload: Sendable, Codable {
    let schemaVersion: String
    let thresholds: MutationReportThresholds
    let projectRoot: String
    let files: [String: MutationReportFile]
    let config: MutationReportConfig?
}

struct MutationReportConfig: Sendable, Codable, Equatable {
    let toolVersion: String
    let planSha256: String
    let shard: String?
    let trust: MutationReportTrust?
    let scoreByTier: [String: Double?]?
}

struct MutationReportTrust: Sendable, Codable, Equatable {
    struct Check: Sendable, Codable, Equatable {
        let count: Int
        let maximum: Int
        let passed: Bool
    }

    let inconclusive: Int
    let reasonCounts: [String: Int]
    let check: Check?

    init?(summary: RunnerSummary, gate: GateResult?) {
        let check = gate?.checks.compactMap { check -> Check? in
            guard case .inconclusive(let count, let maximum) = check else { return nil }
            return Check(count: count, maximum: maximum, passed: check.passed)
        }.first
        guard summary.inconclusiveCount > 0 || check != nil else { return nil }
        inconclusive = summary.inconclusiveCount
        reasonCounts = summary.inconclusiveReasonCounts
        self.check = check
    }
}
