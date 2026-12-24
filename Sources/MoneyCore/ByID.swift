public extension Array where Element: Identifiable {
    /// Takes the place of the element with the same id, or goes at the end.
    mutating func upsert(_ element: Element) {
        if let i = firstIndex(where: { $0.id == element.id }) { self[i] = element } else { append(element) }
    }
    mutating func remove(id: Element.ID) { removeAll { $0.id == id } }
}
