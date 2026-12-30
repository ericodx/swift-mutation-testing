import Testing

@testable import SwiftMutationTesting

@Suite("BuildError")
struct BuildErrorTests {
    @Test("Given compilationFailed with output, when errorDescription accessed, then includes output and message")
    func compilationFailedWithOutput() {
        let error = BuildError.compilationFailed(output: "error: missing semicolon")
        #expect(error.errorDescription?.contains("missing semicolon") == true)
        #expect(error.errorDescription?.contains("Build failed") == true)
    }

    @Test("Given compilationFailed with empty output, when errorDescription accessed, then it says the build failed")
    func compilationFailedEmptyOutput() {
        let error = BuildError.compilationFailed(output: "")
        #expect(error.errorDescription == "Build failed. The schematized source could not be compiled.")
    }

    @Test("Given timedOut with output, when errorDescription accessed, then names the limit and the flag to raise")
    func timedOutWithOutput() {
        let error = BuildError.timedOut(seconds: 120, output: "compiling Foo.swift")
        #expect(error.errorDescription?.contains("compiling Foo.swift") == true)
        #expect(error.errorDescription?.contains("did not finish within 120s") == true)
        #expect(error.errorDescription?.contains("--build-timeout") == true)
    }

    @Test("Given timedOut and compilationFailed, when compared, then they are not equal")
    func timedOutIsNotCompilationFailed() {
        #expect(BuildError.timedOut(seconds: 1, output: "") != BuildError.compilationFailed(output: ""))
    }

    @Test("Given xctestrunNotFound, when errorDescription accessed, then returns expected message")
    func xctestrunNotFound() {
        let error = BuildError.xctestrunNotFound
        #expect(error.errorDescription == "xctestrun file not found after build.")
    }

    @Test("Given two compilationFailed errors, when compared, then they are equal")
    func compilationFailedEquality() {
        let lhs = BuildError.compilationFailed(output: "a")
        let rhs = BuildError.compilationFailed(output: "b")
        #expect(lhs == rhs)
    }

    @Test("Given compilationFailed and xctestrunNotFound, when compared, then they are not equal")
    func differentCasesNotEqual() {
        let lhs = BuildError.compilationFailed(output: "a")
        let rhs = BuildError.xctestrunNotFound
        #expect(lhs != rhs)
    }

    @Test("Given severalXctestruns, when errorDescription accessed, then it names the files and the flag to choose")
    func severalXctestrunsNamesTheFiles() {
        let error = BuildError.severalXctestruns(names: ["App_Full.xctestrun", "App_Smoke.xctestrun"])
        #expect(
            error.errorDescription
                == "The build left several .xctestrun files and none is the default test plan: "
                + "App_Full.xctestrun, App_Smoke.xctestrun. "
                + "Pass --xcodebuild-arg -testPlan --xcodebuild-arg <name> to choose one."
        )
    }

    @Test("Given two severalXctestruns errors, when compared, then they are equal only with the same names")
    func severalXctestrunsEquality() {
        let names = ["a.xctestrun", "b.xctestrun"]
        #expect(BuildError.severalXctestruns(names: names) == BuildError.severalXctestruns(names: names))
        #expect(BuildError.severalXctestruns(names: names) != BuildError.severalXctestruns(names: ["a.xctestrun"]))
        #expect(BuildError.severalXctestruns(names: names) != BuildError.xctestrunNotFound)
    }
}
