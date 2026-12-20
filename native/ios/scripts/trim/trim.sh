#!/bin/zsh
# Makes Resources/Globes/trim.globe again: the storybook's garland, the tree's page and the crystal.
#   scripts/trim/trim.sh [folder for the renders, kept so a part can be done again]
# Needs Baku (`ba`, which drives Blender), node and ffmpeg. About fifteen minutes on an M1 Max,
# nearly all of it Cycles. The pictures are Blender's; nothing here is downloaded.
#   garland.js  the fir garland and its fairy lights (Blender)
#   tree.js     the tree in the snow, its lights and star; writes tree.json (Blender)
#   crystal.js  the crystal ball and snowflakes, traced (node); preview.js shows them
#   pack.js     everything into one file, and prints the numbers StoryStage keeps
set -eo pipefail
here=${0:A:h}; out=${1:-${TMPDIR:-/tmp}/story-trim}
mkdir -p $out/g $out/t
ba --session trim-garland script --timeout_ms 1800000 --root $here --module_paths $here --params "{\"out\":\"$out/g\",\"samples\":160}" $here/garland.js > $out/g/run.log
ba --session trim-garland session.shutdown > /dev/null
ba --session trim-tree script --timeout_ms 3600000 --root $here --module_paths $here --params "{\"out\":\"$out/t\",\"samples\":200}" $here/tree.js > $out/t/run.log
ba --session trim-tree session.shutdown > /dev/null
node $here/pack.js $out
echo "If the tree moved, copy the star and hooks printed above into StoryStage (scene, treeHooks)."
