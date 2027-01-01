import Testing

@testable import SwiftMutationTesting

@Suite("OperatorTier")
struct OperatorTierTests {

    @Test("Given the tiers, when listed, then they are default and experimental, in that order")
    func tiersAreDefaultThenExperimental() {
        #expect(OperatorTier.allCases == [.standard, .experimental])
        #expect(OperatorTier.standard < .experimental)
    }

    @Test("Given a tier's name, when read, then it is the tier", arguments: OperatorTier.allCases)
    func aTierIsReadFromItsName(tier: OperatorTier) {
        #expect(OperatorTier(rawValue: tier.rawValue) == tier)
    }

    @Test("Given the name users write for the first tier, when read, then it is the standard tier")
    func theFirstTierIsCalledDefault() {
        #expect(OperatorTier(rawValue: "default") == .standard)
        #expect(OperatorTier.standard.rawValue == "default")
    }

    @Test("Given a name that is no tier, when read, then there is none", arguments: ["stable", "conservative"])
    func anUnknownNameIsNoTier(name: String) {
        #expect(OperatorTier(rawValue: name) == nil)
    }

    @Test("Given the usage texts, when read, then they name the two tiers and the merged one")
    func theUsageTextsNameTheTiers() {
        #expect(OperatorTier.usage == "--operator-tier must be 'default' or 'experimental'")
        #expect(
            OperatorTier.mergedConservative == "--operator-tier 'conservative' was merged into 'default'; use 'default'"
        )
    }
}
