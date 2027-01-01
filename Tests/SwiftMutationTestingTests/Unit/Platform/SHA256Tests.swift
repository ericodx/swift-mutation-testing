import Foundation
import Testing

@testable import SwiftMutationTesting

#if canImport(CryptoKit)
    import CryptoKit
#endif

@Suite("SHA256")
struct SHA256Tests {

    @Test("Given a source path, when its support suffix is made, then it is the digest every schema has used")
    func theSupportSuffixIsUnchanged() {
        #expect(SupportDeclarations.suffix(for: "/p/Sources/A.swift") == "05c0df84")
    }

    @Test("Given a mutant, when fingerprinted, then the fingerprint is the one every plan and baseline stores")
    func theFingerprintIsUnchanged() {
        let mutation = MutationPoint(
            operatorIdentifier: "ArithmeticOperatorReplacement", filePath: "/p/Sources/A.swift", line: 1, column: 1,
            utf8Offset: 0, originalText: "+", mutatedText: "-", replacement: .binaryOperator, description: ""
        )

        let fingerprint = MutantFingerprint.make(
            relativePath: "Sources/A.swift", declarationPath: "Calc.add", mutation: mutation, context: "a + b",
            ordinal: 0
        )

        #expect(fingerprint == "9a0fd89efaceff75b8b6e4216479f4f3")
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

extension SHA256Tests {

    @Test(
        "Given the FIPS 180-4 vectors, when hashed, then the digests are the published ones",
        arguments: [
            ("", "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855"),
            ("abc", "ba7816bf8f01cfea414140de5dae2223b00361a396177a9cb410ff61f20015ad"),
            (
                "abcdbcdecdefdefgefghfghighijhijkijkljklmklmnlmnomnopnopq",
                "248d6a61d20638b8e5c026930c3e6039a33ce45964ff2167f6ecedd419db06c1"
            ),
        ]
    )
    func thePublishedVectorsMatch(message: String, digest: String) {
        #expect(hex(SHA256.hash(data: Data(message.utf8))) == digest)
    }

    @Test("Given a million repetitions of a, when hashed, then the digest is the published one")
    func theMillionByteVectorMatches() {
        let message = String(repeating: "a", count: 1_000_000)

        #expect(
            hex(SHA256.hash(data: Data(message.utf8)))
                == "cdc76e5c9914fb9281a1c7e284d73e67f1809a48a497200e046d39ccc7112cd0"
        )
    }

    @Test("Given messages of every length around the block boundaries, when hashed, then each digest is 32 bytes")
    func everyLengthAroundTheBlockBoundaryIsHashed() {
        for length in [55, 56, 57, 63, 64, 65, 119, 120, 121, 127, 128, 129] {
            #expect(SHA256.hash(data: Data(repeating: 0x61, count: length)).count == 32)
        }
    }

    #if canImport(CryptoKit)
        @Test("Given random bytes of every length up to three blocks, when hashed, then the digest equals CryptoKit's")
        func theDigestEqualsCryptoKit() {
            for length in 0 ..< 200 {
                let bytes = Data((0 ..< length).map { _ in UInt8.random(in: .min ... .max) })

                #expect(SHA256.hash(data: bytes) == Array(CryptoKit.SHA256.hash(data: bytes)), "length \(length)")
            }
        }
    #endif

    private func hex(_ bytes: [UInt8]) -> String {
        bytes.map { String(format: "%02x", $0) }.joined()
    }
}
