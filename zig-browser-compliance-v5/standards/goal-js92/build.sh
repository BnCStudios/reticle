#!/usr/bin/env bash
set -euo pipefail
ROOT=$(realpath "${1:?workspace}")
cd "$(dirname "$0")"
Z="$ROOT/zig-build-toolchain-0.17.1/zig-x86_64-linux-0.17.1/zig"
export ZIG_GLOBAL_CACHE_DIR="$PWD/zglobal"
for lane in baseline candidate; do
 "$Z" build-exe -fno-llvm -fno-lld -fstrip -O ReleaseSafe --cache-dir "$PWD/zharness" --dep vm -Mroot=harness.zig -Mvm="$lane/src/vm.zig" -femit-bin="$lane/test262"
done
