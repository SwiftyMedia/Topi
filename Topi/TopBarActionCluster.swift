import SwiftUI
import SwiftyTube

struct TopBarActionCluster: View {
    @Environment(YouTubeAccountSession.self) private var session

    var body: some View {
        HStack(spacing: 10) {
            NavigationLink {
                SubscriptionsView()
            } label: {
                Image(systemName: "bell")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 34, height: 34)
            }
            .glassEffect(.regular.interactive(), in: .circle)

            NavigationLink {
                YouTubeSearchView()
            } label: {
                Image(systemName: "magnifyingglass")
                    .font(.subheadline.weight(.semibold))
                    .frame(width: 34, height: 34)
            }
            .glassEffect(.regular.interactive(), in: .circle)

            Button {
                session.isShowingAccountSheet = true
            } label: {
                accountAvatar
                    .frame(width: 34, height: 34)
                    .clipShape(Circle())
            }
            .glassEffect(.regular.interactive(), in: .circle)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private var accountAvatar: some View {
        if case .signedIn(let account) = session.state,
           let thumbnailUrl = account.thumbnailUrl,
           let url = URL(string: thumbnailUrl) {
            AsyncImage(url: url) { phase in
                if let image = phase.image {
                    image.resizable().scaledToFill()
                } else {
                    fallbackAvatar
                }
            }
        } else {
            fallbackAvatar
        }
    }

    private var fallbackAvatar: some View {
        Circle()
            .fill(.quaternary)
            .overlay {
                Image(systemName: "person.fill")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
    }
}
