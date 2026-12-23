/// The network's machines hear of a new device (this app, right after it
/// pairs with its Mac's etd, or the phone right after it pairs with the
/// hub) a moment after it pairs, and refuse it as not paired until then.
/// The app asks again for a while, "Connecting…" meanwhile, instead of
/// showing that refusal (Board #105, #116).
public enum NewDeviceRetry {
    /// Seconds between asks.
    public static let interval: Double = 1.5
    /// Seconds a machine is asked again after the first ask.
    public static let limit: Double = 15
    /// A refusal this many seconds after pairing is a real one.
    public static let newFor: Double = 60

    /// `pairedAgo`: seconds from this app's pairing to the first ask (nil:
    /// it didn't pair in this run). `asking`: seconds since the first ask.
    public static func askAgain(pairedAgo: Double?, asking: Double) -> Bool {
        guard let pairedAgo, pairedAgo < newFor else { return false }
        return asking < limit
    }
}
