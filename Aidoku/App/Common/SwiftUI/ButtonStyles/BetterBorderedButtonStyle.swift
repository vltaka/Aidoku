//
//  BetterBorderedButtonStyle.swift
//  Aidoku
//
//  Created by Skitty on 5/11/25.
//

import SwiftUI

// same as BorderedButtonStyle, but with a different background color
struct BetterBorderedButtonStyle: ButtonStyle {
    @Environment(\.colorScheme) private var colorScheme

    func makeBody(configuration: Configuration) -> some View {
        let backgroundOpacity = configuration.isPressed ? (colorScheme == .dark ? 1.4 : 0.65) : 1
        let labelOpacity = configuration.isPressed && colorScheme == .light ? 0.75 : 1
        let foregroundColor = configuration.isPressed && colorScheme == .dark
            ? Color(uiColor: .accent).mix(with: .white, by: 0.1)
            : Color.accentColor

        HStack {
            configuration.label
                .opacity(labelOpacity)
        }
        .padding(EdgeInsets(top: 7, leading: 12, bottom: 7, trailing: 12))
        .foregroundStyle(foregroundColor)
        .background(Color(uiColor: .tertiarySystemFill).opacity(backgroundOpacity))
        .clipShape(RoundedRectangle(cornerRadius: 8))
    }
}

private extension Color {
    func mix(with color: Color, by percentage: Double) -> Color {
        let clampedPercentage = min(max(percentage, 0), 1)

        var red1: CGFloat = 0
        var green1: CGFloat = 0
        var blue1: CGFloat = 0
        var alpha1: CGFloat = 0
        var red2: CGFloat = 0
        var green2: CGFloat = 0
        var blue2: CGFloat = 0
        var alpha2: CGFloat = 0

        guard
            UIColor(self).getRed(&red1, green: &green1, blue: &blue1, alpha: &alpha1),
            UIColor(color).getRed(&red2, green: &green2, blue: &blue2, alpha: &alpha2)
        else { return self }

        let red = (1 - clampedPercentage) * red1 + clampedPercentage * red2
        let green = (1 - clampedPercentage) * green1 + clampedPercentage * green2
        let blue = (1 - clampedPercentage) * blue1 + clampedPercentage * blue2
        let alpha = (1 - clampedPercentage) * alpha1 + clampedPercentage * alpha2

        return Color(red: red, green: green, blue: blue, opacity: alpha)
    }
}
