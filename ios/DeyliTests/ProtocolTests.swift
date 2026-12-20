import XCTest
@testable import Deyli

/// Checks the Swift protocol against protocol/vectors.json, the same vectors as test/protocol.test.js.
final class ProtocolTests: XCTestCase {
    private func vectors() throws -> [String: Any] {
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "vectors", withExtension: "json"))
        return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any])
    }

    func testChunkSize() throws { XCTAssertEqual(DeyliProtocol.chunkSize, try vectors()["chunkSize"] as? Int) }

    func testCommitmentAndCode() throws {
        for item in try XCTUnwrap(vectors()["code"] as? [[String: String]]) {
            XCTAssertEqual(DeyliProtocol.commitment(item["senderSecret"]!), item["commitment"])
            XCTAssertEqual(DeyliProtocol.comparisonCode(senderSecret: item["senderSecret"]!, receiverSecret: item["receiverSecret"]!, senderFingerprint: item["senderFingerprint"]!, receiverFingerprint: item["receiverFingerprint"]!), item["code"])
            let proof = DeyliProtocol.qrProof(senderSecret: item["senderSecret"]!, receiverSecret: item["receiverSecret"]!, senderFingerprint: item["senderFingerprint"]!, receiverFingerprint: item["receiverFingerprint"]!)
            XCTAssertEqual(proof, item["qrProof"])
            let parsed = DeyliProtocol.parseQrPayload(DeyliProtocol.qrPayload(shareId: "0123456789abcdef", proof: proof))
            XCTAssertEqual(parsed?.shareId, "0123456789abcdef"); XCTAssertEqual(parsed?.proof, proof)
        }
    }

    func testSafeSegments() throws {
        for item in try XCTUnwrap(vectors()["paths"] as? [[String: Any]]) {
            XCTAssertEqual(DeyliProtocol.safeSegments(item["input"] as! String), item["segments"] as? [String], "input: \(item["input"]!)")
        }
    }

    func testChunkRanges() {
        let size = Int64(DeyliProtocol.chunkSize) * 2 + 5
        XCTAssertEqual(DeyliProtocol.chunkCount(size), 3)
        XCTAssertEqual(DeyliProtocol.chunkCount(0), 0)
        XCTAssertEqual(DeyliProtocol.chunkRange(size, 2), Int64(DeyliProtocol.chunkSize) * 2..<size)
    }

    func testSenderWaitFollowsTheReceiversCodeTimer() {
        XCTAssertEqual(DeyliProtocol.answerWait(codeTtl: nil), 600, "older receiver")
        XCTAssertEqual(DeyliProtocol.answerWait(codeTtl: 0), .infinity, "no timer")
        XCTAssertEqual(DeyliProtocol.answerWait(codeTtl: 120_000), 150)
        XCTAssertEqual(DeyliProtocol.answerWait(codeTtl: 900_000), 930)
        XCTAssertEqual(DeyliProtocol.answerWait(codeTtl: 1e12), 930, "capped at the longest choice")
        XCTAssertEqual(DeyliProtocol.answerWait(codeTtl: -1), 600)
    }

    func testCertificateBuilderMakesParsableCertificate() throws {
        var error: Unmanaged<CFError>?
        let key = try XCTUnwrap(SecKeyCreateRandomKey([kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom, kSecAttrKeySizeInBits: 256] as CFDictionary, &error))
        let publicBytes = try XCTUnwrap(SecKeyCopyExternalRepresentation(SecKeyCopyPublicKey(key)!, &error) as Data?)
        let der = try CertificateBuilder.selfSigned(commonName: "deyli", publicKeyX963: publicBytes, privateKey: key)
        let certificate = try XCTUnwrap(SecCertificateCreateWithData(nil, der as CFData))
        XCTAssertEqual(SecCertificateCopySubjectSummary(certificate) as String?, "deyli")
        let publicKey = try XCTUnwrap(SecCertificateCopyKey(certificate))
        XCTAssertEqual(SecKeyCopyExternalRepresentation(publicKey, &error) as Data?, publicBytes)
    }
}
