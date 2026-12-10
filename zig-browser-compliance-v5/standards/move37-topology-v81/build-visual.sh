#!/bin/bash
set -euo pipefail
D="$(cd -- "$(dirname -- "$0")" && pwd)"
Z="$(realpath "$1")"
B="$(realpath "$2")"
ZIG_GLOBAL_CACHE_DIR="$D/global" "$Z" build-exe -O ReleaseSafe -fno-llvm -fno-lld --cache-dir "$D/cache" --dep cascade --dep layout -Mroot="$D/rebind_render.zig" -Mcascade="$B/zig-browser-style/src/cascade.zig" -Mlayout="$B/zig-browser-layout/layout.zig" -femit-bin="$D/rebind-render"
"$D/rebind-render" 2>"$D/native.tsv"
