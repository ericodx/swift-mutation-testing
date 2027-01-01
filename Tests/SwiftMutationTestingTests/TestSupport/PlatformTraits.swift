import Testing

private let isMacOS: Bool = {
    #if os(macOS)
        true
    #else
        false
    #endif
}()

private let isLinux: Bool = {
    #if os(Linux)
        true
    #else
        false
    #endif
}()

extension Trait where Self == ConditionTrait {
    static var macOSOnly: Self {
        .enabled(if: isMacOS, "requires macOS")
    }

    static var linuxOnly: Self {
        .enabled(if: isLinux, "requires Linux")
    }
}
