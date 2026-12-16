//
//  TitleTranslation.swift
//  Aidoku
//
//  On-demand title translation for source home and listing entries:
//  long-press an entry and pick "翻译标题" to translate just that one
//  title. The translation only replaces what the lists display — the
//  manga's stored data is never touched — and it is remembered per
//  manga until the user switches back to the original title.
//

import AidokuRunner
import Foundation
import NaturalLanguage
import SwiftUI
import Translation

/// UserDefaults keys for the translation settings page.
enum TitleTranslationKeys {
    static let engine = "Translation.engine" // system | keyless | custom
    static let keylessService = "Translation.keylessService" // index | kilo | horde
    static let customBaseUrl = "Translation.customBaseUrl"
    static let customApiKey = "Translation.customApiKey"
    static let customModel = "Translation.customModel"
    static let sourceLanguage = "Translation.sourceLanguage" // auto | ja | en | ko | zh-Hant
    static let autoTranslate = "Translation.autoTranslate" // bool
    /// Per-source auto-translate overrides, set from a source page's
    /// own menu: sourceKey -> bool. A source with an override follows
    /// it; a source without one follows the global switch above, so
    /// the source page toggle always does what it shows even while
    /// the global switch is on (glak).
    static let autoTranslateSourceOverrides = "Translation.autoTranslateSourceOverrides"
}

/// Translated titles, remembered across launches. The key is
/// "sourceKey|mangaKey"; `revision` ticks on every change so views that
/// render through the UIKit collection view (whose cells are built from
/// a fingerprint) can fold it into that fingerprint.
final class TitleTranslationStore: ObservableObject {
    static let shared = TitleTranslationStore()

    /// Posted on every change (translation stored or removed, and
    /// translation start/finish), so UIKit surfaces that don't observe
    /// the store can refresh their cells.
    static let didChangeNotification = Notification.Name("TitleTranslationStore.didChange")

    /// Posted only when the stored translations themselves change
    /// (stored, removed, or all cleared) — the moments a displayed
    /// title can actually change. Collection view controllers reload
    /// their data on this one only: reloading on translation start
    /// and finish too reset every visible cell's cover to the
    /// placeholder and restarted its image load, so the cover of the
    /// manga being translated vanished for the whole translation.
    /// The badges keep listening to didChangeNotification, which is
    /// what carries the spinner state.
    static let contentDidChangeNotification = Notification.Name("TitleTranslationStore.contentDidChange")

    /// Posted when a language-pack download attempt finishes, so the
    /// settings page can re-check which packs are installed.
    static let languageDownloadFinishedNotification = Notification.Name("TitleTranslationStore.languageDownloadFinished")

    @Published private(set) var translations: [String: String] = [:]
    @Published private(set) var inFlight: Set<String> = []
    @Published private(set) var revision: Int = 0

    /// Keys whose stored translation stays visible while the
    /// auto-translate switch is off, because the user asked for that
    /// one title by hand (its badge or menu). Turning the switch off
    /// clears the set, so switching it off really hides everything.
    @Published private(set) var manualKeys: Set<String> = []

    /// Incremented whenever all remembered translations are cleared. Every
    /// async translation captures this value before it starts and may only
    /// write back while it still matches.
    private(set) var generation: UInt64 = 0

    private let defaults: UserDefaults?
    private let defaultsKey = "TitleTranslation.translations"
    // Visibility is reset by the switch. Provenance lasts until removal.
    private(set) var manualTranslationKeys: Set<String> = []
    private let manualTranslationKeysKey = "TitleTranslation.manualTranslationKeys"
    private let manualKeysKey = "TitleTranslation.manualKeys"

    /// Change notifications are coalesced: an auto-translate wave
    /// can store (and start/finish) dozens of titles within a
    /// second, and posting once per title would make every observer
    /// — badge buttons, the bookshelf and search collections, the
    /// history list — refresh once per title. Anything inside the
    /// window collapses into a single post; a lone change (a manual
    /// tap) is delayed by at most the same window.
    private var changePostScheduled = false
    private var contentPostScheduled = false

    /// Composite keys whose stored translation changed since the
    /// last content-change post. The coalesced post carries them so
    /// observers that show many titles (the bookshelf collections)
    /// can refresh just the affected cells instead of rebuilding
    /// every cell — a full rebuild resets each cover to its
    /// placeholder and makes the whole grid flash. Posts with no
    /// recorded keys are global changes (auto-translate switch,
    /// clear all) where any title can differ.
    private var pendingChangedKeys: Set<String> = []
    private var pendingGlobalChange = false

    private func postChange() {
        guard !changePostScheduled else { return }
        changePostScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            guard let self else { return }
            self.changePostScheduled = false
            NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
        }
    }

    private func postContentChange(changedKey: String? = nil) {
        if let changedKey {
            pendingChangedKeys.insert(changedKey)
        } else {
            // a keyless change is global: if it shares the coalescing
            // window with keyed changes, the post must stay global or
            // observers would miss the titles it reverted
            pendingGlobalChange = true
        }
        postChange()
        guard !contentPostScheduled else { return }
        contentPostScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            guard let self else { return }
            self.contentPostScheduled = false
            let keys = self.pendingChangedKeys
            let global = self.pendingGlobalChange
            self.pendingChangedKeys = []
            self.pendingGlobalChange = false
            var userInfo: [AnyHashable: Any]?
            if !global && !keys.isEmpty {
                userInfo = ["changedKeys": keys]
            }
            NotificationCenter.default.post(
                name: Self.contentDidChangeNotification,
                object: nil,
                userInfo: userInfo
            )
        }
    }

    /// `revision` is folded into the home lists' reload
    /// fingerprints: bumping it makes every visible list reload.
    /// It is coalesced the same way as the notifications, so a
    /// burst of stored titles reloads the lists once instead of
    /// once per title.
    private var revisionBumpScheduled = false

    private func bumpRevision() {
        guard !revisionBumpScheduled else { return }
        revisionBumpScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) { [weak self] in
            guard let self else { return }
            self.revisionBumpScheduled = false
            self.revision += 1
        }
    }

    /// Persisting rewrites the whole translations dictionary, so
    /// doing it on every stored title makes an auto-translate wave
    /// serialize the dictionary once per title. The in-memory state
    /// updates immediately; the write is coalesced and lands once,
    /// shortly after a burst settles. The write persists the live
    /// state at fire time, never a snapshot: a clear-all inside the
    /// window leaves the live state empty (nothing to resurrect),
    /// and a title stored after the clear is still written.
    private var persistScheduled = false

    private func persistSoon() {
        guard !persistScheduled else { return }
        persistScheduled = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
            guard let self else { return }
            self.persistScheduled = false
            self.defaults?.set(self.translations, forKey: self.defaultsKey)
            self.defaults?.set(Array(self.manualTranslationKeys), forKey: self.manualTranslationKeysKey)
            self.defaults?.set(Array(self.manualKeys), forKey: self.manualKeysKey)
        }
    }

    init(defaults: UserDefaults? = .standard) {
        self.defaults = defaults
        translations = defaults?.dictionary(forKey: defaultsKey) as? [String: String] ?? [:]
        manualKeys = Set(defaults?.stringArray(forKey: manualKeysKey) ?? [])
        manualTranslationKeys = Set(defaults?.stringArray(forKey: manualTranslationKeysKey) ?? []).union(manualKeys)
    }

    static func key(sourceKey: String, mangaKey: String) -> String {
        "\(sourceKey)|\(mangaKey)"
    }

    /// Whether auto-translate is in effect for one source: the
    /// source's own override when it has one, the global switch
    /// otherwise. Also available as a static that reads UserDefaults
    /// directly, for views that deliberately don't observe the store
    /// (the cover badge) but still need the answer.
    func isAutoTranslateEnabled(sourceKey: String) -> Bool {
        Self.isAutoTranslateEnabled(sourceKey: sourceKey)
    }

    static func isAutoTranslateEnabled(sourceKey: String) -> Bool {
        let overrides = UserDefaults.standard.dictionary(
            forKey: TitleTranslationKeys.autoTranslateSourceOverrides
        ) as? [String: Bool]
        if let override = overrides?[sourceKey] {
            return override
        }
        return UserDefaults.standard.bool(forKey: TitleTranslationKeys.autoTranslate)
    }

    /// Record a source page's own auto-translate choice. Stored
    /// translations for the source show or hide with the new state,
    /// so every visible list refreshes; the manual marks are the
    /// global switch's business and are not touched here.
    func setAutoTranslate(sourceKey: String, enabled: Bool) {
        var overrides = UserDefaults.standard.dictionary(
            forKey: TitleTranslationKeys.autoTranslateSourceOverrides
        ) as? [String: Bool] ?? [:]
        overrides[sourceKey] = enabled
        UserDefaults.standard.set(overrides, forKey: TitleTranslationKeys.autoTranslateSourceOverrides)
        bumpRevision()
        postContentChange()
    }

    /// The stored translation, whether or not it is currently shown.
    func storedTitle(sourceKey: String, mangaKey: String) -> String? {
        translations[Self.key(sourceKey: sourceKey, mangaKey: mangaKey)]
    }

    /// The translation as currently displayed. With auto-translate
    /// off for the title's source, a stored translation stays hidden
    /// unless the user asked for that title by hand (a manual mark);
    /// with it on for that source, every stored translation shows.
    func translatedTitle(sourceKey: String, mangaKey: String) -> String? {
        let key = Self.key(sourceKey: sourceKey, mangaKey: mangaKey)
        guard let stored = translations[key] else { return nil }
        guard isAutoTranslateEnabled(sourceKey: sourceKey) || manualKeys.contains(key) else { return nil }
        return stored
    }

    func isTranslated(sourceKey: String, mangaKey: String) -> Bool {
        translatedTitle(sourceKey: sourceKey, mangaKey: mangaKey) != nil
    }

    /// Remember that the user asked for this title by hand, so its
    /// translation shows even while the auto-translate switch is off.
    func markManual(sourceKey: String, mangaKey: String) {
        let key = Self.key(sourceKey: sourceKey, mangaKey: mangaKey)
        guard !manualKeys.contains(key) else { return }
        manualKeys.insert(key)
        manualTranslationKeys.insert(key)
        persistSoon()
        bumpRevision()
        postContentChange(changedKey: key)
    }

    /// The settings page reports the auto-translate switch here.
    /// Turning it off drops every manual mark, so all titles go back
    /// to their original text; either way, visible lists refresh.
    func autoTranslateSettingChanged(isOn: Bool) {
        if !isOn, !manualKeys.isEmpty {
            manualKeys.removeAll()
            persistSoon()
        }
        bumpRevision()
        postContentChange()
    }

    func isTranslating(sourceKey: String, mangaKey: String) -> Bool {
        inFlight.contains(Self.key(sourceKey: sourceKey, mangaKey: mangaKey))
    }

    func displayTitle(sourceKey: String, manga: AidokuRunner.Manga) -> String {
        translatedTitle(sourceKey: sourceKey, mangaKey: manga.key) ?? manga.title
    }

    func setTranslation(_ title: String, sourceKey: String, mangaKey: String) {
        let key = Self.key(sourceKey: sourceKey, mangaKey: mangaKey)
        translations[key] = title
        bumpRevision()
        persistSoon()
        postContentChange(changedKey: key)
    }

    func removeTranslation(sourceKey: String, mangaKey: String) {
        let key = Self.key(sourceKey: sourceKey, mangaKey: mangaKey)
        translations.removeValue(forKey: key)
        manualKeys.remove(key)
        manualTranslationKeys.remove(key)
        bumpRevision()
        persistSoon()
        postContentChange(changedKey: key)
    }

    func clearAll() {
        generation &+= 1
        translations = [:]
        manualKeys = []
        manualTranslationKeys = []
        defaults?.removeObject(forKey: manualTranslationKeysKey)
        inFlight = []
        bumpRevision()
        defaults?.removeObject(forKey: defaultsKey)
        defaults?.removeObject(forKey: manualKeysKey)
        postContentChange()
    }

    @discardableResult
    func beginTranslating(_ key: String) -> UInt64 {
        inFlight.insert(key)
        postChange()
        return generation
    }

    func endTranslating(_ key: String) {
        inFlight.remove(key)
        postChange()
    }

    /// Finish one async translation only if no clear-all happened since
    /// it began. Keeping this check and all writes synchronous prevents an
    /// old completion from removing a newer request's in-flight marker or
    /// restoring either its title or manual visibility mark.
    func completeTranslation(
        _ result: String?,
        originalTitle: String,
        sourceKey: String,
        mangaKey: String,
        generation expectedGeneration: UInt64,
        manual: Bool
    ) {
        guard generation == expectedGeneration else { return }

        let key = Self.key(sourceKey: sourceKey, mangaKey: mangaKey)
        endTranslating(key)
        guard manual || !manualTranslationKeys.contains(key), let result, result != originalTitle else { return }
        setTranslation(result, sourceKey: sourceKey, mangaKey: mangaKey)
        if manual {
            markManual(sourceKey: sourceKey, mangaKey: mangaKey)
        }
    }
}

enum TitleTranslator {
    static func translate(sourceKey: String, manga: AidokuRunner.Manga, force: Bool = false) {
        translateTitle(sourceKey: sourceKey, mangaKey: manga.key, title: manga.title, force: force)
    }

    /// The toggle behind the translate badge buttons: a manga showing
    /// its translation switches back to the original title, and one
    /// showing the original starts translating. A translation that is
    /// stored but currently hidden (the auto-translate switch is off)
    /// is simply shown again — the badge always translates the one
    /// title it sits on, whatever the switch says.
    static func toggle(sourceKey: String, mangaKey: String, originalTitle: String) {
        let store = TitleTranslationStore.shared
        if store.isTranslated(sourceKey: sourceKey, mangaKey: mangaKey) {
            store.removeTranslation(sourceKey: sourceKey, mangaKey: mangaKey)
        } else if store.storedTitle(sourceKey: sourceKey, mangaKey: mangaKey) != nil {
            store.markManual(sourceKey: sourceKey, mangaKey: mangaKey)
        } else {
            translateTitle(sourceKey: sourceKey, mangaKey: mangaKey, title: originalTitle)
        }
    }

    /// Translates an arbitrary short string (an author name, a tag)
    /// through the same engine and settings as title translation. An
    /// engine result identical to the input means it handed the text
    /// straight back, which counts as no translation.
    static func translateName(_ text: String) async -> String? {
        guard !text.isEmpty else { return nil }
        let result = await translateText(text)
        guard let result, result != text else { return nil }
        return result
    }

    static func translateTitle(sourceKey: String, mangaKey: String, title: String, force: Bool = false) {
        let store = TitleTranslationStore.shared
        let key = TitleTranslationStore.key(sourceKey: sourceKey, mangaKey: mangaKey)
        guard !store.inFlight.contains(key) else { return }
        if store.translations[key] != nil {
            guard force else { return }
            // a re-translation keeps the stored translation until the
            // new one actually lands: deleting it first meant a failed
            // or echoed attempt (rate limit, engine down) threw away a
            // perfectly good translation for nothing. finishTranslation
            // overwrites on success and leaves the old one otherwise —
            // the same behavior the name translations already had.
        }
        guard !title.isEmpty else { return }
        let generation = store.beginTranslating(key)
        Task {
            await finishTranslation(
                sourceKey: sourceKey,
                mangaKey: mangaKey,
                title: title,
                store: store,
                generation: generation,
                manual: true
            ) { text in
                let result = await translateText(text)
                if result == nil, !Task.isCancelled,
                   (UserDefaults.standard.string(forKey: TitleTranslationKeys.engine) ?? "system") == "system" {
                    await MainActor.run {
                        guard store.generation == generation else { return }
                        let message = AutoTitleTranslator.looksLikeRomanizedJapanese(text)
                            ? "这个标题使用罗马字日语，苹果系统翻译未能生成完整中文。已有中文副标题会优先使用；否则保留原文，不会转用联网翻译。"
                            : "苹果系统翻译未能生成完整中文。请检查所选原文语言与语言包后重试，本次保留原文。"
                        UIApplication.shared.appDelegate?.presentAlert(title: "标题未能翻译", message: message)
                    }
                }
                return result
            }
        }
    }

    /// The awaitable form of `translateTitle`, for the auto-translate
    /// pump, which needs to know when a translation finished before
    /// starting the next one. The caller is responsible for the
    /// concurrency cap.
    static func translateTitleAwaiting(sourceKey: String, mangaKey: String, title: String) async {
        await translateTitleAwaiting(
            sourceKey: sourceKey,
            mangaKey: mangaKey,
            title: title,
            expectedGeneration: nil,
            store: .shared
        ) { text in
            await translateText(text)
        }
    }

    /// An automatic queue item carries the generation from the wave that
    /// selected it. If clear-all ran while the item waited in a task group,
    /// it must not start as fresh work in the new generation.
    static func translateTitleAwaiting(
        sourceKey: String,
        mangaKey: String,
        title: String,
        expectedGeneration: UInt64?,
        store: TitleTranslationStore,
        translate: @escaping @Sendable (String) async -> String?
    ) async {
        let key = TitleTranslationStore.key(sourceKey: sourceKey, mangaKey: mangaKey)
        let generation = await MainActor.run { () -> UInt64? in
            guard
                !title.isEmpty,
                expectedGeneration == nil || expectedGeneration == store.generation,
                store.translations[key] == nil,
                !store.inFlight.contains(key)
            else {
                return nil
            }
            return store.beginTranslating(key)
        }
        guard let generation else { return }
        await finishTranslation(
            sourceKey: sourceKey,
            mangaKey: mangaKey,
            title: title,
            store: store,
            generation: generation,
            manual: false,
            translate: translate
        )
    }

    /// Shared post-await commit for manual, API, and system translations.
    /// The store validates the captured generation before touching either
    /// the translation, its manual visibility mark, or its in-flight state.
    static func finishTranslation(
        sourceKey: String,
        mangaKey: String,
        title: String,
        store: TitleTranslationStore,
        generation: UInt64,
        manual: Bool,
        translate: @escaping @Sendable (String) async -> String?
    ) async {
        let result = await translate(title)
        await MainActor.run {
            store.completeTranslation(
                result,
                originalTitle: title,
                sourceKey: sourceKey,
                mangaKey: mangaKey,
                generation: generation,
                manual: manual
            )
        }
    }

    fileprivate static func translateText(_ text: String) async -> String? {
        let defaults = UserDefaults.standard
        let engine = defaults.string(forKey: TitleTranslationKeys.engine) ?? "system"
        switch engine {
            case "system":
                if #available(iOS 18.0, *) {
                    return await SystemTitleTranslator.translate(
                        text,
                        id: "manual-\(UUID().uuidString)",
                        allowSharedFallback: true
                    )
                }
                return nil
            case "custom":
                let url = defaults.string(forKey: TitleTranslationKeys.customBaseUrl) ?? ""
                let apiKey = defaults.string(forKey: TitleTranslationKeys.customApiKey) ?? ""
                let model = defaults.string(forKey: TitleTranslationKeys.customModel) ?? ""
                guard !url.isEmpty, !model.isEmpty else { return nil }
                return await chatCompletion(url: url, apiKey: apiKey.isEmpty ? nil : apiKey, model: model, text: text)
            default: // keyless
                guard engine == "keyless" else { return nil }
                let service = defaults.string(forKey: TitleTranslationKeys.keylessService) ?? "index"
                switch service {
                    case "kilo":
                        return await chatCompletion(
                            url: "https://api.kilo.ai/api/gateway/chat/completions",
                            apiKey: nil,
                            model: "nvidia/nemotron-3.5-super-vl:free",
                            text: text
                        )
                    case "horde":
                        return await chatCompletion(
                            url: "https://oai.aihorde.net/v1/chat/completions",
                            apiKey: "0000000000",
                            model: "Orion-26B-A4B-v1.1",
                            text: text
                        )
                    default: // index
                        return await chatCompletion(
                            url: "https://index-translate.bilibili.com/v1/chat/completions",
                            apiKey: "index",
                            model: "Index-Translate-35B-A3B",
                            text: text,
                            extraBody: ["enable_thinking": false]
                        )
                }
        }
    }

    /// One OpenAI-compatible chat completion that returns just the
    /// translated title. Refusals and empty answers don't count.
    private static func chatCompletion(
        url: String,
        apiKey: String?,
        model: String,
        text: String,
        extraBody: [String: Any] = [:]
    ) async -> String? {
        guard let endpoint = URL(string: url) else { return nil }
        var request = URLRequest(url: endpoint)
        request.httpMethod = "POST"
        request.timeoutInterval = 120
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        if let apiKey {
            request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        }
        var body: [String: Any] = [
            "model": model,
            "temperature": 0,
            "messages": [
                [
                    "role": "system",
                    "content": "你是一名漫画标题翻译。标题可能混有日语、韩语、英语和繁体中文；逐段判断并翻译这些语言，统一译成简体中文。保留标题中的其他语言、专有名词、数字、标点和原有顺序。只输出译文，不要解释或加引号。"
                ],
                ["role": "user", "content": text]
            ]
        ]
        for (key, value) in extraBody {
            body[key] = value
        }
        request.httpBody = try? JSONSerialization.data(withJSONObject: body)
        guard
            let (data, response) = try? await URLSession.shared.data(for: request),
            (response as? HTTPURLResponse)?.statusCode == 200,
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let choices = json["choices"] as? [[String: Any]],
            let message = choices.first?["message"] as? [String: Any],
            let content = message["content"] as? String
        else {
            return nil
        }
        let result = content.trimmingCharacters(in: .whitespacesAndNewlines)
        let refusalPrefixes = [
            "抱歉，我无法翻译",
            "抱歉，我不能翻译",
            "无法翻译该标题",
            "I cannot translate",
            "I can't translate",
            "As an AI"
        ]
        guard !result.isEmpty, !refusalPrefixes.contains(where: {
            result.range(of: $0, options: [.anchored, .caseInsensitive]) != nil
        }) else {
            return nil
        }
        return result
    }
}

/// Bridge to the system translation framework, which can only run
/// inside a SwiftUI translation task. Requests queue up here; a
/// `SystemTranslationHost` view mounted on the page drains the queue
/// with the session the framework hands it.
// A timed-out Apple call may ignore cancellation. Allow one replacement,
// then fail fast until one of the two outstanding calls actually exits.
@MainActor
private final class TranslationRunnerGate {
    private var current: UUID?
    private var retired = Set<UUID>()
    var running: Bool { current != nil }
    var blocked: Bool { retired.count >= 2 }

    func start() -> UUID? {
        guard !running, !blocked else { return nil }
        let token = UUID()
        current = token
        return token
    }

    func retire() {
        if let current { retired.insert(current) }
        current = nil
    }

    func finish(_ token: UUID) -> Bool {
        if retired.remove(token) != nil { return false }
        guard current == token else { return false }
        current = nil
        return true
    }
}

@available(iOS 18.0, *)
@MainActor
final class SystemTranslationBridge: ObservableObject {
    static let shared = SystemTranslationBridge()

    typealias SourceLanguageProvider = @MainActor () -> Locale.Language?
    private let sourceLanguageProvider: SourceLanguageProvider

    init(sourceLanguageProvider: @escaping SourceLanguageProvider = { SystemTranslationBridge.configuredSourceLanguage() }) {
        self.sourceLanguageProvider = sourceLanguageProvider
    }

    @Published var configuration: TranslationSession.Configuration?

    private struct QueuedRequest {
        let id: UUID
        let text: String
    }

    private var pending: [QueuedRequest] = []
    private var continuations: [UUID: CheckedContinuation<String?, Never>] = [:]
    private var pendingRequestWaiters: [(minimumCount: Int, continuation: CheckedContinuation<Void, Never>)] = []
    private let runners = TranslationRunnerGate()
    private var activeID: UUID?
    private var configurationGeneration: UInt64 = 0

    /// The source language picked on the translation settings page.
    /// `nil` means the framework auto-detects — which asks the user to
    /// pick a language whenever detection fails, so a pinned language
    /// is what stops the repeated prompts.
    static func configuredSourceLanguage() -> Locale.Language? {
        guard let code = AutoTitleTranslator.configuredSourceCode() else { return nil }
        return Locale.Language(identifier: code)
    }

    /// The source language the live configuration was created with.
    /// The configuration used to be created once and only ever
    /// invalidated afterwards, so changing the source-language
    /// setting silently kept the old language until the app
    /// relaunched; recreating it when the setting's value differs
    /// makes the change take effect on the next translation.
    private var configurationSource: Locale.Language?
    private var configurationCreated = false

    /// Number of requests currently waiting to be consumed by the host
    /// session. Internal visibility keeps queue invariants testable without
    /// exposing the continuations themselves.
    var pendingRequestCount: Int { pending.count }
    var currentConfigurationGeneration: UInt64 { configurationGeneration }

    func waitUntilPendingRequestCount(_ count: Int) async {
        guard pending.count < count else { return }
        await withCheckedContinuation { continuation in
            pendingRequestWaiters.append((minimumCount: count, continuation: continuation))
        }
    }

    func translate(_ text: String, deadline: DispatchTime = .now() + 45) async -> String? {
        guard !Task.isCancelled, DispatchTime.now() < deadline,
              !runners.blocked, continuations.count < 12 else { return nil }
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else {
                    continuation.resume(returning: nil)
                    return
                }
                DispatchQueue.main.asyncAfter(deadline: deadline) { [weak self] in
                    self?.cancelRequest(id: id)
                }
                pending.append(QueuedRequest(id: id, text: text))
                continuations[id] = continuation
                resumePendingRequestWaiters()
                let wantedSource = sourceLanguageProvider()
                if !configurationCreated || wantedSource != configurationSource {
                    configurationCreated = true
                    configurationSource = wantedSource
                    configurationGeneration &+= 1
                    configuration = TranslationSession.Configuration(
                        source: wantedSource,
                        target: Locale.Language(identifier: "zh-Hans")
                    )
                } else if !runners.running {
                    // Wake the idle session so it picks the item up. While
                    // a session is active, its loop consumes new requests.
                    configuration?.invalidate()
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in
                self?.cancelRequest(id: id)
            }
        }
    }

    func run(session: TranslationSession, configurationGeneration generation: UInt64) async {
        await run(configurationGeneration: generation) { text in
            try await session.translate(text).targetText
        }
    }

    /// Injectable runner for deterministic queue and cancellation tests.
    func run(translate: @escaping (String) async throws -> String) async {
        let generation = configurationGeneration
        await run(configurationGeneration: generation, translate: translate)
    }

    func run(
        configurationGeneration generation: UInt64,
        translate: @escaping (String) async throws -> String
    ) async {
        // A host's closure may reach the actor after its configuration was replaced.
        guard generation == configurationGeneration, let token = runners.start() else { return }
        defer { finishRun(token, generation: generation) }
        func finishRun(_ token: UUID, generation: UInt64) {
            guard runners.finish(token) else { return }
            if generation != configurationGeneration {
                // A replacement-language host may have arrived while the
                // old runner was unwinding. Re-wake it after releasing the
                // single-runner gate.
                configuration?.invalidate()
            } else if Task.isCancelled {
                // The host disappeared without a language change; do not
                // leave callers suspended forever waiting for a session.
                failPendingRequests()
            }
        }
        while
            !pending.isEmpty,
            !Task.isCancelled,
            generation == configurationGeneration
        {
            let request = pending.removeFirst()
            activeID = request.id
            let result: String?
            do {
                result = try await translate(request.text)
            } catch {
                result = nil
            }
            guard activeID == request.id else { return }
            activeID = nil
            continuations.removeValue(forKey: request.id)?.resume(
                returning: Task.isCancelled || generation != configurationGeneration ? nil : result
            )
        }
    }

    private func resumePendingRequestWaiters() {
        var remaining: [(minimumCount: Int, continuation: CheckedContinuation<Void, Never>)] = []
        for waiter in pendingRequestWaiters {
            if pending.count >= waiter.minimumCount {
                waiter.continuation.resume()
            } else {
                remaining.append(waiter)
            }
        }
        pendingRequestWaiters = remaining
    }

    private func cancelRequest(id: UUID) {
        pending.removeAll { $0.id == id }
        continuations.removeValue(forKey: id)?.resume(returning: nil)
        guard activeID == id else { return }
        activeID = nil
        runners.retire()
        configurationGeneration &+= 1
        if runners.blocked { failPendingRequests() }
        configuration?.invalidate()
    }

    private func failPendingRequests() {
        pending.removeAll()
        let waiting = Array(continuations.values)
        continuations.removeAll()
        for continuation in waiting {
            continuation.resume(returning: nil)
        }
    }
}

/// Zero-size host for the system translation session. Mounted by the
/// home component views so a session is alive wherever the translate
/// menu can be used.
@available(iOS 18.0, *)
@MainActor
struct SystemTranslationHost: View {
    @ObservedObject private var bridge = SystemTranslationBridge.shared

    var body: some View {
        let configuration = bridge.configuration
        let generation = bridge.currentConfigurationGeneration
        Color.clear
            .frame(width: 0, height: 0)
            .translationTask(configuration) { session in
                await bridge.run(session: session, configurationGeneration: generation)
            }
    }
}

/// One batch bridge per pinned source language, for automatic title
/// translation. Unlike the manual bridge (one shared session whose
/// source the framework auto-detects), each of these sessions has its
/// language fixed up front, so nothing ever prompts the user, and
/// queued titles are submitted to the framework as one batch instead
/// of one at a time.
@available(iOS 18.0, *)
@MainActor
final class SystemBatchTranslationBridge: ObservableObject {
    private struct Request {
        let id: String
        let text: String
        let continuation: CheckedContinuation<String?, Never>
    }

    let sourceLanguage: Locale.Language
    @Published var configuration: TranslationSession.Configuration?
    private var pending: [Request] = []
    private var active: [String: Request] = [:]
    private let runners = TranslationRunnerGate()
    private var epoch: UInt64 = 0

    init(sourceLanguage: Locale.Language) {
        self.sourceLanguage = sourceLanguage
    }

    func translate(id: String, text: String, deadline: DispatchTime) async -> String? {
        guard !Task.isCancelled, !runners.blocked, pending.count + active.count < 12,
              deadline > DispatchTime.now() else { return nil }
        let token = id + UUID().uuidString
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                pending.append(Request(id: token, text: text, continuation: continuation))
                if !runners.running, pending.count == 1 { wake() }
                DispatchQueue.main.asyncAfter(deadline: deadline) { [weak self] in
                    self?.expire(token)
                }
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.expire(token) }
        }
    }

    private func wake() {
        if configuration == nil {
            configuration = TranslationSession.Configuration(
                source: sourceLanguage, target: Locale.Language(identifier: "zh-Hans")
            )
        } else {
            configuration?.invalidate()
        }
    }

    // Resume callers independently of the framework's cancellation behavior.
    // Retire the entire batch only when its last live caller expires.
    private func expire(_ token: String) {
        if let index = pending.firstIndex(where: { $0.id == token }) {
            pending.remove(at: index).continuation.resume(returning: nil)
        } else if let request = active.removeValue(forKey: token) {
            request.continuation.resume(returning: nil)
            if active.isEmpty {
                epoch &+= 1
                runners.retire()
                if runners.blocked {
                    for item in pending { item.continuation.resume(returning: nil) }
                    pending.removeAll()
                }
                configuration?.invalidate()
            }
        }
    }

    func run(session: TranslationSession) async {
        guard let token = runners.start() else { return }
        let generation = epoch
        defer {
            if runners.finish(token), !pending.isEmpty { wake() }
        }
        while !pending.isEmpty, !Task.isCancelled {
            let requests = pending.map { TranslationSession.Request(sourceText: $0.text, clientIdentifier: $0.id) }
            for item in pending { active[item.id] = item }
            pending.removeAll()
            let responses = try? await session.translations(from: requests)
            guard generation == epoch else { return }
            if let responses, !Task.isCancelled {
                for response in responses {
                    guard let token = response.clientIdentifier else { continue }
                    active.removeValue(forKey: token)?.continuation.resume(returning: response.targetText)
                }
            }
            for request in active.values { request.continuation.resume(returning: nil) }
            active.removeAll()
        }
    }
}

@available(iOS 18.0, *)
@MainActor
enum SystemBatchTranslation {
    static let japanese = SystemBatchTranslationBridge(sourceLanguage: Locale.Language(identifier: "ja"))
    static let english = SystemBatchTranslationBridge(sourceLanguage: Locale.Language(identifier: "en"))
    static let korean = SystemBatchTranslationBridge(sourceLanguage: Locale.Language(identifier: "ko"))
    static let traditionalChinese = SystemBatchTranslationBridge(sourceLanguage: Locale.Language(identifier: "zh-Hant"))
    static let indonesian = SystemBatchTranslationBridge(sourceLanguage: Locale.Language(identifier: "id"))

    static func bridge(for code: String) -> SystemBatchTranslationBridge? {
        switch code {
            case "ja":
                return japanese
            case "en":
                return english
            case "ko":
                return korean
            case "zh-Hant":
                return traditionalChinese
            case "id":
                return indonesian
            default:
                return nil
        }
    }
}

/// System translation splits the title body into recognized language runs
/// and sends each run through its matching session; Traditional Chinese is
/// converted locally when possible. Leading and trailing credits in brackets
/// stay outside the translated body.
@available(iOS 18.0, *)
enum SystemTitleTranslator {
    static func translate(_ text: String, id: String, allowSharedFallback: Bool) async -> String? {
        guard !Task.isCancelled else { return nil }
        let originalBody = AutoTitleTranslator.titleBody(for: text)
        let titleWithChineseLabels = AutoTitleTranslator.translatingKnownEditionLabels(in: text)
        // A supplied Chinese alternative is a title, not another sentence to
        // translate. Prefer it before asking the system to identify romaji.
        if let chinese = AutoTitleTranslator.preferredChineseBody(in: titleWithChineseLabels) {
            return AutoTitleTranslator.replacingBody(in: titleWithChineseLabels, with: chinese)
        }
        let body = AutoTitleTranslator.titleBody(for: titleWithChineseLabels)
        if body != originalBody, valid(body, for: originalBody) {
            return AutoTitleTranslator.replacingBody(in: titleWithChineseLabels, with: body)
        }
        let deadline = DispatchTime.now() + 45
        let detectedSegments = AutoTitleTranslator.languageSegments(for: body)
        let segments = detectedSegments.map { segment in
            guard segment.language == nil,
                  AutoTitleTranslator.containsLatinLetters(segment.text),
                  let override = AutoTitleTranslator.configuredSourceCode() else { return segment }
            return AutoTitleTranslator.LanguageSegment(language: override, text: segment.text)
        }
        var output = ""
        var retried = false
        var changed = false
        func translatedBody() async -> String? {
            for (index, segment) in segments.enumerated() {
                guard !Task.isCancelled, DispatchTime.now() < deadline else { return nil }
                guard let code = segment.language else {
                    output += segment.text
                    continue
                }
                if code == "zh-Hant" {
                    let simplified = simplify(segment.text)
                    output += simplified
                    changed = changed || simplified != segment.text
                    continue
                }
                let original = segment.text.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !original.isEmpty, let range = segment.text.range(of: original),
                      let bridge = await SystemBatchTranslation.bridge(for: code) else { return nil }
                let requestID = "\(id)-\(index)"
                var result = await bridge.translate(id: requestID, text: original, deadline: deadline)
                if !valid(result, for: original), !retried, !Task.isCancelled, DispatchTime.now() < deadline {
                    retried = true
                    try? await Task.sleep(nanoseconds: 350_000_000)
                    guard !Task.isCancelled, DispatchTime.now() < deadline else { return nil }
                    result = await bridge.translate(id: requestID, text: original, deadline: deadline)
                }
                guard let result, valid(result, for: original) else { return nil }
                let simplified = simplify(result.trimmingCharacters(in: .whitespacesAndNewlines))
                output += segment.text.replacingCharacters(in: range, with: simplified)
                changed = changed || simplified != original
            }
            if changed, !Task.isCancelled, DispatchTime.now() < deadline, valid(output, for: body) {
                return output
            }
            return nil
        }
        if let translated = await translatedBody() {
            return AutoTitleTranslator.replacingBody(in: titleWithChineseLabels, with: translated)
        }
        // Only an explicit manual request may open the system language picker.
        if allowSharedFallback, !Task.isCancelled, DispatchTime.now() < deadline,
           !AutoTitleTranslator.looksLikeRomanizedJapanese(body),
           let whole = await SystemTranslationBridge.shared.translate(body, deadline: deadline), valid(whole, for: body) {
            return AutoTitleTranslator.replacingBody(in: titleWithChineseLabels, with: simplify(whole))
        }
        return nil
    }

    private static func simplify(_ text: String) -> String {
        text.applyingTransform(StringTransform("Traditional-Simplified"), reverse: false) ?? text
    }

    static func valid(_ result: String?, for original: String) -> Bool {
        guard let text = result?.trimmingCharacters(in: .whitespacesAndNewlines),
              AutoTitleTranslator.containsHan(text), !AutoTitleTranslator.containsKanaOrHangul(text)
        else { return false }
        guard !AutoTitleTranslator.hasUntranslatedLatin(text) else { return false }
        func normalized(_ value: String) -> String {
            value.folding(options: [.widthInsensitive, .caseInsensitive], locale: nil)
                .filter { $0.isLetter || $0.isNumber }
        }
        return normalized(text) != normalized(original)
    }
}

@available(iOS 18.0, *)
struct SystemBatchTranslationHost: View {
    @ObservedObject var bridge: SystemBatchTranslationBridge

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .translationTask(bridge.configuration) { session in
                await bridge.run(session: session)
            }
    }
}

/// The four batch hosts, mounted once at the app root next to the
/// manual host so auto-translation works from anywhere.
@available(iOS 18.0, *)
struct SystemBatchTranslationHosts: View {
    var body: some View {
        ZStack {
            SystemBatchTranslationHost(bridge: SystemBatchTranslation.japanese)
            SystemBatchTranslationHost(bridge: SystemBatchTranslation.english)
            SystemBatchTranslationHost(bridge: SystemBatchTranslation.korean)
            SystemBatchTranslationHost(bridge: SystemBatchTranslation.traditionalChinese)
            SystemBatchTranslationHost(bridge: SystemBatchTranslation.indonesian)
        }
    }
}

/// Which language packs the settings page has asked the system to
/// download and hasn't heard back about yet. The system gives no
/// progress and no completion callback of its own — the only signals
/// are `prepareTranslation()` returning and the availability status
/// flipping to installed — so without this the download row sat on
/// "下载" looking dead for the whole download. The bridges that drive
/// the downloads are iOS 18 types; this small store is not, so the
/// settings list can show the downloading state wherever it runs.
final class LanguageDownloadState: ObservableObject {
    static let shared = LanguageDownloadState()

    @Published private(set) var downloading: Set<String> = []

    func begin(_ code: String) {
        downloading.insert(code)
    }

    func end(_ code: String) {
        downloading.remove(code)
    }
}

/// Drives one language-pack download from the settings page: setting
/// the configuration starts a session whose only job is
/// `prepareTranslation()`, which is what makes the system show its
/// download prompt. One bridge per language so configurations never
/// have to switch languages mid-flight.
@available(iOS 18.0, *)
final class LanguageDownloadBridge: ObservableObject {
    let sourceCode: String

    @Published var configuration: TranslationSession.Configuration?
    @Published private(set) var finishedTick = 0

    init(sourceCode: String) {
        self.sourceCode = sourceCode
    }

    func download() {
        LanguageDownloadState.shared.begin(sourceCode)
        let config = TranslationSession.Configuration(
            source: Locale.Language(identifier: sourceCode),
            target: Locale.Language(identifier: "zh-Hans")
        )
        if configuration == nil {
            configuration = config
        } else {
            configuration = config
            configuration?.invalidate()
        }
    }

    func run(session: TranslationSession) async {
        try? await session.prepareTranslation()
        LanguageDownloadState.shared.end(sourceCode)
        configuration = nil
        finishedTick += 1
        NotificationCenter.default.post(
            name: TitleTranslationStore.languageDownloadFinishedNotification,
            object: nil
        )
    }
}

@available(iOS 18.0, *)
enum LanguageDownloads {
    static let japanese = LanguageDownloadBridge(sourceCode: "ja")
    static let english = LanguageDownloadBridge(sourceCode: "en")
    static let korean = LanguageDownloadBridge(sourceCode: "ko")
    static let traditionalChinese = LanguageDownloadBridge(sourceCode: "zh-Hant")
    static let indonesian = LanguageDownloadBridge(sourceCode: "id")

    static func bridge(for code: String) -> LanguageDownloadBridge? {
        switch code {
            case "ja":
                return japanese
            case "en":
                return english
            case "ko":
                return korean
            case "zh-Hant":
                return traditionalChinese
            case "id":
                return indonesian
            default:
                return nil
        }
    }
}

@available(iOS 18.0, *)
struct LanguageDownloadHost: View {
    @ObservedObject var bridge: LanguageDownloadBridge

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .translationTask(bridge.configuration) { session in
                await bridge.run(session: session)
            }
    }
}

@available(iOS 18.0, *)
struct LanguageDownloadHosts: View {
    var body: some View {
        ZStack {
            LanguageDownloadHost(bridge: LanguageDownloads.japanese)
            LanguageDownloadHost(bridge: LanguageDownloads.english)
            LanguageDownloadHost(bridge: LanguageDownloads.korean)
            LanguageDownloadHost(bridge: LanguageDownloads.traditionalChinese)
            LanguageDownloadHost(bridge: LanguageDownloads.indonesian)
        }
    }
}

/// Automatic title translation, fed by the home components when the
/// setting is on. Titles are classified by their body (see
/// `classifyLanguage`) and routed to that language's session. Unsupported
/// or ambiguous titles are left unchanged, while failed attempts become
/// eligible for retry when their page is enqueued again.
enum AutoTitleTranslator {
    private struct Item {
        let sourceKey: String
        let mangaKey: String
        let title: String
        let generation: UInt64
        let system: Bool
        var key: String { TitleTranslationStore.key(sourceKey: sourceKey, mangaKey: mangaKey) }
    }

    @MainActor private static var pending: [Item] = []
    @MainActor private static var running = 0
    @MainActor private static var cooldownGeneration: UInt64 = 0
    @MainActor private static var cooldown: [String: Date] = [:]
    private static let maxPending = 96

    @MainActor
    static func enqueue(sourceKey: String, entries: [(mangaKey: String, title: String)], prioritize: Bool = false) {
        let store = TitleTranslationStore.shared
        guard store.isAutoTranslateEnabled(sourceKey: sourceKey) else { return }
        let system = (UserDefaults.standard.string(forKey: TitleTranslationKeys.engine) ?? "system") == "system"
        if cooldownGeneration != store.generation {
            cooldown.removeAll()
            cooldownGeneration = store.generation
        }
        let now = Date()
        pending.removeAll { $0.generation != store.generation || $0.system != system }
        var keys = Set(pending.map(\.key))
        var promoted: [Item] = []
        for entry in entries {
            if (prioritize ? promoted.count : pending.count) >= maxPending { break }
            let key = TitleTranslationStore.key(sourceKey: sourceKey, mangaKey: entry.mangaKey)
            guard !entry.title.isEmpty, !store.inFlight.contains(key),
                  (cooldown[key] ?? .distantPast) <= now else { continue }
            if let saved = store.translations[key] {
                guard system, !store.manualTranslationKeys.contains(key) else { continue }
                let body = titleBody(for: saved)
                guard !containsHan(body) || containsKanaOrHangul(body) || hasUntranslatedLatin(body)
                        || preferredChineseBody(in: saved) != nil else { continue }
            }
            if !keys.insert(key).inserted {
                guard prioritize, let index = pending.firstIndex(where: { $0.key == key }) else { continue }
                pending.remove(at: index)
            }
            let item = Item(sourceKey: sourceKey, mangaKey: entry.mangaKey, title: entry.title,
                            generation: store.generation, system: system)
            if prioritize { promoted.append(item) } else { pending.append(item) }
        }
        if !promoted.isEmpty {
            pending = Array((promoted + pending).prefix(maxPending))
        }
        pump()
    }

    @MainActor
    private static func pump() {
        let store = TitleTranslationStore.shared
        while running < 3, !pending.isEmpty {
            let item = pending.removeFirst()
            let key = item.key
            guard item.generation == store.generation, !store.inFlight.contains(key),
                  store.translations[key] == nil || !store.manualTranslationKeys.contains(key),
                  store.isAutoTranslateEnabled(sourceKey: item.sourceKey),
                  item.system == ((UserDefaults.standard.string(forKey: TitleTranslationKeys.engine) ?? "system") == "system")
            else { continue }
            running += 1
            store.beginTranslating(key)
            Task { @MainActor in
                let result: String?
                if item.system {
                    if #available(iOS 18.0, *) {
                        result = await SystemTitleTranslator.translate(item.title, id: key, allowSharedFallback: false)
                    } else { result = nil }
                } else {
                    result = await TitleTranslator.translateText(item.title)
                }
                if item.generation == store.generation {
                    if result == nil || result == item.title {
                        if cooldown.count >= 512 { cooldown.removeAll() }
                        cooldown[key] = Date().addingTimeInterval(120)
                    }
                    let enabled = store.isAutoTranslateEnabled(sourceKey: item.sourceKey)
                        && item.system == ((UserDefaults.standard.string(forKey: TitleTranslationKeys.engine) ?? "system") == "system")
                    store.completeTranslation(enabled ? result : nil, originalTitle: item.title,
                                              sourceKey: item.sourceKey, mangaKey: item.mangaKey,
                                              generation: item.generation, manual: false)
                }
                running -= 1
                pump()
            }
        }
    }

    @available(iOS 18.0, *)
    @MainActor
    static func translateSystemWave(
        _ wave: [(sourceKey: String, mangaKey: String, title: String)],
        store: TitleTranslationStore,
        generation: UInt64
    ) async {
        await translateSystemWave(wave, store: store, generation: generation) { item in
            let key = TitleTranslationStore.key(sourceKey: item.sourceKey, mangaKey: item.mangaKey)
            return await SystemTitleTranslator.translate(item.title, id: key, allowSharedFallback: false)
        }
    }

    @available(iOS 18.0, *)
    @MainActor
    static func translateSystemWave(
        _ wave: [(sourceKey: String, mangaKey: String, title: String)],
        store: TitleTranslationStore,
        generation: UInt64,
        translate: @escaping @Sendable ((sourceKey: String, mangaKey: String, title: String)) async -> String?
    ) async {
        guard store.generation == generation else { return }
        for item in wave {
            store.beginTranslating(TitleTranslationStore.key(sourceKey: item.sourceKey, mangaKey: item.mangaKey))
        }
        await withTaskGroup(of: Void.self) { group in
            for item in wave {
                group.addTask {
                    await TitleTranslator.finishTranslation(
                        sourceKey: item.sourceKey,
                        mangaKey: item.mangaKey,
                        title: item.title,
                        store: store,
                        generation: generation,
                        manual: false
                    ) { _ in
                        await translate(item)
                    }
                }
            }
        }
    }

    static func titleBody(for title: String) -> String {
        let range = titleBodyRange(in: title)
        return String(title[range])
    }

    /// Recognize a supplied Chinese alternative without treating a [Chinese]
    /// edition tag as evidence that the preceding romanized title is Chinese.
    static func preferredChineseBody(in title: String) -> String? {
        let body = titleBody(for: title)
        let alternatives = body.split(whereSeparator: { $0 == "|" || $0 == "｜" })
        guard alternatives.count > 1 else { return nil }
        for alternative in alternatives.dropFirst().reversed() {
            let candidate = alternative.trimmingCharacters(in: .whitespacesAndNewlines)
            let prose = withoutTitleAnnotations(candidate)
            guard prose.filter({ containsHan(String($0)) }).count >= 2,
                  !containsKanaOrHangul(prose), !hasUntranslatedLatin(prose) else { continue }
            return candidate.applyingTransform(StringTransform("Traditional-Simplified"), reverse: false) ?? candidate
        }
        return nil
    }

    private static func withoutTitleAnnotations(_ text: String) -> String {
        text.replacingOccurrences(of: #"\([^()]*\)|（[^（）]*）|\[[^\[\]]*\]|【[^【】]*】"#,
                                  with: " ", options: .regularExpression)
    }

    /// Normalize common edition labels that sit outside the title body and
    /// therefore would otherwise be preserved untranslated.
    static func translatingKnownEditionLabels(in title: String) -> String {
        var result = title
            .replacingOccurrences(of: "[Digital]", with: "[数字版]", options: .caseInsensitive)
            .replacingOccurrences(of: "【Digital】", with: "【数字版】", options: .caseInsensitive)
            .replacingOccurrences(of: "[Chinese]", with: "[中文版]", options: .caseInsensitive)
            .replacingOccurrences(of: "【Chinese】", with: "【中文版】", options: .caseInsensitive)
        result = result.replacingOccurrences(of: #"\bGoumon\b"#, with: "拷问", options: [.regularExpression, .caseInsensitive])
        result = result.replacingOccurrences(of: #"\bVibes\b"#, with: "氛围", options: [.regularExpression, .caseInsensitive])
        return result
    }

    /// These particles and title words distinguish romaji from English. Do not
    /// trust NaturalLanguage's Latin-script guess when Japanese markers exist.
    static func looksLikeRomanizedJapanese(_ text: String) -> Bool {
        let prose = withoutTitleAnnotations(text)
        let words = prose.lowercased().split { !$0.isASCII || !$0.isLetter }.map(String.init)
        let japaneseTitleWords: Set<String> = [
            "kotowarenai", "wakiase", "enbun", "hokyuu", "wakazuma",
            "goumon", "osananajimi", "tenshi", "shiyou", "kusshita", "ochiru", "tabigarasu"
        ]
        if words.contains(where: { japaneseTitleWords.contains($0) }) { return true }
        guard words.count >= 3 else { return false }
        let distinctive: Set<String> = ["wa", "ga", "wo", "desu", "shita", "shitara", "shite", "suru"]
        let particles: Set<String> = ["no", "ni", "na", "de", "to", "mo", "o"]
        let strong = words.filter { distinctive.contains($0) }.count
        let english: Set<String> = ["the", "this", "that", "with", "from", "your", "my", "our", "and", "for", "of", "is", "are", "was", "were", "it", "when", "what", "who", "how", "why", "can", "will"]
        if strong == 0, words.contains(where: { english.contains($0) }) { return false }
        let weak = words.filter { particles.contains($0) }.count
        return strong > 0 && weak > 0 || weak >= 2 || (words.contains("no") && words.contains("boku"))
    }

    static func containsLatinLetters(_ text: String) -> Bool {
        text.unicodeScalars.contains { scalar in
            (0x41...0x5A).contains(scalar.value)
                || (0x61...0x7A).contains(scalar.value)
                || (0xC0...0x24F).contains(scalar.value)
        }
    }

    static func hasUntranslatedLatin(_ text: String) -> Bool {
        let words = withoutTitleAnnotations(text).split { character in
            !character.unicodeScalars.contains { scalar in
                (0x41...0x5A).contains(scalar.value) || (0x61...0x7A).contains(scalar.value)
                    || (0xC0...0x24F).contains(scalar.value)
            }
        }
        let abbreviations: Set<String> = ["AI", "VR", "AR", "MR", "RPG", "BL", "GL", "OVA", "DNA", "CPU", "GPS", "IT", "TV", "DJ", "CG", "ID", "SNS"]
        return words.contains { !abbreviations.contains(String($0)) }
    }

    private static func titleBodyRange(in title: String) -> Range<String.Index> {
        var start = title.startIndex
        var end = title.endIndex

        while start < end {
            while start < end, title[start].isWhitespace {
                start = title.index(after: start)
            }
            guard start < end else { break }
            if title[start] == "(" || title[start] == "（" {
                let closeCharacter: Character = title[start] == "(" ? ")" : "）"
                if let close = title[start..<end].firstIndex(of: closeCharacter) {
                    let event = String(title[title.index(after: start)..<close])
                    if event.range(of: #"^(?:C\d{2,3}|FF\d+|COMITIA\d+|COMIC1(?:☆|\*)?\d+)$"#,
                                   options: [.regularExpression, .caseInsensitive]) != nil {
                        start = title.index(after: close)
                        continue
                    }
                }
            }
            guard let close = matchingClose(in: title, openingAt: start), close < end else { break }
            start = title.index(after: close)
        }

        while start < end {
            while end > start, title[title.index(before: end)].isWhitespace {
                end = title.index(before: end)
            }
            guard end > start, let open = matchingOpen(in: title, closingBefore: end), open >= start else { break }
            end = open
        }

        while start < end, title[start].isWhitespace {
            start = title.index(after: start)
        }
        while end > start, title[title.index(before: end)].isWhitespace {
            end = title.index(before: end)
        }
        return start < end ? start..<end : title.startIndex..<title.endIndex
    }

    private static func matchingClose(in title: String, openingAt opening: String.Index) -> String.Index? {
        let first = title[opening]
        guard first == "[" || first == "【" else { return nil }
        var stack: [Character] = []
        var index = opening
        while index < title.endIndex {
            let character = title[index]
            if character == "[" {
                stack.append("]")
            } else if character == "【" {
                stack.append("】")
            } else if character == "]" || character == "】" {
                guard stack.last == character else { return nil }
                stack.removeLast()
                if stack.isEmpty { return index }
            }
            index = title.index(after: index)
        }
        return nil
    }

    private static func matchingOpen(in title: String, closingBefore end: String.Index) -> String.Index? {
        guard end > title.startIndex else { return nil }
        let closing = title[title.index(before: end)]
        guard closing == "]" || closing == "】" else { return nil }
        let expectedOpening: Character = closing == "]" ? "[" : "【"
        var depth = 0
        var index = end
        while index > title.startIndex {
            index = title.index(before: index)
            let character = title[index]
            if character == closing {
                depth += 1
            } else if character == expectedOpening {
                depth -= 1
                if depth == 0 { return index }
            }
        }
        return nil
    }

    /// Replace the saved body range directly; searching for a body after
    /// deleting interior tags could fail even when translation succeeded.
    static func replacingBody(in title: String, with translatedBody: String) -> String {
        let range = titleBodyRange(in: title)
        return title.replacingCharacters(in: range, with: translatedBody)
    }

    /// A manually selected source language is an override. Language
    /// recognition is used when the source-language setting is automatic.
    static func configuredSourceCode() -> String? {
        guard let code = UserDefaults.standard.string(forKey: TitleTranslationKeys.sourceLanguage) else {
            return nil
        }
        switch code {
            case "ja", "en", "ko", "zh-Hant", "id":
                return code
            default:
                return nil
        }
    }

    struct LanguageSegment {
        let language: String?
        var text: String
    }

    private enum CharacterScript: Equatable {
        case japanese
        case korean
        case han
        case latin
        case other
        case neutral
    }

    /// Only directly adjoining kana or Hangul provide context for a Han run.
    /// A separate subtitle may use a different language from the main title.
    static func languageSegments(for title: String) -> [LanguageSegment] {
        let characters = Array(title)
        var runs: [(script: CharacterScript, text: String)] = []
        for character in characters {
            let script = characterScript(character)
            if script == .neutral, let last = runs.indices.last {
                runs[last].text.append(character)
            } else if let last = runs.indices.last, runs[last].script == script {
                runs[last].text.append(character)
            } else {
                runs.append((script, String(character)))
            }
        }

        var result: [LanguageSegment] = []
        var leadingNeutral = ""
        for (index, run) in runs.enumerated() {
            let language: String?
            switch run.script {
                case .japanese:
                    language = "ja"
                case .korean:
                    language = "ko"
                case .han:
                    let previous = index > 0 ? runs[index - 1] : nil
                    let next = index + 1 < runs.count ? runs[index + 1] : nil
                    let left = previous?.text.last.map { characterScript($0) }
                    let right = run.text.last.map { characterScript($0) } == .han ? next?.script : nil
                    if left == .japanese || right == .japanese {
                        language = "ja"
                    } else if left == .korean || right == .korean {
                        language = "ko"
                    } else if let detected = classifyLanguage(for: run.text), detected != "en" {
                        language = detected
                    } else if
                        let converted = run.text.applyingTransform(StringTransform("Traditional-Simplified"), reverse: false),
                        converted != run.text
                    {
                        language = "zh-Hant"
                    } else {
                        language = nil
                    }
                case .latin:
                    let detected = classifyLanguage(for: run.text)
                    if looksLikeRomanizedJapanese(run.text) {
                        language = "ja"
                    } else {
                        language = detected == "en" || hasEnglishPhrase(run.text) ? "en" : nil
                    }
                case .other, .neutral:
                    language = nil
            }

            guard let language else {
                if run.script == .neutral {
                    if result.isEmpty {
                        leadingNeutral += run.text
                    } else {
                        result[result.count - 1].text += run.text
                    }
                } else {
                    if !leadingNeutral.isEmpty {
                        result.append(LanguageSegment(language: nil, text: leadingNeutral))
                        leadingNeutral = ""
                    }
                    result.append(LanguageSegment(language: nil, text: run.text))
                }
                continue
            }

            if result.isEmpty, !leadingNeutral.isEmpty {
                result.append(LanguageSegment(language: language, text: leadingNeutral + run.text))
                leadingNeutral = ""
            } else if let last = result.indices.last, result[last].language == language {
                result[last].text += run.text
            } else {
                result.append(LanguageSegment(language: language, text: run.text))
            }
        }

        if !leadingNeutral.isEmpty {
            result.append(LanguageSegment(language: nil, text: leadingNeutral))
        }
        return result.isEmpty ? [LanguageSegment(language: nil, text: title)] : result
    }

    private static func characterScript(_ character: Character) -> CharacterScript {
        for scalar in character.unicodeScalars {
            switch scalar.value {
                case 0x3041...0x3096, 0x30A1...0x30FA, 0x30FC...0x30FF, 0xFF66...0xFF9D:
                    return .japanese
                case 0xAC00...0xD7AF, 0x1100...0x11FF, 0x3130...0x318F:
                    return .korean
                case 0x3400...0x4DBF, 0x4E00...0x9FFF, 0xF900...0xFAFF, 0x20000...0x2EBEF:
                    return .han
                case 0x0041...0x005A, 0x0061...0x007A, 0x00C0...0x024F:
                    return .latin
                default:
                    continue
            }
        }
        return character.isLetter || character.isNumber ? .other : .neutral
    }

    /// Kana and Hangul are decisive script clues. Latin and Han-only titles
    /// use NaturalLanguage only when it is confident enough; uncertain
    /// romanized titles remain unresolved unless the user chose a source
    /// language explicitly.
    static func classifyLanguage(for title: String) -> String? {
        let body = titleBody(for: title)
        if let code = scriptLanguage(for: body) {
            return code
        }
        let recognizer = NLLanguageRecognizer()
        recognizer.processString(body)
        guard let language = recognizer.dominantLanguage else { return nil }
        let confidence = recognizer.languageHypotheses(withMaximum: 2)[language] ?? 0
        let minimumConfidence = language == .english ? 0.7 : 0.6
        guard confidence >= minimumConfidence else { return nil }
        switch language {
            case .japanese:
                return "ja"
            case .english:
                return "en"
            case .korean:
                return "ko"
            case .indonesian:
                return "id"
            case .traditionalChinese:
                return "zh-Hant"
            default:
                return nil
        }
    }

    static func containsHan(_ text: String) -> Bool {
        text.contains { characterScript($0) == .han }
    }

    static func containsKanaOrHangul(_ text: String) -> Bool {
        text.contains {
            let script = characterScript($0)
            return script == .japanese || script == .korean
        }
    }

    // A second signal for short English subtitles. Keep acronyms and
    // romanized names out of the English session without stronger evidence.
    private static let englishMarkers: Set<String> = [
        "the", "this", "that", "with", "from", "your", "my", "our", "and", "for", "of", "is", "are"
    ]

    static func hasEnglishPhrase(_ text: String) -> Bool {
        guard containsLatinText(text) else { return false }
        let words = text.lowercased().split { !$0.isASCII || !$0.isLetter }
        return words.count >= 2 && words.contains { englishMarkers.contains(String($0)) }
    }

    static func containsLatinText(_ title: String) -> Bool {
        title.unicodeScalars.contains { scalar in
            switch scalar.value {
                case 0x41...0x5A, 0x61...0x7A, 0xC0...0x24F:
                    return true
                default:
                    return false
            }
        }
    }

    /// The language a title's own characters point to, or nil when the
    /// script gives nothing away (Latin, pure kanji / symbols / digits).
    static func scriptLanguage(for title: String) -> String? {
        var japaneseMarks = 0
        var koreanMarks = 0
        for scalar in title.unicodeScalars {
            switch scalar.value {
                case 0x3041...0x3096, 0x30A1...0x30FA, 0x30FC...0x30FF, 0xFF66...0xFF9D:
                    japaneseMarks += 1 // hiragana / katakana
                case 0xAC00...0xD7AF, 0x1100...0x11FF, 0x3130...0x318F:
                    koreanMarks += 1 // hangul
                default:
                    break
            }
        }
        guard japaneseMarks > 0 || koreanMarks > 0 else { return nil }
        if japaneseMarks == koreanMarks {
            return nil // let the language model resolve a mixed-script tie
        }
        return japaneseMarks > koreanMarks ? "ja" : "ko"
    }
}

/// The long-press menu entries for translating one entry's title.
struct TitleTranslationMenuItems: View {
    let sourceKey: String
    let manga: AidokuRunner.Manga

    @ObservedObject private var store = TitleTranslationStore.shared

    var body: some View {
        let key = TitleTranslationStore.key(sourceKey: sourceKey, mangaKey: manga.key)
        if store.inFlight.contains(key) {
            Text("翻译中…")
        } else if store.isTranslated(sourceKey: sourceKey, mangaKey: manga.key) {
            Button {
                store.removeTranslation(sourceKey: sourceKey, mangaKey: manga.key)
            } label: {
                Label("显示原文", systemImage: "arrow.uturn.backward")
            }
            Button {
                TitleTranslator.translate(sourceKey: sourceKey, manga: manga, force: true)
            } label: {
                Label("重新翻译", systemImage: "character.bubble")
            }
        } else if store.storedTitle(sourceKey: sourceKey, mangaKey: manga.key) != nil {
            // a translation exists but is hidden because the
            // auto-translate switch is off; asking for it here shows
            // it again, like the badge does
            Button {
                store.markManual(sourceKey: sourceKey, mangaKey: manga.key)
            } label: {
                Label("显示译名", systemImage: "character.bubble")
            }
            Button {
                TitleTranslator.translate(sourceKey: sourceKey, manga: manga, force: true)
            } label: {
                Label("重新翻译", systemImage: "character.bubble")
            }
        } else {
            Button {
                TitleTranslator.translate(sourceKey: sourceKey, manga: manga)
            } label: {
                Label("翻译标题", systemImage: "character.bubble")
            }
        }
    }
}

/// The small translate badge that sits beside a manga wherever one is
/// listed: tap once to translate the title, tap again (it turns red
/// while a translation is showing) to switch back to the original.
///
/// The badge takes its two states as plain values from its parent
/// (which observes the store) instead of observing the store itself,
/// and call sites wrap it in `.equatable()`: a badge then only
/// re-renders when its own manga's state changes. Observing the
/// shared store directly made every badge on the page re-render on
/// any translation's start/finish, and a badge in a hosted cell at a
/// paging edge visibly flickered when a sheet dismissed at the same
/// moment.
struct TitleTranslateButton: View, Equatable {
    let sourceKey: String
    let mangaKey: String
    let originalTitle: String
    var size: CGFloat = 24
    let translated: Bool
    let busy: Bool
    /// Cover badges hide while auto-translate is on — everything
    /// is being translated anyway — and come back when it is
    /// switched off. The detail page passes false: its button
    /// stays, as the page's manual entry point.
    var hidesWhenAutoTranslating = true
    @AppStorage(TitleTranslationKeys.autoTranslate) private var autoTranslate = false

    static func == (lhs: TitleTranslateButton, rhs: TitleTranslateButton) -> Bool {
        lhs.sourceKey == rhs.sourceKey
            && lhs.mangaKey == rhs.mangaKey
            && lhs.originalTitle == rhs.originalTitle
            && lhs.size == rhs.size
            && lhs.translated == rhs.translated
            && lhs.busy == rhs.busy
            && lhs.hidesWhenAutoTranslating == rhs.hidesWhenAutoTranslating
            && lhs.autoTranslate == rhs.autoTranslate
    }

    var body: some View {
        // auto-translate counts per source here: the global switch or
        // this title's own source being switched on both hide the
        // badge. The global half stays reactive through the @AppStorage
        // above; a source flip rebuilds the page it was flipped on,
        // which re-runs this body with the fresh value.
        if hidesWhenAutoTranslating && TitleTranslationStore.isAutoTranslateEnabled(sourceKey: sourceKey) {
            EmptyView()
        } else {
            badge
        }
    }

    private var badge: some View {
        Button {
            TitleTranslator.toggle(sourceKey: sourceKey, mangaKey: mangaKey, originalTitle: originalTitle)
        } label: {
            ZStack {
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .fill(translated ? Color.red : Color.black.opacity(0.55))
                if busy {
                    ProgressView()
                        .progressViewStyle(CircularProgressViewStyle(tint: .white))
                        .controlSize(.mini)
                } else {
                    Text("A文")
                        .font(.system(size: size * 0.42, weight: .bold))
                        .foregroundStyle(.white)
                }
            }
            .frame(width: size, height: size)
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .strokeBorder(Color.white.opacity(0.35), lineWidth: 0.5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .disabled(busy)
    }
}

/// The UIKit twin of `TitleTranslateButton`, for the collection view
/// cells. A cell configures it with the manga's identity and original
/// title; it keeps its own appearance in sync with the store.
final class TitleTranslateBadgeButton: UIButton {
    private var sourceKey: String?
    private var mangaKey: String?
    private var originalTitle: String?
    private var changeObserver: NSObjectProtocol?
    private let spinner = UIActivityIndicatorView(style: .medium)

    override init(frame: CGRect) {
        super.init(frame: frame)
        layer.cornerRadius = 6
        layer.borderWidth = 0.5
        layer.borderColor = UIColor.white.withAlphaComponent(0.35).cgColor
        clipsToBounds = true
        setTitle("A文", for: .normal)
        setTitleColor(.white, for: .normal)
        titleLabel?.font = .systemFont(ofSize: 10, weight: .bold)
        spinner.color = .white
        spinner.transform = CGAffineTransform(scaleX: 0.65, y: 0.65)
        spinner.hidesWhenStopped = true
        spinner.isUserInteractionEnabled = false
        addSubview(spinner)
        addTarget(self, action: #selector(handleTap), for: .touchUpInside)
        changeObserver = NotificationCenter.default.addObserver(
            forName: TitleTranslationStore.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            self?.refreshAppearance()
        }
        refreshAppearance()
    }

    required init?(coder: NSCoder) {
        fatalError("init(coder:) has not been implemented")
    }

    deinit {
        if let changeObserver {
            NotificationCenter.default.removeObserver(changeObserver)
        }
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        spinner.center = CGPoint(x: bounds.midX, y: bounds.midY)
    }

    func configure(sourceKey: String?, mangaKey: String?, originalTitle: String?) {
        self.sourceKey = sourceKey
        self.mangaKey = mangaKey
        self.originalTitle = originalTitle
        refreshAppearance()
    }

    /// Whether the cell wants the badge off it entirely (no
    /// translation context, or the cell is editing). Auto-translate
    /// hides badges on top of that. The two used to fight over
    /// `isHidden`: the cell set it when configuring, the badge reset
    /// it on every store change, and each side's writes undid the
    /// other's — badges reappearing while auto-translate was on, or
    /// appearing on cells with nothing to translate.
    var cellHidden = true {
        didSet { updateVisibility() }
    }

    private func updateVisibility() {
        // auto-translate hides the badge per source: the global
        // switch, or the badge's own source switched on from its
        // page menu — with no source context, the global switch
        // alone decides
        let autoTranslating = if let sourceKey {
            TitleTranslationStore.isAutoTranslateEnabled(sourceKey: sourceKey)
        } else {
            UserDefaults.standard.bool(forKey: TitleTranslationKeys.autoTranslate)
        }
        isHidden = cellHidden || autoTranslating
    }

    private func refreshAppearance() {
        // while auto-translate is on, cover badges hide entirely;
        // they come back when it is switched off
        updateVisibility()
        guard let sourceKey, let mangaKey else {
            backgroundColor = UIColor.black.withAlphaComponent(0.55)
            return
        }
        let store = TitleTranslationStore.shared
        let key = TitleTranslationStore.key(sourceKey: sourceKey, mangaKey: mangaKey)
        let busy = store.inFlight.contains(key)
        if busy {
            spinner.startAnimating()
        } else {
            spinner.stopAnimating()
        }
        setTitle(busy ? "" : "A文", for: .normal)
        backgroundColor = store.isTranslated(sourceKey: sourceKey, mangaKey: mangaKey)
            ? .systemRed
            : UIColor.black.withAlphaComponent(0.55)
        isEnabled = !busy
    }

    @objc private func handleTap() {
        guard let sourceKey, let mangaKey, let originalTitle else { return }
        TitleTranslator.toggle(sourceKey: sourceKey, mangaKey: mangaKey, originalTitle: originalTitle)
    }
}

/// The "翻译" settings page: engine choice (system / keyless /
/// self-filled API), the keyless service picker, the custom API
/// fields, and clearing every remembered translation.
struct TitleTranslationSettingsView: View {
    @AppStorage(TitleTranslationKeys.engine) private var engine = "system"
    @AppStorage(TitleTranslationKeys.keylessService) private var keylessService = "index"
    @AppStorage(TitleTranslationKeys.customBaseUrl) private var customBaseUrl = ""
    @AppStorage(TitleTranslationKeys.customApiKey) private var customApiKey = ""
    @AppStorage(TitleTranslationKeys.customModel) private var customModel = ""
    @AppStorage(TitleTranslationKeys.sourceLanguage) private var sourceLanguage = "auto"
    @AppStorage(TitleTranslationKeys.autoTranslate) private var autoTranslate = false

    @State private var showClearConfirm = false
    @State private var languageStatuses: [String: LanguagePackState] = [:]
    @ObservedObject private var downloadState = LanguageDownloadState.shared

    /// The settings page's own copy of the framework's language-pack
    /// status, so the view doesn't have to store the iOS 18 type.
    enum LanguagePackState {
        case unknown
        case installed
        case supported
        case unsupported
    }

    private struct DownloadableLanguage: Identifiable {
        let code: String
        let name: String
        var id: String { code }
    }

    private static let downloadableLanguages: [DownloadableLanguage] = [
        DownloadableLanguage(code: "ja", name: "日语"),
        DownloadableLanguage(code: "en", name: "英语"),
        DownloadableLanguage(code: "ko", name: "韩语"),
        DownloadableLanguage(code: "zh-Hant", name: "繁体中文"),
        DownloadableLanguage(code: "id", name: "印度尼西亚语")
    ]

    var body: some View {
        List {
            Section {
                Picker("翻译引擎", selection: $engine) {
                    if #available(iOS 18.0, *) {
                        Text("系统自带").tag("system")
                    } else {
                        Text("系统翻译需要 iOS 18").tag("system")
                    }
                    Text("不用 key").tag("keyless")
                    Text("自己填 API").tag("custom")
                }

                if engine == "keyless" {
                    Picker("服务", selection: $keylessService) {
                        Text("Index").tag("index")
                        Text("Kilo").tag("kilo")
                        Text("AI Horde（匿名）").tag("horde")
                    }
                }

                if engine == "system" {
                    Picker("源语言", selection: $sourceLanguage) {
                        Text("自动检测").tag("auto")
                        Text("日语").tag("ja")
                        Text("英语").tag("en")
                        Text("韩语").tag("ko")
                        Text("繁体中文").tag("zh-Hant")
                        Text("印度尼西亚语").tag("id")
                    }
                }
            } footer: {
                Text("点漫画旁边的翻译小按钮，只翻那一本；再点一次切回原文。译名会记住。长按封面选「翻译标题」也可以。")
            }

            if engine == "system" {
                Section {
                    ForEach(Self.downloadableLanguages) { language in
                        HStack {
                            Text(language.name)
                            Spacer()
                            switch languageStatuses[language.code] ?? .unknown {
                                case .installed:
                                    Text("已下载")
                                        .foregroundStyle(.secondary)
                                case .supported:
                                    if downloadState.downloading.contains(language.code) {
                                        HStack(spacing: 6) {
                                            ProgressView()
                                            Text("下载中")
                                                .foregroundStyle(.secondary)
                                        }
                                    } else {
                                        Button("下载") {
                                            if #available(iOS 18.0, *) {
                                                LanguageDownloads.bridge(for: language.code)?.download()
                                            }
                                        }
                                    }
                                case .unsupported:
                                    Text("不支持")
                                        .foregroundStyle(.secondary)
                                case .unknown:
                                    Text("…")
                                        .foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: {
                    Text("语言包")
                } footer: {
                    Text("系统翻译要先下好语言包。自动检测认不出语言时会弹窗让你选，把源语言定死、并在这里下好语言包，就不会再弹。")
                }
            }

            Section {
                Toggle("自动翻译标题", isOn: $autoTranslate)
                    .onChange(of: autoTranslate) { newValue in
                        TitleTranslationStore.shared.autoTranslateSettingChanged(isOn: newValue)
                    }
            } footer: {
                Text("打开后，列表里的标题会自动翻译：识别日语（包括罗马字写法）、韩语、英语和繁体中文，并将译文统一为简体中文；常见版本标签也会翻译。需要系统翻译时，请先下载对应语言包。系统翻译失败不会改用联网服务，保留原文或已有译名。可手动重试，或两分钟后重新进入列表。关掉后，已有译名不再显示（译名不删，重新打开就回来）；关着时点小按钮翻的那一本照常显示。")
            }

            if engine == "custom" {
                Section {
                    TextField("地址（完整的 chat/completions 地址）", text: $customBaseUrl)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                    SecureField("API Key", text: $customApiKey)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                    TextField("模型", text: $customModel)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled(true)
                } header: {
                    Text("自己填 API")
                } footer: {
                    Text("任何 OpenAI 兼容的接口都可以，如 Groq、AI Horde。")
                }
            }

            Section {
                Button(role: .destructive) {
                    showClearConfirm = true
                } label: {
                    Text("清除全部译名")
                }
            }
        }
        .listStyle(.insetGrouped)
        .navigationTitle("翻译")
        .background {
            if #available(iOS 18.0, *) {
                LanguageDownloadHosts()
            }
        }
        .task(id: engine) {
            await loadLanguageStatuses()
        }
        .onAppear {
            // coming back to this page (the download may have finished
            // while the user was elsewhere in settings, or the app was
            // relaunched mid-download) re-checks the real statuses
            // instead of showing whatever the page last saw
            Task {
                await loadLanguageStatuses()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: TitleTranslationStore.languageDownloadFinishedNotification)) { _ in
            Task {
                await loadLanguageStatuses()
            }
        }
        .confirmationDialog("清除全部译名？", isPresented: $showClearConfirm, titleVisibility: .visible) {
            Button("清除", role: .destructive) {
                TitleTranslationStore.shared.clearAll()
            }
            Button("取消", role: .cancel) {}
        }
    }

    private func loadLanguageStatuses() async {
        guard engine == "system", #available(iOS 18.0, *) else { return }
        let availability = LanguageAvailability()
        let target = Locale.Language(identifier: "zh-Hans")
        var statuses: [String: LanguagePackState] = [:]
        for language in Self.downloadableLanguages {
            let status = await availability.status(
                from: Locale.Language(identifier: language.code),
                to: target
            )
            switch status {
                case .installed:
                    statuses[language.code] = .installed
                    // the pack is here, so any in-flight marker for it
                    // is stale (e.g. the app was relaunched mid-download
                    // and the bridge's completion never ran)
                    downloadState.end(language.code)
                case .supported:
                    statuses[language.code] = .supported
                case .unsupported:
                    statuses[language.code] = .unsupported
                @unknown default:
                    statuses[language.code] = .unknown
            }
        }
        languageStatuses = statuses
    }
}
