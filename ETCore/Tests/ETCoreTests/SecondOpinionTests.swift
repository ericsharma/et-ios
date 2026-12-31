import Foundation
import Testing
@testable import ETCore

/// Second opinion (Board #352), on etd's own transcripts of Codex and Gemini
/// CLI (SharedTurnsTests): Codex's answer, checked by Gemini.
struct SecondOpinionTests {
    private let started = Date(timeIntervalSince1970: 1_798_200_000)

    @Test func codexsAnswerAskedOfGeminiWithoutTheAnswer() throws {
        let codex = try SharedTurnsTests.turns("codex")
        let text = SecondOpinion.prompt(turns: [codex[0]], question: codex[0].id, includeAnswer: false, firstAgent: "Codex",
                                        project: "et-ios")
        #expect(text.contains("another coding agent (Codex) in the project et-ios"))
        #expect(text.contains("## The question\n\nFix the build"))
        // Its own answer: Codex's is not in it.
        #expect(!text.contains("Should I push it?"))
        #expect(text.hasSuffix("Codex's answer is left out, so that yours is your own."))
    }

    @Test func withTheAnswerAndWhatCameAfter() throws {
        let codex = try SharedTurnsTests.turns("codex")
        let text = SecondOpinion.prompt(turns: codex, question: codex[0].id, includeAnswer: true, firstAgent: "Codex", project: nil)
        #expect(text.contains("## Codex's answer\n\nOn it.\n\nFixed. Should I push it?"))
        #expect(text.contains("## After the question\n\n### I asked\n\nyes"))
        #expect(!text.contains("in the project"))
        // Without the answer, what came after goes too: it can carry it.
        let without = SecondOpinion.prompt(turns: codex, question: codex[0].id, includeAnswer: false, firstAgent: "Codex", project: nil)
        #expect(!without.contains("After the question") && !without.contains("### I asked\n\nyes"))
    }

    @Test func turnsBeforeTheQuestionAreContext() throws {
        let codex = try SharedTurnsTests.turns("codex")
        let text = SecondOpinion.prompt(turns: codex, question: codex[1].id, includeAnswer: false, firstAgent: "Codex", project: nil)
        #expect(text.contains("## Before the question\n\n### I asked\n\nFix the build\n\n### Codex answered\n\nOn it."))
        #expect(text.contains("## The question\n\nyes"))
        // Not one of the turns picked: nothing to share.
        #expect(SecondOpinion.prompt(turns: [codex[0]], question: codex[1].id, includeAnswer: true, firstAgent: "Codex", project: nil).isEmpty)
    }

    @Test func aLongReplyIsCutAndSaysSo() {
        let long = Transcript.Turn(id: "t", prompt: "Why?", reply: String(repeating: "a", count: SecondOpinion.longest + 5))
        let text = SecondOpinion.prompt(turns: [long], question: "t", includeAnswer: true, firstAgent: "Codex", project: nil)
        #expect(text.hasSuffix("[… 5 more characters not shared]"))
    }

    @Test func anotherAgentOnAMachineThatAnswers() {
        #expect(SecondOpinion.agents(installed: ["claude", "codex", "gemini"], first: "codex") == ["claude", "gemini"])
        #expect(SecondOpinion.whyNot(answering: true, agents: ["gemini"], machine: "gmktec") == nil)
        // A sleeping machine: nothing starts, the sheet says why.
        #expect(SecondOpinion.whyNot(answering: false, agents: ["gemini"], machine: "gmktec")?.contains("asleep") == true)
        #expect(SecondOpinion.whyNot(answering: true, agents: [], machine: "gmktec") == "gmktec has no other agent installed.")
    }

    @Test func theTextWaitsUntilTheNewAgentIsStill() {
        #expect(!SecondOpinion.ready(sinceStart: 1, idle: 1))
        #expect(!SecondOpinion.ready(sinceStart: 5, idle: 0.5)) // still drawing
        #expect(SecondOpinion.ready(sinceStart: 4, idle: 2))
        #expect(SecondOpinion.ready(sinceStart: 21, idle: 0))
    }

    @Test func theLinkFindsGeminisTranscriptAndKeepsIt() throws {
        var links = SecondOpinion.Links()
        let link = SecondOpinion.Link(source: "mac-mini/codex-1", turn: "2026-12-25T10:00:01.000Z", firstAgent: "codex",
                                      agent: "gemini", machine: "gmktec", session: "gemini-2", started: started, includedAnswer: false)
        links.add(link)
        #expect(links.on("mac-mini/codex-1", turn: link.turn).map(\.id) == [link.id])
        #expect(link.state(now: started.addingTimeInterval(60)) == .waiting)
        let sessions = [
            // The same name earlier: another session.
            SecondOpinion.Recorded(key: "gmktec/old", machine: "gmktec", mmSession: "gemini-2", first: started.addingTimeInterval(-3600)),
            SecondOpinion.Recorded(key: "gmktec/g1", machine: "gmktec", mmSession: "gemini-2", first: started.addingTimeInterval(40)),
            SecondOpinion.Recorded(key: "gmktec/g2", machine: "gmktec", mmSession: "gemini-2", first: started.addingTimeInterval(900)),
            SecondOpinion.Recorded(key: "trigkey/g1", machine: "trigkey", mmSession: "gemini-2", first: started.addingTimeInterval(41)),
        ]
        let found = links.resolve(sessions)
        #expect(found)
        #expect(links.all[0].target == "gmktec/g1")
        #expect(links.giving("gmktec/g1").map(\.id) == [link.id])
        // Both sessions end: the Logbook has no live session, the link stays.
        let again = links.resolve([])
        #expect(!again)
        #expect(links.all[0].state() == .answered("gmktec/g1"))
    }

    @Test func cancelledBeforeSendingHasNoAnswer() {
        var links = SecondOpinion.Links([SecondOpinion.Link(source: "a/b", turn: "t", firstAgent: "codex", agent: "gemini", machine: "gmktec",
                                                            session: "gemini-2", started: started, includedAnswer: true)])
        // A day later the name is someone else's: not this one's answer.
        let later = SecondOpinion.Recorded(key: "gmktec/x", machine: "gmktec", mmSession: "gemini-2",
                                           first: started.addingTimeInterval(SecondOpinion.answerWithin + 60))
        let taken = links.resolve([later])
        #expect(!taken)
        #expect(links.all[0].state(now: started.addingTimeInterval(SecondOpinion.answerWithin + 120)) == .unanswered)
    }

    @Test func theTwoAnswers() throws {
        let codex = try SharedTurnsTests.turns("codex"), gemini = try SharedTurnsTests.turns("gemini")
        let both = SecondOpinion.answers(source: codex, turn: codex[0].id, target: gemini)
        #expect(both.first == "On it.\n\nFixed. Should I push it?")
        #expect(both.second == gemini[0].reply)
        let none = SecondOpinion.answers(source: codex, turn: "gone", target: [])
        #expect(none.first == nil && none.second == nil)
    }

    @Test func linksSurviveBeingSaved() throws {
        let links = SecondOpinion.Links([SecondOpinion.Link(source: "a/b", turn: "t", firstAgent: "codex", agent: "gemini", machine: "m",
                                                            session: "s", started: started, target: "m/k", includedAnswer: false)])
        let back = try JSONDecoder().decode(SecondOpinion.Links.self, from: JSONEncoder().encode(links))
        #expect(back == links)
    }
}
