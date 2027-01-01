import SwiftSyntax

enum OperandNeighbours {
    static func hasOperand(around token: TokenSyntax, matching predicate: (ExprSyntax) -> Bool) -> Bool {
        guard let operatorExpr = token.parent?.as(BinaryOperatorExprSyntax.self),
            let elements = operatorExpr.parent?.as(ExprListSyntax.self)
        else { return false }

        let items = Array(elements)

        guard let operatorIndex = items.firstIndex(where: { $0.position == operatorExpr.position })
        else { return false }

        let neighbours = [operatorIndex - 1, operatorIndex + 1].filter { items.indices.contains($0) }
        return neighbours.contains { predicate(items[$0]) }
    }

    static func hasBothOperands(around token: TokenSyntax) -> Bool {
        guard let operatorExpr = token.parent?.as(BinaryOperatorExprSyntax.self),
            let elements = operatorExpr.parent?.as(ExprListSyntax.self)
        else { return false }

        let items = Array(elements)

        guard let operatorIndex = items.firstIndex(where: { $0.position == operatorExpr.position })
        else { return false }

        return operatorIndex > items.startIndex && operatorIndex + 1 < items.endIndex
    }

    static func rightOperand(of token: TokenSyntax) -> ExprSyntax? {
        guard let operatorExpr = token.parent?.as(BinaryOperatorExprSyntax.self),
            let elements = operatorExpr.parent?.as(ExprListSyntax.self)
        else { return nil }

        let items = Array(elements)

        guard let operatorIndex = items.firstIndex(where: { $0.position == operatorExpr.position }),
            items.indices.contains(operatorIndex + 1)
        else { return nil }

        return items[operatorIndex + 1]
    }
}
