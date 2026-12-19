import Photos
import SwiftUI
import UIKit

/// Reads the last twelve months of the photo library and keeps what `StoryPicker` needs. Photos
/// are looked at on the phone (`StoryVision`) and never uploaded. What was found is cached, so a
/// second scan only looks at new or edited photos, and a scan that's stopped carries on.
@MainActor
final class StoryScanner: ObservableObject {
    static let shared = StoryScanner()

    enum State: Equatable { case idle, denied, scanning(done: Int, total: Int), ready }

    @Published private(set) var state: State = .idle
    @Published private(set) var months: [StoryPicker.Month] = []
    /// Only some photos are shared with Pixie.
    @Published private(set) var limited = false
    private var photos: [String: StoryPhoto] = [:]
    private var rejected: Set<String> = []
    private var task: Task<Void, Never>?
    private let cache: URL
    private let choices: URL

    static let concurrent = 3
    /// Plenty for Vision, and usually on the phone even when originals are in iCloud.
    nonisolated static let side: CGFloat = 512
    nonisolated static let smallestSide = 700

    init(folder: URL = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("story", isDirectory: true)) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        cache = folder.appendingPathComponent("photos.plist")
        choices = folder.appendingPathComponent("choices.json")
        if let data = try? Data(contentsOf: cache), let saved = try? PropertyListDecoder().decode([StoryPhoto].self, from: data) {
            photos = Dictionary(saved.map { ($0.id, $0) }) { a, _ in a }
        }
        if let data = try? Data(contentsOf: choices), let saved = try? JSONDecoder().decode(Set<String>.self, from: data) {
            rejected = saved
        }
    }

    func start() {
        guard task == nil else { return }
        task = Task {
            await scan()
            task = nil
        }
    }

    func stop() { task?.cancel() }

    /// Takes a photo out; the month's next best comes in and is returned (nil when there's none).
    @discardableResult
    func swap(_ photo: StoryPhoto) -> StoryPhoto? {
        guard let m = months.firstIndex(where: { $0.candidates.contains { $0.id == photo.id } }) else { return nil }
        rejected.insert(photo.id)
        saveChoices()
        let before = Set(months[m].picks.map(\.id))
        months[m].candidates.removeAll { $0.id == photo.id }
        let new = months[m].picks.first { !before.contains($0.id) }
        VoiceSessionController.appLog("story_swap replaced=\(new != nil) left=\(months[m].candidates.count)")
        return new
    }

    func undoSwaps() {
        rejected = []
        saveChoices()
        pick()
    }

    var hasSwaps: Bool { !rejected.isEmpty }

    private func scan() async {
        let access = await PHPhotoLibrary.requestAuthorization(for: .readWrite)
        guard access == .authorized || access == .limited else { state = .denied; return }
        limited = access == .limited
        let started = Date()
        let assets = Self.assets(since: StoryPicker.months(endingAt: started)[0])
        let ids = Set(assets.map(\.localIdentifier))
        photos = photos.filter { ids.contains($0.key) }
        let new = assets.filter { photos[$0.localIdentifier]?.modified != $0.modificationDate || photos[$0.localIdentifier] == nil }
        var done = assets.count - new.count, unread = 0
        state = .scanning(done: done, total: assets.count)
        await withTaskGroup(of: StoryPhoto?.self) { group in
            var queue = new[...]
            func next() {
                guard !Task.isCancelled, let asset = queue.popFirst() else { return }
                group.addTask(priority: .userInitiated) { Self.look(at: asset) }
            }
            for _ in 0..<Self.concurrent { next() }
            while let photo = await group.next() {
                if let photo { photos[photo.id] = photo } else { unread += 1 }
                done += 1
                if done % 5 == 0 { state = .scanning(done: done, total: assets.count) }
                if done % 500 == 0 { savePhotos() }
                next()
            }
        }
        savePhotos()
        pick()
        state = .ready
        VoiceSessionController.appLog("story_scan photos=\(assets.count) looked=\(new.count) unread=\(unread) "
            + "ms=\(Int(Date().timeIntervalSince(started) * 1000)) utility=\(photos.values.filter(\.utility).count) "
            + "faces=\(photos.values.filter { $0.faces > 0 }.count) months=\(months.map { String($0.total) }.joined(separator: ","))")
    }

    private func pick() { months = StoryPicker.year(Array(photos.values), now: Date(), rejected: rejected) }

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
        try? JSONEncoder().encode(rejected).write(to: choices, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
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
    private nonisolated static func look(at asset: PHAsset) -> StoryPhoto? {
        autoreleasepool {
            guard let date = asset.creationDate, let image = localImage(asset) else { return nil }
            let found = StoryVision.look(at: image)
            return StoryPhoto(id: asset.localIdentifier, date: date, modified: asset.modificationDate,
                              latitude: asset.location?.coordinate.latitude, longitude: asset.location?.coordinate.longitude,
                              favorite: asset.isFavorite, faces: found.faces, faceQuality: found.faceQuality,
                              look: found.look, utility: found.utility, pet: found.pet, print: found.print)
        }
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
