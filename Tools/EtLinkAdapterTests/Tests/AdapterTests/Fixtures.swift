import ETCore
import EtLink
import Foundation
import Testing

/// etd's examples of what it sends (Vendor/etd/crates/et-link/tests/fixtures,
/// the files etd's own contract tests read), from this file's checkout.
enum Fixture {
    static func data(_ name: String) throws -> Data {
        var root = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { root.deleteLastPathComponent() }
        let file = root.appendingPathComponent("Vendor/etd/crates/et-link/tests/fixtures/\(name)")
        try #require(FileManager.default.fileExists(atPath: file.path), "No \(file.path). Run: git submodule update --init Vendor/etd")
        return try Data(contentsOf: file)
    }

    static func json(_ name: String) throws -> Any { try JSONSerialization.jsonObject(with: data(name)) }

    /// One reply of live.json, by its "reply".
    static func live(_ reply: String) throws -> [String: Any] {
        let all = try #require(try json("live.json") as? [[String: Any]])
        return try #require(all.first { $0["reply"] as? String == reply })
    }

    static func decode<T: Decodable>(_ type: T.Type, _ value: Any) throws -> T {
        try JSONDecoder().decode(type, from: JSONSerialization.data(withJSONObject: value))
    }
}

/// The fields of `value`, and of the values in it, that are nil or empty. A
/// sample that leaves none makes a round trip fail when a conversion drops a
/// field: the default it gets is never the sample's.
func unset(_ value: Any, path: String = "") -> [String] {
    var out: [String] = []
    for child in Mirror(reflecting: value).children {
        guard let label = child.label else { continue }
        let place = path.isEmpty ? label : path + "." + label
        let mirror = Mirror(reflecting: child.value)
        switch mirror.displayStyle {
        case .optional:
            if let some = mirror.children.first { out += unset(some.value, path: place) } else { out.append(place) }
        case .collection:
            if mirror.children.isEmpty { out.append(place) }
            for (i, element) in mirror.children.enumerated() { out += unset(element.value, path: "\(place)[\(i)]") }
        case .struct where !(child.value is Date):
            out += unset(child.value, path: place)
        default:
            break
        }
    }
    return out
}

// MARK: - ETCore's values as EtLink's records
// The other way than the app goes: a round trip through the app's own
// conversion (App/Shared/Iroh.swift) must give back what went in. A new
// field of a record does not compile here until it is given.

func ms(_ date: Date) -> UInt64 { UInt64((date.timeIntervalSince1970 * 1000).rounded()) }

extension LiveSession {
    init(_ s: Live.Session) {
        self.init(instance: s.instance, generation: s.generation, agent: s.agent, pid: s.pid, mmSession: s.mmSession,
                  sessionId: s.sessionId, state: s.state, can: s.can, withheld: s.withheld, managed: s.managed)
    }
}

extension LiveSource {
    init(_ s: Live.Source) { self.init(sessionId: s.sessionId, entry: s.entry, leaf: s.leaf) }
}

extension LiveCommandState {
    init(_ c: Live.Command) {
        self.init(id: c.id, by: c.by, kind: c.kind, state: c.state, why: c.why, aborted: c.aborted, at: ms(c.at))
    }
}

extension LiveSnapshot {
    /// `input` and `output` (tokens of this run) the app does not keep.
    init(_ s: Live.Snapshot, input: UInt64 = 51_000, output: UInt64 = 900) {
        self.init(
            machine: s.machine, session: LiveSession(s.session), cwd: s.cwd, aborted: s.aborted, failed: s.failed,
            source: s.source.map(LiveSource.init), leaf: s.leaf, model: s.model, context: s.context, window: s.window,
            input: input, output: output, pending: s.pending, dialog: s.dialog,
            text: s.text.map { LiveText(id: $0.id, text: $0.text, skipped: $0.skipped, done: $0.done, entry: $0.entry) },
            tools: s.tools.map {
                LiveTool(id: $0.id, name: $0.name, title: $0.title, state: $0.state, lines: $0.lines, started: ms($0.started),
                         ended: $0.ended.map(ms))
            },
            questions: s.questions.map {
                LiveQuestion(id: $0.id, origin: $0.origin, title: $0.title, text: $0.text, choices: $0.choices,
                             input: $0.input.map { LiveInput(placeholder: $0.placeholder, prefill: $0.prefill, lines: $0.lines) },
                             expires: ms($0.expires))
            },
            commands: s.commands.map(LiveCommandState.init), thinking: s.thinking, levels: s.levels,
            models: s.models.map { LiveModel(id: $0.id, name: $0.name, provider: $0.provider, window: $0.window) },
            forks: s.forks.map { LiveForkPoint(entry: $0.entry, text: $0.text) },
            total: s.total.map { LiveTotal(input: $0.input, output: $0.output, cacheRead: $0.cacheRead, cacheWrite: $0.cacheWrite) },
            notice: s.notice.map { LiveNotice(level: $0.level, text: $0.text, at: ms($0.at)) })
    }
}

extension LiveManaged {
    init(_ m: Live.Managed) {
        self.init(agent: m.agent, ready: m.ready, why: m.why, sessions: m.sessions.map {
            LiveManagedSession(name: $0.name, sessionId: $0.sessionId, cwd: $0.cwd, source: $0.source.map(LiveSource.init),
                               leaf: $0.leaf, state: $0.state, instance: $0.instance, resumable: $0.resumable,
                               trustProject: $0.trustProject, started: UInt64($0.started.timeIntervalSince1970),
                               ended: $0.ended.map { UInt64($0.timeIntervalSince1970) })
        })
    }
}

// MARK: - Samples

enum Sample {
    /// live.json's snapshot, as ETCore reads it.
    static func snapshot() throws -> Live.Snapshot {
        try Fixture.decode(Live.Snapshot.self, try #require(try Fixture.live("snapshot")["snapshot"]))
    }

    /// The same, with what the fixture leaves null given too: a synthetic
    /// session with every field set.
    static func fullSnapshot() throws -> Live.Snapshot {
        var s = try snapshot()
        s.session.managed = "managed/0a1b2c3d"
        s.dialog = "Overwrite the file?"
        s.text?.entry = "e9"
        s.tools[0].ended = Date(timeIntervalSince1970: 1_798_329_601.25)
        s.questions[0].input = Live.Input(placeholder: "branch", prefill: "main", lines: true)
        s.commands = s.commands.map { var c = $0; c.why = c.why ?? "idle"; return c }
        s.models = s.models.map { var m = $0; m.window = m.window ?? 200_000; return m }
        let entry = s.source?.entry ?? "b1c2d3e4"
        s.source?.entry = entry
        return s
    }
}
