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
import SwiftUI
import Translation

/// UserDefaults keys for the translation settings page.
enum TitleTranslationKeys {
    static let engine = "Translation.engine" // system | keyless | custom
    static let keylessService = "Translation.keylessService" // index | kilo | horde
    static let customBaseUrl = "Translation.customBaseUrl"
    static let customApiKey = "Translation.customApiKey"
    static let customModel = "Translation.customModel"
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

    @Published private(set) var translations: [String: String] = [:]
    @Published private(set) var inFlight: Set<String> = []
    @Published private(set) var revision: Int = 0

    private let defaultsKey = "TitleTranslation.translations"

    private func postChange() {
        NotificationCenter.default.post(name: Self.didChangeNotification, object: nil)
    }

    private func postContentChange() {
        postChange()
        NotificationCenter.default.post(name: Self.contentDidChangeNotification, object: nil)
    }

    init() {
        translations = UserDefaults.standard.dictionary(forKey: defaultsKey) as? [String: String] ?? [:]
    }

    static func key(sourceKey: String, mangaKey: String) -> String {
        "\(sourceKey)|\(mangaKey)"
    }

    func translatedTitle(sourceKey: String, mangaKey: String) -> String? {
        translations[Self.key(sourceKey: sourceKey, mangaKey: mangaKey)]
    }

    func displayTitle(sourceKey: String, manga: AidokuRunner.Manga) -> String {
        translatedTitle(sourceKey: sourceKey, mangaKey: manga.key) ?? manga.title
    }

    func setTranslation(_ title: String, sourceKey: String, mangaKey: String) {
        translations[Self.key(sourceKey: sourceKey, mangaKey: mangaKey)] = title
        revision += 1
        UserDefaults.standard.set(translations, forKey: defaultsKey)
        postContentChange()
    }

    func removeTranslation(sourceKey: String, mangaKey: String) {
        translations.removeValue(forKey: Self.key(sourceKey: sourceKey, mangaKey: mangaKey))
        revision += 1
        UserDefaults.standard.set(translations, forKey: defaultsKey)
        postContentChange()
    }

    func clearAll() {
        translations = [:]
        revision += 1
        UserDefaults.standard.removeObject(forKey: defaultsKey)
        postContentChange()
    }

    func beginTranslating(_ key: String) {
        inFlight.insert(key)
        postChange()
    }

    func endTranslating(_ key: String) {
        inFlight.remove(key)
        postChange()
    }
}

enum TitleTranslator {
    static func translate(sourceKey: String, manga: AidokuRunner.Manga, force: Bool = false) {
        translateTitle(sourceKey: sourceKey, mangaKey: manga.key, title: manga.title, force: force)
    }

    /// The toggle behind the translate badge buttons: a manga showing
    /// its translation switches back to the original title, and one
    /// showing the original starts translating.
    static func toggle(sourceKey: String, mangaKey: String, originalTitle: String) {
        let store = TitleTranslationStore.shared
        if store.translatedTitle(sourceKey: sourceKey, mangaKey: mangaKey) != nil {
            store.removeTranslation(sourceKey: sourceKey, mangaKey: mangaKey)
        } else {
            translateTitle(sourceKey: sourceKey, mangaKey: mangaKey, title: originalTitle)
        }
    }

    static func translateTitle(sourceKey: String, mangaKey: String, title: String, force: Bool = false) {
        let store = TitleTranslationStore.shared
        let key = TitleTranslationStore.key(sourceKey: sourceKey, mangaKey: mangaKey)
        guard !store.inFlight.contains(key) else { return }
        if store.translations[key] != nil {
            guard force else { return }
            store.removeTranslation(sourceKey: sourceKey, mangaKey: mangaKey)
        }
        guard !title.isEmpty else { return }
        store.beginTranslating(key)
        Task {
            let result = await translateText(title)
            await MainActor.run {
                store.endTranslating(key)
                if let result {
                    store.setTranslation(result, sourceKey: sourceKey, mangaKey: mangaKey)
                }
            }
        }
    }

    private static func translateText(_ text: String) async -> String? {
        let defaults = UserDefaults.standard
        let engine = defaults.string(forKey: TitleTranslationKeys.engine) ?? "keyless"
        switch engine {
            case "system":
                if #available(iOS 18.0, *) {
                    return await SystemTranslationBridge.shared.translate(text)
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
                    "content": "你是一名翻译。把用户给出的漫画标题翻译成简体中文。只输出译文本身，不要解释，不要加引号。"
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
        let refusalMarkers = ["抱歉", "无法翻译", "不能翻译", "I cannot", "I can't", "I'm sorry", "As an AI"]
        guard !result.isEmpty, !refusalMarkers.contains(where: { result.contains($0) }) else {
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
final class SystemTranslationBridge: ObservableObject {
    static let shared = SystemTranslationBridge()

    @Published var configuration: TranslationSession.Configuration?

    private var pending: [(text: String, continuation: CheckedContinuation<String?, Never>)] = []
    private var running = false

    func translate(_ text: String) async -> String? {
        await withCheckedContinuation { continuation in
            pending.append((text: text, continuation: continuation))
            if configuration == nil {
                configuration = TranslationSession.Configuration(
                    source: nil,
                    target: Locale.Language(identifier: "zh-Hans")
                )
            } else {
                configuration?.invalidate()
            }
        }
    }

    func run(session: TranslationSession) async {
        guard !running else { return }
        running = true
        defer { running = false }
        while !pending.isEmpty {
            let item = pending.removeFirst()
            do {
                let response = try await session.translate(item.text)
                item.continuation.resume(returning: response.targetText)
            } catch {
                item.continuation.resume(returning: nil)
            }
        }
    }
}

/// Zero-size host for the system translation session. Mounted by the
/// home component views so a session is alive wherever the translate
/// menu can be used.
@available(iOS 18.0, *)
struct SystemTranslationHost: View {
    @ObservedObject private var bridge = SystemTranslationBridge.shared

    var body: some View {
        Color.clear
            .frame(width: 0, height: 0)
            .translationTask(bridge.configuration) { session in
                await bridge.run(session: session)
            }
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
        } else if store.translations[key] != nil {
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
struct TitleTranslateButton: View {
    let sourceKey: String
    let mangaKey: String
    let originalTitle: String
    var size: CGFloat = 24

    @ObservedObject private var store = TitleTranslationStore.shared

    var body: some View {
        let key = TitleTranslationStore.key(sourceKey: sourceKey, mangaKey: mangaKey)
        let translated = store.translations[key] != nil
        let busy = store.inFlight.contains(key)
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

    private func refreshAppearance() {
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
        backgroundColor = store.translations[key] != nil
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

    @State private var showClearConfirm = false

    var body: some View {
        List {
            Section {
                Picker("翻译引擎", selection: $engine) {
                    Text("系统自带").tag("system")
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
            } footer: {
                Text("点漫画旁边的翻译小按钮，只翻那一本；再点一次切回原文。译名会记住。长按封面选「翻译标题」也可以。")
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
        .confirmationDialog("清除全部译名？", isPresented: $showClearConfirm, titleVisibility: .visible) {
            Button("清除", role: .destructive) {
                TitleTranslationStore.shared.clearAll()
            }
            Button("取消", role: .cancel) {}
        }
    }
}
