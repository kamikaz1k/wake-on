# To do

Ideas and follow-ups not started yet. Things built but not yet checked on the phone live in
[verification](verification.md) under "Not verified yet".

## Features

- **Pictures and the camera.** Let the user attach a photo or open the camera during a chat so
  Pixie can see it (what is this, read this sign, what's wrong with this plant). Open questions:
  sending images to the voice model or to the backend lookup, the camera permission and its
  purpose string (today's string only covers WebRTC referencing the camera), the privacy policy
  and App Store privacy labels (photos would become collected data), and how a picture shows in
  the chat history.
- **Connect Spotify during onboarding.** A setup step that offers Settings › Music › Connect
  Spotify (with the "use email, not Facebook" tip), so playback control works from the first
  call. For now Spotify only shows on "Things to try", with the Spotify icon.
- **MCP integration.** Let Pixie use MCP servers (the user's own tools and data) as tools in a
  call. Open questions: which servers and how they're added (URL plus auth in Settings), whether
  calls go from the phone or through the Pixie server, OAuth for remote servers, and showing MCP
  tool calls in the chat like the other tools.

## Follow-ups

- **Known bug: playback commands in a new call.** With Spotify playing, "play the next track" in a
  fresh chat got "Sure." three times and was never delegated, though the voice model has the
  rule (phone, 2026-11-28). Likely cause: nothing tells it music is playing. Ideas, not started:
  tell both models what Spotify is playing at call start (Web API, sent mid-call so the call
  doesn't wait), or have the app act on a clear playback command the model didn't delegate.
- Spotify API play (no app switch) is still untried on the phone. A pick from "Which one?" was
  once not played because the voice model said "Got it." without delegating; since 2026-11-28 its
  instructions say a pick must be delegated (`LiveVoiceConfig.choiceInstructions`), not yet
  tried in a call.
- Memory missed a short list a tester asked Pixie to keep; a later memory search found nothing,
  so it was probably never saved (feedback 2026-11-26, [triage](feedback.md)).
- Home orb CPU and energy in a Release build (measured only in Debug on the simulator, 16-18%).
- Builds must use Xcode 27 / the iOS 27 SDK from April 2027 (App Store Connect warning).
- External TestFlight review: the Nov 22 build has waited since Nov 22; newer builds aren't submitted.
