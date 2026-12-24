/// Shell text for scripts E.T. runs on a machine.
public enum Shell {
    /// Single-quotes `text` for sh.
    public static func quote(_ text: String) -> String {
        "'" + text.replacingOccurrences(of: "'", with: #"'\''"#) + "'"
    }

    /// Quotes a path the owner typed, with a leading `~/` as the home folder
    /// (Board #189): in quotes sh leaves `~` as it is.
    public static func quotePath(_ path: String) -> String {
        if path == "~" { return "\"$HOME\"" }
        guard path.hasPrefix("~/") else { return quote(path) }
        return "\"$HOME\"/" + quote(String(path.dropFirst(2)))
    }
}
