import Foundation
import Testing
@testable import ETCore

@Suite struct LocalLinkTests {
    @Test func aLinkToTheMachineItselfHasItsPort() {
        #expect(LocalLink.port(URL(string: "http://localhost:5173")!) == 5173)
        #expect(LocalLink.port(URL(string: "http://127.0.0.1:8000/docs?x=1")!) == 8000)
        #expect(LocalLink.port(URL(string: "http://[::1]:3000/")!) == 3000)
        #expect(LocalLink.port(URL(string: "http://0.0.0.0:4321")!) == 4321)
        #expect(LocalLink.port(URL(string: "http://LOCALHOST:5173")!) == 5173)
        #expect(LocalLink.port(URL(string: "http://localhost/")!) == 80)
        #expect(LocalLink.port(URL(string: "https://localhost/")!) == 443)
        #expect(LocalLink.port(URL(string: "https://example.com:5173")!) == nil)
        #expect(LocalLink.port(URL(string: "http://localhost.example.com:5173")!) == nil)
        #expect(LocalLink.port(URL(string: "ftp://localhost:21")!) == nil)
    }

    /// The iPhone's terminal opens only http and https, as the Mac's.
    @Test func onlyWebLinksOpen() {
        #expect(LocalLink.opens(URL(string: "https://example.com")!))
        #expect(LocalLink.opens(URL(string: "HTTP://example.com")!))
        for link in ["tel:+15551234567", "file:///etc/passwd", "shortcuts://run-shortcut?name=x", "javascript:alert(1)", "sms:1"] {
            #expect(!LocalLink.opens(URL(string: link)!), "\(link)")
        }
    }

    @Test func theQuestionAndTheLinkOnTheDevice() {
        #expect(LocalLink.question(port: 5173, machine: "mac-mini", device: "iPhone") == "Open port 5173 of mac-mini on this iPhone?")
        let url = URL(string: "http://127.0.0.1:5173/app/?q=1#top")!
        #expect(LocalLink.onDevice(url, local: 5173)?.absoluteString == "http://localhost:5173/app/?q=1#top")
        #expect(LocalLink.onDevice(url, local: 61000)?.absoluteString == "http://localhost:61000/app/?q=1#top")
        #expect(LocalLink.error("Error: does not know this request", machine: "mac-mini") == "A localhost link needs etd 0.0.53 or newer on mac-mini")
        #expect(LocalLink.error("task-7 does not run on this machine (any more): its links open nothing", machine: "mac-mini").hasPrefix("task-7"))
    }
}
