import SwiftSyntax

struct SuppressionFilter: MutationExclusion {
    private let extractor: SuppressionAnnotationExtractor

    init(warning: OnceWarning = SuppressionDirective.unknownOperatorWarning) {
        extractor = SuppressionAnnotationExtractor(warning: warning)
    }

    func ranges(in syntax: SourceFileSyntax) -> [Range<AbsolutePosition>] {
        extractor.extractSuppressedRanges(from: syntax).map(\.range)
    }

    func ranges(in source: ParsedSource) -> [Range<AbsolutePosition>] {
        suppressedRanges(in: source).map(\.range)
    }

    func filter(_ mutationPoints: [MutationPoint], in source: ParsedSource) -> [MutationPoint] {
        filter(mutationPoints, excluding: suppressedRanges(in: source))
    }

    func filter(_ mutationPoints: [MutationPoint], excluding ranges: [SuppressedRange]) -> [MutationPoint] {
        guard !ranges.isEmpty else { return mutationPoints }

        return mutationPoints.filter { point in !ranges.contains { $0.suppresses(point) } }
    }

    private func suppressedRanges(in source: ParsedSource) -> [SuppressedRange] {
        extractor.extractSuppressedRanges(from: source.syntax, converter: source.locationConverter)
    }
}
