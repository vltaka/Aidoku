//
//  FavoriteBurstModifier.swift
//  Aidoku
//
//  Long-press to favorite (glak): pressing an author name or a tag toggles
//  its favorite state, and a heart pops up right where the finger is as
//  the confirmation — filled when the favorite is added, outlined when
//  it is removed.
//

import SwiftUI

struct FavoriteBurstModifier: ViewModifier {
    let kind: FavoriteStore.Kind
    let sourceKey: String
    let name: String

    @State private var burstAdded: Bool?
    @State private var burstVisible = false

    func body(content: Content) -> some View {
        content
            .overlay {
                if burstVisible, let burstAdded {
                    Image(systemName: burstAdded ? "heart.fill" : "heart")
                        .font(.system(size: 30, weight: .bold))
                        .foregroundStyle(burstAdded ? Color.pink : Color.secondary)
                        .shadow(color: .black.opacity(0.25), radius: 4)
                        .transition(.scale(scale: 0.4).combined(with: .opacity))
                        .allowsHitTesting(false)
                }
            }
            .onLongPressGesture(minimumDuration: 0.45) {
                let added = FavoriteStore.shared.toggle(kind: kind, sourceKey: sourceKey, name: name)
                withAnimation(.spring(response: 0.35, dampingFraction: 0.55)) {
                    burstAdded = added
                    burstVisible = true
                }
                Task {
                    try? await Task.sleep(nanoseconds: 900_000_000)
                    withAnimation(.easeOut(duration: 0.25)) {
                        burstVisible = false
                    }
                }
            }
    }
}

extension View {
    /// Long-pressing toggles the favorite for this author/tag, with a heart
    /// burst at the pressed spot as confirmation.
    func favoriteBurst(kind: FavoriteStore.Kind, sourceKey: String, name: String) -> some View {
        modifier(FavoriteBurstModifier(kind: kind, sourceKey: sourceKey, name: name))
    }
}
