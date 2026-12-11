@testable import Aidoku
import Testing

struct TitleTranslationGenerationTests {
    @Test
    func clearAllRejectsOldAutomaticResultAndAllowsNewRequest() async {
        let store = TitleTranslationStore(defaults: nil)
        let oldGate = ControlledTranslation()
        let key = TitleTranslationStore.key(sourceKey: "generation-test", mangaKey: "api")

        let oldTask = Task {
            await TitleTranslator.translateTitleAwaiting(
                sourceKey: "generation-test",
                mangaKey: "api",
                title: "原题",
                expectedGeneration: nil,
                store: store
            ) { _ in
                await oldGate.translate()
            }
        }
        await oldGate.waitUntilStarted()
        await MainActor.run { store.clearAll() }
        await oldGate.complete("旧译名")
        await oldTask.value

        let afterOldResult = await MainActor.run {
            (store.translations[key], store.inFlight.contains(key), store.manualKeys.contains(key))
        }
        #expect(afterOldResult.0 == nil)
        #expect(!afterOldResult.1)
        #expect(!afterOldResult.2)

        let newGate = ControlledTranslation()
        let newTask = Task {
            await TitleTranslator.translateTitleAwaiting(
                sourceKey: "generation-test",
                mangaKey: "api",
                title: "原题",
                expectedGeneration: nil,
                store: store
            ) { _ in
                await newGate.translate()
            }
        }
        await newGate.waitUntilStarted()
        await newGate.complete("新译名")
        await newTask.value

        let afterNewResult = await MainActor.run {
            (store.translations[key], store.inFlight.contains(key))
        }
        #expect(afterNewResult.0 == "新译名")
        #expect(!afterNewResult.1)
        await MainActor.run { store.clearAll() }
    }

    @Test
    func clearAllDropsAutomaticItemQueuedFromOldGeneration() async {
        let store = TitleTranslationStore(defaults: nil)
        let sourceKey = "generation-test"
        let mangaKey = "queued-api"
        let key = TitleTranslationStore.key(sourceKey: sourceKey, mangaKey: mangaKey)
        let oldGeneration = await MainActor.run { store.generation }
        await MainActor.run { store.clearAll() }

        let gate = ControlledTranslation()
        let queuedTask = Task {
            await TitleTranslator.translateTitleAwaiting(
                sourceKey: sourceKey,
                mangaKey: mangaKey,
                title: "原题",
                expectedGeneration: oldGeneration,
                store: store
            ) { _ in
                await gate.translate()
            }
        }
        await queuedTask.value

        let wasStarted = await gate.hasStarted()
        let isInFlight = await MainActor.run { store.inFlight.contains(key) }
        #expect(!wasStarted)
        #expect(!isInFlight)
        await MainActor.run { store.clearAll() }
    }

    @Test
    func clearAllRejectsOldManualResultAndDoesNotRemoveNewInFlightMarker() async {
        let store = TitleTranslationStore(defaults: nil)
        let sourceKey = "generation-test"
        let mangaKey = "manual"
        let key = TitleTranslationStore.key(sourceKey: sourceKey, mangaKey: mangaKey)
        let oldGate = ControlledTranslation()
        let oldGeneration = await MainActor.run { store.beginTranslating(key) }

        let oldTask = Task {
            await TitleTranslator.finishTranslation(
                sourceKey: sourceKey,
                mangaKey: mangaKey,
                title: "原题",
                store: store,
                generation: oldGeneration,
                manual: true
            ) { _ in
                await oldGate.translate()
            }
        }
        await oldGate.waitUntilStarted()
        await MainActor.run { store.clearAll() }

        let newGate = ControlledTranslation()
        let newGeneration = await MainActor.run { store.beginTranslating(key) }
        let newTask = Task {
            await TitleTranslator.finishTranslation(
                sourceKey: sourceKey,
                mangaKey: mangaKey,
                title: "原题",
                store: store,
                generation: newGeneration,
                manual: true
            ) { _ in
                await newGate.translate()
            }
        }
        await newGate.waitUntilStarted()

        await oldGate.complete("旧手动译名")
        await oldTask.value
        let duringNewRequest = await MainActor.run {
            (store.translations[key], store.inFlight.contains(key), store.manualKeys.contains(key))
        }
        #expect(duringNewRequest.0 == nil)
        #expect(duringNewRequest.1)
        #expect(!duringNewRequest.2)

        await newGate.complete("新手动译名")
        await newTask.value
        let afterNewResult = await MainActor.run {
            (store.translations[key], store.inFlight.contains(key), store.manualKeys.contains(key))
        }
        #expect(afterNewResult.0 == "新手动译名")
        #expect(!afterNewResult.1)
        #expect(afterNewResult.2)
        await MainActor.run { store.clearAll() }
    }

    @Test
    func clearAllRejectsOldSystemWaveResultAndAllowsNewWave() async {
        guard #available(iOS 18.0, *) else { return }

        let store = TitleTranslationStore(defaults: nil)
        let sourceKey = "generation-test"
        let mangaKey = "system"
        let key = TitleTranslationStore.key(sourceKey: sourceKey, mangaKey: mangaKey)
        let item = (sourceKey: sourceKey, mangaKey: mangaKey, title: "原题")
        let wave = [item]
        let oldGate = ControlledTranslation()
        let oldGeneration = await MainActor.run { store.generation }

        let oldTask = Task {
            await AutoTitleTranslator.translateSystemWave(
                wave,
                store: store,
                generation: oldGeneration
            ) { _ in
                await oldGate.translate()
            }
        }
        await oldGate.waitUntilStarted()
        await MainActor.run { store.clearAll() }
        await oldGate.complete("旧系统译名")
        await oldTask.value

        let afterOldResult = await MainActor.run {
            (store.translations[key], store.inFlight.contains(key), store.manualKeys.contains(key))
        }
        #expect(afterOldResult.0 == nil)
        #expect(!afterOldResult.1)
        #expect(!afterOldResult.2)

        let newGate = ControlledTranslation()
        let newGeneration = await MainActor.run { store.generation }
        let newTask = Task {
            await AutoTitleTranslator.translateSystemWave(
                wave,
                store: store,
                generation: newGeneration
            ) { _ in
                await newGate.translate()
            }
        }
        await newGate.waitUntilStarted()
        await newGate.complete("新系统译名")
        await newTask.value

        let afterNewResult = await MainActor.run {
            (store.translations[key], store.inFlight.contains(key))
        }
        #expect(afterNewResult.0 == "新系统译名")
        #expect(!afterNewResult.1)
        await MainActor.run { store.clearAll() }
    }
}

private actor ControlledTranslation {
    private var resultContinuation: CheckedContinuation<String?, Never>?
    private var didStart = false
    private var startContinuation: CheckedContinuation<Void, Never>?

    func translate() async -> String? {
        didStart = true
        startContinuation?.resume()
        startContinuation = nil
        return await withCheckedContinuation { continuation in
            resultContinuation = continuation
        }
    }

    func waitUntilStarted() async {
        guard !didStart else { return }
        await withCheckedContinuation { continuation in
            startContinuation = continuation
        }
    }

    func hasStarted() -> Bool {
        didStart
    }

    func complete(_ result: String?) {
        resultContinuation?.resume(returning: result)
        resultContinuation = nil
    }
}
