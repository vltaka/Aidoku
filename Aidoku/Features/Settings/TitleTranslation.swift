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
            self.defaults?.set(Array(self.manualKeys), forKey: self.manualKeysKey)
        }
    }

    init(defaults: UserDefaults? = .standard) {
        self.defaults = defaults
        translations = defaults?.dictionary(forKey: defaultsKey) as? [String: String] ?? [:]
        manualKeys = Set(defaults?.stringArray(forKey: manualKeysKey) ?? [])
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
        bumpRevision()
        persistSoon()
        postContentChange(changedKey: key)
    }

    func clearAll() {
        generation &+= 1
        translations = [:]
        manualKeys = []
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
        guard let result, result != originalTitle else { return }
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
                await translateText(text)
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
        let engine = defaults.string(forKey: TitleTranslationKeys.engine) ?? "keyless"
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
    private var running = false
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

    func translate(_ text: String) async -> String? {
        let id = UUID()
        return await withTaskCancellationHandler {
            await withCheckedContinuation { continuation in
                guard !Task.isCancelled else {
                    continuation.resume(returning: nil)
                    return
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
                } else if !running {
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
        guard generation == configurationGeneration, !running else { return }
        running = true
        defer {
            running = false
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
            let result: String?
            do {
                result = try await translate(request.text)
            } catch {
                result = nil
            }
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
final class SystemBatchTranslationBridge: ObservableObject {
    let sourceLanguage: Locale.Language

    @Published var configuration: TranslationSession.Configuration?

    private let lock = NSLock()
    private var pending: [(id: String, text: String, continuation: CheckedContinuation<String?, Never>)] = []
    private var running = false
    private var summoned = false
    private var configurationCreated = false

    init(sourceLanguage: Locale.Language) {
        self.sourceLanguage = sourceLanguage
    }

    private var summonGeneration: UInt64 = 0

    // The batch timeout only starts after SwiftUI supplies a session.
    // Release waiting callers if the host never starts that session.
    private func watchSessionStart(_ generation: UInt64) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 45) { [weak self] in
            guard let self else { return }
            self.lock.lock()
            guard self.summoned, !self.running, self.summonGeneration == generation else {
                self.lock.unlock()
                return
            }
            let waiting = self.pending
            self.pending.removeAll()
            self.summoned = false
            self.lock.unlock()
            for request in waiting {
                request.continuation.resume(returning: nil)
            }
        }
    }

    func translate(id: String, text: String) async -> String? {
        await withCheckedContinuation { continuation in
            lock.lock()
            pending.append((id: id, text: text, continuation: continuation))
            // Summon a session at most once per burst: the first call
            // creates the configuration, and a later call only prods
            // the framework when no session is alive or on its way.
            // Invalidating on every call (the manual bridge's habit,
            // harmless at human tapping pace) churned the session
            // dozens of times per page here, so no batch ever
            // survived long enough to run.
            let action: String
            if !configurationCreated && !summoned {
                configurationCreated = true
                summoned = true
                action = "set"
            } else if configurationCreated && !running && !summoned {
                summoned = true
                action = "summon"
            } else {
                action = "queue"
            }
            if action != "queue" {
                summonGeneration &+= 1
                watchSessionStart(summonGeneration)
            }
            lock.unlock()
            if action == "set" {
                DispatchQueue.main.async {
                    self.configuration = TranslationSession.Configuration(
                        source: self.sourceLanguage,
                        target: Locale.Language(identifier: "zh-Hans")
                    )
                }
            } else if action == "summon" {
                DispatchQueue.main.async {
                    self.configuration?.invalidate()
                }
            }
        }
    }

    func run(session: TranslationSession) async {
        lock.lock()
        summoned = false
        guard !running else {
            lock.unlock()
            return
        }
        running = true
        lock.unlock()
        defer { finishRun() }
        while true {
            lock.lock()
            let batch = Array(pending.prefix(24))
            if !batch.isEmpty {
                pending.removeFirst(batch.count)
            }
            lock.unlock()
            guard !batch.isEmpty else { break }
            // a timed-out batch invalidated its session (see runBatch);
            // stop here and let the fresh session's run pick up the rest
            if await runBatch(session: session, batch: batch) {
                break
            }
        }
    }

    private func finishRun() {
        lock.lock()
        running = false
        let needsSession = !pending.isEmpty && !summoned
        if needsSession {
            summoned = true
            summonGeneration &+= 1
            watchSessionStart(summonGeneration)
        }
        lock.unlock()
        if needsSession {
            DispatchQueue.main.async {
                self.configuration?.invalidate()
            }
        }
    }

    /// One batch with a cooperative time limit. Task groups still wait
    /// for the framework call to finish after requesting cancellation.
    private func runBatch(
        session: TranslationSession,
        batch: [(id: String, text: String, continuation: CheckedContinuation<String?, Never>)]
    ) async -> Bool {
        actor Collector {
            var results: [String: String] = [:]
            func add(id: String, text: String) {
                results[id] = text
            }
            func snapshot() -> [String: String] {
                results
            }
        }
        let collector = Collector()
        let timedOut = await withTaskGroup(of: Bool.self) { group -> Bool in
            group.addTask {
                do {
                    let requests = batch.map {
                        TranslationSession.Request(sourceText: $0.text, clientIdentifier: $0.id)
                    }
                    let responses = try await session.translations(from: requests)
                    for response in responses {
                        if let id = response.clientIdentifier {
                            await collector.add(id: id, text: response.targetText)
                        }
                    }
                } catch {
                    // partial results stay in the collector
                }
                return false
            }
            group.addTask {
                try? await Task.sleep(nanoseconds: 45_000_000_000)
                return true
            }
            let first = await group.next() ?? false
            group.cancelAll()
            if first {
                await MainActor.run {
                    self.configuration?.invalidate()
                }
            }
            return first
        }
        let results = await collector.snapshot()
        for item in batch {
            item.continuation.resume(returning: results[item.id])
        }
        return timedOut
    }
}

@available(iOS 18.0, *)
enum SystemBatchTranslation {
    static let japanese = SystemBatchTranslationBridge(sourceLanguage: Locale.Language(identifier: "ja"))
    static let english = SystemBatchTranslationBridge(sourceLanguage: Locale.Language(identifier: "en"))
    static let korean = SystemBatchTranslationBridge(sourceLanguage: Locale.Language(identifier: "ko"))
    static let traditionalChinese = SystemBatchTranslationBridge(sourceLanguage: Locale.Language(identifier: "zh-Hant"))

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
        let body = AutoTitleTranslator.titleBody(for: text)
        let segments: [AutoTitleTranslator.LanguageSegment]
        if let override = AutoTitleTranslator.configuredSourceCode() {
            segments = [AutoTitleTranslator.LanguageSegment(language: override, text: body)]
        } else {
            segments = AutoTitleTranslator.languageSegments(for: body)
        }

        var translatedBody = ""
        var changed = false
        for (index, segment) in segments.enumerated() {
            guard let code = segment.language else {
                translatedBody += segment.text
                continue
            }
            let translated: String?
            if code == "zh-Hant" {
                let converted = segment.text.applyingTransform(
                    StringTransform("Traditional-Simplified"),
                    reverse: false
                )
                if let converted, converted != segment.text {
                    translated = converted
                } else if let bridge = SystemBatchTranslation.bridge(for: code) {
                    translated = await bridge.translate(id: "\(id)-segment-\(index)", text: segment.text)
                } else {
                    translated = converted
                }
            } else if let bridge = SystemBatchTranslation.bridge(for: code) {
                translated = await bridge.translate(id: "\(id)-segment-\(index)", text: segment.text)
            } else {
                translated = nil
            }
            if let translated, translated != segment.text {
                translatedBody += translated
                changed = true
            } else {
                translatedBody += segment.text
            }
        }
        if changed {
            let spliced = AutoTitleTranslator.replacingBody(in: text, with: translatedBody)
            if spliced != text {
                return spliced
            }
        }
        // The pinned session could not place the text (or was never
        // reached): the shared session, whose source follows the
        // settings page, is the last resort — manual path only, so
        // auto-translation can never surface its language picker.
        if allowSharedFallback {
            let whole = await SystemTranslationBridge.shared.translate(text)
            if let whole, whole != text {
                return whole
            }
        }
        return nil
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
        }
    }
}

/// Automatic title translation, fed by the home components when the
/// setting is on. Titles are classified by their body (see
/// `classifyLanguage`) and routed to that language's session. Unsupported
/// or ambiguous titles are left unchanged, while failed attempts become
/// eligible for retry when their page is enqueued again.
enum AutoTitleTranslator {
    /// The queued generation lets a fresh request replace a stale queued
    /// entry after clear-all without letting the old entry become eligible
    /// again when the pump resumes.
    private static var queued: [String: UInt64] = [:]
    private static var pending: [(sourceKey: String, mangaKey: String, title: String, generation: UInt64)] = []
    private static var pumpRunning = false
    private static let waveSize = 6

    static func enqueue(sourceKey: String, entries: [(mangaKey: String, title: String)]) {
        guard TitleTranslationStore.shared.isAutoTranslateEnabled(sourceKey: sourceKey) else { return }
        let store = TitleTranslationStore.shared
        let generation = store.generation
        for entry in entries {
            let key = TitleTranslationStore.key(sourceKey: sourceKey, mangaKey: entry.mangaKey)
            guard
                !entry.title.isEmpty,
                store.translations[key] == nil,
                !store.inFlight.contains(key),
                queued[key] != generation
            else {
                continue
            }
            queued[key] = generation
            pending.append((sourceKey: sourceKey, mangaKey: entry.mangaKey, title: entry.title, generation: generation))
        }
        // start the pump whenever anything is waiting, not only when
        // this call added a new title: after the switch was turned off
        // mid-queue, the remaining titles are still in `pending` with
        // their keys already in `queued`, so re-enabling — which only
        // re-enqueues the visible page — adds nothing new, and gating
        // on that left the rest of the queue untranslated until the
        // app relaunched
        guard !pending.isEmpty, !pumpRunning else { return }
        pumpRunning = true
        Task { @MainActor in
            await runPump()
        }
    }

    /// Works the queue one small wave at a time: a wave is
    /// translated together, then the next one starts. The top of
    /// the page finishes first instead of the whole page racing at
    /// once — a first-open burst no longer lands as dozens of
    /// translations (and the list reloads they cause) in the same
    /// few seconds the user starts scrolling. A wave is drawn from
    /// the titles whose source currently has auto-translate on
    /// (the global switch or that source's own); titles from a
    /// source that is off stay queued, and the pump stops when
    /// nothing queued is currently enabled — re-enabling a source
    /// re-enqueues its visible page, which restarts the pump and
    /// picks the waiting titles back up.
    @MainActor
    private static func runPump() async {
        let store = TitleTranslationStore.shared
        while !pending.isEmpty {
            let generation = store.generation
            var wave: [(sourceKey: String, mangaKey: String, title: String)] = []
            var remaining: [(sourceKey: String, mangaKey: String, title: String, generation: UInt64)] = []
            for item in pending {
                // Entries from before clear-all are discarded, not promoted
                // into fresh work merely because the pump resumed afterwards.
                guard item.generation == generation else { continue }
                if wave.count < waveSize, store.isAutoTranslateEnabled(sourceKey: item.sourceKey) {
                    wave.append((sourceKey: item.sourceKey, mangaKey: item.mangaKey, title: item.title))
                } else {
                    remaining.append(item)
                }
            }
            pending = remaining
            guard !wave.isEmpty else { break }
            let engine = UserDefaults.standard.string(forKey: TitleTranslationKeys.engine) ?? "keyless"
            if engine == "system" {
                guard #available(iOS 18.0, *) else {
                    for item in wave {
                        let key = TitleTranslationStore.key(sourceKey: item.sourceKey, mangaKey: item.mangaKey)
                        if queued[key] == generation {
                            queued.removeValue(forKey: key)
                        }
                    }
                    break
                }
                await translateSystemWave(wave, store: store, generation: generation)
            } else {
                await translateApiWave(wave, generation: generation)
            }
            // Do not poison the session's queue after a failed attempt.
            // Successful keys are already protected by the stored result;
            // failed keys become eligible when the page enqueues them again.
            for item in wave {
                let key = TitleTranslationStore.key(sourceKey: item.sourceKey, mangaKey: item.mangaKey)
                if store.translations[key] == nil, queued[key] == generation {
                    queued.removeValue(forKey: key)
                }
            }
        }
        pumpRunning = false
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

    /// The API engines keep their three-at-a-time limit, applied
    /// as a sliding window inside the wave.
    private static func translateApiWave(
        _ wave: [(sourceKey: String, mangaKey: String, title: String)],
        generation: UInt64
    ) async {
        await withTaskGroup(of: Void.self) { group in
            var index = 0
            while index < min(3, wave.count) {
                let item = wave[index]
                index += 1
                group.addTask {
                    await TitleTranslator.translateTitleAwaiting(
                        sourceKey: item.sourceKey,
                        mangaKey: item.mangaKey,
                        title: item.title,
                        expectedGeneration: generation,
                        store: .shared
                    ) { text in
                        await TitleTranslator.translateText(text)
                    }
                }
            }
            while index < wave.count {
                await group.next()
                let item = wave[index]
                index += 1
                group.addTask {
                    await TitleTranslator.translateTitleAwaiting(
                        sourceKey: item.sourceKey,
                        mangaKey: item.mangaKey,
                        title: item.title,
                        expectedGeneration: generation,
                        store: .shared
                    ) { text in
                        await TitleTranslator.translateText(text)
                    }
                }
            }
        }
    }

    /// The title body without leading or trailing bracketed credits.
    /// Brackets inside the actual title remain part of the body so the
    /// original range can be replaced exactly after translation.
    static func titleBody(for title: String) -> String {
        let range = titleBodyRange(in: title)
        return String(title[range])
    }

    private static func titleBodyRange(in title: String) -> Range<String.Index> {
        var start = title.startIndex
        var end = title.endIndex

        while start < end {
            while start < end, title[start].isWhitespace {
                start = title.index(after: start)
            }
            guard start < end, let close = matchingClose(in: title, openingAt: start), close < end else { break }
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
            case "ja", "en", "ko", "zh-Hant":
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
                    language = detected == "en" ? "en" : nil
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
                case 0x3040...0x309F, 0x30A0...0x30FF, 0xFF66...0xFF9D:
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
            case .traditionalChinese:
                return "zh-Hant"
            default:
                return nil
        }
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
                case 0x3040...0x309F, 0x30A0...0x30FF, 0xFF66...0xFF9D:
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
    @AppStorage(TitleTranslationKeys.engine) private var engine = "keyless"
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
        DownloadableLanguage(code: "zh-Hant", name: "繁体中文")
    ]

    var body: some View {
        List {
            Section {
                Picker("翻译引擎", selection: $engine) {
                    if #available(iOS 18.0, *) {
                        Text("系统自带").tag("system")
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
                Text("打开后，列表里的标题会自动翻译：自动识别日语、韩语、英语和繁体中文；汉字等无法单独判断的内容会结合标题文字识别。需要系统翻译时，请先下载对应语言包。无法识别或引擎失败的标题会保留原文，可重新进入列表后再试。关掉后，已有译名不再显示（译名不删，重新打开就回来）；关着时点小按钮翻的那一本照常显示。")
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
            if #unavailable(iOS 18.0), engine == "system" {
                engine = "keyless"
            }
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
