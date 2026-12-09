#!/bin/sh
# Optional: Git-based seeding when Zig's own network transport is unavailable.
set -eu
cd "$(dirname "$0")/.."
zig=${ZIG:-zig}
temp=$(mktemp -d)
trap 'rm -rf "$temp"' EXIT HUP INT TERM
awk -F '"' '/\.url = "git\+https:/ { ref=$2 } /\.hash = "/ && ref != "" { print ref, $2; ref="" }' build.zig.zon > "$temp/pins"
[ "$(wc -l < "$temp/pins")" -eq 3 ]
while IFS=' ' read -r reference expected; do
    case "$reference" in
        git+https://github.com/William-BnCRocks/burin\#*|git+https://github.com/William-BnCRocks/sluice\#*|git+https://github.com/William-BnCRocks/sinebar\#*) ;;
        *) printf '%s\n' 'Unexpected dependency origin' >&2; exit 1 ;;
    esac
    url=${reference#git+}
    commit=${url##*#}
    url=${url%#*}
    case "$commit" in
        ''|*[!0-9a-f]*) printf '%s\n' 'Dependency must be a commit pin' >&2; exit 1 ;;
    esac
    [ "${#commit}" -eq 40 ]
    checkout="$temp/${url##*/}"
    git -C "$temp" init -q "${url##*/}"
    GIT_TERMINAL_PROMPT=0 git -C "$checkout" fetch -q --depth=1 "$url" "$commit"
    git -C "$checkout" checkout -q --detach FETCH_HEAD
    [ "$(git -C "$checkout" rev-parse HEAD)" = "$commit" ]
    actual=$("$zig" fetch "$checkout")
    if [ "$actual" != "$expected" ]; then
        printf '%s\n' "Hash mismatch for $url at $commit" >&2
        exit 1
    fi
    printf '%s\n' "Verified and cached ${url##*/} $commit"
done < "$temp/pins"
