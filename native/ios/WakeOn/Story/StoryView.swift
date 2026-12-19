import Photos
import SwiftUI

/// The storybook's first step: the year's photos, five a month, chosen on the phone. Tap one to
/// see it larger or swap it. (The snow globe pages come next: docs/storybook.md.)
struct StoryView: View {
    @ObservedObject private var scanner = StoryScanner.shared
    @State private var selected: StoryPhoto?

    var body: some View {
        List {
            switch scanner.state {
            case .idle:
                Section {
                    Button("Find This Year’s Photos") { scanner.start() }
                        .accessibilityIdentifier("story-scan")
                } footer: {
                    Text("\(Agent.name) looks through the last twelve months of your photos and picks the best moments of each month. This happens on your iPhone; no photos are uploaded. The first time can take several minutes, so keep \(Agent.name) open.")
                }
            case .denied:
                Section {
                    Button("Open Settings") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                } footer: {
                    Text("\(Agent.name) needs access to your photos to make a storybook.")
                }
            case let .scanning(done, total):
                Section {
                    ProgressView(value: Double(done), total: Double(max(total, 1))) {
                        Text("Looking through your year")
                    } currentValueLabel: {
                        Text("\(done) of \(total) photos").monospacedDigit()
                    }
                    Button("Stop") { scanner.stop() }
                } footer: {
                    Text("Keep \(Agent.name) open. If it stops, it carries on from here next time.")
                }
            case .ready:
                if scanner.limited {
                    Section { } footer: {
                        Text("\(Agent.name) can only see the photos you shared with it. Allow all photos in Settings › Apps › \(Agent.name) to use the whole year.")
                    }
                }
            }
            // Saved picks stay up while new photos are looked at.
            ForEach(scanner.months) { month in
                Section {
                    if month.picks.isEmpty {
                        Text("No photos").foregroundStyle(.secondary)
                    } else {
                        picks(month)
                    }
                } header: {
                    Text(month.start.formatted(.dateTime.month(.wide).year()))
                } footer: {
                    if !month.picks.isEmpty { Text("Picked from \(month.total)") }
                }
            }
        }
        .animation(.default, value: scanner.months)
        .navigationTitle("Year Storybook")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if scanner.state == .ready {
                Menu("More", systemImage: "ellipsis") {
                    Button("Look for New Photos", systemImage: "arrow.clockwise") { scanner.start() }
                    Button("Undo All Swaps", systemImage: "arrow.uturn.backward") { scanner.undoSwaps() }
                        .disabled(!scanner.hasSwaps)
                }
            }
        }
        .sheet(item: $selected) { photo in
            StoryPhotoSheet(photo: photo)
        }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = scanning }
        .onChange(of: scanning) { _, on in UIApplication.shared.isIdleTimerDisabled = on }
        .onDisappear { UIApplication.shared.isIdleTimerDisabled = false }
        .task { scanner.open() }
        #if DEBUG
        .task { if ProcessInfo.processInfo.arguments.contains("-story-scan") { scanner.start() } }
        #endif
    }

    private var scanning: Bool { if case .scanning = scanner.state { true } else { false } }

    private func picks(_ month: StoryPicker.Month) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 5), spacing: 6) {
            ForEach(month.picks) { photo in
                Button { selected = photo } label: {
                    Color.clear.aspectRatio(0.8, contentMode: .fit)
                        .overlay { StoryImage(id: photo.id, side: 300).scaledToFill() }
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Photo from \(photo.date.formatted(date: .long, time: .omitted))")
                .accessibilityIdentifier("story-photo")
            }
        }
        .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
    }
}

private struct StoryPhotoSheet: View {
    @State var photo: StoryPhoto
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            StoryImage(id: photo.id, side: 1400, network: true)
                .scaledToFit()
                .id(photo.id)
                .transition(.opacity)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .navigationTitle(photo.date.formatted(date: .long, time: .omitted))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                    ToolbarItem(placement: .bottomBar) {
                        Button("Use a Different Photo", action: swap)
                            .accessibilityIdentifier("story-swap")
                    }
                }
        }
    }

    /// Shows the photo that came in, so it can be swapped again; closes when the month has no more.
    private func swap() {
        if let next = StoryScanner.shared.swap(photo) {
            withAnimation { photo = next }
        } else {
            dismiss()
        }
    }
}

/// A photo from the library. `network`: fetch it from iCloud when the phone only has a small copy.
private struct StoryImage: View {
    let id: String
    let side: CGFloat
    var network = false
    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image { Image(uiImage: image).resizable() } else { Rectangle().fill(.quaternary) }
        }
        .task(id: id) {
            for await next in Self.images(id: id, side: side, network: network) { image = next }
        }
    }

    /// A quick small copy first, then the sharp one.
    private static func images(id: String, side: CGFloat, network: Bool) -> AsyncStream<UIImage> {
        AsyncStream { stream in
            guard let asset = PHAsset.fetchAssets(withLocalIdentifiers: [id], options: nil).firstObject else { return stream.finish() }
            let options = PHImageRequestOptions()
            options.deliveryMode = .opportunistic
            options.isNetworkAccessAllowed = network
            let request = PHImageManager.default().requestImage(
                for: asset, targetSize: CGSize(width: side, height: side), contentMode: .aspectFit, options: options
            ) { image, info in
                if let image { stream.yield(image) }
                if info?[PHImageResultIsDegradedKey] as? Bool != true { stream.finish() }
            }
            stream.onTermination = { _ in PHImageManager.default().cancelImageRequest(request) }
        }
    }
}
