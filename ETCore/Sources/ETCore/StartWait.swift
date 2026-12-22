/// How long a start waits for machines that are still connecting, before the
/// app shows its first list. A machine that is asleep never answers, so only
/// a machine the user looks at is worth the long wait.
public enum StartWait {
    /// Seconds for a machine on the screen, or one a notification opens.
    public static let neededLimit: Double = 5
    /// Seconds for all the others: they join the list when they connect.
    public static let othersLimit: Double = 1

    public static func keepWaiting(waited: Double, connecting: Set<String>, needed: Set<String>) -> Bool {
        guard !connecting.isEmpty else { return false }
        return waited < (connecting.isDisjoint(with: needed) ? othersLimit : neededLimit)
    }
}
