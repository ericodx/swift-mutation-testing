struct OperatorDescription: Sendable, Equatable {
    let identifier: String
    let tier: OperatorTier
    let summary: String
    let explanation: String
    let isLoopRisky: Bool
}
