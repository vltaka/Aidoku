//
//  SourceHomeSkeletonView.swift
//  Aidoku
//
//  Created by Skitty on 4/1/25.
//

import AidokuRunner
import SwiftUI

struct SourceHomeSkeletonView: View {
    let source: AidokuRunner.Source

    @State private var components: [[Int]]

    init(source: AidokuRunner.Source) {
        self.source = source
        let storedComponents = UserDefaults.standard.array(forKey: "\(source.key).homeComponents") as? [Int]
        let validComponents = storedComponents?.chunked(into: 2).compactMap { component -> [Int]? in
            guard component.count == 2, (0...6).contains(component[0]) else { return nil }
            guard component[0] == 3 || component[0] == 4 else { return component }
            guard component[1] >= 0 else { return nil }
            return [component[0], min(component[1], 100)]
        } ?? []
        if !validComponents.isEmpty {
            self._components = .init(initialValue: validComponents)
        } else {
            // fall back to default skeleton layout when the cached value is
            // absent or was written incompletely.
            self._components = .init(initialValue: [[1, 0], [3, 5], [2, 0]])
        }
    }

    var body: some View {
        VStack(spacing: 24) {
            ForEach(components.indices, id: \.self) { idx in
                switch components[idx][0] {
                    case 0:
                        PlaceholderHomeImageScrollerView()
                    case 1:
                        PlaceholderMangaHomeBigScroller()
                    case 2:
                        PlaceholderMangaScroller()
                    case 3, 4:
                        PlaceholderMangaHomeList(itemCount: components[idx][1])
                    case 5:
                        PlaceholderHomeFiltersView()
                    case 6:
                        PlaceholderHomeLinksView()
                    default:
                        EmptyView()
                }
            }
        }
    }
}

#Preview {
    SourceHomeSkeletonView(source: .demo())
        .padding()
}
