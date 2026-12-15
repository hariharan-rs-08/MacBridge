import CryptoKit
import Foundation
import Network

/// The webhook listener (docs 6.9): off by default; `127.0.0.1` only (LAN
/// binding with TLS is not built yet); `POST /hooks/<hook-id>` signed with
/// `HMAC-SHA256(secret, timestamp + "." + body)`; 5-minute window with a
/// replay cache; 64 KiB bodies; 30 requests per minute per hook.
public final class WebhookListener: @unchecked Sendable {
    public struct Hook: Codable, Sendable, Equatable {
        public var id: UUID
        public var secret: Data          // 256 bits, shown once on the Mac
        public init(id: UUID = UUID(), secret: Data = Data((0..<32).map { _ in UInt8.random(in: 0...255) })) {
            self.id = id
            self.secret = secret
        }
    }

    public enum Verdict: Equatable, Sendable {
        case accepted(UUID)
        case refused(status: Int, reason: String)
    }

    public static let maxBody = 65_536
    public static let window: TimeInterval = 300
    public static let perMinute = 30

    private let hooks: @Sendable () -> [Hook]
    private let fire: @Sendable (UUID) async -> Bool
    private let queue = DispatchQueue(label: "macbridge.webhooks")
    private let lock = NSLock()
    private var seen: [String: Date] = [:]
    private var calls: [UUID: [Date]] = [:]
    private var listener: NWListener?

    public init(hooks: @escaping @Sendable () -> [Hook], fire: @escaping @Sendable (UUID) async -> Bool) {
        self.hooks = hooks
        self.fire = fire
    }

    /// Listens on 127.0.0.1:`port` (0 = any); returns the port.
    public func start(port: UInt16) async throws -> UInt16 {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port) ?? .any)
        parameters.allowLocalEndpointReuse = true
        Log.webhook.info("Webhook listener starting on 127.0.0.1:\(port, privacy: .public)")
        let listener: NWListener
        do {
            listener = try NWListener(using: parameters)
        } catch {
            Log.webhook.error("Webhook listener couldn't be created: \(String(describing: error), privacy: .public)")
            throw error
        }
        self.listener = listener
        listener.newConnectionHandler = { [weak self] connection in self?.serve(connection) }
        return try await withCheckedThrowingContinuation { continuation in
            let once = NSLock()
            nonisolated(unsafe) var done = false
            listener.stateUpdateHandler = { state in
                switch state {
                case .ready: Log.webhook.notice("Webhook listener ready on 127.0.0.1:\(listener.port?.rawValue ?? 0, privacy: .public)")
                case let .failed(error): Log.webhook.error("Webhook listener failed: \(String(describing: error), privacy: .public)")
                case let .waiting(error): Log.webhook.info("Webhook listener waiting: \(String(describing: error), privacy: .public)")
                case .cancelled: Log.webhook.info("Webhook listener cancelled")
                default: break
                }
                let first = once.withLock { () -> Bool in
                    switch state {
                    case .ready, .failed: defer { done = true }; return !done
                    default: return false
                    }
                }
                guard first else { return }
                if case let .failed(error) = state { continuation.resume(throwing: error) } else { continuation.resume(returning: listener.port?.rawValue ?? 0) }
            }
            listener.start(queue: queue)
        }
    }

    public func stop() {
        if listener != nil { Log.webhook.notice("Webhook listener stopping") }
        listener?.cancel()
        listener = nil
    }

    // MARK: - HTTP

    private func serve(_ connection: NWConnection) {
        connection.start(queue: queue)
        receive(connection, buffer: Data())
        queue.asyncAfter(deadline: .now() + 10) { connection.cancel() }     // slow clients don't stay
    }

    private func receive(_ connection: NWConnection, buffer: Data) {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 16_384) { [weak self] data, _, complete, error in
            guard let self else { return }
            var buffer = buffer
            if let data { buffer.append(data) }
            if buffer.count > Self.maxBody + 8192 {
                Log.webhook.notice("Webhook request rejected (413): over \(buffer.count, privacy: .public) bytes before the body was complete")
                self.respond(connection, 413, "Too large")
                return
            }
            if let request = HTTPRequest(buffer) {
                Task {
                    let verdict = await self.check(request, now: Date())
                    switch verdict {
                    case let .accepted(id):
                        let fired = await self.fire(id)
                        if fired {
                            Log.webhook.info("Webhook request accepted for hook \(id.uuidString); automation triggered")
                        } else {
                            Log.webhook.notice("Webhook request for hook \(id.uuidString) verified, but no enabled automation uses it (404)")
                        }
                        self.respond(connection, fired ? 204 : 404, fired ? "" : "No enabled automation")
                    case let .refused(status, reason):
                        Log.webhook.notice("Webhook request rejected (\(status, privacy: .public)): \(reason, privacy: .public)")
                        self.respond(connection, status, reason)
                    }
                }
            } else if complete || error != nil {
                if let error {
                    Log.webhook.notice("Webhook request rejected (400): connection error \(String(describing: error), privacy: .public)")
                } else {
                    Log.webhook.notice("Webhook request rejected (400): incomplete or malformed HTTP")
                }
                self.respond(connection, 400, "Bad request")
            } else {
                self.receive(connection, buffer: buffer)
            }
        }
    }

    private func respond(_ connection: NWConnection, _ status: Int, _ text: String) {
        let reason = [204: "No Content", 400: "Bad Request", 401: "Unauthorized", 404: "Not Found", 405: "Method Not Allowed",
                      413: "Payload Too Large", 429: "Too Many Requests"][status] ?? "Error"
        let response = "HTTP/1.1 \(status) \(reason)\r\nContent-Length: \(text.utf8.count)\r\nConnection: close\r\n\r\n\(text)"
        connection.send(content: Data(response.utf8), completion: .contentProcessed { _ in connection.cancel() })
    }

    // MARK: - Checks (testable without sockets)

    /// Everything 6.9 requires, in order.
    func check(_ request: HTTPRequest, now: Date) async -> Verdict {
        guard request.method == "POST" else { return .refused(status: 405, reason: "POST only") }
        let parts = request.path.split(separator: "/")
        guard parts.count == 2, parts[0] == "hooks", let id = UUID(uuidString: String(parts[1])),
              let hook = hooks().first(where: { $0.id == id }) else { return .refused(status: 404, reason: "Unknown hook") }
        guard request.body.count <= Self.maxBody else { return .refused(status: 413, reason: "Body over 64 KiB") }
        guard let stamp = request.headers["x-macbridge-timestamp"], let seconds = Double(stamp),
              abs(now.timeIntervalSince1970 - seconds) <= Self.window else { return .refused(status: 401, reason: "Timestamp missing or outside 5 minutes") }
        guard let signature = request.headers["x-macbridge-signature"], Self.valid(signature, secret: hook.secret, timestamp: stamp, body: request.body) else {
            return .refused(status: 401, reason: "Bad signature")
        }
        let accepted: Verdict = lock.withLock {
            seen = seen.filter { now.timeIntervalSince($0.value) < Self.window }
            if seen[signature] != nil { return .refused(status: 401, reason: "Replayed request") }
            var recent = calls[id, default: []].filter { now.timeIntervalSince($0) < 60 }
            guard recent.count < Self.perMinute else {
                calls[id] = recent
                return .refused(status: 429, reason: "Too many requests")
            }
            recent.append(now)
            calls[id] = recent
            seen[signature] = now
            return .accepted(id)
        }
        return accepted
    }

    /// Hex HMAC-SHA256 of `timestamp.body`, compared in constant time.
    static func valid(_ signature: String, secret: Data, timestamp: String, body: Data) -> Bool {
        guard let given = Data(hex: signature.lowercased().replacingOccurrences(of: "sha256=", with: "")) else { return false }
        return HMAC<SHA256>.isValidAuthenticationCode(given, authenticating: Data((timestamp + ".").utf8) + body, using: SymmetricKey(data: secret))
    }

    /// What a caller computes (shown in the Mac app's instructions).
    public static func signature(secret: Data, timestamp: String, body: Data) -> String {
        HMAC<SHA256>.authenticationCode(for: Data((timestamp + ".").utf8) + body, using: SymmetricKey(data: secret))
            .map { String(format: "%02x", $0) }.joined()
    }
}

/// A minimal HTTP/1.1 request: request line, headers, Content-Length body.
struct HTTPRequest: Sendable {
    var method: String
    var path: String
    var headers: [String: String]
    var body: Data

    /// Nil until the whole request (headers and body) is in `data`.
    init?(_ data: Data) {
        guard let end = data.range(of: Data("\r\n\r\n".utf8)) else { return nil }
        let head = String(decoding: data[..<end.lowerBound], as: UTF8.self)
        var lines = head.components(separatedBy: "\r\n")
        let requestLine = lines.removeFirst().split(separator: " ")
        guard requestLine.count == 3 else { return nil }
        method = String(requestLine[0])
        path = String(requestLine[1])
        var headers: [String: String] = [:]
        for line in lines {
            guard let colon = line.firstIndex(of: ":") else { continue }
            headers[line[..<colon].lowercased()] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        self.headers = headers
        let length = Int(headers["content-length"] ?? "0") ?? 0
        let bodyStart = end.upperBound
        guard length >= 0, data.count - bodyStart >= min(length, WebhookListener.maxBody + 1) else { return nil }
        body = Data(data[bodyStart..<min(data.count, bodyStart + length)])
    }
}

extension Data {
    init?(hex: String) {
        guard hex.count % 2 == 0 else { return nil }
        var bytes: [UInt8] = []
        var index = hex.startIndex
        while index < hex.endIndex {
            let next = hex.index(index, offsetBy: 2)
            guard let byte = UInt8(hex[index..<next], radix: 16) else { return nil }
            bytes.append(byte)
            index = next
        }
        self.init(bytes)
    }
}
