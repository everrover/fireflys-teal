import Foundation
import Network
import Security

// MARK: - HTTP/1.1 over TLS server (Network.framework)

struct HTTPRequest {
    let method: String
    let path: String
    let headers: [String: String]
    let contentLength: Int64
    let peerFingerprint: String
    let peerAddress: String
}

struct HTTPResponse {
    var status: Int
    var body: Data
    static func json(_ status: Int, _ object: Any) -> HTTPResponse { HTTPResponse(status: status, body: (try? JSONSerialization.data(withJSONObject: object)) ?? Data("{}".utf8)) }
    static func error(_ status: Int, _ message: String, code: String? = nil) -> HTTPResponse { json(status, code.map { ["error": message, "code": $0] } ?? ["error": message]) }
}

protocol PeerRequestHandler: AnyObject {
    func handle(_ request: HTTPRequest, body: BodyReader) async -> HTTPResponse
}

/// Reads exactly the request body from the connection, in pieces as they arrive (backpressure: nothing is read ahead).
final class BodyReader {
    private let connection: PeerConnection
    private(set) var remaining: Int64
    init(connection: PeerConnection, length: Int64) { self.connection = connection; remaining = length }
    func next() async throws -> Data? {
        guard remaining > 0 else { return nil }
        let piece = try await connection.read(max: Int(min(remaining, 1 << 20)))
        remaining -= Int64(piece.count)
        return piece
    }
    func readAll(limit: Int = 16 << 20) async throws -> Data {
        guard remaining <= limit else { throw DeyliError.peer("Request too large.", status: 413, code: nil) }
        var data = Data()
        while let piece = try await next() { data.append(piece) }
        return data
    }
    func drain() async { while (try? await next()) != nil {} }
}

final class PeerConnection {
    private let connection: NWConnection
    private var buffer = Data()
    private weak var handler: PeerRequestHandler?
    private var fingerprint = ""
    private var address = ""
    private let queue = DispatchQueue(label: "deyli.peer.connection")

    init(_ connection: NWConnection, handler: PeerRequestHandler) { self.connection = connection; self.handler = handler }

    func start() {
        // Strong capture keeps this object alive for the connection's lifetime; cleared when it ends.
        connection.stateUpdateHandler = { state in
            switch state {
            case .ready:
                self.fingerprint = Self.peerFingerprint(self.connection)
                if case .hostPort(let host, _) = self.connection.endpoint { self.address = "\(host)".replacingOccurrences(of: "::ffff:", with: "").components(separatedBy: "%").first ?? "" }
                Task { await self.serve() }
            case .failed, .cancelled: self.connection.stateUpdateHandler = nil
            default: break
            }
        }
        connection.start(queue: queue)
    }

    static func peerFingerprint(_ connection: NWConnection) -> String {
        guard let metadata = connection.metadata(definition: NWProtocolTLS.definition) as? NWProtocolTLS.Metadata else { return "" }
        var der: Data?
        sec_protocol_metadata_access_peer_certificate_chain(metadata.securityProtocolMetadata) { certificate in
            if der == nil { der = SecCertificateCopyData(sec_certificate_copy_ref(certificate).takeRetainedValue()) as Data }
        }
        return der.map(DeyliProtocol.sha256Hex) ?? ""
    }

    func read(max: Int) async throws -> Data {
        if !buffer.isEmpty { let piece = buffer.prefix(max); buffer.removeFirst(piece.count); return Data(piece) }
        return try await withCheckedThrowingContinuation { continuation in
            connection.receive(minimumIncompleteLength: 1, maximumLength: max) { data, _, complete, error in
                if let error { continuation.resume(throwing: error) }
                else if let data, !data.isEmpty { continuation.resume(returning: data) }
                else if complete { continuation.resume(throwing: DeyliError.message("Connection closed.")) }
                else { continuation.resume(returning: Data()) }
            }
        }
    }

    private func readHead() async throws -> Data? {
        while true {
            if let range = buffer.range(of: Data("\r\n\r\n".utf8)) {
                let head = buffer[..<range.lowerBound]; buffer.removeSubrange(..<range.upperBound); return Data(head)
            }
            if buffer.count > 64 * 1024 { throw DeyliError.message("Header too large.") }
            let piece = try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Data?, Error>) in
                connection.receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { data, _, complete, error in
                    if let error { continuation.resume(throwing: error) } else if let data, !data.isEmpty { continuation.resume(returning: data) } else { continuation.resume(returning: complete ? nil : Data()) }
                }
            }
            guard let piece else { return nil }
            buffer.append(piece)
        }
    }

    private func serve() async {
        do {
            while let head = try await readHead() {
                let lines = String(decoding: head, as: UTF8.self).components(separatedBy: "\r\n")
                let start = lines.first?.split(separator: " ") ?? []
                guard start.count >= 2 else { break }
                var headers: [String: String] = [:]
                for line in lines.dropFirst() { if let colon = line.firstIndex(of: ":") { headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces) } }
                if headers["transfer-encoding"] != nil { send(.error(411, "Content-Length is required.")); break }
                let length = Int64(headers["content-length"] ?? "0") ?? 0
                let request = HTTPRequest(method: String(start[0]), path: String(start[1]), headers: headers, contentLength: length, peerFingerprint: fingerprint, peerAddress: address)
                let reader = BodyReader(connection: self, length: length)
                let response: HTTPResponse
                if fingerprint.isEmpty { response = .error(401, "A client certificate is required.") }
                else if let handler { response = await handler.handle(request, body: reader) }
                else { response = .error(503, "Not ready.") }
                await reader.drain()
                send(response)
            }
        } catch {}
        connection.cancel()
    }

    private func send(_ response: HTTPResponse) {
        let reason = [200: "OK", 400: "Bad Request", 401: "Unauthorized", 403: "Forbidden", 404: "Not Found", 409: "Conflict", 410: "Gone", 413: "Payload Too Large", 422: "Unprocessable Entity", 429: "Too Many Requests"][response.status] ?? "Error"
        var head = "HTTP/1.1 \(response.status) \(reason)\r\nContent-Type: application/json\r\nContent-Length: \(response.body.count)\r\nConnection: keep-alive\r\n\r\n"
        if response.status >= 500 { head = head.replacingOccurrences(of: "keep-alive", with: "close") }
        connection.send(content: Data(head.utf8) + response.body, completion: .contentProcessed { _ in })
    }
}

final class PeerServer {
    private var listener: NWListener?
    private(set) var port: UInt16 = 0
    var onState: ((String, String) -> Void)?

    func start(identity: DeviceIdentity, preferredPort: UInt16, txt: [String: String], handler: PeerRequestHandler, advertise: Bool) {
        stop()
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_local_identity(tls.securityProtocolOptions, sec_identity_create(identity.identity)!)
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv13)
        sec_protocol_options_set_peer_authentication_required(tls.securityProtocolOptions, true)
        // Self-signed peers: accept any certificate here; the fingerprint is checked per request and bound by the comparison code.
        sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, _, complete in complete(true) }, DispatchQueue.global())
        let parameters = NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
        func make(_ port: NWEndpoint.Port) -> NWListener? { try? NWListener(using: parameters, on: port) }
        guard let listener = make(NWEndpoint.Port(rawValue: preferredPort) ?? .any) ?? make(.any) else { onState?("error", "Could not open a receiving port."); return }
        if advertise { listener.service = NWListener.Service(name: "\(txt["name"] ?? "fileER") \(txt["id"]?.prefix(4) ?? "")", type: DeyliProtocol.serviceType, domain: nil, txtRecord: NWTXTRecord(txt)) }
        listener.newConnectionHandler = { connection in PeerConnection(connection, handler: handler).start() }
        listener.stateUpdateHandler = { [weak self, weak listener] state in
            switch state {
            case .ready: self?.port = listener?.port?.rawValue ?? 0; self?.onState?("listening", "")
            case .failed(let error):
                if case .posix(let code) = error, code == .EADDRINUSE, preferredPort != 0 { self?.start(identity: identity, preferredPort: 0, txt: txt, handler: handler, advertise: advertise) }
                else {
                    // iOS can tear down a listening socket while the app is suspended (NWError -65569 DefunctConnection).
                    // The listener cannot come back by itself: drop it and let the app model start a new one.
                    listener?.cancel(); self?.onState?("error", error.localizedDescription)
                }
            case .waiting(let error): self?.onState?("waiting", "\(error.localizedDescription). Allow Local Network access for fileER in Settings.")
            default: break
            }
        }
        listener.start(queue: DispatchQueue(label: "deyli.listener"))
        self.listener = listener
    }

    func stop() { listener?.cancel(); listener = nil }
}

// MARK: - HTTPS client with mutual TLS and fingerprint pinning (URLSession)

final class PeerClient: NSObject, URLSessionTaskDelegate {
    private let identity: DeviceIdentity
    private var sessions: [String: URLSession] = [:]
    private var seen: [ObjectIdentifier: String] = [:]
    private var expected: [URLSession: String] = [:]
    private let lock = NSLock()

    init(identity: DeviceIdentity) { self.identity = identity }

    private func session(for fingerprint: String?) -> URLSession {
        lock.lock(); defer { lock.unlock() }
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 60
        configuration.httpMaximumConnectionsPerHost = DeyliProtocol.maxParallel + 1
        guard let fingerprint else { return URLSession(configuration: configuration, delegate: self, delegateQueue: nil) }
        if let existing = sessions[fingerprint] { return existing }
        let session = URLSession(configuration: configuration, delegate: self, delegateQueue: nil)
        sessions[fingerprint] = session; expected[session] = fingerprint
        return session
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge, completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        switch challenge.protectionSpace.authenticationMethod {
        case NSURLAuthenticationMethodServerTrust:
            guard let trust = challenge.protectionSpace.serverTrust, let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let leaf = chain.first else { return completionHandler(.cancelAuthenticationChallenge, nil) }
            let fingerprint = DeyliProtocol.sha256Hex(SecCertificateCopyData(leaf) as Data)
            lock.lock(); seen[ObjectIdentifier(session)] = fingerprint; let want = expected[session]; lock.unlock()
            if let want, want != fingerprint { return completionHandler(.cancelAuthenticationChallenge, nil) }
            completionHandler(.useCredential, URLCredential(trust: trust))
        case NSURLAuthenticationMethodClientCertificate:
            completionHandler(.useCredential, URLCredential(identity: identity.identity, certificates: nil, persistence: .forSession))
        default: completionHandler(.performDefaultHandling, nil)
        }
    }

    /// Sends one request. With `expect`, the server certificate must have that fingerprint; without, the seen fingerprint is returned.
    func request(_ address: String, _ method: String, _ path: String, json: Any? = nil, body: Data? = nil, headers: [String: String] = [:], expect: String? = nil, timeout: TimeInterval = 30) async throws -> (json: [String: Any], fingerprint: String) {
        guard let url = URL(string: "https://\(address)\(path)") else { throw DeyliError.message("Invalid address \(address).") }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = method
        for (key, value) in headers { request.setValue(value, forHTTPHeaderField: key) }
        if let json { request.httpBody = try JSONSerialization.data(withJSONObject: json); request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        else if let body { request.httpBody = body }
        let session = session(for: expect)
        let (data, response): (Data, URLResponse)
        do { (data, response) = try await session.data(for: request) }
        catch let error as URLError {
            if error.code == .cancelled || error.code == .serverCertificateUntrusted || error.code == .secureConnectionFailed, expect != nil { throw DeyliError.peer("The device presented a different certificate than expected. Stopped for safety.", status: 0, code: "fingerprint") }
            throw DeyliError.peer(Self.networkMessage(error), status: 0, code: error.code == .timedOut ? "timeout" : "network")
        }
        if expect == nil { session.finishTasksAndInvalidate() }
        let object = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        if status >= 400 { throw DeyliError.peer(object["error"] as? String ?? "Peer answered \(status)", status: status, code: object["code"] as? String) }
        // The fingerprint for the info call: read from the trust challenge of this session's (only) connection.
        lock.lock(); let seenFingerprint = seen.removeValue(forKey: ObjectIdentifier(session)); lock.unlock()
        let fingerprint = expect ?? seenFingerprint ?? ""
        return (object, fingerprint)
    }

    static func networkMessage(_ error: URLError) -> String {
        switch error.code {
        case .cannotConnectToHost: "Connection refused. Is fileER running on that device?"
        case .timedOut: "The device did not answer in time."
        case .notConnectedToInternet, .networkConnectionLost: "The network connection was lost."
        case .cannotFindHost: "Address not found."
        default: error.localizedDescription
        }
    }
}

// MARK: - Discovery (Bonjour). mDNS data is untrusted: it only suggests an address.

struct NearbyService: Equatable {
    var id: String, name: String, emoji: String, fingerprint: String, protocolVersion: Int, address: String, platform: String = ""
}

final class Discovery {
    private var browser: NWBrowser?
    private var resolving: [String: NWConnection] = [:]
    var onChange: (([String: NearbyService]) -> Void)?
    private var found: [String: NearbyService] = [:]
    private let queue = DispatchQueue(label: "deyli.discovery")
    var ownId = ""
    /// Set when the browser failed (for example after the app was suspended); the app model restarts it.
    private(set) var failed = false
    var isRunning: Bool { browser != nil && !failed }

    func start() {
        stop()
        let browser = NWBrowser(for: .bonjourWithTXTRecord(type: DeyliProtocol.serviceType, domain: nil), using: NWParameters())
        browser.browseResultsChangedHandler = { [weak self] results, _ in self?.update(results) }
        browser.stateUpdateHandler = { [weak self] state in if case .failed = state { self?.failed = true } }
        failed = false
        browser.start(queue: queue)
        self.browser = browser
    }
    func stop() { browser?.cancel(); browser = nil; resolving.values.forEach { $0.cancel() }; resolving.removeAll(); found.removeAll(); publish() }

    private func update(_ results: Set<NWBrowser.Result>) {
        var ids = Set<String>()
        for result in results {
            guard case .bonjour(let txt) = result.metadata, let id = txt["id"], id != ownId else { continue }
            ids.insert(id)
            let base = NearbyService(id: String(id.prefix(64)), name: String((txt["name"] ?? "Device").prefix(60)), emoji: String((txt["emoji"] ?? "📡").prefix(8)), fingerprint: txt["fp"] ?? "", protocolVersion: Int(txt["v"] ?? "") ?? 0, address: found[id]?.address ?? "", platform: String((txt["os"] ?? "").prefix(16)))
            if found[id]?.address.isEmpty ?? true, resolving[id] == nil { resolve(result.endpoint, base) } else { found[id] = base; publish() }
        }
        for id in found.keys where !ids.contains(id) { found[id] = nil }
        publish()
    }

    private func resolve(_ endpoint: NWEndpoint, _ base: NearbyService) {
        let parameters = NWParameters.tcp
        (parameters.defaultProtocolStack.internetProtocol as? NWProtocolIP.Options)?.version = .v4
        let connection = NWConnection(to: endpoint, using: parameters)
        resolving[base.id] = connection
        connection.stateUpdateHandler = { [weak self] state in
            guard let self else { return }
            switch state {
            case .ready:
                if case .hostPort(let host, let port) = connection.currentPath?.remoteEndpoint {
                    var service = base
                    service.address = "\("\(host)".components(separatedBy: "%").first ?? ""):\(port.rawValue)"
                    self.found[base.id] = service; self.publish()
                }
                connection.cancel(); self.resolving[base.id] = nil
            case .failed, .waiting: connection.cancel(); self.resolving[base.id] = nil
            default: break
            }
        }
        connection.start(queue: queue)
    }

    private func publish() { let snapshot = found; DispatchQueue.main.async { self.onChange?(snapshot) } }
}
