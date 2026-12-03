//
//  NameTranslationStore.swift
//  Aidoku
//
//  Translations for author names and tags (glak), collected from the
//  long-press menu on the details page. A stored translation replaces
//  the name wherever it is displayed (details page, favorites page)
//  until the user asks to see the original again; the original is what
//  searches and favorites keep using.
//

import SwiftUI

final class NameTranslationStore: ObservableObject {
    static let shared = NameTranslationStore()

    @Published private(set) var translations: [String: String] = [:] {
        didSet { persist() }
    }
    @Published private(set) var hidden: Set<String> = [] {
        didSet { persist() }
    }
    @Published private(set) var inFlight: Set<String> = []

    private static let translationsKey = "NameTranslations.map"
    private static let hiddenKey = "NameTranslations.hidden"

    init() {
        let defaults = UserDefaults.standard
        if let decoded = defaults.dictionary(forKey: Self.translationsKey) as? [String: String] {
            translations = decoded
        }
        if let decoded = defaults.array(forKey: Self.hiddenKey) as? [String] {
            hidden = Set(decoded)
        }
    }

    static func key(kind: FavoriteStore.Kind, sourceKey: String, name: String) -> String {
        "\(kind.rawValue)|\(sourceKey)|\(name)"
    }

    /// The name to display: its translation when one is stored and not
    /// currently hidden, otherwise the original.
    func displayName(kind: FavoriteStore.Kind, sourceKey: String, name: String) -> String {
        let key = Self.key(kind: kind, sourceKey: sourceKey, name: name)
        if !hidden.contains(key), let translation = translations[key] {
            return translation
        }
        return name
    }

    func translate(kind: FavoriteStore.Kind, sourceKey: String, name: String, force: Bool = false) {
        let key = Self.key(kind: kind, sourceKey: sourceKey, name: name)
        guard !inFlight.contains(key) else { return }
        if translations[key] != nil && !force { return }
        inFlight.insert(key)
        Task {
            let result = await TitleTranslator.translateName(name)
            await MainActor.run {
                inFlight.remove(key)
                if let result {
                    translations[key] = result
                    hidden.remove(key)
                }
            }
        }
    }

    func showOriginal(kind: FavoriteStore.Kind, sourceKey: String, name: String) {
        hidden.insert(Self.key(kind: kind, sourceKey: sourceKey, name: name))
    }

    func showTranslation(kind: FavoriteStore.Kind, sourceKey: String, name: String) {
        hidden.remove(Self.key(kind: kind, sourceKey: sourceKey, name: name))
    }

    private func persist() {
        let defaults = UserDefaults.standard
        defaults.set(translations, forKey: Self.translationsKey)
        defaults.set(Array(hidden), forKey: Self.hiddenKey)
    }
}

/// The long-press menu for an author name or a tag (glak): favorite it,
/// or translate it — the same style of action bar as the title
/// translation menu.
struct FavoriteNameMenuItems: View {
    let kind: FavoriteStore.Kind
    let sourceKey: String
    let name: String

    @ObservedObject private var favorites = FavoriteStore.shared
    @ObservedObject private var nameStore = NameTranslationStore.shared

    var body: some View {
        let key = NameTranslationStore.key(kind: kind, sourceKey: sourceKey, name: name)
        let isFavorite = favorites.isFavorite(kind: kind, sourceKey: sourceKey, name: name)

        Button {
            favorites.toggle(kind: kind, sourceKey: sourceKey, name: name)
        } label: {
            Label(isFavorite ? "取消收藏" : "收藏", systemImage: isFavorite ? "heart.fill" : "heart")
        }

        if nameStore.inFlight.contains(key) {
            Text("翻译中…")
        } else if nameStore.translations[key] != nil && !nameStore.hidden.contains(key) {
            Button {
                nameStore.showOriginal(kind: kind, sourceKey: sourceKey, name: name)
            } label: {
                Label("显示原文", systemImage: "arrow.uturn.backward")
            }
            Button {
                nameStore.translate(kind: kind, sourceKey: sourceKey, name: name, force: true)
            } label: {
                Label("重新翻译", systemImage: "character.bubble")
            }
        } else if nameStore.translations[key] != nil {
            Button {
                nameStore.showTranslation(kind: kind, sourceKey: sourceKey, name: name)
            } label: {
                Label("显示译名", systemImage: "character.bubble")
            }
            Button {
                nameStore.translate(kind: kind, sourceKey: sourceKey, name: name, force: true)
            } label: {
                Label("重新翻译", systemImage: "character.bubble")
            }
        } else {
            Button {
                nameStore.translate(kind: kind, sourceKey: sourceKey, name: name)
            } label: {
                Label("翻译", systemImage: "character.bubble")
            }
        }
    }
}
