//
//  Headers.swift
//  Topi
//
//  Created by 686udjie on 04/12/2026.
//

import SwiftUI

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
