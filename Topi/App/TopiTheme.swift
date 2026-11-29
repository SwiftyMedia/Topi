//
//  TopiTheme.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

import SwiftUI
import UIKit

/// YouTube's color tokens (light + dark), mirroring YouPipe's YtColors.
enum TopiTheme {
    private static func dynamic(dark: UInt, light: UInt) -> Color {
        Color(uiColor: UIColor { traits in
            let hex = traits.userInterfaceStyle == .dark ? dark : light
            return UIColor(
                red: CGFloat((hex >> 16) & 0xFF) / 255,
                green: CGFloat((hex >> 8) & 0xFF) / 255,
                blue: CGFloat(hex & 0xFF) / 255,
                alpha: 1
            )
        })
    }

    private static func dynamicAlpha(dark: CGFloat, light: CGFloat) -> Color {
        Color(uiColor: UIColor { traits in
            UIColor(white: traits.userInterfaceStyle == .dark ? 1 : 0, alpha: traits.userInterfaceStyle == .dark ? dark : light)
        })
    }

    /// Page background.
    static let background = dynamic(dark: 0x0F0F0F, light: 0xFFFFFF)
    /// Sheets, menus, raised surfaces.
    static let raised = dynamic(dark: 0x212121, light: 0xFFFFFF)
    /// Chips and pill buttons.
    static let chip = dynamic(dark: 0x272727, light: 0xF2F2F2)
    /// Selected chip / subscribe pill.
    static let chipSelected = dynamic(dark: 0xF1F1F1, light: 0x0F0F0F)
    static let onChipSelected = dynamic(dark: 0x0F0F0F, light: 0xFFFFFF)
    /// Links, "N replies".
    static let link = dynamic(dark: 0x3EA6FF, light: 0x065FD4)
    /// Secondary text.
    static let textSecondary = dynamic(dark: 0xAAAAAA, light: 0x606060)
    static let divider = dynamicAlpha(dark: 0.10, light: 0.10)

    /// Brand red (LIVE badge, logo mark).
    static let red = Color(.sRGB, red: 1.0, green: 0.0, blue: 0.0, opacity: 1.0)
    /// Seek/progress red.
    static let progress = Color(.sRGB, red: 1.0, green: 0.0, blue: 0.2, opacity: 1.0)
    static let liveRed = Color(.sRGB, red: 0.8, green: 0.0, blue: 0.0, opacity: 1.0)
    /// Duration badge scrim.
    static let badge = Color.black.opacity(0.8)

    // MARK: - Metrics (YouTube dp)

    static let topBarHeight: CGFloat = 48
    static let navBarHeight: CGFloat = 48
    static let chipHeight: CGFloat = 32
    static let chipRadius: CGFloat = 8
    static let pillHeight: CGFloat = 36
    static let pagePadding: CGFloat = 12
    static let thumbRadius: CGFloat = 12
    static let rowThumbWidth: CGFloat = 160
    static let feedAvatar: CGFloat = 36
}

/// Light haptic feedback for taps that change state.
enum TopiHaptics {
    static func selection() {
        UISelectionFeedbackGenerator().selectionChanged()
    }

    static func impact(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }
}
