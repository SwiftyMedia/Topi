//
//  TranscriptView.swift
//  Topi
//
//  Created by 686udjie on 28/11/2026.
//

import OSLog
import SwiftUI
import SwiftyTube

/// Timed transcript for a video, loaded lazily from the player's caption
/// tracks (`get_transcript` requires attestation, so the timedtext JSON3 URL
/// is the reliable path). For the video that's playing, the current line is
/// highlighted and followed, and tapping a line jumps there.
struct TranscriptView: View {
    let videoId: String

    @Environment(YouTubeAccountSession.self) private var session
    @Environment(TopiPlayerManager.self) private var playerManager
    @State private var tracks: [YouTubeCaptionTrack] = []
    @State private var selectedTrack: YouTubeCaptionTrack?
    @State private var segments: [YouTubeTranscriptSegment] = []
    @State private var isLoading = true
    @State private var errorMessage: String?
    /// The line playback is on.
    @State private var currentIndex: Int?
    /// Scrolls along with playback until the list is dragged.
    @State private var isFollowing = true

    private var isCurrentVideo: Bool {
        playerManager.currentVideo?.videoId == videoId
    }

    var body: some View {
        Group {
            if isLoading {
                ProgressView("Loading transcript…")
            } else if let errorMessage {
                ContentUnavailableView {
                    Label("No transcript", systemImage: "text.alignleft")
                } description: {
                    Text(errorMessage)
                }
            } else if segments.isEmpty {
                ContentUnavailableView {
                    Label("No transcript", systemImage: "text.alignleft")
                } description: {
                    Text("This video doesn’t have captions.")
                }
            } else {
                transcriptList
            }
        }
        .navigationTitle("Transcript")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if tracks.count > 1 {
                ToolbarItem(placement: .topBarTrailing) {
                    languageMenu
                }
            }
        }
        .task { await loadTracks() }
        .task(id: selectedTrack) { await loadSegments() }
        .task(id: segments.count) { await followPlayback() }
    }

    private var transcriptList: some View {
        ScrollViewReader { proxy in
            List {
                ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                    row(index: index, segment: segment)
                        .id(index)
                        .listRowBackground(index == currentIndex ? TopiTheme.chip : Color.clear)
                }
            }
            .listStyle(.plain)
            .onScrollPhaseChange { _, phase in
                if phase == .interacting {
                    isFollowing = false
                }
            }
            .onChange(of: currentIndex) { _, index in
                guard isFollowing, let index else { return }
                withAnimation { proxy.scrollTo(index, anchor: .center) }
            }
            .onAppear {
                if let currentIndex {
                    proxy.scrollTo(currentIndex, anchor: .center)
                }
            }
            .overlay(alignment: .bottom) {
                if !isFollowing, let currentIndex {
                    Button {
                        isFollowing = true
                        withAnimation { proxy.scrollTo(currentIndex, anchor: .center) }
                    } label: {
                        Label("Sync to video", systemImage: "arrow.down.to.line")
                            .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.glassProminent)
                    .padding(.bottom, 16)
                    .transition(.opacity)
                }
            }
        }
    }

    @ViewBuilder
    private func row(index: Int, segment: YouTubeTranscriptSegment) -> some View {
        let isCurrent = index == currentIndex
        let content = HStack(alignment: .top, spacing: 12) {
            Text(timestamp(segment.startMilliseconds))
                .font(.caption.monospacedDigit())
                .foregroundStyle(TopiTheme.link)
                .frame(width: 44, alignment: .leading)
            Text(segment.text)
                .font(.subheadline.weight(isCurrent ? .semibold : .regular))
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .contentShape(Rectangle())

        if isCurrentVideo {
            Button {
                playerManager.seek(to: Double(segment.startMilliseconds) / 1000)
                currentIndex = index
                isFollowing = true
            } label: {
                content
            }
            .buttonStyle(.plain)
            .accessibilityHint("Plays from here")
            .accessibilityAddTraits(isCurrent ? .isSelected : [])
        } else {
            content
        }
    }

    private var languageMenu: some View {
        Menu {
            ForEach(tracks, id: \.self) { track in
                Button {
                    selectedTrack = track
                } label: {
                    if track == selectedTrack {
                        Label(Self.label(for: track), systemImage: "checkmark")
                    } else {
                        Text(Self.label(for: track))
                    }
                }
            }
        } label: {
            Image(systemName: "globe")
        }
        .accessibilityLabel("Transcript language")
        .accessibilityValue(selectedTrack.map(Self.label(for:)) ?? "")
    }

    // MARK: - Loading

    /// The player already has the playing video's tracks; any other video
    /// fetches its own.
    private func loadTracks() async {
        if isCurrentVideo, !playerManager.captionTracks.isEmpty {
            tracks = playerManager.captionTracks
        } else {
            do {
                let playerJSON = try await session.client.player(videoId: videoId, client: .web)
                tracks = YouTubeWatchParser.captionTracks(in: playerJSON)
            } catch {
                if error is CancellationError || (error as? URLError)?.code == .cancelled { return }
                errorMessage = "The transcript couldn’t be loaded."
                isLoading = false
                TopiLog.comments.error("Transcript tracks failed for \(videoId, privacy: .public): \(error.localizedDescription, privacy: .public)")
                return
            }
        }
        guard !tracks.isEmpty else {
            errorMessage = "This video doesn’t have captions."
            isLoading = false
            return
        }
        selectedTrack = Self.preferredTrack(
            in: tracks,
            showing: isCurrentVideo ? playerManager.selectedCaptionTrack : nil
        )
    }

    private func loadSegments() async {
        guard let track = selectedTrack else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        guard let baseURL = track.baseURL,
              let urlString = YouTubeTranscript.json3URL(from: baseURL),
              let url = URL(string: urlString) else {
            errorMessage = "This video doesn’t have captions."
            return
        }
        do {
            let (data, _) = try await URLSession.shared.data(from: url)
            segments = YouTubeTranscript.segments(fromJSON3: data)
            currentIndex = nil
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { return }
            errorMessage = "The transcript couldn’t be loaded."
            TopiLog.comments.error("Transcript load failed for \(videoId, privacy: .public): \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Keeps `currentIndex` on the line playback is at.
    private func followPlayback() async {
        guard isCurrentVideo, !segments.isEmpty else { return }
        while !Task.isCancelled {
            if isCurrentVideo, let position = playerManager.playbackPosition {
                let index = Self.index(atMilliseconds: Int(position * 1000), in: segments)
                if index != currentIndex {
                    currentIndex = index
                }
            }
            try? await Task.sleep(for: .milliseconds(400))
        }
    }

    // MARK: - Helpers

    /// The captions on screen, else a written track in the device's
    /// language, else any written track, else the auto-generated one.
    static func preferredTrack(in tracks: [YouTubeCaptionTrack], showing: YouTubeCaptionTrack?) -> YouTubeCaptionTrack? {
        if let showing, tracks.contains(showing) {
            return showing
        }
        let written = tracks.filter { !$0.isAutoGenerated }
        if let language = Locale.current.language.languageCode?.identifier,
           let match = written.first(where: { $0.languageCode?.hasPrefix(language) == true }) {
            return match
        }
        return written.first ?? tracks.first
    }

    /// The last line starting at or before `milliseconds`; nil before the first.
    static func index(atMilliseconds milliseconds: Int, in segments: [YouTubeTranscriptSegment]) -> Int? {
        var low = 0
        var high = segments.count - 1
        var found: Int?
        while low <= high {
            let mid = (low + high) / 2
            if segments[mid].startMilliseconds <= milliseconds {
                found = mid
                low = mid + 1
            } else {
                high = mid - 1
            }
        }
        return found
    }

    /// YouTube's own name, which already says "(auto-generated)" when the
    /// track is; the suffix is added only when it doesn't.
    nonisolated private static func label(for track: YouTubeCaptionTrack) -> String {
        let name = track.name ?? track.languageCode ?? "Captions"
        guard track.isAutoGenerated, !name.localizedCaseInsensitiveContains("auto") else { return name }
        return "\(name) (auto-generated)"
    }

    private func timestamp(_ milliseconds: Int) -> String {
        let totalSeconds = milliseconds / 1000
        let hours = totalSeconds / 3600
        let minutes = (totalSeconds % 3600) / 60
        let seconds = totalSeconds % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, seconds)
            : String(format: "%d:%02d", minutes, seconds)
    }
}
