/// A row of a list in which a child stands below its parent.
public struct NestedRow<Item> {
    public var item: Item
    public var child: Bool
}

/// `items` in their order, but each child right below its parent (Board #119:
/// a child agent's task below its parent's). A child whose parent is not in
/// the list stays where it is; so does one whose parent is a child itself
/// (etd starts none), so that no row is ever lost.
public func nestChildren<Item, ID: Hashable>(_ items: [Item], id: KeyPath<Item, ID>, parent: KeyPath<Item, ID?>) -> [NestedRow<Item>] {
    let listed = Set(items.map { $0[keyPath: id] })
    func hasParent(_ item: Item) -> Bool { item[keyPath: parent].map(listed.contains) ?? false }
    let tops = Set(items.filter { !hasParent($0) }.map { $0[keyPath: id] })
    func isChild(_ item: Item) -> Bool { item[keyPath: parent].map(tops.contains) ?? false }
    let below = Dictionary(grouping: items.filter(isChild)) { $0[keyPath: parent]! }
    return items.filter { !isChild($0) }.flatMap { item in
        [NestedRow(item: item, child: false)] + (below[item[keyPath: id]] ?? []).map { NestedRow(item: $0, child: true) }
    }
}
