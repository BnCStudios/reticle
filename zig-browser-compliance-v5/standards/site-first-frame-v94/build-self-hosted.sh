#!/bin/bash
set -euo pipefail
workspace="$(realpath "${3:-$PWD}")"
d="$(realpath "${1:?source root}")"
out="$(realpath -m "${2:?binary output}")"
z="$workspace/zig-build-toolchain-0.17.1/zig-x86_64-linux-0.17.1/zig"
mkdir -p "$d/direct-options" "$(dirname "$out")"
export ZIG_GLOBAL_CACHE_DIR="${ZIG_GLOBAL_CACHE_DIR:-/tmp/browser94-regates/zig-global}"
cd "$d/zig-browser-styled-runtime-v3"
s=$(echo zig-pkg/sluice-0.3.0-ZuzMs51sLQAknYNyPCDjT5h8-wASocBR2aWwlb-6GkKd)
b=$(echo zig-pkg/burin-0.1.0-SQgOl5IXPwAJFl9gptP_DSIvB3D6qm1hUIs_OVZfPIu_)
cat >"$d/direct-options/burin.zig" <<'ZIG'
pub const enable_sluice: bool = false;
ZIG
cat >"$d/direct-options/sluice.zig" <<'ZIG'
pub const enable_c_cores: bool = false;
pub const enable_tls: bool = false;
pub const enable_h2: bool = false;
pub const enable_quic: bool = false;
pub const aws_lc_no_getenv: bool = false;
ZIG
"$z" build-exe -fno-llvm -fno-lld -O ReleaseSafe --cache-dir "$d/cache-direct-runtime" \
 --dep transport --dep painter --dep scripted_page --dep stable_page --dep browser_tree -Mroot=src/main.zig \
 --dep client --dep http_wire -Mtransport=../zig-browser-runtime-v3/src/transport.zig \
 --dep layout --dep intake --dep trusted_text --dep burin --dep browser_tree --dep dom --dep cascade -Mpainter=src/frame.zig \
 --dep vm --dep events --dep intake --dep dom --dep layout -Mscripted_page=../zig-browser-js-dom-v4/src/page.zig \
 --dep browser_tree --dep intake --dep painter --dep vm --dep dom --dep cascade --dep layout -Mstable_page=src/stable_page.zig \
 --dep dom -Mbrowser_tree=../zig-browser-html-oracle-v6/src/browser_tree.zig \
 --dep dom --dep cascade --dep layout -Mintake=../zig-browser-css-intake/src/intake.zig \
 -Mvm=../zig-browser-js-core-v4/src/vm.zig -Mevents=../zig-browser-native-events-v4/src/events.zig \
 -Mdom=../zig-headless/src/dom.zig -Mcascade=../zig-browser-style/src/cascade.zig -Mlayout=../zig-browser-layout/layout.zig \
 --dep intake -Mtrusted_text=../zig-browser-style/src/browser_font_backend.zig \
 --dep burin_build_options -Mburin="$b/src/root.zig" -Mburin_build_options="$d/direct-options/burin.zig" \
 --dep core_io --dep tls --dep pki --dep http_wire --dep build_options -Mclient="$s/packages/client/root.zig" \
 --dep core_io --dep tls --dep build_options -Mhttp_wire="$s/packages/http-wire/root.zig" \
 -Mcore_io="$s/packages/core-io/root.zig" --dep core_io --dep build_options -Mtls="$s/packages/tls/root.zig" \
 --dep tls --dep build_options -Mpki="$s/packages/pki/root.zig" -Mbuild_options="$d/direct-options/sluice.zig" \
 "-femit-bin=$out.wip"
mv "$out.wip" "$out"
