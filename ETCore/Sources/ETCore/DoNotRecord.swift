import Foundation

/// The owner's Do not record of each manymux session, as this device shows
/// it (Board #396). A switch holds here from the tap, before the archive
/// answers and before etd hears of it (up to a minute). A list that the
/// archive made before it confirmed the switch cannot turn it back; a list
/// asked for after that is the archive's word again. Each change of what
/// this device shows counts in `revision`: live words asked for before it
/// are old (`LiveWithholding`).
public struct RecordingSwitches: Equatable, Sendable {
    private struct Wanted: Equatable, Sendable {
        var paused: Bool
        /// The last list asked for when the archive confirmed it; nil: not
        /// confirmed yet.
        var confirmed: Int?
    }

    /// The archive's word, by "machine/session".
    private var archived: [String: Bool] = [:]
    /// The owner's taps that a list of the archive does not have for sure.
    private var wanted: [String: Wanted] = [:]
    private var revisions: [String: Int] = [:]

    public init() {}

    /// Not recorded, as this device shows it now.
    public func isPaused(machine: String, mmSession: String) -> Bool { shows(Self.place(machine, mmSession)) }

    /// Goes up with each change of `isPaused` there.
    public func revision(machine: String, mmSession: String) -> Int { revisions[Self.place(machine, mmSession), default: 0] }

    /// The owner's tap: it shows at once.
    public mutating func want(_ paused: Bool, machine: String, mmSession: String) {
        let place = Self.place(machine, mmSession)
        change(place) { $0.wanted[place] = Wanted(paused: paused) }
    }

    /// The archive did `paused` there. `lists`: the lists asked for so far;
    /// a later one has it.
    public mutating func confirmed(_ paused: Bool, machine: String, mmSession: String, lists: Int) {
        let place = Self.place(machine, mmSession)
        change(place) {
            $0.archived[place] = paused
            if $0.wanted[place]?.paused == paused { $0.wanted[place]?.confirmed = lists }
        }
    }

    /// The archive refused `paused` there, or did not answer: its word
    /// counts again, unless a later tap wants the other.
    public mutating func failed(_ paused: Bool, machine: String, mmSession: String) {
        let place = Self.place(machine, mmSession)
        change(place) { if $0.wanted[place]?.paused == paused { $0.wanted[place] = nil } }
    }

    /// The list asked for as number `request` (counted from 1): of each
    /// session it has, by machine and manymux session, whether it is paused.
    /// The places it does not have stay as they are.
    public mutating func listed(_ paused: [String: [String: Bool]], request: Int) {
        for (machine, sessions) in paused {
            for (mmSession, paused) in sessions {
                let place = Self.place(machine, mmSession)
                change(place) {
                    $0.archived[place] = paused
                    if let confirmed = $0.wanted[place]?.confirmed, request > confirmed { $0.wanted[place] = nil }
                }
            }
        }
    }

    private func shows(_ place: String) -> Bool { wanted[place]?.paused ?? archived[place] ?? false }

    private mutating func change(_ place: String, _ body: (inout Self) -> Void) {
        let before = shows(place)
        body(&self)
        if shows(place) != before { revisions[place, default: 0] += 1 }
    }

    private static func place(_ machine: String, _ mmSession: String) -> String { machine + "/" + mmSession }
}

/// What this device shows of the live sessions around the owner's Do not
/// record (Board #396): no words while it is not recorded here, also before
/// etd hears of it, and after Record again words only from what was asked
/// for after the switch, never what a feed brought in between.
public struct LiveWithholding: Equatable, Sendable {
    /// The switch revision (`RecordingSwitches`) at which each instance's
    /// last state was asked for.
    private var asked: [String: Int] = [:]

    public init() {}

    /// The last state of `instance` came from a request made at `revision`.
    public mutating func took(_ instance: String, asked revision: Int) {
        if asked[instance] != revision { asked[instance] = revision }
    }

    public mutating func forget(_ instance: String) { asked[instance] = nil }

    /// Its words show: recorded here, and asked for after the last switch.
    public func shows(_ instance: String, paused: Bool, revision: Int) -> Bool {
        !paused && asked[instance, default: revision] == revision
    }

    /// What the page and Home show of `snapshot`.
    public func shown(_ snapshot: Live.Snapshot, paused: Bool, revision: Int) -> Live.Snapshot {
        guard !shows(snapshot.session.instance, paused: paused, revision: revision) else { return snapshot }
        var hidden = snapshot
        hidden.withhold()
        return hidden
    }

    /// Recorded again since its follow began: the follow asks anew, and its
    /// words come from that.
    public func asksAnew(_ instance: String, paused: Bool, revision: Int) -> Bool {
        !paused && asked[instance].map { $0 != revision } == true
    }
}
