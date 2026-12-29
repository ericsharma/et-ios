@testable import AppShared
import ETCore
import EtLink
import Foundation
import Testing

/// The app's reader of transcripts (App/Shared/EtLinkTurns.swift: et-link's
/// LogReader behind ETCore's TurnReader) with etd's cases: the chunks of each
/// go through the app's adapter, and its turns are those of the case, every
/// field. Read, Copilot, Speaker and the Logbook read this way.
@Suite struct TurnAdapterTests {
    struct Chunk: Decodable {
        var offset: UInt64
        var lines: [String]
        var live: Bool
    }

    struct Case: Decodable {
        var name, agent: String
        var chunks: [Chunk]
        var resets: [Bool]?
        var next_offset: UInt64?
        var start_offset: UInt64?
        var turns: [SharedTurn]?
    }

    static let key = LogbookKey(machine: "hub", sessionId: "s1")

    static func cases() throws -> [Case] {
        try JSONDecoder().decode([Case].self, from: Fixture.data("transcripts/cases.json"))
    }

    /// Reads the chunks as the app does: each change replaces the turns from
    /// its `first` on.
    static func read(_ reader: any TurnReader, _ chunks: [Chunk]) -> (turns: [Transcript.Turn], resets: [Bool]) {
        var turns: [Transcript.Turn] = []
        var resets: [Bool] = []
        for chunk in chunks {
            let change = reader.read(offset: chunk.offset, lines: chunk.lines, live: chunk.live)
            turns.replaceSubrange(min(change.first, turns.count)..., with: change.turns)
            resets.append(change.reset)
        }
        return (turns, resets)
    }

    @Test(arguments: try cases().map(\.name))
    func theCase(_ name: String) throws {
        let test = try #require(try Self.cases().first { $0.name == name })
        guard let expected = test.turns else {
            // An agent of a newer etd: not read, and never as Claude Code's.
            #expect(EtLinkTurns.reader(Self.key, agent: test.agent) == nil)
            #expect(!EtLinkTurns.reads(test.agent))
            return
        }
        let reader = try #require(EtLinkTurns.reader(Self.key, agent: test.agent))
        #expect(EtLinkTurns.reads(test.agent))
        let (turns, resets) = Self.read(reader, test.chunks)
        #expect(turns == expected.map(Transcript.Turn.init), "every field of every turn")
        #expect(resets == test.resets)
        #expect(reader.startOffset == test.start_offset)
        #expect(reader.nextOffset == test.next_offset)
    }

    /// Each agent's whole transcript, as one live chunk: turns.json's turns.
    @Test(arguments: ["antigravity", "claude", "codex", "gemini", "grok", "pi"])
    func theAgentsTranscript(_ agent: String) throws {
        let all = try JSONDecoder().decode([String: [SharedTurn]].self, from: Fixture.data("transcripts/turns.json"))
        let text = String(decoding: try Fixture.data("transcripts/\(agent).jsonl"), as: UTF8.self)
        let lines = text.split(separator: "\n").map(String.init)
        let reader = try #require(EtLinkTurns.reader(Self.key, agent: agent))
        let change = reader.read(offset: UInt64(text.utf8.count), lines: lines, live: true)
        #expect(change.first == 0 && change.live)
        #expect(change.turns == (all[agent] ?? []).map(Transcript.Turn.init))
    }

    /// The app's SharedTurn of et-link's LogTurn keeps every field, also those
    /// that Read's Transcript.Turn leaves out (model, context, a part's time
    /// and outcome): turns.json's turns, field by field.
    @Test(arguments: ["antigravity", "claude", "codex", "gemini", "grok", "pi"])
    func sharedTurnsKeepEveryField(_ agent: String) throws {
        let all = try JSONDecoder().decode([String: [SharedTurn]].self, from: Fixture.data("transcripts/turns.json"))
        let text = String(decoding: try Fixture.data("transcripts/\(agent).jsonl"), as: UTF8.self)
        let reader = try #require(logReader(key: LogKey(machine: "hub", sessionId: "s1"), agent: agent))
        let change = reader.read(chunk: LogChunk(offset: UInt64(text.utf8.count), lines: text.split(separator: "\n").map(String.init), live: true))
        #expect(change.turns.map(SharedTurn.init) == all[agent] ?? [])
    }

    /// Between them the fixtures set every field of a turn and of a part but
    /// `note` (a background task's turn), which none has.
    @Test func theFixturesSetEveryTurnField() throws {
        let all = try JSONDecoder().decode([String: [SharedTurn]].self, from: Fixture.data("transcripts/turns.json"))
        let cases: [[SharedTurn]] = try Self.cases().compactMap { $0.turns }
        let turns: [SharedTurn] = Array(all.values.joined()) + Array(cases.joined())
        var never = Set(unset(try #require(turns.first)))
        for turn in turns { never.formIntersection(unset(turn)) }
        withKnownIssue("no fixture has a note turn: a dropped `note` would go unseen") {
            #expect(turns.contains { $0.note })
        }
        #expect(never == [], "fields that no fixture sets: \(never.sorted())")
    }

    /// Resume: a reader that went on from `nextOffset` with the rest gives the
    /// turns of one that read it all; a turn that the rest writes again under
    /// the same id replaces the one before (Board #345).
    @Test func resumeAndReplacement() throws {
        let test = try #require(try Self.cases().first { $0.name == "a message is written again, in other chunks and after another one" })
        let reader = try #require(EtLinkTurns.reader(Self.key, agent: test.agent))
        let first = Self.read(reader, Array(test.chunks.prefix(1)))
        #expect(reader.nextOffset == test.chunks[0].offset)
        let rest = Self.read(reader, Array(test.chunks.dropFirst()))
        var turns = first.turns
        if let change = rest.turns.first.flatMap({ first in turns.firstIndex { $0.id == first.id } }) {
            turns.replaceSubrange(change..., with: rest.turns)
        } else {
            turns += rest.turns
        }
        #expect(turns == (test.turns ?? []).map(Transcript.Turn.init))
        #expect(Set(turns.map(\.id)).count == turns.count, "no turn twice")
    }

    /// Pi's tree: the app selects the branch that the session's leaf names.
    @Test func piSelectsTheLeafsBranch() throws {
        let text = String(decoding: try Fixture.data("transcripts/pi.jsonl"), as: UTF8.self)
        let reader = try #require(EtLinkTurns.reader(Self.key, agent: "pi"))
        _ = reader.read(offset: UInt64(text.utf8.count), lines: text.split(separator: "\n").map(String.init), live: true)
        let change = reader.select(leaf: "a0000004")
        #expect(change.first == 0)
        #expect(change.turns.map(\.prompt) == ["Fix the build", "Try the other way"])
    }

    /// The agents this app knows: etd's own profiles (agent-profiles.json),
    /// each read; one of a newer etd is not.
    @Test func theProfilesAreEtds() throws {
        let fixture = try #require(try Fixture.json("agent-profiles.json") as? [[String: Any]])
        let ids = fixture.compactMap { $0["id"] as? String }
        #expect(agentProfiles().map(\.id) == ids)
        for profile in fixture {
            let id = try #require(profile["id"] as? String)
            let known = try #require(AgentProfile.profile(id: id))
            #expect(known.name == profile["name"] as? String && known.mark == profile["mark"] as? String)
        }
        #expect(AgentProfile.profile(id: "a-newer-agent") == nil)
    }

    /// A pairing link as the app reads it: ticket.json's fields.
    @Test func thePairingTicket() throws {
        let ticket = try #require(try Fixture.json("ticket.json") as? [String: Any])
        let read = try IrohLink.ticket(from: try #require(ticket["url"] as? String))
        #expect(read.hostName == ticket["host_name"] as? String)
        #expect(read.endpointId == ticket["endpoint_id"] as? String)
        #expect(read.relayURL == ticket["relay_url"] as? String)
        #expect(throws: (any Error).self) { try IrohLink.ticket(from: "et://pair?t=not-a-ticket") }
    }
}
