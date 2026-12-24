/// A row of a list in which a child stands below its parent.
public struct NestedRow<Item> {
    public var item: Item
    /// 0: at the top; 1: a child; 2: a child of a child.
    public var depth: Int
}

/// `items` in their order, but each child right below its parent (Board #119:
/// a child agent's task below its parent's, and that one's children below
/// it). A child whose parent is not in the list stays where it is. No row is
/// ever lost, also when parents go round in a circle.
public func nestChildren<Item, ID: Hashable>(_ items: [Item], id: KeyPath<Item, ID>, parent: KeyPath<Item, ID?>) -> [NestedRow<Item>] {
    let listed = Set(items.map { $0[keyPath: id] })
    let below = Dictionary(grouping: items.filter { $0[keyPath: parent] != nil }) { $0[keyPath: parent]! }
    var rows: [NestedRow<Item>] = []
    var shown: Set<ID> = []
    func add(_ item: Item, _ depth: Int) {
        guard shown.insert(item[keyPath: id]).inserted else { return }
        rows.append(NestedRow(item: item, depth: depth))
        for child in below[item[keyPath: id]] ?? [] { add(child, depth + 1) }
    }
    for item in items where !(item[keyPath: parent].map(listed.contains) ?? false) { add(item, 0) }
    for item in items { add(item, 0) }
    return rows
}
