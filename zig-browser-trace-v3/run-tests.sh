#!/bin/sh
set -eu
here=$(CDPATH='' cd -- "$(dirname -- "$0")" && pwd)
zig=${ZIG:-zig}
(cd "$here/../zig-browser-live-form" && "$zig" build demo -j2 --prefix "$here/out" --cache-dir "$here/.zig-cache")
cd "$here"
node --test trace.test.mjs
