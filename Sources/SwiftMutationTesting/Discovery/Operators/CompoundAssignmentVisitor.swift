import SwiftSyntax

final class CompoundAssignmentVisitor: MutationSyntaxVisitor, OperatorVisitor {
    static let operatorIdentifier = "CompoundAssignmentReplacement"
    static let summary = "Compound assignment replacement"
    static let explanation =
        "Replaces += with -=, -= with +=, *= with /= and /= with *=. "
        + "A survivor usually means the accumulated value is not asserted exactly."
    static let isLoopRisky = true

    private static let replacementTable: [String: String] = [
        "+=": "-=",
        "-=": "+=",
        "*=": "/=",
        "/=": "*=",
    ]

    override func visit(_ token: TokenSyntax) -> SyntaxVisitorContinueKind {
        guard case .binaryOperator(let operatorText) = token.tokenKind,
            token.parent?.is(AvailabilityArgumentSyntax.self) != true,
            let replacement = Self.replacementTable[operatorText],
            !Self.isUnviable(operatorText, around: token)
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

    private static func isUnviable(_ operatorText: String, around token: TokenSyntax) -> Bool {
        if operatorText == "+=" || operatorText == "-=" {
            return OperandNeighbours.hasOperand(around: token) {
                $0.is(StringLiteralExprSyntax.self) || $0.is(ArrayExprSyntax.self) || $0.is(DictionaryExprSyntax.self)
            }
        }
        return OperandNeighbours.rightOperand(of: token)?.as(IntegerLiteralExprSyntax.self)?.literal.text == "0"
    }
}
