import XCTest
@testable import WakeOn

/// After Pixie says bye, room noise must not hold the call open (it once took 18 s).
final class GoodbyeTests: XCTestCase {
    private let wait = VoiceSessionController.endSilenceSeconds

    func testHangsUpTwoSecondsAfterLobbyStopsWhateverTheMicHears() {
        // Mic level isn't an input at all: only Pixie's audio and the user's words count.
        XCTAssertFalse(VoiceSessionController.goodbyeHangsUp(now: 10 + wait - 0.1, lobbyLastActive: 10, userLastWords: nil, lookingUp: false))
        XCTAssertTrue(VoiceSessionController.goodbyeHangsUp(now: 10 + wait, lobbyLastActive: 10, userLastWords: nil, lookingUp: false))
    }

    func testUserWordsDelayTheHangUp() {
        XCTAssertFalse(VoiceSessionController.goodbyeHangsUp(now: 13, lobbyLastActive: 10, userLastWords: 12, lookingUp: false))
        XCTAssertTrue(VoiceSessionController.goodbyeHangsUp(now: 14.5, lobbyLastActive: 10, userLastWords: 12, lookingUp: false))
        // Words from before the goodbye don't matter.
        XCTAssertTrue(VoiceSessionController.goodbyeHangsUp(now: 12, lobbyLastActive: 10, userLastWords: 5, lookingUp: false))
    }

    func testWaitsForALookupInProgress() {
        XCTAssertFalse(VoiceSessionController.goodbyeHangsUp(now: 20, lobbyLastActive: 10, userLastWords: nil, lookingUp: true))
    }

    func testByeDetection() {
        XCTAssertTrue(VoiceSessionController.endsWithBye("You’re welcome, bye."))
        XCTAssertTrue(VoiceSessionController.endsWithBye("Okay, bye!"))
        XCTAssertFalse(VoiceSessionController.endsWithBye("Bye now, but first: anything else?"))
    }

    /// Pixie's check-in after an answer counts as the idle check-in; other questions don't.
    func testCheckInQuestionIsRecognised() {
        XCTAssertTrue(VoiceSessionController.endsWithCheckIn("It's 3 pm in Lagos. Anything else?"))
        XCTAssertTrue(VoiceSessionController.endsWithCheckIn("Is there anything else I can help with?"))
        XCTAssertFalse(VoiceSessionController.endsWithCheckIn("Anything else? Okay, which city?"))
        XCTAssertFalse(VoiceSessionController.endsWithCheckIn("Which city do you mean?"))
        XCTAssertFalse(VoiceSessionController.endsWithCheckIn("Anything else, just ask."))
        XCTAssertGreaterThan(VoiceSessionController.checkInSilenceSeconds, VoiceSessionController.endSilenceSeconds)
    }

    func testIdleCountsWordsNotMicSound() {
        // Pixie last talked at 10 s; mic sound alone never moves the clock.
        XCTAssertEqual(VoiceSessionController.quietSeconds(now: 25, lobbyOrLookup: 10, userWords: nil), 15)
        // The user's transcribed words at 20 s do.
        XCTAssertEqual(VoiceSessionController.quietSeconds(now: 25, lobbyOrLookup: 10, userWords: 20), 5)
        XCTAssertEqual(VoiceSessionController.quietSeconds(now: 25, lobbyOrLookup: 22, userWords: 20), 3)
    }

    /// The phone, 2026-11-28 (idle 5 s): Pixie's "Got it." ended at 27 s, the check-in was sent
    /// at 32 s and its words arrived at 32.6 s. The call hung up at 32.6 s, before "Anything
    /// else?" was heard, because silence was counted from "Got it.".
    func testCheckInWaitsAfterTheQuestionNotAfterThePreviousLine() {
        func unanswered(_ now: Double) -> Bool {
            VoiceSessionController.checkInUnanswered(now: now, nudgedAt: 32, checkInHeardAt: 32.6,
                                                     lobbyOrLookup: 27, userWords: 25.6, idle: 5)
        }
        let wait = VoiceSessionController.checkInSilenceSeconds
        XCTAssertFalse(unanswered(32.6))
        XCTAssertFalse(unanswered(32.6 + wait - 0.1))
        XCTAssertTrue(unanswered(32.6 + wait))
        // Once its audio plays, Pixie talking moves the clock as before.
        XCTAssertFalse(VoiceSessionController.checkInUnanswered(now: 36, nudgedAt: 32, checkInHeardAt: 32.6,
                                                                lobbyOrLookup: 33.5, userWords: nil, idle: 5))
        // Never asked: the full idle time again after the nudge.
        XCTAssertFalse(VoiceSessionController.checkInUnanswered(now: 36, nudgedAt: 32, checkInHeardAt: nil,
                                                                lobbyOrLookup: 27, userWords: nil, idle: 5))
        XCTAssertTrue(VoiceSessionController.checkInUnanswered(now: 37, nudgedAt: 32, checkInHeardAt: nil,
                                                               lobbyOrLookup: 27, userWords: nil, idle: 5))
    }

    func testCallsEndAtTheLimitAfterAWarning() {
        let limit = VoiceSessionController.maxCallSeconds
        let warning = VoiceSessionController.maxCallWarningSeconds
        XCTAssertEqual(limit, 30 * 60)
        XCTAssertEqual(VoiceSessionController.maxLengthStep(elapsed: limit - warning - 1, warned: false), .none)
        XCTAssertEqual(VoiceSessionController.maxLengthStep(elapsed: limit - warning, warned: false), .warn)
        XCTAssertEqual(VoiceSessionController.maxLengthStep(elapsed: limit - 1, warned: true), .none)
        XCTAssertEqual(VoiceSessionController.maxLengthStep(elapsed: limit, warned: true), .end)
        XCTAssertEqual(VoiceSessionController.maxLengthStep(elapsed: limit, warned: false), .end)
    }

    /// gpt-live-1.2 sometimes says nothing after a lookup (2026-12-18): the app asks for the
    /// answer before the idle check-in would, but not while a normal answer is still on its way.
    func testUnspokenAnswerIsAskedForBeforeTheCheckIn() {
        XCTAssertFalse(VoiceSessionController.answerOverdue(now: 11.6, answeredAt: 10))
        XCTAssertTrue(VoiceSessionController.answerOverdue(now: 13, answeredAt: 10))
        XCTAssertLessThan(VoiceSessionController.answerOverdueSeconds, 5)
    }
}
