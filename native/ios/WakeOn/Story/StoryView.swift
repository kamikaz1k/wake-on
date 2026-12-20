import Photos
import SwiftUI

/// The storybook's first step: the year's photos, five a month, chosen on the phone. Tap one to
/// see it larger, look through the rest of its month, and choose another. Then open the book (`StoryBookView`).
struct StoryView: View {
    @ObservedObject private var scanner = StoryScanner.shared
    @State private var selected: StorySelection?
    @State private var reading = false
    @State private var covering = false
    @State private var words = StoryWords.load()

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
            if scanner.months.contains(where: { !$0.picks.isEmpty }) {
                Section {
                    Button("Open the Book", systemImage: "book") { reading = true }
                        .accessibilityIdentifier("story-open")
                    Button { covering = true } label: {
                        LabeledContent {
                            if let id = StoryBook(months: scanner.months, words: words).cover.first {
                                StoryImage(id: id, side: 200).scaledToFill().frame(width: 44, height: 44).clipShape(.circle).id(id)
                            }
                        } label: {
                            Label("Cover Photo", systemImage: "snowflake")
                        }
                    }
                    .accessibilityIdentifier("story-cover")
                }
            }
            // Saved picks stay up while new photos are looked at.
            ForEach(scanner.months) { month in
                Section {
                    if month.picks.isEmpty, scanner.all(in: month).isEmpty {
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
                    Button("Undo All Changes", systemImage: "arrow.uturn.backward") { scanner.undoChanges() }
                        .disabled(!scanner.hasChanges)
                }
            }
        }
        .sheet(item: $selected) { StoryMonthSheet($0) }
        .onChange(of: words) { words.save() }
        // The open book changes them too.
        .onChange(of: reading) { words = .load() }
        .onChange(of: covering) { words = .load() }
        .fullScreenCover(isPresented: $reading) { StoryBookView(months: scanner.months) }
        // Chosen where it can be seen: in the globe.
        .fullScreenCover(isPresented: $covering) { StoryBookView(months: scanner.months, onlyCover: true) }
        #if DEBUG
        .onChange(of: scanner.state) { _, state in
            if state == .ready, ProcessInfo.processInfo.arguments.contains("-story-page") { reading = true }
        }
        #endif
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
                Button { selected = StorySelection(month: month, photo: photo) } label: {
                    Color.clear.aspectRatio(0.8, contentMode: .fit)
                        .overlay { StoryImage(id: photo.id, side: 300).scaledToFill() }
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Photo from \(photo.date.formatted(date: .long, time: .omitted))")
                .accessibilityIdentifier("story-photo")
            }
            if month.picks.count < StoryPicker.perMonth, scanner.all(in: month).count > month.picks.count {
                Button { selected = StorySelection(month: month, photo: nil) } label: {
                    RoundedRectangle(cornerRadius: 8).fill(.quaternary).aspectRatio(0.8, contentMode: .fit)
                        .overlay { Image(systemName: "plus").foregroundStyle(.secondary) }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Add a Photo")
                .accessibilityIdentifier("story-add")
            }
        }
        .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
    }
}

/// Which month to look through, and the pick it started from (nil: adding one).
private struct StorySelection: Identifiable {
    let month: StoryPicker.Month
    let photo: StoryPhoto?
    var id: String { photo?.id ?? "\(month.start)" }
}

/// Swipe through every photo of the month, or see them all as a grid, and put any in the book.
private struct StoryMonthSheet: View {
    let name: String
    private let start: Date
    private let photos: [StoryPhoto]
    @ObservedObject private var scanner = StoryScanner.shared
    /// The photo in view.
    @State private var current: String?
    /// The pick that "Use This Photo" takes the place of.
    @State private var replacing: StoryPhoto?
    @State private var grid: Bool
    @Environment(\.dismiss) private var dismiss

    init(_ selection: StorySelection) {
        start = selection.month.start
        name = start.formatted(.dateTime.month(.wide))
        photos = StoryScanner.shared.all(in: selection.month)
        _current = State(initialValue: selection.photo?.id ?? photos.first?.id)
        _replacing = State(initialValue: selection.photo)
        _grid = State(initialValue: selection.photo == nil)
    }

    private var picks: [StoryPhoto] { scanner.months.first { $0.start == start }?.picks ?? [] }
    private var photo: StoryPhoto? { photos.first { $0.id == current } }
    private var inBook: Bool { picks.contains { $0.id == current } }

    var body: some View {
        NavigationStack {
            pager
                .navigationTitle(photo?.date.formatted(date: .long, time: .omitted) ?? name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("All Photos from \(name)", systemImage: "square.grid.3x3") { grid = true }
                            .accessibilityIdentifier("story-grid")
                    }
                    ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                    ToolbarItem(placement: .bottomBar) {
                        if inBook {
                            Button("Suggest Another", action: suggest).accessibilityIdentifier("story-swap")
                        } else {
                            Button("Use This Photo", action: use).accessibilityIdentifier("story-use")
                        }
                    }
                }
                .navigationDestination(isPresented: $grid) { gallery }
        }
    }

    private var pager: some View {
        VStack {
            ScrollView(.horizontal) {
                LazyHStack(spacing: 0) {
                    ForEach(photos) { photo in
                        StoryImage(id: photo.id, side: 1400, network: true, frees: true)
                            .scaledToFit()
                            .containerRelativeFrame([.horizontal, .vertical])
                            .accessibilityLabel("Photo from \(photo.date.formatted(date: .long, time: .shortened))")
                    }
                }
                .scrollTargetLayout()
            }
            .scrollTargetBehavior(.paging)
            .scrollPosition(id: $current)
            .scrollIndicators(.hidden)
            Label("In the Book", systemImage: "checkmark.circle.fill")
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .opacity(inBook ? 1 : 0)
                .accessibilityHidden(!inBook)
                .padding(.bottom, 8)
        }
    }

    private var gallery: some View {
        ScrollViewReader { scroll in
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 2), count: 4), spacing: 2) {
                    ForEach(photos) { photo in
                        StoryTile(photo: photo, on: picks.contains { $0.id == photo.id }) {
                            current = photo.id
                            grid = false
                        }
                        .equatable()
                        .accessibilityIdentifier("story-gallery-photo")
                        .id(photo.id)
                    }
                }
            }
            .task { await StoryLibrary.shared.warm(photos.map(\.id)) }
            .onAppear { scroll.scrollTo(current, anchor: .center) }
        }
        .navigationTitle(name)
        .navigationBarTitleDisplayMode(.inline)
    }

    private func use() {
        guard let photo else { return }
        // Already swapped out meanwhile: just add this one.
        let old = replacing.flatMap { old in picks.first { $0.id == old.id } }
        withAnimation { scanner.use(photo, insteadOf: old) }
        replacing = photo
    }

    /// Shows the photo that came in, so it can be swapped again; closes when the month has no more.
    private func suggest() {
        guard let photo else { return }
        guard let next = scanner.swap(photo) else { return dismiss() }
        if replacing?.id == photo.id { replacing = next }
        current = next.id
    }
}

/// The library's entries for photos, looked up once and never on the main thread: that takes long
/// enough to make a grid stutter.
actor StoryLibrary {
    static let shared = StoryLibrary()
    private var assets: [String: PHAsset] = [:]

    func warm(_ ids: [String]) {
        let new = ids.filter { assets[$0] == nil }
        guard !new.isEmpty else { return }
        PHAsset.fetchAssets(withLocalIdentifiers: new, options: nil).enumerateObjects { asset, _, _ in self.assets[asset.localIdentifier] = asset }
    }

    func asset(_ id: String) -> PHAsset? {
        warm([id])
        return assets[id]
    }
}

/// Marks a Live Photo: it can move in a globe.
struct StoryLiveBadge: View {
    let id: String
    @State private var live = false

    var body: some View {
        ZStack {
            if live { Image(systemName: "livephoto").font(.caption).foregroundStyle(.white).shadow(radius: 2).padding(5) }
        }
        .accessibilityHidden(true)
        .task(id: id) { live = await StoryLibrary.shared.asset(id)?.mediaSubtypes.contains(.photoLive) ?? false }
    }
}

/// A photo from the library. `network`: fetch it from iCloud when the phone only has a small copy.
struct StoryImage: View {
    let id: String
    let side: CGFloat
    var network = false
    /// Lets go of the picture when it scrolls away: a month can have hundreds.
    var frees = false
    @State private var image: UIImage?

    /// The small ones seen last, to be there at once when they scroll back.
    private static let recent = { let c = NSCache<NSString, UIImage>(); c.countLimit = 240; return c }()

    var body: some View {
        Group {
            if let image { Image(uiImage: image).resizable() } else { Rectangle().fill(.quaternary) }
        }
        .onDisappear { if frees { image = nil } }
        .task(id: id) {
            let key = "\(id) \(side)" as NSString
            if let known = Self.recent.object(forKey: key) { image = known; return }
            guard let asset = await StoryLibrary.shared.asset(id) else { return }
            var last: UIImage?
            for await next in Self.images(asset, side: side, network: network) { image = next; last = next }
            if side <= 300, !Task.isCancelled, let last { Self.recent.setObject(last, forKey: key) }
        }
    }

    /// A quick small copy first, then the sharp one, both ready to be drawn.
    private static func images(_ asset: PHAsset, side: CGFloat, network: Bool) -> AsyncStream<UIImage> {
        AsyncStream { stream in
            let options = PHImageRequestOptions()
            options.deliveryMode = .opportunistic
            options.resizeMode = .fast
            options.isNetworkAccessAllowed = network
            let request = PHImageManager.default().requestImage(
                for: asset, targetSize: CGSize(width: side, height: side), contentMode: .aspectFit, options: options
            ) { image, info in
                let last = info?[PHImageResultIsDegradedKey] as? Bool != true
                guard let image else { if last { stream.finish() }; return }
                // Otherwise it's unpacked as it's first drawn, on the main thread.
                image.prepareForDisplay { ready in
                    stream.yield(ready ?? image)
                    if last { stream.finish() }
                }
            }
            stream.onTermination = { _ in PHImageManager.default().cancelImageRequest(request) }
        }
    }
}
