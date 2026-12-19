import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif

/// Turns a few typed words about a month into a line of story, with Apple's model on the phone.
/// Nothing is sent anywhere.
enum StoryWriter {
    static var available: Bool {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) { return SystemLanguageModel.default.isAvailable }
        #endif
        return false
    }

    static func line(month: String, notes: String) async throws -> String {
        #if canImport(FoundationModels)
        if #available(iOS 26.0, *) {
            let session = LanguageModelSession(instructions: """
            You write captions for a keepsake book, a Christmas gift. The writer gives it to his wife, the mother of \
            his children. "I" is the writer, "you" is his wife, "we" is the family. He gives you notes about a month; \
            turn them into one tender, specific line he could say to her, 8 to 18 words. Say what the moment meant, \
            don't just repeat the notes. Never invent people, places or events. No quotation marks, emoji or hashtags.

            Notes: beach day, it rained, we ate chips in the car
            Line: It rained on our beach day, and chips in the car with you was better anyway.
            Notes: her first marathon, I cried at the finish
            Line: You crossed the finish line, and I was the one in tears.
            Notes: baby started walking, living room
            Line: First steps across the living room, straight to you, like the rest of us.
            """)
            let reply = try await session.respond(to: "Notes: \(notes)\nLine:")
            return reply.content.trimmingCharacters(in: CharacterSet(charactersIn: "\"“” \n"))
        }
        #endif
        throw CancellationError()
    }
}
