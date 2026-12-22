#!/bin/bash
# Downloads the first part of one month of Lichess rated games (CC0).
#   tools/openings/download.sh 2026-11 [megabytes=1000] [folder]
# Works in 50 MB pieces and picks up where it left off. A cut-off .zst file is
# fine: the counter reads everything up to the cut.
set -euo pipefail
month="$1"; mb="${2:-1000}"
dir="${3:-$HOME/projects/chess-app-data/lichess/games}"
url="https://database.lichess.org/standard/lichess_db_standard_rated_${month}.pgn.zst"
out="$dir/$month.pgn.zst"; piece="$out.piece"
mkdir -p "$dir"; touch "$out"
size=$(curl -sSfI "$url" | awk 'tolower($1) == "content-length:" { print $2 + 0 }')
target=$((mb * 1000000)); step=50000000; failed=0
[ -n "$size" ] && [ "$target" -gt "$size" ] && target="$size"  # early months are smaller than that
while :; do
  have=$(/usr/bin/stat -f %z "$out"); [ "$have" -ge "$target" ] && break
  end=$((have + step - 1)); [ "$end" -ge "$target" ] && end=$((target - 1))
  if curl -sSf --retry 5 --retry-delay 5 --speed-limit 1000 --speed-time 60 \
       -r "$have-$end" -o "$piece" "$url" \
     && [ "$(/usr/bin/stat -f %z "$piece")" -eq $((end - have + 1)) ]; then
    cat "$piece" >> "$out"; failed=0; echo "$month $((end / 1000000)) MB"
  else
    failed=$((failed + 1))
    [ "$failed" -ge 5 ] && { echo "$month: giving up; run this again to continue" >&2; exit 1; }
    echo "$month: piece failed, trying again"; sleep 5
  fi
done
rm -f "$piece"; echo "$month done"
