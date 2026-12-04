//
//  SearchSuggestionsList.swift
//  Topi
//
//  Created by 686udjie on 04/12/2026.
//

import SwiftUI

/// What shows while you type: recent searches when the field is empty;
/// matching recents, then YouTube's suggestions, once there's text.
struct SearchSuggestionsList: View {
    let text: String
    let suggestions: [String]
    let recents: RecentSearches
    let onSearch: (String) -> Void
    /// Puts a row's text in the field to keep typing.
    let onFill: (String) -> Void

    @State private var confirmClear = false

    var body: some View {
        if trimmed.isEmpty && recents.queries.isEmpty {
            ContentUnavailableView {
                Label("Search YouTube", systemImage: "magnifyingglass")
            } description: {
                Text("Your recent searches will show up here.")
            }
        } else {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 0) {
                    if trimmed.isEmpty {
                        recentHeader
                        ForEach(recents.queries, id: \.self) { recentRow($0) }
                    } else {
                        ForEach(matchingRecents, id: \.self) { recentRow($0) }
                        ForEach(liveSuggestions, id: \.self) { suggestion in
                            row(suggestion, icon: "magnifyingglass")
                        }
                    }
                }
                .padding(.bottom, 12)
            }
            .scrollDismissesKeyboard(.immediately)
            .confirmationDialog("Clear recent searches?", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("Clear All", role: .destructive) { recents.clear() }
            } message: {
                Text("They're only kept on this device.")
            }
        }
    }

    private var recentHeader: some View {
        HStack {
            Text("Recent searches")
                .font(.headline)
            Spacer()
            Button("Clear") { confirmClear = true }
                .font(.subheadline)
                .foregroundStyle(TopiTheme.accent)
                .buttonStyle(.plain)
        }
        .padding(.horizontal, TopiTheme.pagePadding)
        .padding(.vertical, 8)
    }

    private var trimmed: String {
        text.trimmingCharacters(in: .whitespaces)
    }

    private var matchingRecents: [String] {
        recents.matching(trimmed)
    }

    /// Suggestions not already listed as a recent search.
    private var liveSuggestions: [String] {
        let shown = Set(matchingRecents.map { $0.lowercased() })
        return suggestions.filter { !shown.contains($0.lowercased()) }
    }

    private func recentRow(_ query: String) -> some View {
        row(query, icon: "clock.arrow.trianglehead.counterclockwise.rotate.90")
            .contextMenu {
                Button("Remove from Recent", systemImage: "trash", role: .destructive) {
                    recents.remove(query)
                }
            }
    }

    private func row(_ query: String, icon: String) -> some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                Image(systemName: icon)
                    .font(.system(size: 16))
                    .foregroundStyle(TopiTheme.accent)
                    .frame(width: 22)
                highlighted(query)
                    .font(.system(size: 16))
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button {
                    onFill(query)
                } label: {
                    Image(systemName: "arrow.up.left")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(TopiTheme.accent)
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Edit “\(query)”")
            }
            .padding(.horizontal, TopiTheme.pagePadding)
            .padding(.vertical, 6)
            .contentShape(Rectangle())
            .onTapGesture { onSearch(query) }
            .accessibilityElement(children: .combine)
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { onSearch(query) }

            Divider()
                .padding(.leading, TopiTheme.pagePadding + 34)
        }
    }

    /// The part you haven't typed yet in bold, as YouTube shows it.
    private func highlighted(_ query: String) -> Text {
        guard !trimmed.isEmpty,
              query.lowercased().hasPrefix(trimmed.lowercased()),
              query.count > trimmed.count else { return Text(query) }
        let split = query.index(query.startIndex, offsetBy: trimmed.count)
        return Text("\(String(query[..<split]))\(Text(String(query[split...])).bold())")
    }
}
