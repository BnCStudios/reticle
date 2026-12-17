#!/bin/sh
set -eu
here=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
zig=${ZIG:-zig}
(cd "$here/../zig-browser-live-form" && "$zig" build cli -j2 --prefix "$here/out" --cache-dir "$here/.zig-cache")
cd "$here"
python3 -B -m unittest -v test_capability
"$zig" build audit --summary all
