extension RunnerSummary {
    var tierScores: [(tier: OperatorTier, score: Double?)] {
        let present = Set(results.map(Self.tier(of:)))
        guard present.count > 1 else { return [] }
        return OperatorTier.allCases.map { ($0, score(upTo: $0)) }
    }

    func score(upTo tier: OperatorTier) -> Double? {
        Self.score(of: results.filter { Self.tier(of: $0) <= tier })
    }

    static func score(of results: [ExecutionResult]) -> Double? {
        var detected = 0
        var valid = 0
        for result in results {
            switch result.status {
            case .killed, .killedByCrash, .timeout:
                detected += 1
                valid += 1
            case .survived, .noCoverage:
                valid += 1
            case .unviable:
                break
            }
        }
        return valid > 0 ? Double(detected) / Double(valid) * 100.0 : nil
    }

    private static func tier(of result: ExecutionResult) -> OperatorTier {
        OperatorRegistry.description(named: result.descriptor.operatorIdentifier)?.tier ?? .experimental
    }
}

extension OperatorTier {
    var scoreLabel: String {
        switch self {
        case .standard: "default tier"
        case .experimental: "experimental tier (all operators)"
        }
    }
}
