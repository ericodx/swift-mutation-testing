import SwiftSyntax

enum StatementContext {
    static func of(utf8Offset: Int, in syntax: SourceFileSyntax) -> String {
        guard let token = syntax.token(at: AbsolutePosition(utf8Offset: utf8Offset)) else { return "" }
        let statement =
            sequence(first: Syntax(token), next: \.parent).first(where: isStatement) ?? Syntax(syntax)
        return NestedBlockEraser().rewrite(statement).tokens(viewMode: .sourceAccurate).map(\.text)
            .joined(separator: " ")
    }

    // MARK: - Private

    private static func isStatement(_ node: Syntax) -> Bool {
        node.is(CodeBlockItemSyntax.self) || node.is(MemberBlockItemSyntax.self) || node.is(SwitchCaseSyntax.self)
    }

    private final class NestedBlockEraser: SyntaxRewriter {
        override func visit(_ node: CodeBlockItemListSyntax) -> CodeBlockItemListSyntax { [] }
        override func visit(_ node: MemberBlockItemListSyntax) -> MemberBlockItemListSyntax { [] }
        override func visit(_ node: SwitchCaseListSyntax) -> SwitchCaseListSyntax { [] }
    }
}
