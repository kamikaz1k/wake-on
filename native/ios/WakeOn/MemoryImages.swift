import CryptoKit
import Foundation
import UIKit

/// The pictures in the home screen's bubbles: one per concept, made once by OpenAI's image model
/// in a fixed style, shrunk to `pixels` (PNG, transparent around the object) and kept in Application Support/memory-images, named by
/// a hash of what it shows. Only concepts without a picture cost anything; pictures no concept
/// uses any more are deleted.
@MainActor
final class MemoryImages: ObservableObject {
    static let shared = MemoryImages()

    nonisolated static let model = "gpt-image-2.6-flare"
    nonisolated static let pixels: CGFloat = 192
    nonisolated static let subjectLimit = 200
    static let concurrent = 3
    static let endpoint = URL(string: "https://api.openai.com/v1/images/generations")!

    /// Kept word for word in the server (server/src/index.js, imagePrompt). Porcelain lit by the
    /// clouds' own sun, so it belongs in the sky (glossy soft 3D looked cheap, 2026-12-12). The
    /// object rests in a cloud, so the picture has a transparent background.
    nonisolated static func prompt(_ subject: String) -> String {
        "A single \(subject), as a small simplified sculpture in unglazed matte porcelain, warm white with one muted accent " +
            "colour (terracotta, sage, indigo or ochre). Lit by a low warm afternoon sun from the upper left: " +
            "soft cream highlights, cool periwinkle-violet shadows, a thin warm rim on the lit edge. Calm, " +
            "slightly hazy air, like an object in a painted anime sky. No gloss, no outline. Isolated on a fully " +
            "transparent background: no backdrop, no floor, no cast shadow, no cloud, no circle or frame. No text, " +
            "letters, logos or faces."
    }

    nonisolated static func request(_ subject: String) -> [String: Any] {
        ["model": model, "prompt": prompt(subject), "size": "1024x1024", "quality": "low", "n": 1,
         "background": "transparent", "output_format": "png"]
    }

    /// Goes up when a picture is made, so the orbit redraws. The pictures themselves are in a
    /// plain cache: reading one during a view update mustn't publish a change.
    @Published private(set) var version = 0
    /// Loaded pictures by file name, so the orbit doesn't read files every frame.
    private var images: [String: UIImage] = [:]
    private var inFlight: Set<String> = []
    private let folder: URL

    init(folder: URL = MemoryImages.defaultFolder) {
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    nonisolated static var defaultFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("memory-images", isDirectory: true)
    }

    /// Bumped when the style changes, so pictures in the old style are made again.
    nonisolated static let styleVersion = 4

    nonisolated static func fileName(_ subject: String) -> String {
        let key = "\(styleVersion)|" + subject.lowercased()
        return SHA256.hash(data: Data(key.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined() + ".png"
    }

    /// The concept's picture: cached in memory, or on disk. Nil while it's being made.
    func image(for concept: MemoryConcept) -> UIImage? {
        let name = Self.fileName(concept.imageSubject)
        if let image = images[name] { return image }
        guard let image = UIImage(contentsOfFile: folder.appendingPathComponent(name).path) else { return nil }
        images[name] = image
        return image
    }

    /// Makes the pictures these concepts don't have yet, a few at a time, and deletes ones no
    /// concept shows any more.
    func fetchMissing(for concepts: [MemoryConcept], credential: String) {
        let subjects = concepts.map(\.imageSubject)
        let keep = Set(subjects.map(Self.fileName))
        for file in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where !keep.contains(file) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(file))
            images[file] = nil
        }
        let missing = subjects.filter { subject in
            let name = Self.fileName(subject)
            return !inFlight.contains(name) && !FileManager.default.fileExists(atPath: folder.appendingPathComponent(name).path)
        }
        guard !missing.isEmpty else { return }
        missing.forEach { inFlight.insert(Self.fileName($0)) }
        Task {
            await withTaskGroup(of: Void.self) { group in
                var queue = missing[...]
                func next() {
                    guard let subject = queue.popFirst() else { return }
                    group.addTask { await self.make(subject, credential: credential) }
                }
                for _ in 0..<Self.concurrent { next() }
                while await group.next() != nil { next() }
            }
        }
    }

    private func make(_ subject: String, credential: String) async {
        let name = Self.fileName(subject)
        defer { inFlight.remove(name) }
        let started = Date()
        do {
            let data = try await Self.generate(subject, credential: credential)
            guard let image = UIImage(data: data).map(Self.shrink), let png = image.pngData() else {
                throw VoiceError.message("unreadable image")
            }
            try png.write(to: folder.appendingPathComponent(name), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            images[name] = image
            version += 1
            VoiceSessionController.appLog("memory_image made ms=\(Int(Date().timeIntervalSince(started) * 1000)) bytes=\(png.count)")
        } catch {
            VoiceSessionController.appLog("memory_image failed \(error)")
        }
    }

    nonisolated static func shrink(_ image: UIImage) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = false
        return UIGraphicsImageRenderer(size: CGSize(width: pixels, height: pixels), format: format).image { _ in
            image.draw(in: CGRect(x: 0, y: 0, width: pixels, height: pixels))
        }
    }

    /// Straight from OpenAI with a key; from the Pixie server with an invite code (which holds
    /// the style and model, so the endpoint can only make these pictures).
    private static func generate(_ subject: String, credential: String) async throws -> Data {
        let url: URL, body: [String: Any]
        if LobbyServer.isInviteCode(credential) {
            guard let server = LobbyServer.url else { throw VoiceError.message("No \(Agent.name) server in this build.") }
            url = server.appendingPathComponent("v1/memory/image")
            body = ["subject": subject]
        } else {
            url = endpoint
            body = request(subject)
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 90
        LobbyServer.authorize(&request, credential: credential)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200, let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let image = imageData(json) else {
            throw VoiceError.message("image failed: HTTP \(status)")
        }
        return image
    }

    /// The picture from OpenAI's reply (`data[0].b64_json`) or the server's (`image`).
    nonisolated static func imageData(_ json: [String: Any]) -> Data? {
        let base64 = json["image"] as? String
            ?? ((json["data"] as? [[String: Any]])?.first?["b64_json"] as? String)
        return base64.flatMap { Data(base64Encoded: $0) }
    }
}
