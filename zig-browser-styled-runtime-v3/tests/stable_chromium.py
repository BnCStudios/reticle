"""Compare one real HTML/CSS/JS flow with pinned Chromium; no external pages."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
import sys
from tempfile import TemporaryDirectory
import xml.etree.ElementTree as ET

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE.parent.parent / "zig-browser-compliance-v5"))
from chromium_gate import chromium_identity
from chrome_output import parse_pre

SOURCE = (HERE / "fixtures/stable_flow.html").read_bytes()
KEYS = ("open", "finish", "replace")
NAMESPACE = "{http://www.w3.org/2000/svg}"
BROWSER = """
<pre id="result" hidden></pre><script>
const get = id => document.getElementById(id);
const dom = {
    setHidden(id, hidden) { get(id).hidden = hidden; },
    setText(id, text) { get(id).textContent = text; },
    replaceButton(id) { const node = get(id); node.replaceWith(node.cloneNode(true)); bind(get(id)); }
};
function bind(node) {
    const handler = new Function("dom", node.getAttribute("data-on-click"));
    node.addEventListener("click", () => handler(dom));
}
const ids = ["open", "finish", "replace"], witnesses = new WeakMap();
let next = 1;
const identity = element => {
    if (!witnesses.has(element)) witnesses.set(element, next++);
    return witnesses.get(element);
};
ids.forEach(id => bind(get(id)));
const rect = node => {
    const {x,y,width,height} = node.getBoundingClientRect(); return {x,y,width,height};
};
function observe() {
    const panel = get("panel");
    return {
        actions: ids.map(id => {
            const node = get(id), geometry = rect(node);
            return {label:node.textContent, rect:geometry, witness:identity(node),
                hit:document.elementFromPoint(geometry.x+1,geometry.y+1) === node,
                color:getComputedStyle(node).backgroundColor};
        }),
        panel: getComputedStyle(panel).display === "none" ? null :
            {rect:rect(panel), color:getComputedStyle(panel).backgroundColor},
        implied_close: document.querySelector("p").nextElementSibling === get("panel").parentElement
    };
}
const rows = [observe()];
for (const id of ids) {
    const target = get(id), r = rect(target);
    const hit = document.elementFromPoint(r.x+1, r.y+1);
    if (hit !== target) throw new Error("wrong browser target " + id);
    hit.click();
    rows.push(observe());
}
get("result").textContent = JSON.stringify(rows);
</script>"""


def chromium(exe):
    with TemporaryDirectory(prefix="stable-chromium-") as td:
        path = Path(td)
        page = path / "fixture.html"
        # Match the Zig layout profile's page insets and baseline line height.
        page.write_bytes(b'<!doctype html><meta charset=utf-8><style>body{margin:8px;line-height:16px}</style>'
                         + SOURCE + BROWSER.encode())
        proc = subprocess.run([str(exe), "--headless", "--dump-dom", "--disable-background-networking",
                               "--no-first-run", "--disable-sync", "--window-size=440,300",
                               f"--user-data-dir={path/'profile'}", page.as_uri()], capture_output=True,
                              encoding="utf-8", timeout=30, check=True)
    return json.loads(parse_pre(proc.stdout, "result"))


def native(exe, steps, error=None):
    proc = subprocess.run([str(exe), "snapshot", "--stable",
                           *(arg for rev, key in steps for arg in ("--activate", str(rev), key))],
                          input=SOURCE, capture_output=True, timeout=8)
    if error is not None:
        if proc.returncode != 1 or proc.stdout or error.encode() not in proc.stderr:
            raise ValueError(f"Expected zero output and {error}, got {proc.returncode}: {proc.stderr!r}")
        return
    proc.check_returncode()
    if proc.stderr:
        raise ValueError(proc.stderr.decode())
    return json.loads(proc.stdout)


def painted(svg, color):
    root = ET.fromstring(svg)
    return [{name: float(rect.get(name)) for name in ("x", "y", "width", "height")}
            for rect in root.findall(NAMESPACE + "rect") if rect.get("fill") == color]


def compare(exe, browser):
    stages, steps = [], []
    for i in range(4):
        stage = native(exe, steps)
        if stage["generation"] != i + 1 or len(stage["actions"]) != len(KEYS):
            raise ValueError(f"Unexpected snapshot generation or targets at stage {i}: {stage['actions']}")
        stages.append(stage)
        if i < 3:
            steps.append((stage["generation"], stage["actions"][i]["key"]))

    old_key = stages[0]["actions"][1]["key"]
    new_key = stages[-1]["actions"][1]["key"]
    native(exe, [steps[0], (1, old_key)], "StaleGeneration")
    native(exe, [*steps, (4, old_key)], "UnknownElement")
    ready = native(exe, [*steps, (4, new_key)])
    if ready["generation"] != 5 or ready["actions"][1]["key"] != new_key:
        raise ValueError("Replacement not actionable under its own key.")
    if len(browser) != len(stages):
        raise ValueError("Missing Chromium observations.")
    report = []
    for i, (zig, chrome) in enumerate(zip(stages, browser, strict=True)):
        rows = zig["actions"]
        actual = [{"label": row["name"], "rect": row["rect"]} for row in rows]
        expected = [{k: row[k] for k in ("label", "rect")} for row in chrome["actions"]]
        if actual != expected:
            raise ValueError(f"Stage {i}: Chromium and Zig differ: {expected!r} vs {actual!r}")
        if not chrome["implied_close"] or not all(r["hit"] and r["color"] == "rgb(0, 128, 0)" for r in chrome["actions"]):
            raise ValueError("Chromium markup recovery or hit contract failed.")
        if painted(zig["svg"], "#008000") != [r["rect"] for r in rows]:
            raise ValueError("Zig paint and actions differ.")
        panel = chrome["panel"]
        if panel and panel["color"] != "rgb(34, 68, 102)":
            raise ValueError("Unexpected Chromium panel fill.")
        if painted(zig["svg"], "#224466") != ([] if panel is None else [panel["rect"]]):
            raise ValueError("Zig panel paint does not match Chromium panel rectangle.")
        start = stages[0]["actions"]
        for k, (old, now) in enumerate(zip(start, rows, strict=True)):
            if (old["key"] != now["key"]) != (browser[0]["actions"][k]["witness"] != chrome["actions"][k]["witness"]):
                raise ValueError("Node identity survival disagrees with Chromium live object identity.")
        report.append({"generation": i + 1, "native_actions": rows, "chromium": chrome,
                       "burin_svg_sha256": hashlib.sha256(zig["svg"].encode()).hexdigest()})
    if old_key == new_key or stages[1]["actions"][1]["rect"]["y"] - stages[0]["actions"][1]["rect"]["y"] != 32:
        raise ValueError("Fixture failed to move and replace a button.")
    return report


def main():
    p = argparse.ArgumentParser(description=__doc__)
    for name in ("zig", "chromium", "output"):
        p.add_argument("--" + name, type=Path, required=True)
    a = p.parse_args()
    exe, version, sha = chromium_identity(a.chromium, "158.0.8127.107")
    result = compare(a.zig.resolve(strict=True), chromium(exe))
    a.output.write_text(json.dumps({
        "scope": "One authored flow; observed DOM recovery, per-target rectangles, hit checks, labels, colors, and identity transitions. Not cross-engine full-pixel parity.",
        "browser": {"version": version, "sha256": sha},
        "fixture_sha256": hashlib.sha256(SOURCE).hexdigest(),
        "checked": {"stable_surviving_keys": True, "new_key_for_clone": True, "stale_request_rejected": True,
                    "retired_key_rejected": True, "replacement_action_works": True, "paint_and_action_agree": True},
        "revisions": result,
    }, indent=2) + "\n")
    print(f"{len(result)} revisions: exact target and paint geometry, labels, and identity transitions.")

if __name__ == "__main__":
    main()
