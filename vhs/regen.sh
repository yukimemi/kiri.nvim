#!/usr/bin/env bash
set -euo pipefail
cd "$(dirname "$0")"
repo="$(cd .. && pwd)"
out="$(mktemp -d)"
trap 'rm -rf "$out"' EXIT
# Always build so changes to the pinned worker/toolchain invalidate the image.
docker build -t kiri-nvim-vhs .
docker run --rm -v "$repo:/repo:ro" -v "$out:/out" \
    -e KIRI_DEMO_MARKER=/out/complete kiri-nvim-vhs /repo/vhs/demo.tape
# VHS can exit successfully after a failed wait; require the real UI checks.
grep -Fx 'demo complete' "$out/complete"
docker run --rm --entrypoint bash -v "$repo:/repo:ro" -v "$out:/out:ro" \
    kiri-nvim-vhs /repo/vhs/verify.sh /out/demo.gif
cp "$out/demo.gif" demo.gif
