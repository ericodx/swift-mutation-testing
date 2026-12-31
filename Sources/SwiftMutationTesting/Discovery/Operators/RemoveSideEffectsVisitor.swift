import SwiftSyntax

final class RemoveSideEffectsVisitor: MutationSyntaxVisitor, OperatorVisitor {
    static let operatorIdentifier = "RemoveSideEffects"
    static let summary = "Remove side effects"
    static let explanation =
        "Removes a standalone call statement. A survivor usually means the call's effect is not verified."
    static let isLoopRisky = true

    private static let deniedCallee: Set<String> = [
        "print", "debugPrint", "assert", "assertionFailure",
        "precondition", "preconditionFailure", "fatalError",
        "super.init", "self.init",
    ]

    var excludedCalls: Set<String> = []

    override func visit(_ node: CodeBlockItemSyntax) -> SyntaxVisitorContinueKind {
        guard case .expr(let expr) = node.item,
            let callExpr = expr.as(FunctionCallExprSyntax.self)
        else {
            return .visitChildren
        }

        let callee = callExpr.calledExpression.trimmedDescription

        guard !isExcluded(callee) else {
            return .visitChildren
        }

        guard !isSoleStatementOfBody(node) else {
            return .visitChildren
        }

        let location = locationConverter.location(for: node.positionAfterSkippingLeadingTrivia)

        mutations.append(
            MutationPoint(
                operatorIdentifier: Self.operatorIdentifier,
                filePath: filePath,
                line: location.line,
                column: location.column,
                utf8Offset: node.positionAfterSkippingLeadingTrivia.utf8Offset,
                originalText: expr.trimmedDescription,
                mutatedText: "",
                replacement: .removeStatement,
                description: "remove \(callee)()"
            )
        )

        return .visitChildren
    }

    private func isExcluded(_ callee: String) -> Bool {
        Self.deniedCallee.contains(callee) || excludedCalls.contains { callee == $0 || callee.hasSuffix("." + $0) }
    }

    private func isSoleStatementOfBody(_ node: CodeBlockItemSyntax) -> Bool {
        guard let list = node.parent?.as(CodeBlockItemListSyntax.self), list.count == 1,
            let owner = list.parent
        else { return false }

        if owner.is(ClosureExprSyntax.self) || owner.is(AccessorBlockSyntax.self)
            || owner.is(SwitchCaseSyntax.self)
        {
            return true
        }

        guard let block = owner.as(CodeBlockSyntax.self), let holder = block.parent
        else { return false }

        return holder.is(FunctionDeclSyntax.self)
            || holder.is(InitializerDeclSyntax.self)
            || holder.is(DeinitializerDeclSyntax.self)
            || holder.is(AccessorDeclSyntax.self)
    }
}
