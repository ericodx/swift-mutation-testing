#if !canImport(IOKit)
    extension SleepInhibitor {
        typealias Assertion = Void

        static func acquire(reason _: String) -> Assertion {}

        static func release(_: Assertion) {}
    }
#endif
