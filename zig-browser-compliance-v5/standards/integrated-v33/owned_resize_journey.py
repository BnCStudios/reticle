"""Pinned Chrome comparison for resize, scroll clamp and action-map reflow."""
import argparse
from contextlib import contextmanager
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from io import BytesIO
import json
from pathlib import Path
import subprocess
from threading import Thread
from xml.etree import ElementTree

from PIL import Image
from playwright.sync_api import sync_playwright
from product_journey import CHROME, FONT, REVISION, check, digest, receive

START, CSS, DEST = "/docs/index.html", "/docs/theme.css", "/docs/next.html"
BEFORE = {"width": 450, "height": 240}
AFTER = {"width": 380, "height": 420}
ROSTER = [START, CSS, DEST, CSS]
STYLE = (b"html,body{margin:0}a{display:block;width:120px;height:40px;color:#112233;text-decoration:none}"
         b".space{height:280px}.end{background:#416283}"
         b".banner{position:fixed;top:0;left:240px;width:80px;height:28px;background:#223344}"
         b"@media(max-width:400px){.end{width:70px;background:#527394}}"
         b"@media(max-width:360px){.space{height:260px}}")
HEAD = b'<!doctype html><html><head><link rel="stylesheet" href="theme.css"></head><body>'
TAIL = b'</body></html>'
ROUTES = {
    START: ("text/html", HEAD + b'<div class="banner"></div><a href="next.html">Start</a>'
            b'<div class="space"></div><a href="next.html">Middle</a><div class="space"></div>'
            b'<a class="end" href="next.html">End</a>' + TAIL),
    CSS: ("text/css", STYLE),
    DEST: ("text/html", HEAD + b'<a class="end" href="index.html">Landed</a>' + TAIL),
}
PAINT = {"#416283", "#527394", "#223344"}


@contextmanager
def serve(routes=ROUTES):
    requests = []

    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            requests.append(self.path)
            mime, data = routes.get(self.path, ("text/plain", b"unlisted"))
            self.send_response(200 if self.path in routes else 404)
            self.send_header("Content-Type", mime)
            self.send_header("Content-Length", len(data))
            self.send_header("Cache-Control", "no-store")
            self.end_headers()
            self.wfile.write(data)

        def log_message(self, *_):
            pass

    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        thread = Thread(target=server.serve_forever, args=(0.05,), daemon=True)
        thread.start()
        try:
            yield server.server_port, requests
        finally:
            server.shutdown()
            thread.join()


def chrome_state(page, origin):
    row = page.evaluate(r"""() => {
      function rect(node) {
        let r=node.getBoundingClientRect(), left=Math.max(0,r.left), top=Math.max(0,r.top);
        return {x:left,y:top,width:Math.min(innerWidth,r.right)-left,height:Math.min(innerHeight,r.bottom)-top};
      }
      const actions = [...document.querySelectorAll('a')].flatMap(a => {
        const r=rect(a);
        return r.width>0 && r.height>0 && document.elementFromPoint(r.x+r.width/2,r.y+r.height/2)===a ?
          [{name:a.textContent,href:a.getAttribute('href'),rect:r}] : [];
      });
      const planes = [...document.querySelectorAll('.banner,.end')].flatMap(e=>{
        const r=rect(e);
        if (r.width<=0 || r.height<=0) return [];
        const rgb=getComputedStyle(e).backgroundColor.match(/\d+/g).map(Number);
        return [['#'+rgb.map(v=>v.toString(16).padStart(2,'0')).join(''),r]];
      });
      return {viewport:{width:innerWidth,height:innerHeight},offset_y:scrollY,
              max_y:document.scrollingElement.scrollHeight-innerHeight,actions,planes:Object.fromEntries(planes)};
    }""")
    row["path"] = page.url.removeprefix(origin)
    with Image.open(BytesIO(page.screenshot())) as capture:
        for color, box in row["planes"].items():
            rgb = tuple(bytes.fromhex(color[1:]))
            at = (box["x"] + box["width"] - 2, box["y"] + box["height"] - 2)
            check(capture.convert("RGB").getpixel(at) == rgb, (color, at))
    return row


def native_state(view):
    root = ElementTree.fromstring(view["frame"]["svg"])
    width, height = map(int, root.get("viewBox").split()[2:])
    planes = {}
    for item in root.iter():
        color = item.get("fill")
        if color in PAINT and item.tag.endswith("}rect"):
            check(color not in planes, ("ambiguous paint plane", color))
            planes[color] = {k: float(item.get(k)) for k in ("x", "y", "width", "height")}
    return {"path": view["path"], "viewport": {"width": width, "height": height},
            "offset_y": view["offset_y"], "max_y": view["max_y"], "planes": planes,
            "actions": [{k: action[k] for k in ("name", "href", "rect")} for action in view["frame"]["actions"]]}


def chromium(browser, origin, requests):
    with browser.new_context(service_workers="block", viewport=BEFORE, device_scale_factor=1) as ctx:
        ctx.route("**/*", lambda route: route.continue_() if route.request.method == "GET" and
                  route.request.url in {origin + path for path in ROUTES} else route.abort())
        page = ctx.new_page()
        check(page.goto(origin + START).ok, "initial Chrome navigation")
        page.evaluate("window.scrollTo(0,999)")
        page.wait_for_function("window.scrollY === 440")
        before = chrome_state(page, origin)
        check(page.evaluate("document.elementFromPoint(90,220)?.textContent") == "End", before)
        page.set_viewport_size(AFTER)
        page.wait_for_function("window.scrollY === 260")
        after = chrome_state(page, origin)
        check(before["planes"]["#416283"] == dict(x=0, y=200, width=120, height=40), before)
        check(after["planes"]["#527394"] == dict(x=0, y=380, width=70, height=40), after)
        check(before["planes"]["#223344"] == after["planes"]["#223344"], (before, after))
        for x, y in ((90, 220), (70, 400)):
            check(not page.evaluate("([x,y])=>document.elementFromPoint(x,y)?.closest('a')", [x, y]), (x, y))
            page.mouse.click(x, y)
            check(page.url == origin + START and requests == ROSTER[:2], requests)
        check(page.evaluate("document.elementFromPoint(69,400)?.textContent") == "End", after)
        with page.expect_navigation(wait_until="load"):
            page.mouse.click(69, 400)
        landed = chrome_state(page, origin)
        check(landed["path"] == DEST and requests == ROSTER, (landed, requests))
        check(landed["actions"][0]["rect"]["width"] == 70, landed)
    return [before, after, landed]


def chromium_anchoring(browser, origin, requests):
    # Distinguish automatic anchoring from a mere clamp: the y340 offset is
    # inside the new max of 400, yet Chrome follows the visible source text.
    with browser.new_context(service_workers="block", viewport=BEFORE, device_scale_factor=1) as ctx:
        ctx.route("**/*", lambda route: route.continue_() if route.request.method == "GET" and
                  route.request.url in {origin + path for path in ROUTES} else route.abort())
        page = ctx.new_page()
        check(page.goto(origin + START).ok, "anchoring navigation")
        page.evaluate("window.scrollTo(0,340)")
        before = chrome_state(page, origin)
        page.set_viewport_size({"width": 340, "height": 240})
        page.wait_for_function("window.scrollY === 320")
        after = chrome_state(page, origin)
        check(before["offset_y"] == 340 and after["offset_y"] == 320 and after["max_y"] == 400, (before, after))
        check(before["actions"] == after["actions"] and requests == ROSTER[:2], (before, after, requests))
        return {"before": before, "after": after}


def native(args, port, requests, chrome, anchoring):
    command = [args.native, str(port), "--document-path", START, "--local-journey",
               "--font-regular", args.font_regular, "--owned-scroll", "--viewport", "450", "240"]
    for path in (START, DEST):
        command += ["--owned-static-route", path, digest(ROUTES[path][1]), CSS, digest(STYLE)]
    with subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE) as child:
        start = receive(child)
        about_to_anchor = receive(child, {"command": "scroll", "revision": start["revision"], "offset_y": 340})
        check(native_state(about_to_anchor) == anchoring["before"], (native_state(about_to_anchor), anchoring))
        declined = receive(child, {"command": "resize", "revision": about_to_anchor["revision"], "width": 340, "height": 240})
        check(declined.get("error") == "UnsupportedOwnedViewportAnchoring", declined)
        check(receive(child, {"command": "current"}) == about_to_anchor and requests == ROSTER[:2], requests)
        before = receive(child, {"command": "scroll", "revision": about_to_anchor["revision"], "offset_y": 999})
        check(native_state(before) == chrome[0], (native_state(before), chrome[0]))

        def resize(state, dimensions):
            return {"command": "resize", "revision": state["revision"], **dimensions}

        changes = [
            (resize(start, AFTER), "StaleRevision"),
            (resize(before, {"width": 380}), "InvalidJourneyCommand"),
            (resize(before, {"width": 9000, "height": 420}), "InvalidViewportArgument"),
            (resize(before, AFTER) | {"x": 0}, "InvalidJourneyCommand"),
            (resize(before, {"width": 300, "height": 420}), "UnsupportedOwnedScrollFixed"),
        ]
        for command_, error in changes:
            refused = receive(child, command_)
            check(refused.get("error") == error, (command_, refused, error))
            check(receive(child, {"command": "current"}) == before and requests == ROSTER[:2], requests)
        check(receive(child, resize(before, BEFORE)) == before, "unchanged dimensions")
        after = receive(child, resize(before, AFTER))
        check(after["revision"] == before["revision"] + 1 and not after["back"] and not after["forward"], after)
        check(native_state(after) == chrome[1], (native_state(after), chrome[1]))
        check(before["frame"]["actions"][-1]["id"] == after["frame"]["actions"][-1]["id"], "unstable End ID")
        check(requests == ROSTER[:2], requests)
        for rev, x, y, error in ((before["revision"], 69, 400, "StaleRevision"),
                                  (after["revision"], 90, 220, "NoNavigationHit"),
                                  (after["revision"], 70, 400, "NoNavigationHit")):
            refused = receive(child, {"command": "click", "revision": rev, "x": x, "y": y})
            check(refused.get("error") == error and requests == ROSTER[:2], refused)
        landed = receive(child, {"command": "click", "revision": after["revision"], "x": 69, "y": 400})
        check(landed["revision"] == after["revision"] + 1 and landed["back"] and not landed["forward"], landed)
        check(native_state(landed) == chrome[2] and requests == ROSTER, (native_state(landed), chrome[2], requests))
        child.stdin.close()
        check(child.wait(timeout=8) == 0, "native exit")
    return [native_state(v) for v in (before, after, landed)]


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for arg in ("chromium", "font-regular", "output"):
        parser.add_argument("--" + arg, required=True)
    parser.add_argument("--native")
    args = parser.parse_args()
    check(digest(Path(args.chromium).read_bytes()) == CHROME, "Chromium digest")
    check(digest(Path(args.font_regular).read_bytes()) == FONT, "font digest")
    with serve() as (port, requests), sync_playwright() as play:
        browser = play.chromium.launch(executable_path=args.chromium, chromium_sandbox=True, headless=True)
        check(browser.new_browser_cdp_session().send("Browser.getVersion")["revision"] == REVISION, "Chromium revision")
        chrome = chromium(browser, f"http://127.0.0.1:{port}", requests)
        check(requests == ROSTER, requests)
        requests.clear()
        anchoring = chromium_anchoring(browser, f"http://127.0.0.1:{port}", requests)
        requests.clear()
        zig = native(args, port, requests, chrome, anchoring) if args.native else None
        browser.close()
    report = {"chrome": chrome, "native": zig, "chromium_anchoring_control": anchoring, "request_roster": ROSTER, "pins": {p: digest(b) for p, (_, b) in ROUTES.items()}}
    Path(args.output).write_text(json.dumps(report, indent=2) + "\n")


if __name__ == "__main__":
    main()
