"""Run one owned-fixture approval flow through Zig and pinned Chromium.

No third-party page content or live page traffic: Chromium fulfills two exact requests
from memory in an offline context; the native runner gets identical bytes from
an ephemeral IPv4 loopback server. No account, credential or real reservation
is involved. Chromium's trusted input is a reference for the resulting state,
not evidence that Zig implements physical input dispatch or general Web APIs.
"""
from __future__ import annotations

import argparse
import base64
import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import subprocess
from threading import Thread
import xml.etree.ElementTree as ET

from playwright.sync_api import sync_playwright

VERSION = "158.0.8127.107"
PIN = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
ORIGIN = "https://owned.test"
DOC = "/fixture"
STYLE = "/story.css"
STEPS = ("review", "details", "confirm", "cancel", "review", "reset")
IDS = ("review", "details", "confirm", "cancel", "reset")
VISIBLE = (
    ("review",), ("details", "confirm", "reset"), ("confirm", "reset"),
    ("cancel",), ("review",), ("details", "confirm", "reset"), ("review",),
)
VISIBLE_PANELS = ((), ("summary",), ("summary", "preview"), (), (), ("summary",), ())
W = 440
H = 300
SVG = "{http://www.w3.org/2000/svg}"
ACTION_COLOR = "#008000"
PANELS = {"summary": "#224466", "preview": "#663322"}

HTML = b"""<!doctype html><html><head><meta charset=utf-8>
<link rel=stylesheet href=/story.css><title>Local schedule approval</title></head><body>
<section id=summary hidden>Volunteer shift</section>
<section id=preview hidden>Share time &amp; display name</section>
<button id=review data-on-click="dom.setHidden('review',true);dom.setHidden('summary',false);dom.setHidden('details',false);dom.setHidden('confirm',false);dom.setHidden('reset',false);">Review &amp; choose</button>
<button id=details hidden data-on-click="dom.setHidden('details',true);dom.setHidden('preview',false);">Show shared fields</button>
<button id=confirm hidden data-on-click="let value=(2n**53n)+7n;dom.setText('cancel','Undo '+String(value));dom.setHidden('summary',true);dom.setHidden('preview',true);dom.setHidden('confirm',true);dom.setHidden('details',true);dom.setHidden('reset',true);dom.setHidden('cancel',false);">Confirm locally</button>
<button id=cancel hidden data-on-click="dom.setText('review','Cancelled '+String(Math.imul(3,7)));dom.setHidden('cancel',true);dom.setHidden('review',false);">Undo</button>
<button id=reset hidden data-on-click="dom.setText('review','Review &amp; choose');dom.setHidden('summary',true);dom.setHidden('preview',true);dom.setHidden('details',true);dom.setHidden('confirm',true);dom.setHidden('reset',true);dom.setHidden('review',false);">Reset</button>
</body></html>"""
CSS = b"""button{display:block;width:176px;height:24px;padding:0;border-width:0;color:#ffffff;background-color:#008000}
#summary{display:block;width:240px;height:32px;background-color:#224466}
#preview{display:block;width:216px;height:24px;background-color:#663322}
button[hidden],#summary[hidden],#preview[hidden]{display:none}
"""
SRI = base64.b64encode(hashlib.sha384(CSS).digest())
HTML = HTML.replace(b'href=/story.css', b'href=/story.css integrity="sha384-'+SRI+b'"', 1)
ASSETS = {DOC: (HTML, "text/html"), STYLE: (CSS, "text/css")}

INSTALL = """ids => {
  const get = id => document.getElementById(id);
  const dom = {
    setHidden(id, value) { get(id).hidden = value; },
    setText(id, value) { get(id).textContent = value; }
  };
  const witness = new Map(ids.map(id => [id,get(id)]));
  const inputs = [];
  for (const id of ids) {
    const node = get(id);
    const dispatch = new Function('dom',node.getAttribute('data-on-click'));
    node.addEventListener('click',event => { inputs.push([id,event.isTrusted,event.detail]); dispatch(dom); });
  }
  window.story = {witness, inputs};
}"""
OBSERVE = """({ids,panels}) => {
  const get = id => document.getElementById(id);
  const rect = node => {
    const {x,y,width,height} = node.getBoundingClientRect();
    return {x,y,width,height};
  };
  const color = node => getComputedStyle(node).backgroundColor;
  const visible = node => getComputedStyle(node).display !== 'none';
  const buttons = ids.map(id => {
    const node = get(id), r = rect(node);
    const hit = r.width > 0 && r.height > 0 &&
      document.elementFromPoint(r.x+r.width/2,r.y+r.height/2) === node;
    return {id,name:node.textContent,rect:r,visible:visible(node),hit,
            same_object:window.story.witness.get(id) === node, color:color(node)};
  });
  return {title:document.title,buttons,panels:Object.fromEntries(panels.map(id => {
    const n=get(id); return [id,visible(n)?{rect:rect(n),color:color(n)}:null];
  })),inputs:window.story.inputs.slice()};
}"""


def digest(value: bytes) -> str:
    return hashlib.sha256(value).hexdigest()


def require(ok, reason, evidence=None):
    if not ok:
        raise ValueError(f"{reason}: {evidence!r}")


def real_chromium(exe: Path):
    hits, refused, stages = [], [], []
    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=str(exe), chromium_sandbox=True)
        require(browser.version == VERSION, "wrong Chromium version", browser.version)
        with browser.new_context(offline=True, service_workers="block", device_scale_factor=1,
                                 viewport={"width": W, "height": H}) as context:
            def route(r):
                if r.request.url in (ORIGIN+DOC, ORIGIN+STYLE) and r.request.method == "GET":
                    path = r.request.url.removeprefix(ORIGIN)
                    hits.append(path)
                    body, kind = ASSETS[path]
                    r.fulfill(status=200, body=body, content_type=kind+"; charset=utf-8")
                else:
                    refused.append(r.request.url)
                    r.abort()
            context.route("**/*", route)
            page = context.new_page()
            errors = []
            page.on("pageerror", lambda err: errors.append(str(err)))
            require(page.goto(ORIGIN+DOC, timeout=10000).ok, "fixture not loaded")
            # Match the fixed native profile; not a separate linked fixture.
            page.add_style_tag(content="body{margin:8px;line-height:16px}")
            page.evaluate(INSTALL, IDS)
            for i in range(len(STEPS)+1):
                state = page.evaluate(OBSERVE, {"ids": IDS, "panels": list(PANELS)})
                stages.append(state)
                if i == len(STEPS):
                    break
                action = next(row for row in state["buttons"] if row["id"] == STEPS[i])
                require(action["hit"], "Chromium hit target lost", action)
                if i in (1, 3):
                    page.locator("#"+STEPS[i]).focus()
                    page.keyboard.press("Enter")
                else:
                    box = action["rect"]
                    page.mouse.click(box["x"]+box["width"]/2, box["y"]+box["height"]/2)
            require(not errors, "Chromium page error", errors)
        browser.close()
    require(hits == [DOC, STYLE] and not refused, "Unexpected Chromium requests", (hits, refused))
    return stages, hits


def real_native(exe: Path):
    stages, steps, requests = [], [], []
    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *_): pass
        def do_GET(self):
            requests.append(self.path)
            if self.path not in ASSETS:
                self.send_error(404)
                return
            raw, kind = ASSETS[self.path]
            self.send_response(200)
            self.send_header("Content-Length", str(len(raw)))
            self.send_header("Content-Type", kind+"; charset=utf-8")
            self.end_headers()
            self.wfile.write(raw)
    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        worker = Thread(target=server.serve_forever, daemon=True)
        worker.start()
        def run(activations, failure=None):
            requests.clear()
            args = [str(exe), str(server.server_port), "--stable",
                    *(v for rev, key in activations for v in ("--activate",str(rev),key))]
            result = subprocess.run(args, capture_output=True, timeout=12)
            require(requests == [DOC, STYLE], "Unexpected native requests or CSS re-fetch", requests)
            if failure:
                require(result.returncode == 1 and not result.stdout and failure.encode() in result.stderr,
                        "rejected action published output or wrong error", (result.returncode,result.stderr))
                return
            require(result.returncode == 0 and not result.stderr, "native fixture rejected", result.stderr)
            return json.loads(result.stdout), result.stdout
        try:
            for i, ids in enumerate(VISIBLE):
                state, canonical = run(steps)
                require(state["generation"] == i+1, "native generation mismatch", state["generation"])
                require(len(state["actions"]) == len(ids), "native visible action count",state["actions"])
                stages.append(state)
                if i < len(STEPS):
                    key = state["actions"][ids.index(STEPS[i])]["key"]
                    steps.append((state["generation"],key))
            review = stages[0]["actions"][0]["key"]
            run([(1,review),(1,review)], "StaleGeneration")
            run([(1,review),(2,review)], "InactiveControl")
            repeated, repeated_raw = run(steps)
            require(repeated == stages[-1] and repeated_raw == canonical,
                    "native full CLI replay was not byte-identical")
        finally:
            server.shutdown()
            worker.join()
    return stages, steps


def rects(svg: str, color: str):
    return [{k:float(node.attrib[k]) for k in ("x","y","width","height")}
            for node in ET.fromstring(svg).findall(SVG+"rect") if node.get("fill") == color]


def rgb(color: str):
    return "rgb({}, {}, {})".format(*(int(color[n:n+2],16) for n in (1,3,5)))


def compare(chrome, zig):
    out, first_keys = [], {}
    for i, (c,z,expected_ids) in enumerate(zip(chrome,zig,VISIBLE,strict=True)):
        visible = [row for row in c["buttons"] if row["visible"]]
        require(tuple(r["id"] for r in visible) == expected_ids, "Chromium visible transitions", visible)
        require(all(row["hit"] and row["color"] == rgb(ACTION_COLOR) for row in visible),
                "Chromium hit and background", visible)
        require(all(row["same_object"] and (row["visible"] or not row["hit"]) for row in c["buttons"]),
                "DOM lifetime or hidden hit target", c["buttons"])
        require(c["title"] == "Local schedule approval", "Chromium document title", c["title"])
        require(c["inputs"] == [[id,True,0 if j in (1,3) else 1] for j,id in enumerate(STEPS[:i])],
                "Chromium trusted interaction log", c["inputs"])
        require([{k:r[k] for k in ("name","rect")} for r in z["actions"]] ==
                [{k:r[k] for k in ("name","rect")} for r in visible], "cross-engine action name/rect",
                (i, z["actions"], visible))
        require(rects(z["svg"],ACTION_COLOR) == [r["rect"] for r in visible],
                "Burin action paint differs from Chromium control rectangles", i)
        require(tuple(panel for panel, result in c["panels"].items() if result) == VISIBLE_PANELS[i],
                "Chromium panel transition mismatch", (i,c["panels"]))
        for panel,color in PANELS.items():
            cp=c["panels"][panel]
            if cp: require(cp["color"] == rgb(color), "Chromium wrong panel fill", (panel,cp))
            require(rects(z["svg"],color) == ([cp["rect"]] if cp else []),
                    "Burin panel fill/rectangle differs from Chromium", (i,panel,cp))
        for id,r in zip(expected_ids,z["actions"],strict=True):
            require(first_keys.setdefault(id,r["key"]) == r["key"], "key changed after hiding/revealing", id)
        out.append({"revision":i+1,"chromium":c,"native_actions":z["actions"],
                    "burin_svg_sha256":digest(z["svg"].encode())})
    # Explicit outcome witnesses, not simply agreement on a shared bug.
    require(out[2]["native_actions"][0]["rect"]["y"]-out[1]["native_actions"][1]["rect"]["y"] == 0,
            "opening preview and replacing details should preserve confirm top")
    require(out[3]["native_actions"][0]["name"] == "Undo 9007199254740999",
            "BigInt-generated confirmation token was rounded")
    require(out[4]["native_actions"][0]["name"] == "Cancelled 21", "Math.imul-triggered cancellation label lost")
    require(out[-1]["native_actions"] == out[0]["native_actions"], "reset did not restore initial projection")
    require(out[-1]["burin_svg_sha256"] == out[0]["burin_svg_sha256"], "reset changed initial paint")
    return out


def main():
    p = argparse.ArgumentParser(description=__doc__)
    for flag in ("native","chromium","output"):
        p.add_argument("--"+flag, type=Path, required=True)
    a = p.parse_args()
    chrome=a.chromium.resolve(strict=True)
    native=a.native.resolve(strict=True)
    require(digest(chrome.read_bytes()) == PIN, "wrong Chromium executable pin")
    z,steps=real_native(native)
    c,hits=real_chromium(chrome)
    data={
        "scope":"One local authored integrated flow; exact finite observations only.",
        "chromium":{"sha256":PIN,"version":VERSION,"offline":True,"routes":hits,
                    "body_baseline":"8px margin and 16px line height to match native fixed profile"},
        "native":{"sha256":digest(native.read_bytes()),"transport":"IPv4 loopback; one HTML + one CSS per replay",
                  "activated":steps,"rejected":["StaleGeneration","InactiveControl"],"full_cli_replay_byte_identical":True},
        "fixture_sha256":{path:digest(raw) for path,(raw,_) in ASSETS.items()},
        "exact_cross_engine":["visible action membership/order","display labels","CSS-pixel action rectangles",
                              "Burin control and panel fill/rectangle projection","identity survives hide/show"],
        "chromium_reference_only":["trusted keyboard/pointer click dispatch","DOM hit tests","document title"],
        "not_claimed":["full screenshot or typography parity","general CSS/JavaScript/navigation",
                       "physical native keyboard/pointer dispatch","persistent CLI process across independent replays"],
        "revisions":compare(c,z),
    }
    a.output.write_text(json.dumps(data,indent=2,sort_keys=True)+"\n",encoding="utf-8")
    print(f"{len(data['revisions'])} exact-observation revisions, {len(STEPS)} activations, 2 fail-closed rejections")


if __name__ == "__main__":
    main()
