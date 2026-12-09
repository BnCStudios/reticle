#!/usr/bin/env bash
# Optional Python test tooling; the native computation itself is pure Zig.
set -euo pipefail
if [[ $# != 4 ]]; then
  printf 'Usage: %s REPO_ROOT ZIG_0_17_1 CHROME_HEADLESS_SHELL OUTPUT_DIRECTORY\n' "$0" >&2
  exit 2
fi
root="$(cd "$1" && pwd)"
zig="$(realpath "$2")"
export CHROMIUM_BINARY="$(realpath "$3")"
here="$(cd "$(dirname "$0")" && pwd)"
mkdir -p "$4"
out="$(cd "$4" && pwd)"
work="$(mktemp -d)"
trap 'rm -rf -- "$work"' EXIT
cd "$work"
echo "b14d2dc1fe617d757cbf8048a0060775ab201b7f91cf9b3f102c0aa71af76ac6  $root/zig-browser-layout/layout.zig" | sha256sum -c
echo "70222e09dee80dfb4e2c9919c85770daffc6526f9f59e138532ea93e47dbe1b8  $root/zig-browser-style/src/cascade.zig" | sha256sum -c
mkdir -p zig-browser-layout zig-browser-style/src
cp -L "$root"/zig-browser-layout/*.zig zig-browser-layout/
cp -LR "$root"/zig-browser-style/src/. zig-browser-style/src/
cp -L "$here"/{joined,stage,worklist,container_values}.zig "$here"/{fixture.html,oracle.py,compare.py} .
git apply --check "$here/move37-inline-frontier.patch"
git apply "$here/move37-inline-frontier.patch"
export ZIG_GLOBAL_CACHE_DIR="$work/global-cache"
"$zig" build-exe -fno-llvm -fno-lld -O ReleaseSafe --cache-dir "$work/zig-cache" --dep cascade --dep layout -Mroot="$work/joined.zig" -Mcascade="$work/zig-browser-style/src/cascade.zig" -Mlayout="$work/zig-browser-layout/layout.zig" -femit-bin="$work/joined"
./joined 2>native.tsv
python oracle.py
python compare.py
cmp native.tsv "$here/native.tsv"
cp native.tsv oracle.json joined-proof.json ./*.png "$out/"
