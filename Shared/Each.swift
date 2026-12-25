/// A list that is read one by one: what this version cannot read is left out, and the rest is there.
/// For lists that say what is wrong, and for what somebody else wrote.
struct Each<Item: Decodable>: Decodable {
    let items: [Item]

    /// Reads as anything, so that the list goes on after what could not be read.
    private struct Skipped: Decodable { init(from decoder: Decoder) {} }

    init(from decoder: Decoder) throws {
        var list = try decoder.unkeyedContainer(), items: [Item] = []
        while !list.isAtEnd {
            if let item = try? list.decode(Item.self) { items.append(item) } else { _ = try list.decode(Skipped.self) }
        }
        self.items = items
    }
}

extension Each: Sendable where Item: Sendable {}

extension KeyedDecodingContainer {
    /// Each of a list that can be read; none where there is no list.
    func each<Item: Decodable>(_ key: Key) -> [Item] { (try? decode(Each<Item>.self, forKey: key))?.items ?? [] }

    /// What can be read; nothing where it is not there or is something else.
    func maybe<Value: Decodable>(_ key: Key) -> Value? { (try? decodeIfPresent(Value.self, forKey: key)) ?? nil }
}
