struct OperatorsCommand: Command {
    let name: String?

    func execute() async throws -> ExitCode {
        if let name {
            guard let description = OperatorRegistry.description(named: name) else {
                throw UsageError(
                    message: "unknown operator '\(name)'; run 'swift-mutation-testing operators' to list them"
                )
            }
            StandardOutput.write(Self.describe(description))
        } else {
            StandardOutput.write(Self.table(OperatorRegistry.descriptions))
        }
        return .success
    }

    static func table(_ descriptions: [OperatorDescription]) -> String {
        let identifierWidth = descriptions.reduce(0) { max($0, $1.identifier.count) }
        let tierWidth = descriptions.reduce(0) { max($0, $1.tier.rawValue.count) }
        return descriptions.map { description in
            [
                description.identifier.padding(toLength: identifierWidth, withPad: " ", startingAt: 0),
                description.tier.rawValue.padding(toLength: tierWidth, withPad: " ", startingAt: 0),
                description.summary,
            ].joined(separator: "  ")
        }.joined(separator: "\n")
    }

    static func describe(_ description: OperatorDescription) -> String {
        """
        \(description.identifier)
          Tier:         \(description.tier.rawValue)
          Summary:      \(description.summary)
          Explanation:  \(description.explanation)
          Loop-risky:   \(description.isLoopRisky ? "yes, left out of while and repeat bodies" : "no")
        """
    }
}
