import SwiftUI

/// What the cover's globe could show: a photo, or the one it has when nobody picks.
enum StoryCoverPick: Equatable { case photo(String), usual }

/// Chooses the photo in the cover's globe, from the whole year and not only the book. It's under
/// the open book's globe, which shows each one as it's tapped. Nothing changes until it's used.
struct StoryCoverView: View {
    /// The one in the globe now.
    let shown: String?
    @Binding var trying: StoryCoverPick?
    let use: () -> Void
    /// Whether the grid is on its way, for whoever draws behind it.
    let scrolling: (Bool) -> Void
    @State private var months: [StoryMonthPhotos]
    @Environment(\.dismiss) private var dismiss

    init(months: [StoryPicker.Month], shown: String?, trying: Binding<StoryCoverPick?>, scrolling: @escaping (Bool) -> Void, use: @escaping () -> Void) {
        (self.shown, _trying, self.scrolling, self.use) = (shown, trying, scrolling, use)
        // Once: it's a search through the whole year.
        _months = State(initialValue: StoryScanner.shared.all(in: months).filter { !$0.photos.isEmpty })
    }

    var body: some View {
        NavigationStack {
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 4), spacing: 2, pinnedViews: .sectionHeaders) {
                        ForEach(months) { month in
                            Section {
                                ForEach(month.photos) { photo in
                                    StoryTile(photo: photo, on: photo.id == shown) { trying = .photo(photo.id) }
                                        .equatable()
                                        .accessibilityIdentifier("story-cover-photo")
                                }
                            } header: {
                                Text(month.start.formatted(.dateTime.month(.wide).year()))
                                    .font(.headline)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(.horizontal).padding(.vertical, 6)
                                    .background(.bar)
                            }
                        }
                    }
                }
                .contentMargins(.bottom, 24, for: .scrollContent)
                .modifier(Scrolling(tell: scrolling))
                .onAppear { scroll.scrollTo(shown, anchor: .center) }
            }
            .navigationTitle("Cover Photo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.accessibilityIdentifier("story-cover-cancel") }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Use") { use() }.disabled(trying == nil).accessibilityIdentifier("story-cover-use")
                }
                ToolbarItem(placement: .secondaryAction) {
                    Button("Show the Suggested One", systemImage: "arrow.uturn.backward") { trying = .usual }.accessibilityIdentifier("story-cover-reset")
                }
            }
        }
        .task { await StoryLibrary.shared.warm(months.flatMap { $0.photos.map(\.id) }) }
        .sensoryFeedback(.selection, trigger: shown)
        .onDisappear { scrolling(false) }
    }

    private struct Scrolling: ViewModifier {
        let tell: (Bool) -> Void
        func body(content: Content) -> some View {
            if #available(iOS 18, *) { content.onScrollPhaseChange { _, phase in tell(phase != .idle) } } else { content }
        }
    }
}

/// A month's photos, oldest first.
struct StoryMonthPhotos: Identifiable {
    let start: Date, photos: [StoryPhoto]
    var id: Date { start }
}

/// A photo in a grid to choose from.
struct StoryTile: View, Equatable {
    let photo: StoryPhoto
    let on: Bool
    let choose: () -> Void

    nonisolated static func == (a: StoryTile, b: StoryTile) -> Bool { a.photo.id == b.photo.id && a.on == b.on }

    var body: some View {
        Button(action: choose) {
            Color.clear.aspectRatio(1, contentMode: .fit)
                .overlay { StoryImage(id: photo.id, side: 300, frees: true).scaledToFill() }
                .clipped()
                .overlay(alignment: .topLeading) { StoryLiveBadge(id: photo.id) }
                .overlay(alignment: .bottomTrailing) {
                    if on {
                        Image(systemName: "checkmark.circle.fill")
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, .tint)
                            .padding(5)
                    }
                }
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Photo from \(photo.date.formatted(date: .long, time: .shortened))")
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}
