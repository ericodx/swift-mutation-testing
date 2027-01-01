enum HostPlatform {

    static let supportsXcode: Bool = {
        #if os(macOS)
            true
        #else
            false
        #endif
    }()

    static let xcodeUnsupported = "Xcode projects are only supported on macOS"
}
