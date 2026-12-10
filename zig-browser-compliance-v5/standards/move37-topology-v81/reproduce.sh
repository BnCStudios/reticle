#!/usr/bin/env bash
set -euo pipefail
if [ "$#" -ne 1 ]; then echo "usage: $0 /path/to/zig-0.17.1"; exit 2; fi
zig="$(realpath "$1")"
cd -- "$(dirname -- "$0")"
scratch="$(mktemp -d)"
trap 'rm -rf -- "$scratch"' EXIT
ZIG_GLOBAL_CACHE_DIR="$scratch/global" "$zig" test -O ReleaseSafe -fno-llvm -fno-lld --cache-dir "$scratch/local" worklist.zig
