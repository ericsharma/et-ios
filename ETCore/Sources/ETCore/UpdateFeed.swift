import Foundation

/// E.T. for Mac's Sparkle settings (plans/007): the appcast (SUFeedURL) and
/// the EdDSA public key (SUPublicEDKey) that this build was made with. No
/// updater starts until both are there and sound: the owner names the
/// appcast and makes the key (plans/007 STOP).
public enum UpdateFeed {
    /// Why this build has no updates; nil: it has.
    public static func problem(feed: String?, publicKey: String?) -> String? {
        let feed = (feed ?? "").trimmingCharacters(in: .whitespaces)
        let key = (publicKey ?? "").trimmingCharacters(in: .whitespaces)
        // An unexpanded build setting is no value.
        if (feed.isEmpty || feed.hasPrefix("$(")), (key.isEmpty || key.hasPrefix("$(")) {
            return "Updates are not set up in this build."
        }
        guard let url = URL(string: feed), url.scheme == "https", url.host?.isEmpty == false else {
            return "The update feed must be an https address."
        }
        // An Ed25519 public key: 32 bytes, base64.
        guard Data(base64Encoded: key)?.count == 32 else {
            return "The update key is not an EdDSA public key."
        }
        return nil
    }
}
