struct QualityGate: Sendable {
    func evaluate(
        _ summary: RunnerSummary, policy: GatePolicy, baseline: Baseline?, projectPath: String
    ) -> GateResult {
        let paths = ProjectRelativePath.Resolver(projectPath: projectPath)
        let keyed = baseline.map { baseline in
            (
                known: baseline.keys(),
                current: summary.undetected.map { ($0, baseline.key(of: $0.descriptor, paths: paths)) }
            )
        }
        let newUndetected = keyed.map { known, current in current.filter { !known.contains($0.1) }.map(\.0) } ?? []

        var checks: [GateResult.Check] = []

        if let minimum = policy.minScore {
            checks.append(.minScore(score: summary.score, minimum: minimum))
        }

        if let maximum = policy.maxScoreDrop, let baseline {
            let drop = summary.score.map { current in (baseline.score ?? current) - current }
            checks.append(.scoreDrop(drop: drop, maximum: maximum))
        }

        if let maximum = policy.maxNewSurvivors, baseline != nil {
            checks.append(.newUndetected(count: newUndetected.count, maximum: maximum))
        }

        if let maximum = policy.maxIntegrityWarnings {
            checks.append(.integrityWarnings(count: summary.integrityWarnings.count, maximum: maximum))
        }

        if let maximum = policy.maxInconclusive {
            checks.append(.inconclusive(count: summary.inconclusiveCount, maximum: maximum))
        }

        return GateResult(
            checks: checks,
            newUndetected: newUndetected.sorted {
                ($0.descriptor.filePath, $0.descriptor.line) < ($1.descriptor.filePath, $1.descriptor.line)
            },
            fixedCount: keyed.map { known, current in known.subtracting(current.map(\.1)).count }
        )
    }
}
