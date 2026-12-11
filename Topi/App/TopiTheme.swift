//
//  TopiTheme.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

import SwiftUI
import UIKit

/// Topi's design tokens: colors, spacing, radii and type, in one place so
/// every screen shares the same look.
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

    // MARK: - Colors

    /// Page background: true black in dark mode, so pages run seamlessly
    /// into the black video frame.
    static let background = dynamic(dark: 0x000000, light: 0xFFFFFF)
    /// Cards and grouped surfaces that sit on the background.
    static let surface = dynamic(dark: 0x161618, light: 0xF4F4F6)
    /// Sheets, menus, raised surfaces.
    static let raised = dynamic(dark: 0x1E1E21, light: 0xFFFFFF)
    /// Chips and pill buttons.
    static let chip = dynamic(dark: 0x232326, light: 0xEDEDF0)
    /// Selected chip / subscribe pill.
    static let chipSelected = dynamic(dark: 0xF5F5F7, light: 0x0F0F0F)
    static let onChipSelected = dynamic(dark: 0x0F0F0F, light: 0xFFFFFF)
    /// Links, "N replies".
    static let link = dynamic(dark: 0x3EA6FF, light: 0x065FD4)
    /// Secondary text: meta lines, captions.
    static let textSecondary = dynamic(dark: 0x9C9CA3, light: 0x606066)
    /// Tertiary text: timestamps, hints.
    static let textTertiary = dynamic(dark: 0x6B6B72, light: 0x8E8E93)
    static let divider = dynamicAlpha(dark: 0.10, light: 0.08)
    /// Hairline outline on images, so dark thumbnails keep an edge.
    static let outline = dynamicAlpha(dark: 0.08, light: 0.06)

    /// Brand red: progress, the logo mark, selected states.
    static let accent = Color(.sRGB, red: 1, green: 0, blue: 0.2, opacity: 1)
    /// Trop's red (#E83838), for the bell and picture above tab titles
    static let toolbarRed = Color(.sRGB, red: 0xE8 / 255, green: 0x38 / 255, blue: 0x38 / 255, opacity: 1)
    /// Brand red (LIVE badge, logo mark).
    static let red = accent
    /// Seek/progress red.
    static let progress = accent
    static let liveRed = Color(.sRGB, red: 0.85, green: 0, blue: 0.1, opacity: 1)
    /// Duration badge scrim.
    static let badge = Color.black.opacity(0.75)

    // MARK: - Metrics

    /// Side margin of every page.
    static let pagePadding: CGFloat = 16
    /// Space between stacked feed cards.
    static let feedSpacing: CGFloat = 24
    static let topBarHeight: CGFloat = 48
    static let navBarHeight: CGFloat = 48
    static let chipHeight: CGFloat = 34
    static let chipRadius: CGFloat = 10
    static let pillHeight: CGFloat = 36
    /// Thumbnails in feeds and rows.
    static let thumbRadius: CGFloat = 14
    /// Small thumbnails (rows, the mini player).
    static let smallThumbRadius: CGFloat = 10
    /// Cards and grouped surfaces.
    static let cardRadius: CGFloat = 20
    static let rowThumbWidth: CGFloat = 168
    static let feedAvatar: CGFloat = 36
}

// MARK: - Type

extension Font {
    /// Page and sheet titles.
    static let topiLargeTitle = Font.system(size: 30, weight: .bold)
    /// Section headers ("Up next", "Comments").
    static let topiSection = Font.system(size: 20, weight: .bold)
    /// Video titles in feeds and on the watch page.
    static let topiTitle = Font.system(size: 15, weight: .semibold)
    /// The watch page's own title.
    static let topiWatchTitle = Font.system(size: 18, weight: .bold)
    /// Body copy: descriptions, comments.
    static let topiBody = Font.system(size: 15)
    /// Meta lines under titles.
    static let topiMeta = Font.system(size: 13)
    /// Chips, small buttons.
    static let topiChip = Font.system(size: 14, weight: .semibold)
    /// Badges on thumbnails.
    static let topiBadge = Font.system(size: 11, weight: .semibold)
}

/// Light haptic feedback for taps that change state; silent when haptics
/// are off in Settings.
enum TopiHaptics {
    static func selection() {
        guard TopiSettings.shared.hapticsOn else { return }
        UISelectionFeedbackGenerator().selectionChanged()
    }

    static func impact(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        guard TopiSettings.shared.hapticsOn else { return }
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }
}
