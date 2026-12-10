#!/usr/bin/env bash
# The supplied asset directory and decoded files stay outside the repository.
set -euo pipefail
if (($# != 6)); then
    echo "usage: test-capture-registry.sh ZIG STYLE_SOURCE FONTS_JSON SFNT_JSON ASSET_DIR NEW_OUTPUT_DIR" >&2
    exit 2
fi
dir=$(cd -- "$(dirname -- "${BASH_SOURCE[0]}")" && pwd)
zig=$(realpath -- "$1")
style=$(realpath -- "$2")
fonts=$(realpath -- "$3")
decoded=$(realpath -- "$4")
assets=$(realpath -- "$5")
out=$(realpath -m -- "$6")
PYTHONDONTWRITEBYTECODE=1 python3 -B "$dir/generate-inputs.py" --fonts "$fonts" --decoded-index "$decoded" --assets "$assets" --output "$out"
for module in sfnt_metrics sfnt_outline font_weight_match; do
    cp "$style/$module.zig" "$out/"
done
for module in capture_font_registry capture_font_deps registry-tests; do
    cp "$dir/$module.zig" "$out/"
done
mkdir -- "$out/cache" "$out/local-cache"
ZIG_GLOBAL_CACHE_DIR="$out/cache" "$zig" test -fno-llvm -fno-lld -OReleaseSafe --cache-dir "$out/local-cache" \
    --dep font_deps -Mroot="$out/registry-tests.zig" -Mfont_deps="$out/capture_font_deps.zig"
