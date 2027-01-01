enum OperatorTier: String, Sendable, CaseIterable, Comparable {
    case standard = "default"
    case experimental

    static let usage = "--operator-tier must be 'default' or 'experimental'"
    static let mergedConservative = "--operator-tier 'conservative' was merged into 'default'; use 'default'"

    static func < (lhs: OperatorTier, rhs: OperatorTier) -> Bool {
        lhs.rank < rhs.rank
    }

    private var rank: Int {
        switch self {
        case .standard: 0
        case .experimental: 1
        }
    }
}
