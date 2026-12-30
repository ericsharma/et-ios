@testable import AppShared
import ETCore
import EtLink
import Foundation
import Testing

/// The app's selection for LogSend as et-link's (App/Shared/Iroh.swift): a
/// finding whole, or one of its proposals (Board #432, etd #457).
@Suite struct LogbookSendAdapterTests {
    @Test func aFindingWholeOrOneProposal() {
        #expect(LogSelection(.finding(runId: "8", findingId: "f1")) == .finding(runId: "8", findingId: "f1", proposalId: nil))
        #expect(LogSelection(.finding(runId: "8", findingId: "f1", proposalId: "p2"))
            == .finding(runId: "8", findingId: "f1", proposalId: "p2"))
    }

    @Test func turnsAndAReportSection() throws {
        let key = try #require(LogbookKey(id: "trigkey/s-1"))
        #expect(LogSelection(.turns(key, ["u1", "u2"])) == .turns(key: LogKey(machine: "trigkey", sessionId: "s-1"), turnIds: ["u1", "u2"]))
        #expect(LogSelection(.reportSection(reportId: "r", projectId: "p")) == .reportSection(reportId: "r", projectId: "p"))
    }
}
