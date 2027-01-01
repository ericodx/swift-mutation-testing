enum OperatorRegistry {
    private static let entries: [(tier: OperatorTier, operator: any MutationOperator)] = [
        (tier: .experimental, operator: RelationalOperatorReplacement()),
        (tier: .experimental, operator: BooleanLiteralReplacement()),
        (tier: .conservative, operator: LogicalOperatorReplacement()),
        (tier: .experimental, operator: ArithmeticOperatorReplacement()),
        (tier: .conservative, operator: NegateConditional()),
        (tier: .conservative, operator: SwapTernary()),
        (tier: .experimental, operator: RemoveSideEffects()),
        (tier: .experimental, operator: SwapRangeOperator()),
        (tier: .experimental, operator: RemoveVoidFunctionBody()),
        (tier: .experimental, operator: CompoundAssignmentReplacement()),
        (tier: .experimental, operator: SwapSwitchCaseBodies()),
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

    static var descriptions: [OperatorDescription] {
        entries.map { entry in
            OperatorDescription(
                identifier: entry.operator.identifier,
                tier: entry.tier,
                summary: entry.operator.summary,
                explanation: entry.operator.explanation,
                isLoopRisky: entry.operator.isLoopRisky
            )
        }
    }

    static func description(named identifier: String) -> OperatorDescription? {
        descriptions.first { $0.identifier == identifier }
    }
}
