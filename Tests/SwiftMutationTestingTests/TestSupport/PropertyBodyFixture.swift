import Foundation
import Testing

enum PropertyBodyFixture {
    static let returnedClosures = [
        "{ outer && true }",
        "{ [flag = true] in return outer && flag }",
    ]

    static func getter(returning closure: String) -> String {
        "struct S { var check: () -> Bool { let outer = false; return \(closure) } }"
    }

    static let code = """
        final class Bounds {
            enum Verdict { case accept, reject }
            struct Check { let evaluate: (Int) -> Verdict }

            let limit = 3
            let current = 2
            let cache = false

            // The next index must satisfy 0 ≤ next < limit.
            var canAdvance: Bool {
                let next = current + 1
                return next >= 0 && next < limit
            }

            lazy var check = Check(evaluate: { [weak self] (value: Int) -> Verdict in
                guard let self else { return .reject }
                if value > 0 {
                    switch value {
                    case 1: return .accept
                    default: return value == self.limit ? .accept : .reject
                    }
                }
                return .reject
            })

            var ready: () async -> Bool {
                { [cache] () async -> Bool in
                    let enabled = true
                    return enabled && cache
                }
            }
        }
        """

    static func offset(before text: String) throws -> Int {
        let range = try #require(code.range(of: text))
        return code[..<range.lowerBound].utf8.count
    }

    static func sites() throws -> (getter: Int, stored: Int, returned: Int) {
        // SwiftSyntax includes the newline after each 'in' in the statement list.
        (
            getter: try offset(before: "{\n        let next"),
            stored: try offset(before: "\n        guard let self"),
            returned: try offset(before: "\n            let enabled")
        )
    }
}
