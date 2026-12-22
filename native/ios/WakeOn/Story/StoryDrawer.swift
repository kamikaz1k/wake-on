import SwiftUI

/// Everything that can be changed, in one drawer of glass under the globe. The scene stays in view
/// above it and changes at once.
struct StoryDrawer: View {
    enum Tray: String, CaseIterable { case photos, ornaments, globe, words }

    let editor: StoryEditor
    let book: StoryBook
    let player: StoryPlayer
    @Binding var tray: Tray?
    /// Pulled up, to see more of what's in it.
    @Binding var tall: Bool
    /// The ornament that was held, if any.
    let held: String?
    /// The screen's.
    let size: CGSize
    let write: (Int) -> Void
    @ObservedObject private var scanner = StoryScanner.shared

    /// From the bottom of the screen up to its top edge.
    static func height(_ tray: Tray, tall: Bool, in size: CGSize) -> CGFloat {
        let (points, most): (CGFloat, CGFloat) = switch tray {
        case .photos: tall ? (706, 0.74) : (444, 0.50)
        case .ornaments: (356, 0.62)
        case .globe: (374, 0.62)
        case .words: (706, 0.74)
        }
        return min(points, size.height * most)
    }
    static var shape: UnevenRoundedRectangle { UnevenRoundedRectangle(topLeadingRadius: 38, bottomLeadingRadius: 48, bottomTrailingRadius: 48, topTrailingRadius: 38, style: .continuous) }

    private var page: StoryPage? { let i = player.page - 1; return book.pages.indices.contains(i) ? book.pages[i] : nil }
    private var atEnd: Bool { player.page == book.count - 1 }

    var body: some View {
        let open = tray ?? .photos
        VStack(spacing: 0) {
            lid(open)
            Group {
                switch open {
                case .photos:
                    if atEnd { note("The tree carries a photo from every month. Go to a month to change its photo.") }
                    else { StoryPhotosTray(editor: editor, page: page, shown: page?.main ?? book.cover.first, hung: Set((page?.photos ?? book.cover).dropFirst()), tall: $tall) { player.scrolling = $0 } }
                case .ornaments: StoryOrnamentsTray(editor: editor, book: book, page: player.page, held: held, renderer: player.renderer)
                case .globe: StoryGlobesTray(editor: editor)
                case .words: StoryWordsTray(book: book, page: player.page, write: write)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipShape(RoundedRectangle(cornerRadius: 24, style: .continuous))
            .padding(.horizontal, 7)
            .padding(.bottom, 104)
        }
        .overlay(alignment: .bottom) { tabs(open).padding(10) }
        .frame(height: Self.height(open, tall: tall, in: size) - 8)
        .background(alignment: .top) { StoryFrost().clipShape(Self.shape) }
        .contentShape(Self.shape)
        .accessibilityElement(children: .contain)
        .accessibilityAction(.escape) { tray = nil }
        .sensoryFeedback(.selection, trigger: open)
        .sensoryFeedback(.selection, trigger: editor.words)
    }

    // MARK: Its top

    private func lid(_ open: Tray) -> some View {
        HStack(spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 9) {
                Text(title(open)).font(StoryGlass.serif(21, .title2, weight: .semibold)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader)
                if let count = count(open) { Text(count).font(.subheadline).foregroundStyle(.white.opacity(0.75)).monospacedDigit().lineLimit(1) }
            }
            .shadow(color: .black.opacity(0.4), radius: 2, y: 1)
            Spacer(minLength: 0)
            if editor.canUndo {
                StoryKnob("Undo", "arrow.uturn.backward", id: "story-undo", size: 44, flat: true) { editor.undo() }.transition(.scale.combined(with: .opacity))
            }
            StoryKnob("Done", "checkmark", id: "story-done", size: 44, done: true, flat: true) { close() }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .animation(.spring(duration: 0.3), value: editor.canUndo)
        .padding(.leading, 22).padding(.trailing, 9)
        .frame(height: 62)
        .overlay(alignment: .top) { Capsule().fill(.white.opacity(0.4)).frame(width: 36, height: 5).padding(.top, 6) }
        .contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 8).onEnded { drag in
            let far = drag.predictedEndTranslation.height
            if far > 60 { if tall { pull(false) } else { close() } } else if far < -60, open == .photos { pull(true) }
        })
    }

    private func pull(_ up: Bool) { withAnimation(Self.slide) { tall = up } }
    private func close() { withAnimation(Self.slide) { tray = nil; tall = false } }
    static let slide = Animation.spring(duration: 0.5, bounce: 0.12)

    private func title(_ open: Tray) -> String {
        switch open {
        case .photos: page?.name ?? (atEnd ? "The Tree" : "Cover")
        case .ornaments: "Ornaments"
        case .globe: "The Globe"
        case .words: "Words"
        }
    }

    private func count(_ open: Tray) -> String? {
        guard open == .photos, !atEnd else { return nil }
        if case let .scanning(done, total) = scanner.state { return "Looking for new ones, \(done) of \(total)" }
        let n = page.map { page in scanner.months.first { $0.start == page.start }?.total ?? 0 } ?? scanner.months.map(\.total).reduce(0, +)
        return "\(n.formatted()) photos"
    }

    private func note(_ text: LocalizedStringKey) -> some View {
        Text(text).font(StoryGlass.serif(18, italic: true)).foregroundStyle(.white.opacity(0.9)).multilineTextAlignment(.center).padding(24)
    }

    // MARK: What it holds

    private func tabs(_ open: Tray) -> some View {
        HStack(spacing: 0) {
            ForEach(Tray.allCases, id: \.self) { one in
                Button { withAnimation(Self.slide) { tray = one; tall = false } } label: {
                    VStack(spacing: 3) {
                        icon(one).frame(width: 24, height: 24)
                        Text(name(one)).font(.system(size: 11.5, weight: .medium))
                    }
                    .foregroundStyle(one == open ? StoryGlass.light : .white.opacity(0.85))
                    .frame(maxWidth: .infinity).frame(height: 50)
                    .background { if one == open { StoryPill(shape: Capsule()) } }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(one == open ? .isSelected : [])
                .accessibilityIdentifier("story-tab-\(one.rawValue)")
            }
        }
        .padding(4)
        .background(.black.opacity(0.22), in: Capsule())
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isTabBar)
    }

    private func name(_ tray: Tray) -> LocalizedStringKey {
        switch tray { case .photos: "Photos"; case .ornaments: "Ornaments"; case .globe: "Globe"; case .words: "Words" }
    }

    @ViewBuilder private func icon(_ tray: Tray) -> some View {
        switch tray {
        case .photos: Image(systemName: "photo").font(.system(size: 19, weight: .medium))
        case .ornaments: StoryOrnamentIcon()
        case .globe: StoryGlobeIcon()
        case .words: Image(systemName: "textformat").font(.system(size: 19, weight: .medium))
        }
    }
}

// MARK: - Photos

/// The month's photos, or the whole year's for the cover, as in Photos. The one that's tapped is in
/// the globe at once.
struct StoryPhotosTray: View {
    let editor: StoryEditor
    /// Nil for the cover.
    let page: StoryPage?
    /// Which place on it: 0 the globe, then the ornaments. The cover's come from the book.
    var slot = 0
    let shown: String?
    let hung: Set<String>
    @Binding var tall: Bool
    let scrolling: (Bool) -> Void
    @State private var months: [StoryMonthPhotos] = []
    private struct Asked: Equatable { let month: Date?; let slot: Int }
    @ObservedObject private var scanner = StoryScanner.shared
    @Environment(\.openURL) private var openURL

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 4), spacing: 2, pinnedViews: .sectionHeaders) {
                    ForEach(months) { month in
                        Section {
                            ForEach(month.photos) { photo in
                                StoryTile(photo: photo, on: photo.id == shown, hung: hung.contains(photo.id)) { editor.put(photo.id, at: slot, on: page) }
                                    .equatable()
                                    .accessibilityIdentifier("story-photo")
                            }
                        } header: {
                            if page == nil {
                                Text(month.start.formatted(.dateTime.month(.wide).year()))
                                    .font(.subheadline.weight(.semibold)).foregroundStyle(.white)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal, 14).padding(.vertical, 7)
                                    .background(StoryGlass.warm.opacity(0.92))
                            }
                        }
                    }
                }
                foot
            }
            .scrollIndicators(.hidden)
            .modifier(Scrolling(tell: scrolling) { if !tall { withAnimation(StoryDrawer.slide) { tall = true } } })
            .onChange(of: Asked(month: page?.start, slot: slot), initial: true) { before, now in
                editor.settle()
                if months.isEmpty || before.month != now.month || now.month == nil {
                    let year = scanner.months, book = page == nil && slot > 0 ? Set(editor.book.pages.flatMap(\.photos)) : nil
                    months = scanner.all(in: page.map { page in year.filter { $0.start == page.start } } ?? year)
                        .map { month in StoryMonthPhotos(start: month.start, photos: month.photos.filter { book?.contains($0.id) ?? true }) }
                        .filter { !$0.photos.isEmpty }
                }
                Task { scroll.scrollTo(shown, anchor: page == nil ? .center : .bottom) }
            }
        }
        .background(.black.opacity(0.14))
        .task(id: months.first?.id) { await StoryLibrary.shared.warm(months.flatMap { $0.photos.map(\.id) }) }
        .onDisappear { scrolling(false); editor.settle() }
    }

    @ViewBuilder private var foot: some View {
        VStack(spacing: 10) {
            if scanner.limited {
                Text("\(Agent.name) can only see the photos you shared with it.")
                Button("Allow All Photos") { URL(string: UIApplication.openSettingsURLString).map { openURL($0) } }.fontWeight(.semibold).foregroundStyle(StoryGlass.light)
            }
            if scanner.state == .ready { Button("Look for New Photos") { scanner.start() }.fontWeight(.semibold).foregroundStyle(StoryGlass.light).accessibilityIdentifier("story-look") }
        }
        .font(.footnote)
        .foregroundStyle(.white.opacity(0.8))
        .multilineTextAlignment(.center)
        .frame(maxWidth: .infinity)
        .padding(20)
    }

    private struct Scrolling: ViewModifier {
        let tell: (Bool) -> Void
        let deeper: () -> Void
        @State private var touched = false
        func body(content: Content) -> some View {
            if #available(iOS 18, *) {
                content
                    .onScrollPhaseChange { old, phase, context in
                        if phase == .interacting { touched = true }
                        tell(phase != .idle)
                        // Taller once the finger is off it: a grid that grows while it's dragged slips from under it.
                        if old == .interacting, phase != .interacting, context.velocity?.dy ?? 0 > 0 || context.geometry.contentOffset.y > 60 { deeper() }
                    }
            } else { content }
        }
    }
}

/// A photo in the grid: ticked in the globe, dotted when it hangs on the page.
struct StoryTile: View, Equatable {
    let photo: StoryPhoto
    let on: Bool
    let hung: Bool
    let choose: () -> Void

    nonisolated static func == (a: StoryTile, b: StoryTile) -> Bool { a.photo.id == b.photo.id && a.on == b.on && a.hung == b.hung }

    var body: some View {
        Button(action: choose) {
            Color.clear.aspectRatio(1, contentMode: .fit)
                .overlay { StoryImage(id: photo.id, side: 300, frees: true).scaledToFill() }
                .clipped()
                .overlay(alignment: .topLeading) { StoryLiveBadge(id: photo.id) }
                .overlay(alignment: .bottomTrailing) {
                    if on {
                        Image(systemName: "checkmark.circle.fill").font(.system(size: 22))
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, StoryGlass.amber)
                            .background(Circle().fill(.white).padding(-1.5))
                            .padding(6)
                    }
                }
                .overlay(alignment: .bottomLeading) { if hung { Circle().fill(.white).frame(width: 8, height: 8).shadow(color: .black, radius: 2).padding(7) } }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Photo from \(photo.date.formatted(date: .long, time: .shortened))")
        .accessibilityValue(on ? "Chosen" : hung ? "On this page" : "")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

// MARK: - Things to choose by their picture

/// A row to slide along; the chosen one is lit from behind.
private struct StoryWells<Content: View>: View {
    @ViewBuilder let content: Content
    var body: some View {
        ScrollView(.horizontal) { HStack(alignment: .top, spacing: 4) { content }.padding(.horizontal, 8) }
            .scrollIndicators(.hidden)
    }
}

private struct StoryWell<Picture: View>: View {
    let name: String
    let id: String
    let on: Bool
    var side: CGFloat = 96
    let choose: () -> Void
    @ViewBuilder let picture: Picture

    var body: some View {
        Button(action: choose) {
            VStack(spacing: 4) {
                picture.padding(8).frame(width: side, height: side * 1.04)
                    .background {
                        if on {
                            RoundedRectangle(cornerRadius: 26, style: .continuous).fill(RadialGradient(colors: [.white.opacity(0.26), .white.opacity(0.04)], center: UnitPoint(x: 0.35, y: 0.2), startRadius: 0, endRadius: 90))
                                .overlay { RoundedRectangle(cornerRadius: 26, style: .continuous).strokeBorder(.white.opacity(0.8), lineWidth: 1.5) }
                                .shadow(color: StoryGlass.light.opacity(0.4), radius: 8)
                        }
                    }
                Text(name).font(StoryGlass.serif(14, .caption, italic: true)).foregroundStyle(.white.opacity(on ? 1 : 0.85)).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(width: side)
            .contentShape(Rectangle())
        }
        .buttonStyle(StoryPress())
        .accessibilityLabel(name)
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityIdentifier(id)
        .id(id)
    }
}

/// What photos hang in: one, all on a page, or all in the book. On the last page, what stands at the
/// top of the tree as well.
struct StoryOrnamentsTray: View {
    enum Scope: Hashable { case top, photo, page, book }

    let editor: StoryEditor
    let book: StoryBook
    let page: Int
    let held: String?
    let renderer: StoryRenderer?
    @State private var scope = Scope.page
    @State private var samples: [OrnamentDesign: CGImage] = [:]
    @State private var tops: [TreeTop: CGImage] = [:]

    private var atEnd: Bool { page == book.count - 1 }
    /// The photo to show the designs with.
    private var model: String { held ?? book.hung(on: page).last ?? "" }

    var body: some View {
        VStack(spacing: 0) {
            StoryWells {
                if scope == .top {
                    ForEach([TreeTop.snowflake, .gold, .starlight, .crystal, .bow]) { top in
                        StoryWell(name: top.name, id: "top-\(top.rawValue)", on: editor.words.top == top) { editor.change { $0.top = top } } picture: { picture(tops[top]) }
                    }
                } else {
                    ForEach(OrnamentDesign.allCases) { design in
                        StoryWell(name: design.name, id: "ornament-\(design.rawValue)", on: hangs(design)) { choose(design) } picture: { picture(samples[design]) }
                    }
                    if scope != .photo {
                        StoryWell(name: "Mixed", id: "ornament-mixed", on: hangs(nil)) { choose(nil) } picture: {
                            ZStack {
                                picture(samples[.crystal]).frame(width: 42).offset(x: -17, y: -16)
                                picture(samples[.silvered]).frame(width: 42).offset(x: 17, y: -8)
                                picture(samples[.jewelled]).frame(width: 42).offset(x: -3, y: 20)
                            }
                        }
                    }
                }
            }
            Spacer(minLength: 8)
            StoryChoice(options: options, chosen: $scope)
            Spacer(minLength: 4)
        }
        .onChange(of: held, initial: true) { scope = held != nil ? .photo : atEnd ? .top : scope == .photo || scope == .top ? .page : scope }
        .onChange(of: page) { if atEnd { scope = .top } else if scope == .top { scope = .page } }
        .task(id: model + book.style.rawValue) { await draw() }
    }

    private var options: [(Scope, LocalizedStringKey)] {
        (atEnd ? [(.top, "Tree top")] : held != nil ? [(.photo, "This one")] : []) + [(.page, atEnd ? "The tree" : "This page"), (.book, "All year")]
    }

    @ViewBuilder private func picture(_ image: CGImage?) -> some View {
        if let image { Image(decorative: image, scale: 1).resizable().scaledToFit().transition(.opacity) } else { Color.clear }
    }

    private func hangs(_ design: OrnamentDesign?) -> Bool { editor.words.hung(scope, design, photo: held, page: page, of: book) }

    private func choose(_ design: OrnamentDesign?) {
        let book = book
        editor.change { words in
            switch scope {
            case .photo: if let held { words.hang([held], in: design, book: book) }
            case .page: words.hang(book.hung(on: page), in: design, book: book)
            case .book: words.hangAll(in: design)
            case .top: break
            }
        }
    }

    /// The photo may still be on its way from the library.
    private func draw() async {
        for top in TreeTop.allCases {
            for _ in 0..<20 where tops[top] == nil && !Task.isCancelled {
                tops[top] = await renderer?.sample(top, of: book, side: 300)
                if tops[top] == nil { try? await Task.sleep(for: .milliseconds(250)) }
            }
        }
        for _ in 0..<40 where !Task.isCancelled {
            var made: [OrnamentDesign: CGImage] = [:]
            for design in OrnamentDesign.allCases { made[design] = await renderer?.sample(model, in: design, of: book, side: 300) }
            if made.count == OrnamentDesign.allCases.count {
                guard !Task.isCancelled else { return }
                return withAnimation { samples = made }
            }
            try? await Task.sleep(for: .milliseconds(500))
        }
    }
}

/// A few words to choose one of, let into the glass.
private struct StoryChoice<Value: Hashable>: View {
    let options: [(Value, LocalizedStringKey)]
    @Binding var chosen: Value
    @Namespace private var space

    var body: some View {
        HStack(spacing: 0) {
            ForEach(options, id: \.0) { value, name in
                Button { withAnimation(.spring(duration: 0.3)) { chosen = value } } label: {
                    Text(name).font(.system(size: 15, weight: .medium)).lineLimit(1).minimumScaleFactor(0.7)
                        .foregroundStyle(.white.opacity(value == chosen ? 1 : 0.8))
                        .frame(width: 104, height: 40)
                        .background { if value == chosen { StoryPill(shape: Capsule()).matchedGeometryEffect(id: "pill", in: space) } }
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(value == chosen ? .isSelected : [])
            }
        }
        .padding(4)
        .background(.black.opacity(0.22), in: Capsule())
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("ornament-scope")
    }
}

extension StoryWords {
    /// Whether everything the choice is about hangs in a design; nil is the mix.
    func hung(_ scope: StoryOrnamentsTray.Scope, _ design: OrnamentDesign?, photo: String?, page: Int, of book: StoryBook) -> Bool {
        let photos = switch scope {
        case .top: [String]()
        case .photo: [photo].compactMap(\.self)
        case .page: book.hung(on: page)
        case .book: Array(book.mixed.keys)
        }
        return !photos.isEmpty && photos.allSatisfy { book.design($0) == design ?? book.mixed[$0] }
    }
}

/// The globe the whole book stands in.
private struct StoryGlobesTray: View {
    let editor: StoryEditor

    var body: some View {
        VStack(spacing: 0) {
            ScrollViewReader { scroll in
                StoryWells {
                    ForEach([GlobeStyle.hearth, .ormolu, .palace, .delft, .classic]) { one in
                        StoryWell(name: one.name, id: "globe-\(one.rawValue)", on: one == editor.words.style, side: 112) { editor.change { $0.style = one } } picture: { StoryGlobePicture(style: one) }
                    }
                }
                .onAppear { scroll.scrollTo("globe-\(editor.words.style.rawValue)", anchor: .center) }
            }
            Spacer(minLength: 8)
            Toggle(isOn: Binding { editor.words.moves } set: { on in editor.change { $0.moves = on } }) {
                Label("Live Photos move", systemImage: "livephoto").font(.system(size: 15, weight: .medium)).foregroundStyle(.white)
            }
            .tint(StoryGlass.amber)
            .padding(.leading, 18).padding(.trailing, 8)
            .frame(width: 262, height: 48)
            .background(.black.opacity(0.22), in: Capsule())
            .accessibilityIdentifier("story-moves")
            Spacer(minLength: 4)
        }
    }
}

// MARK: - Words

/// Every line in the book, each beside its photo.
private struct StoryWordsTray: View {
    let book: StoryBook
    let page: Int
    let write: (Int) -> Void

    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(0..<book.count, id: \.self) { i in
                        Button { write(i) } label: { row(i) }.buttonStyle(.plain).id(i).accessibilityIdentifier("story-line-\(i)")
                    }
                }
                .padding(.vertical, 4)
            }
            .scrollIndicators(.hidden)
            .onAppear { scroll.scrollTo(page, anchor: .center) }
            .onChange(of: page) { withAnimation { scroll.scrollTo(page, anchor: .center) } }
        }
        .background(.black.opacity(0.14))
    }

    private func photo(_ i: Int) -> String? { i == 0 ? book.cover.first : i == book.count - 1 ? nil : book.pages[i - 1].main }

    private func row(_ i: Int) -> some View {
        HStack(spacing: 14) {
            Group {
                if let photo = photo(i) { StoryImage(id: photo, side: 300, frees: true).scaledToFill() }
                else { Image(systemName: "tree.fill").font(.title2).foregroundStyle(StoryGlass.light).frame(maxWidth: .infinity, maxHeight: .infinity).background(.black.opacity(0.25)) }
            }
            .frame(width: 52, height: 52)
            .clipShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
            VStack(alignment: .leading, spacing: 3) {
                if i == 0 {
                    Text(book.title).font(.custom("SnellRoundhand-Bold", size: 31, relativeTo: .title)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.6)
                    Text(book.dedication).font(StoryGlass.serif(15, italic: true)).foregroundStyle(.white.opacity(0.8))
                } else {
                    Text(i == book.count - 1 ? "Letter on the last page" : book.pages[i - 1].name).font(.footnote.weight(.medium)).foregroundStyle(StoryGlass.light)
                    Text(i == book.count - 1 ? book.letter : book.pages[i - 1].line).font(StoryGlass.serif(17, italic: true)).foregroundStyle(.white).lineLimit(i == book.count - 1 ? 3 : nil)
                }
            }
            .multilineTextAlignment(.leading)
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14).padding(.vertical, 11)
        .background { if i == page { Color.white.opacity(0.12) } }
        .overlay(alignment: .top) { if i > 0 { Rectangle().fill(.white.opacity(0.13)).frame(height: 1).padding(.leading, 80) } }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityHint("Writes it on its page")
    }
}
