//
//  Headers.swift
//  Topi
//
//  Created by 686udjie on 04/12/2026.
//

import SwiftUI

/// A section title with an optional trailing action, like "History · See all".
struct SectionHeader: View {
    let title: String
    var subtitle: String?
    var actionTitle: String?
    var action: (() -> Void)?

    var body: some View {
        HStack(alignment: .firstTextBaseline) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.topiSection)
                if let subtitle {
                    Text(subtitle)
                        .font(.topiMeta)
                        .foregroundStyle(TopiTheme.textSecondary)
                }
            }
            Spacer(minLength: 8)
            if let actionTitle, let action {
                Button(actionTitle, action: action)
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(TopiTheme.textSecondary)
                    .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, TopiTheme.pagePadding)
    }
}

/// A tab's name in large bold type at the top left, right under the status
/// bar, with any buttons (the account picture) on the same row. Tab roots
/// hide the navigation bar and put this above their content.
struct TabHeader<Trailing: View>: View {
    let title: LocalizedStringKey
    let trailing: Trailing

    init(_ title: LocalizedStringKey, @ViewBuilder trailing: () -> Trailing) {
        self.title = title
        self.trailing = trailing()
    }

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(title)
                .font(.largeTitle.bold())
                .lineLimit(1)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            trailing
        }
        .padding(.horizontal, TopiTheme.pagePadding)
        .padding(.vertical, 8)
    }
}

extension TabHeader where Trailing == EmptyView {
    init(_ title: LocalizedStringKey) {
        self.init(title) { EmptyView() }
    }
}
