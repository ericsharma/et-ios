import Foundation

/// Web links and text from the share sheet (plans/006), as one text for an
/// agent's prompt or a Board task: no paste markers or escape sequences
/// reach a terminal, and a link that the text already holds is not added
/// again.
public enum SharePayload {
    /// The text, then the links one per line. nil: nothing to send.
    public static func format(urls: [URL], text: String?) -> String? {
        let body = text.map(clean) ?? ""
        var links: [String] = []
        for url in urls {
            guard let link = normalized(url), !links.contains(link), !body.contains(link) else { continue }
            links.append(link)
        }
        let joined = ([body] + [links.joined(separator: "\n")]).filter { !$0.isEmpty }.joined(separator: "\n\n")
        return joined.isEmpty ? nil : joined
    }

    /// A Board task's title: the first line, or a lone link's host and path,
    /// at most `titleLimit` characters.
    public static func title(of payload: String) -> String {
        let first = payload.split(whereSeparator: \.isNewline).first.map(String.init)?
            .trimmingCharacters(in: .whitespaces) ?? ""
        var title = first
        if let url = URL(string: first), let host = url.host(), url.scheme?.hasPrefix("http") == true {
            title = (host.hasPrefix("www.") ? String(host.dropFirst(4)) : host) + (url.path() == "/" ? "" : url.path())
        }
        return title.count > titleLimit ? String(title.prefix(titleLimit - 1)) + "…" : title
    }

    public static let titleLimit = 80

    /// A web link as text; nil for a file URL (the share sheet sends files
    /// as files) or one without a scheme.
    static func normalized(_ url: URL) -> String? {
        guard var parts = URLComponents(url: url, resolvingAgainstBaseURL: true),
              let scheme = parts.scheme?.lowercased(), scheme != "file" else { return nil }
        parts.scheme = scheme
        if let host = parts.host { parts.host = host.lowercased() }
        return parts.string ?? url.absoluteString
    }

    /// `text` without paste markers, escape sequences or control characters
    /// other than tab and newline; line ends as "\n", trimmed.
    static func clean(_ text: String) -> String {
        let scalars = Array(BracketedPaste.clean(text).unicodeScalars)
        var out = String.UnicodeScalarView()
        var i = 0
        while i < scalars.count {
            let c = scalars[i]
            i += 1
            switch c.value {
            case 0x1B where i < scalars.count && scalars[i] == "[":
                // CSI: parameters and intermediates, up to a final byte.
                i += 1
                while i < scalars.count, (0x20...0x3F).contains(scalars[i].value) { i += 1 }
                if i < scalars.count, (0x40...0x7E).contains(scalars[i].value) { i += 1 }
            case 0x1B where i < scalars.count && scalars[i] == "]":
                // OSC: up to BEL or ESC \.
                i += 1
                while i < scalars.count, scalars[i].value != 0x07, scalars[i].value != 0x1B { i += 1 }
                if i < scalars.count, scalars[i].value == 0x07 { i += 1 }
                if i + 1 < scalars.count, scalars[i].value == 0x1B, scalars[i + 1] == "\\" { i += 2 }
            case 0x1B:
                if i < scalars.count, (0x40...0x5F).contains(scalars[i].value) { i += 1 }
            case 0x0D:
                out.append("\n")
                if i < scalars.count, scalars[i] == "\n" { i += 1 }
            case 0x09, 0x0A:
                out.append(c)
            case 0x00...0x1F, 0x7F, 0x80...0x9F:
                continue
            default:
                out.append(c)
            }
        }
        return String(out).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

/// Why a share failed, in a sentence for the share sheet (plans/006).
public enum ShareFailure {
    public static func text(_ error: any Error, machine: String?) -> String {
        let place = machine ?? "The machine"
        if error is CancellationError { return "Cancelled." }
        if let error = error as? URLError,
           [.notConnectedToInternet, .networkConnectionLost, .dataNotAllowed].contains(error.code) {
            return "This device is offline."
        }
        guard let error = error as? HostError else {
            return short((error as? LocalizedError)?.errorDescription ?? "Something went wrong (\(type(of: error))).")
        }
        switch error {
        case .notPaired:
            return "This device isn't paired with \(place) any more. Open E.T. to pair again."
        case .unreachable(let detail):
            return detail.localizedCaseInsensitiveContains("relay")
                ? "\(place) wasn't reached, and its relay didn't help. Try again in a moment."
                : "\(place) didn't answer. It may be asleep or offline."
        case .closed:
            return "The connection to \(place) closed. Try again."
        case .other(let detail):
            if detail.contains("the limit is") { return "Too large to send from the share sheet." }
            return short(detail)
        }
    }

    /// At most two lines' worth.
    private static func short(_ text: String) -> String {
        text.count > 160 ? String(text.prefix(159)) + "…" : text
    }
}
