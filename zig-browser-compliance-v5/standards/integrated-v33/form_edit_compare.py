#!/usr/bin/env python3
"""Drive the native retained form fill session without touching the live network."""
import argparse
from hashlib import sha256
from pathlib import Path
import json
import resource
import selectors
import subprocess

from value_compare import serve

VALUES = ["café & tea+?", "A  &amp;  Z", ""]


def sha(body):
    return sha256(body).hexdigest()


def exchange(child, command=None):
    if command is not None:
        child.stdin.write(json.dumps(command, ensure_ascii=False).encode() + b"\n")
        child.stdin.flush()
    with selectors.DefaultSelector() as selector:
        selector.register(child.stdout, selectors.EVENT_READ)
        assert selector.select(10), ("unflushed native reply", command)
    data = child.stdout.readline(2_200_000)
    assert data.endswith(b"\n"), ("missing committed native reply", command, data)
    return json.loads(data)


def args(mode, candidate, net, html, css, regular, bold):
    command = [str(candidate), str(net), "--certify-static", "--fixed-first-frame",
               "--standards-body-flow", "--viewport", "420", "260", "--document-path", "/start",
               "--capture-origin", "https://form-reference.invalid", "--capture-sheet", "/theme.css",
               "--font-regular", str(regular), "--font-bold", str(bold),
               "--owned-form-edit" if mode == "edit" else "--owned-form-value", sha(html), "query"]
    return command + [sha(css)] if mode == "edit" else command


def run(a, html, css):
    routes = {"/start": ("text/html", html), "/theme.css": ("text/css", css)}
    source_frames = []
    for literal in ["", *VALUES]:
        with serve(routes) as (net, seen):
            done = subprocess.run(args("preview", a.candidate, net, html, css, a.font_regular, a.font_bold) + [literal],
                                  check=False, capture_output=True, timeout=15)
            assert done.returncode == 0 and seen == [["GET", "/start"], ["GET", "/theme.css"]], (done.returncode, seen, done.stderr)
            source_frames.append(json.loads(done.stdout))
    with serve(routes) as (net, seen):
        command = args("edit", a.candidate, net, html, css, a.font_regular, a.font_bold)
        wrong_css = subprocess.run(command[:-1] + ["00" * 32], capture_output=True, timeout=15)
        assert wrong_css.returncode == 1 and not wrong_css.stdout and b"InvalidOwnedFormStylesheetDigest" in wrong_css.stderr
        assert seen == [["GET", "/start"], ["GET", "/theme.css"]]
        seen.clear()
        rows, errors = [], []
        with subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE) as child:
            state = exchange(child)
            assert (state["revision"], state["field_id"], state["value"], state["path"]) == (1, "query", "", "/start"), state
            assert state["frame"] == source_frames[0] and seen == [["GET", "/start"], ["GET", "/theme.css"]]
            rows.append(state)
            for reject in [
                {"command":"fill", "revision":0, "id":"query", "value":"stale"},
                {"command":"fill", "revision":1, "id":"submit", "value":"wrong owner"},
                {"command":"fill", "revision":1, "id":"query", "value":"x\ny"},
                {"command":"fill", "revision":1, "id":"query", "value":"mmmm"*55},
                {"command":"submit", "revision":1, "id":"query"},
            ]:
                result = exchange(child, reject)
                assert result.get("error") and result["revision"] == 1, (reject, result)
                assert exchange(child, {"command":"current"}) == state
                errors.append(result["error"])
            for i, value in enumerate(VALUES, 1):
                updated = exchange(child, {"command":"fill", "revision":i, "id":"query", "value":value})
                assert (updated["revision"], updated["field_id"], updated["value"], updated["path"]) == (i+1, "query", value, "/start"), updated
                assert updated["frame"] == source_frames[i] and seen == [["GET", "/start"], ["GET", "/theme.css"]]
                assert exchange(child, {"command":"current"}) == updated
                assert updated["frame"]["svg"] != state["frame"]["svg"]
                state = updated
                rows.append(updated)
            assert state["frame"] == rows[0]["frame"]
            child.stdin.close()
            assert child.wait(timeout=8) == 0 and not child.stderr.read(1024)
        return {"requests": seen, "errors": errors, "values": [r["value"] for r in rows],
                "revisions": [r["revision"] for r in rows],
                "svg": [sha(r["frame"]["svg"].encode()) for r in rows]}


def main():
    p = argparse.ArgumentParser(description=__doc__)
    for label in ("candidate", "fixture-dir", "font-regular", "font-bold", "output"):
        p.add_argument("--"+label, type=Path, required=True)
    a = p.parse_args()
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    resource.setrlimit(resource.RLIMIT_STACK, (8388608, 8388608))
    css = (a.fixture_dir/"theme.css").read_bytes()
    assert sha(css) == "785612eb8214e34f5ca89db506a7c4e4e6ebf5f3a1930c80eadc79fe65e57792"
    result = {name: run(a,(a.fixture_dir/(name+".html")).read_bytes(),css) for name in ("named","unnamed")}
    assert result["named"] == result["unnamed"]
    result["scope"] = "One digest-pinned linked form field. Native unfocused fill round trip; never submits."
    result["candidate_sha256"] = sha(a.candidate.read_bytes())
    with a.output.open("x", encoding="utf-8") as out:
        json.dump(result, out, sort_keys=True, indent=2)
        out.write("\n")


if __name__ == "__main__":
    main()
