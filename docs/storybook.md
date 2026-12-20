# Year storybook

A twelve-page book of the last twelve months, made from the phone's photos: one snow globe per
month. Built in steps; only Debug builds show it (Settings › Year Storybook) until the pages exist.

## The book

- **A page** is a snow globe (the orb's shape). The month's main photo stands inside as a
  cut-out with the rest of it soft behind, and two or three more hang as ornaments. One or two
  lines of story underneath. The weather follows the month: snow, petals, fireflies, leaves.
  Shake or swipe to turn the page.
- **Cover:** the orrery with twelve ornaments. **Last page:** all twelve on a lit tree, with a
  message from the sender.
- **Themes** set who comes first, the tone and the colours. First theme: partner and mother in
  one book, mixing months about the two of them with months about them as a parent, ending on a
  letter.

## Steps

1. **Photo scan (built).** `StoryScanner` reads the photo library, `StoryVision` looks at each
   photo on the phone, `StoryPicker` groups them into moments and picks five a month. Nothing is
   uploaded, and photos that exist only in iCloud are skipped rather than downloaded.
   Tapping a pick swipes through every photo of its month, or shows them as a grid; any of them
   can take its place, and the user's choices survive new scans.
2. **Who it's about (skipped for now).** Scoring faces was enough to find the right person, since
   most of the library is family (user, 2026-12-19). If needed later: iOS doesn't give apps the
   names in the People album, so it would be learned from a few tapped examples.
3. **The book (built).** `StoryStage` places everything for any moment, and `StoryRenderer` draws it
   with Metal (`StoryShaders.metal`), on screen and in the video alike: one winter scene under a
   garland, the camera going from globe to globe. `StoryArt` crops photos round faces, cuts people
   out (`VNGenerateForegroundInstanceMaskRequest`) and draws the evergreens. Tapping an ornament
   puts that photo in the globe; tapping elsewhere or shaking the phone makes it snow.
   **Globe styles (built):** the paint palette in the book changes the globe: Gold (the default),
   Walnut, Blue Enamel, Porcelain, or Winter Hills, the painted one above. The choice is saved with
   the words and used in the video. The four ornate ones are one real globe on a table
   (`GlobeScene`): 16,384 flakes (40,960 in the video) in a liquid that lags the glass, settling on
   the ground and on people's shoulders; the phone's movement stirs them. The photo stands behind
   on a card, with its people painted out, and the cut-out in front. Each page turns the stand
   once round, and the liquid with it. The card and cut-out are flat, so they never turn far
   (`GlobeTurn`): they sway off to one side as the snow whirls up into a mist, fade into it,
   leaving the trees and the lamp under a winter sky half way round, and the next photo comes out
   of it from the other side. All of it follows the page's position, so a finger can stop
   anywhere. The designs are baked from a WebGL page
   (`native/ios/scripts/globes/bake.js`) into `Resources/Globes`, 9.4 MB in all. On screen the
   detail follows what the GPU manages (`story_globe` in the app log). The monthly weather is only
   in Winter Hills.
4. **Words (built).** Every line can be edited; until then it uses `StoryWords.lines`, which claim
   nothing about what happened. "Help Me Write" turns typed notes into a line with Apple's model on
   the phone (`StoryWriter`); it's plain, and sometimes mixes up who did what.
5. **Share (built).** `StoryFilm` writes a 1080x1920 H.264 video with "Silent Night" on a music box
   (`StoryMusic`, synthesised; public domain), about 100 s for twelve months, for the share sheet.

## Typing to Pixie

Not built. Useful anywhere talking isn't possible. Plan: a text chat that sends to
the lookup model directly, with the same tools, memory and chat history, instead of typing into a
voice call. No microphone, no spoken reply, and no per-minute voice cost. The chat view already
exists (`ChatUI`). Calls and text chats should be resumable as each other.

## Before it ships to testers

Update the privacy policy and App Store privacy answers for photo access, and take the Debug
check off the Settings row.
