import SwiftUI

struct ExploreView: View {
    @Environment(AppModel.self) private var app
    @State private var topic = ExploreTopic.music
    @State private var pages: [ExploreTopic: FeedPage] = [:]
    @State private var failed: Set<ExploreTopic> = []
    @Namespace private var glass

    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 36) {
                topicBar
                if let page = pages[topic] {
                    ForEach(page.sections) { section in
                        FeedSectionView(section: section)
                    }
                } else if failed.contains(topic) {
                    ErrorBanner(message: "\(topic.title) didn't load.") { Task { await load(topic, force: true) } }
                        .padding(.horizontal, 28)
                } else {
                    LoadingGrid().padding(.horizontal, 28)
                }
            }
            .padding(.vertical, 16)
            .padding(.bottom, 120)
        }
        .scrollEdgeEffectStyle(.soft, for: .top)
        .refreshable { await load(topic, force: true) }
        .navigationTitle("Explore")
        .toolbarTitleDisplayMode(.inlineLarge)
        .mainToolbar(app)
        .lumenBackground()
        .task(id: topic) { await load(topic) }
    }

    /// Topic picker whose selection is a glass blob that flows between chips.
    private var topicBar: some View {
        ScrollView(.horizontal) {
            GlassEffectContainer(spacing: 14) {
                HStack(spacing: 12) {
                    ForEach(ExploreTopic.allCases) { t in
                        let on = t == topic
                        Button {
                            withAnimation(.spring(response: 0.45, dampingFraction: 0.8)) { topic = t }
                        } label: {
                            Label(t.title, systemImage: t.symbol)
                                .font(.headline)
                                .padding(.horizontal, 18)
                                .padding(.vertical, 12)
                                .foregroundStyle(on ? Color.white : Color.primary)
                                .glassEffect(on ? .regular.tint(Color.lumenAccent).interactive() : .regular.interactive(), in: .capsule)
                                .glassEffectID(t.id, in: glass)
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(on ? .isSelected : [])
                    }
                }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 4)
        }
        .scrollIndicators(.hidden)
    }

    private func load(_ topic: ExploreTopic, force: Bool = false) async {
        guard force || pages[topic] == nil else { return }
        failed.remove(topic)
        do {
            let page = try await InnerTube.shared.feed(topic.browseID)
            pages[topic] = page
            app.library.adsBlockedTotal += page.adsBlocked
        } catch {
            failed.insert(topic)
        }
    }
}
