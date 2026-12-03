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


