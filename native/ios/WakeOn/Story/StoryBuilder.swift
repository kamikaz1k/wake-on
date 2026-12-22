import SwiftUI

/// The whole book on one plain page, for changing it quickly: every month's line and its photos in
/// a row, the globe's first. Tap a photo and what could take its place comes up from below; drag one
/// onto another of its month and they trade places; tap a line to write it.
struct StoryBuilder: View {
    /// A place in the book: a month's (nil the cover's), 0 its globe and then the ornaments.
    struct Place: Hashable { let month: Date?; let slot: Int }
    enum Field: Hashable { case title, dedication, line(Date), letter }

    let editor: StoryEditor
    /// The page the book is open at.
    let page: Int
    /// Opens the book at a page.
    let show: (Int) -> Void
    let done: () -> Void
    @State private var chosen: Place?
    @State private var tall = false
    /// The words before the ones being typed.
    @State private var before: StoryWords?
    /// How many photos each month has to choose from.
    @State private var seen: [Date: Int] = [:]
    @FocusState private var field: Field?

    init(editor: StoryEditor, page: Int, chosen: Place? = nil, show: @escaping (Int) -> Void, done: @escaping () -> Void) {
        (self.editor, self.page, self.show, self.done) = (editor, page, show, done)
        _chosen = State(initialValue: chosen)
    }

    var body: some View {
        let book = editor.book
        GeometryReader { space in
            VStack(spacing: 0) {
                top
                ScrollViewReader { scroll in
                    ScrollView {
                        LazyVStack(spacing: 0) {
                            cover(book).id(0)
                            ForEach(Array(book.pages.enumerated()), id: \.element.start) { i, page in month(page, at: i + 1).id(i + 1) }
                            letter(book).id(book.count - 1)
                        }
                        .frame(maxWidth: 640)
                        .frame(maxWidth: .infinity)
                        .padding(.bottom, 24)
                    }
                    .scrollDismissesKeyboard(.interactively)
                    .onAppear { scroll.scrollTo(row(chosen, in: book) ?? page, anchor: .top) }
                    // What's being changed stays in view over what it can be changed to.
                    .onChange(of: chosen) { if let row = row(chosen, in: book) { withAnimation(StoryDrawer.slide) { scroll.scrollTo(row, anchor: .top) } } }
                }
                if let chosen {
                    photos(chosen, book)
                        .frame(height: space.size.height * (tall ? 0.62 : 0.46))
                        .transition(.move(edge: .bottom))
                }
            }
        }
        .background(Self.ground)
        .foregroundStyle(.white)
        .tint(StoryGlass.amber)
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .environment(\.colorScheme, .dark)
        .onChange(of: field) { old, new in
            if old != nil { wrote() }
            if new != nil { before = editor.words; editor.remember(); choose(nil) }
        }
        .onAppear { count() }
        .onChange(of: editor.scanner.state) { count() }
        .onDisappear { wrote(); editor.settle() }
        .sensoryFeedback(.selection, trigger: chosen)
        .sensoryFeedback(.impact(weight: .light), trigger: book.pages.map(\.photos))
    }

    private func count() { seen = Dictionary(editor.scanner.all(in: editor.scanner.months).map { ($0.start, $0.photos.count) }) { a, _ in a } }

    private static let ground = Color(red: 0.075, green: 0.045, blue: 0.035)

    private var top: some View {
        HStack(spacing: 8) {
            Text("The Whole Year").font(StoryGlass.serif(24, .title2, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7).accessibilityAddTraits(.isHeader)
            Spacer(minLength: 0)
            if editor.canUndo {
                StoryKnob("Undo", "arrow.uturn.backward", id: "builder-undo", size: 44, flat: true) { wrote(); field = nil; editor.undo() }.transition(.scale.combined(with: .opacity))
            }
            StoryKnob("Done", "checkmark", id: "builder-done", size: 44, done: true, flat: true) { if field != nil { field = nil } else { done() } }
        }
        .animation(.spring(duration: 0.3), value: editor.canUndo)
        .padding(.leading, 18).padding(.trailing, 14)
        .frame(height: 60)
        .overlay(alignment: .bottom) { rule }
    }

    private var rule: some View { Rectangle().fill(.white.opacity(0.12)).frame(height: 1) }

    // MARK: Rows

    private func row(_ place: Place?, in book: StoryBook) -> Int? {
        place.flatMap { place in place.month == nil ? 0 : book.pages.firstIndex { $0.start == place.month }.map { $0 + 1 } }
    }

    private func cover(_ book: StoryBook) -> some View {
        section("Cover", page: 0) {
            words("Title", .title, \.title).font(StoryGlass.serif(19, weight: .semibold))
            words("For", .dedication, \.dedication)
        } below: { strip(book.cover, month: nil) }
    }

    private func month(_ page: StoryPage, at n: Int) -> some View {
        section(page.name, page: n) {
            let key = StoryWords.key(page.start)
            TextField("Words", text: typed { $0.lines[key] ?? StoryWords.lines[page.month - 1] } set: { $0.lines[key] = $1 }, axis: .vertical)
                .modifier(Written()).focused($field, equals: .line(page.start)).accessibilityIdentifier("builder-line-\(n)")
        } below: { strip(page.photos, month: page.start) }
    }

    private func letter(_ book: StoryBook) -> some View {
        section("The Tree", page: book.count - 1) {
            TextField("Letter", text: Binding { editor.words.letter } set: { if $0 != editor.words.letter { editor.words.letter = $0 } }, axis: .vertical)
                .modifier(Written()).focused($field, equals: .letter).accessibilityIdentifier("builder-letter")
        } below: { EmptyView() }
    }

    private func section(_ name: String, page: Int, @ViewBuilder words: () -> some View, @ViewBuilder below: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .top, spacing: 8) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(name).font(.subheadline.weight(.semibold)).foregroundStyle(StoryGlass.light).accessibilityAddTraits(.isHeader)
                    words()
                }
                Spacer(minLength: 0)
                Button { show(page) } label: {
                    StoryGlobeIcon().frame(width: 22, height: 22).foregroundStyle(.white.opacity(0.75)).frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(StoryPress())
                .accessibilityLabel("Show \(name) in the Book")
                .accessibilityIdentifier("builder-show-\(page)")
            }
            below()
        }
        .padding(.leading, 18).padding(.trailing, 14).padding(.vertical, 14)
        .overlay(alignment: .bottom) { rule.padding(.leading, 18) }
    }

    /// Always as wide as five, so the months line up.
    private func strip(_ photos: [String], month: Date?) -> some View {
        HStack(spacing: 6) {
            ForEach(0..<StoryPicker.perMonth, id: \.self) { slot in
                if photos.indices.contains(slot) { photo(photos[slot], of: Place(month: month, slot: slot)) }
                else if slot == photos.count, let month, photos.count < seen[month] ?? 0 { more(Place(month: month, slot: slot)) }
                else { Color.clear.aspectRatio(1, contentMode: .fit) }
            }
        }
        .padding(.trailing, 4)
        .animation(.spring(duration: 0.35), value: photos)
    }

    private func photo(_ id: String, of place: Place) -> some View {
        let on = place == chosen, shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return Button { choose(on ? nil : place) } label: {
            Color.clear.aspectRatio(1, contentMode: .fit)
                .overlay { StoryImage(id: id, side: 300, frees: true).scaledToFill() }
                .clipShape(shape)
                .overlay(alignment: .bottomLeading) {
                    if place.slot == 0 { StoryGlobeIcon().frame(width: 15, height: 15).foregroundStyle(.white).padding(4).background(.black.opacity(0.5), in: Circle()).padding(4) }
                }
                .overlay { shape.strokeBorder(on ? StoryGlass.amber : .clear, lineWidth: 3) }
                .contentShape(shape)
        }
        .buttonStyle(StoryPress())
        .draggable(name(place))
        .dropDestination(for: String.self) { dropped, _ in
            guard let other = (0..<StoryPicker.perMonth).map({ Place(month: place.month, slot: $0) }).first(where: { name($0) == dropped.first }), other != place else { return false }
            wrote()
            choose(nil)
            editor.trade(other.slot, place.slot, on: place.month)
            return true
        }
        .accessibilityLabel(place.slot == 0 ? "Photo in the globe" : "Ornament \(place.slot)")
        .accessibilityAddTraits(on ? .isSelected : [])
        .accessibilityAction(named: "Put in the Globe") { wrote(); editor.trade(place.slot, 0, on: place.month) }
        .accessibilityIdentifier("builder-\(name(place))")
    }

    /// Room for one more, in a month that has more photos.
    private func more(_ place: Place) -> some View {
        let on = place == chosen, shape = RoundedRectangle(cornerRadius: 10, style: .continuous)
        return Button { choose(on ? nil : place) } label: {
            Color.clear.aspectRatio(1, contentMode: .fit)
                .overlay { Image(systemName: "plus").font(.system(size: 17, weight: .medium)).foregroundStyle(.white.opacity(0.7)) }
                .background(.white.opacity(0.05), in: shape)
                .overlay { shape.strokeBorder(on ? StoryGlass.amber : .white.opacity(0.16), lineWidth: on ? 3 : 1) }
                .contentShape(shape)
        }
        .buttonStyle(StoryPress())
        .accessibilityLabel("Add a Photo")
        .accessibilityIdentifier("builder-\(name(place))")
    }

    private func name(_ place: Place) -> String { "\(place.month.map(StoryWords.key) ?? "cover")-\(place.slot)" }

    private func choose(_ place: Place?) {
        if place != nil { field = nil }
        guard place != chosen else { return }
        withAnimation(StoryDrawer.slide) { chosen = place; if place == nil { tall = false } }
    }

    // MARK: What can take its place

    private func photos(_ place: Place, _ book: StoryBook) -> some View {
        let page = book.pages.first { $0.start == place.month }, now = page?.photos ?? book.cover
        let shown = now.indices.contains(place.slot) ? now[place.slot] : nil
        return VStack(spacing: 0) {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(page?.name ?? "Cover").font(.headline)
                    Text(place.slot == 0 ? "In the globe" : shown == nil ? "Hang one more" : "Ornament \(place.slot)").font(.footnote).foregroundStyle(.white.opacity(0.7))
                }
                Spacer(minLength: 0)
                if place.slot > 0, shown != nil {
                    Button { editor.trade(place.slot, 0, on: place.month); choose(Place(month: place.month, slot: 0)) } label: {
                        Text("Put in the Globe").font(.system(size: 15, weight: .medium)).padding(.horizontal, 14).frame(height: 40).background { StoryPill(shape: Capsule()) }.contentShape(Capsule())
                    }
                    .buttonStyle(StoryPress()).accessibilityIdentifier("builder-globe")
                }
                StoryKnob("Close", "chevron.down", id: "builder-close", size: 40, flat: true) { choose(nil) }
            }
            .padding(.leading, 18).padding(.trailing, 14)
            .frame(height: 58)
            StoryPhotosTray(editor: editor, page: page, slot: place.slot, shown: shown, hung: Set(now).subtracting([shown].compactMap(\.self)), tall: $tall) { _ in }
        }
        .background { StoryGlass.warm.ignoresSafeArea() }
        .clipShape(UnevenRoundedRectangle(topLeadingRadius: 22, topTrailingRadius: 22, style: .continuous))
        .background { StoryGlass.warm.padding(.top, 40).ignoresSafeArea() }
    }

    // MARK: Words

    private struct Written: ViewModifier {
        func body(content: Content) -> some View { content.font(StoryGlass.serif(16, italic: true)).foregroundStyle(.white.opacity(0.92)).submitLabel(.done) }
    }

    private func words(_ name: LocalizedStringKey, _ which: Field, _ path: WritableKeyPath<StoryWords, String>) -> some View {
        TextField(name, text: typed { $0[keyPath: path] } set: { $0[keyPath: path] = $1 }, axis: .vertical)
            .modifier(Written()).focused($field, equals: which)
    }

    /// Return is Done.
    private func typed(_ get: @escaping (StoryWords) -> String, set: @escaping (inout StoryWords, String) -> Void) -> Binding<String> {
        Binding { get(editor.words) } set: { new in
            let flat = new.replacingOccurrences(of: "\n", with: new.hasSuffix("\n") ? "" : " ")
            if flat != get(editor.words) { set(&editor.words, flat) }
            if new.hasSuffix("\n") { field = nil }
        }
    }

    /// Left empty, a month gets its usual line back. Nothing typed is nothing to undo.
    private func wrote() {
        guard let before else { return }
        self.before = nil
        editor.tidy()
        if editor.words == before { editor.forget() }
    }
}
