import Foundation
import Testing

@testable import SwiftMutationTesting

#if canImport(Glibc)
    import Glibc
#elseif canImport(Darwin)
    import Darwin
#endif

@Suite("CoverageStream")
struct CoverageStreamTests {

    @Test("Given a directory, when a stream is made, then a FIFO exists there until it is removed")
    func aStreamIsAFIFO() throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }

        let stream = try CoverageStream.make(in: dir)

        var status = stat()
        #expect(stat(stream.url.path, &status) == 0)
        #expect(status.st_mode & S_IFMT == S_IFIFO)
        stream.remove()
        #expect(!FileManager.default.fileExists(atPath: stream.url.path))
    }

    @Test("Given a writer, when the stream is drained, then everything written comes back once the writer closes")
    func drainingReturnsWhatWasWritten() async throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }
        let stream = try CoverageStream.make(in: dir)
        defer { stream.remove() }
        let drain = stream.drain()
        let path = stream.url.path

        let writer = Task.detached {
            let descriptor = open(path, O_WRONLY)
            for line in ["first\n", "second\n"] {
                _ = line.withCString { write(descriptor, $0, strlen($0)) }
                usleep(50_000)
            }
            close(descriptor)
        }
        await writer.value

        #expect(await drain.value == "first\nsecond\n")
    }

    @Test("Given no writer ever connects, when the stream is released, then draining ends with nothing")
    func releasingEndsAnIdleDrain() async throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }
        let stream = try CoverageStream.make(in: dir)
        defer { stream.remove() }

        let drain = stream.drain()
        stream.release()

        #expect(await drain.value == "")
    }

    @Test("Given a directory that does not exist, when a stream is made, then it throws")
    func aMissingDirectoryThrows() throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }

        #expect(throws: (any Error).self) {
            try CoverageStream.make(in: dir.appendingPathComponent("missing"))
        }
    }

    @Test("Given a stream removed before it is drained, when drained, then nothing comes back")
    func drainingARemovedStreamReturnsNothing() async throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }
        let stream = try CoverageStream.make(in: dir)
        stream.remove()

        #expect(await stream.drain().value == "")
    }

    @Test("Given a writer that writes nothing, when the stream is released, then draining ends with nothing")
    func aSilentWriterEndsWithNothing() async throws {
        let dir = try FileHelpers.makeTemporaryDirectory()
        defer { FileHelpers.cleanup(dir) }
        let stream = try CoverageStream.make(in: dir)
        defer { stream.remove() }
        let drain = stream.drain()
        let path = stream.url.path

        await Task.detached {
            let descriptor = open(path, O_WRONLY)
            usleep(50_000)
            close(descriptor)
        }.value
        usleep(300_000)
        stream.release()

        #expect(await drain.value == "")
    }
}
