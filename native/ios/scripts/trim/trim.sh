#!/bin/zsh
# Makes Resources/Globes/trim.globe again: the storybook's garland, the tree's page, the ornament and
# the crystal; theatre.globe: the firs and the lamp that stand inside a snow globe; and
# plates.globe: the room behind the globe, out of focus, for each style that stands in one.
#   scripts/trim/trim.sh [folder for the renders, kept so a part can be done again]
# Needs Baku (`ba`, which drives Blender), node and ffmpeg. A few hours on an M1 Max,
# nearly all of it Cycles. The pictures are Blender's; nothing here is downloaded.
#   conifer.js  the plants: needles, shoots, sprigs, fronds, cones, a whole tree (used by the next two)
#   garland.js  the garland and its fairy lights, in one of its looks (Blender)
#   tree.js     the tree in the snow, its lights and star, in one of its looks; writes
#               looks/tree-<look>.json; `detail` renders the tree much finer, for zooming in (Blender)
#   arrange.js  the dressed garlands: doorway, parted, mantel; dress.js: their ribbon, bows and gilt (Blender)
#   toppers.js  what else can stand at the top of the tree: gold star, starlight, bow (Blender)
#   looks.js    packs a look into looks/<garland|tree>-<name>.globe and puts the chosen ones
#               (looks/chosen.json) into trim.globe: `node looks.js use garland noble` switches
#   specimens.js a sheet of the plants on a grey card, to judge them by
#   ornaments.js the five ornaments a photo hangs in, with gold metal and with silver; writes ornaments.json (Blender)
#   theatre.js  the globe's snowy firs, Christmas tree and lamp; writes theatre.json (Blender)
#   crystal.js  the crystal snowflakes and the star, traced (node); preview.js shows them
#   pack.js     everything else into trim.globe, then the chosen looks
#   room.js     the room, dressed for a style, through the book's lens: a far plate, a nearer one
#               and its lamps, which the app draws as discs; writes room-<style>.json (Blender)
#   rooms.js    the rooms into plates.globe; `--preview` draws one as the app will
set -eo pipefail
here=${0:A:h}; out=${1:-${TMPDIR:-/tmp}/story-trim}
mkdir -p $out/o $out/i $out/r
# Every look of the garland and of the tree; only the chosen tree gets the fine picture (it's 20 minutes more).
tree=$(node -e "console.log(require('$here/looks/chosen.json').tree)")
for look in nordmann noble mixed; do
  mkdir -p $out/g-$look
  ba --session trim-garland script --timeout_ms 1800000 --root $here --module_paths $here --params "{\"out\":\"$out/g-$look\",\"look\":\"$look\",\"samples\":160}" $here/garland.js > $out/g-$look/run.log
  ba --session trim-garland session.shutdown > /dev/null
  node $here/looks.js pack garland $look $out/g-$look
done
for look in doorway parted mantel; do
  mkdir -p $out/g-$look
  ba --session trim-garland script --timeout_ms 1800000 --root $here --module_paths $here --params "{\"out\":\"$out/g-$look\",\"look\":\"$look\",\"samples\":160}" $here/arrange.js > $out/g-$look/run.log
  ba --session trim-garland session.shutdown > /dev/null
  node $here/looks.js pack garland $look $out/g-$look
done
for look in nordmann noble spruce storybook snowy grand classic parlour; do
  mkdir -p $out/t-$look; passes='["base","a","b","c","star"]'; [[ $look == $tree ]] && passes='["base","a","b","c","star","detail"]'
  ba --session trim-tree script --timeout_ms 7200000 --root $here --module_paths $here --params "{\"out\":\"$out/t-$look\",\"look\":\"$look\",\"samples\":200,\"passes\":$passes}" $here/tree.js > $out/t-$look/run.log
  ba --session trim-tree session.shutdown > /dev/null
  node $here/looks.js pack tree $look $out/t-$look
done
ba --session trim-ornament script --timeout_ms 1800000 --root $here --module_paths $here --params "{\"out\":\"$out/o\",\"samples\":256}" $here/ornaments.js > $out/o/run.log
ba --session trim-ornament session.shutdown > /dev/null
ba --session trim-theatre script --timeout_ms 1800000 --root $here --module_paths $here --params "{\"out\":\"$out/i\",\"samples\":192}" $here/theatre.js > $out/i/run.log
ba --session trim-theatre session.shutdown > /dev/null
node $here/pack.js $out
mkdir -p $out/top
ba --session trim-top script --timeout_ms 1800000 --root $here --module_paths $here --params "{\"out\":\"$out/top\"}" $here/toppers.js > $out/top/run.log
ba --session trim-top session.shutdown > /dev/null
node $here/looks.js tops $out/top
for style in ormolu hearth palace delft; do
  ba --session trim-room script --timeout_ms 3000000 --root $here --module_paths $here --params "{\"out\":\"$out/r\",\"style\":\"$style\",\"samples\":256,\"percentage\":100}" $here/room.js > $out/r/run-$style.log
  ba --session trim-room session.shutdown > /dev/null
done
node $here/rooms.js $out
