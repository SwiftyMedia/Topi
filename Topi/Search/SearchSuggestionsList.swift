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
            List {
                if trimmed.isEmpty {
                    Section {
                        ForEach(recents.queries, id: \.self) { recentRow($0) }
                    } header: {
                        HStack {
                            Text("Recent")
                            Spacer()
                            Button("Clear") { confirmClear = true }
                                .font(.system(size: 14, weight: .medium))
                                .buttonStyle(.borderless)
                        }
                    }
                } else {
                    ForEach(matchingRecents, id: \.self) { recentRow($0) }
                    ForEach(liveSuggestions, id: \.self) { suggestion in
                        row(suggestion, icon: "magnifyingglass")
                    }
                }
            }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
            .scrollDismissesKeyboard(.immediately)
            .confirmationDialog("Clear recent searches?", isPresented: $confirmClear, titleVisibility: .visible) {
                Button("Clear All", role: .destructive) { recents.clear() }
            } message: {
                Text("They're only kept on this device.")
            }
        }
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
        row(query, icon: "clock.arrow.circlepath")
            .swipeActions {
                Button("Remove", systemImage: "trash", role: .destructive) {
                    recents.remove(query)
                }
            }
            .contextMenu {
                Button("Remove from Recent", systemImage: "trash", role: .destructive) {
                    recents.remove(query)
                }
            }
    }

    private func row(_ query: String, icon: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon)
                .font(.system(size: 16))
                .foregroundStyle(TopiTheme.textSecondary)
                .frame(width: 22)
            highlighted(query)
                .font(.system(size: 16))
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            Button {
                onFill(query)
            } label: {
                Image(systemName: "arrow.up.left")
                    .font(.system(size: 15))
                    .foregroundStyle(TopiTheme.textSecondary)
                    .frame(width: 36, height: 36)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Edit “\(query)”")
        }
        .contentShape(Rectangle())
        .onTapGesture { onSearch(query) }
        .listRowBackground(Color.clear)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { onSearch(query) }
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
