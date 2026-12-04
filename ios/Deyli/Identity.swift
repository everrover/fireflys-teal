import CryptoKit
import Foundation
import Security

/// This device's identity: a P-256 key in the keychain, a self-signed X.509 certificate built here (DER, ECDSA-SHA256),
/// the fingerprint (SHA-256 of the DER certificate) and a random name + emoji that the app keeps until the user changes it.
struct DeviceIdentity {
    let id: String
    var name: String
    var emoji: String
    let certificate: SecCertificate
    let identity: SecIdentity
    let certificateDER: Data
    var fingerprint: String { DeyliProtocol.sha256Hex(certificateDER) }

    private static let keyTag = Data("local.deyli.identity.key".utf8)
    private static let certLabel = "Deyli device certificate"

    /// Mac build: an ad-hoc signed Mac Catalyst app has no keychain-access-groups entitlement, so the data protection
    /// keychain answers errSecMissingEntitlement (-34018). Use the login keychain there; iPhone and iPad are unchanged.
    private static func query(_ items: [CFString: Any]) -> CFDictionary {
        var items = items
        #if targetEnvironment(macCatalyst)
        items[kSecUseDataProtectionKeychain] = false
        #endif
        return items as CFDictionary
    }

    static func load() throws -> DeviceIdentity {
        let defaults = UserDefaults.standard
        var id = defaults.string(forKey: "deyli-device-id") ?? ""
        if id.isEmpty { id = UUID().uuidString.lowercased(); defaults.set(id, forKey: "deyli-device-id") }
        if defaults.string(forKey: "deyli-device-name") == nil {
            let random = DeyliProtocol.randomName()
            defaults.set(random.name, forKey: "deyli-device-name"); defaults.set(random.emoji, forKey: "deyli-device-emoji")
        }
        let (certificate, identity) = try loadOrCreateCertificate()
        return DeviceIdentity(id: id, name: defaults.string(forKey: "deyli-device-name")!, emoji: defaults.string(forKey: "deyli-device-emoji") ?? "📱",
                              certificate: certificate, identity: identity, certificateDER: SecCertificateCopyData(certificate) as Data)
    }

    func save() {
        UserDefaults.standard.set(name, forKey: "deyli-device-name")
        UserDefaults.standard.set(emoji, forKey: "deyli-device-emoji")
    }

    private static func loadOrCreateCertificate() throws -> (SecCertificate, SecIdentity) {
        if let existing = findIdentity() { return existing }
        // Remove any half-created leftovers before making a new key and certificate.
        SecItemDelete(query([kSecClass: kSecClassKey, kSecAttrApplicationTag: keyTag]))
        SecItemDelete(query([kSecClass: kSecClassCertificate, kSecAttrLabel: certLabel]))
        var error: Unmanaged<CFError>?
        #if targetEnvironment(macCatalyst)
        let privateAttributes: [CFString: Any] = [kSecAttrIsPermanent: true, kSecAttrApplicationTag: keyTag, kSecAttrLabel: "fileER device key"]
        #else
        let privateAttributes: [CFString: Any] = [kSecAttrIsPermanent: true, kSecAttrApplicationTag: keyTag, kSecAttrAccessible: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly]
        #endif
        let attributes = query([kSecAttrKeyType: kSecAttrKeyTypeECSECPrimeRandom, kSecAttrKeySizeInBits: 256, kSecPrivateKeyAttrs: privateAttributes])
        guard let privateKey = SecKeyCreateRandomKey(attributes, &error), let publicKey = SecKeyCopyPublicKey(privateKey),
              let publicBytes = SecKeyCopyExternalRepresentation(publicKey, &error) as Data? else { throw error!.takeRetainedValue() as Error }
        let der = try CertificateBuilder.selfSigned(commonName: "deyli", publicKeyX963: publicBytes, privateKey: privateKey)
        guard let certificate = SecCertificateCreateWithData(nil, der as CFData) else { throw DeyliError.message("Could not create the device certificate.") }
        let status = SecItemAdd(query([kSecClass: kSecClassCertificate, kSecValueRef: certificate, kSecAttrLabel: certLabel]), nil)
        guard status == errSecSuccess || status == errSecDuplicateItem else { throw DeyliError.message("Keychain error \(status) while saving the certificate.") }
        guard let found = findIdentity() else { throw DeyliError.message("The keychain did not pair the key with its certificate.") }
        return found
    }

    private static func findIdentity() -> (SecCertificate, SecIdentity)? {
        var certResult: CFTypeRef?
        guard SecItemCopyMatching(query([kSecClass: kSecClassCertificate, kSecAttrLabel: certLabel, kSecReturnRef: true]), &certResult) == errSecSuccess,
              let certRef = certResult else { return nil }
        let certificate = certRef as! SecCertificate, der = SecCertificateCopyData(certificate) as Data
        var result: CFTypeRef?
        guard SecItemCopyMatching(query([kSecClass: kSecClassIdentity, kSecReturnRef: true, kSecMatchLimit: kSecMatchLimitAll]), &result) == errSecSuccess,
              let identities = result as? [SecIdentity] else { return nil }
        for identity in identities {
            var cert: SecCertificate?
            if SecIdentityCopyCertificate(identity, &cert) == errSecSuccess, let cert, SecCertificateCopyData(cert) as Data == der { return (certificate, identity) }
        }
        return nil
    }
}

enum DeyliError: LocalizedError {
    case message(String)
    case peer(String, status: Int, code: String?)
    var errorDescription: String? {
        switch self { case .message(let text): text; case .peer(let text, _, _): text }
    }
}

/// Minimal DER writer for one self-signed X.509 v3 certificate with an EC P-256 key.
enum CertificateBuilder {
    static func selfSigned(commonName: String, publicKeyX963: Data, privateKey: SecKey) throws -> Data {
        var serial = [UInt8](repeating: 0, count: 16)
        _ = SecRandomCopyBytes(kSecRandomDefault, serial.count, &serial)
        serial[0] &= 0x7f; serial[0] |= 0x01 // positive, no leading zero
        let ecdsaSHA256 = sequence(oid([1, 2, 840, 10045, 4, 3, 2]))
        let name = sequence(set(sequence(oid([2, 5, 4, 3]) + tlv(0x0c, Data(commonName.utf8)))))
        let now = Date()
        let validity = sequence(utcTime(now.addingTimeInterval(-86400)) + utcTime(now.addingTimeInterval(20 * 365 * 86400)))
        let spki = sequence(sequence(oid([1, 2, 840, 10045, 2, 1]) + oid([1, 2, 840, 10045, 3, 1, 7])) + bitString(publicKeyX963))
        let version = tlv(0xa0, integer(Data([2])))
        let tbs = sequence(version + integer(Data(serial)) + ecdsaSHA256 + name + validity + name + spki)
        var error: Unmanaged<CFError>?
        guard let signature = SecKeyCreateSignature(privateKey, .ecdsaSignatureMessageX962SHA256, tbs as CFData, &error) as Data? else { throw error!.takeRetainedValue() as Error }
        return sequence(tbs + ecdsaSHA256 + bitString(signature))
    }

    static func tlv(_ tag: UInt8, _ value: Data) -> Data {
        var out = Data([tag]), length = value.count
        if length < 0x80 { out.append(UInt8(length)) } else {
            var bytes: [UInt8] = []
            while length > 0 { bytes.insert(UInt8(length & 0xff), at: 0); length >>= 8 }
            out.append(0x80 | UInt8(bytes.count)); out.append(contentsOf: bytes)
        }
        return out + value
    }
    static func sequence(_ value: Data) -> Data { tlv(0x30, value) }
    static func set(_ value: Data) -> Data { tlv(0x31, value) }
    static func integer(_ value: Data) -> Data { tlv(0x02, value) }
    static func bitString(_ value: Data) -> Data { tlv(0x03, Data([0]) + value) }
    static func oid(_ parts: [UInt]) -> Data {
        var body = Data([UInt8(parts[0] * 40 + parts[1])])
        for part in parts.dropFirst(2) {
            var value = part, bytes: [UInt8] = [UInt8(value & 0x7f)]
            value >>= 7
            while value > 0 { bytes.insert(UInt8(value & 0x7f) | 0x80, at: 0); value >>= 7 }
            body.append(contentsOf: bytes)
        }
        return tlv(0x06, body)
    }
    static func utcTime(_ date: Date) -> Data {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX"); formatter.timeZone = TimeZone(identifier: "UTC"); formatter.dateFormat = "yyMMddHHmmss'Z'"
        return tlv(0x17, Data(formatter.string(from: date).utf8))
    }
}
