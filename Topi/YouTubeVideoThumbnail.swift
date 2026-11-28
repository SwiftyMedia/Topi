import SwiftUI

struct YouTubeVideoThumbnail: View {
    let url: URL?
    let placeholder: String

    var body: some View {
        AsyncImage(url: url) { phase in
            if let image = phase.image {
                image
                    .resizable()
                    .scaledToFill()
            } else {
                Rectangle()
                    .fill(.quaternary)
                    .overlay {
                        Image(systemName: placeholder)
                    }
            }
        }
    }
}
