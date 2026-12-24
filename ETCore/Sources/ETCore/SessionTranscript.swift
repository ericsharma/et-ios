import Foundation

/// Which transcript of the archive is a session's own. The archive knows a
/// session by its name, and the next session can have the same one.
public enum SessionTranscript {
    /// The clocks of two machines differ a little.
    private static let slack: TimeInterval = 10

    /// `last`: when the transcript got its last line. `started`: when the
    /// session began; nil if its machine does not say. An agent that ended
    /// while its etd was down stays "idle" in the archive. A session that
    /// began after that is another one, unless it goes on with the
    /// conversation, as all agents do after a restart of their machine.
    public static func belongs(last: Date, started: Date?, command: String) -> Bool {
        guard let started, last.addingTimeInterval(slack) < started else { return true }
        return command.split(separator: " ").contains { ["--continue", "-c", "--resume", "-r"].contains($0) || $0.hasPrefix("--resume=") }
    }
}
