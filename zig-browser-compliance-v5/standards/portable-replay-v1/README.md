# Portable clean-workspace replay (v1)

Reproduce a small part of the frozen ten-page browser comparison without the original worker, checkout, browser profile, network, or cached site resources. This is a baseline verification tool, not a change to the engine or the release gates.

## Inputs

- Use the original public HTML and linked stylesheet bodies in a private seed directory. Put each exact body at `objects/<SHA-256>`; keep `seed.json` alongside `objects/`. The pinned template is [seed-manifest.json](seed-manifest.json). The replay requires the trusted SHA-256 of that manifest as a separate argument. Fonts work the same way.
- Install pinned Chrome for Testing Headless Shell 158.0.8127.107, the exact Zig snapshot from the manifest, Python with Playwright and Pillow, and Inkscape. Keep the Chromium distribution intact, including its companion files. See [qualification.json](qualification.json) for the validated hashes and tool versions. The pack does not vendor an engine.
- Never recover a missing body by fetching its current URL into the same pin. The file's SHA-256 and length must both match; if the exact body is unavailable, keep that row blocked.

```sh
python -B replay.py \
  --seed /path/to/extracted/seed \
  --manifest-sha dd4e58348c5bc970541feb20ac72a0696ac6d4d5f76c9911bc11f5283c9b0db4 \
  --zig /path/to/zig-styled-browser \
  --chromium /path/to/chrome-headless-shell \
  --out report.json
```

## Reading the result

The seed enumerates all ten original documents, but presently schedules only the exact scripts-off Bootstrap and Three.js profiles. Chromium is normally sandboxed and offline; Zig receives exact bytes from loopback. Bootstrap must produce actual page content. Three.js intentionally produces a flat frame in this limited profile, so it is not site credit. React is an input preflight control: its historical linked CSS is not in the seed and the engine is not launched. An additional Bootstrap HTML-only control proves a distinct normal renderer refusal with no output. Other rows are inventory only, not engine failures.

A corrupt object fails verification before process launch. A missing object is reported separately from an engine refusal, and an ordinary process exit is not proof of meaningful content. Pin, compare, and measure again before expanding the scope. The two initial clean workspaces and an independent operator rerun used fresh working directories on the same cloud host. Their byte-identical reports verify reproducibility for these controls only, not the full original-site or language compliance gates.
