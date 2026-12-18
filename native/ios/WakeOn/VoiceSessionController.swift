import AVFoundation
import Combine
import Darwin
import Foundation
import QuartzCore
import UIKit

/// Owns one realtime voice call at a time and measures every step of it.
///
/// Three kinds of traces go to `latency.jsonl` (see `LatencyTrace`):
/// - `voice_setup:<trigger>`: trigger → audio session → WebRTC offer → HTTP → connected → first audio.
/// - `voice_turn`: user stops talking → first reply transcript → reply audio starts, with any
///   delegated (web search) work nested inside.
/// - `voice_probe:<kind>`: scripted requests for the simulator, where nobody is talking.
@MainActor
final class VoiceSessionController: ObservableObject {
    static let shared = VoiceSessionController()

    enum Phase: Equatable { case idle, connecting, live, ending }
    enum Probe: String { case greeting, search, spotify, youtube, remember, recall, volume, note, pause, visual, map, place, browser, prompt }

    struct TimelineRow: Identifiable { let id = UUID(); let name: String; let ms: Double }
    struct TranscriptLine: Identifiable { let id = UUID(); let speaker: String; var text: String }

    @Published private(set) var phase: Phase = .idle
    /// A chat paused in the browser (Pause, or quiet until the idle hang-up): Resume picks it
    /// up with its transcript. Cleared when the browser closes or a call starts.
    @Published private(set) var pausedThread: ChatLog?
    /// The chat this call resumes, if any (its log links back to it).
    private var resuming: ChatLog?
    /// Estimated tokens of the chats this call resumes.
    private var historyTokens = 0
    /// The whole chat so far in tokens (resumed chats plus this call), for feedback's warnings.
    var threadTokens: Int { historyTokens + ChatTokens.estimate(fullTranscript) }
    /// The largest lookup request this call, measured by OpenAI (instructions, tools and
    /// transcript). The voice model itself only reports seconds.
    private var lookupInputTokens = 0
    /// Everything the backend used this call, summed over its answers (sent to the Pixie
    /// server at hang-up for calls with an invite code, see `UsageReport`).
    private var lookupUsage = UsageReport.Tokens()
    /// The call's invite code or key, for the usage report.
    private var callCredential: String?

    /// `input_tokens` from a backend `response.completed` event.
    nonisolated static func inputTokens(_ json: [String: Any]) -> Int? {
        let usage = ((json["event"] as? [String: Any])?["response"] as? [String: Any])?["usage"] as? [String: Any]
        return usage?["input_tokens"] as? Int
    }

    /// Why the app hung up (`stop`); the session's own end reason is the server's.
    private var stopReason: String?
    @Published private(set) var status = "Not connected"
    @Published private(set) var timeline: [TimelineRow] = []
    @Published private(set) var transcript: [TranscriptLine] = []
    /// Trigger → server ready and microphone audio flowing.
    @Published private(set) var listeningMs: Double?
    @Published private(set) var lastResponseMs: Double?
    @Published private(set) var responseHistory: [Double] = []
    @Published private(set) var roundTripMs: Double?
    @Published private(set) var jitterBufferMs: Double?
    @Published private(set) var usageSeconds: Double?
    @Published private(set) var muted = false
    @Published var error: String?
    /// The permission sheet (AIConsentView) is up, asking before the first call.
    @Published var consentNeeded = false
    /// How the latest call started ("in_app", "app_intent", "wake_word"…). Onboarding watches it
    /// to confirm the Action Button and "Hey Pixie" work.
    @Published private(set) var lastTrigger: String?
    /// The words a `.prompt` probe sends (a suggested first question).
    private var promptText: String?
    /// What to do once the user agrees (start the call they asked for, turn on listening).
    private var afterConsent: (() -> Void)?
    @Published private(set) var keySource: String = OpenAIKeyStore.load()?.source.rawValue ?? "missing"

    var medianResponseMs: Double? {
        guard !responseHistory.isEmpty else { return nil }
        return responseHistory.sorted()[responseHistory.count / 2]
    }

    private var provider: OpenAILiveVoiceProvider?
    private var setupTrace: LatencyTrace?
    private var turn: Exchange?
    private var probeRun: Exchange?
    private var exchanges: [Exchange] { [turn, probeRun].compactMap { $0 } }
    private var probe: Probe?
    private var tracker = TurnTracker()
    private var setupOrigin: UInt64 = 0
    private var sessionStarted = false
    private var microphoneLive = false
    private var listeningMarked = false
    private var localListening = false
    /// Trigger → server ready and audio leaving the phone.
    @Published private(set) var reachingMs: Double?
    private var firstAudio = false
    /// The wake listener was on (or paused) when this call started and comes back after it.
    private(set) var resumeWakeListener = false
    private var lastInputEndMs: Int?
    private var backendSeen: [String: Set<String>] = [:]
    private var lastSpeaker: String?
    private var interruption: NSObjectProtocol?
    private var callStarted: UInt64 = 0
    /// Setup marks are collected here and published once, so SwiftUI does not redraw
    /// the screen on the main thread between every setup step.
    private var pendingTimeline: [TimelineRow] = []
    private var lastStatsPublish: Double = 0
    private var lastLevelLog: Double = 0
    private var serverEventCounts: [String: Int] = [:]
    /// Silence before hanging up after Pixie says "Bye".
    static let endSilenceSeconds = 2.0
    /// Silence before hanging up after Pixie asks "Anything else?": a moment to think of more.
    static let checkInSilenceSeconds = 4.0
    private var goodbyeHeard = false
    /// Quiet time (no speech, no lookup) before checking in, and again before ending the call.
    static let idleSecondsKey = "voice.idleSeconds"
    static var idleSeconds: Double {
        let value = UserDefaults.standard.object(forKey: idleSecondsKey) as? Double ?? 10
        return max(0, value)
    }
    /// Pixie talking or a lookup running (the user's words are `lastUserWordsAt`).
    private var lastActivity: Double?
    /// The longest a call runs, a fail-safe in case the hang-ups above never fire; Pixie is told
    /// `maxCallWarningSeconds` before so it can say so.
    nonisolated static let maxCallSeconds = 30.0 * 60
    nonisolated static let maxCallWarningSeconds = 60.0
    private var liveSince: Double?
    private var maxCallWarned = false
    private var nudgedAt: Double?
    /// When Pixie's check-in ("Anything else?") first arrived since the nudge.
    private var checkInHeardAt: Double?
    private var lookingUpSince: Double?
    /// Browser steps waiting on a page; the lookup isn't over while one runs.
    private var browserStepsRunning = 0

    private init() {
        pathWatch = NetworkPath.shared.$isUp.removeDuplicates().dropFirst().sink { [weak self] up in
            self?.networkPathChanged(up: up)
        }
    }

    // MARK: - Connection trouble

    /// The call's connection: good, weak, or lost (holding what the user says until it's back).
    @Published private(set) var connection: CallConnection.State = .good
    private var link = CallConnection()
    private var pathWatch: AnyCancellable?
    /// What the user said after a call lost its network, kept to send when the chat resumes.
    struct VoiceNote: Equatable {
        /// The chat to carry on (nil if nothing was said in the call).
        let chat: ChatLog?
        /// When the connection went (the note includes what the call held before hanging up).
        let since: Date
        /// The microphone is still recording it (stops when it reaches 60 s).
        var recording: Bool
    }
    @Published private(set) var voiceNote: VoiceNote?
    /// The wake listener comes back once the voice note is sent or discarded.
    private var wakeAfterNote = false
    static let lostStatus = "Reconnecting…"

    private func networkPathChanged(up: Bool) {
        log("network_path up=\(up) interface=\(NetworkPath.shared.interface) phase=\(phase)")
        if phase == .live { changeLink { $0.path(up: up, at: uptimeSeconds()) } }
    }

    /// Applies a change to the connection and acts on a new state: holds the microphone's
    /// audio while the link is lost and sends it, faster than real time, once it is back.
    private func changeLink(_ change: (inout CallConnection) -> Void) {
        let before = link.state
        let lostSince = link.lostSince
        change(&link)
        let after = link.state
        guard after != before else { return }
        connection = after
        let now = uptimeSeconds()
        let hot = OpenAILiveVoiceProvider.useHotAudio
        if after == .lost {
            if hot && sessionStarted { HotAudioDevice.shared.released = false }
            if status != Self.lostStatus { statusBeforeLost = status }
            status = Self.lostStatus
            log("network_lost ice=\(link.iceDown ? "down" : "up") path=\(link.pathDown ? "down" : "up") "
                + "interface=\(NetworkPath.shared.interface)")
            record("network_lost")
        } else if before == .lost {
            if hot && sessionStarted { HotAudioDevice.shared.released = true }
            if status == Self.lostStatus { status = statusBeforeLost ?? "Listening" }
            // A drop isn't the user going quiet: restart the idle clock.
            lastActivity = now
            lastLobbyActive = now
            let heldMs = lostSince.map { (now - $0) * 1000 } ?? 0
            log(String(format: "network_back heldMs=%.0f interface=%@", heldMs, NetworkPath.shared.interface))
            record("network_back", fields: ["heldMs": heldMs])
        } else {
            log("network_\(after == .weak ? "weak" : "good")")
        }
    }
    private var statusBeforeLost: String?

    #if DEBUG
    /// Screenshots: a voice note waiting on Home (`--voice-note recording|full`).
    func debugShowVoiceNote(recording: Bool) {
        voiceNote = VoiceNote(chat: nil, since: Date().addingTimeInterval(recording ? -34 : -90), recording: recording)
    }

    /// Screenshots: the in-call connection banner (`--weak-network-at N`).
    func debugShowConnection(_ state: CallConnection.State) { connection = state }
    #endif

    /// Carries on the dropped chat, sending the voice note first (faster than real time).
    func resumeVoiceNote() {
        guard phase == .idle, let note = voiceNote else { return }
        voiceNote = nil
        let wake = wakeAfterNote
        wakeAfterNote = false
        log("voice_note resume seconds=\(Int(Date().timeIntervalSince(note.since)))")
        start(trigger: "voice_note", resuming: note.chat, keepingNote: true)
        if wake { resumeWakeListener = true }
    }

    /// Throws the voice note away and frees the microphone. `freeMicrophone` false when a new
    /// call is about to use it anyway.
    func discardVoiceNote(freeMicrophone: Bool = true) {
        guard voiceNote != nil else { return }
        voiceNote = nil
        log("voice_note discarded")
        guard OpenAILiveVoiceProvider.useHotAudio else { return }
        HotAudioDevice.shared.endBuffering()
        guard freeMicrophone else { return }
        HotAudioDevice.shared.disarm()
        if wakeAfterNote {
            wakeAfterNote = false
            WakeController.shared.start()
        }
    }

    /// The note reached its limit: stop the microphone, keep what was recorded.
    private func voiceNoteFull() {
        guard phase == .idle, var note = voiceNote, note.recording else { return }
        note.recording = false
        voiceNote = note
        HotAudioDevice.shared.disarm()
        log("voice_note full seconds=\(Int(HotAudioDevice.backlogSeconds))")
    }

    // MARK: - Control

    /// Starts a call. `origin` is when the trigger happened (an Action Button press, a tap).
    func start(trigger: String, origin: UInt64 = DispatchTime.now().uptimeNanoseconds, probe: Probe? = nil,
               resuming: ChatLog? = nil, keepingNote: Bool = false) {
        if phase != .idle {
            WakeController.shared.cancelHandover()
            if phase == .live, let probe { runProbe(probe); return }
            // A second Action Button press hangs up.
            if trigger.hasPrefix("app_intent") { stop(reason: "action_button") }
            return
        }
        // Offline with a voice note waiting: starting would throw it away and couldn't connect.
        if voiceNote != nil, !keepingNote, !NetworkPath.shared.isUp {
            WakeController.shared.cancelHandover()
            error = "No internet connection. Your voice note is kept."
            log("start_blocked offline_with_voice_note trigger=\(trigger)")
            return
        }
        // Nothing goes to OpenAI before the user agrees (Guideline 5.1.2(i)). One UserDefaults
        // read, so calls stay as fast once agreed.
        guard AIConsent.given else {
            WakeController.shared.cancelHandover()
            if UIApplication.shared.applicationState == .background {
                error = AIConsent.backgroundMessage
            } else {
                requestConsent { [weak self] in self?.start(trigger: trigger, resuming: resuming) }
            }
            log("start_blocked no_consent trigger=\(trigger)")
            return
        }
        // Fast path first, before any bookkeeping or UI work: free the microphone, start audio,
        // and send the prepared offer. Timestamps are written into the trace afterwards.
        let wake = WakeController.shared
        // Bring the listener back after the call if it was on, or paused waiting to resume.
        resumeWakeListener = wake.enabled || wake.autoResumePending
        wake.cancelAutoResume()
        // A wake-word start keeps the listener recording until the call's microphone runs.
        let handover = wake.handingOver
        let wakeWasActive = !handover && (wake.enabled || wake.busy || wake.isPlaying)
        if wakeWasActive { wake.stop(reason: "voice_call", releaseSession: false) }
        let wakeStopped = DispatchTime.now().uptimeNanoseconds
        let inBackground = UIApplication.shared.applicationState == .background
        earlyArmTried = false
        if OpenAILiveVoiceProvider.useHotAudio {
            let device = HotAudioDevice.shared
            device.onFirstCapture = { [weak self] in
                let time = DispatchTime.now().uptimeNanoseconds
                Task { @MainActor in
                    self?.markLocalListening(at: time)
                    // The listener's chunks arrive ~100–200 ms late; never hold the call longer.
                    if WakeController.shared.handingOver {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                            WakeController.shared.completeHandover(reason: "watchdog")
                        }
                    }
                }
            }
            device.onBridgeMerged = { [weak self] frames, gapMs, tailDb in
                let time = DispatchTime.now().uptimeNanoseconds
                Task { @MainActor in
                    self?.record("wake_bridge_merged", at: time, fields: ["bridgeMs": Double(frames) / 48.0, "seamGapMs": gapMs,
                                                                         "tailDb": tailDb])
                    self?.log(String(format: "wake bridge merged bridgeMs=%.0f seamGapMs=%.1f tailDb=%.0f",
                                     Double(frames) / 48.0, gapMs, tailDb))
                }
            }
            device.onBacklogDrained = { [weak self] frames in
                let time = DispatchTime.now().uptimeNanoseconds
                Task { @MainActor in
                    self?.record("backlog_sent", at: time, fields: ["backlogMs": Double(frames) / 48.0])
                    self?.log(String(format: "backlog sent backlogMs=%.0f", Double(frames) / 48.0))
                }
            }
            #if DEBUG
            // Documents/backlog-<time>.wav: what was staged before the server was ready.
            device.onBacklogDump = { pcm in Self.writeDebugWav(pcm, prefix: "backlog") }
            // Documents/sent-<time>.wav: everything the call sent (backlog and live).
            device.onSentDump = { pcm in Self.writeDebugWav(pcm, prefix: "sent") }
            #endif
            device.beginBuffering(keeping: keepingNote)
            device.onBacklogFull = { [weak self] in
                Task { @MainActor in self?.voiceNoteFull() }
            }
        }
        if OpenAILiveVoiceProvider.useHotAudio {
            // A wake-word call starts its audio inside the listener's running session, on screen
            // or not (see keepsListenerSession).
            let backgroundWake = inBackground && trigger == "wake_word"
            HotAudioDevice.shared.backgroundStart = Self.keepsListenerSession(trigger: trigger)
            // A wake-word call has no screen to watch: a chime says when the microphone records.
            HotAudioDevice.shared.chimeOnFirstCapture = trigger == "wake_word"
            voiceProcessingDeferred = Self.defersVoiceProcessing(trigger: trigger)
            HotAudioDevice.shared.onChime = { [weak self] in
                let time = DispatchTime.now().uptimeNanoseconds
                Task { @MainActor in self?.record("ready_chime", at: time) }
            }
            HotAudioDevice.shared.mayArm = !inBackground || backgroundWake
            if Self.startsAudioAtPause(trigger: trigger), WakeController.shared.handingOver {
                // The listener records for the call until the user pauses (listenerPaused).
                HotAudioDevice.shared.mayArm = false
                audioWaitsForPause = true
                log("audio_waits_for_pause")
                let call = callStarted
                Task {
                    try? await Task.sleep(for: .seconds(PauseDetector.limitSeconds + 1.5))
                    if self.callStarted == call { self.listenerPaused(reason: "fallback", afterSeconds: -1) }
                }
            } else if inBackground && !backgroundWake { armWhenActive() } else { armAudio() }
        }
        var credentials = OpenAIKeyStore.load()
        #if DEBUG
        // "--invite CODE": this call uses an invite code (through the Pixie server) without
        // replacing the key saved in the Keychain (testing the server on the phone).
        let args = ProcessInfo.processInfo.arguments
        if let index = args.firstIndex(of: "--invite"), index + 1 < args.count {
            credentials = (args[index + 1], .environment)
        }
        #endif
        let permitted = AVAudioApplication.shared.recordPermission == .granted
        // A resumed chat carries its transcript in the session's instructions, so it can't use
        // the offer prepared ahead of time; that one stays for the next new call.
        let history = resuming.map { ChatLogStore.shared.thread(endingWith: $0).flatMap(\.lines) } ?? []
        let provider = (resuming == nil ? takePrepared() : nil)
            ?? OpenAILiveVoiceProvider(config: Self.makeConfig(history: history))
        self.resuming = resuming
        historyTokens = ChatTokens.estimate(history)
        lookupInputTokens = 0
        lookupUsage = UsageReport.Tokens()
        callCredential = nil
        pausedThread = nil
        stopReason = nil
        self.provider = provider
        provider.onEvent = { [weak self, weak provider] event in
            guard let self, let provider, self.provider === provider else { return }
            self.handle(event)
        }
        let sentAt = (credentials != nil && permitted) ? provider.sendPreparedOffer(apiKey: credentials!.key) : nil

        let trace = LatencyTrace(source: "voice_setup:\(trigger)", origin: origin)
        trace.mark("start_entered", fields: ["processAgeMs": Self.processAgeMs(at: origin) ?? -1,
                                             "appState": UIApplication.shared.applicationState.rawValue])
        log("start trigger=\(trigger)")
        setupTrace = trace
        setupOrigin = origin
        callStarted = origin
        self.probe = probe
        lastTrigger = trigger
        phase = .connecting
        // With local buffering, speech is kept from the moment the microphone starts (well
        // within a person's reaction time to this cue), so say "Listening" right away.
        status = OpenAILiveVoiceProvider.useHotAudio ? "Listening" : "Connecting…"
        error = nil
        timeline = []
        pendingTimeline = []
        lastStatsPublish = 0
        transcript = []
        fullTranscript = []
        callTrigger = trigger
        callStartedAt = Date()
        notesAdded = 0
        let chat = LiveChat()
        liveChat = chat
        capture = Self.startCapture(trigger: trigger, origin: origin, chat: chat)
        lastResponseMs = nil
        roundTripMs = nil
        jitterBufferMs = nil
        usageSeconds = nil
        muted = false
        VoiceAudioTap.shared.microphoneMuted = false
        tracker = TurnTracker()
        sessionStarted = false
        firstAudio = false
        microphoneLive = false
        listeningMarked = false
        localListening = false
        listeningMs = nil
        reachingMs = nil
        lastInputEndMs = nil
        backendSeen = [:]
        lastSpeaker = nil
        serverEventCounts = [:]
        goodbyeHeard = false
        lastLobbyActive = nil
        unspokenAnswer = nil
        waitingSince = nil
        lookupDoneAt = nil
        lastUserWordsAt = nil
        lastActivity = nil
        liveSince = nil
        maxCallWarned = false
        nudgedAt = nil
        checkInHeardAt = nil
        browserStepsRunning = 0
        lookingUpSince = nil
        link = CallConnection()
        connection = .good
        // A new chat instead of resuming: the old voice note goes (the microphone is reused).
        if !keepingNote { discardVoiceNote(freeMicrophone: false) }
        if wakeAfterNote && !keepingNote { wakeAfterNote = false; resumeWakeListener = true }
        record("start_entered", at: origin + 1)
        if OpenAILiveVoiceProvider.useHotAudio {
            record("listening_shown")
            FirstFrameProbe.shared.arm { [weak self] time in self?.record("first_frame_after_trigger", at: time) }
        }
        if wakeWasActive { record("wake_listener_stopped", at: wakeStopped) }
        if let sentAt { record("http_request_begin", at: sentAt, fields: ["prepared": true]) }

        guard let (key, source) = credentials else {
            provider.close(reason: "no_key")
            fail("Add an OpenAI API key first.")
            return
        }
        keySource = source.rawValue
        callCredential = key
        Task { await self.connect(apiKey: key, provider: provider, permitted: permitted) }
    }

    /// Started from the background (fast-start intent): arm the moment the app is active.
    private var activeObserver: NSObjectProtocol?
    private func armWhenActive() {
        log("audio deferred: app in background")
        // Do everything except starting the microphone now, so becoming active only has to start it.
        HotAudioDevice.shared.prebuildAsync { [weak self] result in
            let time = DispatchTime.now().uptimeNanoseconds
            Task { @MainActor in
                switch result {
                case .success(let timing):
                    self?.record("audio_prebuilt", at: time, fields: ["sessionMs": timing.sessionMs, "buildMs": timing.buildMs,
                                                                      "sessionActive": timing.sessionActive])
                case .failure(let error):
                    self?.record("audio_prebuild_failed", at: time, fields: ["error": error.localizedDescription])
                }
            }
        }
        // Try as soon as the app is in the foreground (still inactive), ~250 ms before it becomes
        // active. If iOS refuses the microphone that early, the active notification retries.
        foregroundObserver = NotificationCenter.default.addObserver(forName: UIScene.willEnterForegroundNotification,
                                                                    object: nil, queue: .main) { [weak self] _ in
            let time = DispatchTime.now().uptimeNanoseconds
            MainActor.assumeIsolated { self?.armEarly(reason: "will_enter_foreground", at: time) }
        }
        activeObserver = NotificationCenter.default.addObserver(forName: UIApplication.didBecomeActiveNotification,
                                                                object: nil, queue: .main) { [weak self] _ in
            let time = DispatchTime.now().uptimeNanoseconds
            MainActor.assumeIsolated {
                guard let self else { return }
                if let observer = self.activeObserver { NotificationCenter.default.removeObserver(observer) }
                if let observer = self.foregroundObserver { NotificationCenter.default.removeObserver(observer) }
                self.activeObserver = nil
                self.foregroundObserver = nil
                self.record("app_became_active", at: time)
                HotAudioDevice.shared.mayArm = true
                // Arming again is a no-op if the early attempt already started the engine.
                if self.phase == .connecting || self.phase == .live { self.armAudio() }
            }
        }
    }

    private var foregroundObserver: NSObjectProtocol?
    private var earlyArmTried = false

    /// One early attempt to start the microphone before the app is fully active.
    private func armEarly(reason: String, at time: UInt64) {
        guard !earlyArmTried, phase == .connecting || phase == .live, OpenAILiveVoiceProvider.useHotAudio else { return }
        earlyArmTried = true
        record("early_arm_\(reason)", at: time, fields: ["appState": UIApplication.shared.applicationState.rawValue])
        let device = HotAudioDevice.shared
        device.mayArm = true
        device.armAsync { [weak self] result in
            let done = DispatchTime.now().uptimeNanoseconds
            Task { @MainActor in
                switch result {
                case .success(let timing):
                    self?.record("audio_armed", at: done, fields: ["sessionMs": timing.sessionMs, "engineMs": timing.engineMs,
                                                                   "early": true])
                case .failure(let error):
                    // Too early for iOS: wait for the app to become active.
                    device.mayArm = UIApplication.shared.applicationState == .active
                    self?.record("early_arm_refused", at: done, fields: ["error": error.localizedDescription])
                }
            }
        }
    }

    /// Marks when iOS finished bringing the app to the front for a fast-start intent.
    func noteForegrounded(at time: UInt64) {
        record("continued_in_foreground", at: time)
        armEarly(reason: "continued_in_foreground", at: time)
    }

    /// Starts audio now, in parallel with signalling (~400 ms on an iPhone 17 Pro).
    private func armAudio() {
        let device = HotAudioDevice.shared
        device.onTrace = { [weak self] message in
            let time = DispatchTime.now().uptimeNanoseconds
            Task { @MainActor in self?.record("device:" + message.split(separator: " ").first.map(String.init)!, at: time,
                                              fields: ["detail": message]) }
        }
        device.onFirstDelivery = { [weak self] in
            let time = DispatchTime.now().uptimeNanoseconds
            Task { @MainActor in self?.record("microphone_delivered_to_webrtc", at: time) }
        }
        device.armAsync { [weak self] result in
            let time = DispatchTime.now().uptimeNanoseconds
            Task { @MainActor in
                switch result {
                case .success(let timing):
                    self?.record("audio_armed", at: time,
                                 fields: ["sessionMs": timing.sessionMs, "engineMs": timing.engineMs,
                                          "alreadyArmed": timing.alreadyArmed, "inputRate": timing.inputRate,
                                          "outputRate": timing.outputRate, "ioBufferMs": timing.ioBufferMs])
                case .failure(let error):
                    self?.log("audio_arm_failed error=\(WakeController.describe(error)) appState=\(UIApplication.shared.applicationState.rawValue)")
                    self?.fail("Audio could not start: \(error.localizedDescription)")
                    // Without audio the call is useless: hang up instead of sitting connected and silent.
                    self?.provider?.close(reason: "audio_failed")
                }
            }
        }
    }

    /// Whether a call starts its audio inside the wake listener's running session instead of
    /// switching to voice-chat mode. Every "Hey Pixie" call must: switching takes ~1 s and the
    /// listener records silence meanwhile, losing what was said after the wake phrase
    /// ("Hey Pixie, come sail away with me" arrived as "away with me"). From the background iOS
    /// refuses the switch anyway. Cost: echo cancellation is weaker outside voice-chat mode.
    /// Guarded by WakeHandoverTests; don't change without re-testing "Hey Pixie, <request>"
    /// with the app on screen and in the background.
    nonisolated static func keepsListenerSession(trigger: String) -> Bool { trigger == "wake_word" }

    /// Whether a call starts its audio engine only at the user's first pause. Starting it mutes
    /// the iPhone's microphone for ~0.5 s (both the listener's and the call's audio went to
    /// digital zeros), which ate "come" from "Hey Pixie, can you play come sail away with me".
    /// The listener keeps recording for the call meanwhile. Cost: OpenAI hears the request
    /// only once the user pauses. Guarded by WakeHandoverTests and check-wake-handover.py.
    nonisolated static func startsAudioAtPause(trigger: String) -> Bool { trigger == "wake_word" }
    private var audioWaitsForPause = false

    /// The wake listener heard the user pause (or gave up waiting): start the call's audio now.
    func listenerPaused(reason: String, afterSeconds: Double) {
        guard audioWaitsForPause, phase == .connecting || phase == .live else { return }
        audioWaitsForPause = false
        log(String(format: "audio_start_after_pause reason=%@ afterMs=%.0f", reason, afterSeconds * 1000))
        record("audio_start_after_pause", fields: ["reason": reason])
        HotAudioDevice.shared.mayArm = true
        armAudio()
    }

    /// Whether echo cancellation waits for Pixie's first reply instead of switching on at
    /// `session.started`. Switching it on silences the mic for ~0.3 s; ~0.7 s after "Hey Pixie"
    /// the user is usually mid-sentence ("can you [play come sail] away with me" lost the
    /// middle). It's only needed once Pixie speaks, and by then the user has stopped.
    /// Action Button calls keep the early switch: the user waits for the chime there.
    /// Guarded by WakeHandoverTests and check-wake-handover.py.
    nonisolated static func defersVoiceProcessing(trigger: String) -> Bool { trigger == "wake_word" }
    /// Turn it on anyway after this long, in case no reply comes.
    static let voiceProcessingDeferLimit = 10.0
    private var voiceProcessingDeferred = false

    private func enableDeferredVoiceProcessing(reason: String) {
        guard voiceProcessingDeferred else { return }
        voiceProcessingDeferred = false
        log("voice_processing_after \(reason)")
        if OpenAILiveVoiceProvider.useHotAudio { HotAudioDevice.shared.enableVoiceProcessing() }
    }

    func stop(reason: String = "user") {
        guard let provider, phase == .connecting || phase == .live else { return }
        phase = .ending
        status = "Ending…"
        stopReason = reason
        log("stop reason=\(reason)")
        if reason == "network" {
            // Nobody is there to hear a close request, and a chime would land in the voice note.
            provider.close(reason: reason)
            return
        }
        var chimeDelay: Duration = .zero
        if OpenAILiveVoiceProvider.useHotAudio {
            // Hang-up chime: keep the call's audio running until it has played, and keep the
            // model from hearing it.
            provider.setMuted(true)
            HotAudioDevice.shared.playEndChime()
            chimeDelay = .milliseconds(Int(HotAudioDevice.endChimeSeconds * 1000) + 100)
        }
        Task {
            try? await Task.sleep(for: chimeDelay)
            provider.requestClose()
            // session.closed normally arrives within a few hundred ms; do not wait on a dead network.
            try? await Task.sleep(for: .seconds(2))
            if self.provider === provider { provider.close(reason: reason) }
        }
    }

    func toggleMute() {
        muted.toggle()
        provider?.setMuted(muted)
        VoiceAudioTap.shared.microphoneMuted = muted
    }

    func saveKey(_ key: String) {
        do {
            try OpenAIKeyStore.save(key)
            UserDefaults.standard.removeObject(forKey: LobbyServer.needsNewCodeKey)
            keySource = OpenAIKeyStore.Source.keychain.rawValue
            error = nil
        } catch { self.error = error.localizedDescription }
    }

    /// Checks the code or key first ("Verify and Save"), then saves it unless it was rejected.
    func verifyAndSave(_ draft: String) async -> CredentialCheck.Outcome {
        let outcome = await CredentialCheck.check(draft)
        if outcome.saves { saveKey(draft) }
        return outcome
    }

    func forgetKey() {
        OpenAIKeyStore.delete()
        UserDefaults.standard.removeObject(forKey: LobbyServer.needsNewCodeKey)
        keySource = OpenAIKeyStore.load()?.source.rawValue ?? "missing"
    }

    // MARK: - Prepared call

    /// One call built ahead of time (peer, offer, candidates): no cost, no microphone.
    private var prepared: OpenAILiveVoiceProvider?
    private var preparedSince: UInt64 = 0
    private static let preparedMaxAge: UInt64 = 300 * 1_000_000_000

    /// Builds the next call's offer now, so a trigger can send it immediately.
    func prepareNext() {
        guard phase == .idle else { return }
        _ = OpenAIKeyStore.load() // warm the in-memory key
        if let prepared, DispatchTime.now().uptimeNanoseconds - preparedSince < Self.preparedMaxAge { return }
        prepared?.close(reason: "stale")
        let provider = OpenAILiveVoiceProvider(config: Self.makeConfig())
        prepared = provider
        preparedSince = DispatchTime.now().uptimeNanoseconds
        Task {
            await OpenAILiveVoiceProvider.warmup.wait()
            do { try await provider.prepare() } catch {
                if self.prepared === provider { self.prepared = nil }
            }
        }
    }

    private func takePrepared() -> OpenAILiveVoiceProvider? {
        defer { prepared = nil }
        // A setting that changes the tools (vault picked, browser switched) makes it stale too,
        // and so does a change to what Pixie remembers.
        guard let prepared, DispatchTime.now().uptimeNanoseconds - preparedSince < Self.preparedMaxAge,
              prepared.config.notes == ObsidianVault.isSet, prepared.config.browser == BrowserTool.enabled,
              prepared.config.contacts == PixieContacts.enabled,
              prepared.config.memory == MemoryStore.shared.callText else {
            prepared?.close(reason: "stale")
            return nil
        }
        return prepared
    }

    static func makeConfig(history: [ChatLog.Line] = []) -> LiveVoiceConfig {
        var config = LiveVoiceConfig()
        config.history = history
        config.browser = BrowserTool.enabled
        config.contacts = PixieContacts.enabled
        config.notes = ObsidianVault.isSet
        config.memory = MemoryStore.shared.callText
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        // --model <id>: compare voice models on the same request.
        if let index = args.firstIndex(of: "--model"), index + 1 < args.count { config.model = args[index + 1] }
        if args.contains("--no-delegation") { config.delegation = false }
        if args.contains("--no-web-search") { config.webSearch = false }
        if let index = args.firstIndex(of: "--ice-quiet"), index + 1 < args.count, let ms = Int(args[index + 1]) {
            config.iceQuietPeriod = ms <= 0 ? .seconds(60) : .milliseconds(ms)
        }
        if let index = args.firstIndex(of: "--effort"), index + 1 < args.count {
            config.delegationReasoningEffort = args[index + 1] == "default" ? nil : args[index + 1]
        }
        #endif
        return config
    }

    // MARK: - Connection

    private func connect(apiKey: String, provider: OpenAILiveVoiceProvider, permitted: Bool) async {
        record("connect_task_begin")
        if !permitted {
            let granted = await AVAudioApplication.requestRecordPermission()
            record("microphone_permission", fields: ["granted": granted])
            guard granted else {
                provider.close(reason: "no_permission")
                return fail("Microphone access is off. Turn it on in Settings › Pixie.")
            }
        }
        guard phase == .connecting, self.provider === provider else { return }
        #if DEBUG
        let args = ProcessInfo.processInfo.arguments
        if let index = args.firstIndex(of: "--end-after"), index + 1 < args.count, let seconds = Double(args[index + 1]) {
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(seconds))
                self?.stop(reason: "end_after")
            }
        }
        // --drop-network-at N [--drop-for S]: pretend ICE disconnects N s into the call for S s
        // (default 5), to test holding the user's audio and catching up without a real outage.
        if callTrigger == "launch_argument", let index = args.firstIndex(of: "--drop-network-at"), index + 1 < args.count, let at = Double(args[index + 1]) {
            let length = args.firstIndex(of: "--drop-for").flatMap { $0 + 1 < args.count ? Double(args[$0 + 1]) : nil } ?? 5
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(at))
                self?.handle(.milestone("ice_disconnected", DispatchTime.now().uptimeNanoseconds, ["simulated": true]))
                try? await Task.sleep(for: .seconds(length))
                self?.handle(.milestone("ice_connected", DispatchTime.now().uptimeNanoseconds, ["simulated": true]))
            }
        }
        // --say-file <wav> --say-at N: play a 16-bit mono WAV into the microphone N s in.
        // Both test hooks apply to the launch call only, not a reconnect.
        if callTrigger == "launch_argument", let index = args.firstIndex(of: "--say-file"), index + 1 < args.count,
           let wav = FileManager.default.contents(atPath: args[index + 1]),
           let data = wav.range(of: Data("data".utf8)) {
            // --say-at takes a comma-separated list of times ("12,26").
            let times = args.firstIndex(of: "--say-at").flatMap { $0 + 1 < args.count ? args[$0 + 1] : nil }?
                .split(separator: ",").compactMap { Double($0) } ?? [6]
            let samples = Data(wav[(data.upperBound + 4)...]).withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
            for at in times {
                Task {
                    try? await Task.sleep(for: .seconds(at))
                    HotAudioDevice.shared.inject(samples)
                }
            }
        }
        if callTrigger == "launch_argument", let index = args.firstIndex(of: "--weak-network-at"), index + 1 < args.count,
           let at = Double(args[index + 1]) {
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(at))
                self?.debugShowConnection(.weak)
            }
        }
        // --resume-note-at N: press Resume with Voice Note N s after the launch call starts.
        if callTrigger == "launch_argument", let index = args.firstIndex(of: "--resume-note-at"), index + 1 < args.count,
           let at = Double(args[index + 1]) {
            Task { [weak self] in
                try? await Task.sleep(for: .seconds(at))
                self?.resumeVoiceNote()
            }
        }
        #endif
        observeInterruptions()
        do {
            try await provider.start(apiKey: apiKey)
        } catch {
            if self.provider === provider {
                provider.close(reason: "setup_failed")
                fail(error.localizedDescription)
            }
        }
    }

    private func handle(_ event: LiveVoiceEvent) {
        switch event {
        case let .milestone(name, time, fields):
            record(name, at: time, fields: fields)
            capture?.app("milestone", ["name": name, "fields": fields], at: time)
            if name == "ice_disconnected" || name == "ice_connected" {
                let up = name == "ice_connected"
                changeLink { $0.ice(up: up, at: uptimeSeconds(time)) }
            }
            if name == "first_audio_packet_received" {
                firstAudio = true
                finishSetupIfReady()
            }
            if name == "first_microphone_packet_sent" {
                microphoneLive = true
                markListening()
            }
        case let .server(json, time):
            capture?.record(.server, json, at: time)
            handleServer(json, at: time)
        case let .sent(json, time):
            capture?.record(.client, json, at: time)
        case let .stats(stats):
            handleStats(stats)
        case let .ended(reason):
            // The data channel closing while the link is down is the network going, not OpenAI.
            finishCall(reason: connection == .lost && reason == "data_channel_closed" ? "network" : reason)
        }
    }

    // MARK: - Server events

    private func handleServer(_ json: [String: Any], at time: UInt64) {
        let type = json["type"] as? String ?? "unknown"
        serverEventCounts[type, default: 0] += 1
        switch type {
        case "session.started":
            sessionStarted = true
            record("session_started", at: time)
            phase = .live
            watchScreen()
            if !localListening { status = "Connecting… almost ready" }
            if OpenAILiveVoiceProvider.useHotAudio {
                if voiceProcessingDeferred {
                    log("voice_processing_deferred until_reply")
                    let call = callStarted
                    Task {
                        try? await Task.sleep(for: .seconds(Self.voiceProcessingDeferLimit))
                        if self.callStarted == call { self.enableDeferredVoiceProcessing(reason: "timeout") }
                    }
                } else {
                    HotAudioDevice.shared.enableVoiceProcessing()
                }
                // Lost already (rare): the audio stays held until the link is back.
                HotAudioDevice.shared.released = connection != .lost
            }
            markListening()
            finishSetupIfReady()
            if let probe { runProbe(probe) }
        case "session.input_transcript.delta":
            let heard = json["delta"] as? String ?? ""
            appendTranscript("You", heard)
            lastInputEndMs = json["end_ms"] as? Int
            // Words from the user (not just mic noise or echo) answer a check-in.
            if heard.contains(where: \.isLetter) {
                nudgedAt = nil
                checkInHeardAt = nil
                lastUserWordsAt = uptimeSeconds(time)
                unspokenAnswer = nil
            }
        case "session.output_transcript.delta":
            enableDeferredVoiceProcessing(reason: "reply")
            let seconds = uptimeSeconds(time)
            if lastSpeaker != Agent.speakerID {
                // First reply fragment of this turn: compare the server's own timeline too.
                var fields: [String: Any] = [:]
                if let start = json["start_ms"] as? Int, let inputEnd = lastInputEndMs {
                    fields["serverGapMs"] = start - inputEnd
                }
                exchanges.forEach { $0.outputTranscript(at: time, fields: fields) }
            } else {
                exchanges.forEach { $0.outputTranscript(at: time, fields: [:]) }
            }
            tracker.noteAssistantTranscript(at: seconds)
            if (json["delta"] as? String ?? "").contains(where: \.isLetter) { unspokenAnswer = nil }
            appendTranscript(Agent.speakerID, json["delta"] as? String ?? "")
            if nudgedAt != nil, checkInHeardAt == nil { checkInHeardAt = seconds }
            // Pixie ends a finished answer with "Anything else?": the same as the idle check-in,
            // so silence after it ends the call and an answer keeps it going.
            if nudgedAt == nil, let line = transcript.last, line.speaker == Agent.speakerID,
               Self.endsWithCheckIn(line.text) {
                nudgedAt = seconds
                checkInHeardAt = seconds
                record("check_in_heard", at: time)
                log("check-in heard: hanging up after \(Int(Self.checkInSilenceSeconds)) s of silence")
            }
            // Follows Pixie's latest line: a reply that goes on after "bye", or a new reply to
            // something the user said after the goodbye, cancels the hang-up.
            let bye = transcript.last.map { $0.speaker == Agent.speakerID && Self.endsWithBye($0.text) } ?? false
            if bye != goodbyeHeard {
                goodbyeHeard = bye
                if bye {
                    record("goodbye_heard", at: time)
                    log("goodbye heard: hanging up after \(Int(Self.endSilenceSeconds)) s of silence")
                } else {
                    log("goodbye cancelled: \(Agent.name) kept talking")
                }
            }
        case "session.delegation.created":
            let delegation = json["delegation"] as? [String: Any] ?? [:]
            let fields: [String: Any] = ["target": delegation["target"] as? String ?? "",
                                         "offsetMs": json["offset_ms"] as? Int ?? -1]
            exchanges.forEach { $0.delegationCreated(at: time, fields: fields) }
            log("delegation target=\(fields["target"] ?? "")")
            lookingUpSince = uptimeSeconds(time)
            status = "Live · looking it up"
        case "response.event":
            let nested = (json["event"] as? [String: Any])?["type"] as? String ?? "unknown"
            let delegation = json["delegation_id"] as? String ?? "none"
            if nested == "response.output_item.done",
               let item = (json["event"] as? [String: Any])?["item"] as? [String: Any],
               item["type"] as? String == "function_call" {
                handleFunctionCall(item)
            }
            var seen = backendSeen[delegation, default: []]
            if seen.insert(nested).inserted {
                backendSeen[delegation] = seen
                // First occurrence of each backend stage: created, web search, first token, completed.
                exchanges.forEach { $0.backend(nested, at: time) }
                log("backend \(nested)")
            }
            // A response that ends in a browser step isn't the end of the lookup: the step's
            // output starts the next one (see completeFunctionCall).
            if nested == "response.completed" || nested == "response.failed" || nested == "response.incomplete",
               browserStepsRunning == 0 {
                lookingUpSince = nil
            }
            if nested == "response.output_text.done",
               let text = (json["event"] as? [String: Any])?["text"] as? String, text.contains(where: \.isLetter) {
                unspokenAnswer = (text, uptimeSeconds(time))
            }
            if nested == "response.completed", phase == .live { status = "Live · speak now" }
            if nested == "response.completed", let tokens = Self.inputTokens(json) {
                lookupInputTokens = max(lookupInputTokens, tokens)
            }
            if nested == "response.completed", let tokens = UsageReport.Tokens(json) {
                lookupUsage.add(tokens)
            }
        case "session.usage.updated":
            usageSeconds = (json["usage"] as? [String: Any])?["seconds"] as? Double
        case "session.closed":
            let reason = json["reason"] as? String ?? "closed"
            usageSeconds = ((json["usage"] as? [String: Any])?["seconds"] as? Double) ?? usageSeconds
            record("session_closed", at: time, fields: ["reason": reason])
            provider?.close(reason: reason)
        case "error":
            let message = ((json["error"] as? [String: Any])?["message"] as? String) ?? "Unknown error"
            let shown = Self.userFacingError(message, hangingUp: phase == .ending || stopReason != nil)
            log("server error \(message)" + (shown == nil ? " (after hang-up, not shown)" : ""))
            if let shown { error = shown }
        case "info":
            log("info \(json["code"] as? String ?? "") \(json["message"] as? String ?? "")")
        default:
            break
        }
    }

    /// The last page show_visual put on screen, for mini_apps save.
    private var lastVisual: ChatItem.Visual?

    /// The backend model called one of the app's tools (play_spotify, play_youtube, control_media, open_map, get_location, show_visual).
    private func handleFunctionCall(_ item: [String: Any]) {
        let name = item["name"] as? String ?? ""
        let callID = item["call_id"] as? String ?? ""
        let arguments = (item["arguments"] as? String).flatMap { $0.data(using: .utf8) }
            .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] } ?? [:]
        log("function_call name=\(name) arguments=\(item["arguments"] as? String ?? "")")
        if name == BrowserTool.toolName {
            // Browser actions wait for pages to load, so the output follows when it's done.
            let step = arguments["action"] as? String ?? ""
            browserStepsRunning += 1
            lookingUpSince = uptimeSeconds()
            Task { @MainActor in
                let browser = BrowserSession.shared
                var result = await browser.perform(action: step, text: arguments["text"] as? String ?? "")
                self.browserStepsRunning = max(0, self.browserStepsRunning - 1)
                if step != "close", ScreenPresence.current == .away { result += ScreenPresence.awayResult }
                self.completeFunctionCall(name: name, callID: callID, arguments: arguments, result: result,
                                          action: ["kind": "browser", "step": step,
                                                   "url": browser.url?.absoluteString ?? NSNull()])
            }
            return
        }
        if name == CurrentLocation.toolName {
            // A fix (and maybe the permission prompt) takes a moment: the output follows.
            lookingUpSince = uptimeSeconds()
            Task { @MainActor in
                let result = await CurrentLocation.locate()
                self.log("location \(result.hasPrefix("The user is in") ? "found" : "unavailable")")
                self.completeFunctionCall(name: name, callID: callID, arguments: arguments, result: result,
                                          action: ["kind": "location"])
            }
            return
        }
        if name == PixieCalendar.calendarTool || name == PixieCalendar.remindersTool {
            lookingUpSince = uptimeSeconds()
            Task { @MainActor in
                let result = await PixieCalendar.perform(name, arguments)
                self.completeFunctionCall(name: name, callID: callID, arguments: arguments, result: result,
                                          action: ["kind": name, "action": arguments["action"] as? String ?? ""])
            }
            return
        }
        if name == PixieContacts.toolName {
            lookingUpSince = uptimeSeconds()
            Task { @MainActor in
                let (result, call) = await ContactBook.shared.perform(arguments)
                // Calling hangs up first, as for Maps, then opens the call (finishCall).
                if let call { self.pendingContactCall = call }
                self.completeFunctionCall(name: name, callID: callID, arguments: arguments, result: result,
                                          action: ["kind": "contacts", "action": arguments["action"] as? String ?? "",
                                                   "calling": call != nil])
            }
            return
        }
        if name == Alarms.toolName {
            lookingUpSince = uptimeSeconds()
            Task { @MainActor in
                let result = await Alarms.perform(arguments)
                self.completeFunctionCall(name: name, callID: callID, arguments: arguments, result: result,
                                          action: ["kind": "alarm", "action": arguments["action"] as? String ?? ""])
            }
            return
        }
        if name == Feedback.toolName {
            lookingUpSince = uptimeSeconds()
            let credential = callCredential
            Task { @MainActor in
                let warnings = AppWarnings.current()
                let settings = FeedbackSettings.current(trigger: self.callTrigger)
                self.log("feedback warnings=\(warnings.count)")
                let result = await Feedback.send(feedback: arguments["feedback"] as? String ?? "",
                                                 context: arguments["context"] as? String ?? "", credential: credential,
                                                 warnings: warnings, settings: settings)
                self.completeFunctionCall(name: name, callID: callID, arguments: arguments, result: result,
                                          action: ["kind": "feedback", "sent": result == Feedback.sentText])
            }
            return
        }
        var result = "unknown tool"
        var action: [String: Any] = [:]
        if name == SpotifyPlayer.toolName,
           let request = SpotifyPlayer.request(spotifyURL: arguments["spotify_url"] as? String ?? "",
                                               query: arguments["query"] as? String ?? "",
                                               title: arguments["title"] as? String ?? "") {
            result = "Opening \(request.title) in Spotify; the call is ending."
            pendingSpotify = request
            action = ["kind": "spotify", "title": request.title, "app_url": request.appURL.absoluteString,
                      "web_url": request.webURL?.absoluteString ?? NSNull()]
        } else if name == SpotifyPlayer.toolName {
            result = "Nothing to play: no link and no query."
        } else if name == YouTubePlayer.toolName,
                  let request = YouTubePlayer.request(youtubeURL: arguments["youtube_url"] as? String ?? "",
                                                      query: arguments["query"] as? String ?? "",
                                                      title: arguments["title"] as? String ?? "") {
            result = "Opening \(request.title) in YouTube; the call is ending."
            pendingYouTube = request
            action = ["kind": "youtube", "title": request.title, "web_url": request.webURL.absoluteString,
                      "app_url": request.appURL.absoluteString]
        } else if name == YouTubePlayer.toolName {
            result = "Nothing to play: no link and no query."
        } else if name == MediaControl.toolName,
                  let command = (arguments["action"] as? String).flatMap(MediaControl.Command.init) {
            result = "Sending \(command.rawValue) to what's playing; the call is ending."
            pendingMedia = command
            action = ["kind": "media", "command": command.rawValue]
        } else if name == VolumeControl.toolName,
                  let request = VolumeControl.request(change: arguments["change"] as? String ?? "",
                                                      level: arguments["level"] as? Int ?? 0) {
            result = "Turning the volume \(request.description); the call is ending."
            pendingVolume = request
            action = ["kind": "volume", "change": request.change.rawValue, "level": request.level]
        } else if name == ObsidianNotes.toolName {
            // Written now: no other app opens, so the call goes on.
            if let request = ObsidianNotes.request(title: arguments["title"] as? String ?? "",
                                                   text: arguments["text"] as? String ?? "") {
                do {
                    let path = try ObsidianNotes.save(request)
                    result = "Saved to \(path) in the user's Obsidian vault. The call goes on."
                    action = ["kind": "note", "path": path]
                    log("note_saved path=\(path) chars=\(request.text.count)")
                } catch {
                    result = "Couldn't save the note (\(error)). The user may need to pick the vault again in Settings."
                    log("note_failed \(error)")
                }
            } else {
                result = "Nothing to save: the text was empty."
            }
        } else if name == MapsOpener.toolName,
                  let request = MapsOpener.request(place: arguments["place"] as? String ?? "",
                                                   address: arguments["address"] as? String ?? "",
                                                   mode: arguments["mode"] as? String ?? "",
                                                   travel: arguments["travel"] as? String ?? "") {
            if request.mode == .show {
                result = "A map of \(request.title) with a link to Google Maps is on the user's screen. The call goes on."
                if ScreenPresence.current == .away { result += ScreenPresence.awayResult }
                action = ["kind": "map_show", "title": request.title, "embed_url": request.embedURL.absoluteString,
                          "web_url": request.webURL.absoluteString]
            } else {
                result = "Opening \(request.title) in Google Maps; the call is ending."
                pendingMap = request
                action = ["kind": "map", "title": request.title, "mode": request.mode.rawValue,
                          "web_url": request.webURL.absoluteString, "app_url": request.appURL.absoluteString]
            }
        } else if name == MapsOpener.toolName {
            result = "Nothing to open: no place and no address."
        } else if name == Memory.rememberTool {
            // Saved now, with the call it came from; the call goes on.
            if let note = MemoryStore.shared.remember(arguments["note"] as? String ?? "", call: capture?.id) {
                result = "Remembered. The call goes on."
                notesAdded += 1
                action = ["kind": "memory", "note": note.text]
                log("memory_note chars=\(note.text.count)")
            } else {
                result = "Nothing to remember: the note was empty."
            }
        } else if name == Memory.recallTool {
            let found = MemoryStore.shared.memory.recall(arguments["query"] as? String ?? "")
            result = Memory.recallText(found)
            action = ["kind": "recall", "found": found.count]
        } else if name == Memory.zoomTool {
            result = MemoryStore.shared.memory.zoom(arguments["id"] as? String ?? "")
            action = ["kind": "zoom", "id": arguments["id"] as? String ?? ""]
        } else if name == MiniApps.toolName {
            result = MiniApps.perform(arguments, lastVisual: lastVisual)
            if arguments["action"] as? String == "open", ScreenPresence.current == .away { result += ScreenPresence.awayResult }
            action = ["kind": "mini_apps", "action": arguments["action"] as? String ?? ""]
        } else if name == ShowMarkdown.toolName {
            let title = arguments["title"] as? String ?? ""
            let markdown = arguments["markdown"] as? String ?? ""
            if markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                result = "Nothing to show: the markdown was empty."
            } else {
                result = "Shown on the user's screen\(title.isEmpty ? "" : " as \"\(title)\""). The call goes on."
                if ScreenPresence.current == .away { result += ScreenPresence.awayResult }
                action = ["kind": "markdown", "title": title, "bytes": markdown.utf8.count]
            }
        } else if name == ShowVisual.toolName {
            let title = arguments["title"] as? String ?? ""
            let html = arguments["html"] as? String ?? ""
            if html.isEmpty {
                result = "Nothing to show: the html was empty."
            } else {
                lastVisual = ChatItem.Visual(title: title, html: html, complete: true,
                                             icon: arguments["icon"] as? String ?? "",
                                             refresh: arguments["refresh"] as? String ?? "")
                result = "Shown on the user's screen as \"\(title)\". The call goes on."
                if ScreenPresence.current == .away { result += ScreenPresence.awayResult }
                action = ["kind": "visual", "title": title, "bytes": html.utf8.count]
            }
        }
        completeFunctionCall(name: name, callID: callID, arguments: arguments, result: result, action: action)
    }

    /// Records the call and sends its output so the backend goes on.
    private func completeFunctionCall(name: String, callID: String, arguments: [String: Any],
                                      result: String, action: [String: Any]) {
        capture?.app("tool_call", ["name": name, "call_id": callID, "arguments": arguments,
                                   "output": result, "action": action.isEmpty ? NSNull() : action])
        // The backend goes on with this output: still looking it up, so silence isn't idle.
        lookingUpSince = uptimeSeconds()
        // Every call needs an output before the backend can go on (see OpenAI's delegation guide).
        provider?.send(["type": "response.item.create",
                        "item": ["type": "function_call_output", "call_id": callID, "output": result]])
        provider?.send(["type": "response.create"])
        // Spotify's playback would fight the call for audio: hang up, then open it (finishCall).
        if pendingSpotify != nil { stop(reason: "spotify") }
        if pendingYouTube != nil { stop(reason: "youtube") }
        if pendingMedia != nil { stop(reason: "media") }
        // During a call the volume is the call's; set it once the call is over.
        if pendingVolume != nil { stop(reason: "volume") }
        // Leaving for Google Maps: hang up first, as for Spotify, then open it (finishCall).
        if pendingMap != nil { stop(reason: "maps") }
        if pendingContactCall != nil { stop(reason: "contact_call") }
    }

    // MARK: - Screen in view

    private var screenObservers: [NSObjectProtocol] = []
    /// What the models were last told.
    private var screenSent: ScreenPresence?
    private var browserSent: String?
    private var screenCheck: Task<Void, Never>?

    /// Tells the models whether the user can see the screen now, and again whenever that
    /// changes. Changes wait a second, so a launch or a glance at Control Center doesn't flap.
    private func watchScreen() {
        sendScreen()
        guard screenObservers.isEmpty else { return }
        for name in [UIApplication.didEnterBackgroundNotification, UIApplication.willEnterForegroundNotification,
                     BrowserSession.changed] {
            screenObservers.append(NotificationCenter.default.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                MainActor.assumeIsolated {
                    guard let self else { return }
                    self.screenCheck?.cancel()
                    self.screenCheck = Task { [weak self] in
                        try? await Task.sleep(for: .seconds(1))
                        guard !Task.isCancelled else { return }
                        self?.sendScreen()
                    }
                }
            })
        }
    }

    /// Also says whether the browser is open, and on which page.
    private func sendScreen() {
        let screen = ScreenPresence.current
        let browser = BrowserSession.shared.contextLine
        guard phase == .live, screen != screenSent || browser != browserSent, let provider else { return }
        var notes: [String] = []
        if screen != screenSent { notes.append(screen.thinking) }
        // Only opening and closing: a new page is in the backend's instructions already.
        if (browser != nil) != (browserSent != nil), screenSent != nil || browser != nil {
            notes.append(BrowserTool.voiceNote(open: browser != nil))
        }
        screenSent = screen
        browserSent = browser
        provider.sendScreen(screen, browser: browser, notes: notes)
        capture?.app("screen", ["state": screen.rawValue, "browser": browser ?? NSNull()])
        log("screen \(screen.rawValue) browser=\(browser == nil ? "closed" : "open")")
    }

    /// Opened once the call has ended and released the audio session.
    private var pendingSpotify: SpotifyPlayer.Request?
    /// Opened once the call has ended, like Spotify.
    private var pendingYouTube: YouTubePlayer.Request?
    /// Opened once the call has ended, like Spotify.
    private var pendingMap: MapsOpener.Request?
    private var pendingContactCall: PixieContacts.Call?
    /// Sent once the call has ended. An exclusive (foreground) call pauses other apps, which may
    /// resume by themselves when it ends, so the command waits for that to settle.
    private var pendingMedia: MediaControl.Command?
    /// Applied once the call has ended, when the volume is media volume again.
    private var pendingVolume: VolumeControl.Request?

    private func appendTranscript(_ speaker: String, _ delta: String) {
        guard !delta.isEmpty else { return }
        #if DEBUG
        if lastSpeaker != speaker, let previous = transcript.last { log("transcript \(previous.speaker): \(previous.text)") }
        #endif
        if lastSpeaker == speaker, !transcript.isEmpty {
            transcript[transcript.count - 1].text += delta
            if !fullTranscript.isEmpty { fullTranscript[fullTranscript.count - 1].text += delta }
        } else {
            transcript.append(TranscriptLine(speaker: speaker, text: delta))
            if transcript.count > 30 { transcript.removeFirst(transcript.count - 30) }
            fullTranscript.append(ChatLog.Line(speaker: speaker, text: delta))
        }
        lastSpeaker = speaker
    }

    /// The whole call's transcript for the chat log (`transcript` keeps only the last 30 lines).
    private var fullTranscript: [ChatLog.Line] = []
    private var callTrigger = ""
    private var callStartedAt = Date()
    /// Notes Pixie remembered this call: any, and the summary job may run (MemoryJob).
    private var notesAdded = 0
    /// Every event of the call, saved with its chat log (see `CallCapture`).
    private var capture: CallCapture?

    /// The current call as Pixie's chat view shows it, built from the same events as the capture.
    /// Kept after the call ends until the next one starts.
    @Published private(set) var liveChat: LiveChat?

    #if DEBUG
    /// Shows a saved capture on the live call screen at its real pace, with no connection,
    /// microphone or OpenAI usage (`--demo-call <path>`), to check the screen.
    func demoCall(capture url: URL) {
        guard phase == .idle, let call = CapturedCall.load(url) else { return log("demo_call unreadable \(url.path)") }
        let chat = LiveChat()
        liveChat = chat
        phase = .live
        status = "Demo · \(call.title)"
        Task {
            let start = ContinuousClock.now
            for line in call.lines {
                try? await Task.sleep(until: start + .seconds(line.t), clock: .continuous)
                chat.add(line)
                if line.type == "session.closed" { phase = .ending }
            }
            try? await Task.sleep(for: .seconds(2))
            phase = .idle
        }
    }
    #endif

    private static func startCapture(trigger: String, origin: UInt64, chat: LiveChat) -> CallCapture {
        let capture = CallCapture(origin: origin)
        capture.onLine = { [weak chat] line in chat?.add(line) }
        var config = makeConfig()
        config.voice = LiveVoiceConfig.chosenVoice
        // The session as requested, without the SDP offer (the API key is only in a header).
        let session = config.requestBody(sdp: "")["session"] ?? [:]
        capture.app("call_started", ["trigger": trigger, "started": ISO8601DateFormatter().string(from: Date()),
                                     "session": session], at: origin)
        return capture
    }

    // MARK: - Turn timing

    private func handleStats(_ stats: LiveVoiceStats) {
        #if DEBUG
        if stats.time - lastLevelLog >= 1 {
            lastLevelLog = stats.time
            log(String(format: "level mic=%.3f reply=%.3f speaking=%@", tracker.microphone.lastLevel,
                       tracker.assistant.lastLevel, tracker.microphone.active ? "yes" : "no"))
        }
        #endif
        if stats.time - lastStatsPublish >= 0.5 {
            lastStatsPublish = stats.time
            if let rtt = stats.roundTripMs, rtt != roundTripMs { roundTripMs = rtt }
            if let jitter = stats.jitterBufferMs { jitterBufferMs = (jitter * 10).rounded() / 10 }
        }
        if phase == .live {
            changeLink { $0.stats(at: stats.time, received: stats.packetsReceived, lost: stats.packetsLost,
                                  roundTripMs: stats.roundTripMs) }
            if link.expired(at: stats.time) {
                log("network_gave_up afterS=\(Int(CallConnection.lostLimit))")
                stop(reason: "network")
                return
            }
        }
        checkInactivity(at: stats.time)
        updateThinkingSound(at: stats.time)
        let events = tracker.ingest(time: stats.time,
                                    microphoneEnergy: muted ? nil : stats.microphoneEnergy,
                                    microphoneDuration: muted ? nil : stats.microphoneDuration,
                                    remoteEnergy: stats.remoteEnergy, remoteDuration: stats.remoteDuration)
        for event in events {
            switch event {
            case .userStarted:
                turn?.finish("no_reply")
                turn = nil
                lastSpeaker = nil
            case let .userStopped(spoken):
                guard let end = spoken.userEnd else { continue }
                let exchange = Exchange(source: "voice_turn", origin: UInt64(end * 1e9))
                exchange.trace.mark("user_speech_end", fields: ["userSpeechMs": (end - spoken.userStart) * 1000])
                turn = exchange
                lastSpeaker = nil
            case let .assistantStarted(spoken):
                let time = UInt64((spoken?.assistantAudioStart ?? stats.time) * 1e9)
                if let probe = probeRun, probe.audioStarted(at: time) {
                    finish(probe, stats: stats)
                    probeRun = nil
                }
                guard let exchange = turn else { continue }
                let first = !exchange.heardReply
                let done = exchange.audioStarted(at: time)
                if first, let latency = spoken?.responseLatency {
                    lastResponseMs = latency * 1000
                    responseHistory.append(latency * 1000)
                    exchange.responseMs = latency * 1000
                    log(String(format: "turn responseMs=%.0f rttMs=%.0f jitterMs=%.0f", latency * 1000,
                               stats.roundTripMs ?? -1, stats.jitterBufferMs ?? -1))
                }
                if done {
                    finish(exchange, stats: stats)
                    turn = nil
                }
            case let .assistantStopped(seconds):
                let time = UInt64(seconds * 1e9)
                if let probe = probeRun, probe.audioStopped(at: time) { finish(probe, stats: stats); probeRun = nil }
                if let exchange = turn, exchange.audioStopped(at: time) { finish(exchange, stats: stats); turn = nil }
            case .bargeIn:
                break
            }
        }
    }

    private func finish(_ exchange: Exchange, stats: LiveVoiceStats) {
        var extra: [String: Any] = ["delegated": exchange.delegated]
        if let ms = exchange.responseMs { extra["responseMs"] = ms }
        exchange.finish("answered", fields: summary(stats, extra: extra))
        log("\(exchange.source) answered " + exchange.milestones)
    }

    private func summary(_ stats: LiveVoiceStats, extra: [String: Any] = [:]) -> [String: Any] {
        var fields = extra
        fields["roundTripMs"] = stats.roundTripMs ?? -1
        fields["jitterBufferMs"] = stats.jitterBufferMs ?? -1
        fields["concealedSamples"] = stats.concealedSamples
        fields["packetsReceived"] = stats.packetsReceived
        fields["packetsSent"] = stats.packetsSent
        return fields
    }

    // MARK: - Probes (simulator: no one is talking)

    nonisolated static func writtenRequestNote(_ text: String) -> String {
        "The user just asked in writing: \"\(text)\" It is already being looked up, so don't delegate it "
            + "again or greet them. Say only \"One moment\", then tell them the answer as soon as it arrives."
    }

    private func runProbe(_ probe: Probe) {
        probeRun?.finish("superseded")
        let exchange = Exchange(source: "voice_probe:\(probe.rawValue)")
        probeRun = exchange
        self.probe = nil
        switch probe {
        case .greeting:
            provider?.send(["type": "session.commentary.append", "delegation_id": NSNull(),
                            "content": "Greet the user in five words or fewer."])
        case .search, .spotify, .youtube, .remember, .recall, .volume, .note, .pause, .visual, .map, .place, .browser, .prompt:
            let text = switch probe {
            case .prompt: promptText ?? "Hi"
            case .search: "Search the web: what is the current weather in Toronto?"
            case .spotify: "Play Blinding Lights by The Weeknd on Spotify."
            case .youtube: "Play the official Never Gonna Give You Up video on YouTube."
            case .remember: "Remember this code word for later: pineapple. Just say okay."
            case .recall: "What was the code word I told you earlier?"
            case .volume: "Set the music volume to 30 percent."
            case .note: "Add oat milk and coffee beans to my shopping list."
            case .visual: "Show me a chart of the forecast high in Toronto for the next five days."
            case .map: "Give me directions to the CN Tower in Google Maps."
            case .place: "Where is the CN Tower?"
            case .browser: "Open Wikipedia, search it for the CN Tower, and show me where it talks about the observation deck."
            default: "Okay, stop the music."
            }
            provider?.send(["type": "response.item.create",
                            "item": ["type": "message", "role": "user",
                                     "content": [["type": "input_text", "text": text]]]])
            provider?.send(["type": "response.create"])
            // The text goes to the backend only. Without this gpt-live-1.2 didn't know anything
            // was asked: it greeted the user, or never said the answer (2026-12-18).
            provider?.sendCommentary(Self.writtenRequestNote(text))
            // The test prompt stands in for the user's words, so the saved chat (and a resumed
            // call) has it.
            appendTranscript("You", text)
        }
        exchange.trace.mark("probe_sent")
        log("probe \(probe.rawValue) sent")
    }

    // MARK: - Lifecycle

    /// "Listening": the server is ready and the user's audio is reaching it. This is the
    /// number the app's own overhead is judged by.
    /// Server ready and the user's audio is leaving the phone.
    private func markListening() {
        guard sessionStarted, microphoneLive, !listeningMarked else { return }
        listeningMarked = true
        record("audio_reaching_openai")
        let ms = Double(DispatchTime.now().uptimeNanoseconds - setupOrigin) / 1e6
        reachingMs = ms
        log(String(format: "reaching triggerToReachingOpenAIMs=%.0f", ms))
        if !OpenAILiveVoiceProvider.useHotAudio { markLocalListening(at: DispatchTime.now().uptimeNanoseconds) }
    }

    /// The thinking sound plays while Pixie is quiet during a lookup, and after it until Pixie
    /// starts answering (the voice model takes a second or two more), see ThinkingSound.
    private var thinkingSoundOn = false
    private var waitingSince: Double?
    private var lookupDoneAt: Double?
    private func updateThinkingSound(at time: Double) {
        if let since = lookingUpSince {
            // From the first tool step: each later step restarts lookingUpSince.
            if waitingSince == nil { waitingSince = since }
            lookupDoneAt = nil
        } else if waitingSince != nil {
            if lookupDoneAt == nil { lookupDoneAt = time }
            if let done = lookupDoneAt,
               (lastLobbyActive ?? 0) > done || time - done > ThinkingSound.answerWait { waitingSince = nil }
        }
        let lastStep = lookingUpSince ?? lookupDoneAt ?? time
        let on = ThinkingSound.enabled && sessionStarted && ThinkingSound.shouldPlay(
            live: phase == .live, waitingFor: waitingSince.map { time - $0 }, sinceLastStep: time - lastStep,
            pixieQuietFor: lastLobbyActive.map { time - $0 } ?? 0, connectionLost: connection == .lost, muted: muted)
        setThinkingSound(on)
    }

    private func setThinkingSound(_ on: Bool) {
        guard on != thinkingSoundOn else { return }
        thinkingSoundOn = on
        HotAudioDevice.shared.thinking = on
        log("thinking_sound \(on ? "on" : "off")")
        capture?.app("thinking_sound", ["on": on])
    }

    /// Ends the call after a goodbye followed by silence; checks in, then ends, when idle.
    private func checkInactivity(at time: Double) {
        guard phase == .live, sessionStarted else { return }
        if liveSince == nil { liveSince = time }
        switch Self.maxLengthStep(elapsed: time - (liveSince ?? time), warned: maxCallWarned) {
        case .warn:
            maxCallWarned = true
            log("max_length warning")
            provider?.sendCommentary("This call ends automatically in about a minute (it has reached its "
                + "\(Int(Self.maxCallSeconds / 60))-minute limit). Tell the user in one short sentence, "
                + "and that they can call again.")
        case .end:
            log("ending at max length")
            stop(reason: "max_length")
            return
        case .none: break
        }
        // A lookup counts as activity, but never for more than 30 s.
        let lookingUp = lookingUpSince.map { time - $0 < 30 } ?? false
        if tracker.assistant.active || lastLobbyActive == nil { lastLobbyActive = time }
        if goodbyeHeard {
            // After Pixie's goodbye, room noise must not hold the call open (it took 18 s once):
            // only Pixie still talking or the user's transcribed words delay the hang-up.
            if Self.goodbyeHangsUp(now: time, lobbyLastActive: lastLobbyActive ?? time,
                                   userLastWords: lastUserWordsAt, lookingUp: lookingUp) {
                log(String(format: "ending after goodbye lobbyQuietMs=%.0f", (time - (lastLobbyActive ?? time)) * 1000))
                stop(reason: "goodbye")
            }
            return
        }
        // While the connection is lost, nobody can hear anybody: that isn't idle.
        if connection == .lost { return }
        // Mic sound doesn't count: it can be noise, echo or a side conversation, which GPT-Live
        // doesn't transcribe. Only the user's transcribed words, Pixie talking, or a lookup do.
        if tracker.assistant.active || lookingUp || lastActivity == nil {
            lastActivity = time
            return
        }
        guard let last = lastActivity else { return }
        if let answer = unspokenAnswer, Self.answerOverdue(now: time, answeredAt: answer.at) {
            unspokenAnswer = nil
            lastActivity = time
            log(String(format: "answer not spoken after %.0f ms: asking for it", (time - answer.at) * 1000))
            provider?.sendCommentary("The lookup has finished but you haven't told the user. Say its answer now: \(answer.text)")
            return
        }
        let quiet = Self.quietSeconds(now: time, lobbyOrLookup: last, userWords: lastUserWordsAt)
        let idle = Self.idleSeconds
        guard idle > 0, !goodbyeHeard else { return }
        if let nudged = nudgedAt {
            guard Self.checkInUnanswered(now: time, nudgedAt: nudged, checkInHeardAt: checkInHeardAt,
                                         lobbyOrLookup: last, userWords: lastUserWordsAt, idle: idle) else { return }
            log(String(format: "ending after no answer to check-in quietMs=%.0f", quiet * 1000))
            stop(reason: "idle")
        } else {
            guard quiet >= idle else { return }
            nudgedAt = time
            log(String(format: "nudge after quietMs=%.0f", quiet * 1000))
            record("inactivity_nudge")
            provider?.sendCommentary("The user has been quiet for \(Int(idle)) seconds. "
                + "Check in with one short question, such as \"Anything else?\"")
        }
    }

    /// A lookup's answer that Pixie hasn't started saying. gpt-live-1.2 sometimes stays silent
    /// after a lookup; the idle check-in then asked "Anything else?" with the answer never
    /// heard (2026-12-18).
    private var unspokenAnswer: (text: String, at: Double)?
    /// Answers normally start 0.7–1.5 s after the lookup's text is done.
    nonisolated static let answerOverdueSeconds = 3.0
    nonisolated static func answerOverdue(now: Double, answeredAt: Double) -> Bool {
        now - answeredAt >= answerOverdueSeconds
    }

    /// What to show for a server error, or nil to only log it. Once the app has hung up,
    /// errors are about the session closing early (hanging up within a second gives "The session
    /// closed before the estimated context injection completed."): nothing the user can act on.
    nonisolated static func userFacingError(_ message: String, hangingUp: Bool) -> String? {
        CallErrors.userFacing(message, hangingUp: hangingUp)
    }

    // MARK: - Pause and resume

    /// Ends the call but keeps the chat to resume (browser Pause button).
    func pause() {
        guard phase == .connecting || phase == .live else { return }
        stop(reason: "paused")
    }

    /// Starts a call that carries on `log`'s chat (and everything it resumed).
    func resume(_ log: ChatLog, trigger: String = "resume") {
        start(trigger: trigger, resuming: log)
    }

    /// Drops the paused chat (the browser closed, or the user dismissed it).
    func forgetPause() { pausedThread = nil }

    /// Which hang-ups keep the chat paused: only in the browser, after Pause or the idle
    /// hang-up. A goodbye or End finishes it.
    nonisolated static func pausesThread(reason: String, browserOpen: Bool) -> Bool {
        browserOpen && (reason == "paused" || reason == "idle")
    }

    /// After Pixie's goodbye: hang up once Pixie has been quiet and the user has said no words
    /// for `endSilenceSeconds`. Mic level is ignored; noise and echo held a call open for 18 s.
    nonisolated static func goodbyeHangsUp(now: Double, lobbyLastActive: Double, userLastWords: Double?,
                                           lookingUp: Bool) -> Bool {
        guard !lookingUp, now - lobbyLastActive >= endSilenceSeconds else { return false }
        if let userLastWords, now - userLastWords < endSilenceSeconds { return false }
        return true
    }
    private var lastLobbyActive: Double?
    private var lastUserWordsAt: Double?

    /// How long the call has been idle: since Pixie last talked or looked something up, or the
    /// user last said words, whichever was later. Mic sound alone is not activity.
    nonisolated static func quietSeconds(now: Double, lobbyOrLookup: Double, userWords: Double?) -> Double {
        now - max(lobbyOrLookup, userWords ?? -.infinity)
    }

    /// Checked in and still no answer: end `checkInSilenceSeconds` after the question, or after
    /// the full idle time if Pixie never asked it. The question's words arrive a moment before
    /// its audio, so its silence counts from then at the earliest, never from Pixie's previous
    /// line (2026-11-28: a call hung up 0.6 s after the check-in arrived, before it was heard).
    nonisolated static func checkInUnanswered(now: Double, nudgedAt: Double, checkInHeardAt: Double?,
                                              lobbyOrLookup: Double, userWords: Double?, idle: Double) -> Bool {
        guard let heard = checkInHeardAt else {
            return now - nudgedAt >= idle && quietSeconds(now: now, lobbyOrLookup: lobbyOrLookup, userWords: userWords) >= idle
        }
        return quietSeconds(now: now, lobbyOrLookup: max(lobbyOrLookup, heard), userWords: userWords) >= checkInSilenceSeconds
    }

    enum MaxLengthStep: Equatable { case none, warn, end }

    /// The fail-safe call limit: warn Pixie a minute before `maxCallSeconds`, then hang up.
    nonisolated static func maxLengthStep(elapsed: Double, warned: Bool) -> MaxLengthStep {
        if elapsed >= maxCallSeconds { return .end }
        if !warned, elapsed >= maxCallSeconds - maxCallWarningSeconds { return .warn }
        return .none
    }

    /// True when an assistant line ends by asking "Anything else?" (or "anything more").
    nonisolated static func endsWithCheckIn(_ text: String) -> Bool {
        let trimmed = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.hasSuffix("?") else { return false }
        let last = trimmed.split(whereSeparator: { ".!?".contains($0) }).last.map(String.init) ?? trimmed
        return ["anything else", "anything more", "something else"].contains { last.contains($0) }
    }

    /// True when an assistant line ends with the word "bye" ("Okay, bye.", "Bye-bye!").
    nonisolated static func endsWithBye(_ text: String) -> Bool {
        let trimmed = text.lowercased().trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
        guard trimmed.hasSuffix("bye") else { return false }
        let before = trimmed.dropLast(3)
        return before.isEmpty || before.last.map { !$0.isLetter } ?? true || before.hasSuffix("good")
    }

    /// The wake listener stopped after handing its microphone to this call.
    func listenerHandedOver(reason: String) {
        record("wake_listener_stopped", fields: ["handover": reason])
    }

    /// The microphone is capturing: what the user says from now on is kept (and sent once
    /// connected), so the app can say "Listening" before OpenAI is reachable.
    private func markLocalListening(at time: UInt64) {
        guard !localListening, phase == .connecting || phase == .live else { return }
        localListening = true
        if status != "Listening" { status = "Listening" }
        record("mic_live", at: time)
        let ms = Double(time - setupOrigin) / 1e6
        listeningMs = ms
        log(String(format: "mic_live triggerToMicLiveMs=%.0f", ms))
    }

    private func finishSetupIfReady() {
        guard sessionStarted, firstAudio, listeningMarked, let trace = setupTrace else { return }
        if let listeningMs { trace.mark("listening_ms_summary", fields: ["listeningMs": listeningMs, "reachingMs": reachingMs ?? -1]) }
        let readyMs = Double(DispatchTime.now().uptimeNanoseconds - setupOrigin) / 1e6
        trace.finish("connected", fields: ["readyMs": readyMs])
        timeline = pendingTimeline
        setupTrace = nil
        log(String(format: "setup readyMs=%.0f", readyMs))
    }

    private func finishCall(reason: String) {
        setThinkingSound(false)
        audioWaitsForPause = false
        let lines = fullTranscript.compactMap { line -> ChatLog.Line? in
            let text = line.text.trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : ChatLog.Line(speaker: line.speaker, text: text)
        }
        let capture = self.capture
        self.capture = nil
        capture?.app("call_ended", ["reason": reason, "usage_seconds": usageSeconds ?? NSNull(),
                                    "spotify_pending": pendingSpotify != nil,
                                    "youtube_pending": pendingYouTube != nil,
                                    "media_pending": pendingMedia?.rawValue ?? NSNull(),
                                    "volume_pending": pendingVolume?.description ?? NSNull(),
                                    "map_pending": pendingMap != nil])
        let chatLog = ChatLog(id: capture?.id ?? UUID(), started: callStartedAt, ended: Date(), trigger: callTrigger,
                              lines: lines, resumes: resuming?.id,
                              lookupTokens: lookupInputTokens > 0 ? lookupInputTokens : nil)
        // Kept only with its log; the Spotify and media steps below append to it afterwards.
        let kept = ChatLogStore.shared.add(chatLog, capture: capture)
        MemoryJob.afterCall(addedNotes: notesAdded > 0)
        // In the browser, pausing or going quiet ends the call (no tokens while you read) but
        // keeps the chat to resume. A call with nothing said keeps the one it resumed.
        let dropped = (stopReason ?? reason) == "network"
        let hot = OpenAILiveVoiceProvider.useHotAudio
        // Lost the connection: keep recording what the user says, to send when the chat resumes.
        // Not when muted (the note would carry what they muted) or before the call was set up.
        let keepsNote = dropped && hot && sessionStarted && !muted
        if keepsNote {
            let lostAgo = link.lostSince.map { uptimeSeconds() - $0 } ?? 0
            voiceNote = VoiceNote(chat: kept ? chatLog : resuming, since: Date().addingTimeInterval(-lostAgo),
                                  recording: HotAudioDevice.shared.isCapturing)
            log("call_dropped voice_note recording=\(voiceNote?.recording == true) chat=\((kept ? chatLog : resuming)?.id.uuidString ?? "none")")
        } else if dropped && hot {
            HotAudioDevice.shared.disarm()
        }
        if Self.pausesThread(reason: stopReason ?? reason, browserOpen: BrowserSession.shared.isOpen) {
            pausedThread = kept ? chatLog : resuming
            log("thread paused id=\(pausedThread?.id.uuidString ?? "none") resumes=\(resuming?.id.uuidString ?? "none")")
        }
        resuming = nil
        stopReason = nil
        let laterCapture = kept ? capture : nil
        fullTranscript = []
        setupTrace?.finish("failed:\(reason)")
        turn?.finish("call_ended")
        probeRun?.finish("call_ended")
        setupTrace = nil
        turn = nil
        probeRun = nil
        provider = nil
        if let interruption { NotificationCenter.default.removeObserver(interruption) }
        interruption = nil
        screenObservers.forEach(NotificationCenter.default.removeObserver)
        screenObservers = []
        screenSent = nil
        browserSent = nil
        #if DEBUG
        if let last = transcript.last { log("transcript \(last.speaker): \(last.text)") }
        log("server_events " + serverEventCounts.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " "))
        #endif
        let callMs = Double(DispatchTime.now().uptimeNanoseconds - callStarted) / 1e6
        if let credential = callCredential, usageSeconds != nil || lookupUsage.input > 0 {
            UsageReport.send(seconds: usageSeconds ?? 0, tokens: lookupUsage, credential: credential)
        }
        callCredential = nil
        log(String(format: "ended reason=%@ callMs=%.0f usageSeconds=%.1f", reason, callMs, usageSeconds ?? -1))
        phase = .idle
        timeline = pendingTimeline
        if hot {
            if !keepsNote { HotAudioDevice.shared.endBuffering() }
            HotAudioDevice.shared.backgroundStart = false
            HotAudioDevice.shared.chimeOnFirstCapture = false
        }
        connection = .good
        if dropped {
            status = "Call dropped"
            if !keepsNote, error == nil {
                error = NetworkPath.shared.isUp ? "Lost the connection to Pixie." : "No internet connection."
            }
        } else if error == nil { status = "Call ended" }
        #if DEBUG
        let noPrepare = ProcessInfo.processInfo.arguments.contains("--no-prepare")
        #else
        let noPrepare = false
        #endif
        if !noPrepare && !keepsNote { prepareNext() }
        if keepsNote && resumeWakeListener {
            // The microphone is busy with the voice note; the listener comes back after it.
            resumeWakeListener = false
            wakeAfterNote = true
        }
        if WakeController.shared.handingOver {
            // Ended before its microphone took over: the listener never stopped.
            WakeController.shared.cancelHandover()
            resumeWakeListener = false
        }
        if resumeWakeListener {
            resumeWakeListener = false
            WakeController.shared.start()
        }
        if let command = pendingMedia {
            pendingMedia = nil
            Task {
                try? await Task.sleep(for: .milliseconds(800))
                let via = await MediaControl.perform(command)
                laterCapture?.app("media_command", ["command": command.rawValue, "via": via])
                // Spotify's API is told once; the blind private-API command is sent twice.
                guard via == "media_remote", command.repeatable else { return }
                try? await Task.sleep(for: .milliseconds(1000))
                MediaControl.run(command)
                laterCapture?.app("media_command", ["command": command.rawValue, "repeat": true])
            }
        }
        if let volume = pendingVolume {
            pendingVolume = nil
            Task {
                // Let the call's audio session go (its volume is the call's) before setting it.
                try? await Task.sleep(for: .milliseconds(800))
                VolumeControl.apply(volume) { change in
                    laterCapture?.app("volume_set", ["request": volume.description,
                                                     "before": change.map { Double($0.0) } ?? NSNull(),
                                                     "after": change.map { Double($0.1) } ?? NSNull()])
                }
            }
        }
        if let spotify = pendingSpotify {
            pendingSpotify = nil
            Task {
                laterCapture?.app("spotify_open", ["title": spotify.title, "app_url": spotify.appURL.absoluteString,
                                                   "web_url": spotify.webURL?.absoluteString ?? NSNull()])
                // With Spotify connected, play through its API: no app switch, and it works with
                // Pixie in the background or the phone locked. Opening Spotify is the fallback
                // when it isn't open on any device (or for a search).
                if SpotifyAccount.isConnected, SpotifyAccount.playBody(spotify.appURL.absoluteString) != nil {
                    // Let the call's audio session go first, as for the other playback commands.
                    try? await Task.sleep(for: .milliseconds(800))
                    let outcome = await SpotifyAccount.play(spotify.appURL.absoluteString)
                    if outcome == .done {
                        laterCapture?.app("spotify_opened", ["outcome": "api"])
                        return
                    }
                    self.log("spotify_play fell back to opening Spotify: \(outcome)")
                }
                // Leave the screen only once the restarting listener's microphone runs: iOS
                // won't start it once Spotify has the screen and Pixie is in the background.
                let wake = WakeController.shared
                for _ in 0..<60 where wake.busy && !wake.enabled { try? await Task.sleep(for: .milliseconds(50)) }
                self.log("spotify_after_listener listening=\(wake.enabled)")
                SpotifyPlayer.open(spotify) { outcome in
                    laterCapture?.app("spotify_opened", ["outcome": outcome])
                }
            }
        }
        if let video = pendingYouTube {
            pendingYouTube = nil
            Task {
                // As for Spotify: leave the screen only once the restarting listener runs.
                let wake = WakeController.shared
                for _ in 0..<60 where wake.busy && !wake.enabled { try? await Task.sleep(for: .milliseconds(50)) }
                self.log("youtube_after_listener listening=\(wake.enabled)")
                laterCapture?.app("youtube_open", ["title": video.title, "web_url": video.webURL.absoluteString,
                                                   "app_url": video.appURL.absoluteString])
                YouTubePlayer.open(video) { outcome in
                    laterCapture?.app("youtube_opened", ["outcome": outcome])
                }
            }
        }
        if let call = pendingContactCall {
            pendingContactCall = nil
            Task {
                // As for Spotify: leave the screen only once the restarting listener runs.
                let wake = WakeController.shared
                for _ in 0..<60 where wake.busy && !wake.enabled { try? await Task.sleep(for: .milliseconds(50)) }
                laterCapture?.app("contact_call", ["scheme": call.url.scheme ?? ""])
                PixieContacts.place(call) { outcome in
                    laterCapture?.app("contact_call_opened", ["outcome": outcome])
                }
            }
        }
        if let map = pendingMap {
            pendingMap = nil
            Task {
                // As for Spotify: leave the screen only once the restarting listener runs.
                let wake = WakeController.shared
                for _ in 0..<60 where wake.busy && !wake.enabled { try? await Task.sleep(for: .milliseconds(50)) }
                self.log("maps_after_listener listening=\(wake.enabled)")
                laterCapture?.app("map_open", ["title": map.title, "mode": map.mode.rawValue,
                                               "web_url": map.webURL.absoluteString, "app_url": map.appURL.absoluteString])
                MapsOpener.open(map) { outcome in
                    laterCapture?.app("map_opened", ["outcome": outcome])
                }
            }
        }
        #if DEBUG
        // --calls N: repeat the call in the same process to measure the warm path.
        let args = ProcessInfo.processInfo.arguments
        if let index = args.firstIndex(of: "--calls"), index + 1 < args.count, let total = Int(args[index + 1]) {
            completedCalls += 1
            if completedCalls < total {
                let probe = args.firstIndex(of: "--talk").flatMap { args.indices.contains($0 + 1) ? Probe(rawValue: args[$0 + 1]) : nil }
                Task {
                    try? await Task.sleep(for: .seconds(1.5))
                    self.start(trigger: "repeat", probe: probe)
                }
            }
        }
        #endif
    }
    private var completedCalls = 0

    #if DEBUG
    /// Debug audio dumps: 16-bit, 48 kHz, mono WAV in Documents, written off the audio thread.
    nonisolated static func writeDebugWav(_ pcm: Data, prefix: String) {
        DispatchQueue.global(qos: .utility).async {
            var wav = Data()
            func u32(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { wav.append(contentsOf: $0) } }
            func u16(_ v: UInt16) { withUnsafeBytes(of: v.littleEndian) { wav.append(contentsOf: $0) } }
            wav.append(contentsOf: Array("RIFF".utf8)); u32(UInt32(36 + pcm.count))
            wav.append(contentsOf: Array("WAVEfmt ".utf8)); u32(16); u16(1); u16(1); u32(48_000); u32(96_000); u16(2); u16(16)
            wav.append(contentsOf: Array("data".utf8)); u32(UInt32(pcm.count)); wav.append(pcm)
            let name = "\(prefix)-\(Int(Date().timeIntervalSince1970)).wav"
            let url = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent(name)
            try? wav.write(to: url)
        }
    }
    #endif

    /// Starts a call that asks `prompt` as if the user had said it (suggested questions).
    func start(trigger: String, prompt: String) {
        promptText = prompt
        start(trigger: trigger, probe: .prompt)
    }

    /// Shows the permission sheet; runs `then` if the user agrees.
    func requestConsent(then: @escaping () -> Void) {
        afterConsent = then
        consentNeeded = true
    }

    func answerConsent(_ agreed: Bool) {
        AIConsent.set(agreed)
        consentNeeded = false
        let next = afterConsent
        afterConsent = nil
        if agreed {
            if error == AIConsent.backgroundMessage { error = nil }
            next?()
        }
    }

    private func fail(_ message: String) {
        log("failed \(message)")
        // A resume that couldn't connect stays paused, so Resume can try again.
        if let resuming, BrowserSession.shared.isOpen { pausedThread = resuming }
        // Without a network the underlying error (a URL or ICE failure) only confuses.
        let message = NetworkPath.shared.isUp ? message : "No internet connection."
        error = localListening ? message + " Anything you said was not sent." : message
        status = "Not connected"
        timeline = pendingTimeline
        setupTrace?.finish("failed", fields: ["error": message])
        setupTrace = nil
        if provider == nil {
            phase = .idle
            if WakeController.shared.handingOver {
                WakeController.shared.cancelHandover()
                resumeWakeListener = false
            }
            if resumeWakeListener {
                resumeWakeListener = false
                WakeController.shared.start()
            }
        }
    }

    private func observeInterruptions() {
        interruption = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification,
                                                              object: nil, queue: .main) { [weak self] note in
            guard (note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt) == AVAudioSession.InterruptionType.began.rawValue
            else { return }
            MainActor.assumeIsolated { self?.stop(reason: "interrupted") }
        }
    }

    private func record(_ name: String, at time: UInt64 = DispatchTime.now().uptimeNanoseconds, fields: [String: Any] = [:]) {
        setupTrace?.mark(name, at: time, fields: fields, once: true)
        let ms = Double(time >= setupOrigin ? time - setupOrigin : 0) / 1e6
        if !pendingTimeline.contains(where: { $0.name == name }) { pendingTimeline.append(TimelineRow(name: name, ms: ms)) }
        if phase != .connecting { timeline = pendingTimeline }
        let details = fields.isEmpty ? "" : " " + fields.sorted { $0.key < $1.key }.map { "\($0.key)=\($0.value)" }.joined(separator: " ")
        log(String(format: "mark %@ %.1fms", name, ms) + details)
    }

    /// For app-level events (launch, scene changes, intents) that happen outside a call.
    nonisolated static func appLog(_ message: String) {
        // Uptime since process start, so iOS's share (launch, foregrounding) is visible.
        let ms = Double(DispatchTime.now().uptimeNanoseconds - LatencyTrace.processStart) / 1e6
        let line = String(format: "@%.0fms ", ms) + message
        Task { @MainActor in shared.log(line) }
    }

    private func log(_ message: String) {
        print("VOICE \(message)")
        #if DEBUG
        // Test scripts read this file instead of attaching a console, which can stall the app.
        let line = "VOICE \(message)\n"
        Self.consoleQueue.async {
            guard let data = line.data(using: .utf8) else { return }
            if let handle = try? FileHandle(forWritingTo: Self.consoleURL) {
                handle.seekToEndOfFile()
                handle.write(data)
                try? handle.close()
            } else {
                try? data.write(to: Self.consoleURL)
            }
        }
        #endif
    }

    #if DEBUG
    static let consoleURL = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        .appendingPathComponent("voice-console.log")
    private static let consoleQueue = DispatchQueue(label: "voice.console", qos: .utility)
    #endif

    /// How long the process had existed when the trigger happened (shows cold launches).
    static func processAgeMs(at origin: UInt64) -> Double? {
        var info = kinfo_proc()
        var size = MemoryLayout<kinfo_proc>.stride
        var name: [Int32] = [CTL_KERN, KERN_PROC, KERN_PROC_PID, getpid()]
        guard sysctl(&name, 4, &info, &size, nil, 0) == 0 else { return nil }
        let start = info.kp_proc.p_un.__p_starttime
        let started = Double(start.tv_sec) + Double(start.tv_usec) / 1e6
        let now = Date().timeIntervalSince1970
        let triggerAgo = Double(DispatchTime.now().uptimeNanoseconds - origin) / 1e9
        return (now - triggerAgo - started) * 1000
    }
}

/// One request → spoken answer. A delegated request (web search) usually gets a short spoken
/// filler first, so the trace stays open until the backend finishes and its answer is heard.
final class Exchange {
    let trace: LatencyTrace
    let source: String
    var responseMs: Double?
    private(set) var heardReply = false
    private(set) var delegated = false
    private var delegationPending = false
    private var backendDone = false
    private var answerTranscript = false
    private var finished = false
    private var order: [(String, Double)] = []

    init(source: String, origin: UInt64 = DispatchTime.now().uptimeNanoseconds) {
        self.source = source
        trace = LatencyTrace(source: source, origin: origin)
    }

    /// Compact "name@ms" list for the console.
    var milestones: String { order.map { "\($0.0)@\(Int($0.1))" }.joined(separator: " ") }

    private func mark(_ name: String, at time: UInt64, fields: [String: Any] = [:]) {
        guard !order.contains(where: { $0.0 == name }) else { return }
        trace.mark(name, at: time, fields: fields, once: true)
        order.append((name, Double(time >= trace.origin ? time - trace.origin : 0) / 1e6))
    }

    func delegationCreated(at time: UInt64, fields: [String: Any]) {
        delegated = true
        delegationPending = true
        mark("delegation_created", at: time, fields: fields)
    }

    func backend(_ type: String, at time: UInt64) {
        mark("backend:\(type)", at: time)
        if ["response.completed", "response.failed", "response.incomplete"].contains(type) {
            delegationPending = false
            backendDone = true
        }
    }

    func outputTranscript(at time: UInt64, fields: [String: Any]) {
        mark("first_reply_transcript", at: time, fields: fields)
        if backendDone, !answerTranscript {
            answerTranscript = true
            mark("answer_transcript", at: time)
        }
    }

    /// Returns true when the exchange is complete.
    func audioStarted(at time: UInt64) -> Bool {
        if !heardReply {
            heardReply = true
            mark("reply_audio_start", at: time)
        }
        if backendDone {
            mark("answer_audio_start", at: time)
            return true
        }
        return !delegationPending
    }

    /// The answer can follow the filler without a pause; then it ends when the speech does.
    func audioStopped(at time: UInt64) -> Bool { backendDone && answerTranscript }

    func finish(_ outcome: String, fields: [String: Any] = [:]) {
        guard !finished else { return }
        finished = true
        trace.finish(outcome, fields: fields)
    }
}

/// Records the first display refresh after a trigger, i.e. roughly the first frame the user
/// can see. Display links do not fire while the app is in the background.
@MainActor
final class FirstFrameProbe: NSObject {
    static let shared = FirstFrameProbe()
    private var link: CADisplayLink?
    private var completion: ((UInt64) -> Void)?

    func arm(_ completion: @escaping (UInt64) -> Void) {
        link?.invalidate()
        self.completion = completion
        let link = CADisplayLink(target: self, selector: #selector(tick))
        link.add(to: .main, forMode: .common)
        self.link = link
    }

    @objc private func tick() {
        guard UIApplication.shared.applicationState != .background else { return }
        let time = DispatchTime.now().uptimeNanoseconds
        link?.invalidate()
        link = nil
        completion?(time)
        completion = nil
    }
}
