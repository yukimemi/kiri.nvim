#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")/.."
gif="${1:-vhs/demo.gif}"
test -s "$gif"
case "$(head -c 6 "$gif")" in
    GIF87a|GIF89a) ;;
    *) echo 'Invalid GIF header' >&2; exit 1 ;;
esac
# Decode every frame and reject recordings with only repeated still images.
distinct=$(ffmpeg -v error -xerror -i "$gif" -f framemd5 - | awk -F, '/^[0-9]+,/ { if (!seen[$NF]++) count++ } END { print count+0 }')
size=$(ffprobe -v error -select_streams v:0 -show_entries stream=width,height -of csv=p=0:s=x "$gif" | tr -d '\r')
frames=$(ffprobe -v error -count_frames -select_streams v:0 -show_entries stream=nb_read_frames -of csv=p=0 "$gif" | tr -d '\r')
if [[ "$size" != 1100x640 || ! "$frames" =~ ^[0-9]+$ || "$frames" -le 10 || "$distinct" -le 10 ]]; then
    printf 'Unexpected GIF: %s, %s frames (%s distinct)\n' "$size" "$frames" "$distinct" >&2
    exit 1
fi
grep -Fx '![kiri.nvim demo](vhs/demo.gif)' README.md
printf 'Verified %s: %s, %s frames (%s distinct)\n' "$gif" "$size" "$frames" "$distinct"
