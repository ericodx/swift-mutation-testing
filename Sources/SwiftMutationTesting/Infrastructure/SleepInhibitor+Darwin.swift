#if canImport(IOKit)
    import Foundation
    import IOKit.pwr_mgt

    extension SleepInhibitor {
        typealias Assertion = IOPMAssertionID

        static func acquire(reason: String) -> Assertion {
            var id: IOPMAssertionID = 0
            _ = IOPMAssertionCreateWithName(
                kIOPMAssertionTypePreventSystemSleep as CFString,
                IOPMAssertionLevel(kIOPMAssertionLevelOn),
                reason as CFString,
                &id
            )

            return id
        }

        static func release(_ assertion: Assertion) {
            IOPMAssertionRelease(assertion)
        }
    }
#endif
