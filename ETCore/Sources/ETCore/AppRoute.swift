import Foundation

/// A place in E.T. that a link, a push or another screen can open: one
/// graph over Home, the Board, the Logbook and the terminals (plans/003).
/// `et://` links in both directions; the widget, Live Activities, pushes and
/// the Mac's notifications all name places with it.
public enum AppRoute: Hashable, Sendable {
    case home
    case board
    /// A task's page on the Board.
    case boardTask(UInt32)
    /// The changes of a task's delivery, over its page (docs/PLAN-review.md §4).
    case boardChanges(UInt32)
    /// A change that waits for Confirm (its own ids, not a task's).
    case boardConfirm(UInt32)
    /// A session: a manymux session's terminal or page, or a managed
    /// session's page (plans/012).
    case session(machine: String, session: String)
    /// The newest Logbook transcript of a manymux session.
    case logbook(machine: String, session: String)
    /// An `et://pair?t=…` link, as it came: pairing reads it.
    case pair(URL)
    /// A file that waits on `machine` for this device (etd's `Inbox`): Files
    /// fetches it. `file` is its hash, 64 hex digits in lower case.
    case file(machine: String, file: String)

    /// `et://home`, `et://board`, `et://board/task/12`, `et://board/changes/12`, `et://board/confirm/3`,
    /// `et://session?machine=…&session=…`, `et://logbook?machine=…&session=…`,
    /// `et://file?machine=…&file=…` and `et://pair…`. Nil for anything else:
    /// another scheme, an id that is not a number, a name with `/` (but a
    /// managed session's) or `..` in it, a file that is no hash.
    public init?(url: URL) {
        guard url.scheme?.lowercased() == "et",
              let parts = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return nil }
        let host = parts.host?.lowercased() ?? ""
        // One trailing slash is fine.
        var path = parts.percentEncodedPath
        if path.hasSuffix("/") { path.removeLast() }
        switch host {
        case "pair":
            self = .pair(url)
        case "home" where path.isEmpty:
            self = .home
        case "board":
            if path.isEmpty {
                self = .board
                return
            }
            let segments = path.split(separator: "/", omittingEmptySubsequences: false)
            guard segments.count == 3, segments[0].isEmpty, let id = Self.id(String(segments[2])) else { return nil }
            switch segments[1] {
            case "task": self = .boardTask(id)
            case "changes": self = .boardChanges(id)
            case "confirm": self = .boardConfirm(id)
            default: return nil
            }
        case "session" where path.isEmpty, "logbook" where path.isEmpty:
            guard let (machine, session) = Self.names(parts.queryItems ?? []) else { return nil }
            self = host == "session" ? .session(machine: machine, session: session) : .logbook(machine: machine, session: session)
        case "file" where path.isEmpty:
            let items = parts.queryItems ?? []
            let machines = items.filter { $0.name == "machine" }.compactMap(\.value)
            let files = items.filter { $0.name == "file" }.compactMap(\.value)
            guard machines.count == 1, files.count == 1, Self.isName(machines[0]),
                  let file = Self.fileHash(files[0]) else { return nil }
            self = .file(machine: machines[0], file: file)
        default:
            return nil
        }
    }

    /// What a tapped push names (et-notify): a Board push opens its Confirm,
    /// else its task, else the Board; a file push (`kind` `file`) its file;
    /// any other its session. Nil: no place.
    public init?(push info: [AnyHashable: Any]) {
        if info["kind"] as? String == "file" {
            guard let machine = info["machine"] as? String, Self.isName(machine),
                  let file = (info["file"] as? String).flatMap(Self.fileHash) else { return nil }
            self = .file(machine: machine, file: file)
            return
        }
        if info["kind"] as? String == "board" {
            if let id = Self.id(info["confirm"]) {
                self = .boardConfirm(id)
            } else if let id = Self.id(info["task"]) {
                self = .boardTask(id)
            } else {
                self = .board
            }
            return
        }
        guard let mm = info["manymux"] as? [String: Any],
              let machine = mm["machine"] as? String, let session = mm["session"] as? String,
              Self.isName(machine), Self.isSessionName(session) else { return nil }
        self = .session(machine: machine, session: session)
    }

    public var url: URL {
        switch self {
        case .home: return Self.make("home")
        case .board: return Self.make("board")
        case .boardTask(let id): return Self.make("board", path: "/task/\(id)")
        case .boardChanges(let id): return Self.make("board", path: "/changes/\(id)")
        case .boardConfirm(let id): return Self.make("board", path: "/confirm/\(id)")
        case .session(let machine, let session): return Self.make("session", machine: machine, session: session)
        case .logbook(let machine, let session): return Self.make("logbook", machine: machine, session: session)
        case .pair(let url): return url
        case .file(let machine, let file):
            var parts = URLComponents()
            parts.scheme = "et"
            parts.host = "file"
            parts.queryItems = [URLQueryItem(name: "machine", value: machine), URLQueryItem(name: "file", value: file)]
            return parts.url ?? URL(string: "et://home")!
        }
    }

    /// It opens on the Board.
    public var isBoard: Bool {
        switch self {
        case .board, .boardTask, .boardChanges, .boardConfirm: true
        default: false
        }
    }

    // MARK: - Parts

    /// A Board id: 1 or more, from a link (digits only) or a push's JSON
    /// (a number, or its digits as a string).
    public static func id(_ value: Any?) -> UInt32? {
        let id: UInt32?
        switch value {
        case let text as String:
            id = !text.isEmpty && text.allSatisfy(\.isASCIIDigit) ? UInt32(text) : nil
        case let number as NSNumber:
            // Not a fraction, not negative, not past UInt32 (JSON numbers
            // come as NSNumber, Bool too: CFBoolean is no id).
            guard CFGetTypeID(number) != CFBooleanGetTypeID() else { return nil }
            let double = number.doubleValue
            id = double >= 0 && double <= Double(UInt32.max) && double.rounded() == double ? UInt32(double) : nil
        default:
            id = nil
        }
        return id.flatMap { $0 > 0 ? $0 : nil }
    }

    /// `<machine>/<session>`, as the Board names an agent; nil for `you`,
    /// `anyone`, a shell, or a name a link may not carry.
    public static func agent(_ who: String) -> (machine: String, session: String)? {
        let parts = who.split(separator: "/", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2, isName(parts[0]), isSessionName(parts[1]) else { return nil }
        return (parts[0], parts[1])
    }

    /// A machine's or a session's name as a link may carry it: not empty,
    /// no `/`, no `..`, no control characters.
    public static func isName(_ name: String) -> Bool {
        !name.isEmpty && name.count <= 256 && !name.contains("/") && !name.contains("..")
            && !name.unicodeScalars.contains { CharacterSet.controlCharacters.contains($0) }
    }

    /// A session's name as a link may carry it: a manymux session's, or a
    /// managed one's ("managed/" and 8 hex digits, plans/012). Opening it
    /// shows what is there; it never starts anything.
    public static func isSessionName(_ name: String) -> Bool { isName(name) || Live.isManaged(name) }

    /// An iroh-blobs hash in hex (etd's `InboxItem.hash`, a push's `file`),
    /// in lower case; nil for anything else.
    public static func fileHash(_ text: String) -> String? {
        let hex = text.lowercased()
        guard hex.utf8.count == 64, hex.utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) }) else { return nil }
        return hex
    }

    /// `machine` and `session`, each once.
    private static func names(_ items: [URLQueryItem]) -> (String, String)? {
        let machines = items.filter { $0.name == "machine" }.compactMap(\.value)
        let sessions = items.filter { $0.name == "session" }.compactMap(\.value)
        guard machines.count == 1, sessions.count == 1, isName(machines[0]), isSessionName(sessions[0]) else { return nil }
        return (machines[0], sessions[0])
    }

    private static func make(_ host: String, path: String = "", machine: String? = nil, session: String? = nil) -> URL {
        var parts = URLComponents()
        parts.scheme = "et"
        parts.host = host
        parts.path = path
        if let machine, let session {
            parts.queryItems = [URLQueryItem(name: "machine", value: machine), URLQueryItem(name: "session", value: session)]
        }
        return parts.url ?? URL(string: "et://home")!
    }
}

private extension Character {
    var isASCIIDigit: Bool { isASCII && isNumber }
}
