import Foundation
import Testing
@testable import ETCore

@Suite struct ProjectsTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func ago(_ seconds: Double) -> Date { now.addingTimeInterval(-seconds) }
    func stamp(_ seconds: Double) -> Double { 1_800_000_000 - seconds }

    @Test func readsAMachinesAnswer() {
        let listing = Projects.parse("home\t/Users/eric\nrepo\t1798045784\tet-ios\nrepo\t0\tmy notes\n\nnonsense\nrepo\tx\tbad\n")
        #expect(listing == ProjectListing(home: "/Users/eric", repos: ["et-ios": 1_798_045_784, "my notes": 0]))
        // A shell that failed, or a login banner.
        #expect(Projects.parse("") == nil)
        #expect(Projects.parse("Welcome\nrepo\t1\tetd\n") == nil)
    }

    @Test func lastUsedFirst() {
        let listings = [
            "trigkey": ProjectListing(home: "/home/eric", repos: ["etd": stamp(900), "et-ios": stamp(600), "resume": 0, "Notes": 0]),
            "mac-mini": ProjectListing(home: "/Users/eric", repos: ["et-ios": stamp(60), "etd": stamp(7200)]),
        ]
        let found = Projects.list(listings, uses: [])
        #expect(found.map(\.name) == ["et-ios", "etd", "Notes", "resume"])
        #expect(found[0].places == [
            .init(machine: "mac-mini", folder: "/Users/eric/et-ios", used: ago(60)),
            .init(machine: "trigkey", folder: "/home/eric/et-ios", used: ago(600)),
        ])
        #expect(found[1].places.map(\.machine) == ["trigkey", "mac-mini"])
        #expect(found[3].places == [.init(machine: "trigkey", folder: "/home/eric/resume")])
    }

    @Test func anAgentThatRanThereIsAUse() {
        let listings = [
            "trigkey": ProjectListing(home: "/home/eric", repos: ["etd": stamp(900), "et-ios": stamp(600)]),
            "gmktec": ProjectListing(home: "/home/eric", repos: ["etd": stamp(5000)]),
        ]
        let found = Projects.list(listings, uses: [
            FolderUse(machine: "gmktec", folder: "/home/eric/etd/crates", last: ago(30)),
            // Another folder that starts the same, the home folder, and a
            // machine that did not answer.
            FolderUse(machine: "trigkey", folder: "/home/eric/etd-task-47", last: ago(10)),
            FolderUse(machine: "trigkey", folder: "/home/eric", last: ago(5)),
            FolderUse(machine: "mac-mini", folder: "/Users/eric/et-ios", last: ago(1)),
        ])
        #expect(found.map(\.name) == ["etd", "et-ios"])
        #expect(found[0].places.map(\.machine) == ["gmktec", "trigkey"])
        #expect(found[0].used == ago(30))
        #expect(found[1].used == ago(600))
    }

    @Test func sameTimeIsInOrderOfTheMachines() {
        let listing = ProjectListing(home: "/home/eric", repos: ["etd": 5])
        let found = Projects.list(["b": listing, "a": listing, "c": listing], uses: [])
        #expect(found.map { $0.places.map(\.machine) } == [["a", "b", "c"]])
    }

    @Test func nothingMovesUnderAFinger() {
        func project(_ name: String) -> Project { Project(name: name, places: [.init(machine: "m", folder: "/" + name)]) }
        let fresh = ["d", "b", "a"].map(project)
        #expect(Projects.keep(["a", "b", "c"], in: fresh).map(\.name) == ["a", "b", "d"])
        #expect(Projects.keep([], in: fresh) == fresh)
    }

    #if os(macOS) || os(Linux)
    /// What `script` prints in this home folder; nil: it failed.
    private func run(_ script: String, home: URL) throws -> String? {
        let shell = Process()
        shell.executableURL = URL(fileURLWithPath: "/bin/sh")
        shell.arguments = ["-c", script]
        shell.environment = ["HOME": home.path, "CDPATH": "/", "PATH": ProcessInfo.processInfo.environment["PATH"] ?? "/usr/bin:/bin"]
        let out = Pipe()
        shell.standardOutput = out
        shell.standardError = FileHandle.nullDevice
        try shell.run()
        let data = out.fileHandleForReading.readDataToEndOfFile()
        shell.waitUntilExit()
        return shell.terminationStatus == 0 ? String(decoding: data, as: UTF8.self) : nil
    }

    @Test func aTypedFolder() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("home-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        try FileManager.default.createDirectory(at: home.appendingPathComponent("it's here/tmp"), withIntermediateDirectories: true)
        func folder(_ typed: String) throws -> String? {
            try run(#require(Projects.folderScript(typed)), home: home)?.trimmingCharacters(in: .newlines)
        }
        for nothing in ["", "  ", "~", "~/"] { #expect(Projects.folderScript(nothing) == nil) }
        #expect(try folder("~/it's here")?.hasSuffix(home.lastPathComponent + "/it's here") == true)
        #expect(try folder(" it's here/tmp/ ")?.hasSuffix("/it's here/tmp") == true)
        #expect(try folder("/") == "/")
        #expect(try folder("~/missing") == nil)
        // In the home folder, not in / (which CDPATH names).
        #expect(try folder("tmp") == nil)
    }

    /// The real script, in a home folder with every kind of folder in it.
    @Test func theScriptFindsTheRepositories() throws {
        let home = FileManager.default.temporaryDirectory.appendingPathComponent("projects-" + UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: home) }
        func write(_ path: String, _ text: String) throws {
            let url = home.appendingPathComponent(path)
            try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try text.write(to: url, atomically: true, encoding: .utf8)
        }
        let zero = String(repeating: "0", count: 40)
        func log(_ time: Int, _ what: String) -> String { "\(zero) \(zero) Eric S <me@example.com> \(time) +0100\t\(what)\n" }
        try write("etd/.git/logs/HEAD", log(100, "commit: one") + log(300, "commit: two > one 999") + log(900, "etd repos sync: Fast-forward"))
        try write("et-ios/.git/logs/HEAD", log(200, "commit: one"))
        try write("et-ios/.git/worktrees/et-ios-task-1/logs/HEAD", log(700, "commit: in the worktree"))
        try write("et-ios-task-1/.git", "gitdir: ../et-ios/.git/worktrees/et-ios-task-1\n")
        try write("new repo/.git/HEAD", "ref: refs/heads/main\n")
        try write(".nvm/.git/logs/HEAD", log(800, "clone"))
        try write("music/song.txt", "no repository")
        let listing = try #require(Projects.parse(run(Projects.script, home: home) ?? ""))
        #expect(listing.repos == ["etd": 300, "et-ios": 700, "new repo": 0])
        #expect(listing.home.hasSuffix(home.lastPathComponent))
    }
    #endif
}
