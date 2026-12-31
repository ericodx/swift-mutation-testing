import SwiftSyntax

struct SuppressionDirective: Equatable {
    enum Kind: String {
        case disable = "swift-mutation-testing:disable"
        case disableNextLine = "swift-mutation-testing:disable-next-line"
    }

    static let knownOperators = Set(OperatorRegistry.allOperatorNames)
    static let unknownOperatorWarning = OnceWarning()

    let kind: Kind
    let operators: Set<String>?

    static func parse(_ piece: TriviaPiece, warning: OnceWarning = unknownOperatorWarning) -> SuppressionDirective? {
        guard case .lineComment(let text) = piece else { return nil }
        let body = text.dropFirst(2).drop { $0 == " " || $0 == "\t" }
        let word = body.prefix { !$0.isWhitespace }
        guard let kind = Kind(rawValue: String(word)) else { return nil }

        return SuppressionDirective(kind: kind, operators: operators(in: body.dropFirst(word.count), warning: warning))
    }

    // MARK: - Private

    private static func operators(in rest: Substring, warning: OnceWarning) -> Set<String>? {
        var named: Set<String> = []
        for token in rest.split(whereSeparator: { $0.isWhitespace || $0 == "," }) {
            let name = token.last == ":" ? token.dropLast() : token
            guard knownOperators.contains(String(name)) else {
                warnIfMisspelled(String(name), warning: warning)
                break
            }
            named.insert(String(name))
            if name.count < token.count { break }
        }
        return named.isEmpty ? nil : named
    }

    private static func warnIfMisspelled(_ token: String, warning: OnceWarning) {
        guard token.first?.isUppercase == true,
            let closest = knownOperators.min(by: { EditDistance.between($0, token) < EditDistance.between($1, token) }),
            EditDistance.between(closest, token) <= 2
        else { return }

        warning("Warning: unknown operator '\(token)' in a suppression directive; did you mean '\(closest)'?")
    }
}
