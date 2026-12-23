import SwiftUI
import TreesCore

struct MainView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @AppStorage(AppFont.familyKey) private var fontFamily = ""
    @AppStorage(AppFont.sizeKey) private var fontSize = AppFont.defaultSize
    @AppStorage(AppFont.weightKey) private var fontWeight = TextWeight.regular
    @Namespace private var icons
    @FocusState private var isSearching: Bool

    private var appFont: AppFont { AppFont(family: fontFamily, size: fontSize, weight: fontWeight) }

    var body: some View {
        @Bindable var model = model
        TimelineView(.periodic(from: .now, by: 30)) { timeline in
            content
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .toolbar { WindowTitle(model: model, subtitle: model.subtitle(now: timeline.date), appFont: appFont) }
        }
        // The system title is bold, so the window shows its own.
        .navigationTitle("Trees")
        .toolbar(removing: .title)
        .environment(\.appFont, appFont)
        .frame(minWidth: 380, minHeight: 320)
        .searchable(text: $model.query, placement: .toolbar, prompt: "Search")
        .searchFocused($isSearching)
        .focusedSceneValue(\.search, $isSearching)
        .containerBackground(Color.window, for: .window)
        .dropDestination(for: URL.self) { urls, _ in
            model.add(urls)
            return true
        }
        .sheet(item: $model.signInRequest) { SignInView(request: $0).environment(\.appFont, appFont) }
        .alert(model.failure?.title ?? "", isPresented: Binding { model.failure != nil } set: { if !$0 { model.failure = nil } }) {
            Button("OK") {}
        } message: {
            Text(model.failure?.detail ?? "")
        }
    }

    @ViewBuilder private var content: some View {
        if model.folders.isEmpty {
            ContentUnavailableView {
                PlaceholderTitle(text: "Add your repositories", symbol: "tree")
            } description: {
                Text("Choose the folder that holds your repositories, or drop it here.")
            } actions: {
                Button("Choose Folder…") { model.chooseFolders() }.buttonStyle(.borderedProminent)
            }
        } else if model.items.isEmpty {
            if model.hasScanned {
                ContentUnavailableView {
                    PlaceholderTitle(text: "No repositories found", symbol: "tree")
                } description: {
                    Text("Trees looked in \(model.folders.map { ($0 as NSString).abbreviatingWithTildeInPath }.formatted()).")
                } actions: {
                    Button("Choose Another Folder…") { model.chooseFolders() }
                }
            } else {
                ProgressView()
            }
        } else if model.cards.isEmpty && model.tiles.isEmpty {
            ContentUnavailableView {
                PlaceholderTitle(text: "No results for “\(model.query)”", symbol: "magnifyingglass")
            } description: {
                Text("Search looks at repository and branch names.")
            }
        } else {
            repositories
        }
    }

    private var repositories: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if model.cards.isEmpty && model.query.isEmpty && !model.isReading { AllPushed() }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 290 * appFont.layoutScale), spacing: 14)], spacing: 14) {
                    ForEach(model.cards) { RepoCard(item: $0, icons: icons) }
                }
                // Without a fetch there is no telling whether these are up to date.
                tiles("No local work, could not be fetched", model.tiles.filter { $0.fetchError != nil })
                tiles("Up to date", model.tiles.filter { $0.fetchError == nil })
            }
            .padding(EdgeInsets(top: 8, leading: 20, bottom: 20, trailing: 20))
            // Follows the repositories, not the search, whose results appear at once.
            .animation(reduceMotion ? nil : .snappy(duration: 0.35), value: model.items.filter(\.isCard).map(\.id))
        }
        .background { Color.clear.contentShape(.rect).onTapGesture { model.selectedID = nil } }
    }

    @ViewBuilder private func tiles(_ title: String, _ items: [RepoItem]) -> some View {
        if !items.isEmpty {
            Text(title)
                .appFont(.body)
                .foregroundStyle(.secondary)
                .padding(EdgeInsets(top: 22, leading: 4, bottom: 8, trailing: 0))
                .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 84 * appFont.layoutScale), spacing: 4)], spacing: 4) {
                ForEach(items) { RepoTile(item: $0, icons: icons) }
            }
        }
    }
}

extension FocusedValues {
    /// Moves the cursor to the search field.
    @Entry var search: FocusState<Bool>.Binding?
}

private struct WindowTitle: ToolbarContent {
    let model: AppModel
    let subtitle: String
    let appFont: AppFont

    var body: some ToolbarContent {
        if #available(macOS 26, *) {
            ToolbarItem(placement: .navigation) { TitleLabel(model: model, subtitle: subtitle, appFont: appFont) }.sharedBackgroundVisibility(.hidden)
        } else {
            ToolbarItem(placement: .navigation) { TitleLabel(model: model, subtitle: subtitle, appFont: appFont) }
        }
    }

}

private struct TitleLabel: View {
    let model: AppModel
    let subtitle: String
    let appFont: AppFont
    @State private var isShowingProblems = false

    var body: some View {
        let failed = model.items.filter { $0.fetchError != nil }.count
        VStack(alignment: .leading, spacing: 0) {
            Text("Trees").font(appFont.font(.body))
            HStack(spacing: 0) {
                Text(subtitle).foregroundStyle(.secondary)
                if failed > 0 {
                    Text(" · ").foregroundStyle(.secondary)
                    Button { isShowingProblems = true } label: {
                        Text("\(failed) could not be fetched").foregroundStyle(Color.conflict).padding(.horizontal, 4)
                    }
                    .buttonStyle(HoverStyle(shape: .rect(cornerRadius: 5)))
                    .padding(.horizontal, -4)
                    .help("Show which ones and why")
                    .popover(isPresented: $isShowingProblems, arrowEdge: .bottom) {
                        FetchProblemsView(model: model, appFont: appFont, isPresented: $isShowingProblems)
                    }
                }
            }
            .font(appFont.font(.detail))
        }
        .fixedSize()
        .padding(.horizontal, 8)
        .onChange(of: failed == 0) { if failed == 0 { isShowingProblems = false } }
    }
}

private struct PlaceholderTitle: View {
    @Environment(\.appFont) private var appFont
    let text: String
    let symbol: String

    var body: some View {
        Label { Text(text).font(appFont.font(.title)).fontWeight(appFont.weight.fontWeight) } icon: { Image(systemName: symbol) }
    }
}

private struct AllPushed: View {
    var body: some View {
        VStack(spacing: 4) {
            GitTree().frame(width: 150, height: 126).padding(.bottom, 12)
            Text("Everything is pushed").appFont(.title)
            Text("No local work left on this Mac.").appFont(.body).foregroundStyle(.secondary)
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
