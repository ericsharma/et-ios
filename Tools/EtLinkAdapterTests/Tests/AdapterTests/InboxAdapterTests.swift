@testable import AppShared
import ETCore
import EtLink
import Foundation
import Testing

/// The app's adapter of et-link's `InboxItem` (App/Shared/Iroh.swift): Files
/// → Received lists it, and gives it back to `fetchInbox`.
@Suite struct InboxAdapterTests {
    @Test func anInboxItemAndBack() {
        let item = InboxItem(hash: String(repeating: "ab", count: 32), machine: "trigkey", name: "report.pdf",
                             size: 5_000_000_000, isDir: true, sent: 1_767_000_000)
        let entry = InboxEntry(item)
        #expect(entry == InboxEntry(hash: item.hash, machine: "trigkey", name: "report.pdf", size: 5_000_000_000, isDir: true,
                                    sent: Date(timeIntervalSince1970: 1_767_000_000)))
        #expect(entry.id == "trigkey:" + item.hash)
        #expect(entry.item == item)
    }
}
