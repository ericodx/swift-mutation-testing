import SwiftSyntax

final class TypeScopeVisitor: SyntaxVisitor {
    init() {
        super.init(viewMode: .sourceAccurate)
    }

    private(set) var scopes: [FunctionBodyScope] = []
    private var excludedRanges: [Range<Int>] = []

    var functionScopes: FunctionBodyScopes {
        FunctionBodyScopes(scopes: scopes, excludedRanges: excludedRanges)
    }

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        record(body: node.body, returnsValue: Self.returnsValue(node.signature.returnClause))
        return .visitChildren
    }

    override func visit(_ node: InitializerDeclSyntax) -> SyntaxVisitorContinueKind {
        record(body: node.body)
        return .visitChildren
    }

    override func visit(_ node: DeinitializerDeclSyntax) -> SyntaxVisitorContinueKind {
        record(body: node.body)
        return .visitChildren
    }

    override func visit(_ node: AccessorDeclSyntax) -> SyntaxVisitorContinueKind {
        record(body: node.body, returnsValue: node.accessorSpecifier.tokenKind == .keyword(.get))
        return .visitChildren
    }

    override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
        guard node.parent?.is(MemberBlockItemSyntax.self) == true else { return .visitChildren }

        // A local type's property must not inherit an enclosing function's scope.
        exclude(Syntax(node))
        for binding in node.bindings {
            if let initializer = binding.initializer {
                _ = scanPropertySubtree(Syntax(initializer.value))
            }
            if let block = binding.accessorBlock, case .getter(let statements) = block.accessors {
                recordPropertyBodyIfEligible(statements: statements, replacementRange: block.trimmedRange)
            }
        }
        return .visitChildren
    }

    // MARK: - Property body eligibility

    private func recordPropertyBodyIfEligible(
        statements: CodeBlockItemListSyntax, replacementRange: Range<AbsolutePosition>
    ) {
        let hasOwnedValueReturn = scanPropertySubtree(Syntax(statements))
        guard hasOwnedValueReturn else { return }
        record(replacementRange: replacementRange, statements: statements, shape: .statements)
    }

    // Scans for nested closures and excluded boundaries, returning whether this body owns a value return.
    private func scanPropertySubtree(_ node: Syntax) -> Bool {
        if let closure = node.as(ClosureExprSyntax.self) {
            exclude(node)
            recordPropertyBodyIfEligible(statements: closure.statements, replacementRange: closure.statements.range)
            return false
        }
        if Self.isPropertyScanBoundary(node) {
            exclude(node)
            return false
        }

        var hasValueReturn = node.as(ReturnStmtSyntax.self)?.expression != nil
        for child in node.children(viewMode: .sourceAccurate) {
            if scanPropertySubtree(child) {
                hasValueReturn = true
            }
        }
        return hasValueReturn
    }

    private static func isPropertyScanBoundary(_ node: Syntax) -> Bool {
        switch node.kind {
        case .functionDecl, .memberBlock, .accessorBlock, .macroExpansionExpr, .macroExpansionDecl, .attribute:
            return true
        default:
            return false
        }
    }

    // MARK: - Scope recording

    private func exclude(_ node: Syntax) {
        excludedRanges.append(node.position.utf8Offset ..< node.endPosition.utf8Offset)
    }

    private func record(body: CodeBlockSyntax?, returnsValue: Bool = false) {
        guard let body else { return }
        record(
            replacementRange: body.range,
            statements: body.statements,
            shape: Self.shape(of: body.statements, returnsValue: returnsValue)
        )
    }

    private func record(
        replacementRange: Range<AbsolutePosition>,
        statements: CodeBlockItemListSyntax,
        shape: FunctionBodyShape
    ) {
        scopes.append(
            FunctionBodyScope(
                bodyStartOffset: replacementRange.lowerBound.utf8Offset,
                bodyEndOffset: replacementRange.upperBound.utf8Offset,
                statementsStartOffset: statements.position.utf8Offset,
                statementsEndOffset: statements.endPosition.utf8Offset,
                shape: shape
            )
        )
    }

    // MARK: - Body shape

    private static func shape(of statements: CodeBlockItemListSyntax, returnsValue: Bool) -> FunctionBodyShape {
        guard let expression = singleExpression(in: statements) else { return .statements }

        if expression.is(IfExprSyntax.self) || expression.is(SwitchExprSyntax.self) {
            return isConditionalExpression(expression) ? .conditional(returnsValue: returnsValue) : .statements
        }

        return returnsValue ? .expression : .statements
    }

    private static func singleExpression(in statements: CodeBlockItemListSyntax) -> ExprSyntax? {
        guard statements.count == 1, let item = statements.first?.item else { return nil }

        switch item {
        case .expr(let expr): return expr
        case .stmt(let stmt): return stmt.as(ExpressionStmtSyntax.self)?.expression
        case .decl: return nil
        }
    }

    private static func isConditionalExpression(_ expression: ExprSyntax) -> Bool {
        if let switchExpr = expression.as(SwitchExprSyntax.self) {
            return switchExpr.cases.allSatisfy { element in
                guard case .switchCase(let switchCase) = element else { return false }
                return isSingleExpression(switchCase.statements)
            }
        }

        guard let ifExpr = expression.as(IfExprSyntax.self), isSingleExpression(ifExpr.body.statements) else {
            return false
        }

        switch ifExpr.elseBody {
        case .codeBlock(let block): return isSingleExpression(block.statements)
        case .ifExpr(let nested): return isConditionalExpression(ExprSyntax(nested))
        case nil: return false
        }
    }

    private static func isSingleExpression(_ statements: CodeBlockItemListSyntax) -> Bool {
        guard statements.count == 1, let item = statements.first?.item else { return false }

        switch item {
        case .expr:
            return true
        case .stmt(let stmt):
            return stmt.as(ExpressionStmtSyntax.self).map { isConditionalExpression($0.expression) } ?? false
        case .decl:
            return false
        }
    }

    private static func returnsValue(_ returnClause: ReturnClauseSyntax?) -> Bool {
        guard let type = returnClause?.type.trimmedDescription else { return false }
        return type != "Void" && type != "()"
    }
}
