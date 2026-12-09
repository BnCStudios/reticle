#!/usr/bin/env bash
# Build the same stock-fixture observation adapter against any detached checkout.
set -euo pipefail
if [ "$#" -ne 2 ]; then echo "usage: $0 CHECKOUT OUTPUT" >&2; exit 1; fi
here="$(dirname -- "$(realpath "$0")")"
checkout="$(realpath "$1")"
output="$(realpath -m "$2")"
root="$PWD"
ZIG="${ZIG:-$root/zig-build-toolchain-0.17.1/zig-x86_64-linux-0.17.1/zig}"
export ZIG_GLOBAL_CACHE_DIR="${ZIG_GLOBAL_CACHE_DIR:-$root/zig-build-toolchain-0.17.1/global}"
"${ZIG}" build-exe -fno-llvm -fno-lld -OReleaseSafe --cache-dir "${ZIG_LOCAL_CACHE_DIR:-/tmp/zig-v53-units/probes}" \
    --dep intake --dep layout --dep dom "-Mroot=$here/probe.zig" \
    --dep layout --dep dom --dep cascade "-Mintake=$checkout/zig-browser-css-intake/src/intake.zig" \
    "-Mlayout=$checkout/zig-browser-layout/layout.zig" \
    "-Mdom=$checkout/zig-headless/src/dom.zig" \
    "-Mcascade=$checkout/zig-browser-style/src/cascade.zig" \
    "-femit-bin=$output"
