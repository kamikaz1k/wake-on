import Photos
import SwiftUI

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

/// A month's photos, oldest first.
struct StoryMonthPhotos: Identifiable {
    let start: Date, photos: [StoryPhoto]
    var id: Date { start }
}
