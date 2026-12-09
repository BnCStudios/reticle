#!/usr/bin/env python3
"""Package the synthetic parsed-form demo as one offline HTML file."""
import argparse
import base64
import hashlib
import re
from pathlib import Path

MODULE_ID = "interaction-module"
WASM_ID = "interaction-wasm"
MARKER = f'<script id="{MODULE_ID}" type="module" src="./app.mjs"></script>'
WASM_NAME = "live-form.wasm"


def data_block(identifier: str, content: bytes) -> str:
    encoded = base64.b64encode(content).decode("ascii")
    return f'<script id="{identifier}" type="application/octet-stream">{encoded}</script>'


def package(built: Path) -> str:
    template = (built / "index.html").read_text(encoding="utf-8")
    module = (built / "app.mjs").read_text(encoding="utf-8")
    wasm = (built / WASM_NAME).read_bytes()
    if template.count(MARKER) != 1:
        raise ValueError("expected one interaction module script marker")
    if re.search(r"<\s*/?script\b|<!--", module, re.IGNORECASE):
        raise ValueError("module contains a token unsafe for direct HTML inlining")
    if not wasm.startswith(b"\x00asm\x01\x00\x00\x00"):
        raise ValueError("expected a version-1 WebAssembly module")
    head = re.search(r"<head\s*>", template, re.IGNORECASE)
    if not head:
        raise ValueError("expected a head tag for offline Content Security Policy")
    if re.search(rf"""\bid\s*=\s*["']{WASM_ID}["']""", template, re.IGNORECASE):
        raise ValueError(f"template already has the reserved element {WASM_ID!r}")
    if re.search(r"""http-equiv\s*=\s*["']Content-Security-Policy["']""", template, re.IGNORECASE):
        raise ValueError("template already has a Content Security Policy")

    digest = base64.b64encode(hashlib.sha256(module.encode("utf-8")).digest()).decode("ascii")
    policy = (
        "<meta http-equiv=\"Content-Security-Policy\" content=\"default-src 'none'; "
        f"script-src 'sha256-{digest}' 'wasm-unsafe-eval'; style-src 'unsafe-inline'; "
        "img-src data:; connect-src 'none'; base-uri 'none'; form-action 'none'\">"
    )
    inline = "\n".join([data_block(WASM_ID, wasm),
                         f'<script id="{MODULE_ID}" type="module">{module}</script>'])
    output = template.replace(MARKER, inline, 1)
    return output[:head.end()] + '\n' + policy + '\n<link rel="icon" href="data:,">' + output[head.end():]


def main() -> None:
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("built", type=Path, help=f"directory containing index.html, app.mjs, and {WASM_NAME}")
    cli.add_argument("output", type=Path, help="single HTML artifact to write")
    args = cli.parse_args()
    try:
        result = package(args.built)
        with args.output.open("x", encoding="utf-8", newline="\n") as destination:
            destination.write(result)
    except (OSError, ValueError) as exc:
        cli.exit(1, f"package_demo: {exc}\n")


if __name__ == "__main__":
    main()
