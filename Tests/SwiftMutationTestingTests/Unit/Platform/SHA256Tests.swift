import Foundation
import Testing

@testable import SwiftMutationTesting

@Suite("SHA256")
struct SHA256Tests {

    @Test("Given a source path, when its support suffix is made, then it is the digest every schema has used")
    func theSupportSuffixIsUnchanged() {
        #expect(SupportDeclarations.suffix(for: "/p/Sources/A.swift") == "05c0df84")
    }

    @Test("Given a mutant, when fingerprinted, then the fingerprint is the one every plan and cache has stored")
    func theFingerprintIsUnchanged() {
        let mutation = MutationPoint(
            operatorIdentifier: "ArithmeticOperatorReplacement", filePath: "/p/Sources/A.swift", line: 1, column: 1,
            utf8Offset: 0, originalText: "+", mutatedText: "-", replacement: .binaryOperator, description: ""
        )

        let fingerprint = MutantFingerprint.make(
            relativePath: "Sources/A.swift", declarationPath: "Calc.add", mutation: mutation, ordinal: 0
        )

        #expect(fingerprint == "1df72b4c867515a650637876b9ce552b")
    }

    @Test("Given a project path, when its warm sandbox key is made, then it is the key every kept sandbox has")
    func theWarmSandboxKeyIsUnchanged() {
        #expect(WarmSandboxes.key(for: "/Users/x/project") == "4faf1baab2320279")
    }

    @Test("Given a file's bytes, when digested, then the digest is the one every baseline has recorded")
    func theFileDigestIsUnchanged() {
        #expect(
            VersionedJSON.sha256(of: Data("abc".utf8))
                == "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"
        )
    }
}
