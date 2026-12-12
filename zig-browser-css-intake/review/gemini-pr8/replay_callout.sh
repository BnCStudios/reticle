#!/usr/bin/env bash
set -euo pipefail
fixture="$(realpath "$1")"
zig="$(realpath "$2")"
here="$(cd "$(dirname "$0")" && pwd)"
intake="$(cd "$here/../.." && pwd)"
root="$(dirname "$intake")"
workspace="$(mktemp -d)"
trap 'rm -rf -- "$workspace"' EXIT
cp "$here/callout_archive_test.zig" "$workspace/"
cp "$intake/src/callout_card.zig" "$workspace/"
cp "$fixture" "$workspace/frozen-tailwind.html"
"$zig" test -O ReleaseSafe -fno-llvm -fno-lld -fstrip --cache-dir "$workspace/cache" \
  --dep dom -Mroot="$workspace/callout_archive_test.zig" -Mdom="$root/zig-headless/src/dom.zig"
