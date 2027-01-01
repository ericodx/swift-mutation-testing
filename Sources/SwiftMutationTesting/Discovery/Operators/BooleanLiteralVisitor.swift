import SwiftSyntax

final class BooleanLiteralVisitor: MutationSyntaxVisitor, OperatorVisitor {
    static let operatorIdentifier = "BooleanLiteralReplacement"
    static let summary = "Boolean literal replacement"
    static let explanation =
        "Replaces true with false and false with true. A survivor usually means a flag's effect is not asserted."

    override func visit(_ node: BooleanLiteralExprSyntax) -> SyntaxVisitorContinueKind {
        guard !isUncoveredSwitchPatternLiteral(node), !isLiteralTrueLoopCondition(node) else {
            return .visitChildren
        }

        let token = node.literal
        let isTrue = token.tokenKind == .keyword(.true)
        let originalText = token.trimmedDescription
        let mutatedText = isTrue ? "false" : "true"

        mutations.append(
            MutationPoint(
                operatorIdentifier: Self.operatorIdentifier,
                filePath: filePath,
                line: token.startLocation(converter: locationConverter).line,
                column: token.startLocation(converter: locationConverter).column,
                utf8Offset: token.positionAfterSkippingLeadingTrivia.utf8Offset,
                originalText: originalText,
                mutatedText: mutatedText,
                replacement: .booleanLiteral,
                description: "\(originalText) → \(mutatedText)"
            )
        )

        return .visitChildren
    }

    private func isUncoveredSwitchPatternLiteral(_ node: BooleanLiteralExprSyntax) -> Bool {
        guard let item = node.ancestorOrSelf(mapping: { $0.as(SwitchCaseItemSyntax.self) }),
            node.position >= item.pattern.position, node.endPosition <= item.pattern.endPosition,
            let switchExpr = item.ancestorOrSelf(mapping: { $0.as(SwitchExprSyntax.self) })
        else { return false }

        for element in switchExpr.cases {
            guard let switchCase = element.as(SwitchCaseSyntax.self) else { return false }
            switch switchCase.label {
            case .default:
                return false
            case .case(let label):
                for other in label.caseItems where other.id != item.id && other.whereClause == nil {
                    if PatternCoverage.covers(other.pattern, item.pattern) { return false }
                }
            }
        }

        return true
    }

    private func isLiteralTrueLoopCondition(_ node: BooleanLiteralExprSyntax) -> Bool {
        guard node.literal.tokenKind == .keyword(.true), let parent = node.parent else { return false }
        if parent.is(RepeatStmtSyntax.self) { return true }
        return parent.is(ConditionElementSyntax.self) && parent.parent?.parent?.is(WhileStmtSyntax.self) == true
    }
}
