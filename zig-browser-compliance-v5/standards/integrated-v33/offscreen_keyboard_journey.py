#!/usr/bin/env python3
"""Chromium vs the installed Zig loopback CLI: physical Tab to an offscreen link.

This authored direct-link journey is intentionally separate from the broader
wrapped-text landmark. The same route bytes, viewport and key sequence are
presented to both engines. Nothing here counts toward a standards or site score.
"""
import argparse
from contextlib import contextmanager
from hashlib import sha256
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from io import BytesIO
import json
from pathlib import Path
import resource
import selectors
import subprocess
from threading import Thread
from xml.etree import ElementTree

from PIL import Image
from playwright.sync_api import sync_playwright

CHROME = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
BASE = "81d51075dffd7d362e938f41255d34615ad07ff17f623320d1f64cb21302824f"
FONT = "89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d"
SIZE = {"width": 420, "height": 260}
START, CSS, DONE = "/start", "/theme.css", "/done"
HEAD = b'<!doctype html><html><head><link rel="stylesheet" href="/theme.css"></head><body>'
END = b'</body></html>'
ROUTES = {
    START: ("text/html", HEAD + b'<a id="first" href="/first">First</a>'
            b'<a id="second" href="/second">Second</a>'
            b'<a id="third" href="/done">Third</a>'
            b'<a id="fourth" href="/last">Fourth</a>' + END),
    CSS: ("text/css", b"html,body{margin:0}a{display:block;width:176px;height:40px;color:#112233;text-decoration:none}"
          b"#second{margin-top:134px}#third{margin-top:310px}#fourth{margin-top:296px}"
          b"a:focus{outline:2px solid #345678;outline-offset:-2px}"),
    DONE: ("text/html", HEAD + b'<a id="return" href="/start">Return</a>' + END),
}
STEPS = ("Tab", "Tab", "Tab", "Shift+Tab", "Tab", "Enter", "back", "forward")
FOCUSES = (None, "First", "Second", "Third", "Second", "Third", None, None, None)
WIRE = [START, CSS, DONE, CSS, START, CSS, DONE, CSS]
WIRE_COUNTS = [2, 2, 2, 2, 2, 2, 4, 6, 8]
PARTIAL_STEPS = ("Tab", "Tab", "scroll", "Tab")


def digest(data):
    return sha256(data).hexdigest()


def check(ok, context):
    if not ok:
        raise ValueError(context)


@contextmanager
def serve():
    seen = []
    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            seen.append(self.path)
            if self.path not in ROUTES:
                self.send_error(404)
                return
            mime, body = ROUTES[self.path]
            self.send_response(200)
            self.send_header("Content-Type", mime)
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Security-Policy", "default-src 'none'; style-src 'self'")
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, *_):
            pass

    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as srv:
        t = Thread(target=srv.serve_forever, kwargs={"poll_interval": 0.05}, daemon=True)
        t.start()
        try:
            yield srv.server_port, seen
        finally:
            srv.shutdown()
            t.join()


def observe(page):
    row = page.evaluate("""() => ({
        path:location.pathname, viewport:[innerWidth,innerHeight],
        offset_y:scrollY, max_y:document.scrollingElement.scrollHeight-innerHeight,
        focus:document.activeElement.tagName==='BODY' ? null : document.activeElement.textContent,
        actions:[...document.querySelectorAll('a')].flatMap(a=>{
          const r = a.getBoundingClientRect();
          const x=Math.max(0,r.x), y=Math.max(0,r.y);
          const width=Math.min(innerWidth,r.right)-x, height=Math.min(innerHeight,r.bottom)-y;
          if(width<=0 || height<=0) return [];
          if(document.elementFromPoint(x+width/2,y+height/2)!==a) throw Error('occluded link');
          return [{name:a.textContent, href:a.getAttribute('href'), rect:{x,y,width,height}}];
        })
    })""")
    with Image.open(BytesIO(page.screenshot())) as im:
        rgb = im.convert("RGB")
        ink = {}
        for a in row["actions"]:
            x, y, w, h = (a["rect"][key] for key in ("x", "y", "width", "height"))
            colors = rgb.crop((x, y, x+w, y+h)).getcolors(maxcolors=w*h)
            ink[a["name"]] = {color: n for n, color in colors}.get((52,86,120), 0)
        # A focused link can be wholly out of view after a manual scroll.
        check(all(n == (848 if name == row["focus"] else 0) for name,n in ink.items()), ink)
        row["outline_pixels"] = ink
    return row


def chromium(path, *, partial=False):
    check(digest(path.read_bytes()) == CHROME, "Chromium digest")
    with serve() as (port, seen), sync_playwright() as pw:
        origin = f"http://127.0.0.1:{port}"
        browser = pw.chromium.launch(executable_path=str(path), chromium_sandbox=True, args=[
            "--disable-background-networking", "--disable-sync",
            "--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1"])
        ctx = browser.new_context(viewport=SIZE, device_scale_factor=1, service_workers="block",
                                  java_script_enabled=False)
        blocked = []
        def intercept(r):
            if r.request.method == "GET" and r.request.url in {origin+p for p in ROUTES}:
                r.continue_()
            else:
                blocked.append(r.request.url)
                r.abort()
        ctx.route("**/*", intercept)
        p = ctx.new_page()
        p.set_default_timeout(6000)
        check(p.goto(origin+START).ok, "initial")
        rows = [observe(p)]
        for i, s in enumerate(PARTIAL_STEPS if partial else STEPS, 1):
            if s == "scroll":
                p.evaluate("scrollTo(0,280)")
            elif s in ("back", "forward"):
                getattr(p, "go_"+s)(wait_until="load")
                if s == "back":
                    p.wait_for_function("scrollY === 414")
            elif s == "Enter":
                with p.expect_navigation(url=origin+DONE, wait_until="load"):
                    p.keyboard.press(s)
            else:
                p.keyboard.press(s)
            rows.append(observe(p))
            check(seen == WIRE[:WIRE_COUNTS[i]], (s, seen))
        check(not blocked, blocked)
        browser.close()
    expected_focus = (None,"First","Second","Second","Third") if partial else FOCUSES
    expected_y = [0,0,0,280,304] if partial else [0,0,0,414,64,414,0,414,0]
    check(tuple(r["focus"] for r in rows) == expected_focus, rows)
    check([r["offset_y"] for r in rows] == expected_y, rows)
    if partial:
        for i, y, h in ((3,244,16), (4,220,40)):
            check(rows[i]["actions"] == [{"name":"Third", "href":DONE,
                  "rect":{"x":0,"y":y,"width":176,"height":h}}], rows[i])
        check(seen == [START,CSS], seen)
    return {"rows": rows, "wire": seen}


def argv(path, font, port, flag):
    cmd = [str(path), str(port), "--document-path", START, "--local-journey", "--owned-scroll",
           flag, "--owned-auto-restore", "--viewport", "420", "260", "--font-regular", str(font)]
    for route in (START, DONE):
        cmd.extend(["--owned-static-route", route, digest(ROUTES[route][1]),
                    CSS, digest(ROUTES[CSS][1])])
    return cmd


def refusal(path, font):
    check(digest(path.read_bytes()) == BASE, "baseline digest")
    with serve() as (port, seen):
        run = subprocess.run(argv(path, font, port, "--owned-keyboard"), input=b"",
                             capture_output=True, timeout=8)
        check(run.returncode == 1 and not run.stdout and seen == WIRE[:2], (run.returncode, seen))
        return {"exit":run.returncode, "stdout_bytes":len(run.stdout),
                "error":run.stderr.decode().strip(), "wire":seen}


def request(child, command=None):
    if command is not None:
        child.stdin.write(json.dumps(command).encode()+b"\n")
        child.stdin.flush()
    with selectors.DefaultSelector() as waiter:
        waiter.register(child.stdout, selectors.EVENT_READ)
        check(waiter.select(8), "no native response")
    line = child.stdout.readline(2200000)
    if not line:
        status = child.wait(timeout=8)
        raise ValueError(("unexpected native exit", status, child.stderr.read(1024)))
    check(line.endswith(b"\n"), "native output limit")
    return json.loads(line)


def full_roster(path, font):
    # Independent no-overflow control: derive stable owner IDs from the same
    # HTML without inferring an offscreen ID from DOM or fixture ordinals.
    with serve() as (port, seen):
        args = argv(path, font, port, "--owned-keyboard")
        args[args.index("260")] = "901"
        run = subprocess.run(args, input=b"", capture_output=True, timeout=8)
        check(run.returncode == 0 and not run.stderr and seen == WIRE[:2], (run.returncode, seen))
        state = json.loads(run.stdout)
        actions = state["frame"]["actions"]
        check([a["name"] for a in actions] == ["First","Second","Third","Fourth"], actions)
        check([a["rect"]["y"] for a in actions] == [0,174,524,860], actions)
        check(len({a["id"] for a in actions}) == 4, "distinct owner IDs")
        return {a["name"]: a["id"] for a in actions}


def native_view(state, roster):
    frame = state["frame"]
    ids = {a["id"]: a for a in frame["actions"]}
    check(len(ids) == len(frame["actions"]), "duplicate action ID")
    if state["path"] == START:
        for a in frame["actions"]:
            check(roster.get(a["name"]) == a["id"], "owner changed")
    focus = state["focus_id"]
    owners = {v:k for k,v in roster.items()} if state["path"] == START else {}
    check(focus is None or focus in owners, "unknown focus owner")
    outline = {a["name"]: 0 for a in frame["actions"]}
    root = ElementTree.fromstring(frame["svg"])
    for item in root.iter():
        if item.get("fill") != "#345678":
            continue
        check(focus in ids and item.tag.endswith("}polygon"), "unexpected focus paint")
        target = ids[focus]
        rect = target["rect"]
        vertices = [tuple(map(float, p.split(","))) for p in item.get("points").split()]
        check(all(rect["x"] <= x <= rect["x"] + rect["width"] and
                  rect["y"] <= y <= rect["y"] + rect["height"] for x,y in vertices),
              ("misplaced focus paint", vertices, rect))
        area2 = sum(x0*y1-x1*y0 for (x0,y0),(x1,y1) in zip(vertices,vertices[1:]+vertices[:1]))
        outline[target["name"]] += abs(area2)/2
    return {
        "path":state["path"],
        "viewport":[frame["viewport"][k] for k in ("width","height")],
        "offset_y":state["offset_y"], "max_y":state["max_y"],
        "focus":owners[focus] if focus is not None else None,
        "actions":[{k:a[k] for k in ("name","href","rect")} for a in frame["actions"]],
        "outline_pixels":outline,
    }


def native(path, font, oracle, flag, *, partial=False):
    roster = full_roster(path, font)
    with serve() as (port, seen), subprocess.Popen(
            argv(path, font, port, flag), stdout=subprocess.PIPE, stdin=subprocess.PIPE,
            stderr=subprocess.PIPE) as child:
        state = request(child)
        rows = [native_view(state, roster)]
        check(rows[0] == oracle["rows"][0], ("initial", rows[0], oracle["rows"][0]))
        check(seen == WIRE[:2], seen)
        def negative(name):
            before = list(seen)
            result = request(child, {"command":"activate","revision":state["revision"],"id":roster[name]})
            check(result.get("error") == "UnknownNavigationAction", result)
            check(request(child, {"command":"current"}) == state and seen == before,
                  "offscreen activation mutated or fetched")
        negative("Third")
        for i, step in enumerate(PARTIAL_STEPS if partial else STEPS, 1):
            command = {"revision":state["revision"], "command":step}
            if step == "scroll":
                command.update(offset_y=280)
            elif step not in ("back","forward"):
                command.update(command="key", key=step.lower().replace("+","_"))
            prior = state
            state = request(child, command)
            check("error" not in state and state["revision"] == prior["revision"]+1,
                  (step, state.get("error"), i))
            current = native_view(state, roster)
            check(current == oracle["rows"][i], (i, step, current, oracle["rows"][i]))
            rows.append(current)
            check(request(child, command).get("error") == "StaleRevision", step)
            check(request(child, {"command":"current"}) == state, "stale action changed frame")
            if i == 3:
                negative("Second")
                negative("Fourth")
            check(seen == WIRE[:WIRE_COUNTS[i]], (step, seen))
        child.stdin.close()
        check(child.wait(timeout=8) == 0 and not child.stderr.read(1024), "native close")
    return {"rows": rows, "wire":seen}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for key in ("chromium", "font-regular", "baseline", "output"):
        parser.add_argument("--"+key, type=Path, required=True)
    parser.add_argument("--native", type=Path)
    parser.add_argument("--use-legacy-keyboard-flag", action="store_true")
    args = parser.parse_args()
    resource.setrlimit(resource.RLIMIT_CORE, (0,0))
    resource.setrlimit(resource.RLIMIT_STACK, (8388608,8388608))
    check(digest(args.font_regular.read_bytes()) == FONT, "font digest")
    oracle = chromium(args.chromium.resolve(strict=True))
    partial_oracle = chromium(args.chromium.resolve(strict=True), partial=True)
    base = refusal(args.baseline.resolve(strict=True), args.font_regular)
    check(base["error"] == "zig-styled-browser: UnsupportedOwnedKeyboardRoster", base)
    report = {
        "scope":"Authored passive loopback keyboard journey only; no site or WPT credit.",
        "css_outline_comparison":"Chromium screenshot RGB pixel count vs in-bounds Zig SVG polygon area",
        "fixture_sha256": {path:digest(body) for path,(_,body) in ROUTES.items()},
        "chromium":oracle, "chromium_sha256":CHROME, "baseline":base, "baseline_sha256":BASE,
        "baseline_901px_control":full_roster(args.baseline.resolve(strict=True),args.font_regular),
        "native":None, "partial":{"chromium":partial_oracle,"native":None},
    }
    if args.native:
        flag = "--owned-keyboard" if args.use_legacy_keyboard_flag else "--owned-keyboard-scroll"
        report["native_sha256"] = digest(args.native.read_bytes())
        report["native"] = native(args.native.resolve(strict=True), args.font_regular, oracle, flag)
        check(report["native"] == oracle, "journey mismatch")
        paired = native(args.native.resolve(strict=True), args.font_regular, partial_oracle, flag, partial=True)
        check(paired == partial_oracle, "partial journey mismatch")
        report["partial"]["native"] = paired
    with args.output.open("x", encoding="utf-8") as out:
        json.dump(report, out, sort_keys=True, indent=2)
        out.write("\n")


if __name__ == "__main__":
    main()
