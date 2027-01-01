import Foundation

enum StandardError {

    @TaskLocal static var capture: StandardOutput.Capture?

    static func write(_ line: String) {
        if let capture {
            capture.append(line + "\n")
        } else {
            FileHandle.standardError.write(Data((line + "\n").utf8))
        }
    }
}
