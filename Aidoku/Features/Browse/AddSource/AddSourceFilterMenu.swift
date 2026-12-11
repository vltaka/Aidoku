//
//  AddSourceFilterMenu.swift
//  Aidoku
//
//  Created by Skitty on 12/15/25.
//

import AidokuRunner
import SwiftUI

struct AddSourceFilterMenu: View {
    private struct LanguageItem: Hashable, Identifiable {
        let id: String
        let title: String
    }

    @State private var languages: [LanguageItem] = []
    @State private var contentRatings: Set<AidokuRunner.SourceContentRating>
    @State private var selectedLanguages: Set<String>

    @Environment(\.dismiss) private var dismiss

    init() {
        self._contentRatings = State(initialValue: AppSettings.browse.contentRatings.get())
        self._selectedLanguages = State(initialValue: Set(AppSettings.browse.languages.get().map(SourceLanguage.normalized)))
    }

    var body: some View {
        Menu {
            Menu {
                ForEach(SourceContentRating.allCases, id: \.rawValue) { rating in
                    let isEnabled = contentRatings.contains(rating)
                    Button {
                        if isEnabled {
                            contentRatings.remove(rating)
                        } else {
                            contentRatings.insert(rating)
                        }
                    } label: {
                        HStack {
                            Text(rating.title)
                            Spacer()
                            if isEnabled {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(.tint)
                            }
                        }
                    }
                    .foregroundStyle(.primary)
                }
                .menuActionDismissDisabled()
            } label: {
                Label(NSLocalizedString("CONTENT_RATING"), systemImage: "exclamationmark.triangle.fill")
            }
            Menu {
                ForEach(languages) { language in
                    let code = SourceLanguage.normalized(language.id)
                    let isEnabled = selectedLanguages.contains(code)
                    Button {
                        if isEnabled {
                            selectedLanguages.remove(code)
                        } else {
                            selectedLanguages.insert(code)
                        }
                    } label: {
                        HStack {
                            Text(language.title)
                            Spacer()
                            if isEnabled {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(.tint)
                            }
                        }
                    }
                    .foregroundStyle(.primary)
                }
                .menuActionDismissDisabled()
            } label: {
                Label(NSLocalizedString("LANGUAGES"), systemImage: "globe")
            }
        } label: {
            if #available(iOS 26.0, *) {
                Image(systemName: "line.3.horizontal.decrease")
            } else {
                Image(systemName: "line.3.horizontal.decrease.circle")
            }
        }
        .onChange(of: contentRatings) { _ in
            AppSettings.browse.contentRatings.set(contentRatings)
            NotificationCenter.default.post(name: .filterExternalSources, object: nil)
        }
        .onChange(of: selectedLanguages) { _ in
            AppSettings.browse.languages.set(selectedLanguages)
            NotificationCenter.default.post(name: .filterExternalSources, object: nil)
        }
        .task {
            guard languages.isEmpty else { return }

            let availableLanguages = await SourceManager.shared.getSourceListLanguages()
            guard !Task.isCancelled else { return }
            var languageCodes = Set(availableLanguages
                .filter { $0.caseInsensitiveCompare("All") != .orderedSame }
                .map(SourceLanguage.normalized)
            ).sorted {
                SourceLanguage.compare($0, $1) == .orderedAscending
            }

            // Normalize before de-duplicating regional/legacy identifiers.
            let localLanguage = Locale.current.languageCode.map(SourceLanguage.normalized)
            languageCodes.removeAll { $0 == localLanguage || $0 == SourceLanguage.multi }
            if let localLanguage {
                languageCodes.insert(localLanguage, at: 0)
            }

            self.languages = ([SourceLanguage.multi] + languageCodes).map { code in
                .init(
                    id: code,
                    title: SourceLanguage.displayName(for: code)
                )
            }
        }
    }
}
