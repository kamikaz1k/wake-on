#!/bin/zsh
# Ornament designs as stills, to choose from (not used by the app):
#   scripts/trim/options/options.sh <folder>
# Writes <folder>/<n>-<name>/{dark,pale,depth}.png for the six designs in option.js. Needs Baku
# (`ba`). <folder>/photos must hold face.png (face.js makes it), w2.jpg and w0.jpg (any photos).
# About five minutes a design on an M1 Max.
set -eo pipefail
here=${0:A:h}; root=${here:h}; out=$1; mkdir -p $out/photos
[[ -f $out/photos/face.png ]] || { ba --session orn-face script --timeout_ms 600000 --root $root --module_paths $root --params "{\"out\":\"$out/photos/face.png\"}" $here/face.js > /dev/null; ba --session orn-face session.shutdown > /dev/null; }
for o in "1 clear-glass" "2 cut-crystal" "3 medallion" "4 pave-frame" "5 mercury" "6 crystal-disc"; do
  n=${o%% *}; dir=$out/$n-${o#* }; mkdir -p $dir
  ba --session orn-$n script --timeout_ms 3000000 --root $root --module_paths $root --params "{\"option\":$n,\"out\":\"$dir\",\"photos\":\"$out/photos\",\"samples\":256}" $here/option.js > $dir/run.log
  ba --session orn-$n session.shutdown > /dev/null
done
