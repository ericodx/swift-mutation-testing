import Foundation

#if canImport(Darwin)
    import Darwin
#elseif canImport(Glibc)
    import Glibc
#elseif canImport(Musl)
    import Musl
#endif

enum SystemCalls {

    typealias Kill = @Sendable (pid_t, Int32) -> Int32

    static let kill: Kill = { pid, signal in
        #if canImport(Darwin)
            Darwin.kill(pid, signal)
        #elseif canImport(Glibc)
            Glibc.kill(pid, signal)
        #else
            Musl.kill(pid, signal)
        #endif
    }

    #if canImport(Darwin)
        typealias Sysctl = (
            UnsafeMutablePointer<Int32>?, UInt32, UnsafeMutableRawPointer?,
            UnsafeMutablePointer<Int>?, UnsafeMutableRawPointer?, Int
        ) -> Int32
    #endif
}
