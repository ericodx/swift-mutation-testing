import SwiftSyntax

struct SuppressedRange: Equatable, Sendable {
    let range: Range<AbsolutePosition>
    let operators: Set<String>?

    func suppresses(_ point: MutationPoint) -> Bool {
        guard range.contains(AbsolutePosition(utf8Offset: point.utf8Offset)) else { return false }
        return operators?.contains(point.operatorIdentifier) ?? true
    }
}
