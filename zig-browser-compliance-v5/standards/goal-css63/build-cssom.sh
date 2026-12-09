#!/usr/bin/env bash
set -euo pipefail
[[ $# = 3 ]] || { echo "usage: $0 WORKSPACE CANDIDATE OUT" >&2; exit 2; }
W="$(realpath "$1")"; R="$(realpath "$2")"; O="$(realpath -m "$3")"
Z="$W/zig-build-toolchain-0.17.1/zig-x86_64-linux-0.17.1/zig"
export ZIG_GLOBAL_CACHE_DIR="${ZIG_GLOBAL_CACHE_DIR:-$W/zig-build-toolchain-0.17.1/global}"
S="$R/zig-browser-style/src"
mkdir -p "$O/cache"
exec 3>&1
for kind in specified computed color; do
  case "$kind" in
    specified) args=(--dep cascade "-Mroot=$S/cssom_probe.zig" "-Mcascade=$S/cascade.zig");;
    computed) args=("-Mroot=$S/cssom_computed_probe.zig");;
    color) args=("-Mroot=$S/color_cssom_cli.zig");;
  esac
  "$Z" build-exe -fno-llvm -fno-lld -OReleaseSafe --cache-dir "$O/cache" "${args[@]}" "-femit-bin=$O/$kind"
done
sha256sum "$O"/{specified,computed,color}
