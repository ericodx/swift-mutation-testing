struct BaselineEntry: Sendable, Codable, Equatable {
    let fingerprint: String
    let file: String
    let line: Int
    let operatorIdentifier: String
    let original: String
    let replacement: String
    let status: String

    enum CodingKeys: String, CodingKey {
        case fingerprint, file, line, original, replacement, status
        case operatorIdentifier = "operator"
    }

    var positionKey: String {
        Self.positionKey(
            file: file, line: line, operatorIdentifier: operatorIdentifier, original: original, replacement: replacement
        )
    }

    static func positionKey(
        file: String, line: Int, operatorIdentifier: String, original: String, replacement: String
    ) -> String {
        [file, String(line), operatorIdentifier, original, replacement].joined(separator: "\u{0}")
    }
}
