import ETCore
import Foundation
import Network
import Synchronization

/// The Browser's HTTP proxy on 127.0.0.1 (PLAN-lan §3.5): the web view's
/// connections to LAN names (`*.local`, bare names, private addresses) go to
/// one machine's LAN through etd (`connect_lan`); the rest (a page's images
/// from image.tmdb.org, …) go out directly from the phone, as in any
/// browser. `CONNECT host:port` becomes a tunnel; a plain
/// `GET http://host/…` is sent on with its path only and
/// `Connection: close`, one request per connection. A request without
/// `login` gets a 407 (Board #208).
final class LanProxy: Sendable {
    typealias Open = @Sendable (_ host: String, _ port: UInt16) async throws -> LanPipe

    /// For the web view's ProxyConfiguration; new for each proxy.
    let login = ProxyLogin()
    private let listener: NWListener
    private let open: Open
    private let log: @Sendable (String) -> Void
    /// Why a page could not be opened: WebKit doesn't show the 502 page
    /// for a `CONNECT`, only "The network connection was lost".
    private let failed: @Sendable (String) -> Void
    private let queue = DispatchQueue(label: "xyz.ericsharma.et.lan-proxy")
    private let connections = Mutex<[ObjectIdentifier: NWConnection]>([:])
    /// L0: log once whether WebKit sends plain http as CONNECT or not.
    private let loggedKinds = Mutex<Set<String>>([])

    init(open: @escaping Open, log: @escaping @Sendable (String) -> Void,
         failed: @escaping @Sendable (String) -> Void) throws {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: .any)
        listener = try NWListener(using: parameters)
        self.open = open
        self.log = log
        self.failed = failed
    }

    /// Starts listening; returns the port.
    func start() async throws -> UInt16 {
        let resumed = Mutex(false)
        return try await withCheckedThrowingContinuation { continuation in
            listener.stateUpdateHandler = { [listener, log] state in
                switch state {
                case .ready:
                    guard resumed.withLock({ let was = $0; $0 = true; return !was }) else { return }
                    continuation.resume(returning: listener.port?.rawValue ?? 0)
                case .failed(let error):
                    log("LAN proxy: \(error)")
                    guard resumed.withLock({ let was = $0; $0 = true; return !was }) else { return }
                    continuation.resume(throwing: error)
                default:
                    break
                }
            }
            listener.newConnectionHandler = { [weak self] in self?.serve($0) }
            listener.start(queue: queue)
        }
    }

    /// False once the system took the socket away (the app was suspended).
    var isListening: Bool {
        if case .ready = listener.state { return true }
        return false
    }

    func stop() {
        listener.cancel()
        for connection in connections.withLock({ let all = $0.values; $0 = [:]; return all }) {
            connection.cancel()
        }
    }

    private func serve(_ connection: NWConnection) {
        let key = ObjectIdentifier(connection)
        connections.withLock { $0[key] = connection }
        connection.start(queue: queue)
        Task {
            defer {
                connection.cancel()
                _ = connections.withLock { $0.removeValue(forKey: key) }
            }
            do {
                try await relay(connection)
            } catch {
                log("LAN proxy: \(error)")
            }
        }
    }

    private func relay(_ connection: NWConnection) async throws {
        var head = Data()
        while ProxyRequest.headEnd(head) == nil {
            guard head.count < 64 * 1024, let chunk = try await connection.receiveChunk() else { return }
            head.append(chunk)
        }
        // Another app on the phone has no login.
        guard let end = ProxyRequest.headEnd(head), login.accepts(head[..<end.lowerBound]) else {
            try await connection.sendData(ProxyLogin.challenge)
            return
        }
        guard let request = ProxyRequest(head) else {
            try await connection.sendData(ProxyRequest.answer(400, "E.T. cannot read this request."))
            return
        }
        if loggedKinds.withLock({ $0.insert(request.kind).inserted }) {
            log("LAN proxy: \(request.kind) \(request.host):\(request.port)")
        }
        let pipe: any ProxyUpstream
        do {
            if ProxyRequest.isLAN(request.host) {
                pipe = try await open(request.host, request.port)
            } else {
                if loggedKinds.withLock({ $0.insert("direct").inserted }) {
                    log("LAN proxy: direct \(request.host):\(request.port)")
                }
                pipe = try await DirectPipe.open(request.host, port: request.port)
            }
        } catch {
            let why = "\(request.host):\(request.port): \(error.localizedDescription)"
            log("LAN proxy: \(why)")
            failed(why)
            try await connection.sendData(ProxyRequest.answer(502, why))
            return
        }
        if request.isConnect {
            try await connection.sendData(Data("HTTP/1.1 200 Connection Established\r\n\r\n".utf8))
        }
        if !request.forward.isEmpty {
            try await pipe.write(request.forward)
        }
        // App → LAN until the web view closes its side; LAN → app until the
        // LAN side closes, which ends the connection. Plain tasks, no task
        // group (see LanBrowser.ask).
        let up = Task {
            while let chunk = try? await connection.receiveChunk() {
                guard (try? await pipe.write(chunk)) != nil else { break }
            }
            await pipe.finish()
        }
        let down = Task {
            while let bytes = try? await pipe.read(), !bytes.isEmpty {
                guard (try? await connection.sendData(bytes)) != nil else { break }
            }
            connection.cancel()
        }
        await up.value
        await down.value
    }
}

/// Where the proxy sends a connection's bytes: etd (`LanPipe`) or the
/// internet (`DirectPipe`).
protocol ProxyUpstream: Sendable {
    /// Up to 64 KiB; empty: the other side closed.
    func read() async throws -> Data
    func write(_ bytes: Data) async throws
    /// No more bytes from the web view.
    func finish() async
}

extension LanPipe: ProxyUpstream {}

/// A TCP connection from the phone itself, for hosts outside the LAN.
final class DirectPipe: ProxyUpstream {
    private let connection: NWConnection

    private init(_ connection: NWConnection) {
        self.connection = connection
    }

    /// How long a connection may take, waits for the network included.
    static let timeout: TimeInterval = 15

    /// Ready, or why not. A wait (no network yet, no answer from DNS) is
    /// not a failure: the connection tries again when the network changes,
    /// until `timeout` ends it with the wait's reason. Only an answer from
    /// the other side (`isFinal`) fails it at once (Board #315).
    static func open(_ host: String, port: UInt16) async throws -> DirectPipe {
        let tcp = NWProtocolTCP.Options()
        tcp.connectionTimeout = Int(timeout)
        let connection = NWConnection(host: NWEndpoint.Host(host), port: NWEndpoint.Port(rawValue: port) ?? .http,
                                      using: NWParameters(tls: nil, tcp: tcp))
        // The last wait's reason, until the outcome.
        let state = Mutex<(done: Bool, waiting: NWError?)>((false, nil))
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            @Sendable func finish(_ outcome: Result<Void, any Error>) {
                guard state.withLock({ let was = $0.done; $0.done = true; return !was }) else { return }
                if case .failure = outcome { connection.cancel() }
                continuation.resume(with: outcome)
            }
            connection.stateUpdateHandler = { update in
                switch update {
                case .ready: finish(.success(()))
                case .failed(let error): finish(.failure(error))
                case .waiting(let error) where isFinal(error): finish(.failure(error))
                case .waiting(let error): state.withLock { $0.waiting = error }
                case .cancelled: finish(.failure(CancellationError()))
                default: break
                }
            }
            connection.start(queue: .global())
            DispatchQueue.global().asyncAfter(deadline: .now() + timeout) {
                finish(.failure(state.withLock { $0.waiting } ?? NWError.posix(.ETIMEDOUT)))
            }
        }
        connection.stateUpdateHandler = nil
        return DirectPipe(connection)
    }

    /// The other side answered: nothing listens on the port, or the name
    /// does not exist. Trying again would get the same answer.
    private static func isFinal(_ error: NWError) -> Bool {
        switch error {
        case .posix(.ECONNREFUSED): true
        case .dns(let code): Int(code) == kDNSServiceErr_NoSuchName || Int(code) == kDNSServiceErr_NoSuchRecord
        default: false
        }
    }

    func read() async throws -> Data {
        try await connection.receiveChunk() ?? Data()
    }

    func write(_ bytes: Data) async throws {
        try await connection.sendData(bytes)
    }

    func finish() async {
        connection.send(content: nil, contentContext: .finalMessage, isComplete: true, completion: .idempotent)
    }

    deinit {
        connection.cancel()
    }
}

/// The head of one proxy request.
struct ProxyRequest: Equatable {
    let isConnect: Bool
    let host: String
    let port: UInt16
    /// What goes to the LAN side first: the bytes after a CONNECT head, or
    /// the rewritten request with what followed it.
    let forward: Data

    var kind: String { isConnect ? "CONNECT" : "plain http" }

    /// A name or address on the home LAN, reached through etd: `*.local`,
    /// a bare name (`seerr`), a private or link-local address. Everything
    /// else is the internet.
    static func isLAN(_ host: String) -> Bool {
        let host = host.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: "."))
        if host.hasSuffix(".local") || host == "localhost" { return true }
        if host.contains(":") {
            // IPv6: unique local fc00::/7, link-local fe80::/10, loopback.
            return host.hasPrefix("fc") || host.hasPrefix("fd") || host.hasPrefix("fe8") || host.hasPrefix("fe9")
                || host.hasPrefix("fea") || host.hasPrefix("feb") || host == "::1"
        }
        let octets = host.split(separator: ".").compactMap { UInt8($0) }
        if octets.count == 4 {
            switch (octets[0], octets[1]) {
            case (10, _), (127, _), (192, 168), (169, 254): return true
            case (172, 16...31): return true
            default: return false
            }
        }
        return !host.contains(".")
    }

    static func headEnd(_ data: Data) -> Range<Data.Index>? {
        data.range(of: Data("\r\n\r\n".utf8))
    }

    init?(_ data: Data) {
        guard let end = Self.headEnd(data),
              let head = String(data: data[data.startIndex..<end.lowerBound], encoding: .utf8) else { return nil }
        let rest = data[end.upperBound...]
        var lines = head.components(separatedBy: "\r\n")
        let first = lines.removeFirst().split(separator: " ", omittingEmptySubsequences: true).map(String.init)
        guard first.count == 3 else { return nil }
        let (method, target, version) = (first[0], first[1], first[2])
        if method.uppercased() == "CONNECT" {
            guard let (host, port) = Self.authority(target, defaultPort: 443) else { return nil }
            self.init(isConnect: true, host: host, port: port, forward: Data(rest))
            return
        }
        // Absolute form: http://host[:port]/path?query
        guard target.lowercased().hasPrefix("http://") else { return nil }
        let afterScheme = target.dropFirst("http://".count)
        let slash = afterScheme.firstIndex(where: { $0 == "/" || $0 == "?" }) ?? afterScheme.endIndex
        var path = String(afterScheme[slash...])
        if path.isEmpty || path.hasPrefix("?") { path = "/" + path }
        guard let (host, port) = Self.authority(String(afterScheme[..<slash]), defaultPort: 80) else { return nil }
        let upgrade = lines.contains { $0.lowercased().hasPrefix("upgrade:") }
        var headers = lines.filter {
            let name = $0.lowercased()
            return !name.hasPrefix("proxy-connection:") && !name.hasPrefix("proxy-authorization:")
                && (upgrade || !name.hasPrefix("connection:"))
        }
        if !upgrade { headers.append("Connection: close") }
        let rewritten = ([method + " " + path + " " + version] + headers).joined(separator: "\r\n") + "\r\n\r\n"
        self.init(isConnect: false, host: host, port: port, forward: Data(rewritten.utf8) + rest)
    }

    init(isConnect: Bool, host: String, port: UInt16, forward: Data) {
        self.isConnect = isConnect
        self.host = host
        self.port = port
        self.forward = forward
    }

    /// "host:port", "host", "[v6]:port".
    static func authority(_ text: String, defaultPort: UInt16) -> (String, UInt16)? {
        var host = Substring(text)
        var port = defaultPort
        if host.hasPrefix("[") {
            guard let close = host.firstIndex(of: "]") else { return nil }
            let after = host[host.index(after: close)...]
            if after.hasPrefix(":") {
                guard let p = UInt16(after.dropFirst()) else { return nil }
                port = p
            }
            host = host[host.index(after: host.startIndex)..<close]
        } else if let colon = host.lastIndex(of: ":") {
            guard let p = UInt16(host[host.index(after: colon)...]) else { return nil }
            port = p
            host = host[..<colon]
        }
        return host.isEmpty ? nil : (String(host), port)
    }

    /// A short answer from the proxy itself, shown as the page.
    static func answer(_ status: Int, _ message: String) -> Data {
        let reason = status == 502 ? "Bad Gateway" : "Bad Request"
        let body = Data("E.T. could not open this page through etd.\n\n\(message)\n".utf8)
        return Data("HTTP/1.1 \(status) \(reason)\r\nContent-Type: text/plain; charset=utf-8\r\nContent-Length: \(body.count)\r\nConnection: close\r\n\r\n".utf8) + body
    }
}

extension NWConnection {
    /// The next bytes; nil at the end.
    func receiveChunk() async throws -> Data? {
        try await withCheckedThrowingContinuation { continuation in
            // No data and no error: the other side finished.
            receive(minimumIncompleteLength: 1, maximumLength: 64 * 1024) { data, _, _, error in
                if let data, !data.isEmpty {
                    continuation.resume(returning: data)
                } else if let error {
                    continuation.resume(throwing: error)
                } else {
                    continuation.resume(returning: nil)
                }
            }
        }
    }

    func sendData(_ data: Data) async throws {
        try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, any Error>) in
            send(content: data, completion: .contentProcessed { error in
                if let error { continuation.resume(throwing: error) } else { continuation.resume() }
            })
        }
    }
}
