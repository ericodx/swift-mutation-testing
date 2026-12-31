enum OperatorRegistry {
    private static let entries: [(tier: OperatorTier, operator: any MutationOperator)] = [
        (tier: .experimental, operator: RelationalOperatorReplacement()),
        (tier: .experimental, operator: BooleanLiteralReplacement()),
        (tier: .conservative, operator: LogicalOperatorReplacement()),
        (tier: .experimental, operator: ArithmeticOperatorReplacement()),
        (tier: .conservative, operator: NegateConditional()),
        (tier: .conservative, operator: SwapTernary()),
        (tier: .experimental, operator: RemoveSideEffects()),
    ]

    static let allOperatorNames: [String] = entries.map(\.operator.identifier)

    static let loopRiskyNames: Set<String> = Set(entries.filter(\.operator.isLoopRisky).map(\.operator.identifier))

    static func operatorNames(upTo tier: OperatorTier) -> [String] {
        entries.filter { $0.tier <= tier }.map(\.operator.identifier)
    }

    static func operators(
        named identifiers: [String], options: OperatorOptions = OperatorOptions()
    ) -> [any MutationOperator] {
        entries.map(\.operator)
            .filter { identifiers.isEmpty || identifiers.contains($0.identifier) }
            .map { $0.configured(with: options) }
    }

    static func mutationOperator(named identifier: String) -> (any MutationOperator)? {
        entries.first { $0.operator.identifier == identifier }?.operator
    }
}
