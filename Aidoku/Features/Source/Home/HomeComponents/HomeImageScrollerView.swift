//
//  HomeImageScrollerView.swift
//  Aidoku
//
//  Created by Skitty on 5/12/25.
//

import AidokuRunner
import SwiftUI
import SafariServices

struct HomeImageScrollerView: View {
    let source: AidokuRunner.Source
    let component: HomeComponent
    let partial: Bool

    private let links: [HomeComponent.Value.Link]
    private let autoScrollInterval: TimeInterval?
    private let width: CGFloat?
    private let height: CGFloat?

    @State private var currentPage: Int? = 0
    @Environment(\.scenePhase) private var scenePhase

    private struct AutoScrollState: Equatable {
        let page: Int?
        let phase: ScenePhase
        let count: Int
        let interval: TimeInterval?
    }

    @EnvironmentObject private var path: NavigationCoordinator

    init(
        source: AidokuRunner.Source,
        component: HomeComponent,
        partial: Bool = false
    ) {
        self.source = source
        self.component = component
        self.partial = partial
        guard case let .imageScroller(links, autoScrollInterval, width, height) = component.value else {
            fatalError("invalid component type")
        }
        self.links = links
        self.autoScrollInterval = autoScrollInterval
        self.width = width.flatMap(CGFloat.init)
        self.height = height.flatMap(CGFloat.init)
    }

    var body: some View {
        VStack(alignment: .leading) {
            if let title = component.title {
                TitleView(
                    title: title,
                    subtitle: component.subtitle
                )
            }

            if partial && links.isEmpty {
                PlaceholderHomeImageScrollerView.mainView
                    .redacted(reason: .placeholder)
                    .shimmering()
            } else {
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 16) {
                        ForEach(links.indices, id: \.self) { offset in
                            let link = links[offset]
                            let label = VStack(alignment: .leading) {
                                MangaCoverView(
                                    source: source,
                                    coverImage: link.imageUrl ?? "",
                                    width: width,
                                    height: height ?? 140,
                                    placeholder: "BannerPlaceholder"
                                )
                            }
                            if let value = link.value {
                                Button {
                                    switch value {
                                        case .url(let urlString):
                                            guard
                                                let url = URL(string: urlString),
                                                url.scheme == "http" || url.scheme == "https"
                                            else { return }
                                            path.present(SFSafariViewController(url: url))
                                        case .listing(let listing):
                                            path.push(SourceListingViewController(source: source, listing: listing))
                                        case .manga(let manga):
                                            path.push(MangaViewController(source: source, manga: manga, parent: path.rootViewController))
                                    }
                                } label: {
                                    label
                                }
                                .foregroundStyle(.primary)
                                .buttonStyle(.borderless)
                            } else {
                                label
                            }
                        }
                    }
                    .padding(.horizontal)
                    .scrollTargetLayoutPlease()
                }
                .scrollViewAlignedPlease()
                .scrollPositionPlease(id: $currentPage, anchor: .leading)

                // A page change restarts one cancellable delay. Disappearing
                // or entering the background cancels it; no publisher chains
                // accumulate as the user scrolls through the banners.
                .task(id: AutoScrollState(page: currentPage, phase: scenePhase, count: links.count, interval: autoScrollInterval)) {
                    guard scenePhase == .active, links.count > 1,
                          let interval = autoScrollInterval, interval.isFinite, interval > 0
                    else { return }
                    do {
                        try await Task.sleep(nanoseconds: UInt64(max(1, min(interval, 86_400)) * 1_000_000_000))
                    } catch {
                        return
                    }
                    guard !Task.isCancelled else { return }
                    withAnimation {
                        currentPage = ((currentPage ?? 0) + 1) % links.count
                    }
                }
            }
        }
    }
}

struct PlaceholderHomeImageScrollerView: View {
    var showTitle: Bool = false

    var body: some View {
        VStack(alignment: .leading) {
            if showTitle {
                Text("Loading")
                    .font(.title3)
                    .fontWeight(.semibold)
                    .lineLimit(1)
                    .padding(.horizontal)
            }

            Self.mainView
        }
        .redacted(reason: .placeholder)
        .shimmering()
    }

    static var mainView: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(alignment: .top, spacing: 16) {
                ForEach(0..<20) { _ in
                    Rectangle()
                        .fill(Color(.secondarySystemFill))
                        .frame(width: 140 * 3/2, height: 140)
                        .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                }
            }
            .padding(.horizontal)
        }
    }
}

#Preview {
    VStack {
        HomeImageScrollerView(
            source: .demo(),
            component: .init(
                title: "Title",
                value: .imageScroller(
                    links: [.init(title: "", imageUrl: "https://aidoku.app/images/icon.png", value: .url("https://aidoku.app"))],
                    autoScrollInterval: nil
                )
            )
        )
        PlaceholderHomeImageScrollerView()
    }
    .padding()
}
