import SwiftSyntax

final class RemoveVoidFunctionBodyVisitor: MutationSyntaxVisitor, OperatorVisitor {
    static let operatorIdentifier = "RemoveVoidFunctionBody"
    static let summary = "Remove the body of a Void function"
    static let explanation =
        "Empties the body of a function that returns nothing. "
        + "A survivor usually means no test observes what the function does."

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        guard let body = node.body, !body.statements.isEmpty,
            Self.returnsVoid(node.signature), !Self.isExcluded(node)
        else {
            return .visitChildren
        }

        let start = body.statements.positionAfterSkippingLeadingTrivia
        let location = locationConverter.location(for: start)

        mutations.append(
            MutationPoint(
                operatorIdentifier: Self.operatorIdentifier,
                filePath: filePath,
                line: location.line,
                column: location.column,
                utf8Offset: start.utf8Offset,
                originalText: body.statements.trimmedDescription,
                mutatedText: "",
                replacement: .removeStatement,
                description: "empty the body of \(node.name.text)()"
            )
        )

        return .visitChildren
    }

    private static func returnsVoid(_ signature: FunctionSignatureSyntax) -> Bool {
        guard let type = signature.returnClause?.type else { return true }
        if let identifier = type.as(IdentifierTypeSyntax.self) {
            return identifier.name.text == "Void" && identifier.genericArgumentClause == nil
        }
        return type.as(TupleTypeSyntax.self)?.elements.isEmpty == true
    }

    private static func isExcluded(_ node: FunctionDeclSyntax) -> Bool {
        let specifier = node.signature.effectSpecifiers?.throwsClause?.throwsSpecifier
        let rethrowsErrors = specifier?.tokenKind == .keyword(.rethrows)
        let discardsResult = node.attributes.contains {
            $0.as(AttributeSyntax.self)?.attributeName.trimmedDescription == "discardableResult"
        }
        return rethrowsErrors || discardsResult
    }
}
