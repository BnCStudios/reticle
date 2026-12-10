#!/bin/bash
set -euo pipefail
D="$(cd -- "$(dirname -- "$0")" && pwd)"
Z="$(realpath "$1")"
out="$(realpath -m "$2")"
mkdir -p "$out"
ZIG_GLOBAL_CACHE_DIR="$out/global" "$Z" build-exe -O ReleaseSafe -fno-llvm -fno-lld --cache-dir "$out/cache" --dep worklist -Mroot="$D/fractional_render.zig" -Mworklist="$D/../move37-topology-v81/worklist.zig" -femit-bin="$out/fractional-render"
"$out/fractional-render" 2>"$out/native.tsv"
