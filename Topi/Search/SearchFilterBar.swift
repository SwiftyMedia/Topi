//
//  SearchFilterBar.swift
//  Topi
//
//  Created by 686udjie on 04/12/2026.
//

import SwiftUI
import SwiftyTube

/// Result-type chips: All, then each kind of result; Shorts only while they're shown
struct SearchFilterBar: View {
    let options: YouTubeSearchOptions
    let onChange: (YouTubeSearchOptions) -> Void

    var body: some View {
        TopiChipRow(verticalPadding: 8) {
            chip("All", selected: options.type == nil) { onChange(options.setting(\.type, to: nil)) }
            ForEach(YouTubeSearchModel.visibleResultTypes, id: \.self) { type in
                chip(type.title, selected: options.type == type) { onChange(options.setting(\.type, to: type)) }
            }
        }
        .background(TopiTheme.background)
    }

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(title, action: action)
            .buttonStyle(.topiChip(selected: selected))
            .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Upload date, duration and sort, beside the search field like Trop's sort button; red while any is set
struct SearchFiltersButton: View {
    let options: YouTubeSearchOptions
    let onChange: (YouTubeSearchOptions) -> Void

    var body: some View {
        Menu {
            if allowsUploadDate {
                Picker("Upload date", selection: binding(\.uploadDate)) {
                    Text("Any time").tag(YouTubeSearchUploadDate?.none)
                    ForEach(YouTubeSearchUploadDate.allCases, id: \.self) { date in
                        Text(date.title).tag(Optional(date))
                    }
                }
                .pickerStyle(.menu)
            }
            if allowsDuration {
                Picker("Duration", selection: binding(\.duration)) {
                    Text("Any length").tag(YouTubeSearchDuration?.none)
                    ForEach([YouTubeSearchDuration.short, .medium, .long], id: \.self) { duration in
                        Text(duration.title).tag(Optional(duration))
                    }
                }
                .pickerStyle(.menu)
            }
            // YouTube ignores the rating and upload-date sorts now.
            Picker("Sort by", selection: binding(\.sort)) {
                Text("Relevance").tag(YouTubeSearchSortOrder.relevance)
                Text("Popularity").tag(YouTubeSearchSortOrder.viewCount)
            }
            .pickerStyle(.menu)

            if activeExtras > 0 {
                Divider()
                Button("Reset Filters", systemImage: "arrow.counterclockwise") {
                    var reset = options
                    reset.uploadDate = nil
                    reset.duration = nil
                    reset.sort = .relevance
                    onChange(reset)
                }
            }
        } label: {
            Image(systemName: "slider.horizontal.3")
                .font(.system(size: 16, weight: .medium))
                .foregroundStyle(activeExtras > 0 ? Color.white : Color.primary)
                .frame(width: 44, height: 44)
                .contentShape(Circle())
                .glassEffect(.regular.tint(activeExtras > 0 ? TopiTheme.accent : nil).interactive(), in: .circle)
        }
        .accessibilityLabel("Filters")
        .accessibilityValue(activeExtras > 0 ? "\(activeExtras) on" : "Off")
    }

    private var allowsUploadDate: Bool {
        options.type != .channel && options.type != .playlist
    }

    private var allowsDuration: Bool {
        options.type == nil || options.type == .video || options.type == .movie
    }

    /// Filters set in the menu (the type chips don't count).
    private var activeExtras: Int {
        [options.uploadDate != nil, options.duration != nil, options.sort != .relevance].filter { $0 }.count
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<YouTubeSearchOptions, Value>) -> Binding<Value> {
        Binding(get: { options[keyPath: keyPath] }, set: { onChange(options.setting(keyPath, to: $0)) })
    }
}

private extension YouTubeSearchOptions {
    func setting<Value>(_ keyPath: WritableKeyPath<Self, Value>, to value: Value) -> Self {
        var new = self
        new[keyPath: keyPath] = value
        return new
    }
}

// MARK: - Titles

extension YouTubeSearchFilter {
    var title: String {
        switch self {
        case .video: "Videos"
        case .shorts: "Shorts"
        case .channel: "Channels"
        case .playlist: "Playlists"
        case .movie: "Movies"
        }
    }
}

extension YouTubeSearchUploadDate {
    var title: String {
        switch self {
        case .lastHour: "Last hour"
        case .today: "Today"
        case .thisWeek: "This week"
        case .thisMonth: "This month"
        case .thisYear: "This year"
        }
    }
}

extension YouTubeSearchDuration {
    var title: String {
        switch self {
        case .short: "Under 4 minutes"
        case .medium: "4–20 minutes"
        case .long: "Over 20 minutes"
        }
    }
}
