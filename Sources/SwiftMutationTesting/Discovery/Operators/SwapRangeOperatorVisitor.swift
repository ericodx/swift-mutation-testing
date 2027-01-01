import SwiftSyntax

final class SwapRangeOperatorVisitor: MutationSyntaxVisitor, OperatorVisitor {
    static let operatorIdentifier = "SwapRangeOperator"
    static let summary = "Swap closed and half-open ranges"
    static let explanation =
        "Replaces a closed range operator (...) with the half-open one (..<) and the reverse. "
        + "A survivor usually means the last element of the range is not verified."

    private static let replacementTable: [String: String] = [
        "...": "..<",
        "..<": "...",
    ]

    override func visit(_ token: TokenSyntax) -> SyntaxVisitorContinueKind {
        guard case .binaryOperator(let operatorText) = token.tokenKind,
            let replacement = Self.replacementTable[operatorText],
            OperandNeighbours.hasBothOperands(around: token)
        else {
            return .visitChildren
        }

        let location = token.startLocation(converter: locationConverter)

        mutations.append(
            MutationPoint(
                operatorIdentifier: Self.operatorIdentifier,
                filePath: filePath,
                line: location.line,
                column: location.column,
                utf8Offset: token.positionAfterSkippingLeadingTrivia.utf8Offset,
                originalText: operatorText,
                mutatedText: replacement,
                replacement: .binaryOperator,
                description: "\(operatorText) → \(replacement)"
            )
        )

        return .visitChildren
    }
}
