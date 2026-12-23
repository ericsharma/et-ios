import Foundation

/// A repository of the owner, and its checkouts: where "+" can start an agent
/// (docs/PLAN-focus.md §3.5).
public struct Project: Identifiable, Equatable, Sendable {
    public struct Place: Hashable, Sendable {
        public var machine: String
        /// The checkout, as its machine names it: `/home/eric/etd`.
        public var folder: String
        /// When somebody last worked there; nil: not known.
        public var used: Date?

        public init(machine: String, folder: String, used: Date? = nil) {
            self.machine = machine
            self.folder = folder
            self.used = used
        }
    }

    /// The checkout's folder name, the same on every machine.
    public var name: String
    /// The one used last first; never empty.
    public var places: [Place]

    public var id: String { name }
    public var used: Date? { places.first?.used }

    public init(name: String, places: [Place]) {
        self.name = name
        self.places = places
    }
}

/// What one machine answers to `Projects.script`.
public struct ProjectListing: Codable, Equatable, Sendable {
    public var home: String
    /// The repositories in its home folder, and when git last changed
    /// something in each (seconds since 1970; 0: never).
    public var repos: [String: Double]

    public init(home: String, repos: [String: Double]) {
        self.home = home
        self.repos = repos
    }
}

/// A session that ran in a folder (the Logbook knows them).
public struct FolderUse: Equatable, Sendable {
    public var machine: String
    public var folder: String
    public var last: Date

    public init(machine: String, folder: String, last: Date) {
        self.machine = machine
        self.folder = folder
        self.last = last
    }
}

public enum Projects {
    /// Lists the git repositories in the home folder. No git is needed: the
    /// reflogs say when each was last worked in, also in its worktrees. What
    /// etd moved forward itself (`etd repos`) is no work. A worktree has a
    /// `.git` file: it is an agent's, and not listed. macOS asks the user
    /// before a program looks into some folders, so those are left out there.
    public static let script = #"""
    cd || exit 1
    printf 'home\t%s\n' "$PWD"
    system=$(uname)
    for repo in */; do
      repo=${repo%/}
      case $system/$repo in Darwin/Desktop|Darwin/Documents|Darwin/Downloads|Darwin/Library|Darwin/Movies|Darwin/Music|Darwin/Pictures) continue ;; esac
      [ -d "$repo/.git" ] || continue
      last=$(cat "$repo"/.git/logs/HEAD "$repo"/.git/worktrees/*/logs/HEAD 2>/dev/null | grep -v 'etd repos' \
        | sed -n 's/^[^>]*> \([0-9][0-9]*\) .*/\1/p' | sort -n | tail -1)
      printf 'repo\t%s\t%s\n' "${last:-0}" "$repo"
    done
    """#

    /// Nil: not an answer to `script`.
    public static func parse(_ output: String) -> ProjectListing? {
        var home: String?
        var repos: [String: Double] = [:]
        for line in output.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: "\t", maxSplits: 2, omittingEmptySubsequences: false).map(String.init)
            if parts.count == 2, parts[0] == "home", parts[1].hasPrefix("/") {
                home = parts[1]
            } else if parts.count == 3, parts[0] == "repo", let last = Double(parts[1]), !parts[2].isEmpty {
                repos[parts[2]] = last
            }
        }
        return home.map { ProjectListing(home: $0, repos: repos) }
    }

    /// Every project of `listings` (by machine), the one used last first. A
    /// use is git's work in a checkout, or an agent that ran in it.
    public static func list(_ listings: [String: ProjectListing], uses: [FolderUse]) -> [Project] {
        var places: [String: [Project.Place]] = [:]
        for (machine, listing) in listings {
            for (repo, last) in listing.repos {
                let folder = path(repo, home: listing.home)
                let agents = uses.filter { $0.machine == machine && ($0.folder == folder || $0.folder.hasPrefix(folder + "/")) }.map(\.last)
                let used = (agents + (last > 0 ? [Date(timeIntervalSince1970: last)] : [])).max()
                places[repo, default: []].append(.init(machine: machine, folder: folder, used: used))
            }
        }
        func newer(_ a: Date?, _ b: Date?) -> Bool { (a ?? .distantPast) > (b ?? .distantPast) }
        return places.map { name, places in
            Project(name: name, places: places.sorted { $0.used != $1.used ? newer($0.used, $1.used) : $0.machine < $1.machine })
        }.sorted { a, b in
            a.used != b.used ? newer(a.used, b.used) : a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    /// `fresh` in the order that is on the screen already, the new ones after
    /// it: nothing moves under a finger.
    public static func keep(_ shown: [String], in fresh: [Project]) -> [Project] {
        let known = Dictionary(fresh.map { ($0.name, $0) }, uniquingKeysWith: { a, _ in a })
        return shown.compactMap { known[$0] } + fresh.filter { !shown.contains($0.name) }
    }

    /// Prints a folder that the owner typed as a full path, or fails when it
    /// is not there. `~/etd` and `etd` are in the home folder. Nil: nothing
    /// typed, or the home folder itself.
    public static func folderScript(_ typed: String) -> String? {
        var typed = typed.trimmingCharacters(in: .whitespacesAndNewlines)
        if typed == "~" { return nil }
        if typed.hasPrefix("~/") { typed.removeFirst(2) }
        return typed.isEmpty ? nil : "unset CDPATH; cd && cd -- \(Shell.quote(typed)) && pwd"
    }

    private static func path(_ name: String, home: String) -> String {
        home.hasSuffix("/") ? home + name : home + "/" + name
    }
}
