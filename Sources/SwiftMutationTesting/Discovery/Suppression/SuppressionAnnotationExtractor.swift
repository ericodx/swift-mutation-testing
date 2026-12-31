import SwiftSyntax

struct SuppressionAnnotationExtractor: Sendable {
    private let warning: OnceWarning

    init(warning: OnceWarning = SuppressionDirective.unknownOperatorWarning) {
        self.warning = warning
    }

    func extractSuppressedRanges(
        from syntax: SourceFileSyntax, converter: SourceLocationConverter? = nil
    ) -> [SuppressedRange] {
        let visitor = SuppressionVisitor(
            converter: converter ?? SourceLocationConverter(fileName: "", tree: syntax), warning: warning
        )
        visitor.walk(syntax)
        return visitor.suppressedRanges
    }
}
