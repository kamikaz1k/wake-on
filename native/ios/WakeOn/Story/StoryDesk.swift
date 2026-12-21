import SwiftUI

/// The words of a page, being written where they stand on it.
struct StoryPen: View {
    enum Field: Hashable { case words, dedication, notes }

    let editor: StoryEditor
    let book: StoryBook
    let page: Int
    /// The screen's width.
    let width: CGFloat
    /// Dark words, on a pale table.
    let pale: Bool
    @FocusState.Binding var field: Field?
    let done: () -> Void

    var body: some View {
        // As `StoryRenderer` draws them: a card 0.92 of the screen's width.
        let k = width * 0.92 / CGFloat(StoryArt.wide), parts = StoryArt.parts(book, page: page)
        let fit = StoryArt.fit(parts, in: CGSize(width: StoryArt.wide, height: StoryArt.high))
        VStack(spacing: 0) {
            if page == 0 {
                TextField("Title", text: text { $0.title } set: { $0.title = $1 })
                    .font(Font(StoryArt.font(parts[0].size * fit.scale * k, script: true)))
                    .focused($field, equals: .words)
                TextField("For", text: text { $0.dedication } set: { $0.dedication = $1 }, axis: .vertical)
                    .font(Font(StoryArt.font(parts[1].size * fit.scale * k, script: false)))
                    .focused($field, equals: .dedication)
            } else {
                TextField("Words", text: page == book.count - 1 ? text(lines: true) { $0.letter } set: { $0.letter = $1 } : line, axis: .vertical)
                    .font(Font(StoryArt.font(parts[0].size * fit.scale * k, script: false)))
                    .lineSpacing(parts[0].size * fit.scale * k * 0.12)
                    .frame(width: max(fit.width * k + 24, 160))
                    .focused($field, equals: .words)
            }
        }
        .multilineTextAlignment(.center)
        .foregroundStyle(pale ? Color(red: 0.106, green: 0.173, blue: 0.333) : Color(red: 1, green: 0.953, blue: 0.863))
        .shadow(color: .black.opacity(pale ? 0 : 0.7), radius: 4, y: 1)
        .tint(StoryGlass.amber)
        .submitLabel(.done)
        .onSubmit(done)
        .frame(width: width * 0.94)
        .accessibilityIdentifier("story-pen")
    }

    private var line: Binding<String> {
        let key = StoryWords.key(book.pages[page - 1].start), usual = StoryWords.lines[book.pages[page - 1].month - 1]
        return text { $0.lines[key] ?? usual } set: { $0.lines[key] = $1 }
    }

    /// `lines`: it may have some. Elsewhere Return is Done.
    private func text(lines: Bool = false, _ get: @escaping (StoryWords) -> String, set: @escaping (inout StoryWords, String) -> Void) -> Binding<String> {
        Binding { get(editor.words) } set: { new in
            guard !lines, new.contains("\n") else { if new != get(editor.words) { set(&editor.words, new) }; return }
            let flat = new.replacingOccurrences(of: "\n", with: new.hasSuffix("\n") ? "" : " ")
            if flat != get(editor.words) { set(&editor.words, flat) }
            if new.hasSuffix("\n") { done() }
        }
    }
}

/// Above the keyboard: say what happened that month, and get lines to choose from.
struct StoryDesk: View {
    /// Nil on the cover and the last page, which speak of the whole year.
    let month: String?
    @Binding var notes: String
    @FocusState.Binding var field: StoryPen.Field?
    let use: (String) -> Void
    let done: () -> Void
    @State private var ideas: [String] = []
    @State private var writing: Task<Void, Never>?
    @State private var failed = false

    private var said: Bool { !notes.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    var body: some View {
        VStack(spacing: 10) {
            if month == nil || !StoryWriter.available {
                HStack { Spacer(); StoryKnob("Done", "checkmark", id: "story-wrote", done: true, action: done) }.padding(.trailing, 16)
            } else { panel }
        }
        .dynamicTypeSize(...DynamicTypeSize.accessibility1)
        .padding(.horizontal, 8).padding(.bottom, 8)
        .animation(.spring(duration: 0.4), value: ideas)
        .animation(.spring(duration: 0.4), value: writing == nil)
        .onChange(of: month) { writing?.cancel(); (writing, ideas, failed) = (nil, [], false) }
        .onDisappear { writing?.cancel() }
    }

    private var panel: some View {
        VStack(spacing: 10) {
            if writing != nil || !ideas.isEmpty { cards }
            if failed { Text("That didn’t work. Try again in other words.").font(.footnote).foregroundStyle(.white.opacity(0.85)) }
            HStack(spacing: 8) {
                TextField("", text: $notes, prompt: Text("What happened?").foregroundStyle(.white.opacity(0.65)))
                    .foregroundStyle(.white)
                    .tint(StoryGlass.amber)
                    .focused($field, equals: .notes)
                    .submitLabel(.go)
                    .onSubmit(suggest)
                    .padding(.horizontal, 16)
                    .frame(height: 44)
                    .background(.black.opacity(0.24), in: Capsule())
                    .accessibilityLabel("What happened in \(month ?? "")?")
                    .accessibilityIdentifier("story-notes")
                Button(action: suggest) {
                    Text("Suggest").font(.system(size: 16, weight: .semibold)).foregroundStyle(.white)
                        .padding(.horizontal, 16).frame(height: 44)
                        .background { StoryPill(shape: Capsule()) }
                        .contentShape(Capsule())
                }
                .buttonStyle(StoryPress())
                .disabled(writing != nil)
                    .accessibilityIdentifier("story-suggest")
                StoryKnob("Done", "checkmark", id: "story-wrote", size: 44, done: true, flat: true, action: done)
            }
        }
        .padding(10)
        .storyGlass(in: RoundedRectangle(cornerRadius: 32, style: .continuous), deep: true)
    }

    private var cards: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 10) {
                ForEach(ideas, id: \.self) { idea in
                    Button { use(idea) } label: {
                        Text(idea).font(StoryGlass.serif(17, italic: true)).foregroundStyle(.white).multilineTextAlignment(.leading).minimumScaleFactor(0.7)
                            .padding(.horizontal, 16).padding(.vertical, 8)
                            .frame(width: 210, height: 92, alignment: .leading)
                            .background { StoryPill(shape: RoundedRectangle(cornerRadius: 20, style: .continuous)) }
                    }
                    .buttonStyle(StoryPress())
                    .accessibilityHint("Puts it on the page")
                    .accessibilityIdentifier("story-idea")
                    .transition(.scale(scale: 0.9).combined(with: .opacity))
                }
                if writing != nil { ProgressView().tint(.white).frame(width: ideas.isEmpty ? 210 : 60, height: 92) }
            }
        }
        .scrollIndicators(.hidden)
        .scrollClipDisabled()
        .frame(height: 92)
        .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }

    /// Three different ones, as they come. Written on the phone.
    private func suggest() {
        guard let month, writing == nil else { return }
        guard said else { field = .notes; return }
        (ideas, failed) = ([], false)
        let notes = notes
        writing = Task {
            for _ in 0..<5 where ideas.count < 3 && !Task.isCancelled {
                if let line = try? await StoryWriter.line(month: month, notes: notes), !Task.isCancelled, !line.isEmpty, !ideas.contains(line) { ideas.append(line) }
            }
            guard !Task.isCancelled else { return }
            failed = ideas.isEmpty
            writing = nil
        }
    }
}
