import ETCore
import Foundation
import Network
import Observation
import Synchronization

/// The ports of agents' machines that this device opened (Board #452): an
/// agent's "http://localhost:5173" opens here through a port of this
/// device's own loopback, whose connections etd takes to that machine's
/// localhost:5173 (`LocalPort`, then `connect_lan`). The same port when it is
/// free here, so the page's own links to it work; else another one. Each ends
/// with its session, after an hour, or with Close.
@MainActor @Observable
final class LocalPorts {
    struct Open: Identifiable, Equatable {
        var machine: String
        var session: String
        /// The machine's port, and this device's.
        var port: UInt16
        var local: UInt16
        var until: Date
        /// The page, on this device.
        var url: URL

        var id: String { "\(machine)/\(session):\(port)" }
    }

    struct Failure: LocalizedError {
        var errorDescription: String?
    }

    private(set) var open: [Open] = []
    @ObservationIgnored private var forwards: [String: LocalForward] = [:]
    @ObservationIgnored private let log: @MainActor (String) -> Void

    init(log: @escaping @MainActor (String) -> Void) {
        self.log = log
    }

    /// Opens `port` of `machine` for this device while `session` runs, and
    /// `url`, a link to it, on this device: that URL.
    func open(_ url: URL, port: UInt16, machine: String, session: String, host: IrohHost) async throws -> URL {
        sweep()
        let id = "\(machine)/\(session):\(port)"
        if let open = open.first(where: { $0.id == id }) {
            return LocalLink.onDevice(url, local: open.local) ?? open.url
        }
        let until = try await host.localPort(session: session, port: port, open: true)
        let forward = LocalForward(preferred: port, log: { [log] text in Task { @MainActor in log(text) } }) { [host] in
            try await host.connectLan("localhost", port: port)
        }
        let local = try await forward.start()
        guard let page = LocalLink.onDevice(url, local: local) else {
            forward.stop()
            throw Failure(errorDescription: "Not a link E.T. can open: \(url.absoluteString)")
        }
        forwards[id] = forward
        open.append(Open(machine: machine, session: session, port: port, local: local, until: Date(timeIntervalSince1970: TimeInterval(until)), url: page))
        log("Local port: \(machine):\(port) of \(session) on this device's \(local)")
        return page
    }

    /// Closes it here and on its machine.
    func close(_ item: Open, host: IrohHost?) async {
        forwards.removeValue(forKey: item.id)?.stop()
        open.removeAll { $0.id == item.id }
        _ = try? await host?.localPort(session: item.session, port: item.port, open: false)
    }

    /// Those past their hour: their machine closed them already.
    func sweep(now: Date = Date()) {
        for item in open where item.until <= now {
            forwards.removeValue(forKey: item.id)?.stop()
        }
        open.removeAll { $0.until <= now }
    }
}

/// An agent's localhost link that waits for the owner's yes (Board #452).
struct LocalAsk: Identifiable, Equatable {
    var url: URL
    var port: UInt16
    var machine: String
    var session: String

    var id: String { "\(machine)/\(session):\(port)" }
}

/// A listener on this device's loopback whose connections go, byte for

/// byte, to a pipe that etd opens on the machine (Board #452).
final class LocalForward: Sendable {
    typealias Open = @Sendable () async throws -> LanPipe

    private let preferred: UInt16
    private let open: Open
    private let log: @Sendable (String) -> Void
    private let queue = DispatchQueue(label: "xyz.ericsharma.et.local-forward")
    private let listener = Mutex<NWListener?>(nil)
    private let connections = Mutex<[ObjectIdentifier: NWConnection]>([:])

    init(preferred: UInt16, log: @escaping @Sendable (String) -> Void, open: @escaping Open) {
        self.preferred = preferred
        self.open = open
        self.log = log
    }

    /// Starts listening on `preferred`, or on another port when that one is
    /// taken here: the port.
    func start() async throws -> UInt16 {
        if let port = NWEndpoint.Port(rawValue: preferred), let ready = try? await listen(on: port) {
            return ready
        }
        return try await listen(on: .any)
    }

    private func listen(on port: NWEndpoint.Port) async throws -> UInt16 {
        let parameters = NWParameters.tcp
        parameters.requiredLocalEndpoint = .hostPort(host: .ipv4(.loopback), port: port)
        let listener = try NWListener(using: parameters)
        let resumed = Mutex(false)
        let ready: UInt16 = try await withCheckedThrowingContinuation { continuation in
            listener.stateUpdateHandler = { [listener] state in
                switch state {
                case .ready:
                    guard resumed.withLock({ let was = $0; $0 = true; return !was }) else { return }
                    continuation.resume(returning: listener.port?.rawValue ?? 0)
                case .failed(let error), .waiting(let error):
                    guard resumed.withLock({ let was = $0; $0 = true; return !was }) else { return }
                    listener.cancel()
                    continuation.resume(throwing: error)
                default:
                    break
                }
            }
            listener.newConnectionHandler = { [weak self] in self?.serve($0) }
            listener.start(queue: queue)
        }
        self.listener.withLock { $0 = listener }
        return ready
    }

    func stop() {
        listener.withLock { $0?.cancel() }
        let open = connections.withLock { all in
            defer { all.removeAll() }
            return Array(all.values)
        }
        open.forEach { $0.cancel() }
    }

    private func serve(_ connection: NWConnection) {
        let key = ObjectIdentifier(connection)
        connections.withLock { $0[key] = connection }
        connection.start(queue: queue)
        Task { [weak self, open, log] in
            defer {
                connection.cancel()
                _ = self?.connections.withLock { $0.removeValue(forKey: key) }
            }
            do {
                let pipe = try await open()
                await withTaskGroup(of: Void.self) { group in
                    group.addTask {
                        while let bytes = try? await connection.receiveChunk() {
                            guard (try? await pipe.write(bytes)) != nil else { break }
                        }
                        await pipe.finish()
                    }
                    group.addTask {
                        while let bytes = try? await pipe.read(), !bytes.isEmpty {
                            guard (try? await connection.sendData(bytes)) != nil else { break }
                        }
                        connection.send(content: nil, isComplete: true, completion: .contentProcessed { _ in })
                    }
                    await group.waitForAll()
                }
            } catch {
                log("Local port: \(error.localizedDescription)")
            }
        }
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
