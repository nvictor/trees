import SwiftUI
import TreesCore

struct MainView: View {
    @Environment(AppModel.self) private var model
    @AppStorage(AppFont.familyKey) private var fontFamily = ""
    @AppStorage(AppFont.sizeKey) private var fontSize = AppFont.defaultSize
    @AppStorage(AppFont.weightKey) private var fontWeight = TextWeight.regular
    @FocusState private var isSearching: Bool
    @FocusState private var isBrowsing: Bool
    @State private var width: CGFloat = 0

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
        .onSubmit(of: .search) {
            model.selectedID = rows.first?.first
            isBrowsing = true
        }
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
                Text("Looking for repositories…").appFont(.body).foregroundStyle(.secondary)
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
        ScrollViewReader { scroll in ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                if model.cards.isEmpty && model.query.isEmpty && !model.isReading { AllPushed() }
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 290 * appFont.layoutScale), spacing: 14)], spacing: 14) {
                    ForEach(model.cards) { RepoCard(item: $0) }
                }
                // Without a fetch there is no telling whether these are up to date.
                tiles("No local work, could not be fetched", model.tiles.filter { $0.fetchError != nil })
                tiles("Up to date", model.tiles.filter { $0.fetchError == nil })
            }
            .padding(EdgeInsets(top: 8, leading: 20, bottom: 20, trailing: 20))
        }
        .background { Color.clear.contentShape(.rect).onTapGesture { model.selectedID = nil } }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .focusable()
        .focusEffectDisabled()
        .focused($isBrowsing)
        .onMoveCommand { move($0, scroll) }
        .onKeyPress(.return) {
            guard let item = model.selected else { return .ignored }
            model.openInEditor(item)
            return .handled
        }
        .onKeyPress(.escape) {
            guard model.selectedID != nil else { return .ignored }
            model.selectedID = nil
            return .handled
        }
        .onAppear { isBrowsing = true }
        }
    }

    /// The repositories as they are laid out, for the arrow keys.
    private var rows: [[String]] {
        func split(_ items: [RepoItem], minimum: CGFloat, spacing: CGFloat) -> [[String]] {
            let columns = max(1, Int((width - 40 + spacing) / (minimum * appFont.layoutScale + spacing)))
            return stride(from: 0, to: items.count, by: columns).map { items[$0..<min($0 + columns, items.count)].map(\.id) }
        }
        return split(model.cards, minimum: 290, spacing: 14)
            + split(model.tiles.filter { $0.fetchError != nil }, minimum: 84, spacing: 4)
            + split(model.tiles.filter { $0.fetchError == nil }, minimum: 84, spacing: 4)
    }

    private func move(_ direction: MoveCommandDirection, _ scroll: ScrollViewProxy) {
        let rows = rows
        guard let first = rows.first?.first else { return }
        guard let selected = model.selectedID, let row = rows.firstIndex(where: { $0.contains(selected) }), let column = rows[row].firstIndex(of: selected) else {
            model.selectedID = first
            return
        }
        let all = rows.flatMap(\.self), place = all.firstIndex(of: selected) ?? 0
        switch direction {
        case .left: model.selectedID = all[max(place - 1, 0)]
        case .right: model.selectedID = all[min(place + 1, all.count - 1)]
        case .up, .down:
            let next = row + (direction == .up ? -1 : 1)
            guard rows.indices.contains(next) else { return }
            // Cards and icons have different widths. Go to the one above or below, not the one with the same number.
            let cards = model.cards.count
            func center(_ row: Int, _ column: Int) -> CGFloat {
                let isCard = rows[..<row].joined().count < cards
                let (minimum, spacing): (CGFloat, CGFloat) = isCard ? (290, 14) : (84, 4)
                let columns = max(1, ((width - 40 + spacing) / (minimum * appFont.layoutScale + spacing)).rounded(.down))
                return (CGFloat(column) + 0.5) / columns
            }
            let from = center(row, column)
            model.selectedID = rows[next].indices.min { abs(center(next, $0) - from) < abs(center(next, $1) - from) }.map { rows[next][$0] }
        @unknown default: return
        }
        if let id = model.selectedID { scroll.scrollTo(id) }
    }

    @ViewBuilder private func tiles(_ title: String, _ items: [RepoItem]) -> some View {
        if !items.isEmpty {
            Text(title)
                .appFont(.body)
                .foregroundStyle(.secondary)
                .padding(EdgeInsets(top: 22, leading: 4, bottom: 8, trailing: 0))
                .accessibilityAddTraits(.isHeader)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 84 * appFont.layoutScale), spacing: 4)], spacing: 4) {
                ForEach(items) { RepoTile(item: $0) }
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
