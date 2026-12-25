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

    /// For a script with a key in `$k`: writes `Authorization: Bearer $k` to
    /// a new file only the owner reads, `"$h"`, for curl's `-H "@$h"` (an
    /// empty file without a key). In curl's arguments the key is in the
    /// process list, where every account on the machine reads it (Board
    /// #207). The script deletes `"$h"` after curl.
    public static let bearerFile = "h=$(mktemp) || exit 1; [ -z \"$k\" ] || printf 'Authorization: Bearer %s\\n' \"$k\" > \"$h\"; "
}
