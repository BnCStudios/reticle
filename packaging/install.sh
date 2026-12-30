#!/bin/sh
# Installs the program reticle on Linux and macOS. `sh install.sh --help` shows the options.
set -eu

releases=https://github.com/William-BnCRocks/reticle/releases

usage() {
    cat <<'END'
Usage: install.sh [--version VERSION] [--dir DIR] [--from URL]

  --version VERSION  the release to install, such as 0.1.0 (default: the latest)
  --dir DIR          the folder for the program (default: ~/.local/bin)
  --from URL         a folder on a server with SHA256SUMS and the archives of a release (default: GitHub)

It compares the SHA-256 of the archive with SHA256SUMS before it unpacks anything, writes only to DIR and
never uses sudo.
END
}

fail() {
    printf 'reticle: %s\n' "$@" >&2
    exit 1
}

has() {
    command -v "$1" >/dev/null 2>&1
}

# download URL FILE: sets `status` to the number the server answered, or to 000 without an answer.
download() {
    if has curl; then
        status=$(curl -sSL --proto "$protocols" --proto-redir "$protocols" --connect-timeout 30 \
            --speed-limit 1 --speed-time 60 -o "$2" -w '%{http_code}' "$1" 2>"$temp/notes") || status=000
    elif has wget; then
        case $(LC_ALL=C wget --help 2>&1) in
            *--max-redirect*) ;;
            *) fail "wget cannot restrict redirects safely. Install curl or GNU wget with --max-redirect support." ;;
        esac
        # wget's --https-only applies to recursive retrieval. Inspect each
        # redirect before following it, including redirects from a local mirror.
        url=$1
        redirects=0
        while :; do
            code=0
            LC_ALL=C wget --max-redirect=0 -S -T 60 -O "$2" "$url" 2>"$temp/notes" </dev/null || code=$?
            status=$(sed -n 's/.*HTTP\/[0-9.]* \([0-9][0-9][0-9]\).*/\1/p' "$temp/notes" | tail -n 1)
            case $status in
                301|302|303|307|308)
                    [ "$redirects" -lt 10 ] || fail "too many redirects for $1"
                    redirects=$((redirects + 1))
                    location=$(awk 'tolower($1) == "location:" { print $2 }' "$temp/notes" | tail -n 1)
                    case $location in
                        https://*) url=$location ;;
                        //*) url=${url%%:*}:$location ;;
                        /*) host=${url#*://}; url=${url%%:*}://${host%%/*}$location ;;
                        ''|*:*) fail "refusing redirect without an https address for $1" ;;
                        *) url=${url%/*}/$location ;;
                    esac
                    case $url in
                        https://*) ;;
                        *) fail "refusing redirect without an https address for $1" ;;
                    esac
                    ;;
                *)
                    # An answer that broke off is none.
                    case $code:$status in
                        0:* | *:[45]??) ;;
                        *) status=000 ;;
                    esac
                    break
                    ;;
            esac
        done
    else
        fail "this needs curl or wget, and neither is installed"
    fi
}

# fetch URL FILE: the same, but ends the program unless it got the file.
fetch() {
    download "$1" "$2"
    case $status in
        200) ;;
        404) fail "there is no $1 (404)" \
            "Either there is no such release, or the repository is private, which GitHub answers in the same way." \
            "To build the program from its source instead, see the README of the repository." ;;
        000) fail "cannot download $1" "$(tail -n 1 "$temp/notes")" ;;
        *) fail "the server answered $status for $1" ;;
    esac
}

sha256() {
    if has sha256sum; then
        sum=$(sha256sum <"$1")
    elif has shasum; then
        sum=$(shasum -a 256 <"$1")
    elif has openssl; then
        sum=$(openssl dgst -sha256 -r <"$1")
    else
        fail "this needs sha256sum, shasum or openssl to check the download, and none is installed"
    fi
    echo "${sum%% *}"
}

platform() {
    os=$(uname -s)
    cpu=$(uname -m)
    case $os in
        Linux) os=linux ;;
        Darwin)
            os=macos
            # A shell under Rosetta says x86_64 on an ARM machine.
            [ "$(sysctl -n sysctl.proc_translated 2>/dev/null || :)" != 1 ] || cpu=arm64
            ;;
        MINGW* | MSYS* | CYGWIN*) fail "on Windows, use install.ps1 in PowerShell" ;;
        *) fail "there is no program for $os; it has to be built from source" ;;
    esac
    case $cpu in
        x86_64 | amd64) cpu=x86_64 ;;
        aarch64 | arm64) cpu=aarch64 ;;
        *) fail "there is no program for $cpu; it has to be built from source" ;;
    esac
    echo "$cpu-$os"
}

main() {
    version='' dir='' from=''
    while [ $# -gt 0 ]; do
        case $1 in
            -h | --help)
                usage
                exit 0
                ;;
            --version | --dir | --from)
                [ $# -ge 2 ] && [ -n "$2" ] || fail "$1 needs a value"
                case $1 in
                    --version) version=${2#v} ;;
                    --dir) dir=$2 ;;
                    --from) from=${2%/} ;;
                esac
                shift 2
                ;;
            *) fail "unknown option: $1" "See --help." ;;
        esac
    done
    case $version in
        *[!0-9A-Za-z.+-]*) fail "not a version: $version" ;;
    esac
    [ -n "$dir" ] || dir=${HOME:?"is not set; use --dir"}/.local/bin
    protocols='=https'
    host=${from#*://}
    case ${host%%[/?#\\]*} in *@*) fail "--from must not have a user name: $from" ;; esac
    case $from in
        '' | https://*) ;;
        http://127.0.0.1[:/]* | http://localhost[:/]*) protocols='=http,https' ;;
        *) fail "--from needs an https address: $from" ;;
    esac
    target=$(platform)

    mkdir -p "$dir" 2>/dev/null || fail "cannot make $dir" "Choose another folder with --dir."
    dir=$(CDPATH='' cd -- "$dir" && pwd)
    [ ! -d "$dir/reticle" ] || fail "$dir/reticle is a folder" "Choose another folder with --dir."
    # In the same folder, so that the program appears there whole or not at all.
    temp=$(mktemp -d "$dir/.reticle-install.XXXXXX" 2>/dev/null) || fail "cannot write to $dir" "Choose another folder with --dir."
    trap 'rm -rf "$temp"' EXIT
    trap 'exit 1' HUP INT TERM

    if [ -n "$from" ]; then
        sums=$from
    elif [ -n "$version" ]; then
        sums=$releases/download/v$version
    else
        sums=$releases/latest/download
    fi
    fetch "$sums/SHA256SUMS" "$temp/SHA256SUMS"
    # The only archive for this computer, and its version unless one was asked for.
    line=$(awk -v wanted="$version" -v end="-$target.tar.gz" '
        index($2, "reticle-") == 1 && length($2) > 8 + length(end) && substr($2, length($2) - length(end) + 1) == end {
            version = substr($2, 9, length($2) - 8 - length(end))
            if (wanted == "" || version == wanted) { count++; line = $1 " " version }
        }
        END { if (count == 1) print line }' "$temp/SHA256SUMS")
    [ -n "$line" ] || fail "$sums/SHA256SUMS names no archive of ${version:-one version} for $target"
    wanted=${line%% *}
    version=${line#* }
    case $version in
        *[!0-9A-Za-z.+-]*) fail "$sums/SHA256SUMS is damaged" ;;
    esac
    archive=reticle-$version-$target.tar.gz
    # Not `latest` any more, which may be another release by now.
    [ -n "$from" ] || sums=$releases/download/v$version

    echo "Downloading reticle $version for $target"
    fetch "$sums/$archive" "$temp/archive"
    found=$(sha256 "$temp/archive")
    [ "${#found}" = 64 ] && [ "$found" = "$wanted" ] || fail "the SHA-256 of $archive is wrong; nothing was installed" \
        "wanted: $wanted" "found:  $found"

    tar -xzf "$temp/archive" -C "$temp" reticle || fail "cannot unpack $archive"
    [ -f "$temp/reticle" ] && [ ! -L "$temp/reticle" ] || fail "$archive holds no program"
    chmod 755 "$temp/reticle"
    "$temp/reticle" version </dev/null >/dev/null || fail "the program does not run on this computer; nothing was installed"
    mv -f "$temp/reticle" "$dir/reticle"

    echo "Installed $dir/reticle"
    case :${PATH:-}: in
        *":$dir:"*) ;;
        *) echo "This folder is not in PATH. To add it, put this into the profile of your shell: export PATH=\"$dir:\$PATH\"" ;;
    esac
    echo "Try: reticle markdown https://example.org/"
}

# On the last line, so that half a script does nothing.
main "$@"
