import Foundation

/// A task page's reply field while it is sent (Board #175). The field keeps
/// its text during the request and is cleared only when etd took it, and
/// only if the owner did not change it meanwhile. Before, the field was
/// cleared before the request ran, so a long Revise note was gone when the
/// connection had just dropped.
public enum ReplyDraft {
    /// The text a send carries: the field, trimmed.
    public static func outgoing(_ field: String) -> String {
        field.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// The field after a send: `sent` is the field as it was when the send
    /// began, `now` as it is when the send ended.
    public static func after(sending sent: String, ok: Bool, now: String) -> String {
        ok && now == sent ? "" : now
    }
}
