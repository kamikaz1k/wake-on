#!/bin/zsh
# Makes Resources/Globes/trim.globe again: the storybook's garland, the tree's page, the ornament and
# the crystal; theatre.globe: the firs and the lamp that stand inside a snow globe; and
# plates.globe: the room behind the globe, out of focus, for each style that stands in one.
#   scripts/trim/trim.sh [folder for the renders, kept so a part can be done again]
# Needs Baku (`ba`, which drives Blender), node and ffmpeg. About an hour on an M1 Max,
# nearly all of it Cycles. The pictures are Blender's; nothing here is downloaded.
#   garland.js  the fir garland and its fairy lights (Blender)
#   tree.js     the tree in the snow, its lights and star; writes tree.json (Blender)
#   ornaments.js the five ornaments a photo hangs in, with gold metal and with silver; writes ornaments.json (Blender)
#   theatre.js  the globe's snowy firs, Christmas tree and lamp; writes theatre.json (Blender)
#   crystal.js  the crystal snowflakes and the star, traced (node); preview.js shows them
#   pack.js     everything into one file, and prints the numbers StoryStage keeps
#   room.js     the room, dressed for a style, through the book's lens: a far plate, a nearer one
#               and its lamps, which the app draws as discs; writes room-<style>.json (Blender)
#   rooms.js    the rooms into plates.globe; `--preview` draws one as the app will
set -eo pipefail
here=${0:A:h}; out=${1:-${TMPDIR:-/tmp}/story-trim}
mkdir -p $out/g $out/t $out/o $out/i $out/r
ba --session trim-garland script --timeout_ms 1800000 --root $here --module_paths $here --params "{\"out\":\"$out/g\",\"samples\":160}" $here/garland.js > $out/g/run.log
ba --session trim-garland session.shutdown > /dev/null
ba --session trim-tree script --timeout_ms 3600000 --root $here --module_paths $here --params "{\"out\":\"$out/t\",\"samples\":200}" $here/tree.js > $out/t/run.log
ba --session trim-tree session.shutdown > /dev/null
ba --session trim-ornament script --timeout_ms 1800000 --root $here --module_paths $here --params "{\"out\":\"$out/o\",\"samples\":256}" $here/ornaments.js > $out/o/run.log
ba --session trim-ornament session.shutdown > /dev/null
ba --session trim-theatre script --timeout_ms 1800000 --root $here --module_paths $here --params "{\"out\":\"$out/i\",\"samples\":192}" $here/theatre.js > $out/i/run.log
ba --session trim-theatre session.shutdown > /dev/null
node $here/pack.js $out
for style in ormolu hearth palace delft; do
  ba --session trim-room script --timeout_ms 3000000 --root $here --module_paths $here --params "{\"out\":\"$out/r\",\"style\":\"$style\",\"samples\":256,\"percentage\":100}" $here/room.js > $out/r/run-$style.log
  ba --session trim-room session.shutdown > /dev/null
done
node $here/rooms.js $out
echo "If the tree moved, copy the star and hooks printed above into StoryStage (scene, treeHooks)."
