import SwiftSyntax

enum PatternCoverage {
    static func covers(_ general: PatternSyntax, _ specific: PatternSyntax) -> Bool {
        let (generalPattern, binds) = unwrapped(general)
        let (specificPattern, _) = unwrapped(specific)

        if generalPattern.is(WildcardPatternSyntax.self) || generalPattern.is(IdentifierPatternSyntax.self) {
            return true
        }

        guard let generalExpr = generalPattern.as(ExpressionPatternSyntax.self)?.expression,
            let specificExpr = specificPattern.as(ExpressionPatternSyntax.self)?.expression
        else { return false }

        return covers(generalExpr, specificExpr, binds: binds)
    }

    private static func unwrapped(_ pattern: PatternSyntax) -> (PatternSyntax, Bool) {
        guard let binding = pattern.as(ValueBindingPatternSyntax.self) else { return (pattern, false) }
        return (binding.pattern, true)
    }

    private static func covers(_ general: ExprSyntax, _ specific: ExprSyntax, binds: Bool) -> Bool {
        if general.is(DiscardAssignmentExprSyntax.self) || general.is(PatternExprSyntax.self) { return true }
        if binds, general.is(DeclReferenceExprSyntax.self) { return true }
        if general.trimmedDescription == specific.trimmedDescription { return true }

        if let tuple = general.as(TupleExprSyntax.self), let other = specific.as(TupleExprSyntax.self) {
            return covers(Array(tuple.elements), Array(other.elements), binds: binds)
        }

        if let call = general.as(FunctionCallExprSyntax.self), let other = specific.as(FunctionCallExprSyntax.self) {
            return call.calledExpression.trimmedDescription == other.calledExpression.trimmedDescription
                && covers(Array(call.arguments), Array(other.arguments), binds: binds)
        }

        if general.is(MemberAccessExprSyntax.self), let call = specific.as(FunctionCallExprSyntax.self) {
            return general.trimmedDescription == call.calledExpression.trimmedDescription
        }

        return false
    }

    private static func covers(_ general: [LabeledExprSyntax], _ specific: [LabeledExprSyntax], binds: Bool) -> Bool {
        guard general.count == specific.count else { return false }
        return zip(general, specific).allSatisfy { pair in
            pair.0.label?.text == pair.1.label?.text && covers(pair.0.expression, pair.1.expression, binds: binds)
        }
    }
}
