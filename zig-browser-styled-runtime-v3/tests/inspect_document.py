"""Exercise the installed CLI on unchanged scripted WPT source and authored holds."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import sys

sys.path.insert(0, str(Path(__file__).resolve().parents[2] / "zig-browser-compliance-v5/standards"))
from run_wpt_tree import expected_tree, normalize
from wide_html import split_fixture_fields

FILES = {
    "scripted_adoption01.dat": ("1203be63238a6effc9cc47e3c9b1fa9a0c7e0126a2f78916514afed2d46f42d8", "inline-dom", 1),
    "scripted_ark.dat": ("93365261fd9ea7dd9242613b57c23dba94e66bfd837a5d928f725bed81012dd0", "inline-dom", 1),
    "scripted_foster01.dat": ("4bc2c004bfd5efe3ca1b49f3b03de0b31d69347440c97ee1ed83b34ee16ad158", "inline-dom", 2),
    "scripted_webkit01.dat": ("9d84f68ffd6e8b7b3924c9211280a70a888576b49074654cc9708236834afc58", "inline-writes", 2),
}


def sha(data):
    return hashlib.sha256(data).hexdigest()


def invoke(exe, source, profile):
    return subprocess.run([exe, "inspect-document", profile], input=source, capture_output=True, timeout=10)


def inspect(exe, source, profile):
    response = invoke(exe, source, profile)
    assert response.returncode == 0 and response.stderr == b"", response.stderr
    result = json.loads(response.stdout)
    assert result["schema"] == "zig-document/1"
    assert result["capability"] == profile and result["source_sha256"] == sha(source)
    return result["observation"]


def project(obs):
    result = []
    mapped = {}
    for index, row in enumerate(obs["rows"]):
        if row["kind"] not in ("element", "text"):
            continue
        parent = row["parent"]
        mapped[index] = len(result)
        result.append({**row, "parent": mapped[parent] if parent is not None else None})
    return normalize(result)


def originals(exe, root):
    passed = {}
    resources = root / "html/syntax/parsing/resources"
    for file, (digest, profile, fixture_count) in FILES.items():
        content = (resources / file).read_bytes()
        assert sha(content) == digest, f"Wrong WPT fixture {file}"
        cases = list(split_fixture_fields(content))
        assert len(cases) == fixture_count
        for i, fields in enumerate(cases, 1):
            ident = f"{file}:{i:04d}"
            source = fields["data"].removesuffix(b"\n")
            assert "script-on" in fields, ident
            expected = expected_tree(fields["document"].decode().split("\n"))
            active = project(inspect(exe, source, profile))
            inert = project(inspect(exe, source, "inert"))
            assert active == expected and active != inert, (ident, active, expected)
            passed[ident] = {"profile": profile, "source_sha256": sha(source),
                             "tree_sha256": sha(json.dumps(active, ensure_ascii=True, separators=(",", ":")).encode())}
    return passed


def controls(exe):
    source = b'<!doctype html><p id=a>x<script>document.querySelector("p").id="first";document.querySelector("p").setAttribute("data-new","now")</script></p>'
    active = inspect(exe, source, "inline-dom")
    inert = inspect(exe, source, "inert")
    assert active["mode"] == inert["mode"] == "standards"
    first = next(row["attributes"] for row in active["rows"] if row["value"] == "p")
    old = next(row["attributes"] for row in inert["rows"] if row["value"] == "p")
    assert first[0]["name_span"] == old[0]["name_span"]
    assert first[0]["value"] == "first" and first[0]["value_span"] is None
    assert old[0]["value"] == "a" and old[0]["value_span"] is not None
    assert first[1]["name"] == "data-new" and first[1]["value_span"] is None
    assert first[1]["name_span"] == {"start": 0, "end": 0}

    # Genuine data scripts and scripts inside template content must not run.
    inert_data = b'<script type=application/json>{"state":7}</script><template><script>unknownHost()</script></template><p id=a></p>'
    assert inspect(exe, inert_data, "inline-dom") == inspect(exe, inert_data, "inert")

    rejects = {
        "unavailable loader": ("inline-dom", b'<script src="/not-read.js"></script>', "UnsupportedParserScriptAttributes"),
        "unavailable write capability": ("inline-dom", b'<script>document.write("unsupported")</script>', None),
        "write host has no DOM reads": ("inline-writes", b'<script>document.getElementById("i")</script>', None),
        "an earlier mutation never leaks": ("inline-dom", b'<p><script>document.querySelector("p").id="changed";document.querySelector("body > p");</script>', None),
        "an earlier write never leaks": ("inline-writes", b'<p><script>document.write("<div>buffered</div>");document.getElementById("p");</script>', None),
        "second live realm refused": ("inline-dom", b'<p><script>document.querySelector("p").id="changed"</script><script>document.querySelector("p").id="also changed"</script>', "UnsupportedCrossScriptDomRealm"),
        "input budget": ("inert", b"x" * (64 * 1024 + 1), "InputTooLarge"),
        "unknown capability": ("network", b"<p>not read", "InvalidInspectDocumentArguments"),
    }
    holds = {}
    for key, (profile, raw, diagnostic) in rejects.items():
        result = invoke(exe, raw, profile)
        assert result.returncode != 0 and not result.stdout, (key, result)
        if diagnostic is not None:
            assert diagnostic.encode() in result.stderr, (key, result.stderr)
        holds[key] = result.stderr.decode().strip()
    return {"provenance": True, "inert_script_data": True, "holds": holds}


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--native", type=Path, required=True)
    p.add_argument("--wpt", type=Path, required=True)
    p.add_argument("--output", type=Path, required=True)
    args = p.parse_args()
    exe = args.native.resolve(strict=True)
    result = {"scope": "same-input product DOM, no conformance score delta", "originals": originals(exe, args.wpt),
              "controls": controls(exe), "native_sha256": sha(exe.read_bytes())}
    args.output.write_text(json.dumps(result, indent=2) + "\n")
    print(f"{len(result['originals'])} unchanged originals; {len(result['controls']['holds'])} atomic refusals")


if __name__ == "__main__":
    main()
