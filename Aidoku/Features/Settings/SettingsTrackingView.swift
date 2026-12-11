//
//  SettingsTrackingView.swift
//  Aidoku
//
//  Created by Skitty on 9/19/25.
//

import AidokuRunner
import AuthenticationServices
import SwiftUI

/// Serializes enhanced-tracking state transitions per source. A disable
/// requested during an in-flight registration is applied after that
/// registration returns, so its cleanup is the final database operation.
@MainActor
final class EnhancedTrackingStateCoordinator: ObservableObject {
    typealias Operation = @MainActor (String, Bool, UInt64) async -> Void

    static let shared = EnhancedTrackingStateCoordinator()

    @Published private(set) var errorMessage: String?

    private var generations: [String: UInt64] = [:]
    private var desiredStates: [String: Bool] = [:]
    private var operations: [String: Operation] = [:]
    private var workers: [String: Task<Void, Never>] = [:]
    private var idleWaiters: [String: [CheckedContinuation<Void, Never>]] = [:]

    func reportError(_ message: String) {
        errorMessage = message
    }

    func dismissError() {
        errorMessage = nil
    }

    func setDesiredState(
        sourceKey: String,
        enabled: Bool,
        operation: @escaping Operation
    ) {
        desiredStates[sourceKey] = enabled
        generations[sourceKey, default: 0] &+= 1
        operations[sourceKey] = operation
        guard workers[sourceKey] == nil else { return }

        workers[sourceKey] = Task { [weak self] in
            guard let self else { return }
            await self.drain(sourceKey: sourceKey)
        }
    }

    func isCurrent(sourceKey: String, generation: UInt64) -> Bool {
        generations[sourceKey] == generation
    }

    func waitUntilIdle(sourceKey: String) async {
        guard workers[sourceKey] != nil else { return }
        await withCheckedContinuation { continuation in
            idleWaiters[sourceKey, default: []].append(continuation)
        }
    }

    private func drain(sourceKey: String) async {
        while
            let enabled = desiredStates[sourceKey],
            let generation = generations[sourceKey],
            let operation = operations[sourceKey]
        {
            await operation(sourceKey, enabled, generation)
            guard generations[sourceKey] != generation else { break }
        }

        workers[sourceKey] = nil
        operations[sourceKey] = nil
        let waiters = idleWaiters.removeValue(forKey: sourceKey) ?? []
        for waiter in waiters {
            waiter.resume()
        }
    }
}

struct SettingsTrackingView: View {
    @StateObject private var trackingCoordinator = EnhancedTrackingStateCoordinator.shared
    @State private var trackers: [Tracker]
    @State private var trackersNeedingRelogin: Set<String> = []

    @State private var komgaSources: [AidokuRunner.Source] = []
    @State private var kavitaSources: [AidokuRunner.Source] = []
    @State private var suwayomiSources: [AidokuRunner.Source] = []
    @State private var enhancedTrackingStates: [String: Bool] = [:]

    @State private var loadedData = false
    @State private var loadingTrackerId: String?
    @State private var logoutTrackerName: String?
    @State private var showLogoutAlert = false

    private let iconSize: CGFloat = 42
    private let iconCornerRadius: CGFloat = 42 * 0.225

    // empty view controller to support login view presentation
    private static var loginShimController = LoginShimViewController()

    init() {
        self._trackers = State(initialValue: TrackerManager.trackers.filter { !($0 is EnhancedTracker) })
    }

    var body: some View {
        List {
            Section {
                SettingView(setting: .init(
                    key: AppSettings.tracking.updateAfterReading.key,
                    title: NSLocalizedString("UPDATE_AFTER_READING"),
                    value: .toggle(.init())
                ))
            } footer: {
                Text(NSLocalizedString("UPDATE_AFTER_READING_INFO"))
            }

            Section {
                SettingView(setting: .init(
                    key: AppSettings.tracking.autoSyncFromTracker.key,
                    title: NSLocalizedString("AUTO_SYNC_HISTORY"),
                    value: .toggle(.init())
                ))
            } footer: {
                Text(NSLocalizedString("AUTO_SYNC_HISTORY_INFO"))
            }

            Section(NSLocalizedString("TRACKERS")) {
                ForEach(trackers.indices, id: \.self) { index in
                    let tracker = trackers[index]
                    let needsRelogin = trackersNeedingRelogin.contains(tracker.id)
                    Button {
                        if tracker.isLoggedIn && !needsRelogin {
                            logoutTrackerName = tracker.name
                            showLogoutAlert = true
                        } else {
                            Task {
                                await login(to: tracker)
                            }
                        }
                    } label: {
                        HStack(spacing: 12) {
                            if let icon = tracker.icon {
                                Image(uiImage: icon)
                                    .resizable()
                                    .frame(width: iconSize, height: iconSize)
                                    .clipShape(RoundedRectangle(cornerRadius: iconCornerRadius))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: iconCornerRadius)
                                            .strokeBorder(Color(UIColor.quaternarySystemFill), lineWidth: 1)
                                    )
                            }
                            Text(tracker.name)
                                .foregroundStyle(.primary)
                                .tint(.primary)

                            Spacer()

                            if loadingTrackerId == tracker.id {
                                ProgressView()
                                    .progressViewStyle(.circular)
                            } else if needsRelogin {
                                Image(systemName: "exclamationmark.triangle.fill")
                                    .foregroundStyle(.yellow)
                            } else if tracker.isLoggedIn {
                                Image(systemName: "checkmark")
                                    .foregroundStyle(.tint)
                            }
                        }
                    }
                    .contextMenu {
                        if tracker.isLoggedIn {
                            Button {
                                Task {
                                    await login(to: tracker)
                                }
                            } label: {
                                Label(NSLocalizedString("REFRESH_LOGIN"), systemImage: "arrow.clockwise")
                            }
                        }
                    }
                }
            }

            if !komgaSources.isEmpty || !kavitaSources.isEmpty || !suwayomiSources.isEmpty {
                Section {
                    let items: [(tracker: Tracker, sources: [AidokuRunner.Source])] = [
                        (TrackerManager.komga, komgaSources),
                        (TrackerManager.kavita, kavitaSources),
                        (TrackerManager.suwayomi, suwayomiSources)
                    ]
                    ForEach(items, id: \.tracker.id) { tracker, sources in
                        if !sources.isEmpty {
                            NavigationLink(destination: enhancedTrackerPage(name: tracker.name, sources: sources)) {
                                HStack(spacing: 12) {
                                    if let icon = tracker.icon {
                                        Image(uiImage: icon)
                                            .resizable()
                                            .frame(width: iconSize, height: iconSize)
                                            .clipShape(RoundedRectangle(cornerRadius: iconCornerRadius))
                                            .overlay(
                                                RoundedRectangle(cornerRadius: iconCornerRadius)
                                                    .strokeBorder(Color(UIColor.quaternarySystemFill), lineWidth: 1)
                                            )
                                    }
                                    Text(tracker.name)
                                        .foregroundStyle(.primary)
                                        .tint(.primary)

                                    Spacer()
                                }
                            }
                        }
                    }
                } header: {
                    Text(NSLocalizedString("ENHANCED_TRACKERS"))
                } footer: {
                    Text(NSLocalizedString("ENHANCED_TRACKERS_INFO"))
                        .padding(.bottom, 8) // fix tab bar being too close to text on ios 26
                }
            }
        }
        .navigationTitle(NSLocalizedString("TRACKING"))
        .alert("Enhanced Tracking", isPresented: Binding(
            get: { trackingCoordinator.errorMessage != nil },
            set: { if !$0 { trackingCoordinator.dismissError() } }
        )) {
            Button(NSLocalizedString("OK"), role: .cancel) {
                trackingCoordinator.dismissError()
            }
        } message: {
            Text(trackingCoordinator.errorMessage ?? NSLocalizedString("UNKNOWN_ERROR"))
        }
        .alert(String(format: NSLocalizedString("LOGOUT_FROM_%@"), logoutTrackerName ?? ""), isPresented: $showLogoutAlert) {
            Button(NSLocalizedString("CANCEL"), role: .cancel) {}
            Button(NSLocalizedString("LOGOUT"), role: .destructive) {
                if let name = logoutTrackerName, let tracker = trackers.first(where: { $0.name == name }) {
                    Task {
                        // Call tracker logout to clear authentication data
                        do {
                            try await tracker.logout()

                            if let index = trackers.firstIndex(where: { $0.id == tracker.id }) {
                                trackers[index] = tracker
                            }
                        } catch {
                            LogManager.logger.error("Unable to log out from \(tracker.name) tracker: \(error)")
                            return
                        }
                        NotificationCenter.default.post(name: .updateTrackers, object: nil)
                        // Remove all tracked items for this tracker
                        await CoreDataManager.shared.container.performBackgroundTask { @Sendable context in
                            CoreDataManager.shared.removeTracks(trackerId: tracker.id, context: context)
                            try? context.save()
                        }
                    }
                }
            }
        } message: {
            Text(NSLocalizedString("TRACKER_LOGOUT_INFO"))
        }
        .onReceive(NotificationCenter.default.publisher(for: .updateSourceList)) { _ in
            Task {
                await loadEnhancedTrackerSources()
            }
        }
        .task {
            guard !loadedData else { return }

            for tracker in trackers {
                guard let oauthTracker = tracker as? OAuthTracker else { return }
                await oauthTracker.oauthClient.loadTokens()
                let needsRelogin = await oauthTracker.oauthClient.tokens?.askedForRefresh == true
                if needsRelogin {
                    trackersNeedingRelogin.insert(tracker.id)
                }
            }

            await loadEnhancedTrackerSources()

            loadedData = true
        }
    }

    func enhancedTrackerPage(name: String, sources: [AidokuRunner.Source]) -> some View {
        List {
            Section {
                ForEach(sources) { source in
                    HStack(spacing: 12) {
                        SourceIconView(sourceId: source.key, imageUrl: source.imageUrl)

                        Text(source.name)
                            .foregroundStyle(.primary)
                            .tint(.primary)

                        Spacer()

                        Toggle(isOn: stateBinding(sourceKey: source.id)) {
                            EmptyView()
                        }
                    }
                }
            } footer: {
                Text(NSLocalizedString("ENHANCED_TRACKERS_TOGGLE_INFO"))
            }
        }
        .navigationTitle(name)
    }
}

extension SettingsTrackingView {
    func loadEnhancedTrackerSources() async {
        var komgaSources: [AidokuRunner.Source] = []
        var kavitaSources: [AidokuRunner.Source] = []
        var suwayomiSources: [AidokuRunner.Source] = []
        let allSources = await SourceManager.shared.getLoadedSources()
        for source in allSources {
            if source.key.hasPrefix(KomgaSourceRunner.sourceKeyPrefix) {
                komgaSources.append(source)
            } else if source.key.hasPrefix(KavitaSourceRunner.sourceKeyPrefix) {
                kavitaSources.append(source)
            } else if source.key.hasPrefix(SuwayomiSourceRunner.sourceKeyPrefix) {
                suwayomiSources.append(source)
            }
        }
        var enhancedTrackingStates: [String: Bool] = [:]
        for source in (komgaSources + kavitaSources + suwayomiSources) {
            let trackingDisabled = UserDefaults.standard.bool(forKey: "\(source.key).disableTracking")
            enhancedTrackingStates[source.key] = !trackingDisabled
        }
        komgaSources.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        kavitaSources.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        suwayomiSources.sort { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        self.komgaSources = komgaSources
        self.kavitaSources = kavitaSources
        self.suwayomiSources = suwayomiSources
        self.enhancedTrackingStates = enhancedTrackingStates
    }

    @MainActor
    func handleEnhancedTrackingStateChange(sourceKey: String, enabled: Bool) {
        let tracker: EnhancedTracker
        if sourceKey.hasPrefix(KomgaSourceRunner.sourceKeyPrefix) {
            tracker = TrackerManager.komga
        } else if sourceKey.hasPrefix(KavitaSourceRunner.sourceKeyPrefix) {
            tracker = TrackerManager.kavita
        } else if sourceKey.hasPrefix(SuwayomiSourceRunner.sourceKeyPrefix) {
            tracker = TrackerManager.suwayomi
        } else {
            return
        }
        _ = TrackerManager.setEnhancedTrackingEnabled(sourceKey: sourceKey, enabled: enabled)
        UserDefaults.standard.set(!enabled, forKey: "\(sourceKey).disableTracking")

        let coordinator = EnhancedTrackingStateCoordinator.shared
        coordinator.setDesiredState(sourceKey: sourceKey, enabled: enabled) { sourceKey, enabled, generation in
            await Self.applyEnhancedTrackingState(
                sourceKey: sourceKey,
                enabled: enabled,
                tracker: tracker,
                generation: generation,
                coordinator: coordinator
            )
        }
    }

    @MainActor
    private static func applyEnhancedTrackingState(
        sourceKey: String,
        enabled: Bool,
        tracker: EnhancedTracker,
        generation: UInt64,
        coordinator: EnhancedTrackingStateCoordinator
    ) async {
        if enabled {
            let token = TrackerManager.enhancedTrackingToken(sourceKey: sourceKey)
            // Enable every eligible library manga. Re-check after each
            // suspension so a superseded enable stops before starting more
            // searches or registrations; an already-started register is
            // followed by the queued disable cleanup.
            let libraryManga = await CoreDataManager.shared.container.performBackgroundTask { context in
                let manga = CoreDataManager.shared.getLibraryManga(sourceKey: sourceKey, context: context)
                return manga.compactMap { $0.manga?.toNewManga() }
            }
            guard coordinator.isCurrent(sourceKey: sourceKey, generation: generation),
                  TrackerManager.isEnhancedTrackingCurrent(sourceKey: sourceKey, token: token) else { return }

            for manga in libraryManga {
                guard coordinator.isCurrent(sourceKey: sourceKey, generation: generation),
                      TrackerManager.isEnhancedTrackingCurrent(sourceKey: sourceKey, token: token) else { return }
                guard tracker.canRegister(mangaId: manga.identifier) else {
                    continue
                }
                do {
                    let items = try await tracker.search(for: manga, includeNsfw: true)
                    guard coordinator.isCurrent(sourceKey: sourceKey, generation: generation),
                          TrackerManager.isEnhancedTrackingCurrent(sourceKey: sourceKey, token: token) else { return }
                    guard let item = items.first else {
                        LogManager.logger.error("Unable to find track item from tracker \(tracker.id)")
                        continue
                    }
                    let registered = await TrackerManager.shared.register(
                        tracker: tracker,
                        manga: manga,
                        item: item,
                        enhancedTrackingToken: token
                    )
                    if !registered,
                       coordinator.isCurrent(sourceKey: sourceKey, generation: generation),
                       TrackerManager.isEnhancedTrackingCurrent(sourceKey: sourceKey, token: token) {
                        coordinator.reportError("Unable to register a title with \(tracker.name).")
                    }
                } catch {
                    LogManager.logger.error("Unable to find track item from tracker \(tracker.id): \(error)")
                    coordinator.reportError("Unable to update \(tracker.name): \(error.localizedDescription)")
                }
            }
        } else {
            // Invalidate queued page work before deletion. This operation is
            // serialized behind any in-flight register for the source.
            await TrackerManager.shared.clearPendingEnhancedTrackingUpdates(sourceKey: sourceKey)
            do {
                try await tracker.removeTrackItems(sourceKey: sourceKey)
            } catch {
                LogManager.logger.error("Unable to remove tracker items from source: \(error)")
                coordinator.reportError("Unable to remove tracked titles from \(tracker.name): \(error.localizedDescription)")
            }
        }
    }

    func login(to tracker: Tracker) async {
        if let tracker = tracker as? OAuthTracker {
            guard let url = await tracker.getAuthenticationUrl() else { return }
            let session = ASWebAuthenticationSession(url: url, callbackURLScheme: "aidoku") { callbackURL, error in
                if let error {
                    LogManager.logger.error("Tracker authentication error: \(error.localizedDescription)")
                }
                if let callbackURL {
                    Task { @MainActor in
                        let loadingIndicator = UIActivityIndicatorView(style: .medium)
                        loadingIndicator.startAnimating()

                        loadingTrackerId = tracker.id
                        await tracker.handleAuthenticationCallback(url: callbackURL)
                        loadingTrackerId = nil

                        if let index = trackers.firstIndex(where: { $0.id == tracker.id }) {
                            trackers[index] = tracker
                        }

                        if tracker.isLoggedIn {
                            await tracker.oauthClient.loadTokens()
                            trackersNeedingRelogin.remove(tracker.id)
                        }

                        NotificationCenter.default.post(name: .updateTrackers, object: nil)
                    }
                }
            }
            session.presentationContextProvider = Self.loginShimController
            session.start()
        }
    }
}

extension SettingsTrackingView {
    @MainActor
    func stateBinding(sourceKey: String) -> Binding<Bool> {
        Binding {
            enhancedTrackingStates[sourceKey, default: true]
        } set: {
            enhancedTrackingStates[sourceKey] = $0
            handleEnhancedTrackingStateChange(sourceKey: sourceKey, enabled: $0)
        }
    }
}
