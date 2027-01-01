import SwiftSyntax

final class SwapSwitchCaseBodiesVisitor: MutationSyntaxVisitor, OperatorVisitor {
    static let operatorIdentifier = "SwapSwitchCaseBodies"
    static let summary = "Swap the bodies of two adjacent switch cases"
    static let explanation =
        "Swaps the bodies of two adjacent cases of a switch whose patterns bind nothing. "
        + "A survivor usually means only one of the two cases is exercised, or neither outcome is checked."

    private let bytes: [UInt8]

    required init(source: ParsedSource) {
        bytes = Array(source.file.content.utf8)
        super.init(source: source)
    }

    override func visit(_ node: SwitchExprSyntax) -> SyntaxVisitorContinueKind {
        let cases = node.cases.compactMap { $0.as(SwitchCaseSyntax.self) }

        for (first, second) in zip(cases, cases.dropFirst()) {
            let firstBody = first.statements.trimmedDescription
            let secondBody = second.statements.trimmedDescription
            guard firstBody != secondBody, let firstPattern = Self.eligiblePattern(of: first),
                let secondPattern = Self.eligiblePattern(of: second)
            else { continue }

            let start = first.statements.positionAfterSkippingLeadingTrivia
            let between = text(
                from: first.statements.endPositionBeforeTrailingTrivia,
                to: second.statements.positionAfterSkippingLeadingTrivia
            )
            let location = locationConverter.location(for: start)

            mutations.append(
                MutationPoint(
                    operatorIdentifier: Self.operatorIdentifier,
                    filePath: filePath,
                    line: location.line,
                    column: location.column,
                    utf8Offset: start.utf8Offset,
                    originalText: firstBody + between + secondBody,
                    mutatedText: secondBody + between + firstBody,
                    replacement: .swapCaseBodies,
                    description: "swap the bodies of case \(firstPattern) and case \(secondPattern)"
                )
            )
        }

        return .visitChildren
    }

    private static func eligiblePattern(of switchCase: SwitchCaseSyntax) -> String? {
        guard let label = switchCase.label.as(SwitchCaseLabelSyntax.self), label.caseItems.count == 1,
            let item = label.caseItems.first, item.whereClause == nil, !switchCase.statements.isEmpty
        else { return nil }

        let bindsAValue = item.pattern.tokens(viewMode: .sourceAccurate).contains {
            $0.tokenKind == .keyword(.let) || $0.tokenKind == .keyword(.var)
        }
        let fallsThrough = switchCase.statements.tokens(viewMode: .sourceAccurate).contains {
            $0.tokenKind == .keyword(.fallthrough)
        }
        return bindsAValue || fallsThrough ? nil : item.pattern.trimmedDescription
    }

    private func text(from start: AbsolutePosition, to end: AbsolutePosition) -> String {
        String(decoding: bytes[start.utf8Offset ..< end.utf8Offset], as: UTF8.self)
    }
}
