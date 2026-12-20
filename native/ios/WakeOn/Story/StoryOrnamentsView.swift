import SwiftUI

/// Chooses what photos hang in: one, all on a page, or all in the book. The book stays in view
/// above it and changes as you choose.
struct StoryOrnamentsView: View {
    enum Scope: Hashable { case photo, page, book }

    @Binding var words: StoryWords
    let book: StoryBook
    /// The page in view; it can change while this is up.
    let page: Int
    /// The ornament that was held, if any.
    let photo: String?
    let renderer: StoryRenderer?
    @State private var scope = Scope.book
    @State private var samples: [OrnamentDesign: CGImage] = [:]
    @State private var tops: [TreeTop: CGImage] = [:]
    @Environment(\.dismiss) private var dismiss

    private var pageName: String { page == 0 ? "Cover" : page == book.count - 1 ? "Tree" : book.pages[page - 1].name }
    /// The photo to show the designs with.
    private var model: String { photo ?? book.hung(on: page).last ?? "" }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    if page == book.count - 1 {
                        heading("Tree Top")
                        grid {
                            ForEach(TreeTop.allCases) { top in
                                tile(top.name, id: "top-\(top.rawValue)", on: words.top == top) { words.top = top } picture: {
                                    if let image = tops[top] { Image(decorative: image, scale: 1).resizable().scaledToFit().transition(.opacity) }
                                }
                            }
                        }
                        heading("Ornaments")
                    }
                    Picker("Change", selection: $scope) {
                        if photo != nil { Text("This One").tag(Scope.photo) }
                        Text(pageName).tag(Scope.page)
                        Text("Whole Book").tag(Scope.book)
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("ornament-scope")
                    grid {
                        ForEach(OrnamentDesign.allCases) { design in
                            tile(design.name, id: design.rawValue, on: words.hung(scope, design, photo: photo, page: page, of: book)) { choose(design) } picture: {
                                if let image = samples[design] { Image(decorative: image, scale: 1).resizable().scaledToFit().transition(.opacity) }
                            }
                        }
                        if scope != .photo {
                            tile("Mixed", id: "mixed", on: words.hung(scope, nil, photo: photo, page: page, of: book)) { choose(nil) } picture: {
                                Image(systemName: "shuffle").font(.title).foregroundStyle(book.style.pale ? .black : .white)
                            }
                        }
                    }
                }
                .padding(.horizontal)
            }
            .navigationTitle("Ornaments")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
        }
        .presentationBackground(Color(.systemBackground))
        .onAppear { if photo != nil { scope = .photo } }
        .onChange(of: photo) { _, new in
            if new != nil { scope = .photo } else if scope == .photo { scope = .page }
        }
        .task(id: model + book.style.rawValue) { await draw() }
        .sensoryFeedback(.selection, trigger: words)
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.headline).frame(maxWidth: .infinity, alignment: .leading).accessibilityAddTraits(.isHeader)
    }

    private func grid(@ViewBuilder _ tiles: () -> some View) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 3), spacing: 12, content: tiles)
    }

    private func tile(_ name: String, id: String, on: Bool, choose: @escaping () -> Void, @ViewBuilder picture: () -> some View) -> some View {
        Button(action: choose) {
            VStack(spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: 14).fill(book.style.wall)
                    picture()
                }
                .aspectRatio(1, contentMode: .fit)
                .overlay { RoundedRectangle(cornerRadius: 14).strokeBorder(Color.accentColor, lineWidth: on ? 3 : 0) }
                Text(name).font(.footnote).foregroundStyle(.primary).lineLimit(1).minimumScaleFactor(0.8)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier("ornament-\(id)")
    }

    private func choose(_ design: OrnamentDesign?) {
        switch scope {
        case .photo: if let photo { words.hang([photo], in: design, book: book) }
        case .page: words.hang(book.hung(on: page), in: design, book: book)
        case .book: words.hangAll(in: design)
        }
    }

    /// The photo may still be on its way from the library.
    private func draw() async {
        for top in TreeTop.allCases {
            for _ in 0..<20 where tops[top] == nil && !Task.isCancelled {
                tops[top] = await renderer?.sample(top, of: book, side: 360)
                if tops[top] == nil { try? await Task.sleep(for: .milliseconds(250)) }
            }
        }
        for _ in 0..<40 where !Task.isCancelled {
            var made: [OrnamentDesign: CGImage] = [:]
            for design in OrnamentDesign.allCases { made[design] = await renderer?.sample(model, in: design, of: book, side: 360) }
            if made.count == OrnamentDesign.allCases.count {
                guard !Task.isCancelled else { return }
                return withAnimation { samples = made }
            }
            try? await Task.sleep(for: .milliseconds(500))
        }
    }
}

extension StoryWords {
    /// Whether everything the choice is about hangs in a design; nil is the mix.
    func hung(_ scope: StoryOrnamentsView.Scope, _ design: OrnamentDesign?, photo: String?, page: Int, of book: StoryBook) -> Bool {
        let photos = switch scope {
        case .photo: [photo].compactMap(\.self)
        case .page: book.hung(on: page)
        case .book: Array(book.mixed.keys)
        }
        return !photos.isEmpty && photos.allSatisfy { book.design($0) == design ?? book.mixed[$0] }
    }
}

private extension GlobeStyle {
    /// About the colour of the room's wall.
    var wall: Color {
        switch self {
        case .classic: Color(red: 0.08, green: 0.13, blue: 0.28)
        case .ormolu: Color(red: 0.30, green: 0.18, blue: 0.10)
        case .hearth: Color(red: 0.26, green: 0.14, blue: 0.08)
        case .palace: Color(red: 0.13, green: 0.16, blue: 0.33)
        case .delft: Color(red: 0.86, green: 0.87, blue: 0.88)
        }
    }
}
