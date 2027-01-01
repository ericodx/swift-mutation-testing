import Foundation

#if canImport(Glibc)
    import Glibc
#elseif canImport(Darwin)
    import Darwin
#endif

struct CoverageStream: Sendable {
    let url: URL
    private let released: Latch

    private static let pollMicroseconds: useconds_t = 20_000

    private init(url: URL) {
        self.url = url
        released = Latch()
    }

    static func make(in directory: URL) throws -> CoverageStream {
        let url = directory.appendingPathComponent("coverage-\(UUID().uuidString).fifo")
        guard mkfifo(url.path, 0o600) == 0 else { throw CocoaError(.fileWriteUnknown) }
        return CoverageStream(url: url)
    }

    func drain() -> Task<String, Never> {
        let path = url.path
        let released = released
        return Task {
            await withCheckedContinuation { continuation in
                DispatchQueue.global(qos: .utility).async {
                    continuation.resume(returning: Self.readAll(at: path, until: released))
                }
            }
        }
    }

    func release() {
        released.mark()
    }

    func remove() {
        unlink(url.path)
    }

    private static func readAll(at path: String, until released: Latch) -> String {
        let descriptor = open(path, O_RDONLY | O_NONBLOCK)
        guard descriptor >= 0 else { return "" }
        defer { close(descriptor) }

        var bytes: [UInt8] = []
        var buffer = [UInt8](repeating: 0, count: 65_536)
        var connected = false

        while true {
            let count = read(descriptor, &buffer, buffer.count)
            if count > 0 {
                bytes += buffer[..<count]
                connected = true
                continue
            }
            if released.value || (count == 0 && connected) { break }
            usleep(pollMicroseconds)
        }
        return String(decoding: bytes, as: UTF8.self)
    }
}

private final class Latch: @unchecked Sendable {
    private let lock = NSLock()
    private var marked = false

    var value: Bool {
        lock.withLock { marked }
    }

    func mark() {
        lock.withLock { marked = true }
    }
}
