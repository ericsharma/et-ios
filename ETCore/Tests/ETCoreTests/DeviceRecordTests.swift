import Foundation
import Testing
@testable import ETCore

@Suite struct DeviceRecordTests {
    private let names = [#"Eric's "iPhone""#, #"back\slash"#, "two\nlines", "$(touch /tmp/et-pwned) `id`", "日本語 📱"]

    @Test func everyNameIsValidJSONThatReadsBack() throws {
        for name in names {
            let json = DeviceRecord.json(token: "t", environment: "production", bundle: "xyz.ericsharma.et",
                                         server: "S", name: name, activityToken: "a\"b")
            let object = try #require(try JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: String])
            #expect(object == ["token": "t", "environment": "production", "bundle": "xyz.ericsharma.et",
                               "server": "S", "name": name, "activity_token": "a\"b"])
        }
    }

    @Test func noActivityTokenNoField() throws {
        let json = DeviceRecord.json(token: "t", environment: "e", bundle: "b", server: "s", name: "n", activityToken: nil)
        #expect(json == #"{"bundle":"b","environment":"e","name":"n","server":"s","token":"t"}"#)
    }

    /// et-notify pushes a file only to the record with the device's endpoint id.
    @Test func theEndpointID() throws {
        let json = DeviceRecord.json(token: "t", environment: "e", bundle: "b", server: "s", name: "n", activityToken: nil,
                                     endpointId: "ae58ff")
        #expect(json == #"{"bundle":"b","endpoint_id":"ae58ff","environment":"e","name":"n","server":"s","token":"t"}"#)
    }

    /// The command as sh runs it, with a home of its own: the file holds
    /// exactly the JSON, and nothing in a name runs.
    @Test func shWritesTheJSONAsItIs() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("device-record-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: home) }
        for name in names {
            let json = DeviceRecord.json(token: "t", environment: "e", bundle: "b", server: "s", name: name, activityToken: nil)
            let process = Process()
            process.executableURL = URL(fileURLWithPath: "/bin/sh")
            process.arguments = ["-c", DeviceRecord.command(id: "ABCD-1234", json: json)]
            process.environment = ["HOME": home.path, "PATH": "/usr/bin:/bin"]
            try process.run()
            process.waitUntilExit()
            #expect(process.terminationStatus == 0)
            let written = try String(contentsOf: home.appendingPathComponent(".config/et/devices/ABCD-1234.json"), encoding: .utf8)
            #expect(written == json + "\n")
        }
        #expect(!FileManager.default.fileExists(atPath: "/tmp/et-pwned"))
    }

    @Test func anOddIDIsNoPath() {
        #expect(DeviceRecord.command(id: "../x", json: "{}").hasSuffix("devices/unknown.json"))
    }
}
