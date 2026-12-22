import Foundation

/// A turn's prompt as a reader wants it: what the owner wrote, or a short
/// note for a message that a program wrote.
public enum PromptText: Equatable, Sendable {
    case owner(String)
    case note(String)

    public init(_ prompt: String) {
        var text = prompt
        for tag in ["system-reminder", "task-notification"] {
            while let from = text.range(of: "<\(tag)"), let to = text.range(of: "</\(tag)>", range: from.upperBound..<text.endIndex) {
                text.removeSubrange(from.lowerBound..<to.upperBound)
            }
        }
        // The words inside these are the owner's paste.
        text = text.replacing(/<\/?(pasted_content|artifact-content-authored-by-others)[^>]*>/, with: "")
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if !text.isEmpty, !text.hasPrefix("[SYSTEM NOTIFICATION") {
            self = .owner(text)
        } else if let summary = prompt.firstMatch(of: /<summary>([\s\S]*?)<\/summary>/) {
            self = .note(String(summary.1).trimmingCharacters(in: .whitespacesAndNewlines))
        } else {
            self = .note("A message from the system")
        }
    }
}
