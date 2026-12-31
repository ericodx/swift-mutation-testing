import Testing

@testable import SwiftMutationTesting

@Suite("EditDistance")
struct EditDistanceTests {
    @Test(
        "Given two strings, when measured, then the distance is the number of edits between them",
        arguments: [
            ("SwapTernary", "SwapTernary", 0),
            ("NegateConditional", "NegateConditionl", 1),
            ("SwapTernary", "SwapTernery", 1),
            ("RemoveSideEffects", "RemoveSideEffect", 1),
            ("SwapTernary", "SwapTrenary", 2),
            ("", "abc", 3),
            ("abc", "", 3),
            ("kitten", "sitting", 3),
        ]
    )
    func measuresTheEdits(lhs: String, rhs: String, distance: Int) {
        #expect(EditDistance.between(lhs, rhs) == distance)
        #expect(EditDistance.between(rhs, lhs) == distance)
    }
}
