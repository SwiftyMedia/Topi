//
//  SearchFilterBar.swift
//  Topi
//
//  Created by 686udjie on 04/12/2026.
//

import SwiftUI
import SwiftyTube

/// Result-type chips plus a Filters menu for upload date, duration and sort.
struct SearchFilterBar: View {
    let options: YouTubeSearchOptions
    let onChange: (YouTubeSearchOptions) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filtersMenu
                chip("All", selected: options.type == nil) { set(\.type, nil) }
                ForEach(YouTubeSearchModel.resultTypes, id: \.self) { type in
                    chip(type.title, selected: options.type == type) { set(\.type, type) }
                }
            }
            .padding(.horizontal, TopiTheme.pagePadding)
            .padding(.vertical, 8)
        }
        .background(TopiTheme.background)
    }

    // MARK: - Filters menu

    private var filtersMenu: some View {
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
            HStack(spacing: 4) {
                Image(systemName: "slider.horizontal.3")
                if activeExtras > 0 {
                    Text("\(activeExtras)")
                        .font(.system(size: 13, weight: .semibold))
                }
            }
            .font(.system(size: 14, weight: .medium))
            .foregroundStyle(activeExtras > 0 ? TopiTheme.onChipSelected : .primary)
            .padding(.horizontal, 12)
            .frame(height: TopiTheme.chipHeight)
            .background(activeExtras > 0 ? TopiTheme.chipSelected : TopiTheme.chip,
                        in: RoundedRectangle(cornerRadius: TopiTheme.chipRadius))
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

    // MARK: - Helpers

    private func chip(_ title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(selected ? TopiTheme.onChipSelected : .primary)
                .padding(.horizontal, 12)
                .frame(height: TopiTheme.chipHeight)
                .background(selected ? TopiTheme.chipSelected : TopiTheme.chip,
                            in: RoundedRectangle(cornerRadius: TopiTheme.chipRadius))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func set<Value>(_ keyPath: WritableKeyPath<YouTubeSearchOptions, Value>, _ value: Value) {
        var new = options
        new[keyPath: keyPath] = value
        onChange(new)
    }

    private func binding<Value>(_ keyPath: WritableKeyPath<YouTubeSearchOptions, Value>) -> Binding<Value> {
        Binding(get: { options[keyPath: keyPath] }, set: { set(keyPath, $0) })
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
