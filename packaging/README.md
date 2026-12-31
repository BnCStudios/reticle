# packaging

How the program `reticle` gets onto a computer.

| File | For |
|---|---|
| `install.sh` | Linux and macOS, x86_64 and aarch64; needs `curl` or `wget` |
| `install.ps1` | Windows 10 version 1803 or later, x86_64 and aarch64 |
| `npm/` | `npx`, with Node 18 or later and no other package |
| `Dockerfile` | an image with the program, fonts and certificates, without a shell and not as root |

<!-- v0.1.0: the release commit removes this paragraph and the one in README.md. -->
**There is no binary release yet.** Until one is published, GitHub answers 404 and the
installers say so. [`reticle-cli`](../reticle-cli/README.md) says how to build the program.

## The installers

Both take the latest release from GitHub, or the one that `--version` (`-Version`) names, and put the program into
`~/.local/bin` or `%LOCALAPPDATA%\Programs\reticle`, or into `--dir` (`-Dir`). They write nowhere else, never ask for
more rights and do not change `PATH`, but say how. `--from` (`-From`) takes another server that has the files of a release.

They compare the SHA-256 of the archive with `SHA256SUMS` before they unpack it. Both files come from the same release,
so that finds a damaged download, not a release that somebody replaced. The npm package has `SHA256SUMS` inside, so it
runs only the programs it was made with. It has no install script: the first run downloads the program into the cache of
the user. `RETICLE_DOWNLOAD_URL` names another server for it.

To upgrade, run the installer again. To remove the program, delete the one file `reticle` or `reticle.exe` from that
folder. `npx` keeps its copies in `~/.cache/reticle` on Linux, `~/Library/Caches/reticle` on macOS and
`%LOCALAPPDATA%\reticle` on Windows.

## Systems

| Archive | Before a release is published |
|---|---|
| `x86_64-linux`, `aarch64-linux` | installed and run on Ubuntu; they need no libraries |
| `aarch64-macos` | installed and run on macOS |
| `x86_64-windows` | installed and run on Windows |
| `x86_64-macos`, `aarch64-windows` | built, but not run |

The macOS programs need macOS 15 or later. No program is signed with a certificate of Apple or Microsoft. A browser
marks what it downloads, and then macOS or Windows may refuse to start it. The installers use `curl`, which does not.

## The image

```sh
docker build -t reticle packaging        # --build-arg VERSION=0.1.0 for one release
docker run --rm --init reticle markdown https://example.org/
docker run --rm --init -i reticle mcp
docker run --rm --init -p 127.0.0.1:9222:9222 reticle serve --host 0.0.0.0
docker run --rm --init reticle screenshot https://example.org/ > page.png
```

It has the Liberation and DejaVu fonts. For other scripts, add `-v /usr/share/fonts:/usr/share/fonts:ro`.

## A release

[`release.yml`](../.github/workflows/release.yml) runs for a tag `v*`. It builds the program for six systems, stops when
the tag is not the version that the program tells, installs it on Linux, macOS and Windows, and only then makes the
release. The package for npm is one of its files; nothing is sent to npm or to a registry of images, and `private` in
`package.json` keeps `npm publish` from doing it by accident.

`zig build test` runs the installers of this system against a server on this machine.
