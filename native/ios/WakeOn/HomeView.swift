import SwiftUI

/// The main screen: Pixie's chat. The latest chat (or the live call) fills the screen, with a
/// talk button at the bottom; history and settings sit in the toolbar.
struct HomeView: View {
    @ObservedObject var wake: WakeController
    @ObservedObject var voice: VoiceSessionController = .shared
    @ObservedObject var logs: ChatLogStore = .shared
    @ObservedObject private var memory: MemoryStore = .shared
    @ObservedObject private var concepts: MemoryConceptStore = .shared
    @ObservedObject private var invite = InviteLink.shared
    @ObservedObject private var network = NetworkPath.shared
    @AppStorage(VoiceVisualizerSettings.styleKey) private var visualizerStyle: VoiceVisualizerStyle = .skyOrb
    @AppStorage(VoiceVisualizerSettings.paletteKey) private var visualizerPalette = VoicePalette.default.name
    /// Screenshot/debug launch argument: open straight to the chat logs.
    @State private var openLogs = ProcessInfo.processInfo.arguments.contains("-chat-logs")
    /// Screenshot launch argument: open straight to the browser's sign-in sites.
    @State private var openSignIns = ProcessInfo.processInfo.arguments.contains("-sign-ins")
    /// Opens Invite Code or Key from the set-up button shown while neither is saved, or from an
    /// invite link (screenshot launch argument: -key-setup).
    @State private var openKeySetup = ProcessInfo.processInfo.arguments.contains("-key-setup")
    @State private var showSettings = ProcessInfo.processInfo.arguments.contains("-settings")
    /// Tilt and turn sliders over the live orrery (screenshot launch argument: -orbit-tuner).
    @State private var showOrbitTuner = ProcessInfo.processInfo.arguments.contains("-orbit-tuner")
    /// Settings asked for the orbit sliders; they open once its sheet has gone.
    @State private var orbitTunerAfterSettings = false
    /// Screenshot launch argument: open straight to My Apps.
    @State private var openApps = ProcessInfo.processInfo.arguments.contains("-mini-apps")
    /// The idle orb (the start button) and the call screen's orb are one view to SwiftUI, so
    /// starting a chat moves and grows the orb into place. Only the way up is animated: the phone
    /// hung (watchdog kill) right as a call ended and the orb animated back down, 2026-11-24.
    @Namespace private var orbSpace
    /// The storybook, opened from its globe (screenshot launch argument: -story).
    @State private var openStory = StoryGate.isOpen() && ProcessInfo.processInfo.arguments.contains("-story")
    @State private var storyIsOpen = StoryGate.isOpen()
    @Namespace private var storySpace
    @Environment(\.scenePhase) private var scenePhase

    private var visualizer: VoiceVisualizer {
        VoiceVisualizer(style: visualizerStyle, palette: .named(visualizerPalette))
    }

    var body: some View {
        NavigationStack {
            Group {
                if #available(iOS 18.0, *), voice.phase != .idle, let chat = voice.liveChat {
                    LiveCallScreen(voice: voice, transcript: chat.transcript, visualizer: visualizer,
                                   orbSpace: orbSpace)
                } else {
                    idle
                }
            }
            .navigationTitle("Pixie")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if voice.phase == .idle {
                    ToolbarItem(placement: .topBarLeading) {
                        Button("Chat History", systemImage: "clock.arrow.circlepath") { openLogs = true }
                            .accessibilityIdentifier("home-history")
                    }
                    ToolbarItem(placement: .topBarLeading) {
                        Button("My Apps", systemImage: "square.grid.2x2") { openApps = true }
                            .accessibilityIdentifier("home-apps")
                    }
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button("Open Browser", systemImage: "globe") { BrowserSession.shared.show() }
                            .accessibilityIdentifier("home-browser")
                        Button("Settings", systemImage: "gearshape") { showSettings = true }
                            .accessibilityIdentifier("home-settings")
                    }
                }
            }
            .navigationDestination(isPresented: $openLogs) { ChatLogsView() }
            .navigationDestination(isPresented: $openApps) { MiniAppsView() }
            .navigationDestination(isPresented: $openSignIns) { BrowserSignInsView() }
            .navigationDestination(isPresented: $openKeySetup) {
                APIKeyView(voice: voice, prefill: invite.code, onValid: { invite.code = nil; openKeySetup = false })
            }
            .sheet(isPresented: $showSettings, onDismiss: {
                if orbitTunerAfterSettings { orbitTunerAfterSettings = false; showOrbitTuner = true }
            }) {
                SettingsView(wake: wake, adjustOrbits: { orbitTunerAfterSettings = true })
            }
            .sheet(isPresented: $showOrbitTuner) { OrbitTuner() }
            // Pinching is for looking at the tree, not for closing the book.
            .fullScreenCover(isPresented: $openStory) { StoryDoor().storyZoom(storySpace).interactiveDismissDisabled() }
            // It appears on its day, also when the app was open or away through the night.
            .onReceive(NotificationCenter.default.publisher(for: .NSCalendarDayChanged).receive(on: DispatchQueue.main)) { _ in
                withAnimation(.easeInOut(duration: 1.2)) { storyIsOpen = StoryGate.isOpen() }
            }
            .onChange(of: scenePhase) { if scenePhase == .active { withAnimation(.easeInOut(duration: 1.2)) { storyIsOpen = StoryGate.isOpen() } } }
            .onChange(of: voice.phase) { old, new in
                if old == .idle, new != .idle {
                    openLogs = false
                    openApps = false
                    openSignIns = false
                    openKeySetup = false
                    showSettings = false
                    showOrbitTuner = false
                    openStory = false
                }
            }
            .onChange(of: invite.code) { _, code in if code != nil { openKeySetup = true } }
            #if DEBUG
            .task {
                // `-orb-tap-demo`: press the orb 2 s after launch, for recording the transition.
                guard ProcessInfo.processInfo.arguments.contains("-orb-tap-demo") else { return }
                try? await Task.sleep(for: .seconds(2))
                withAnimation(Self.orbFlight) { voice.start(trigger: "in_app") }
            }
            #endif
        }
    }

    /// Between calls: the orb with bubbles from Pixie's memory circling it (set-up steps while
    /// there's no key or invite code), and the talk bar. The latest chat is in Chat History.
    @ViewBuilder private var idle: some View {
        Group {
            if voice.keySource != "missing" {
                MemoryOrbit(bubbles: concepts.concepts, enabled: network.isUp, start: { concept in
                    withAnimation(Self.orbFlight) { voice.start(trigger: "in_app", prompt: concept.prompt) }
                }) {
                    if voice.voiceNote?.recording != true {
                        orbButton
                            .disabled(!network.isUp)
                            .grayscale(network.isUp ? 0 : 1)
                            .opacity(network.isUp ? 1 : 0.5)
                    }
                }
                .overlay(alignment: .bottomTrailing) {
                    if storyIsOpen, voice.voiceNote == nil {
                        StoryEntrance(open: { openStory = true }, reading: openStory)
                            .storySource(storySpace)
                            .padding(.trailing, 20)
                            .transition(.opacity)
                    }
                }
                .task(id: voice.phase) {
                    // On launch and after each call (which may have added notes).
                    if voice.phase == .idle { concepts.refreshIfNeeded(memory: memory.memory, logs: logs.logs) }
                }
            } else {
                suggestions
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { talkBar }
        .background { if hasSky { MemorySky() } }
        // The whole idle screen, not just the banner: scoped to the banner, the orb and the chat
        // jumped 40-54 pt in one frame as it came and went (2026-11-27).
        .animation(.easeInOut(duration: 0.35), value: network.isUp)
    }

    /// Set up and between calls: the orb floats in the sky. The set-up screen is plain.
    private var hasSky: Bool { voice.keySource != "missing" && voice.phase == .idle }

    private var suggestions: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(voice.keySource == "missing" ? "Set up to talk to \(Agent.name)" : "Ask \(Agent.name) anything")
                    .font(.title2.bold())
                Text(voice.keySource == "missing"
                     ? "Enter an invite code from a friend, or your own OpenAI API key."
                     : "Tap a question, or start a chat and just talk.")
                    .foregroundStyle(.secondary)
                if voice.keySource != "missing" {
                    ForEach(Onboarding.prompts, id: \.label) { prompt in
                        Button { voice.start(trigger: "in_app", prompt: prompt.text) } label: {
                            Label(prompt.label, systemImage: prompt.icon)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.vertical, 6)
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding()
        }
    }

    private var talkBar: some View {
        VStack(spacing: 8) {
            if let error = voice.error {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.red)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .accessibilityIdentifier("simple-error")
            }
            switch voice.phase {
            case .idle where voice.keySource == "missing":
                // Nothing to call with yet: the main button sets that up instead.
                bigButton("Add Invite Code or Key", id: "simple-add-key") { openKeySetup = true }
            case .idle:
                NetworkStatusBanner(online: network.isUp)
                if let note = voice.voiceNote, note.recording {
                    // While it records, the voice note takes the orb's place.
                    VoiceNoteCard(note: note, online: network.isUp,
                                  resume: { voice.resumeVoiceNote() }, discard: { voice.discardVoiceNote() })
                } else {
                    if let note = voice.voiceNote {
                        VoiceNoteCard(note: note, online: network.isUp,
                                      resume: { voice.resumeVoiceNote() }, discard: { voice.discardVoiceNote() })
                    }
                    Text(!network.isUp ? "Pixie needs an internet connection."
                         : concepts.concepts.isEmpty ? "Tap the orb to talk.\nWhat you tell \(Agent.name) gathers here."
                         : "Tap the orb, or press the Action Button.\nSay “bye” to hang up.")
                        .multilineTextAlignment(.center)
                        .font(.footnote).foregroundStyle(.primary.opacity(0.8))
                }
            case .connecting, .live, .ending:
                // iOS 17 has no live chat view: plain call controls.
                HStack {
                    Text(voice.status).foregroundStyle(.secondary)
                    Spacer()
                    Button("End", systemImage: "phone.down.fill", role: .destructive) { voice.stop() }
                        .accessibilityIdentifier("simple-end")
                }
            }
        }
        .padding(.horizontal).padding(.vertical, 10)
        // Straight on the sky; the set-up screen scrolls under it, so there it's the page's colour.
        .background(hasSky ? Color.clear : Color(.systemBackground))
    }

    /// The start button: the call's orb at rest. Tapping it starts a chat, and the orb grows into
    /// the top of the call screen (iOS 18 and later; iOS 17 has no live chat view).
    private var orbButton: some View {
        Button { withAnimation(Self.orbFlight) { voice.start(trigger: "in_app") } } label: {
            visualizer
                .matchedGeometryEffect(id: "orb", in: orbSpace)
                .frame(width: 190, height: 170)
                .contentShape(Circle().inset(by: 30))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Start chat")
        .accessibilityIdentifier("simple-talk")
    }

    static let orbFlight = Animation.spring(duration: 0.55, bounce: 0.2)

    private func bigButton(_ title: String, id: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.title3.weight(.semibold))
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .accessibilityIdentifier(id)
    }
}

/// Everything adjustable, in a sheet from the main screen's gear.
struct SettingsView: View {
    @ObservedObject var wake: WakeController
    @ObservedObject var voice: VoiceSessionController = .shared
    @AppStorage(VoiceVisualizerSettings.styleKey) private var visualizerStyle: VoiceVisualizerStyle = .skyOrb
    @AppStorage(LiveVoiceConfig.voiceKey) private var voiceName = "marin"
    @AppStorage(ListenerSettings.Key.talkOnWake) private var talkOnWake = false
    @AppStorage(ScreenAwake.key) private var awakeWhileCharging = true
    @AppStorage(BrowserTool.enabledKey) private var browserEnabled = true
    @AppStorage(PixieContacts.enabledKey) private var contactsEnabled = true
    @AppStorage(ThinkingSound.enabledKey) private var thinkingSound = true
    @AppStorage(AIConsent.key) private var openAIConsent = false
    @AppStorage(Onboarding.doneKey) private var onboardingDone = true
    @AppStorage(Orrery.elevationKey) private var orbitElevation = Orrery.defaultElevation
    @AppStorage(Orrery.rollKey) private var orbitRoll = Orrery.defaultRoll
    /// Closes Settings and opens the orbit sliders over the home screen.
    var adjustOrbits: () -> Void = {}
    @Environment(\.dismiss) private var dismiss
    @State private var showDeveloper = false
    @State private var copiedBuild = false
    @ObservedObject private var memory: MemoryStore = .shared
    /// "-memory" opens Settings › Memory, for screenshots.
    @State private var openMemory = ProcessInfo.processInfo.arguments.contains("-memory")

    var body: some View {
        NavigationStack {
            ScrollViewReader { reader in
            List {
                Section {
                    APIKeyLink(voice: voice)
                    Picker(selection: $voiceName) {
                        ForEach(LiveVoiceConfig.voices, id: \.self) { Text($0.capitalized).tag($0) }
                    } label: {
                        Text("Voice")
                    }
                    NavigationLink {
                        VoiceVisualizerGallery()
                    } label: {
                        LabeledContent("Visualizer", value: visualizerStyle.title)
                    }
                    .accessibilityIdentifier("simple-visualizer")
                    NavigationLink {
                        MemoryView()
                    } label: {
                        LabeledContent("Memory", value: "\(memory.memory.notes.count)")
                    }
                    .accessibilityIdentifier("settings-memory")
                    Toggle("Thinking sound", isOn: $thinkingSound)
                        .accessibilityIdentifier("settings-thinking-sound")
                    Toggle("Find and call contacts", isOn: $contactsEnabled)
                        .accessibilityIdentifier("settings-contacts")
                } header: { Text(Agent.name) } footer: {
                    Text("A soft sound plays while \(Agent.name) looks something up. With contacts on, \(Agent.name) can find people and offer to call them; iOS asks for access the first time.")
                }

                Section {
                    Button {
                        dismiss()
                        adjustOrbits()
                    } label: {
                        LabeledContent("Orbits", value: "Tilt \(Int(orbitElevation.rounded()))°, turn \(Int(orbitRoll.rounded()))°")
                    }
                    .tint(.primary)
                    .accessibilityIdentifier("settings-orbits")
                } header: { Text("Home screen") } footer: {
                    Text("Memories circle the orb. Adjust their tilt and turn on the home screen and watch them move. Tilt 90° shows the orbits from straight above, 0° edge-on.")
                }

                Section {
                    // One switch: background listening that starts a conversation on "Hey Pixie".
                    // (Developer keeps the listener's separate options, including notify-only.)
                    Toggle(isOn: Binding(get: { (wake.enabled || wake.busy) && talkOnWake },
                                         set: { on in
                                             if on {
                                                 // Listening starts calls, so ask first.
                                                 let turnOn = {
                                                     talkOnWake = true
                                                     if !wake.enabled && !wake.busy { wake.start() }
                                                 }
                                                 if AIConsent.given { turnOn() } else { voice.requestConsent(then: turnOn) }
                                             } else {
                                                 wake.stop()
                                             }
                                         })) {
                        Text(wake.busy ? "Starting…" : "Listen for “\(Agent.wakePhrase)”")
                    }
                    .disabled(wake.busy)
                    .accessibilityIdentifier("simple-hands-free")
                    Toggle("Keep screen on while charging", isOn: $awakeWhileCharging)
                        .accessibilityIdentifier("simple-awake-charging")
                } header: { Text("Listening") } footer: {
                    Text("Listening hears “\(Agent.wakePhrase)”, even with the phone locked: say it and your request in one go. While charging, the screen stays on as long as Pixie is open.")
                }

                Section {
                    Toggle("\(Agent.name) can use the browser", isOn: $browserEnabled)
                        .accessibilityIdentifier("simple-browser-enabled")
                    BrowserSignInsLink()
                    ObsidianVaultRow()
                } header: { Text("Browser and notes") } footer: {
                    Text("With the browser on, \(Agent.name) can open, search and read websites; it keeps you signed in only to the sites you choose.")
                }

                SpotifySection()

                if #available(iOS 26.0, *) {
                    Section {
                        NavigationLink("Alarms and Timers") { AlarmsView() }
                            .accessibilityIdentifier("settings-alarms")
                    } footer: {
                        Text("Alarms and timers \(Agent.name) set for you. Swipe one to cancel it.")
                    }
                }

                Section {
                    Toggle("Send voice to OpenAI in calls", isOn: $openAIConsent)
                        .accessibilityIdentifier("simple-openai-consent")
                    Link("Privacy Policy", destination: AIConsent.privacyPolicy)
                        .accessibilityIdentifier("simple-privacy-policy")
                } header: { Text("Privacy") } footer: {
                    Text("Calls with \(Agent.name) send your voice to OpenAI. Turn this off to stop that: no call starts until you agree again.")
                }

                Section {
                    Button("Show Setup Again") {
                        dismiss()
                        onboardingDone = false
                    }
                    .accessibilityIdentifier("settings-onboarding")
                    if let token = Admin.token {
                        NavigationLink("Admin") { AdminView(token: token) }
                            .accessibilityIdentifier("settings-admin")
                    }
                    #if DEBUG
                    Button("Developer") { showDeveloper = true }
                        .accessibilityIdentifier("settings-developer")
                    #endif
                }

                // Which build this is, to quote with feedback ("which version were you on?").
                Section {
                    buildRow("Version", AppBuild.version)
                        .accessibilityIdentifier("settings-build")
                        .id("settings-build")
                    buildRow("Commit", AppBuild.commit)
                } footer: {
                    Text(copiedBuild ? "Copied." : "Tap to copy, to include when you report a problem.")
                }
            }
            #if DEBUG
            // "-settings-bottom": open scrolled to the Version row (screenshots).
            .task {
                guard ProcessInfo.processInfo.arguments.contains("-settings-bottom") else { return }
                try? await Task.sleep(for: .seconds(0.5))
                reader.scrollTo("settings-build", anchor: .bottom)
            }
            #endif
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .sheet(isPresented: $showDeveloper) { AdvancedView(controller: wake) }
            .navigationDestination(isPresented: $openMemory) { MemoryView() }
        }
    }

    /// One line of the build (Version, Commit); either copies the whole build, as feedback sends it.
    private func buildRow(_ title: String, _ value: String) -> some View {
        Button {
            UIPasteboard.general.string = AppBuild.text
            withAnimation(.snappy) { copiedBuild = true }
            Task {
                try? await Task.sleep(for: .seconds(1.5))
                withAnimation(.snappy) { copiedBuild = false }
            }
        } label: {
            LabeledContent(title, value: value).monospacedDigit()
        }
        .tint(.primary)
        .accessibilityHint("Copies the version and commit")
    }
}

/// During a call: the orb, the conversation in Pixie's chat view as it happens (the same view
/// and rows as the chat log afterwards), and the call controls.
@available(iOS 18.0, *)
struct LiveCallScreen: View {
    @ObservedObject var voice: VoiceSessionController
    @ObservedObject var transcript: ChatTranscript
    let visualizer: VoiceVisualizer
    var orbSpace: Namespace.ID?

    var body: some View {
        VStack(spacing: 0) {
            orb
                .frame(height: 180)
                .frame(maxWidth: .infinity)
                // On the page's own background, light or dark, as on Home (no black panel).
                .padding(.horizontal)
            ConnectionBanner(state: voice.connection)
            ChatTranscriptView(items: transcript.items, call: transcript.call, showsHeader: false)
                .accessibilityIdentifier("live-chat")
            if let error = voice.error {
                Text(error).foregroundStyle(.red).font(.footnote).padding(.horizontal).padding(.vertical, 6)
            }
        }
        // The same bottom bar as a chat in Chat History, laid out like a phone call: mute on the
        // left where Delete is, hang up on the right where Resume Chat is.
        .toolbar {
            ToolbarItem(placement: .bottomBar) {
                Button(voice.muted ? "Unmute" : "Mute", systemImage: voice.muted ? "mic.slash.fill" : "mic.fill") {
                    voice.toggleMute()
                }
                .disabled(voice.phase == .ending)
                .accessibilityIdentifier("live-mute")
            }
            if #available(iOS 26.0, *) {
                ToolbarSpacer(.flexible, placement: .bottomBar)
            } else {
                ToolbarItem(placement: .bottomBar) { Spacer() }
            }
            ToolbarItem(placement: .bottomBar) {
                Button("End Call", systemImage: "phone.down.fill", role: .destructive) { voice.stop() }
                    .tint(.red)
                    .disabled(voice.phase == .ending)
                    .accessibilityIdentifier("simple-end")
            }
        }
        // On the stack, not the banner: scoped to the banner, only it animated and the transcript
        // under it jumped 36 pt in one frame (2026-11-27).
        .animation(.easeInOut(duration: 0.25), value: voice.connection)
        .navigationBarTitleDisplayMode(.inline)
    }

    @ViewBuilder private var orb: some View {
        if let orbSpace {
            visualizer.matchedGeometryEffect(id: "orb", in: orbSpace)
        } else {
            visualizer
        }
    }
}

/// Shown on the call screen while the connection is weak or lost. While lost, the app keeps
/// what the user says and sends it once the link is back, so they can keep talking.
struct ConnectionBanner: View {
    let state: CallConnection.State

    var body: some View {
        if state != .good {
            Label(state == .lost ? "Connection lost. Keep talking, Pixie will catch up." : "Weak connection",
                  systemImage: state == .lost ? "wifi.exclamationmark" : "wifi")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(state == .lost ? .orange : .secondary)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(.thinMaterial, in: Capsule())
                .padding(.top, 8)
                .transition(.opacity.combined(with: .move(edge: .top)))
                .accessibilityIdentifier("connection-banner")
        }
    }
}

/// Home's network status: "No internet connection" while offline; when the network returns it
/// turns into "Back online" for a moment, then fades away like a notification.
struct NetworkStatusBanner: View {
    let online: Bool
    @State private var showsBackOnline = false
    @State private var hideTask: Task<Void, Never>?

    var body: some View {
        Group {
            if !online {
                NetworkStatusBadge()
            } else if showsBackOnline {
                Label("Back online", systemImage: "wifi")
                    .font(.headline)
                    .foregroundStyle(.green)
                    .padding(.horizontal, 18).padding(.vertical, 10)
                    .background(.green.opacity(0.15), in: Capsule())
                    .frame(maxWidth: .infinity)
                    .accessibilityIdentifier("network-back-online")
            }
        }
        .transition(.opacity.combined(with: .scale(scale: 0.95)))
        .onChange(of: online) { _, isOnline in
            hideTask?.cancel()
            // Inside the same animation as the screen's (Home animates network changes).
            guard isOnline else { withAnimation(.easeInOut(duration: 0.35)) { showsBackOnline = false }; return }
            withAnimation(.easeInOut(duration: 0.35)) { showsBackOnline = true }
            hideTask = Task {
                try? await Task.sleep(for: .seconds(2.5))
                // Fading away later is this view's own change: withAnimation moves the orb with it.
                if !Task.isCancelled { withAnimation(.easeInOut(duration: 0.5)) { showsBackOnline = false } }
            }
        }
    }
}

/// Home, while the phone has no network: the orb is disabled underneath.
struct NetworkStatusBadge: View {
    var body: some View {
        Label("No internet connection", systemImage: "wifi.slash")
            .font(.headline)
            .foregroundStyle(.orange)
            .padding(.horizontal, 18).padding(.vertical, 10)
            .background(.orange.opacity(0.15), in: Capsule())
            .frame(maxWidth: .infinity)
            .accessibilityIdentifier("network-status")
    }
}

/// After a call lost its network: what the user said since is kept as a voice note. Once the
/// network is back they can carry on the chat with it (Pixie hears it first) or discard it.
struct VoiceNoteCard: View {
    let note: VoiceSessionController.VoiceNote
    let online: Bool
    let resume: () -> Void
    let discard: () -> Void

    var body: some View {
        VStack(spacing: 14) {
            TimelineView(.periodic(from: .now, by: 1)) { context in
                Label(detail(at: context.date), systemImage: note.recording ? "record.circle" : "waveform")
                    .font(.subheadline.weight(.medium))
                    .foregroundStyle(note.recording ? .red : .secondary)
                    .monospacedDigit()
            }
            HStack(spacing: 12) {
                Button(action: resume) {
                    Label("Resume", systemImage: "play.fill").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .disabled(!online)
                .accessibilityIdentifier("voice-note-resume")
                Button(role: .destructive, action: discard) {
                    Label("Discard", systemImage: "trash").frame(maxWidth: .infinity)
                }
                .buttonStyle(.bordered)
                .accessibilityIdentifier("voice-note-discard")
            }
            .controlSize(.large)
        }
        .padding()
        .frame(maxWidth: .infinity)
        .background(Color(.secondarySystemBackground), in: RoundedRectangle(cornerRadius: 16))
        .accessibilityIdentifier("voice-note")
    }

    private func detail(at date: Date) -> String {
        let seconds = Int(min(HotAudioDevice.backlogSeconds, max(0, date.timeIntervalSince(note.since))))
        let length = String(format: "%d:%02d", seconds / 60, seconds % 60)
        return note.recording ? "Recording what you say · \(length)" : "Voice note · \(length)"
    }
}
