import Testing

@testable import SwiftMutationTesting

@Suite("OperatorRegistry")
struct OperatorRegistryTests {
    @Test("Given the experimental tier, when its operators are listed, then every operator is there, in registry order")
    func theExperimentalTierHoldsEveryOperator() {
        #expect(OperatorRegistry.operatorNames(upTo: .experimental) == OperatorRegistry.allOperatorNames)
    }

    @Test("Given the tiers of the record campaign, when each is listed, then it holds the operators assigned to it")
    func theTiersAreTheCampaignsAssignments() {
        #expect(
            OperatorRegistry.operatorNames(upTo: .conservative) == [
                "LogicalOperatorReplacement", "NegateConditional", "SwapTernary",
            ]
        )
        #expect(
            OperatorRegistry.operatorNames(upTo: .standard) == OperatorRegistry.operatorNames(upTo: .conservative)
        )
        #expect(OperatorRegistry.operatorNames(upTo: .experimental).count == 11)
        #expect(
            OperatorRegistry.allOperatorNames.suffix(4) == [
                "SwapRangeOperator", "RemoveVoidFunctionBody", "CompoundAssignmentReplacement", "SwapSwitchCaseBodies",
            ]
        )
    }

    @Test("Given each tier, when its operators are listed, then the lower tier's set is inside the higher one's")
    func lowerTiersAreInsideHigherOnes() {
        let conservative = OperatorRegistry.operatorNames(upTo: .conservative)
        let standard = OperatorRegistry.operatorNames(upTo: .standard)
        let experimental = OperatorRegistry.operatorNames(upTo: .experimental)

        #expect(conservative.allSatisfy { standard.contains($0) })
        #expect(standard.allSatisfy { experimental.contains($0) })
    }

    @Test("Given every registered operator, when its SARIF rule is made, then the operator's own texts describe it")
    func everyOperatorDescribesItself() {
        for name in OperatorRegistry.allOperatorNames {
            let rule = SarifRuleCatalog.rule(for: name)

            #expect(rule.shortDescription.text != name)
            #expect(rule.fullDescription.text != "Mutates the code.")
            #expect(OperatorRegistry.description(named: name)?.summary == rule.shortDescription.text)
        }
    }

    @Test("Given the registry, when the loop-risky operators are listed, then they are the three that can hang a loop")
    func theLoopRiskyOperatorsAreTheOnesThatCanHangALoop() {
        #expect(
            OperatorRegistry.loopRiskyNames == [
                "ArithmeticOperatorReplacement", "RemoveSideEffects", "CompoundAssignmentReplacement",
            ]
        )
    }

    @Test("Given a name no operator has, when looked up, then it has no description")
    func anUnknownNameNamesNoOperator() {
        #expect(OperatorRegistry.description(named: "FutureOperator") == nil)
    }

    @Test("Given each registered operator, when its description is asked by name, then its tier is the one listing it")
    func theTierOfEachOperator() throws {
        for name in OperatorRegistry.allOperatorNames {
            let tier = try #require(OperatorRegistry.description(named: name)?.tier)

            #expect(OperatorRegistry.operatorNames(upTo: tier).contains(name))
            #expect(tier == .conservative || !OperatorRegistry.operatorNames(upTo: .conservative).contains(name))
        }
        #expect(OperatorRegistry.description(named: "SwapTernary")?.tier == .conservative)
        #expect(OperatorRegistry.description(named: "RemoveSideEffects")?.tier == .experimental)
        #expect(OperatorRegistry.description(named: "SwapRangeOperator")?.tier == .experimental)
        #expect(OperatorRegistry.description(named: "RemoveVoidFunctionBody")?.tier == .experimental)
        #expect(OperatorRegistry.description(named: "CompoundAssignmentReplacement")?.tier == .experimental)
        #expect(OperatorRegistry.description(named: "SwapSwitchCaseBodies")?.tier == .experimental)
    }

    @Test("Given the registry, when the descriptions are built, then they follow the registry's order and its metadata")
    func descriptionsFollowTheRegistry() {
        let descriptions = OperatorRegistry.descriptions

        #expect(descriptions.map(\.identifier) == OperatorRegistry.allOperatorNames)
        #expect(Set(descriptions.filter(\.isLoopRisky).map(\.identifier)) == OperatorRegistry.loopRiskyNames)
        for description in descriptions {
            #expect(!description.summary.isEmpty && !description.explanation.isEmpty)
        }
    }

    @Test("Given operator names, when the operators are built, then each one reports the name it was asked by")
    func operatorsComeBackUnderTheirNames() {
        let names = ["SwapTernary", "NegateConditional"]

        #expect(OperatorRegistry.operators(named: names).map(\.identifier) == ["NegateConditional", "SwapTernary"])
        #expect(OperatorRegistry.operators(named: []).map(\.identifier) == OperatorRegistry.allOperatorNames)
    }

    @Test(
        "Given operator options, when the operators are built, then RemoveSideEffects carries them and the others ignore them"
    )
    func optionsReachTheOperatorThatTakesThem() throws {
        let options = OperatorOptions(excludedCalls: ["log", "Logger.log"])

        let operators = OperatorRegistry.operators(named: ["RemoveSideEffects", "SwapTernary"], options: options)

        let removeSideEffects = try #require(
            operators.first { $0.identifier == "RemoveSideEffects" } as? RemoveSideEffects)
        #expect(removeSideEffects.excludedCalls == ["log", "Logger.log"])
        #expect(operators.first { $0.identifier == "SwapTernary" } is SwapTernary)
        #expect(
            OperatorRegistry.operators(named: [], options: options).map(\.identifier)
                == OperatorRegistry.allOperatorNames)
    }
}
