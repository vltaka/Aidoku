import Foundation
import Testing
@testable import Aidoku

@available(iOS 18.0, *)
@MainActor
struct TitleTranslationBridgeTests {
    @Test
    func validatesTranslatedBody() {
        #expect(!SystemTitleTranslator.valid("「東京」", for: "東京"))
        #expect(!SystemTitleTranslator.valid("爱の物语", for: "愛の物語"))
        #expect(!SystemTitleTranslator.valid("故事 The Last Day", for: "物語 The Last Day"))
        #expect(SystemTitleTranslator.valid("爱与梦想", for: "愛與夢想"))
        #expect(SystemTitleTranslator.valid("AI 的故事", for: "AIの物語"))
        #expect(!AutoTitleTranslator.hasEnglishPhrase("Boku no Hero"))
    }

    @Test
    func manualTitleSurvivesAutomaticRefresh() {
        let store = TitleTranslationStore(defaults: nil)
        let key = TitleTranslationStore.key(sourceKey: "s", mangaKey: "m")
        store.setTranslation("手动译名", sourceKey: "s", mangaKey: "m")
        store.markManual(sourceKey: "s", mangaKey: "m")
        store.autoTranslateSettingChanged(isOn: false)
        store.autoTranslateSettingChanged(isOn: true)
        let generation = store.beginTranslating(key)
        store.completeTranslation("自动译名", originalTitle: "My Story", sourceKey: "s", mangaKey: "m",
                                  generation: generation, manual: false)
        #expect(store.translations[key] == "手动译名")
        #expect(!store.inFlight.contains(key))
    }

    @Test
    func expiresWithoutSession() async {
        let bridge = SystemBatchTranslationBridge(sourceLanguage: Locale.Language(identifier: "en"))
        let result = await bridge.translate(id: "timeout", text: "My story", deadline: .now() + 0.05)
        #expect(result == nil)
    }

    @Test
    func latinCharactersDoNotProveEnglish() {
        #expect(AutoTitleTranslator.scriptLanguage(for: "Boku no Hero") == nil)
        #expect(AutoTitleTranslator.classifyLanguage(for: "Boku no Hero") == nil)
        #expect(AutoTitleTranslator.containsLatinText("Boku no Hero"))
        #expect(AutoTitleTranslator.scriptLanguage(for: "こんにちは") == "ja")
        #expect(AutoTitleTranslator.scriptLanguage(for: "안녕하세요") == "ko")
    }

    @Test
    func sharedBridgeQueuesConcurrentRequestsAndResumesEachResult() async {
        let bridge = SystemTranslationBridge()
        let probe = SerialTranslationProbe()
        let firstRequest = Task { await bridge.translate("first") }
        await bridge.waitUntilPendingRequestCount(1)
        #expect(bridge.pendingRequestCount >= 1)
        let secondRequest = Task { await bridge.translate("second") }
        await bridge.waitUntilPendingRequestCount(2)
        #expect(bridge.pendingRequestCount >= 2)

        let runner = Task { @MainActor in
            await bridge.run { text in
                try await probe.translate(text)
            }
        }
        let firstResult = await firstRequest.value
        let secondResult = await secondRequest.value
        await runner.value

        #expect(firstResult == "translated:first")
        #expect(secondResult == "translated:second")
        let maximumConcurrentCalls = await probe.maximumConcurrentCalls()
        #expect(maximumConcurrentCalls == 1)
    }

    @Test
    func cancellingQueuedManualRequestResumesItsContinuation() async {
        let bridge = SystemTranslationBridge()
        let request = Task { await bridge.translate("cancel me") }
        await bridge.waitUntilPendingRequestCount(1)
        #expect(bridge.pendingRequestCount == 1)

        request.cancel()
        let result = await request.value
        #expect(result == nil)
        #expect(bridge.pendingRequestCount == 0)
    }

    @Test
    func cancellingInFlightRequestDoesNotDoubleResumeOnLateResult() async {
        let bridge = SystemTranslationBridge()
        let gate = BridgeTranslationGate()
        let request = Task { await bridge.translate("in flight") }
        await bridge.waitUntilPendingRequestCount(1)
        #expect(bridge.pendingRequestCount == 1)
        let runner = Task {
            await bridge.run { text in
                await gate.translate(text)
            }
        }
        await gate.waitUntilStarted()
        request.cancel()
        let cancelledResult = await request.value
        #expect(cancelledResult == nil)
        await gate.resume()
        await runner.value
        #expect(bridge.pendingRequestCount == 0)

        // The same bridge still accepts fresh requests after cancellation.
        let freshRequest = Task { await bridge.translate("fresh") }
        await bridge.waitUntilPendingRequestCount(1)
        #expect(bridge.pendingRequestCount == 1)
        await bridge.run { "translated:\($0)" }
        let freshResult = await freshRequest.value
        #expect(freshResult == "translated:fresh")
    }

    @Test
    func cancelledHostRunnerFailsPendingRequestsAfterInFlightReturns() async {
        let bridge = SystemTranslationBridge()
        let gate = BridgeTranslationGate()
        let firstRequest = Task { await bridge.translate("first") }
        let secondRequest = Task { await bridge.translate("second") }
        await bridge.waitUntilPendingRequestCount(2)
        #expect(bridge.pendingRequestCount == 2)
        let runner = Task {
            await bridge.run { text in
                await gate.translate(text)
            }
        }
        await gate.waitUntilStarted()
        runner.cancel()
        await gate.resume()
        await runner.value
        let firstResult = await firstRequest.value
        let secondResult = await secondRequest.value
        #expect(firstResult == nil)
        #expect(secondResult == nil)
        #expect(bridge.pendingRequestCount == 0)
    }

    @Test
    func delayedOldLanguageHostCannotConsumeReplacementQueue() async {
        var language: Locale.Language? = Locale.Language(identifier: "ja")
        let bridge = SystemTranslationBridge(sourceLanguageProvider: { language })
        let oldRequest = Task { await bridge.translate("old") }
        await bridge.waitUntilPendingRequestCount(1)
        let oldGeneration = bridge.currentConfigurationGeneration
        oldRequest.cancel()
        let cancelledResult = await oldRequest.value
        #expect(cancelledResult == nil)

        language = Locale.Language(identifier: "en")
        let newRequest = Task { await bridge.translate("new") }
        await bridge.waitUntilPendingRequestCount(1)
        let newGeneration = bridge.currentConfigurationGeneration
        #expect(oldGeneration != newGeneration)
        var oldHostCalls = 0
        await bridge.run(configurationGeneration: oldGeneration) { text in
            oldHostCalls += 1
            return "stale:\(text)"
        }
        #expect(oldHostCalls == 0)
        #expect(bridge.pendingRequestCount == 1)
        await bridge.run(configurationGeneration: newGeneration) { "translated:\($0)" }
        let result = await newRequest.value
        #expect(result == "translated:new")
        #expect(bridge.pendingRequestCount == 0)
    }

    @Test
    func languageChangeRejectsOldSessionResultAndWakesFreshQueue() async {
        var language: Locale.Language? = Locale.Language(identifier: "ja")
        let bridge = SystemTranslationBridge(sourceLanguageProvider: { language })
        let gate = BridgeTranslationGate()
        let oldRequest = Task { await bridge.translate("old language") }
        await bridge.waitUntilPendingRequestCount(1)
        #expect(bridge.pendingRequestCount == 1)

        let oldRunner = Task {
            await bridge.run { text in
                await gate.translate(text)
            }
        }
        await gate.waitUntilStarted()
        language = Locale.Language(identifier: "en")
        let newRequest = Task { await bridge.translate("new language") }
        await bridge.waitUntilPendingRequestCount(1)
        #expect(bridge.pendingRequestCount == 1)

        await gate.resume()
        let oldResult = await oldRequest.value
        await oldRunner.value
        #expect(oldResult == nil)
        #expect(bridge.pendingRequestCount == 1)

        await bridge.run { "translated:\($0)" }
        let newResult = await newRequest.value
        #expect(newResult == "translated:new language")
    }
}

private actor BridgeTranslationGate {
    private var started = false
    private var startWaiter: CheckedContinuation<Void, Never>?
    private var resultWaiter: CheckedContinuation<String, Never>?
    private var text = ""

    func translate(_ text: String) async -> String {
        self.text = text
        started = true
        startWaiter?.resume()
        startWaiter = nil
        return await withCheckedContinuation { resultWaiter = $0 }
    }

    func waitUntilStarted() async {
        guard !started else { return }
        await withCheckedContinuation { startWaiter = $0 }
    }

    func resume() {
        resultWaiter?.resume(returning: "translated:\(text)")
        resultWaiter = nil
    }
}

private actor SerialTranslationProbe {
    private var activeCalls = 0
    private var maximumCalls = 0

    func translate(_ text: String) async throws -> String {
        activeCalls += 1
        maximumCalls = max(maximumCalls, activeCalls)
        await Task.yield()
        activeCalls -= 1
        return "translated:\(text)"
    }

    func maximumConcurrentCalls() -> Int {
        maximumCalls
    }
}
