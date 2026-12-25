import Foundation
import Testing
@testable import ETCore

/// The Browser proxy's login (Board #208), with request heads as WebKit sent
/// them through a ProxyConfiguration with applyCredential(username: "u1",
/// password: "p1"): first without the login, then, after the 407, with it.
@Suite struct ProxyLoginTests {
    private let login = ProxyLogin(user: "u1", password: "p1")

    private func head(_ lines: String...) -> Data {
        Data((["CONNECT seerr.local:80 HTTP/1.1", "Host: seerr.local:80"] + lines).joined(separator: "\r\n").utf8)
    }

    @Test func webKitsSecondRequestGetsIn() {
        #expect(login.accepts(head("Proxy-Authorization: Basic dTE6cDE=", "Proxy-Connection: keep-alive")))
        #expect(login.accepts(head("proxy-authorization:   basic   dTE6cDE=")))
    }

    @Test func anotherAppDoesNot() {
        // WebKit's first request, and anyone's without the login.
        #expect(!login.accepts(head("Proxy-Connection: keep-alive")))
        #expect(!login.accepts(head()))
        // u1:p2, u2:p1, u1:p1x, u1, the login in the request line.
        for wrong in ["dTE6cDI=", "dTI6cDE=", "dTE6cDF4", "dTE="] {
            #expect(!login.accepts(head("Proxy-Authorization: Basic \(wrong)")))
        }
        #expect(!login.accepts(Data("GET http://seerr.local/?Proxy-Authorization:Basic%20dTE6cDE= HTTP/1.1\r\nHost: seerr.local".utf8)))
        #expect(!login.accepts(head("Proxy-Authorization: Bearer dTE6cDE=")))
        #expect(!login.accepts(head("Proxy-Authorization: Basic not*base64")))
        #expect(!login.accepts(head("Proxy-Authorization: dTE6cDE=")))
    }

    @Test func eachProxyHasItsOwn() {
        let a = ProxyLogin(), b = ProxyLogin()
        #expect(a != b)
        for part in [a.user, a.password, b.user, b.password] {
            #expect(part.count == 32)
            #expect(part.allSatisfy { $0.isHexDigit })
        }
        let basic = Data("\(a.user):\(a.password)".utf8).base64EncodedString()
        #expect(a.accepts(head("Proxy-Authorization: Basic \(basic)")))
        #expect(!b.accepts(head("Proxy-Authorization: Basic \(basic)")))
    }

    @Test func theChallengeAsksForBasic() {
        let text = String(decoding: ProxyLogin.challenge, as: UTF8.self)
        #expect(text.hasPrefix("HTTP/1.1 407 "))
        #expect(text.contains("\r\nProxy-Authenticate: Basic realm=\"E.T.\"\r\n"))
        #expect(text.hasSuffix("\r\n\r\n"))
    }
}
