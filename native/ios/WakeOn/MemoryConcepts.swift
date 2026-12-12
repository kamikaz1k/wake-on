import Foundation
import UIKit

/// The bubbles that float around the orb on the home screen: concepts from Pixie's memory and
/// the user's recent requests (people, places, interests, things Pixie did), each with an SF
/// Symbol (shown until its picture is ready), a picture (`MemoryImages`), the memory notes and
/// chats it came from (`sources`) and something to ask about it. Tapping one opens those sources
/// (`MemoryDetailSheet`). Fresher and more often mentioned concepts are bigger and nearer the orb.
///
/// One small model call picks them, only when the memory or the recent chats changed and at
/// most every `minInterval`, then they're kept in Application Support/memory-concepts.json.
/// Until there are some (a new user, no network yet) the bubbles are Pixie's starter prompts.
struct MemoryConcept: Codable, Equatable, Hashable, Identifiable {
    /// A memory note, a summary of older notes, or the first thing said in a chat.
    struct Source: Codable, Equatable, Hashable {
        enum Kind: String, Codable { case memory, summary, chat }
        var kind: Kind
        var text: String
        /// When it was said (a summary: its newest note).
        var date: Date
        /// The chat log, for a chat or a note written in one.
        var chat: UUID? = nil
    }

    var label: String
    var symbol: String
    /// What tapping it says to Pixie.
    var prompt: String
    /// What its picture shows (one simple object or scene), for the image model.
    var image: String? = nil
    /// A picture shipped in the app instead of a generated one (the starters').
    var asset: String? = nil

    /// Where it came from, newest first (optional: concepts saved before 2026-12-12 have none).
    var sources: [Source]? = nil

    var id: String { label }

    /// What the picture is made from: the model's description, else the label.
    var imageSubject: String { (image?.isEmpty == false ? image : nil) ?? label }

    /// When it last came up.
    var newest: Date? { sources?.map(\.date).max() }

    /// 1 when it came up today, halving every `MemoryConcepts.freshHalfLife`; 0.5 without sources.
    func freshness(now: Date = Date()) -> Double {
        guard let newest else { return 0.5 }
        return pow(0.5, max(0, now.timeIntervalSince(newest)) / MemoryConcepts.freshHalfLife)
    }

    /// 0 for one mention, up to 1 for five or more (a summary counts as two); 0.3 without sources.
    var weight: Double {
        guard let sources, !sources.isEmpty else { return 0.3 }
        let mentions = sources.reduce(0) { $0 + ($1.kind == .summary ? 2 : 1) }
        return min(1, Double(mentions - 1) / 4)
    }
}

enum MemoryConcepts {
    static let maxConcepts = 12
    static let labelLimit = 24
    static let promptLimit = 120
    /// Memory lines and recent requests sent: the start-of-call memory, compressed to this...
    static let memoryLines = 30
    /// ...and the first thing said in this many recent chats.
    static let recentChats = 10
    static let lineLimit = 280
    static let minInterval: TimeInterval = 20 * 60
    static let freshHalfLife: TimeInterval = 7 * 86_400
    static let model = Memory.summaryModel
    static let effort = "low"

    /// Kept word for word in the server (server/src/index.js, CONCEPT_INSTRUCTIONS).
    static let instructions = """
    You pick concepts for small bubbles that float around a voice assistant's orb on the user's \
    home screen. The input is the assistant's memory notes about the user and the user's recent \
    requests. Pick up to 12 distinct concepts: interests, places, plans, people the user \
    mentioned, and things the assistant did for them (music played, apps made, reminders set). \
    Prefer recurring and recent ones. For each give: label, 1 to 3 words, at most 22 characters, \
    in Title Case; sources, the numbers of the input lines it comes from (each line starts with its \
    number in brackets); image, a short description of one simple object or small scene that pictures \
    it, with no text, logos or real people; symbol, an SF Symbol name that exists in iOS 17 (such as music.note, airplane, \
    fork.knife, figure.run, calendar, house, book, cart, leaf, pawprint, gamecontroller); prompt, \
    one short thing the user might say to the assistant next about it, in the first person (such \
    as "What's new with the Leafs?" or "Play more Fleetwood Mac"). Use only what is in the input; \
    never invent facts. Leave out anything sensitive (health, money, passwords, intimate details).
    """

    static let schema: [String: Any] = [
        "type": "object",
        "properties": [
            "concepts": [
                "type": "array",
                "items": [
                    "type": "object",
                    "properties": [
                        "label": ["type": "string"],
                        "sources": ["type": "array", "items": ["type": "integer"]] as [String: Any],
                        "image": ["type": "string"],
                        "symbol": ["type": "string"],
                        "prompt": ["type": "string"],
                    ],
                    "required": ["label", "sources", "image", "symbol", "prompt"],
                    "additionalProperties": false,
                ] as [String: Any],
            ] as [String: Any],
        ],
        "required": ["concepts"],
        "additionalProperties": false,
    ]

    /// Pixie's starter prompts, for before there are concepts of the user's own.
    static let starters: [MemoryConcept] = Onboarding.starters
        .filter { !$0.tools.contains("send_feedback") }
        .prefix(maxConcepts)
        .enumerated()
        .map { index, starter in
            MemoryConcept(label: shortLabel(starter.text), symbol: starter.icon, prompt: starter.text,
                          asset: "MemoryStarter\(index)")
        }

    /// "Play a song by Fleetwood Mac on Spotify" → "Play a song by Fleetwood…": starters are
    /// sentences; bubbles want a few words.
    static func shortLabel(_ text: String) -> String {
        let words = text.split(separator: " ")
        var label = ""
        for word in words {
            let next = label.isEmpty ? String(word) : label + " " + word
            if next.count > labelLimit - 2 { return label + "…" }
            label = next
        }
        return label
    }

    // MARK: Input

    /// One numbered input line and what it came from.
    struct Input: Equatable {
        var line: String
        var source: MemoryConcept.Source
    }

    /// What the model reads: compressed memory, then recent requests (newest first).
    static func inputs(memory: Memory, logs: [ChatLog]) -> [Input] {
        var inputs = memory.cover(budget: memoryLines).map { unit -> Input in
            switch unit {
            case let .note(note):
                Input(line: "Memory: " + Memory.text(unit), source: .init(kind: .memory, text: note.text, date: note.time, chat: note.call))
            case let .summary(summary):
                Input(line: "Memory: " + Memory.text(unit), source: .init(kind: .summary, text: summary.text, date: summary.to))
            }
        }
        inputs += logs.prefix(recentChats).compactMap { log -> Input? in
            guard let first = log.lines.first(where: { $0.speaker == "You" })?.text else { return nil }
            let text = Memory.oneLine(first)
            guard !text.isEmpty else { return nil }
            return Input(line: "Request [\(Memory.day.string(from: log.started))]: " + text,
                         source: .init(kind: .chat, text: text, date: log.started, chat: log.id))
        }
        return inputs
    }

    /// The input lines as sent, each with its number for `sources`.
    static func lines(_ inputs: [Input]) -> [String] {
        inputs.enumerated().map { index, input in
            let line = "[\(index + 1)] " + input.line
            return line.count > lineLimit ? String(line.prefix(lineLimit)) : line
        }
    }

    static func lines(memory: Memory, logs: [ChatLog]) -> [String] { lines(inputs(memory: memory, logs: logs)) }

    static func fingerprint(_ lines: [String]) -> String {
        var hash: UInt64 = 1469598103934665603 // FNV-1a: stable across launches, unlike hashValue
        for byte in lines.joined(separator: "\n").utf8 { hash = (hash ^ UInt64(byte)) &* 1099511628211 }
        return String(hash, radix: 16)
    }

    static func request(_ lines: [String]) -> [String: Any] {
        ["model": model, "instructions": instructions, "input": lines.joined(separator: "\n"),
         "store": false, "max_output_tokens": 2000, "reasoning": ["effort": effort],
         "text": ["format": ["type": "json_schema", "name": "concepts", "strict": true, "schema": schema]]]
    }

    // MARK: Output

    /// The model's JSON, cleaned: trimmed labels and prompts, a symbol this iOS has (else a
    /// sparkle), no repeats, at most `maxConcepts`.
    static func parse(_ text: String, inputs: [Input] = [],
                      symbolExists: (String) -> Bool = { UIImage(systemName: $0) != nil }) -> [MemoryConcept] {
        guard let data = text.data(using: .utf8),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let items = json["concepts"] as? [[String: Any]] else { return [] }
        var seen = Set<String>(), concepts: [MemoryConcept] = []
        for item in items {
            var label = (item["label"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let prompt = (item["prompt"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            let symbol = (item["symbol"] as? String ?? "").trimmingCharacters(in: .whitespaces)
            let image = (item["image"] as? String ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
            guard !label.isEmpty, !prompt.isEmpty, seen.insert(label.lowercased()).inserted else { continue }
            if label.count > labelLimit { label = String(label.prefix(labelLimit - 1)) + "…" }
            // Only line numbers that exist, once each, newest first.
            var cited = Set<Int>()
            let sources = (item["sources"] as? [Any] ?? []).compactMap { ($0 as? NSNumber)?.intValue }
                .filter { (1...inputs.count).contains($0) && cited.insert($0).inserted }
                .map { inputs[$0 - 1].source }
                .sorted { $0.date > $1.date }
            concepts.append(MemoryConcept(label: label, symbol: symbolExists(symbol) ? symbol : "sparkle",
                                          prompt: String(prompt.prefix(promptLimit)),
                                          image: image.isEmpty ? nil : String(image.prefix(MemoryImages.subjectLimit)),
                                          sources: sources.isEmpty ? nil : sources))
            if concepts.count == maxConcepts { break }
        }
        return concepts
    }
}

/// The saved concepts, and the one refresh that may be running.
@MainActor
final class MemoryConceptStore: ObservableObject {
    static let shared = MemoryConceptStore()

    struct Saved: Codable {
        var concepts: [MemoryConcept]
        var fingerprint: String
        var time: Date
    }

    @Published private(set) var concepts: [MemoryConcept] = []
    private var saved: Saved?
    private var refreshing = false
    private let url: URL

    init(url: URL = MemoryConceptStore.defaultURL) {
        self.url = url
        if let data = try? Data(contentsOf: url), let saved = try? JSONDecoder().decode(Saved.self, from: data) {
            self.saved = saved
            concepts = saved.concepts
        }
        #if DEBUG
        // `-memory-concepts label:symbol:daysAgo:mentions,…`: screenshot tests without a model call;
        // each concept gets that many made-up memory notes, the newest `daysAgo` days old.
        let args = ProcessInfo.processInfo.arguments
        if let index = args.firstIndex(of: "-memory-concepts"), index + 1 < args.count {
            concepts = args[index + 1].split(separator: ",").map {
                let parts = $0.split(separator: ":").map(String.init)
                let days = parts.count > 2 ? Double(parts[2]) ?? 1 : 1
                let mentions = parts.count > 3 ? Int(parts[3]) ?? 1 : 1
                let sources = (0..<mentions).map { n in
                    MemoryConcept.Source(kind: n == 0 ? .chat : .memory, text: "\(parts[0]) came up (\(n + 1))",
                                         date: Date().addingTimeInterval(-(days + Double(n) * 2) * 86_400))
                }
                return MemoryConcept(label: parts[0], symbol: parts.count > 1 ? parts[1] : "sparkle",
                                     prompt: "Tell me more about \(parts[0])", sources: sources)
            }
            saved = Saved(concepts: concepts, fingerprint: "debug", time: .distantFuture)
        }
        #endif
    }

    nonisolated static var defaultURL: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("memory-concepts.json")
    }

    /// The user's own concepts, else the starters.
    var bubbles: [MemoryConcept] { concepts.isEmpty ? MemoryConcepts.starters : concepts }

    /// Whether these lines need a new call: they changed, and the last call was a while ago
    /// (or there's nothing yet).
    nonisolated static func needsRefresh(_ saved: Saved?, fingerprint: String, now: Date) -> Bool {
        guard let saved else { return true }
        guard saved.fingerprint != fingerprint else { return false }
        return saved.concepts.isEmpty || now.timeIntervalSince(saved.time) >= MemoryConcepts.minInterval
    }

    /// Asks for new concepts when the memory or recent chats changed. Nothing to go on (no
    /// notes, no chats) keeps the starters without a call.
    func refreshIfNeeded(memory: Memory, logs: [ChatLog]) {
        // Pictures a refresh couldn't finish (offline, the app closed) are made next time.
        if let credential = OpenAIKeyStore.load()?.key { MemoryImages.shared.fetchMissing(for: concepts, credential: credential) }
        let inputs = MemoryConcepts.inputs(memory: memory, logs: logs)
        let lines = MemoryConcepts.lines(inputs)
        guard !lines.isEmpty, !refreshing, let credential = OpenAIKeyStore.load()?.key else { return }
        let fingerprint = MemoryConcepts.fingerprint(lines)
        guard Self.needsRefresh(saved, fingerprint: fingerprint, now: Date()) else { return }
        refreshing = true
        Task {
            defer { refreshing = false }
            do {
                let concepts = try await Self.fetch(lines, inputs: inputs, credential: credential)
                guard !concepts.isEmpty else { throw VoiceError.message("no concepts") }
                let saved = Saved(concepts: concepts, fingerprint: fingerprint, time: Date())
                self.saved = saved
                self.concepts = concepts
                if let data = try? JSONEncoder().encode(saved) {
                    try? data.write(to: url, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
                }
                VoiceSessionController.appLog("memory_concepts refreshed count=\(concepts.count) lines=\(lines.count)")
                MemoryImages.shared.fetchMissing(for: concepts, credential: credential)
            } catch {
                VoiceSessionController.appLog("memory_concepts failed \(error)")
            }
        }
    }

    /// Straight from OpenAI with a key; from the Pixie server with an invite code (which holds
    /// the prompt, so the endpoint can't be used for anything else).
    private static func fetch(_ lines: [String], inputs: [MemoryConcepts.Input], credential: String) async throws -> [MemoryConcept] {
        let url: URL, body: [String: Any]
        if LobbyServer.isInviteCode(credential) {
            guard let server = LobbyServer.url else { throw VoiceError.message("No \(Agent.name) server in this build.") }
            url = server.appendingPathComponent("v1/memory/concepts")
            body = ["lines": lines]
        } else {
            url = MemorySummarizer.openAI
            body = MemoryConcepts.request(lines)
        }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        request.timeoutInterval = 60
        LobbyServer.authorize(&request, credential: credential)
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: body)
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard status == 200, let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let text = MemorySummarizer.outputText(json) else {
            throw VoiceError.message("concepts failed: HTTP \(status)")
        }
        return MemoryConcepts.parse(text, inputs: inputs)
    }
}
