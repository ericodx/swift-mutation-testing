import SwiftParser
import SwiftSyntax

struct DispatchEndings {
    private let converter: SourceLocationConverter
    private let dispatches: [DispatchSwitch]

    init(source: String) {
        let syntax = Parser.parse(source: source)
        converter = SourceLocationConverter(fileName: "", tree: syntax)
        let collector = DispatchCollector(viewMode: .sourceAccurate)
        collector.walk(syntax)
        dispatches = collector.dispatches
    }

    func mutantIDs(endingAt line: Int, among ids: Set<String>) -> Set<String> {
        var found = Set<String>()
        for dispatch in dispatches where endsAt(line, dispatch) {
            found.formUnion(dispatch.mutantIDs.filter(ids.contains))
        }
        return found
    }

    private func endsAt(_ line: Int, _ dispatch: DispatchSwitch) -> Bool {
        if lineOf(dispatch.node.rightBrace) == line { return true }

        var enclosing: Syntax? = Syntax(dispatch.node).parent
        while let node = enclosing, Self.isStatementWrapper(node) {
            enclosing = node.parent
        }
        guard let closing = enclosing?.lastToken(viewMode: .sourceAccurate), closing.tokenKind == .rightBrace
        else { return false }

        return lineOf(closing) == line
    }

    private static func isStatementWrapper(_ node: Syntax) -> Bool {
        node.is(ExpressionStmtSyntax.self) || node.is(CodeBlockItemSyntax.self) || node.is(CodeBlockItemListSyntax.self)
    }

    private func lineOf(_ token: TokenSyntax) -> Int {
        token.startLocation(converter: converter).line
    }
}

private struct DispatchSwitch {
    let node: SwitchExprSyntax
    let mutantIDs: [String]
}

private final class DispatchCollector: SyntaxVisitor {
    private(set) var dispatches: [DispatchSwitch] = []

    override func visit(_ node: SwitchExprSyntax) -> SyntaxVisitorContinueKind {
        guard let subject = node.subject.as(DeclReferenceExprSyntax.self),
            subject.baseName.text.hasPrefix(SupportDeclarations.identifierPrefix)
        else {
            return .visitChildren
        }

        let ids = node.cases.compactMap { element -> [String]? in
            guard let switchCase = element.as(SwitchCaseSyntax.self),
                let label = switchCase.label.as(SwitchCaseLabelSyntax.self)
            else { return nil }
            return label.caseItems.compactMap {
                $0.pattern.as(ExpressionPatternSyntax.self)?.expression.as(StringLiteralExprSyntax.self)?
                    .representedLiteralValue
            }
        }
        dispatches.append(DispatchSwitch(node: node, mutantIDs: ids.flatMap { $0 }))
        return .visitChildren
    }
}
