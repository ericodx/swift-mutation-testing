import SwiftSyntax

final class ArithmeticOperatorVisitor: MutationSyntaxVisitor, OperatorVisitor {
    static let operatorIdentifier = "ArithmeticOperatorReplacement"
    static let summary = "Arithmetic operator replacement"
    static let explanation =
        "Replaces an arithmetic operator (+, -, *, /, %) with another. "
        + "A survivor usually means the computed value is not asserted exactly."
    static let isLoopRisky = true

    private static let replacementTable: [String: String] = [
        "+": "-",
        "-": "+",
        "*": "/",
        "/": "*",
        "%": "*",
    ]

    override func visit(_ token: TokenSyntax) -> SyntaxVisitorContinueKind {
        guard case .binaryOperator(let operatorText) = token.tokenKind,
            token.parent?.is(AvailabilityArgumentSyntax.self) != true,
            let replacement = Self.replacementTable[operatorText]
        else {
            return .visitChildren
        }

        let addsOrSubtracts = operatorText == "+" || operatorText == "-"
        let isStringConcatenation = OperandNeighbours.hasOperand(around: token) { $0.is(StringLiteralExprSyntax.self) }
        if addsOrSubtracts, isStringConcatenation {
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
