import CryptoKit
import Foundation
import SwiftUI
import UIKit

// The iOS engine mirrors src/engine.js: both server (offers, chunks) and client, with the same protocol v1.

final class FileEntry {
    let id: String
    let path: String
    let size: Int64
    let modified: Int64
    var source: URL?
    var segments: [String] = []
    var chunks = Set<Int>()
    var state = "pending"
    var error = ""
    var finalURL: URL?
    var fd: Int32 = -1
    init(id: String, path: String, size: Int64, modified: Int64, source: URL? = nil) { self.id = id; self.path = path; self.size = size; self.modified = modified; self.source = source }
    var doneBytes: Int64 { chunks.reduce(0) { $0 + Int64(DeyliProtocol.chunkRange(size, $1).count) } }
}

struct Peer: Codable, Equatable { var id = "", name = "", emoji = "📡", fingerprint = "", address = "" }

final class Transfer: Identifiable {
    let id: String
    let direction: String
    var peer: Peer
    var files: [FileEntry]
    var state: String
    var code = ""
    var error = ""
    var totalBytes: Int64
    var doneBytes: Int64 = 0
    let createdAt = Date()
    var updatedAt = Date()
    var samples: [(Date, Int64)] = []
    var resume = false
    var cancelled = false
    /// "files" or "text". A text share carries the message in the offer and writes nothing to disk.
    var kind = "files"
    var text = ""
    var qr = ""          // sender: the QR payload shown next to the code
    var qrProof = ""     // receiver: what a scanned QR must contain
    var codeExpiresAt: Date?   // receiver: when the code stops being accepted; nil = no timer
    // Receiver only
    var commit = ""
    var receiverSecret = ""
    var token = ""
    var lastChunkAt = Date()
    // Sender only
    var scopedRoots: [URL] = []

    init(id: String, direction: String, peer: Peer, files: [FileEntry], state: String) {
        self.id = id; self.direction = direction; self.peer = peer; self.files = files; self.state = state
        totalBytes = files.reduce(0) { $0 + $1.size }
    }
    var speed: Double {
        guard let first = samples.first, let last = samples.last, last.0.timeIntervalSince(first.0) > 0, Date().timeIntervalSince(last.0) < 3 else { return 0 }
        return Double(last.1 - first.1) / last.0.timeIntervalSince(first.0)
    }
    var isLive: Bool { ["connecting", "awaiting-receiver", "sending", "verifying", "awaiting-user", "accepted"].contains(state) }
    var stalled: Bool { direction == "in" && state == "accepted" && Date().timeIntervalSince(lastChunkAt) > 60 }
}

struct PairedDevice: Codable, Identifiable { var id: String, name: String, emoji: String, fingerprint: String, pairedAt: Date }
struct HistoryEntry: Codable, Identifiable { var id: String, direction: String, peerName: String, peerEmoji: String, state: String, error: String, files: Int, bytes: Int64, at: Date, names: [String], kind: String? = nil, text: String? = nil }
struct Device: Identifiable, Equatable {
    var key: String, id: String, name: String, emoji: String, fingerprint: String, address: String, source: String, online: Bool, error: String = "", paired = false, keyChanged = false, protocolMismatch = false, platform = ""
    var identifier: String { key }
}
extension Device { var idValue: String { key } }

@MainActor private final class ChunkWork { var queue: [(FileEntry, Int)] = []; var fatal: Error? }

private struct HTTPFail: Error { let status: Int; let message: String; var code: String? = nil }

@MainActor
final class AppModel: ObservableObject {
    @Published var identity: DeviceIdentity?
    @Published var startupError = ""
    @Published var status = (peer: "starting", error: "")
    @Published var devices: [Device] = []
    @Published var paired: [String: PairedDevice] = [:]
    @Published var history: [HistoryEntry] = []
    @Published var transfers: [Transfer] = []
    @Published var revision = 0
    @Published var toast = ""
    @Published var discoveryOn: Bool = UserDefaults.standard.object(forKey: "deyli-discovery") as? Bool ?? true
    @Published var preferredPort: Int = UserDefaults.standard.object(forKey: "deyli-port") as? Int ?? 53317
    @Published var manualAddresses: [String] = UserDefaults.standard.stringArray(forKey: "deyli-manual") ?? []
    @Published var localNetworkExplained = UserDefaults.standard.bool(forKey: "deyli-network-explained")
    /// Minutes a received share's code stays valid; 0 = no timer.
    @Published var codeTimeout: Int = {
        let saved = UserDefaults.standard.object(forKey: "deyli-code-timeout") as? Int
        return saved.flatMap { DeyliProtocol.codeTimeouts.contains($0) ? $0 : nil } ?? DeyliProtocol.defaultCodeTimeout
    }()

    private var nearby: [String: NearbyService] = [:]
    /// Device types learned from /v1/info for nearby devices whose mDNS record has none (older apps, stale caches). "?" = asked, unknown.
    private var probedPlatforms: [String: String] = [:]
    private var manual: [String: Device] = [:]
    private let server = PeerServer()
    private let discovery = Discovery()
    private var client: PeerClient!
    private var failures: [String: [Date]] = [:]
    private var timer: Timer?
    private var backgroundTask: UIBackgroundTaskIdentifier = .invalid
    private var toastTask: Task<Void, Never>?

    static let support: URL = {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Deyli", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()
    /// Non-purgeable, excluded from backup.
    static let staging: URL = {
        var url = support.appendingPathComponent("Staging", isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        var values = URLResourceValues(); values.isExcludedFromBackup = true; try? url.setResourceValues(values)
        return url
    }()
    /// iPhone/iPad: Files app › On My iPhone › fileER › Received. Mac: ~/Downloads/fileER.
    static let destination: URL = {
        #if targetEnvironment(macCatalyst)
        let url = FileManager.default.urls(for: .downloadsDirectory, in: .userDomainMask)[0].appendingPathComponent("fileER", isDirectory: true)
        #else
        let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("Received", isDirectory: true)
        #endif
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }()

    func boot() {
        guard identity == nil else { return }
        do {
            let identity = try DeviceIdentity.load()
            self.identity = identity
            client = PeerClient(identity: identity)
            paired = Self.load("paired.json") ?? [:]
            history = Self.load("history.json") ?? []
            expirePartials()
            if localNetworkExplained { startNetworking() }
        } catch { startupError = error.localizedDescription; NSLog("fileER could not start: %@", startupError) }
    }

    func confirmLocalNetwork() {
        localNetworkExplained = true; UserDefaults.standard.set(true, forKey: "deyli-network-explained")
        startNetworking()
    }

    func startNetworking() {
        guard let identity else { return }
        server.onState = { [weak self] state, error in DispatchQueue.main.async { self?.serverState(state, error) } }
        server.start(identity: identity, preferredPort: UInt16(preferredPort), txt: ["v": "\(DeyliProtocol.version)", "id": identity.id, "name": identity.name, "emoji": identity.emoji, "fp": identity.fingerprint, "os": DeviceKind.local], handler: self, advertise: discoveryOn)
        discovery.ownId = identity.id
        discovery.onChange = { [weak self] found in self?.nearby = found; self?.rebuildDevices() }
        if discoveryOn { discovery.start() } else { discovery.stop() }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 1, repeats: true) { [weak self] _ in Task { @MainActor in self?.tick() } }
        Task { await refreshManual() }
    }

    var port: UInt16 { server.port }

    // MARK: Recovery
    // iOS may close the listening socket while the app is in the background (NWError -65569 DefunctConnection).
    // A failed listener is restarted with a growing delay (2, 4, 8 … 30 s) while the app is active, and at once when
    // it comes back to the foreground or the user taps Retry.
    private var recoveryAttempts = 0
    private var recoveryTask: Task<Void, Never>?
    private var isActive = true

    private func serverState(_ state: String, _ error: String) {
        if state == "error" {
            recoveryAttempts += 1
            let delay = min(30, 1 << min(recoveryAttempts, 5))
            status = ("reconnecting", recoveryAttempts <= 3 ? "The receiving connection was closed (often after fileER was in the background). Reconnecting…" : "Still cannot receive: \(error). Retrying every \(delay) s.")
            recoveryTask?.cancel()
            recoveryTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(delay))
                guard let self, !Task.isCancelled, self.isActive, self.status.peer != "listening" else { return }
                self.startNetworking()
            }
        } else {
            if state == "listening" { recoveryAttempts = 0; recoveryTask?.cancel() }
            status = (state, error)
        }
        bump()
    }

    /// Retry button and returning to the foreground: restart whatever is not working now.
    func retryNetworking() {
        guard identity != nil, localNetworkExplained, status.peer != "starting" else { return }
        recoveryTask?.cancel(); recoveryAttempts = 0
        if status.peer != "listening" { status = ("reconnecting", "Reconnecting…"); startNetworking() }
        else if discoveryOn && !discovery.isRunning { discovery.start() }
        Task { await refreshManual() }
    }

    func becameActive() { isActive = true; retryNetworking() }

    /// Re-scan (Devices screen button and pull to refresh): search the network again from scratch, so devices whose
    /// address changed are looked up again, re-check devices added by address, and restart receiving if it stopped.
    @Published private(set) var scanning = false
    func rescan() async {
        guard identity != nil, localNetworkExplained, !scanning else { return }
        scanning = true; defer { scanning = false }
        if status.peer != "listening" { retryNetworking() }
        else if discoveryOn { probedPlatforms.removeAll(); discovery.start() }
        await refreshManual()
        rebuildDevices()
        try? await Task.sleep(for: .seconds(2)) // give Bonjour a moment to answer before the button settles
    }

    private var tickCount = 0
    private func tick() {
        tickCount += 1
        if transfers.contains(where: { $0.isLive }) { bump() }
        for transfer in transfers where transfer.direction == "in" { expireIfDue(transfer) }
        if tickCount % 15 == 0, !manualAddresses.isEmpty { Task { await refreshManual() } }
        let active = transfers.contains { $0.isLive }
        UIApplication.shared.isIdleTimerDisabled = active
    }

    func bump() { revision &+= 1 }
    func notify(_ text: String) {
        toast = text; toastTask?.cancel()
        toastTask = Task { try? await Task.sleep(nanoseconds: 4_500_000_000); if !Task.isCancelled { toast = "" } }
    }

    // MARK: Devices

    private func rebuildDevices() {
        var list: [String: Device] = [:]
        for device in manual.values { list[device.key] = device }
        for service in nearby.values where !service.address.isEmpty {
            if let existing = list[service.id], existing.online { continue }
            let platform = DeviceKind.normalize(service.platform.isEmpty ? probedPlatforms[service.id] ?? "" : service.platform)
            if platform.isEmpty, probedPlatforms[service.id] == nil { probePlatform(service) }
            list[service.id] = Device(key: service.id, id: service.id, name: service.name, emoji: service.emoji, fingerprint: service.fingerprint, address: service.address, source: "nearby", online: true, protocolMismatch: service.protocolVersion != DeyliProtocol.version, platform: platform)
        }
        devices = list.values.map { device in
            var device = device
            if let pin = paired[device.id] { device.paired = true; device.keyChanged = !device.fingerprint.isEmpty && pin.fingerprint != DeyliProtocol.normalizeFingerprint(device.fingerprint) }
            return device
        }.sorted { ($0.online ? 0 : 1, $0.name) < ($1.online ? 0 : 1, $1.name) }
    }

    /// Asks a nearby device once for its type. Display only: the code check still decides trust.
    private func probePlatform(_ service: NearbyService) {
        probedPlatforms[service.id] = "?"
        Task {
            let info = try? await client.request(service.address, "GET", "/v1/info", timeout: 4).0
            if let info, info["id"] as? String == service.id { probedPlatforms[service.id] = DeviceKind.normalize(info["platform"] as? String ?? "") }
            rebuildDevices()
        }
    }

    func refreshManual() async {
        for address in manualAddresses {
            do {
                let (info, fingerprint) = try await client.request(address, "GET", "/v1/info", timeout: 4)
                let id = info["id"] as? String ?? ""
                manual[address] = Device(key: id.isEmpty ? "addr:\(address)" : id, id: id, name: info["name"] as? String ?? address, emoji: info["emoji"] as? String ?? "📡", fingerprint: fingerprint, address: address, source: "manual", online: true, protocolMismatch: (info["protocol"] as? Int ?? 0) != DeyliProtocol.version, platform: DeviceKind.normalize(info["platform"] as? String ?? ""))
            } catch {
                var device = manual[address] ?? Device(key: "addr:\(address)", id: "", name: address, emoji: "📡", fingerprint: "", address: address, source: "manual", online: false)
                device.online = false; device.error = error.localizedDescription
                manual[address] = device
            }
        }
        rebuildDevices()
    }

    func addManual(_ raw: String) async throws {
        var value = raw.trimmingCharacters(in: .whitespaces)
        guard value.range(of: #"^[\w.-]+(:\d{1,5})?$"#, options: .regularExpression) != nil else { throw DeyliError.message("Enter an address like 192.168.1.20 or 192.168.1.20:53317.") }
        if !value.contains(":") { value += ":53317" }
        if !manualAddresses.contains(value) { manualAddresses.append(value); UserDefaults.standard.set(manualAddresses, forKey: "deyli-manual") }
        await refreshManual()
        if manual[value]?.online != true { throw DeyliError.message("Saved, but \(value) is not answering: \(manual[value]?.error ?? "unknown error")") }
    }
    func removeManual(_ address: String) {
        manualAddresses.removeAll { $0 == address }; manual[address] = nil
        UserDefaults.standard.set(manualAddresses, forKey: "deyli-manual"); rebuildDevices()
    }

    // MARK: Settings

    func updateIdentity(name: String, emoji: String) throws {
        let name = name.trimmingCharacters(in: .whitespaces), emoji = emoji.trimmingCharacters(in: .whitespaces)
        guard !name.isEmpty, name.count <= 40 else { throw DeyliError.message("Name must be 1–40 characters.") }
        guard !emoji.isEmpty, emoji.count <= 2 else { throw DeyliError.message("Use one emoji.") }
        identity?.name = name; identity?.emoji = emoji; identity?.save()
        if localNetworkExplained { startNetworking() }
    }
    func regenerateName() -> (String, String) { DeyliProtocol.randomName() }
    func updateNetwork(discovery: Bool, port: Int) throws {
        guard (1024...65535).contains(port) else { throw DeyliError.message("Port must be between 1024 and 65535.") }
        discoveryOn = discovery; preferredPort = port
        UserDefaults.standard.set(discovery, forKey: "deyli-discovery"); UserDefaults.standard.set(port, forKey: "deyli-port")
        if localNetworkExplained { startNetworking() }
    }
    func updateCodeTimeout(_ minutes: Int) {
        guard DeyliProtocol.codeTimeouts.contains(minutes) else { return }
        codeTimeout = minutes; UserDefaults.standard.set(minutes, forKey: "deyli-code-timeout")
    }
    func forget(_ id: String) { paired[id] = nil; Self.save(paired, "paired.json"); rebuildDevices() }
    func clearHistory() { history = []; Self.save(history, "history.json") }

    private func pin(_ peer: Peer, _ fingerprint: String) {
        guard !peer.id.isEmpty else { return }
        paired[peer.id] = PairedDevice(id: peer.id, name: peer.name, emoji: peer.emoji, fingerprint: fingerprint, pairedAt: paired[peer.id]?.pairedAt ?? Date())
        Self.save(paired, "paired.json"); rebuildDevices()
    }

    private func addHistory(_ transfer: Transfer) {
        let entry = HistoryEntry(id: "\(transfer.id)-\(Date().timeIntervalSince1970)", direction: transfer.direction, peerName: transfer.peer.name.isEmpty ? transfer.peer.address : transfer.peer.name, peerEmoji: transfer.peer.emoji, state: transfer.state, error: transfer.error, files: transfer.files.count, bytes: transfer.totalBytes, at: Date(), names: transfer.files.prefix(5).map(\.path), kind: transfer.kind, text: transfer.kind == "text" && (transfer.direction == "out" || transfer.state == "completed") ? transfer.text : nil)
        history = Array(([entry] + history).prefix(500)); Self.save(history, "history.json")
        transfer.updatedAt = Date(); bump()
        if !transfers.contains(where: { $0.isLive }) { endBackgroundTask() }
    }

    static func load<T: Decodable>(_ name: String) -> T? {
        guard let data = try? Data(contentsOf: support.appendingPathComponent(name)) else { return nil }
        let decoder = JSONDecoder(); decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(T.self, from: data)
    }
    static func save<T: Encodable>(_ value: T, _ name: String) {
        let encoder = JSONEncoder(); encoder.dateEncodingStrategy = .iso8601
        try? encoder.encode(value).write(to: support.appendingPathComponent(name), options: .atomic)
    }

    // MARK: Background

    func enteredBackground() {
        isActive = false
        guard transfers.contains(where: { $0.isLive }), backgroundTask == .invalid else { return }
        backgroundTask = UIApplication.shared.beginBackgroundTask(withName: "fileER transfer") { [weak self] in Task { @MainActor in self?.endBackgroundTask() } }
    }
    private func endBackgroundTask() { if backgroundTask != .invalid { UIApplication.shared.endBackgroundTask(backgroundTask); backgroundTask = .invalid } }

    // MARK: Receiver

    private func rateLimited(_ fingerprint: String, _ address: String) -> Bool {
        let recent = (failures[fingerprint] ?? []) + (failures[address] ?? [])
        return recent.filter { Date().timeIntervalSince($0) < 600 }.count >= 3
    }
    private func recordFailure(_ fingerprint: String, _ address: String) {
        for key in [fingerprint, address] where !key.isEmpty { failures[key] = (failures[key] ?? []).filter { Date().timeIntervalSince($0) < 600 } + [Date()] }
    }

    fileprivate func info() -> [String: Any] {
        guard let identity else { return [:] }
        return ["protocol": DeyliProtocol.version, "id": identity.id, "name": identity.name, "emoji": identity.emoji, "fingerprint": identity.fingerprint, "platform": DeviceKind.local, "features": DeyliProtocol.features]
    }

    fileprivate func receiveOffer(_ body: [String: Any], fingerprint: String, address: String) throws -> [String: Any] {
        guard (body["protocol"] as? Int) == DeyliProtocol.version else { throw HTTPFail(status: 400, message: "Unsupported protocol version. This device speaks \(DeyliProtocol.version).", code: "protocol") }
        guard !rateLimited(fingerprint, address) else { throw HTTPFail(status: 429, message: "Too many failed checks. Try again in a few minutes.", code: "rate-limited") }
        let sender = body["sender"] as? [String: Any] ?? [:]
        var peer = Peer(id: String((sender["id"] as? String ?? "").prefix(64)), name: String((sender["name"] as? String ?? "Unknown device").prefix(60)), emoji: String((sender["emoji"] as? String ?? "📦").prefix(8)), fingerprint: fingerprint, address: address)
        if let pin = paired[peer.id], pin.fingerprint != fingerprint { throw HTTPFail(status: 403, message: "This device name is known with a different key. Blocked. Remove the pairing on the receiver to share again.", code: "key-changed") }
        let shareId = body["shareId"] as? String ?? ""
        guard shareId.range(of: "^[a-fA-F0-9-]{16,64}$", options: .regularExpression) != nil else { throw HTTPFail(status: 400, message: "Invalid share id.") }
        let commit = body["commit"] as? String ?? ""
        guard commit.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil else { throw HTTPFail(status: 400, message: "Invalid commitment.") }
        let isText = body["kind"] as? String == "text", text = body["text"] as? String ?? ""
        if isText { guard !text.isEmpty, text.utf16.count <= DeyliProtocol.maxText else { throw HTTPFail(status: 400, message: "A text message needs 1 to 65,536 characters.") } }
        let rawFiles = isText ? [] : body["files"] as? [[String: Any]] ?? []
        guard isText || (!rawFiles.isEmpty && rawFiles.count <= 50000) else { throw HTTPFail(status: 400, message: "An offer needs between 1 and 50,000 files.") }
        var files: [FileEntry] = []
        for (index, raw) in rawFiles.enumerated() {
            guard let size = (raw["size"] as? NSNumber)?.int64Value, size >= 0 else { throw HTTPFail(status: 400, message: "Invalid file size.") }
            let segments = DeyliProtocol.safeSegments(raw["path"] as? String ?? raw["name"] as? String ?? "")
            let file = FileEntry(id: String((raw["id"] as? String ?? "\(index)").prefix(64)), path: segments.joined(separator: "/"), size: size, modified: (raw["modified"] as? NSNumber)?.int64Value ?? 0)
            file.segments = segments; files.append(file)
        }
        guard Set(files.map(\.id)).count == files.count else { throw HTTPFail(status: 400, message: "Duplicate file ids.") }
        if let existing = transfers.first(where: { $0.id == shareId && $0.direction == "in" }) {
            guard existing.peer.fingerprint == fingerprint else { throw HTTPFail(status: 409, message: "Share id in use.") }
            closeFiles(existing); transfers.removeAll { $0 === existing }
        }
        if peer.name.isEmpty { peer.name = "Unknown device" }
        let transfer = Transfer(id: shareId, direction: "in", peer: peer, files: files, state: "verifying")
        transfer.commit = commit; transfer.receiverSecret = DeyliProtocol.newSecret()
        if isText { transfer.kind = "text"; transfer.text = text; transfer.totalBytes = Int64(text.utf8.count) }
        transfer.resume = isText ? false : loadResume(transfer)
        transfers.insert(transfer, at: 0); bump()
        return ["shareId": shareId, "nonce": transfer.receiverSecret, "receiver": ["id": identity!.id, "name": identity!.name, "emoji": identity!.emoji]]
    }

    fileprivate func incoming(_ id: String, _ fingerprint: String) throws -> Transfer {
        guard let transfer = transfers.first(where: { $0.id == id && $0.direction == "in" }), transfer.peer.fingerprint == fingerprint else { throw HTTPFail(status: 404, message: "No such share.", code: "unknown-share") }
        return transfer
    }

    /// Expires an unanswered offer: before the code exists after 10 minutes, afterwards when the code's timer ends (if any).
    private func expireIfDue(_ transfer: Transfer) {
        if transfer.state == "verifying", Date().timeIntervalSince(transfer.createdAt) > 600 { transfer.error = "Not answered within 10 minutes." }
        else if transfer.state == "awaiting-user", let due = transfer.codeExpiresAt, Date() >= due { transfer.error = "The code expired before it was entered. Send again to get a new one." }
        else { return }
        transfer.state = "expired"; addHistory(transfer)
    }

    fileprivate func receiveReveal(_ transfer: Transfer, _ body: [String: Any]) throws -> [String: Any] {
        guard transfer.state == "verifying" else { throw HTTPFail(status: 409, message: "This share is not waiting for verification.") }
        let secret = body["secret"] as? String ?? ""
        guard secret.range(of: "^[a-f0-9]{64}$", options: .regularExpression) != nil, DeyliProtocol.commitment(secret) == transfer.commit else {
            recordFailure(transfer.peer.fingerprint, transfer.peer.address)
            transfer.state = "failed"; transfer.error = "The sender’s number did not match its commitment. The share was stopped."; addHistory(transfer)
            throw HTTPFail(status: 400, message: transfer.error, code: "commit-mismatch")
        }
        transfer.code = DeyliProtocol.comparisonCode(senderSecret: secret, receiverSecret: transfer.receiverSecret, senderFingerprint: transfer.peer.fingerprint, receiverFingerprint: identity!.fingerprint)
        transfer.qrProof = DeyliProtocol.qrProof(senderSecret: secret, receiverSecret: transfer.receiverSecret, senderFingerprint: transfer.peer.fingerprint, receiverFingerprint: identity!.fingerprint)
        // The code's timer starts now, with the setting as it is now. This device enforces it; the sender is only told.
        transfer.codeExpiresAt = codeTimeout > 0 ? Date().addingTimeInterval(Double(codeTimeout * 60)) : nil
        transfer.state = "awaiting-user"; transfer.updatedAt = Date(); bump()
        return ["ok": true, "codeTtl": codeTimeout * 60_000]
    }

    fileprivate func offerStatus(_ transfer: Transfer) -> [String: Any] {
        expireIfDue(transfer)
        // On the wire an expired offer is "failed", which senders of every version stop on.
        var result: [String: Any] = ["state": transfer.state == "expired" ? "failed" : transfer.state]
        if !transfer.error.isEmpty { result["error"] = transfer.error }
        if transfer.state == "accepted" || transfer.state == "completed" {
            result["token"] = transfer.token
            result["have"] = Dictionary(uniqueKeysWithValues: transfer.files.map { ($0.id, $0.state == "done" ? "done" as Any : Array($0.chunks) as Any) })
        }
        return result
    }

    private func stagingDir(_ transfer: Transfer) -> URL { Self.staging.appendingPathComponent(transfer.id, isDirectory: true) }
    private func partURL(_ transfer: Transfer, _ file: FileEntry) -> URL { stagingDir(transfer).appendingPathComponent(String(DeyliProtocol.sha256Hex(Data(file.id.utf8)).prefix(24)) + ".part") }

    private func loadResume(_ transfer: Transfer) -> Bool {
        guard let data = try? Data(contentsOf: stagingDir(transfer).appendingPathComponent("manifest.json")),
              let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any], manifest["senderFingerprint"] as? String == transfer.peer.fingerprint,
              let saved = manifest["files"] as? [String: [String: Any]] else { return false }
        var any = false
        for file in transfer.files {
            guard let item = saved[file.id], (item["size"] as? NSNumber)?.int64Value == file.size, (item["modified"] as? NSNumber)?.int64Value == file.modified,
                  FileManager.default.fileExists(atPath: partURL(transfer, file).path) else { continue }
            for index in item["chunks"] as? [Int] ?? [] { file.chunks.insert(index) }
            if item["done"] as? Bool == true { file.state = "done" }
            any = any || !file.chunks.isEmpty
        }
        transfer.doneBytes = transfer.files.reduce(0) { $0 + $1.doneBytes }
        return any
    }

    private func writeManifest(_ transfer: Transfer) {
        let files = Dictionary(uniqueKeysWithValues: transfer.files.map { ($0.id, ["size": $0.size, "modified": $0.modified, "chunks": Array($0.chunks), "done": $0.state == "done"] as [String: Any]) })
        let manifest: [String: Any] = ["senderFingerprint": transfer.peer.fingerprint, "files": files]
        if let data = try? JSONSerialization.data(withJSONObject: manifest) { try? data.write(to: stagingDir(transfer).appendingPathComponent("manifest.json"), options: .atomic) }
    }

    /// `scanned` is the text of the QR code on the sender's screen; it replaces typing the code and is checked at full strength.
    func accept(_ transfer: Transfer, code: String, scanned: String? = nil) throws {
        expireIfDue(transfer)
        if transfer.state == "expired" { throw DeyliError.message(transfer.error) }
        guard transfer.state == "awaiting-user" else { throw DeyliError.message("This share is no longer waiting for you.") }
        var qr: (shareId: String, proof: String)?
        if let scanned {
            guard let parsed = DeyliProtocol.parseQrPayload(scanned) else { throw DeyliError.message("That is not a fileER QR code.") }
            guard parsed.shareId == transfer.id.lowercased() else { throw DeyliError.message("That QR code belongs to another share. Scan the one shown for this share.") }
            qr = parsed
        }
        let verified = qr.map { $0.proof == transfer.qrProof && !transfer.qrProof.isEmpty } ?? (code.trimmingCharacters(in: .whitespaces) == transfer.code)
        guard verified else {
            recordFailure(transfer.peer.fingerprint, transfer.peer.address)
            transfer.state = "failed"; transfer.error = qr != nil ? "The QR code did not match. The share was stopped; someone may be interfering. Ask the sender to try again." : "The code did not match. The share was stopped; someone may be interfering. Ask the sender to try again."
            addHistory(transfer); throw DeyliError.message(transfer.error)
        }
        if transfer.kind == "text" {
            // Nothing to stage or write: the message is shown here and kept in history on this device.
            pin(transfer.peer, transfer.peer.fingerprint)
            transfer.token = DeyliProtocol.newSecret(); transfer.state = "completed"; transfer.doneBytes = transfer.totalBytes; addHistory(transfer)
            return
        }
        try FileManager.default.createDirectory(at: stagingDir(transfer), withIntermediateDirectories: true)
        let remaining = transfer.totalBytes - transfer.doneBytes
        if let free = freeSpace(), free < remaining + 64 * 1024 * 1024 {
            transfer.state = "failed"; transfer.error = "Not enough free space: \(formatBytes(remaining)) needed."; addHistory(transfer); throw DeyliError.message(transfer.error)
        }
        for file in transfer.files where !FileManager.default.fileExists(atPath: partURL(transfer, file).path) { FileManager.default.createFile(atPath: partURL(transfer, file).path, contents: nil) }
        writeManifest(transfer)
        pin(transfer.peer, transfer.peer.fingerprint)
        transfer.token = DeyliProtocol.newSecret(); transfer.state = "accepted"; transfer.lastChunkAt = Date(); bump()
    }

    func decline(_ transfer: Transfer) {
        if ["verifying", "awaiting-user"].contains(transfer.state) { transfer.state = "rejected"; transfer.error = "Declined."; addHistory(transfer) }
        else { closeIncoming(transfer, state: "cancelled", error: "You cancelled.") }
    }

    func freeSpace() -> Int64? {
        (try? Self.destination.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]).volumeAvailableCapacityForImportantUsage).map { Int64($0) }
    }

    fileprivate func chunkTarget(_ transfer: Transfer, fileId: String, index: Int, token: String, length: Int64) throws -> (fd: Int32, range: Range<Int64>) {
        guard transfer.state == "accepted" else { throw HTTPFail(status: 410, message: transfer.state == "cancelled" ? "The receiver cancelled." : "This share is not active.", code: "inactive") }
        guard !transfer.token.isEmpty, token == transfer.token else { throw HTTPFail(status: 401, message: "Invalid share token.") }
        guard let file = transfer.files.first(where: { $0.id == fileId }) else { throw HTTPFail(status: 404, message: "No such file.") }
        guard file.state == "pending" else { throw HTTPFail(status: 409, message: "This file is \(file.state).") }
        guard index >= 0, index < DeyliProtocol.chunkCount(file.size) else { throw HTTPFail(status: 400, message: "Invalid chunk index.") }
        let range = DeyliProtocol.chunkRange(file.size, index)
        guard Int64(range.count) == length else { throw HTTPFail(status: 400, message: "Chunk has the wrong length.") }
        if file.fd < 0 { file.fd = open(partURL(transfer, file).path, O_RDWR) }
        guard file.fd >= 0 else { throw HTTPFail(status: 500, message: "Could not open the partial file.") }
        return (file.fd, range)
    }

    fileprivate func chunkDone(_ transfer: Transfer, fileId: String, index: Int) {
        guard let file = transfer.files.first(where: { $0.id == fileId }) else { return }
        if !file.chunks.contains(index) { file.chunks.insert(index); transfer.doneBytes += Int64(DeyliProtocol.chunkRange(file.size, index).count) }
        transfer.lastChunkAt = Date(); sample(transfer); writeManifest(transfer)
    }

    fileprivate func finishFile(_ transfer: Transfer, fileId: String, token: String) throws -> [String: Any] {
        guard token == transfer.token, transfer.state == "accepted" || transfer.state == "completed" else { throw HTTPFail(status: 410, message: "This share is not active.") }
        guard let file = transfer.files.first(where: { $0.id == fileId }) else { throw HTTPFail(status: 404, message: "No such file.") }
        if file.state == "done" { return ["name": file.path] }
        for index in 0..<DeyliProtocol.chunkCount(file.size) where !file.chunks.contains(index) { throw HTTPFail(status: 409, message: "Chunk \(index) is missing.", code: "missing") }
        if file.fd >= 0 { fsync(file.fd); close(file.fd); file.fd = -1 }
        let part = partURL(transfer, file)
        let size = (try? FileManager.default.attributesOfItem(atPath: part.path)[.size] as? NSNumber)?.int64Value ?? -1
        guard size == file.size else { throw HTTPFail(status: 409, message: "Size mismatch after writing.") }
        let target = uniqueURL(file.segments.reduce(Self.destination) { $0.appendingPathComponent($1) })
        try? FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
        do { try FileManager.default.moveItem(at: part, to: target) } catch { throw HTTPFail(status: 500, message: "Could not move the file into place.") }
        file.state = "done"; file.finalURL = target; writeManifest(transfer); bump()
        if transfer.files.allSatisfy({ $0.state != "pending" }) { closeIncoming(transfer, state: transfer.files.contains { $0.state == "error" } ? "partial" : "completed") }
        return ["name": target.path.replacingOccurrences(of: Self.destination.path + "/", with: "")]
    }

    fileprivate func failFile(_ transfer: Transfer, fileId: String, token: String, reason: String) throws {
        guard token == transfer.token else { throw HTTPFail(status: 401, message: "Invalid share token.") }
        guard let file = transfer.files.first(where: { $0.id == fileId }), file.state == "pending" else { return }
        if file.fd >= 0 { close(file.fd); file.fd = -1 }
        try? FileManager.default.removeItem(at: partURL(transfer, file))
        transfer.doneBytes -= file.doneBytes; file.chunks.removeAll(); file.state = "error"; file.error = reason; bump()
        if transfer.files.allSatisfy({ $0.state != "pending" }) { closeIncoming(transfer, state: "partial") }
    }

    private func closeFiles(_ transfer: Transfer) { for file in transfer.files where file.fd >= 0 { close(file.fd); file.fd = -1 } }

    fileprivate func closeIncoming(_ transfer: Transfer, state: String, error: String = "") {
        closeFiles(transfer)
        if ["cancelled", "completed", "partial"].contains(state) { try? FileManager.default.removeItem(at: stagingDir(transfer)) }
        transfer.state = state; transfer.error = error; addHistory(transfer)
    }

    private func uniqueURL(_ url: URL) -> URL {
        var candidate = url, i = 0
        let base = url.deletingPathExtension().lastPathComponent, ext = url.pathExtension
        while FileManager.default.fileExists(atPath: candidate.path) {
            i += 1
            candidate = url.deletingLastPathComponent().appendingPathComponent(ext.isEmpty ? "\(base) (\(i))" : "\(base) (\(i)).\(ext)")
        }
        return candidate
    }

    private func expirePartials() {
        let items = (try? FileManager.default.contentsOfDirectory(at: Self.staging, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        for item in items where (try? item.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate).flatMap({ $0 }).map({ Date().timeIntervalSince($0) > 7 * 86400 }) == true {
            try? FileManager.default.removeItem(at: item)
        }
    }

    private func sample(_ transfer: Transfer) {
        transfer.samples.append((Date(), transfer.doneBytes))
        while transfer.samples.count > 2, Date().timeIntervalSince(transfer.samples[0].0) > 4 { transfer.samples.removeFirst() }
    }

    // MARK: Sender

    /// Files and folders picked by the user. Security-scoped access is kept until the transfer ends.
    func send(to device: Device, urls: [URL]) async throws {
        var roots: [URL] = [], files: [FileEntry] = []
        for url in urls {
            if url.startAccessingSecurityScopedResource() { roots.append(url) }
            try collect(url, relative: url.lastPathComponent, into: &files)
        }
        guard !files.isEmpty else { roots.forEach { $0.stopAccessingSecurityScopedResource() }; throw DeyliError.message("Nothing to send: choose at least one file or a folder with files.") }
        let transfer = Transfer(id: UUID().uuidString.lowercased(), direction: "out", peer: Peer(id: device.id, name: device.name, emoji: device.emoji, fingerprint: "", address: device.address), files: files, state: "connecting")
        transfer.scopedRoots = roots
        transfers.insert(transfer, at: 0); bump()
        Task { await runOutgoing(transfer) }
    }

    private func collect(_ url: URL, relative: String, into files: inout [FileEntry]) throws {
        let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey])
        if values.isSymbolicLink == true { return }
        if values.isDirectory == true {
            let children = try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles]).sorted { $0.lastPathComponent < $1.lastPathComponent }
            for child in children { try collect(child, relative: "\(relative)/\(child.lastPathComponent)", into: &files) }
            return
        }
        guard values.isRegularFile == true else { return }
        guard files.count < 50000 else { throw DeyliError.message("Too many files in one share (limit 50,000).") }
        files.append(FileEntry(id: "\(files.count)", path: relative, size: Int64(values.fileSize ?? 0), modified: Int64(((values.contentModificationDate ?? Date()).timeIntervalSince1970 * 1000).rounded(.down)), source: url))
    }

    /// A text message: same offer, code check and pinning as files; the text travels in the offer.
    func sendText(to device: Device, text: String) throws {
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { throw DeyliError.message("Type a message first.") }
        guard text.utf16.count <= DeyliProtocol.maxText else { throw DeyliError.message("A message can be up to 65,536 characters. Send longer text as a file.") }
        startText(Peer(id: device.id, name: device.name, emoji: device.emoji, fingerprint: "", address: device.address), text)
    }
    private func startText(_ peer: Peer, _ text: String) {
        let transfer = Transfer(id: UUID().uuidString.lowercased(), direction: "out", peer: peer, files: [], state: "connecting")
        transfer.kind = "text"; transfer.text = text; transfer.totalBytes = Int64(text.utf8.count)
        transfers.insert(transfer, at: 0); bump()
        Task { await runOutgoing(transfer) }
    }

    func resume(_ transfer: Transfer) {
        guard ["interrupted", "failed"].contains(transfer.state) else { return }
        if transfer.kind == "text" { // a message is simply offered again, as a new share
            var peer = transfer.peer
            if let device = devices.first(where: { !$0.id.isEmpty && $0.id == peer.id }) { peer.address = device.address }
            transfers.removeAll { $0 === transfer }; startText(peer, transfer.text); return
        }
        if let device = devices.first(where: { !$0.id.isEmpty && $0.id == transfer.peer.id }) { transfer.peer.address = device.address }
        Task { await runOutgoing(transfer) }
    }

    func cancel(_ transfer: Transfer) {
        if transfer.direction == "in" { decline(transfer); return }
        transfer.cancelled = true
        guard !["completed", "partial", "failed", "rejected", "cancelled"].contains(transfer.state) else { return }
        transfer.state = "cancelled"; transfer.error = "You cancelled."; addHistory(transfer); releaseScope(transfer)
        let peer = transfer.peer
        Task { _ = try? await client.request(peer.address, "POST", "/v1/offers/\(transfer.id)/cancel", json: [String: Any](), expect: peer.fingerprint, timeout: 5) }
    }

    private func releaseScope(_ transfer: Transfer) { transfer.scopedRoots.forEach { $0.stopAccessingSecurityScopedResource() }; transfer.scopedRoots = [] }

    private func setOut(_ transfer: Transfer, _ state: String, error: String = "") { transfer.state = state; transfer.error = error; transfer.updatedAt = Date(); bump() }

    private func runOutgoing(_ transfer: Transfer) async {
        guard let identity else { return }
        transfer.cancelled = false
        do {
            setOut(transfer, "connecting")
            let (info, fingerprint) = try await client.request(transfer.peer.address, "GET", "/v1/info")
            guard info["protocol"] as? Int == DeyliProtocol.version else { throw DeyliError.message("The other device speaks a different protocol version. Update both apps.") }
            guard info["fingerprint"] as? String == fingerprint, !fingerprint.isEmpty else { throw DeyliError.message("The device’s announced key does not match its certificate. Stopped.") }
            let peerId = info["id"] as? String ?? ""
            guard peerId != identity.id else { throw DeyliError.message("That address is this device.") }
            if let pin = paired[peerId], pin.fingerprint != fingerprint { throw DeyliError.message("\(info["name"] as? String ?? "This device") is paired with a different key. Blocked. If it was reinstalled, remove it in Settings › Paired devices.") }
            if !transfer.peer.fingerprint.isEmpty, transfer.peer.id == peerId, transfer.peer.fingerprint != fingerprint { throw DeyliError.message("This device’s key changed since the transfer started. Stopped.") }
            if transfer.kind == "text", !((info["features"] as? [String]) ?? []).contains("text") { throw DeyliError.message("\(info["name"] as? String ?? "That device") has an older fileER that cannot receive messages yet. Update it, or send the text as a file.") }
            transfer.peer = Peer(id: peerId, name: info["name"] as? String ?? "", emoji: info["emoji"] as? String ?? "📡", fingerprint: fingerprint, address: transfer.peer.address)
            let secret = DeyliProtocol.newSecret()
            var offer: [String: Any] = ["protocol": DeyliProtocol.version, "shareId": transfer.id, "sender": ["id": identity.id, "name": identity.name, "emoji": identity.emoji], "files": transfer.files.map { ["id": $0.id, "path": $0.path, "size": $0.size, "modified": $0.modified] }, "commit": DeyliProtocol.commitment(secret)]
            if transfer.kind == "text" { offer["kind"] = "text"; offer["text"] = transfer.text }
            let (answer, _) = try await client.request(transfer.peer.address, "POST", "/v1/offers", json: offer, expect: fingerprint)
            let (revealed, _) = try await client.request(transfer.peer.address, "POST", "/v1/offers/\(transfer.id)/reveal", json: ["secret": secret], expect: fingerprint)
            let wait = DeyliProtocol.answerWait(codeTtl: (revealed["codeTtl"] as? NSNumber)?.doubleValue)
            transfer.code = DeyliProtocol.comparisonCode(senderSecret: secret, receiverSecret: answer["nonce"] as? String ?? "", senderFingerprint: identity.fingerprint, receiverFingerprint: fingerprint)
            transfer.qr = DeyliProtocol.qrPayload(shareId: transfer.id, proof: DeyliProtocol.qrProof(senderSecret: secret, receiverSecret: answer["nonce"] as? String ?? "", senderFingerprint: identity.fingerprint, receiverFingerprint: fingerprint))
            setOut(transfer, "awaiting-receiver")
            let started = Date()
            var status: [String: Any] = [:]
            while true {
                if transfer.cancelled { return }
                if Date().timeIntervalSince(started) > wait { throw DeyliError.message("The receiver did not answer in time.") }
                try await Task.sleep(nanoseconds: 900_000_000)
                status = try await client.request(transfer.peer.address, "GET", "/v1/offers/\(transfer.id)", expect: fingerprint).json
                let state = status["state"] as? String ?? ""
                if state == "accepted" { break }
                if state == "completed", transfer.kind == "text" { pin(transfer.peer, fingerprint); transfer.doneBytes = transfer.totalBytes; setOut(transfer, "completed"); addHistory(transfer); return }
                if state == "rejected" { setOut(transfer, "rejected", error: "The receiver declined."); addHistory(transfer); releaseScope(transfer); return }
                if state == "failed" || state == "cancelled" { setOut(transfer, state, error: status["error"] as? String ?? "The receiver stopped the share."); addHistory(transfer); releaseScope(transfer); return }
            }
            pin(transfer.peer, fingerprint)
            try await sendChunks(transfer, status: status, fingerprint: fingerprint)
        } catch {
            if transfer.cancelled { return }
            if case DeyliError.peer(let message, let status, let code) = error {
                if status == 410 { setOut(transfer, "cancelled", error: message); addHistory(transfer); releaseScope(transfer); return }
                if (code == "network" || code == "timeout"), transfer.state == "sending" { setOut(transfer, "interrupted", error: message); return }
            }
            setOut(transfer, "failed", error: error.localizedDescription); addHistory(transfer)
        }
    }

    private func sendChunks(_ transfer: Transfer, status: [String: Any], fingerprint: String) async throws {
        let token = status["token"] as? String ?? "", address = transfer.peer.address
        let have = status["have"] as? [String: Any] ?? [:]
        let work = ChunkWork()
        for file in transfer.files {
            file.chunks.removeAll(); file.error = ""
            if have[file.id] as? String == "done" { file.state = "done"; continue }
            if file.state == "error" || file.state == "finishing" { file.state = "pending" }
            for index in have[file.id] as? [Int] ?? [] { file.chunks.insert(index) }
            for index in 0..<DeyliProtocol.chunkCount(file.size) where !file.chunks.contains(index) { work.queue.append((file, index)) }
        }
        transfer.doneBytes = transfer.files.reduce(0) { $0 + ($1.state == "done" ? $1.size : $1.doneBytes) }
        setOut(transfer, "sending")
        let auth = ["Authorization": "Bearer \(token)"]

        func finish(_ file: FileEntry) async throws {
            guard file.state == "pending", file.chunks.count == DeyliProtocol.chunkCount(file.size) else { return }
            file.state = "finishing"
            _ = try await retry(transfer) { try await self.client.request(address, "POST", "/v1/offers/\(transfer.id)/files/\(file.id)/finish", json: [String: Any](), headers: auth, expect: fingerprint) }
            file.state = "done"; bump()
        }
        func abortFile(_ file: FileEntry, _ reason: String) async {
            file.state = "error"; file.error = reason; bump()
            _ = try? await client.request(address, "POST", "/v1/offers/\(transfer.id)/files/\(file.id)/abort", json: ["reason": reason], headers: auth, expect: fingerprint)
        }
        for file in transfer.files where file.size == 0 { try await finish(file) }

        await withTaskGroup(of: Void.self) { group in
            for _ in 0..<DeyliProtocol.maxParallel {
                group.addTask { @MainActor in
                    while !work.queue.isEmpty, !transfer.cancelled, work.fatal == nil {
                        let (file, index) = work.queue.removeFirst()
                        guard file.state == "pending", let source = file.source else { continue }
                        let range = DeyliProtocol.chunkRange(file.size, index)
                        let read = await Task.detached { () -> (Data, String)? in
                            guard let values = try? source.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
                                  Int64(values.fileSize ?? -1) == file.size,
                                  Int64(((values.contentModificationDate ?? .distantPast).timeIntervalSince1970 * 1000).rounded(.down)) == file.modified,
                                  let handle = try? FileHandle(forReadingFrom: source) else { return nil }
                            defer { try? handle.close() }
                            try? handle.seek(toOffset: UInt64(range.lowerBound))
                            guard let data = try? handle.read(upToCount: range.count), data.count == range.count else { return nil }
                            return (data, DeyliProtocol.sha256Hex(data))
                        }.value
                        guard let (data, hash) = read else { await abortFile(file, "The source file changed or was deleted while sending."); continue }
                        do {
                            _ = try await self.retry(transfer) { try await self.client.request(address, "PUT", "/v1/offers/\(transfer.id)/files/\(file.id)/chunks/\(index)", body: data, headers: auth.merging(["X-Deyli-Sha256": hash, "Content-Type": "application/octet-stream"]) { $1 }, expect: fingerprint, timeout: 120) }
                        } catch { work.fatal = work.fatal ?? error; work.queue.removeAll(); break }
                        file.chunks.insert(index); transfer.doneBytes += Int64(data.count); self.sample(transfer)
                        do { try await finish(file) } catch { work.fatal = work.fatal ?? error; work.queue.removeAll() }
                    }
                }
            }
        }
        if let fatal = work.fatal { throw fatal }
        if transfer.cancelled { return }
        let failed = transfer.files.filter { $0.state == "error" }
        setOut(transfer, failed.isEmpty ? "completed" : "partial", error: failed.isEmpty ? "" : "\(failed.count) file(s) stopped: \(failed[0].error)")
        addHistory(transfer); releaseScope(transfer)
    }

    private func retry<T>(_ transfer: Transfer, attempts: Int = 6, _ task: () async throws -> T) async throws -> T {
        var attempt = 1
        while true {
            do { return try await task() } catch {
                if transfer.cancelled { throw error }
                if case DeyliError.peer(_, let status, _) = error, [401, 403, 404, 410].contains(status) { throw error }
                if attempt >= attempts { throw error }
                try await Task.sleep(nanoseconds: UInt64(min(16, pow(2, Double(attempt)))) * 1_000_000_000)
                attempt += 1
            }
        }
    }
}

// MARK: - Peer request routing (called on the connection's task, hops to the main actor for state)

extension AppModel: PeerRequestHandler {
    nonisolated func handle(_ request: HTTPRequest, body: BodyReader) async -> HTTPResponse {
        let parts = request.path.split(separator: "?").first.map { $0.split(separator: "/").map(String.init) } ?? []
        let fp = request.peerFingerprint
        do {
            guard parts.first == "v1" else { throw HTTPFail(status: 404, message: "Unknown endpoint.") }
            if request.method == "GET", parts == ["v1", "info"] { return .json(200, await info()) }
            guard parts.count >= 2, parts[1] == "offers" else { throw HTTPFail(status: 404, message: "Unknown endpoint.") }
            if request.method == "POST", parts.count == 2 {
                let json = try await readJSON(body)
                return .json(200, try await receiveOffer(json, fingerprint: fp, address: request.peerAddress))
            }
            guard parts.count >= 3 else { throw HTTPFail(status: 404, message: "Unknown endpoint.") }
            let transfer = try await incoming(parts[2], fp)
            let token = (request.headers["authorization"] ?? "").replacingOccurrences(of: "Bearer ", with: "")
            switch (request.method, parts.count, parts.count > 3 ? parts[3] : "") {
            case ("POST", 4, "reveal"): let json = try await readJSON(body); return .json(200, try await receiveReveal(transfer, json))
            case ("GET", 3, _): return .json(200, await offerStatus(transfer))
            case ("POST", 4, "cancel"): await closeIncoming(transfer, state: "cancelled", error: "The sender cancelled."); return .json(200, [String: Any]())
            case ("PUT", 7, "files") where parts[5] == "chunks":
                let index = Int(parts[6]) ?? -1
                let (fd, range) = try await chunkTarget(transfer, fileId: parts[4], index: index, token: token, length: request.contentLength)
                var hasher = SHA256(), position = range.lowerBound
                while let piece = try await body.next() {
                    guard position + Int64(piece.count) <= range.upperBound else { throw HTTPFail(status: 400, message: "Chunk is too long.") }
                    hasher.update(data: piece)
                    let written = piece.withUnsafeBytes { pwrite(fd, $0.baseAddress, piece.count, off_t(position)) }
                    guard written == piece.count else { throw HTTPFail(status: 500, message: "Disk write failed.") }
                    position += Int64(piece.count)
                }
                guard position == range.upperBound else { throw HTTPFail(status: 400, message: "Chunk was cut short.") }
                let hash = hasher.finalize().map { String(format: "%02x", $0) }.joined()
                guard hash == request.headers["x-deyli-sha256"] else { throw HTTPFail(status: 422, message: "Chunk hash mismatch.", code: "hash") }
                await chunkDone(transfer, fileId: parts[4], index: index)
                return .json(200, ["ok": true])
            case ("POST", 6, "files") where parts[5] == "finish": return .json(200, try await finishFile(transfer, fileId: parts[4], token: token))
            case ("POST", 6, "files") where parts[5] == "abort":
                let json = try await readJSON(body)
                try await failFile(transfer, fileId: parts[4], token: token, reason: String((json["reason"] as? String ?? "The sender stopped this file.").prefix(300)))
                return .json(200, [String: Any]())
            default: throw HTTPFail(status: 404, message: "Unknown endpoint.")
            }
        } catch let fail as HTTPFail {
            return .error(fail.status, fail.message, code: fail.code)
        } catch {
            return .error(400, error.localizedDescription)
        }
    }

    private nonisolated func readJSON(_ body: BodyReader) async throws -> [String: Any] {
        let data = try await body.readAll()
        guard let object = (data.isEmpty ? [:] : try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { throw HTTPFail(status: 400, message: "Invalid JSON.") }
        return object
    }
}
