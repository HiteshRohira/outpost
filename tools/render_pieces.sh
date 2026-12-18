#!/bin/zsh
# Rasterize a 12-piece SVG set into the app's asset catalog.
# Usage: tools/render_pieces.sh <svg-dir>
set -euo pipefail
src=${1:?svg dir}
dst="$(dirname $0)/../Outpost/Resources/Assets.xcassets/Pieces"
mkdir -p "$dst"
echo '{"info":{"author":"xcode","version":1},"properties":{"provides-namespace":false}}' > "$dst/Contents.json"
for p in wK wQ wR wB wN wP bK bQ bR bB bN bP; do
  set_dir="$dst/$p.imageset"; mkdir -p "$set_dir"
  rsvg-convert -w 384 -h 384 -b none "$src/$p.svg" -o "$set_dir/$p.png"
  cat > "$set_dir/Contents.json" <<JSON
{"images":[{"filename":"$p.png","idiom":"universal"}],"info":{"author":"xcode","version":1}}
JSON
done
echo "rendered $(ls $dst | grep -c imageset) pieces into $dst"
