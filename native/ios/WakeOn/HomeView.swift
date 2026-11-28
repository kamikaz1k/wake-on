import SwiftUI

/// The main screen: Pixie's chat. The latest chat (or the live call) fills the screen, with a
/// talk button at the bottom; history and settings sit in the toolbar.
struct HomeView: View {
    @ObservedObject var wake: WakeController
    @ObservedObject var voice: VoiceSessionController = .shared
    @ObservedObject var logs: ChatLogStore = .shared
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
    /// Screenshot launch argument: open straight to My Apps.
    @State private var openApps = ProcessInfo.processInfo.arguments.contains("-mini-apps")
    /// The idle orb (the start button) and the call screen's orb are one view to SwiftUI, so
    /// starting a chat moves and grows the orb into place. Only the way up is animated: the phone
    /// hung (watchdog kill) right as a call ended and the orb animated back down, 2026-11-24.
    @Namespace private var orbSpace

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
            .sheet(isPresented: $showSettings) { SettingsView(wake: wake) }
            .onChange(of: voice.phase) { old, new in
                if old == .idle, new != .idle {
                    openLogs = false
                    openApps = false
                    openSignIns = false
                    openKeySetup = false
                    showSettings = false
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

    /// Between calls: the latest chat, or suggestions when there's none yet, and the talk bar.
    @ViewBuilder private var idle: some View {
        Group {
            if #available(iOS 18.0, *), voice.keySource != "missing", let last = logs.logs.first {
                ChatLogTranscript(log: last, capture: logs.captureURL(for: last.id)).id(last.id)
            } else {
                suggestions
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { talkBar }
        // The whole idle screen, not just the banner: scoped to the banner, the orb and the chat
        // jumped 40-54 pt in one frame as it came and went (2026-11-27).
        .animation(.easeInOut(duration: 0.35), value: network.isUp)
    }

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
                    orbButton
                        .disabled(!network.isUp)
                        .grayscale(network.isUp ? 0 : 1)
                        .opacity(network.isUp ? 1 : 0.5)
                    Text(network.isUp ? "Tap the orb, or press the Action Button.\nSay “bye” to hang up."
                                      : "Pixie needs an internet connection.")
                        .multilineTextAlignment(.center)
                        .font(.footnote).foregroundStyle(.secondary)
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
        // The orb sits on the page's own background, not in a grey bar.
        .background(Color(.systemBackground))
    }

    /// The start button: the call's orb at rest. Tapping it starts a chat, and the orb grows into
    /// the top of the call screen (iOS 18 and later; iOS 17 has no live chat view).
    private var orbButton: some View {
        Button { withAnimation(Self.orbFlight) { voice.start(trigger: "in_app") } } label: {
            visualizer
                .matchedGeometryEffect(id: "orb", in: orbSpace)
                .frame(width: 150, height: 130)
                .contentShape(Circle().inset(by: 25))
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
    /// The black panel fades in while the orb flies up from the start button.
    @State private var panelShown = false

    var body: some View {
        VStack(spacing: 0) {
            orb
                .frame(height: 180)
                .frame(maxWidth: .infinity)
                .background(Color.black.opacity(panelShown ? 1 : 0), in: RoundedRectangle(cornerRadius: 20))
                .padding(.horizontal)
                .onAppear { withAnimation(.easeOut(duration: 0.4)) { panelShown = true } }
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
                // Plain text between the two buttons, not a third glass button.
                ToolbarSpacer(.flexible, placement: .bottomBar)
                ToolbarItem(placement: .bottomBar) { status }
                    .sharedBackgroundVisibility(.hidden)
                ToolbarSpacer(.flexible, placement: .bottomBar)
            } else {
                ToolbarItem(placement: .status) { status }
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

    private var status: some View {
        // A set width: the toolbar otherwise sizes it to almost nothing ("De…").
        Text(voice.phase == .ending ? "Ending…" : voice.status)
            .font(.footnote).foregroundStyle(.secondary).lineLimit(1)
            .frame(width: 190)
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
