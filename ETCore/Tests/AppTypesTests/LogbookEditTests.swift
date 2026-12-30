import Foundation
import Testing

/// The Logbook's edit sheet: every session, and where each is now (plans/009 step 1).
@Suite struct LogbookEditTests {
    static let report = """
    {"id": "r1", "taken": 1798000000, "unassigned": ["hub/s-9"], "proposals": [],
     "projects": [{"id": "p1", "name": "E.T.", "sessions": [{"key": "hub/s-1", "role": "main"}]},
                  {"id": "p2", "name": "etd", "sessions": [{"key": "trigkey/s-2", "role": "side"}]}]}
    """

    static func decoded() throws -> LogbookReport {
        try JSONDecoder().decode(LogbookReport.self, from: Data(report.utf8))
    }

    @Test func everySessionOnceTheLogbooksFirst() throws {
        // The Logbook knows live and archived sessions the report never grouped.
        let sessions = try Self.decoded().editable(known: ["gmktec/s-5", "hub/s-1", "hub/s-4"])
        #expect(sessions == ["gmktec/s-5", "hub/s-1", "hub/s-4", "trigkey/s-2", "hub/s-9"])
    }

    @Test func theProjectASessionIsIn() throws {
        let report = try Self.decoded()
        #expect(report.projectID(of: "trigkey/s-2") == "p2")
        #expect(report.projectID(of: "hub/s-9") == nil)
        #expect(report.projectID(of: "gmktec/s-5") == nil)
    }
}
