import ETCore
import Foundation

/// What the iOS app and its share extension exchange through the App Group
/// (PLAN-files F7): the machines to send to (from the app's last manymux
/// refresh), the agents in the order of Home, and large files left for the
/// app to send.
///
///   share/machines.json          [Machine]
///   share/agents.json            [Agent]
///   outbox/<id>/job.json         OutboxJob (ETCore's ShareOutbox)
///   outbox/<id>/files/…          the files, as shared
enum ShareStore {
    static let group = "group.xyz.ericsharma.et"

    /// Shared files at most this big are sent by the extension itself;
    /// bigger ones go through the outbox, so iOS can't kill the send.
    static let extensionLimit: Int64 = 25 * 1024 * 1024

    struct Machine: Codable, Identifiable, Hashable, Sendable {
        var name: String
        /// The machine's own etd: the extension connects to it directly.
        var endpointId: String
        var relayURL: String?
        var sessions: [Session]
        /// The Board's machine (the hub): a shared link can become a task
        /// there. False in a file of an app before plans/006.
        var board = false
        var id: String { name }

        init(name: String, endpointId: String, relayURL: String?, sessions: [Session], board: Bool) {
            self.name = name
            self.endpointId = endpointId
            self.relayURL = relayURL
            self.sessions = sessions
            self.board = board
        }

        init(from decoder: any Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            name = try c.decode(String.self, forKey: .name)
            endpointId = try c.decode(String.self, forKey: .endpointId)
            relayURL = try c.decodeIfPresent(String.self, forKey: .relayURL)
            sessions = try c.decode([Session].self, forKey: .sessions)
            board = try c.decodeIfPresent(Bool.self, forKey: .board) ?? false
        }
    }


    struct Session: Codable, Hashable, Sendable {
        var name: String
        var title: String
    }

    /// An agent; the first is the one that needs the owner most.
    struct Agent: Codable, Identifiable, Hashable, Sendable {
        var machine: String
        var session: String
        var title: String
        /// "etd on trigkey".
        var place: String
        var id: String { machine + "/" + session }
    }

    static var folder: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: group)
    }

    // MARK: - Machines and agents

    static func saveMachines(_ machines: [Machine]) { save(machines, as: "machines") }
    static func loadMachines() -> [Machine] { load("machines") }

    static func saveAgents(_ agents: [Agent]) { save(agents, as: "agents") }
    static func loadAgents() -> [Agent] { load("agents") }

    private static func save(_ items: [some Encodable], as name: String) {
        guard let url = folder?.appendingPathComponent("share/\(name).json") else { return }
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(items).write(to: url, options: .atomic)
    }

    private static func load<Item: Decodable>(_ name: String) -> [Item] {
        guard let url = folder?.appendingPathComponent("share/\(name).json"),
              let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([Item].self, from: data)) ?? []
    }

    // MARK: - Outbox

    /// The outbox (ETCore's `ShareOutbox`: a job appears whole or not at all).
    static func outbox() throws -> ShareOutbox<FileDisk> {
        guard let root = folder?.appendingPathComponent("outbox") else { throw CocoaError(.fileNoSuchFile) }
        return ShareOutbox(root: root, disk: FileDisk())
    }

    /// Moves `files` into a new outbox job for the app to send. On a
    /// failure they are where they were.
    static func addJob(_ files: [URL], machine: String, session: String?) throws {
        try outbox().add(files, machine: machine, session: session)
    }

    /// Every job, oldest first; throws when the outbox can't be listed.
    static func jobs() throws -> [OutboxEntry] {
        try outbox().entries()
    }

    static func removeJob(_ entry: OutboxEntry) throws {
        try outbox().remove(entry)
    }
}

/// `OutboxDisk` with FileManager.
struct FileDisk: OutboxDisk {
    func createFolder(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    }

    func move(_ from: URL, to: URL) throws {
        try FileManager.default.moveItem(at: from, to: to)
    }

    func write(_ data: Data, to url: URL) throws {
        try data.write(to: url, options: .atomic)
    }

    func read(_ url: URL) throws -> Data {
        try Data(contentsOf: url)
    }

    func contents(of folder: URL) throws -> [URL] {
        do {
            return try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        } catch CocoaError.fileReadNoSuchFile {
            return []
        }
    }

    func remove(_ url: URL) throws {
        try FileManager.default.removeItem(at: url)
    }
}
