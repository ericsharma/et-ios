import Foundation

/// The login for the Browser's proxy on 127.0.0.1 (Board #208). Another app
/// on the phone can find the port, and without a login it reaches the home
/// network through it. New for each start of the proxy; only the web view
/// has it (`ProxyConfiguration.applyCredential`). WebKit sends a request
/// without it first and, after the proxy's 407, again with it on a new
/// connection.
public struct ProxyLogin: Sendable, Equatable {
    public let user: String
    public let password: String

    /// A random one.
    public init() {
        self.init(user: Self.random(), password: Self.random())
    }

    public init(user: String, password: String) {
        self.user = user
        self.password = password
    }

    /// True when a request head (the bytes before its blank line) has
    /// `Proxy-Authorization: Basic <user:password in base64>` with this login.
    public func accepts(_ head: Data) -> Bool {
        guard let text = String(data: head, encoding: .utf8) else { return false }
        let expected = Array("\(user):\(password)".utf8)
        for line in text.components(separatedBy: "\r\n").dropFirst() {
            guard let colon = line.firstIndex(of: ":"),
                  line[..<colon].trimmingCharacters(in: .whitespaces).lowercased() == "proxy-authorization" else { continue }
            let value = line[line.index(after: colon)...].split(separator: " ", omittingEmptySubsequences: true)
            guard value.count == 2, value[0].lowercased() == "basic",
                  let given = Data(base64Encoded: String(value[1])) else { return false }
            // The same time for every wrong login of this length.
            return given.count == expected.count && zip(given, expected).reduce(0) { $0 | ($1.0 ^ $1.1) } == 0
        }
        return false
    }

    /// The answer to a request without the login.
    public static let challenge = Data(("HTTP/1.1 407 Proxy Authentication Required\r\n" +
        "Proxy-Authenticate: Basic realm=\"E.T.\"\r\nContent-Length: 0\r\nConnection: close\r\n\r\n").utf8)

    /// 128 random bits as hex.
    private static func random() -> String {
        (0..<16).map { _ in String(format: "%02x", UInt8.random(in: .min ... .max)) }.joined()
    }
}
