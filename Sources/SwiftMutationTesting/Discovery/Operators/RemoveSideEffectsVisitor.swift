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

        guard !isSoleStatementOfBody(node), !isSoleStatementOfAnExitingBlock(node),
            !isLastStatementOfAValueBody(node)
        else {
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

    private func isSoleStatementOfAnExitingBlock(_ node: CodeBlockItemSyntax) -> Bool {
        guard let list = node.parent?.as(CodeBlockItemListSyntax.self), list.count == 1,
            let owner = list.parent
        else { return false }

        if owner.is(IfConfigClauseSyntax.self) { return Self.yieldsAValue(list) }

        guard let block = owner.as(CodeBlockSyntax.self), let holder = block.parent else { return false }

        if holder.is(GuardStmtSyntax.self) { return true }
        return holder.is(IfExprSyntax.self) && Self.yieldsAValue(list)
    }

    private func isLastStatementOfAValueBody(_ node: CodeBlockItemSyntax) -> Bool {
        guard let list = node.parent?.as(CodeBlockItemListSyntax.self), list.count > 1, list.last?.id == node.id
        else { return false }

        return Self.yieldsAValue(list)
    }

    private static func yieldsAValue(_ list: CodeBlockItemListSyntax) -> Bool {
        guard let owner = list.parent else { return false }

        if let closure = owner.as(ClosureExprSyntax.self) { return yieldsAValue(closure) }
        if owner.is(AccessorBlockSyntax.self) { return true }
        if owner.is(IfConfigClauseSyntax.self) {
            guard let item = owner.parent?.parent?.parent?.as(CodeBlockItemSyntax.self),
                let outer = item.parent?.as(CodeBlockItemListSyntax.self), outer.count == 1
            else { return false }
            return yieldsAValue(outer)
        }

        guard let block = owner.as(CodeBlockSyntax.self), let holder = block.parent else { return false }

        if let function = holder.as(FunctionDeclSyntax.self) { return declaresAValue(function.signature.returnClause) }
        if let accessor = holder.as(AccessorDeclSyntax.self) {
            return accessor.accessorSpecifier.tokenKind == .keyword(.get)
        }
        if let ifExpr = holder.as(IfExprSyntax.self) { return producesAValue(ifExpr) }
        return false
    }

    private static func yieldsAValue(_ closure: ClosureExprSyntax) -> Bool {
        if let returnClause = closure.signature?.returnClause { return declaresAValue(returnClause) }

        guard let call = closure.parent?.as(FunctionCallExprSyntax.self), call.calledExpression.id == closure.id
        else { return false }

        return call.parent?.is(InitializerClauseSyntax.self) == true
    }

    private static func producesAValue(_ ifExpr: IfExprSyntax) -> Bool {
        guard let parent = ifExpr.parent else { return false }

        if parent.is(InitializerClauseSyntax.self) || parent.is(ReturnStmtSyntax.self) { return true }
        if let outer = parent.as(IfExprSyntax.self) { return producesAValue(outer) }

        guard parent.is(ExpressionStmtSyntax.self),
            let list = parent.parent?.parent?.as(CodeBlockItemListSyntax.self), list.count == 1
        else { return false }

        return yieldsAValue(list)
    }

    private static func declaresAValue(_ returnClause: ReturnClauseSyntax?) -> Bool {
        guard let type = returnClause?.type.trimmedDescription else { return false }
        return type != "Void" && type != "()"
    }
}
