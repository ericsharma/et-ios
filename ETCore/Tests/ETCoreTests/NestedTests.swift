import Testing
@testable import ETCore

@Suite struct NestedTests {
    private struct Row {
        var id: Int
        var parent: Int?
    }

    private func order(_ rows: [Row]) -> [String] {
        nestChildren(rows, id: \.id, parent: \.parent).map { ($0.child ? "-" : "") + "\($0.item.id)" }
    }

    @Test func aChildStandsBelowItsParent() {
        let rows = [Row(id: 1), Row(id: 2), Row(id: 3, parent: 1), Row(id: 4, parent: 1), Row(id: 5, parent: 2)]
        #expect(order(rows) == ["1", "-3", "-4", "2", "-5"])
        // Also when the child sorts first.
        #expect(order([Row(id: 3, parent: 1), Row(id: 1)]) == ["1", "-3"])
    }

    @Test func noRowIsLost() {
        // Its parent is not listed, a child of a child, its own parent.
        #expect(order([Row(id: 2), Row(id: 3, parent: 1)]) == ["2", "3"])
        #expect(order([Row(id: 1), Row(id: 2, parent: 1), Row(id: 3, parent: 2)]) == ["1", "-2", "3"])
        #expect(order([Row(id: 1, parent: 1)]) == ["1"])
    }
}
