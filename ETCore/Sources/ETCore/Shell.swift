/// Shell text for scripts E.T. runs on a machine.
public enum Shell {
    /// Single-quotes `text` for sh.
    public static func quote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
    }
}
