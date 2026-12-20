import CryptoKit
import Foundation

/// fileER protocol v1 primitives. Mirrors src/protocol.js; the shared vectors in protocol/vectors.json are checked by DeyliTests.
enum DeyliProtocol {
    static let version = 1
    static let chunkSize = 8 * 1024 * 1024
    static let serviceType = "_deyli._tcp"
    static let maxParallel = 3

    static func sha256Hex(_ data: Data) -> String { SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined() }

    static func hexData(_ hex: String) -> Data {
        var data = Data(capacity: hex.count / 2), index = hex.startIndex
        while index < hex.endIndex, let next = hex.index(index, offsetBy: 2, limitedBy: hex.endIndex) {
            if let byte = UInt8(hex[index..<next], radix: 16) { data.append(byte) }
            index = next
        }
        return data
    }

    static func normalizeFingerprint(_ value: String) -> String { value.replacingOccurrences(of: ":", with: "").lowercased() }
    static func shortFingerprint(_ value: String) -> String {
        let chars = Array(normalizeFingerprint(value).prefix(16))
        return stride(from: 0, to: chars.count, by: 4).map { String(chars[$0..<min($0 + 4, chars.count)]) }.joined(separator: " ")
    }

    static func newSecret() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return bytes.map { String(format: "%02x", $0) }.joined()
    }

    /// Step 1: the sender commits to its random number.
    static func commitment(_ secretHex: String) -> String { sha256Hex(Data("deyli-commit-v1".utf8) + hexData(secretHex)) }

    /// Step 4: both sides derive the 4-digit comparison code from both numbers and both certificate fingerprints.
    static func comparisonCode(senderSecret: String, receiverSecret: String, senderFingerprint: String, receiverFingerprint: String) -> String {
        var input = Data("deyli-code-v1".utf8)
        input += hexData(senderSecret); input += hexData(receiverSecret)
        input += hexData(normalizeFingerprint(senderFingerprint)); input += hexData(normalizeFingerprint(receiverFingerprint))
        let digest = Array(SHA256.hash(data: input))
        let value = (UInt32(digest[0]) << 24) | (UInt32(digest[1]) << 16) | (UInt32(digest[2]) << 8) | UInt32(digest[3])
        return String(format: "%04d", value % 10000)
    }

    /// QR check: same inputs as the code, full 256-bit strength. Shown as a QR on the sender, scanned by the receiver.
    static func qrProof(senderSecret: String, receiverSecret: String, senderFingerprint: String, receiverFingerprint: String) -> String {
        var input = Data("deyli-qr-v1".utf8)
        input += hexData(senderSecret); input += hexData(receiverSecret)
        input += hexData(normalizeFingerprint(senderFingerprint)); input += hexData(normalizeFingerprint(receiverFingerprint))
        return sha256Hex(input)
    }
    static func qrPayload(shareId: String, proof: String) -> String { "fileer-verify:1:\(shareId):\(proof)" }
    static func parseQrPayload(_ text: String) -> (shareId: String, proof: String)? {
        let parts = text.trimmingCharacters(in: .whitespacesAndNewlines).split(separator: ":", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 4, parts[0] == "fileer-verify", parts[1] == "1",
              parts[2].range(of: "^[a-fA-F0-9-]{16,64}$", options: .regularExpression) != nil,
              parts[3].range(of: "^[a-fA-F0-9]{64}$", options: .regularExpression) != nil else { return nil }
        return (parts[2].lowercased(), parts[3].lowercased())
    }
    /// Announced in GET /v1/info so senders know what an older peer cannot take.
    static let features = ["text", "qr"]
    static let maxText = 64 * 1024
    /// Choices for how long a share's 4-digit code stays valid, in minutes. 0 = no timer.
    static let codeTimeouts = [0, 2, 5, 15]
    static let defaultCodeTimeout = 5
    /// Seconds a sender waits for the receiver, from the `codeTtl` (ms) in its reveal answer: 0 = no timer, nil = an older app.
    /// The extra 30 seconds let the receiver's own answer arrive first.
    static func answerWait(codeTtl: Double?) -> TimeInterval {
        guard let codeTtl, codeTtl.isFinite, codeTtl >= 0 else { return 600 }
        return codeTtl == 0 ? .infinity : min(codeTtl / 1000, Double(codeTimeouts.max()! * 60)) + 30
    }

    static func chunkCount(_ size: Int64) -> Int { Int((size + Int64(chunkSize) - 1) / Int64(chunkSize)) }
    static func chunkRange(_ size: Int64, _ index: Int) -> Range<Int64> {
        let start = Int64(index) * Int64(chunkSize)
        return start..<min(size, start + Int64(chunkSize))
    }

    /// Offered relative path → safe segments: no absolute paths, drive letters, "..", control or reserved names.
    static func safeSegments(_ path: String) -> [String] {
        let forbidden = Set("<>:\"|?*".unicodeScalars)
        let reserved = try! NSRegularExpression(pattern: "^(con|prn|aux|nul|com\\d|lpt\\d)(\\..*)?$", options: .caseInsensitive)
        var segments: [String] = []
        for raw in path.split(whereSeparator: { $0 == "/" || $0 == "\\" }) {
            var part = String(String.UnicodeScalarView(raw.unicodeScalars.filter { !forbidden.contains($0) && $0.value >= 0x20 && $0.value != 0x7f }))
            while let last = part.last, last == "." || last == " " { part.removeLast() }
            part = part.trimmingCharacters(in: .whitespaces)
            if part.isEmpty || part == "." || part == ".." { continue }
            if reserved.firstMatch(in: part, range: NSRange(part.startIndex..., in: part)) != nil { part = "_" + part }
            segments.append(String(part.prefix(200)))
        }
        return segments.isEmpty ? ["file"] : Array(segments.suffix(16))
    }

    static let adjectives = ["Amber", "Brave", "Calm", "Clever", "Cosy", "Daring", "Eager", "Fancy", "Gentle", "Happy", "Jolly", "Kind", "Lucky", "Mellow", "Nimble", "Proud", "Quick", "Quiet", "Rapid", "Shiny", "Snowy", "Sunny", "Swift", "Tidy", "Witty", "Zesty"]
    static let animals: [(String, String)] = [("Otter", "🦦"), ("Fox", "🦊"), ("Panda", "🐼"), ("Koala", "🐨"), ("Tiger", "🐯"), ("Owl", "🦉"), ("Frog", "🐸"), ("Whale", "🐳"), ("Bee", "🐝"), ("Turtle", "🐢"), ("Parrot", "🦜"), ("Hedgehog", "🦔"), ("Penguin", "🐧"), ("Octopus", "🐙"), ("Lion", "🦁"), ("Rabbit", "🐰"), ("Dolphin", "🐬"), ("Badger", "🦡"), ("Flamingo", "🦩"), ("Unicorn", "🦄")]
    /// A random two-word name and emoji. Names are labels, not identity.
    static func randomName() -> (name: String, emoji: String) {
        let animal = animals.randomElement()!
        return ("\(adjectives.randomElement()!) \(animal.0)", animal.1)
    }
}

func formatBytes(_ bytes: Int64?) -> String {
    guard let bytes else { return "—" }
    if bytes == 0 { return "0 B" }
    let units = ["B", "KB", "MB", "GB", "TB"]
    let i = min(units.count - 1, Int(log(Double(bytes)) / log(1024)))
    let value = Double(bytes) / pow(1024, Double(i))
    return i == 0 ? "\(bytes) B" : String(format: "%.1f %@", value, units[i])
}
func formatDuration(_ seconds: Double) -> String {
    guard seconds.isFinite, seconds > 0 else { return "" }
    if seconds < 60 { return "\(Int(seconds.rounded(.up))) s" }
    if seconds < 3600 { return "\(Int(seconds) / 60) min \(Int(seconds) % 60) s" }
    return "\(Int(seconds) / 3600) h \((Int(seconds) % 3600) / 60) min"
}
