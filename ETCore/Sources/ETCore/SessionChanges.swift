import Foundation

/// An agent's Changes (Board #448): what the folder of a running session has
/// changed so far, before any delivery, as its machine's etd reads it.
public enum SessionChanges {
    public enum Scope: Hashable, Sendable {
        /// From the last commit: what is not committed yet.
        case uncommitted
        /// From the last commit before the session began, with its commits.
        case sinceStart
    }

    /// Ask at all: the session has a folder (its transcript's), and is
    /// recorded. etd says nothing of a session on Do not record either.
    public static func asks(folder: String?, paused: Bool) -> Bool {
        !(folder ?? "").isEmpty && !paused
    }

    /// The count on the button: the files not committed yet, else those
    /// changed since the session began. Nil: nothing to show, so no button.
    public static func count(why: String, uncommitted: Int, sinceBegan: Int) -> Int? {
        guard why.isEmpty else { return nil }
        let files = uncommitted > 0 ? uncommitted : sinceBegan
        return files > 0 ? files : nil
    }

    /// The scope a page opens with: what is not committed yet, while there is
    /// some; else all that the session did.
    public static func first(uncommitted: Int, sinceBegan: Int) -> Scope {
        uncommitted == 0 && sinceBegan > 0 ? .sinceStart : .uncommitted
    }

    /// Said on the page when other sessions work in the same checkout.
    public static func othersNote(_ others: [String]) -> String? {
        guard let last = others.last else { return nil }
        let names = others.count == 1 ? last : others.dropLast().joined(separator: ", ") + " and " + last
        return "\(names) also work\(others.count == 1 ? "s" : "") in this checkout: their edits are in this diff too."
    }
}
