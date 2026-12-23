import SwiftUI
import TreesCore

struct MainView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var icons
    @FocusState private var isSearching: Bool

    var body: some View {
        @Bindable var model = model
        TimelineView(.periodic(from: .now, by: 30)) { timeline in
            content
                .navigationTitle("Trees")
                .navigationSubtitle(model.subtitle(now: timeline.date))
        }
        .frame(minWidth: 380, minHeight: 320)
        .searchable(text: $model.query, placement: .toolbar, prompt: "Search")
        .searchFocused($isSearching)
        .focusedSceneValue(\.search, $isSearching)
        .containerBackground(Color.window, for: .window)
        .dropDestination(for: URL.self) { urls, _ in
            model.add(urls)
            return true
        }
        .alert(model.failure?.title ?? "", isPresented: Binding { model.failure != nil } set: { if !$0 { model.failure = nil } }) {
            Button("OK") {}
        } message: {
            Text(model.failure?.detail ?? "")
        }
    }

    @ViewBuilder private var content: some View {
        if model.folders.isEmpty {
            ContentUnavailableView {
                Label("Add your repositories", systemImage: "tree")
            } description: {
                Text("Choose the folder that holds your repositories, or drop it here.")
            } actions: {
                Button("Choose Folder…") { model.chooseFolders() }.buttonStyle(.borderedProminent)
            }
        } else if model.items.isEmpty {
            if model.hasScanned {
                ContentUnavailableView {
                    Label("No repositories found", systemImage: "tree")
                } description: {
                    Text("Trees looked in \(model.folders.map { ($0 as NSString).abbreviatingWithTildeInPath }.formatted()).")
                } actions: {
                    Button("Choose Another Folder…") { model.chooseFolders() }
                }
            } else {
                ProgressView()
            }
        } else if model.cards.isEmpty && model.tiles.isEmpty {
            ContentUnavailableView.search(text: model.query)
        } else {
            repositories
        }
    }

    private var repositories: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if model.cards.isEmpty && model.query.isEmpty && !model.isReading { AllPushed() }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 290), spacing: 14)], spacing: 14) {
                    ForEach(model.cards) { RepoCard(item: $0, icons: icons) }
                }
                if !model.tiles.isEmpty {
                    Text("Up to date")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .padding(EdgeInsets(top: model.cards.isEmpty ? 4 : 22, leading: 4, bottom: 8, trailing: 0))
                        .accessibilityAddTraits(.isHeader)
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 4)], spacing: 4) {
                        ForEach(model.tiles) { RepoTile(item: $0, icons: icons) }
                    }
                }
            }
            .padding(EdgeInsets(top: 8, leading: 20, bottom: 20, trailing: 20))
            // Follows the repositories, not the search, whose results appear at once.
            .animation(reduceMotion ? nil : .snappy(duration: 0.35), value: model.items.filter(\.isCard).map(\.id))
        }
        .background { Color.clear.contentShape(.rect).onTapGesture { model.selectedID = nil } }
    }
}

extension FocusedValues {
    /// Moves the cursor to the search field.
    @Entry var search: FocusState<Bool>.Binding?
}

private struct AllPushed: View {
    var body: some View {
        VStack(spacing: 4) {
            GitTree().frame(width: 150, height: 126).padding(.bottom, 12)
            Text("Everything is pushed").font(.system(size: 20, weight: .bold))
            Text("No local work left on this Mac.").foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(EdgeInsets(top: 22, leading: 0, bottom: 34, trailing: 0))
        .accessibilityElement(children: .combine)
    }
}

/// The tree of the app icon, in the accent color.
private struct GitTree: View {
    var body: some View {
        Canvas { context, size in
            context.scaleBy(x: size.width / 400, y: size.width / 400)
            context.translateBy(x: -60, y: -60)
            let wood = Path {
                $0.move(to: CGPoint(x: 256, y: 386)); $0.addLine(to: CGPoint(x: 256, y: 160))
                $0.move(to: CGPoint(x: 256, y: 386)); $0.addCurve(to: CGPoint(x: 130, y: 262), control1: CGPoint(x: 256, y: 326), control2: CGPoint(x: 130, y: 350))
                $0.move(to: CGPoint(x: 256, y: 340)); $0.addCurve(to: CGPoint(x: 396, y: 238), control1: CGPoint(x: 256, y: 300), control2: CGPoint(x: 396, y: 316))
            }
            context.stroke(wood, with: .color(.secondary), style: StrokeStyle(lineWidth: 20, lineCap: .round))
            for (x, y, r) in [(256.0, 156.0, 84.0), (130, 252, 58), (396, 232, 58)] {
                context.fill(Path(ellipseIn: CGRect(x: x - r, y: y - r, width: 2 * r, height: 2 * r)), with: .color(.accentColor))
            }
        }
        .accessibilityHidden(true)
    }
}
