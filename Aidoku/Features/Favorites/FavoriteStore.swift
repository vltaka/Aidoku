//
//  FavoriteStore.swift
//  Aidoku
//
//  Favorited authors and tags (glak). Each favorite belongs to the source
//  it was collected from. Favorites are added and removed by long-pressing
//  an author name or a tag on a manga's details page, or by long-pressing
//  the entry on the favorites page itself.
//

import Foundation

final class FavoriteStore: ObservableObject {
    static let shared = FavoriteStore()

    enum Kind: String, Codable {
        case author
        case tag
    }

    struct Item: Codable, Hashable, Identifiable {
        var kind: Kind
        var sourceKey: String
        var name: String

        var id: String { "\(kind.rawValue)|\(sourceKey)|\(name)" }
    }

    @Published private(set) var items: [Item] = [] {
        didSet { persist() }
    }

    private static let defaultsKey = "Favorites.items"

    init() {
        if
            let data = UserDefaults.standard.data(forKey: Self.defaultsKey),
            let decoded = try? JSONDecoder().decode([Item].self, from: data)
        {
            items = decoded
        }
    }

    func isFavorite(kind: Kind, sourceKey: String, name: String) -> Bool {
        items.contains { $0.kind == kind && $0.sourceKey == sourceKey && $0.name == name }
    }

    /// Toggles a favorite and returns its new state.
    @discardableResult
    func toggle(kind: Kind, sourceKey: String, name: String) -> Bool {
        if let index = items.firstIndex(where: {
            $0.kind == kind && $0.sourceKey == sourceKey && $0.name == name
        }) {
            items.remove(at: index)
            return false
        }
        items.append(Item(kind: kind, sourceKey: sourceKey, name: name))
        return true
    }

    func remove(_ item: Item) {
        items.removeAll { $0 == item }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(items) {
            UserDefaults.standard.set(data, forKey: Self.defaultsKey)
        }
    }
}
