import Foundation

struct TestExecutionContext: Sendable {
    let artifact: BuildArtifact
    let sandbox: Sandbox
    let pool: SimulatorPool
    let configuration: RunnerConfiguration
    var bundles: [TestBundle] = []
    var testFilter: String?
    var targetedSuites: [String: TargetedSuite] = [:]
    var coverage: TestCoverage?
    var baselineDurations: [URL: [TestReference: Double]] = [:]

    func bundles(declaring suite: TargetedSuite) -> [TestBundle] {
        let own = bundles.filter { $0.name == suite.testTarget }
        return own.isEmpty ? bundles : own
    }

    func qualified(_ status: ExecutionStatus) -> ExecutionStatus {
        guard case .killed(let name) = status else { return status }
        let matches = bundles.flatMap { $0.xctestListing ?? [] }.compactMap(XCTestIdentifier.init)
            .filter { "\($0.type).\($0.method)" == name }
        guard matches.count == 1, let match = matches.first else { return status }
        return .killed(by: "\(match.scope).\(match.method)")
    }
}
