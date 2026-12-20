import Photos
import SwiftUI

/// Chooses the photo in the cover's globe, from the whole year and not only the book. Over the open
/// book, the globe shows each one as it's tapped.
struct StoryCoverView: View {
    @Binding var words: StoryWords
    let months: [StoryPicker.Month]
    @ObservedObject private var scanner = StoryScanner.shared
    @Environment(\.dismiss) private var dismiss

    private var chosen: String? { StoryBook(months: months, words: words).cover.first }

    var body: some View {
        let chosen = chosen
        NavigationStack {
            ScrollViewReader { scroll in
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 4), spacing: 2, pinnedViews: .sectionHeaders) {
                        ForEach(months) { month in
                            let photos = scanner.all(in: month)
                            if !photos.isEmpty {
                                Section {
                                    ForEach(photos) { photo in tile(photo, on: photo.id == chosen) }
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
                }
                .contentMargins(.bottom, 24, for: .scrollContent)
                .onAppear { scroll.scrollTo(chosen, anchor: .center) }
            }
            .navigationTitle("Cover Photo")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Reset") { words.putOnCover(nil, book: StoryBook(months: months, words: words)) }
                        .disabled(words.coverPick == nil)
                        .accessibilityIdentifier("story-cover-reset")
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
        .sensoryFeedback(.selection, trigger: chosen)
    }

    private func tile(_ photo: StoryPhoto, on: Bool) -> some View {
        Button { words.putOnCover(photo.id, book: StoryBook(months: months, words: words)) } label: {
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
        .accessibilityIdentifier("story-cover-photo")
        .id(photo.id)
    }
}
