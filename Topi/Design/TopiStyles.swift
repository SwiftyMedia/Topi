//
//  TopiStyles.swift
//  Topi
//
//  Created by 686udjie on 04/12/2026.
//

import SwiftUI

// MARK: - Buttons

/// A Liquid Glass capsule for chips and secondary actions; the current one is red; group in `TopiChipRow`
struct TopiChipStyle: ButtonStyle {
    var isSelected = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.topiChip)
            .lineLimit(1)
            .foregroundStyle(isSelected ? Color.white : Color.primary)
            .padding(.horizontal, 14)
            .frame(height: TopiTheme.chipHeight)
            .contentShape(Capsule())
            .contentShape(.hoverEffect, Capsule())
            .hoverEffect(.highlight)
            .glassEffect(.regular.tint(isSelected ? TopiTheme.accent : nil).interactive(), in: .capsule)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == TopiChipStyle {
    static var topiChip: TopiChipStyle { TopiChipStyle() }
    static func topiChip(selected: Bool) -> TopiChipStyle { TopiChipStyle(isSelected: selected) }
}

/// A side-scrolling row of glass chips in one container so neighbours blend; glass can spill past the edges
struct TopiChipRow<Content: View>: View {
    var verticalPadding: CGFloat = 0
    @ViewBuilder let content: Content

    var body: some View {
        ScrollView(.horizontal) {
            GlassEffectContainer(spacing: 8) {
                HStack(spacing: 8) {
                    content
                }
            }
            .padding(.horizontal, TopiTheme.pagePadding)
            .padding(.vertical, verticalPadding)
        }
        .scrollClipDisabled()
        .scrollIndicators(.hidden)
    }
}

/// The high-contrast glass pill for a page's main action (Subscribe, Sign In): white in dark mode, else black
struct TopiProminentStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold))
            .foregroundStyle(TopiTheme.onChipSelected)
            .padding(.horizontal, 18)
            .frame(height: TopiTheme.pillHeight)
            .contentShape(Capsule())
            .glassEffect(.regular.tint(TopiTheme.chipSelected).interactive(), in: .capsule)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == TopiProminentStyle {
    static var topiProminent: TopiProminentStyle { TopiProminentStyle() }
}

/// A round glass button for a lone icon
struct TopiGlassIconStyle: ButtonStyle {
    let size: CGFloat

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(Color.primary)
            .frame(width: size, height: size)
            .contentShape(Circle())
            .glassEffect(.regular.interactive(), in: .circle)
            .scaleEffect(configuration.isPressed ? 0.94 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}

extension ButtonStyle where Self == TopiGlassIconStyle {
    static func topiGlassIcon(size: CGFloat) -> TopiGlassIconStyle { TopiGlassIconStyle(size: size) }
}

// MARK: - Glass

extension Glass {
    /// Glass over video: tinted dark so light glass doesn't hide the white icons on a bright frame
    static var topiPlayer: Glass { .regular.tint(.black.opacity(0.45)) }
}

extension View {
    /// A glass card for grouped content: shelves, the comments teaser
    func topiGlassCard(cornerRadius: CGFloat = 16, interactive: Bool = false) -> some View {
        glassEffect(.regular.interactive(interactive), in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
    }
}
