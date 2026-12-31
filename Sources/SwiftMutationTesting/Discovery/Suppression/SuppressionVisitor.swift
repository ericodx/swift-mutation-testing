import SwiftSyntax

final class SuppressionVisitor: SyntaxVisitor {
    static let attributeName = "SwiftMutationTestingDisabled"

    private let converter: SourceLocationConverter
    private let warning: OnceWarning
    private(set) var suppressedRanges: [SuppressedRange] = []

    init(converter: SourceLocationConverter, warning: OnceWarning = SuppressionDirective.unknownOperatorWarning) {
        self.converter = converter
        self.warning = warning
        super.init(viewMode: .sourceAccurate)
    }

    override func visit(_ node: FunctionDeclSyntax) -> SyntaxVisitorContinueKind {
        declaration(node, attributes: node.attributes)
    }

    override func visit(_ node: InitializerDeclSyntax) -> SyntaxVisitorContinueKind {
        declaration(node, attributes: node.attributes)
    }

    override func visit(_ node: DeinitializerDeclSyntax) -> SyntaxVisitorContinueKind {
        declaration(node, attributes: node.attributes)
    }

    override func visit(_ node: SubscriptDeclSyntax) -> SyntaxVisitorContinueKind {
        declaration(node, attributes: node.attributes)
    }

    override func visit(_ node: ClassDeclSyntax) -> SyntaxVisitorContinueKind {
        declaration(node, attributes: node.attributes)
    }

    override func visit(_ node: StructDeclSyntax) -> SyntaxVisitorContinueKind {
        declaration(node, attributes: node.attributes)
    }

    override func visit(_ node: EnumDeclSyntax) -> SyntaxVisitorContinueKind {
        declaration(node, attributes: node.attributes)
    }

    override func visit(_ node: ActorDeclSyntax) -> SyntaxVisitorContinueKind {
        declaration(node, attributes: node.attributes)
    }

    override func visit(_ node: ExtensionDeclSyntax) -> SyntaxVisitorContinueKind {
        declaration(node, attributes: node.attributes)
    }

    override func visit(_ node: VariableDeclSyntax) -> SyntaxVisitorContinueKind {
        declaration(node, attributes: node.attributes)
    }

    override func visit(_ token: TokenSyntax) -> SyntaxVisitorContinueKind {
        for (piece, position) in comments(of: token) {
            guard let directive = directive(in: piece), directive.kind == .disableNextLine else { continue }
            suppressLine(after: position, operators: directive.operators)
        }
        return .visitChildren
    }

    // MARK: - Private

    private func declaration(_ node: some SyntaxProtocol, attributes: AttributeListSyntax) -> SyntaxVisitorContinueKind
    {
        let range = node.positionAfterSkippingLeadingTrivia ..< node.endPositionBeforeTrailingTrivia
        for piece in node.leadingTrivia {
            guard let directive = directive(in: piece), directive.kind == .disable else { continue }
            suppressedRanges.append(SuppressedRange(range: range, operators: directive.operators))
        }
        if hasDisablingAttribute(attributes) {
            suppressedRanges.append(SuppressedRange(range: range, operators: nil))
        }
        return .visitChildren
    }

    private func directive(in piece: TriviaPiece) -> SuppressionDirective? {
        SuppressionDirective.parse(piece, warning: warning)
    }

    private func hasDisablingAttribute(_ attributes: AttributeListSyntax) -> Bool {
        attributes.contains { element in
            guard case .attribute(let attribute) = element,
                let name = attribute.attributeName.as(IdentifierTypeSyntax.self)
            else { return false }
            return name.name.text == Self.attributeName
        }
    }

    private func comments(of token: TokenSyntax) -> [(TriviaPiece, AbsolutePosition)] {
        var found: [(TriviaPiece, AbsolutePosition)] = []
        var position = token.position
        for piece in token.leadingTrivia {
            found.append((piece, position))
            position = position.advanced(by: piece.sourceLength.utf8Length)
        }
        position = token.endPositionBeforeTrailingTrivia
        for piece in token.trailingTrivia {
            found.append((piece, position))
            position = position.advanced(by: piece.sourceLength.utf8Length)
        }
        return found
    }

    private func suppressLine(after position: AbsolutePosition, operators: Set<String>?) {
        let line = converter.location(for: position).line + 1
        let start = converter.position(ofLine: line, column: 1)
        let end = converter.position(ofLine: line + 1, column: 1)
        if start < end {
            suppressedRanges.append(SuppressedRange(range: start ..< end, operators: operators))
        }
    }
}
