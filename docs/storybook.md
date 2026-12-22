# Year storybook

A twelve-page book of the last twelve months, made from the phone's photos: one snow globe per
month. It opens from a little globe on the main screen: in the owner's builds and the simulator now,
and for everyone from Christmas Eve 2026, by the phone's own date (`StoryGate`).

## Using it

- **The way in** (`StoryEntrance`): a small globe at the bottom right of the main screen, in the
  book's style, with snow in it. Once the book has been opened it holds the cover's photo
  (`StoryRenderer.keepsake`, cut out by `StoryKeepsake`, kept on the phone). The pictures without a
  photo are `Assets.xcassets/Globes`, made by `StoryTrimTests.testGlobePictures` and
  `scripts/globes/cutout.swift`. On iOS 18 the book grows out of it.
- **The first time**: the same scene with nothing in the globe yet (`StoryBook.empty`), and one
  button. As the photos are looked through, a bead lights for every month (`StoryScanner.reached`)
  and four of the photos found are let down on their threads (`glimpses`). Then Open the Book: snow
  whirls up and the cover's photo is there. After that the globe opens the book straight away, and
  new photos are looked for behind it. iOS asks for the library only after the button is tapped.
- **The controls are glass** over the live scene (`StoryGlass`): Liquid Glass from iOS 26, frosted
  before. Three buttons at the bottom: put the book away, Edit, send. Chosen by the user from two
  worked-out designs (the other was a wooden drawer) on 2026-12-21. Behind bright rooms the glass is
  darker (`storyBright`), so white can be read on it.
- **The beads** (`StoryBeads`): one for every page, cover to tree. Slide along them to go anywhere;
  the page's name shows over the finger. They stay where they are whatever else is open, and light
  up one by one while photos are found or the video is made.
- **Edit is one drawer** (`StoryDrawer`) with four tabs, ferns of frost in its
  corners (`scripts/trim/frost.py`; the user chose them from five, thin lines had looked like a
  spider's web), and the scene moved up
  above it. *Photos*: the month's, or the whole year's for the cover, as in the Photos app; the one
  tapped is in the globe at once. *Ornaments*: this one, this page or all year; on the last page the
  tree's top as well. *Globe*: the five, and whether Live Photos move. *Words*: every line beside
  its photo.
  Ornaments out of focus are lit once each into a picture and blurred from it (`StoryBokeh`), not
  lit at all 64 points of the blur: the page's art went from 7.8 to 2.8 ms of GPU a frame, the whole
  frame from 19.5 to 13 ms (iPhone 17 Pro). `-gpu-passes` logs what each pass costs (DEBUG builds),
  `-gpu-split YES` splits the page's art by layer, `-gpu-skip a,b` leaves passes out.
  The scene keeps every frame while glass moves over it, even where the drawer then misses some:
  the globe comes first (the user's call). Drawn at half the rate, the drawer missed none.
  `story_slide` in the log counts the frames missed; `-story-slides` plays the drawer to measure it.
- **The whole year on one plain page** (`StoryBuilder`, the grid button beside Edit; the user asked
  for it to edit quickly): the cover, every month and the tree's letter, each with its words and its
  photos in a row, the globe's first. Tap a photo and the month's come up below, to exchange just
  that one; drag one onto another of its month and they trade places; tap the words to write them.
  An empty place takes one more, where the month has more. The small globe opens the book there. The
  scene is paused meanwhile. `-story-builder`, `-story-builder-slot 2` open it (DEBUG builds).
- **Everything shows at once and can be undone** (`StoryEditor`), one change at a time. Going
  through a month's photos doesn't add up: each takes the place of the one that was there at first,
  and the other ornaments stay as they are.
- **Tapping plays, holding changes**, so showing the book to someone never opens an editor. Tap an
  ornament to trade it with the globe's photo, tap elsewhere for snow. Hold the globe for its photo,
  an ornament for what it hangs in, the words to write them, the stand for another globe. With the
  Ornaments tab open, a tap picks which ornament it's about.
- **Words are written where they stand** (`StoryPen`), in the same letters, with the scene moved up
  clear of the keyboard. Say what happened that month and Suggest offers up to three lines, written
  on the phone (`StoryDesk`, `StoryWriter`; needs Apple Intelligence). A month left empty gets its
  usual line back.
- **Sending** (`StoryGift`): the globe makes way for a gift box while the video is made; tap the box
  to watch it, Send to share it. The table under it is the live one, drawn without its globe
  (`GlobeScene.draw(bare:)`). The box is our own render, `Assets.xcassets/Globes/GiftBox`.
- **Three tips** (TipKit, `StoryTips`) say this once, one at a time, over the stand.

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
   Any photo of the month can take a pick's place, and the user's choices survive new scans.
2. **Who it's about (skipped for now).** Scoring faces was enough to find the right person, since
   most of the library is family (user, 2026-12-19). If needed later: iOS doesn't give apps the
   names in the People album, so it would be learned from a few tapped examples.
3. **The book (built).** `StoryStage` places everything for any moment, and `StoryRenderer` draws it
   with Metal (`StoryShaders.metal`), on screen and in the video alike: one winter scene under a
   garland, the camera going from globe to globe. `StoryArt` crops photos round faces and cuts people
   out (`VNGenerateForegroundInstanceMaskRequest`). Tapping an ornament
   puts that photo in the globe; tapping elsewhere or shaking the phone makes it snow.
   **Globe styles (built):** Edit › Globe changes the globe: Gold (the default),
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
   (`native/ios/scripts/globes/bake.js`) into `Resources/Globes`, 9.4 MB in all. The firs, the
   Christmas tree and the lamp that stand inside every globe are not from that page: they're
   path-traced (`scripts/trim/theatre.js`, packed into `theatre.globe`, 0.6 MB), as flat layers
   with their glow apart. Falling snow comes to rest on the lamp's cap only: a fir's outline has
   nowhere level for it. On screen the
   detail follows what the GPU manages (`story_globe` in the app log). The monthly weather is only
   in Winter Hills.
   **Ornaments (built):** they hang still and only turn slowly (swinging looked cheap), at
   different depths: two in focus under the garland, one close to the reader, one behind it. Near
   ones pass faster when the page turns. Tapped, an ornament flies into the globe behind the
   snow, and the globe's photo comes out and takes its place (`StoryStage.Flight`,
   `StoryWords.swap`); the globe shakes once that one is back on its thread. The cover's ornaments
   do the same (`StoryWords.swapCover`).
   **Where they hang (built):** `StoryStage.hangUp` hangs a page up to 240 ways from four rough
   places and keeps the first in which everything has `least` (0.04 of the screen's width) round it:
   the others, their threads, the globe of that style, the greens and the screen's edge. The
   snowflakes then take the roomiest places left, or stay away.
   **Distances (built):** all ornaments are one size and all snowflakes another; `StoryLens` works
   out from how far each hangs how large it looks, how blurred it is and how fast it passes.
   **Opening (built):** the book opens in a blizzard, there from the first frame and needing no
   pictures. It's simulated (`StormAir`, `StoryStorm.metal`): the air is a fluid on a 128-wide grid,
   driven by a gusting wind, kept from swelling by a pressure solve, and it goes round the globe and
   sheds eddies behind it. It carries a fog of fine snow and 52,000 flakes hung in depth, each with
   its own weight and drag, turbulence finer than the grid, and a plate's side-to-side slide. They
   bounce off the glass and are seen through `StoryLens` with a 1/70 s shutter. The page in view
   loads first (`StoryRenderer.needs`, `ready`), a warm light comes up behind the snow as it does,
   then the wind drops and a burst of clear air from the globe opens the storm and shakes the globe;
   what's left falls, lies on the table and melts. `StoryStorm` keeps the time: at least 1.3 s, at
   most 9 s (a photo that won't come from iCloud fades in later). Reduce Motion gets a short fade
   of the fog alone. `story_open` and `story_clear` in the app log say how long it took and the
   slowest frame.
   **Cover photo (built):** any photo of the year can be in the cover's globe,
   by holding the globe or from Edit › Photos. Both open the grid under the book's own globe.
   The globe rests while the grid scrolls, and `StoryLibrary` looks photos up off the main thread.
   While the grid is up the globe is drawn at 0.6 detail or less, at 30 frames a second while it
   scrolls, and no Live Photo is prepared until one has been looked
   at for 1.2 s. `story_scroll frames= late=` in the log counts the frames missed while scrolling.
   **Live Photos (built):** one that's in an ornate globe moves (`StoryClip`). The photo shows
   first; then its video is fetched, held steady against the photo, trimmed to the part where the
   phone was still, its people cut out of every frame, and its end dissolved into its
   beginning; people go there and back instead, as a dissolve gives them two heads. `StoryHolder`
   holds it still: Vision finds only whole pixels of a small copy, which showed as hops of 2 to 4
   on the phone, so it follows the edges from there, against the video's middle frame, to a small
   part of one (0.14 of 640 in the test). Past the frame's edge, the edge goes on. A phone's video
   often shows about 10% more than its photo, at the sides or above and below: the photo is tried as
   high as the video and as wide, and the better fit is kept. Phone builds are optimized
   (`deploy-phone.py`): without that, 130 frames took 16 s.
   That's kept as a small video in Caches (three squares side by side: what's behind the people, the
   people, their outline), so it's worked out once. `StoryClipPlayer` decodes it a few frames ahead
   into the card's and the cut-out's textures, and moves the outline snow lies on. The film plays
   them too. The page in view comes first, then its neighbours. Off in Edit › Globe ›
   Live Photos move, and with Reduce Motion. Winter Hills keeps stills. A photo cropped after it was taken, a
   phone that moved too much, or people lost in many frames: it stays still (`story_clip failed`).
   **Which design (built):** a new book mixes all five on every page. Hold an ornament, or use
   Edit › Ornaments, to change that one, its month or the whole book
   (`StoryOrnamentsTray`). Mixed is offered for a month or the book. The choice is kept by
   photo (`StoryWords.ornaments`, `allOrnaments`), so it goes with the photo to the cover and the tree.
   **Trim (built):** the garland, the tree's page and the ornaments are made ahead of time by
   `native/ios/scripts/trim/trim.sh` into `Resources/Globes/trim.globe` (4.3 MB), and loaded by
   `StoryTrim`. The same ones are used in every style, Winter Hills included.
   - *Garland and tree* are modelled needle by needle and path-traced in Blender (through Baku).
     The plants are in `conifer.js`: a needle is a flat blade with a groove above and two pale
     stripes beneath, tapered, a little curled, its own green, a few dry at the tip or missing;
     they stand on a woody shoot as the species has them (parted flat for Nordmann fir, swept up
     and blue-grey for noble fir, all round for spruce), with buds at the end. Shoots fork where
     each year began into sprigs; cedar is flat fronds of scales, pine tassels of long needles in
     fives. Light comes through a needle. `specimens.js` renders them on a grey card.
     The garland is bound as a florist binds one: cut sprigs laid one way along a rope, each over
     the stems of the last, at their real size for a screen 0.36 m wide (the first one's needles
     were a third of that, which is why it read as tinsel). The tree grows a trunk, a whorl of
     boughs for each year, weaker ones between, each bough forking in its own plane, bare near
     the trunk, its tips turned up, so there are tiers, gaps into a dark inside and a trunk.
   - *Looks.* Both come in several, numbered for talking about them; the numbers don't change.
     Garlands: 1 `nordmann`, 2 `noble`, 3 `mixed` are one strand across the top (`garland.js`).
     The user found that odd, so three are dressed and arranged (`arrange.js`, `dress.js`):
     4 `doorway` (down both sides, blue ribbon and a bow), 5 `parted` (full corners, open middle,
     two red bows), **6 `mantel` (one deep bank with cones, berries and a little snow; the one in the app)**.
     Trees: 1 `nordmann`, 2 `noble`, 3 `spruce` are grown like real ones and read as bare and thin.
     The rest are fuller than any that grow (`lush` in `conifer.js`): 4 `storybook`, 5 `grand` (gold
     ribbon, berries), 6 `snowy`, 7 `classic` (a straight cone to a point under the star, warm
     light from inside), **8 `parlour` (the same with red and gold glass and candles; the one in the app)**.
     Each is packed once into `scripts/trim/looks/<garland|tree>-<name>.globe`,
     outside the app; `looks/chosen.json` names the two that `trim.globe` carries, and
     `node scripts/trim/looks.js use garland noble` (or `use tree spruce`) swaps one in. A tree's
     file says where its star and hooks are and a dressed garland's how low it reaches, so
     `StoryStage` keeps ornaments clear of it, and no code changes with either.
     `node scripts/trim/looks.js` lists them.
   - *The top of the tree* is the reader's choice (`TreeTop`, `StoryWords.top`): crystal star, gold
     star, starlight, snowflake (what a book starts with) or velvet bow. Hold it, or open Ornaments
     on the tree's page. Gold, starlight and bow are pictures from `toppers.js`, packed by
     `node scripts/trim/looks.js tops <folder>`; the other two are the crystals.
     Their fairy lights are separate pictures, every third bulb in its own colour channel, added
     on top: that's how the tree lights from the bottom up, with the glow on the snow following. The tree's page is one picture of the whole place (fir, snow, far wood,
     dusk), the same after every style: a room fades into it, Winter Hills slides to it. Ornaments
     hang from ends of boughs the script found (`StoryStage.treeHooks`, read from the file).
   - *Ornaments* come in five designs (`ornaments.js`; which one a photo hangs in is
     `book.design(photo)`): a ball of thin blown glass with a heap of cut crystal chips; a ball
     of cut crystal with a flat window on the photo; blown glass with the photo as a gold-rimmed
     medallion hanging inside; a flat frame set with a ring of stones; and a silvered ball with a
     round window. Metal is gold or silver with the style. Each is path-traced twice with a
     plain print where the photo goes, black and pale: the difference is the light that reaches
     the print, so the shader adds the photo times that light to the black-print picture and
     needs no mask. The atlas `ornament` has a row per design: with gold, with silver, and the
     print's light (for cut crystal also the facets' normals). Three things are drawn live from the
     `rooms` table so they change with the room and as the ornament turns: the silvered ball's
     mirror (the bake leaves it out); what cut crystal's facets mirror and let through, the
     colours a little apart; and, in focus, the frame's 31 stones, each facet of a brilliant cut
     mirroring its own piece of the room (`brilliant` in the shader; the baked ones went grey). There is no year tag. The thread ties on where each design's ring
     is (`StoryStage.eye(_:)`). Nothing changes from frame to frame except a slow turn and, every
     13 to 21 seconds for about a second, one glint; what it does is seeded by the photo, not by
     where it hangs.
   - *Out of focus* (`blur`, 0 to 1, in the sprite's `clip.x`): the shader reads the ornament or
     snowflake at 64 places over a disc (0.2 of the radius at 1), each from a coarser level of
     the picture, and adds them as light, so bright points open into discs as through a lens. A
     glint opens into a small disc.
   - *Snowflakes* are four designs of cut stones. The script follows a ray through every pixel
     once (`crystal.js`) and keeps the direction in the room it ends in, which the shader looks
     up. They hang from the garland between the photos and on the tree, turn on their threads,
     and can't be tapped. The tree's crystal star is a fifth design, lit warm.
   - *Each room's light* is a small picture of every direction (`ROOMS` in `crystal.js`: colours,
     a window, lamps). Crystal mirrors and bends it, so it sparkles as it turns and belongs to the
     room; the garland takes the room's colour (`GlobeStyle.trim`).
     The garland's picture is lit the same in every tile, so it repeats without a seam.
   **One camera (built):** the page is a photograph taken 1.42 m from the garland with a 140 mm
   lens at about f/4.8, the screen 0.36 m wide where the garland hangs (`StoryLens`; `LENS` in
   `scripts/trim/room.js`). Everything follows from how far a thing is: its size, how far out of
   focus it is, how fast it passes when the page turns, how near the eye's level it hangs.
   - *The room* (`room.js`, `rooms.js` → `Resources/Globes/plates.globe`, 0.65 MB, `GlobeRoom`):
     one modelled room, 8.5 m deep, dressed per style (Gilt, Fireside, Palace, Porcelain; Winter
     Hills keeps its drawn sky): bookcase, window with a string of lights, fireplace with a
     mirror and candles, door, and nearer by a lit tree, an armchair with a lamp, a side table.
     It's path-traced through the book's lens, so it's truly out of focus, as two flat pictures:
     the far wall, and the nearer things with their cover. A page is 0.41 m of walking, so the
     two pass at different speeds behind the globe. The picture leaves the small lamps out: the
     app draws each of the ~300 as a disc of added light (`globeLamp`), its size from its own
     distance (from 0.030 to 0.044 of the screen's width; a test keeps the largest under 1.9 times the smallest),
     its brightness and colour its own, cut to a lens shape toward the screen's edge, brighter at
     its rim, a few with a bite out. They cluster on the things that carry them. Nothing twinkles.
     The globe's glass still mirrors the old `rooms` table, not this room.
   - *The garland* is lit by a lamp in front, and apart from that picture there's one of the
     room's light from behind catching the needles round its edge, which the shader adds in the
     room's colour (`trim.rim`): the outline melts into the light behind instead of being cut out.
     It hangs across the room and throws no shadow on a wall. A second strand hangs 1.3 times as
     far (`StoryStage.far`): the same picture out of focus by as much as that distance asks
     (`lens()` in `pack.js`), smaller, nearer the eye's level, passing slower. The ornaments
     behind hang from it. The fairy lights are steady.
   - *The film over it all*: the corners fall off and a fine grain lies over globe, garland and
     ornaments alike (`.grade`, the last sprite; `StoryStage.vignette`, `grain`). The grain keeps
     still, as changing grain would be a flicker on things that hang still.
   - *The table*: the oak's boards run away from the reader (across, their grain closed up into
     streaks), and a lifted globe's shadow goes soft with height.
   - *The tree's page*: its far lights are on two strung firs and a lane of lamps, not scattered,
     and the snow falling in front is at its own distances through the same lens. Its lights and
     the star are steady.
   **Looking closer at the tree (built):** on the last page, pinch to zoom up to four times, drag
   to move about when zoomed, tap twice to go in on a spot (2.5 times) and again to come back; it
   gives at its limits and a drag carries on a little when let go, as in Photos. At the whole page
   a swipe still turns the page. The state and its arithmetic are `StoryZoom` (tests:
   `StoryZoomTests`); `StoryPlayer` holds one, hands it the gestures, and passes the page's
   sprites through `StoryZoom.apply`, which moves every sprite but the sky and the lens's grain
   by the same scale and offset, so ornaments, threads, lights, star and letter stay on the tree.
   The garland fades as you go in. So it stays sharp, the tree's file has a second picture of the
   tree alone at 3840 x 5120 (`sceneDetail`, 1.8 MB), which fades in over the page's own from
   1.1 times; it's read when zooming starts and let go on leaving the page (about 105 MB of
   texture while it's there). Only the looks rendered with `detail` have one (Nordmann, noble and
   parlour; the others go soft when zoomed). To make one, about 25 minutes of Cycles:
   `ba --session t script --timeout_ms 3400000 --root scripts/trim --module_paths scripts/trim --params '{"out":"<its renders>","look":"spruce","samples":180,"passes":["detail"]}' scripts/trim/tree.js`,
   then `node scripts/trim/looks.js pack tree spruce <its renders>` and `use tree spruce`. Leaving the page goes back to the whole of it. VoiceOver has a
   zoom action; with Reduce Motion it moves at once. The film is drawn without it.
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

## To do

- **The book goes back into its globe softly** (asked for 2026-12-21, put off): closing shrinks the
  page as a hard-edged rectangle, which is all iOS's zoom can do. Wanted: a round opening with a
  fading edge closing in on the globe, ending in its outline. Begun on the local branch
  `story-passage` (`StoryPassage.swift`, not on GitHub), written but never built.

## Before it ships to testers

Update the privacy policy and App Store privacy answers for photo access, and take the Debug
check off the Settings row.
