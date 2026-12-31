struct RemoveSideEffects: MutationOperator {
    var excludedCalls: Set<String> = []

    var identifier: String { RemoveSideEffectsVisitor.operatorIdentifier }
    var summary: String { RemoveSideEffectsVisitor.summary }
    var explanation: String { RemoveSideEffectsVisitor.explanation }
    var isLoopRisky: Bool { RemoveSideEffectsVisitor.isLoopRisky }

    func mutations(in source: ParsedSource) -> [MutationPoint] {
        let visitor = RemoveSideEffectsVisitor(source: source)
        visitor.excludedCalls = excludedCalls
        visitor.walk(source.syntax)
        return visitor.mutations
    }

    func configured(with options: OperatorOptions) -> any MutationOperator {
        RemoveSideEffects(excludedCalls: options.excludedCalls)
    }
}
