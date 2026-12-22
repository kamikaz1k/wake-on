import Photos
import SwiftUI
import UIKit

/// Reads the last twelve months of the photo library and keeps what `StoryPicker` needs. Photos
/// are looked at on the phone (`StoryVision`) and never uploaded. What was found is cached, so a
/// second scan only looks at new or edited photos, and a scan that's stopped carries on. Saved
/// picks show at once (`open`); new photos are looked at behind them.
@MainActor
final class StoryScanner: ObservableObject {
    static let shared = StoryScanner()

    enum State: Equatable { case idle, denied, scanning(done: Int, total: Int), ready }

    @Published private(set) var state: State = .idle
    @Published private(set) var months: [StoryPicker.Month] = []
    /// Only some photos are shared with Pixie.
    @Published private(set) var limited = false
    private var photos: [String: StoryPhoto] = [:]
    /// Photos Pixie can see now; nil until the library has been read.
    private var visible: Set<String>?
    private var rejected: Set<String> = []
    /// Photos the user picked themselves.
    private var chosen: Set<String> = []
    private var task: Task<Void, Never>?
    private var restored = false
    private let cache: URL
    private let choices: URL
    private let own: URL

    static let concurrent = 3
    /// Plenty for Vision, and usually on the phone even when originals are in iCloud.
    nonisolated static let side: CGFloat = 512
    nonisolated static let smallestSide = 700

    init(folder: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("story", isDirectory: true)) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        cache = folder.appendingPathComponent("photos.plist")
        choices = folder.appendingPathComponent("choices.json")
        own = folder.appendingPathComponent("chosen.json")
        if let data = try? Data(contentsOf: choices), let saved = try? JSONDecoder().decode(Set<String>.self, from: data) {
            rejected = saved
        }
        if let data = try? Data(contentsOf: own), let saved = try? JSONDecoder().decode(Set<String>.self, from: data) {
            chosen = saved
        }
        // iOS may end the app while it's away: keep what's been found so far.
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if self?.task != nil, self?.restored == true { self?.savePhotos() } }
        }
    }

    /// Shows the saved picks, then looks at what's new behind them, once while the app is open. Only
    /// restores before the first scan. True when there are picks to make a book of.
    func enter() async -> Bool {
        await restore()
        let made = months.contains { !$0.picks.isEmpty }
        if made, !looked { start() }
        return made
    }
    private var looked = false

    func start() {
        guard task == nil else { return }
        looked = true
        task = Task {
            await restore()
            await scan()
            task = nil
        }
    }

    /// Reads the last scan's findings and shows their picks.
    func restore() async {
        guard !restored else { return }
        let cache = cache
        let saved = await Task.detached(priority: .userInitiated) {
            (try? Data(contentsOf: cache)).flatMap { try? PropertyListDecoder().decode([StoryPhoto].self, from: $0) } ?? []
        }.value
        restored = true
        guard !saved.isEmpty else { return }
        photos = Dictionary(saved.map { ($0.id, $0) }) { a, _ in a }
        pick()
        state = .ready
        VoiceSessionController.appLog("story_restore photos=\(saved.count) swapped=\(rejected.count)")
    }

    /// Whether a photo has to be looked at (again). iOS also changes a photo's modification date
    /// for a new favourite, album or place, which leaves the picture as it was.
    nonisolated static func needsLook(_ saved: StoryPhoto?, modified: Date?, edited: @autoclosure () -> Bool) -> Bool {
        guard let saved else { return true }
        return saved.modified != modified && edited()
    }

    func stop() { task?.cancel() }

    /// What the user chose and took out. Setting it brings back the book as it was then.
    struct Choices: Equatable { var rejected: Set<String>, chosen: Set<String> }
    var choice: Choices {
        get { Choices(rejected: rejected, chosen: chosen) }
        set {
            let changed = rejected.symmetricDifference(newValue.rejected).union(chosen.symmetricDifference(newValue.chosen))
            guard !changed.isEmpty else { return }
            (rejected, chosen) = (newValue.rejected, newValue.chosen)
            saveChoices()
            // Only the months it's about: ranking a whole year takes a while.
            let about = changed.compactMap { photos[$0] }
            for m in months.indices where about.contains(where: months[m].contains) {
                months[m] = StoryPicker.month(months[m].start, photos: all(in: months[m]), rejected: rejected, chosen: chosen)
            }
        }
    }

    /// Puts a photo the user chose in the book, in place of `old` if given. `others`: they stay.
    func use(_ photo: StoryPhoto, insteadOf old: StoryPhoto?, keeping others: [String] = []) {
        if let old {
            rejected.insert(old.id)
            chosen.remove(old.id)
        }
        rejected.remove(photo.id)
        chosen.formUnion([photo.id] + others)
        saveChoices()
        guard let m = months.firstIndex(where: { $0.contains(photo) }) else { return }
        months[m] = StoryPicker.month(months[m].start, photos: all(in: months[m]), rejected: rejected, chosen: chosen)
        VoiceSessionController.appLog("story_use replaced=\(old != nil)")
    }

    /// Every photo of the month that was looked at, oldest first.
    func all(in month: StoryPicker.Month) -> [StoryPhoto] {
        seen.filter { month.contains($0) }.sorted { ($0.date, $0.id) < ($1.date, $1.id) }
    }

    /// The same for several months, in one go.
    func all(in months: [StoryPicker.Month]) -> [StoryMonthPhotos] {
        let sorted = seen.sorted { ($0.date, $0.id) < ($1.date, $1.id) }
        return months.map { month in StoryMonthPhotos(start: month.start, photos: sorted.filter { month.contains($0) }) }
    }

    private var seen: [StoryPhoto] { photos.values.filter { visible?.contains($0.id) ?? true } }

    /// While it looks: the last month it has been through, and a good photo now and then on the way.
    @Published private(set) var reached: Date?
    @Published private(set) var glimpses: [String] = []

    /// The months go by in order. Every third with photos leaves one of its best behind, four in all.
    private func pass(_ date: Date) {
        let month = Calendar.current.dateInterval(of: .month, for: date)?.start
        guard let month, month > reached ?? .distantPast else { return }
        let before = StoryPicker.months(endingAt: Date()).filter { $0 >= (reached ?? .distantPast) && $0 < month }
        reached = month
        for start in before where glimpses.count < 4 {
            let place = StoryPicker.months(endingAt: Date()).firstIndex(of: start) ?? 0
            guard place / 3 >= glimpses.count, let best = photos.values.filter({ !$0.utility && Calendar.current.isDate($0.date, equalTo: start, toGranularity: .month) }).max(by: { $0.score < $1.score }) else { continue }
            glimpses.append(best.id)
        }
    }

    private func scan() async {
        let access = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard access == .authorized || access == .limited else { months = []; state = .denied; return }
        limited = access == .limited
        let started = Date()
        let assets = Self.assets(since: StoryPicker.months(endingAt: started)[0])
        let ids = Set(assets.map(\.localIdentifier))
        // Forget deleted photos, but not ones that are only out of sight for now.
        if access == .authorized, !assets.isEmpty { photos = photos.filter { ids.contains($0.key) } }
        visible = ids
        var new: [PHAsset] = []
        for asset in assets {
            let id = asset.localIdentifier
            if Self.needsLook(photos[id], modified: asset.modificationDate, edited: asset.hasAdjustments) {
                new.append(asset)
            } else {
                photos[id]?.modified = asset.modificationDate
                photos[id]?.favorite = asset.isFavorite
                photos[id]?.latitude = asset.location?.coordinate.latitude
                photos[id]?.longitude = asset.location?.coordinate.longitude
            }
        }
        (reached, glimpses) = (nil, [])
        var done = assets.count - new.count, unread = 0, imageMs = 0.0, visionMs = 0.0
        if !new.isEmpty { state = .scanning(done: done, total: assets.count) }
        await withTaskGroup(of: Look.self) { group in
            var queue = new[...]
            func next() {
                guard !Task.isCancelled, let asset = queue.popFirst() else { return }
                group.addTask(priority: .userInitiated) { Self.look(at: asset) }
            }
            for _ in 0..<Self.concurrent { next() }
            while let look = await group.next() {
                imageMs += look.imageMs
                visionMs += look.visionMs
                if let photo = look.photo { photos[photo.id] = photo } else { unread += 1 }
                done += 1
                if let date = look.photo?.date { pass(date) }
                if done % 5 == 0 { state = .scanning(done: done, total: assets.count) }
                if done % 200 == 0 { savePhotos() }
                next()
            }
        }
        savePhotos()
        pick()
        state = .ready
        VoiceSessionController.appLog("story_scan photos=\(assets.count) looked=\(new.count) unread=\(unread) "
            + "ms=\(Int(Date().timeIntervalSince(started) * 1000)) utility=\(photos.values.filter(\.utility).count) "
            + "faces=\(photos.values.filter { $0.faces > 0 }.count) imageMs=\(Int(imageMs)) visionMs=\(Int(visionMs)) months=\(months.map { String($0.total) }.joined(separator: ","))")
    }

    private func pick() { months = StoryPicker.year(seen, now: Date(), rejected: rejected, chosen: chosen) }

    private func savePhotos() {
        let encoder = PropertyListEncoder()
        encoder.outputFormat = .binary
        guard let data = try? encoder.encode(Array(photos.values)) else { return }
        try? data.write(to: cache, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        // It can be made again, so it doesn't belong in backups.
        var url = cache, values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
    }

    private func saveChoices() {
        for (ids, file) in [(rejected, choices), (chosen, own)] {
            try? JSONEncoder().encode(ids).write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        }
    }

    /// The camera roll's photos since `start`, without screenshots and small saved images. Hidden
    /// photos, and all but the best of a burst, are left out by Photos itself.
    nonisolated static func assets(since start: Date) -> [PHAsset] {
        let options = PHFetchOptions()
        options.predicate = NSPredicate(format: "mediaType == %d AND creationDate >= %@", PHAssetMediaType.image.rawValue, start as NSDate)
        options.sortDescriptors = [NSSortDescriptor(key: "creationDate", ascending: true)]
        options.includeAssetSourceTypes = [.typeUserLibrary]
        var assets: [PHAsset] = []
        PHAsset.fetchAssets(with: options).enumerateObjects { asset, _, _ in
            if !asset.mediaSubtypes.contains(.photoScreenshot), min(asset.pixelWidth, asset.pixelHeight) >= smallestSide {
                assets.append(asset)
            }
        }
        return assets
    }

    /// Nil when the phone has no copy to look at (it isn't fetched from iCloud).
    private nonisolated static func look(at asset: PHAsset) -> Look {
        autoreleasepool {
            let started = Date()
            let image = localImage(asset)
            let loaded = Date()
            guard let date = asset.creationDate, let image else { return Look(imageMs: loaded.timeIntervalSince(started) * 1000) }
            let found = StoryVision.look(at: image)
            let photo = StoryPhoto(id: asset.localIdentifier, date: date, modified: asset.modificationDate,
                              latitude: asset.location?.coordinate.latitude, longitude: asset.location?.coordinate.longitude,
                              favorite: asset.isFavorite, faces: found.faces, faceQuality: found.faceQuality,
                              look: found.look, utility: found.utility, pet: found.pet, print: found.print)
            return Look(photo: photo, imageMs: loaded.timeIntervalSince(started) * 1000, visionMs: Date().timeIntervalSince(loaded) * 1000)
        }
    }

    /// One photo's findings, and how long getting the picture and looking at it took.
    private struct Look {
        var photo: StoryPhoto?
        var imageMs = 0.0
        var visionMs = 0.0
    }

    private nonisolated static func localImage(_ asset: PHAsset) -> CGImage? {
        for mode in [PHImageRequestOptionsDeliveryMode.highQualityFormat, .fastFormat] {
            let options = PHImageRequestOptions()
            options.isSynchronous = true
            options.isNetworkAccessAllowed = false
            options.deliveryMode = mode
            options.resizeMode = .fast
            var image: UIImage?
            PHImageManager.default().requestImage(for: asset, targetSize: CGSize(width: side, height: side),
                                                  contentMode: .aspectFit, options: options) { result, _ in image = result }
            if let image {
                // Upright, so Vision sees faces the right way up.
                if image.imageOrientation == .up, let cg = image.cgImage { return cg }
                let format = UIGraphicsImageRendererFormat()
                format.scale = 1
                return UIGraphicsImageRenderer(size: image.size, format: format).image { _ in image.draw(at: .zero) }.cgImage
            }
        }
        return nil
    }
}
