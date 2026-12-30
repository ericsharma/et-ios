import Foundation
import Testing
@testable import ETCore

@Suite struct AppRouteTests {
    func route(_ text: String) -> AppRoute? { URL(string: text).flatMap(AppRoute.init(url:)) }

    @Test func everyPlaceComesBackFromItsLink() {
        let routes: [AppRoute] = [
            .home, .board, .boardTask(12), .boardChanges(12), .boardConfirm(3), .boardTask(UInt32.max),
            .session(machine: "trigkey", session: "task-308"),
            .logbook(machine: "mac-mini", session: "claude"),
            .session(machine: "trigkey", session: "my agent"),
            .session(machine: "trigkey", session: "a&b=c+d%e?f#g"),
            .logbook(machine: "Erics-MacBook-Air", session: "café ☕"),
            .file(machine: "trigkey", file: hash),
        ]
        for route in routes {
            #expect(AppRoute(url: route.url) == route, "\(route.url)")
        }
    }

    @Test func theLinksAreTheOnesTheWidgetHasAlwaysMade() {
        #expect(AppRoute.home.url.absoluteString == "et://home")
        #expect(AppRoute.board.url.absoluteString == "et://board")
        #expect(AppRoute.boardTask(12).url.absoluteString == "et://board/task/12")
        #expect(AppRoute.boardConfirm(3).url.absoluteString == "et://board/confirm/3")
        #expect(AppRoute.boardChanges(12).url.absoluteString == "et://board/changes/12")
        #expect(AppRoute.session(machine: "trigkey", session: "my agent").url.absoluteString
            == "et://session?machine=trigkey&session=my%20agent")
        #expect(AppRoute.logbook(machine: "trigkey", session: "x").url.absoluteString == "et://logbook?machine=trigkey&session=x")
        // Installed widgets and Live Activities carry this.
        #expect(route("et://session?machine=trigkey&session=my%20agent") == .session(machine: "trigkey", session: "my agent"))
        #expect(route("et://session?session=b&machine=a") == .session(machine: "a", session: "b"))
    }

    @Test func caseAndATrailingSlash() {
        #expect(route("ET://Board") == .board)
        #expect(route("et://board/") == .board)
        #expect(route("et://home/") == .home)
        #expect(route("et://board/task/7/") == .boardTask(7))
        #expect(route("et://board/Task/7") == nil)
    }

    @Test func aPairingLinkIsLeftAsItCame() {
        let link = "et://pair?t=abc%2Bdef&x=1"
        #expect(route(link) == .pair(URL(string: link)!))
        #expect(route(link)?.url.absoluteString == link)
        #expect(route("et://pair") == .pair(URL(string: "et://pair")!))
    }

    @Test func badIDs() {
        for link in ["et://board/task/", "et://board/task/0", "et://board/task/-1", "et://board/task/+1", "et://board/task/1.5",
                     "et://board/task/abc", "et://board/task/4294967296", "et://board/task/%31", "et://board/task/1/2",
                     "et://board/confirm", "et://board/task", "et://board//task/1", "et://board/other/1", "et://board/task/１"] {
            #expect(route(link) == nil, "\(link)")
        }
    }

    @Test func noWayOutOfAName() {
        for link in ["et://session?machine=trigkey&session=../etc", "et://session?machine=..&session=x",
                     "et://session?machine=a%2Fb&session=x", "et://logbook?machine=a&session=b/c",
                     "et://session?machine=a&session=x%0Ay", "et://session?machine=&session=x",
                     "et://session?machine=a", "et://logbook?session=x", "et://session?machine=a&session=x&session=y",
                     "et://session/x?machine=a&session=b"] {
            #expect(route(link) == nil, "\(link)")
        }
        #expect(AppRoute.isName("a.b"))
        #expect(!AppRoute.isName(String(repeating: "a", count: 257)))
    }

    @Test func otherLinks() {
        for link in ["https://board/task/1", "file:///board", "et://", "et://nowhere", "et://home/x", "et:board"] {
            #expect(route(link) == nil, "\(link)")
        }
    }

    @Test func aPushNamesItsPlace() {
        let mm: [String: Any] = ["machine": "trigkey", "session": "task-308"]
        #expect(AppRoute(push: ["kind": "board", "task": NSNumber(value: 12), "manymux": mm]) == .boardTask(12))
        #expect(AppRoute(push: ["kind": "board", "task": 12, "confirm": 3, "manymux": mm]) == .boardConfirm(3))
        #expect(AppRoute(push: ["kind": "board", "task": "12"]) == .boardTask(12))
        #expect(AppRoute(push: ["kind": "board"]) == .board)
        #expect(AppRoute(push: ["kind": "board", "task": "x"]) == .board)
        #expect(AppRoute(push: ["manymux": mm, "ask": "q1"]) == .session(machine: "trigkey", session: "task-308"))
        #expect(AppRoute(push: ["manymux": ["machine": "trigkey", "session": "../x"]]) == nil)
        #expect(AppRoute(push: ["server": "x"]) == nil)
    }

    let hash = String(repeating: "0123456789abcdef", count: 4)

    /// et-notify's push for `etd send <path> <device>` (nixos-config).
    @Test func aFilePushNamesItsFile() {
        #expect(AppRoute(push: ["kind": "file", "machine": "trigkey", "file": hash, "server": "x"]) == .file(machine: "trigkey", file: hash))
        #expect(AppRoute(push: ["kind": "file", "machine": "trigkey", "file": hash.uppercased()]) == .file(machine: "trigkey", file: hash))
        // A file push never falls back to a session it also names.
        let mm: [String: Any] = ["machine": "trigkey", "session": "task-308"]
        for info: [AnyHashable: Any] in [
            ["kind": "file", "machine": "trigkey", "manymux": mm],
            ["kind": "file", "machine": "trigkey", "file": String(hash.dropLast()), "manymux": mm],
            ["kind": "file", "machine": "trigkey", "file": hash + "0"],
            ["kind": "file", "machine": "trigkey", "file": String(hash.dropLast()) + "g"],
            ["kind": "file", "machine": "../x", "file": hash],
            ["kind": "file", "file": hash],
            ["kind": "file", "machine": "trigkey", "file": 12],
        ] {
            #expect(AppRoute(push: info) == nil, "\(info)")
        }
    }

    @Test func aFileLink() {
        #expect(AppRoute.file(machine: "trigkey", file: hash).url.absoluteString == "et://file?machine=trigkey&file=\(hash)")
        for link in ["et://file?machine=trigkey", "et://file?file=\(hash)", "et://file?machine=a&file=\(hash)&file=\(hash)",
                     "et://file?machine=..&file=\(hash)", "et://file?machine=a&file=\(hash.dropLast())", "et://file/x?machine=a&file=\(hash)",
                     "et://file?machine=a&file=%20\(hash)"] {
            #expect(route(link) == nil, "\(link)")
        }
    }

    @Test func idsFromJSON() throws {
        let json = try JSONSerialization.jsonObject(with: Data(#"{"a": 12, "b": 12.5, "c": -1, "d": true, "e": "7", "f": 0, "g": 1e12}"#.utf8))
        let info = try #require(json as? [String: Any])
        #expect(AppRoute.id(info["a"]) == 12)
        #expect(AppRoute.id(info["b"]) == nil)
        #expect(AppRoute.id(info["c"]) == nil)
        #expect(AppRoute.id(info["d"]) == nil)
        #expect(AppRoute.id(info["e"]) == 7)
        #expect(AppRoute.id(info["f"]) == nil)
        #expect(AppRoute.id(info["g"]) == nil)
        #expect(AppRoute.id(nil) == nil)
        #expect(AppRoute.id(UInt32(5)) == 5)
    }

    @Test func theBoardNamesAnAgent() {
        #expect(AppRoute.agent("trigkey/task-308")! == ("trigkey", "task-308"))
        #expect(AppRoute.agent("mac-mini/my agent")! == ("mac-mini", "my agent"))
        for who in ["you", "anyone", "trigkey/", "/x", "a/b/c", "a/..", ""] {
            #expect(AppRoute.agent(who) == nil, "\(who)")
        }
    }

    @Test func boardPlaces() {
        #expect(AppRoute.board.isBoard && AppRoute.boardTask(1).isBoard && AppRoute.boardChanges(1).isBoard && AppRoute.boardConfirm(1).isBoard)
        #expect(!AppRoute.home.isBoard && !AppRoute.logbook(machine: "a", session: "b").isBoard)
    }
}
