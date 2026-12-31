import Foundation

enum BuildError: Error, Equatable, LocalizedError {
    case compilationFailed(output: String)
    case timedOut(seconds: Double, output: String)
    case xctestrunNotFound
    case severalXctestruns(names: [String])

    var errorDescription: String? {
        switch self {
        case .compilationFailed(let output):
            var message = "Build failed. The schematized source could not be compiled."
            if !output.isEmpty { message = output + "\n" + message }
            return message

        case .timedOut(let seconds, let output):
            var message = "Build did not finish within \(Int(seconds))s. Raise --build-timeout."
            if !output.isEmpty { message = output + "\n" + message }
            return message

        case .xctestrunNotFound:
            return "xctestrun file not found after build."

        case .severalXctestruns(let names):
            return "The build left several .xctestrun files and none is the default test plan: "
                + names.joined(separator: ", ")
                + ". Pass --xcodebuild-arg -testPlan --xcodebuild-arg <name> to choose one."
        }
    }

    static func == (lhs: BuildError, rhs: BuildError) -> Bool {
        switch (lhs, rhs) {
        case (.compilationFailed, .compilationFailed): return true
        case (.timedOut, .timedOut): return true
        case (.xctestrunNotFound, .xctestrunNotFound): return true
        case (.severalXctestruns(let lhs), .severalXctestruns(let rhs)): return lhs == rhs
        default: return false
        }
    }
}
