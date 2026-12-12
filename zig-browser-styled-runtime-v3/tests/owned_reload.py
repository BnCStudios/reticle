"""Full normal loopback CLI differential: reload, scroll and authorized GETs."""
import argparse
from contextlib import contextmanager
from hashlib import sha256
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import selectors
import subprocess
from threading import Thread
from xml.etree import ElementTree

CHROME_SHA = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
START, CSS, NEXT = "/docs/index.html", "/docs/theme.css", "/docs/next.html"
HEAD = b'<!doctype html><html><head><link rel="stylesheet" href="theme.css"></head><body>'
CLOSING = b"</body></html>"
STYLE = (b"html,body{margin:0}a{display:block;width:120px;height:40px;color:#112233;text-decoration:none}"
         b".space{height:280px}.end{background:#416283}@media(max-width:400px){.end{width:70px;background:#527394}}")
BODY = (b'<a href="next.html">Start</a><div class="space"></div><a href="next.html">Middle</a>'
        b'<div class="space"></div><a class="end" href="next.html">End</a>')
ROUTES = {START: ("text/html", HEAD + BODY + CLOSING), CSS: ("text/css", STYLE),
          NEXT: ("text/html", HEAD + b'<a class="end" href="index.html">Landed</a>' + CLOSING)}
INITIAL = {"width": 450, "height": 240}
RESIZED = {"width": 380, "height": 420}


def digest(raw):
    return sha256(raw).hexdigest()


@contextmanager
def serve():
    routes, ledger = ROUTES.copy(), []

    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            ledger.append(self.path)
            mime, content = routes.get(self.path, ("text/plain", b"not found"))
            self.send_response(200 if self.path in routes else 404)
            self.send_header("Content-Type", mime)
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Length", str(len(content)))
            self.end_headers()
            self.wfile.write(content)

        def log_message(self, *_args):
            pass

    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        t = Thread(target=server.serve_forever, kwargs={"poll_interval": 0.05}, daemon=True)
        t.start()
        try:
            yield server.server_port, routes, ledger
        finally:
            server.shutdown()
            t.join()


def chrome(args):
    from playwright.sync_api import sync_playwright
    assert digest(args.chromium.read_bytes()) == CHROME_SHA
    with serve() as (port, _routes, ledger), sync_playwright() as pw:
        origin = f"http://127.0.0.1:{port}"
        b = pw.chromium.launch(executable_path=str(args.chromium.resolve()), chromium_sandbox=True)
        ctx = b.new_context(viewport=INITIAL, service_workers="block", device_scale_factor=1)
        ctx.route("**/*", lambda r: r.continue_() if r.request.method == "GET" and
                  r.request.url in {origin + p for p in ROUTES} else r.abort())
        page = ctx.new_page()

        def view():
            return page.evaluate("""() => {
                const actions = [...document.querySelectorAll('a')].flatMap(e => {
                    const r=e.getBoundingClientRect(), x=Math.max(r.x,0), y=Math.max(r.y,0);
                    const width=Math.min(innerWidth,r.right)-x, height=Math.min(innerHeight,r.bottom)-y;
                    return width > 0 && height > 0 && document.elementFromPoint(x+width/2,y+height/2)===e ?
                        [{name:e.textContent,href:e.getAttribute('href'),rect:{x,y,width,height}}] : [];
                });
                return {path:location.pathname, width:innerWidth, height:innerHeight, offset_y:scrollY,
                        max_y:document.scrollingElement.scrollHeight-innerHeight, history_length:history.length, actions};
            }""")

        assert page.goto(origin + START).ok
        page.evaluate("scrollTo(0, 999)")
        page.wait_for_function("scrollY===440")
        page.set_viewport_size(RESIZED)
        page.wait_for_function("scrollY===260")
        initial = view()
        assert page.reload().ok
        page.wait_for_function("scrollY===260")
        reloaded = view()
        assert initial == reloaded, (initial, reloaded)
        assert ledger == [START, CSS, START, CSS], ledger
        page.get_by_text("End", exact=True).click()
        page.wait_for_url(origin + NEXT)
        page.go_back()
        page.wait_for_function("scrollY===260")
        at_back = view()
        assert page.reload().ok
        page.wait_for_function("scrollY===260")
        back_reloaded = view()
        assert at_back == back_reloaded and at_back["history_length"] == initial["history_length"] + 1
        page.go_forward()
        forward = view()
        assert forward["path"] == NEXT and forward["history_length"] == at_back["history_length"]
        ctx.close()
        b.close()
    return {"reloaded": reloaded, "back_reloaded": back_reloaded, "forward": forward, "requests": ledger}


def native_state(row):
    w, h = map(int, ElementTree.fromstring(row["frame"]["svg"]).get("viewBox").split()[2:])
    return {"path": row["path"], "width": w, "height": h, "offset_y": row["offset_y"], "max_y": row["max_y"],
            "actions": [{k: a[k] for k in ("name", "href", "rect")} for a in row["frame"]["actions"]]}


def native(args):
    with serve() as (port, routes, ledger):
        command = [str(args.native.resolve()), str(port), "--document-path", START, "--local-journey", "--font-regular",
                   str(args.font_regular.resolve()), "--owned-scroll", "--owned-auto-restore"]
        for path in (START, NEXT):
            command.extend(("--owned-static-route", path, digest(ROUTES[path][1]), CSS, digest(STYLE)))
        with subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE) as child:
            def one(cmd=None, **fields):
                if cmd:
                    child.stdin.write(json.dumps({"command": cmd, **fields}).encode() + b"\n")
                    child.stdin.flush()
                with selectors.DefaultSelector() as s:
                    s.register(child.stdout, selectors.EVENT_READ)
                    assert s.select(7), "CLI did not flush a result"
                    return json.loads(child.stdout.readline())

            start = one()
            assert start["revision"] == 1
            scrolled = one("scroll", revision=1, offset_y=999)
            assert scrolled["offset_y"] == 440
            resized = one("resize", revision=2, **RESIZED)
            assert resized["offset_y"] == 260
            reloaded = one("reload", revision=3)
            assert native_state(resized) == native_state(reloaded) and reloaded["revision"] == 4
            assert ledger == [START, CSS, START, CSS], ledger
            end = next(a for a in reloaded["frame"]["actions"] if a["name"] == "End")
            landed = one("activate", revision=4, id=end["id"])
            assert landed["path"] == NEXT
            back = one("back", revision=5)
            assert back["forward"] and back["offset_y"] == 260

            routes[CSS] = ("text/css", STYLE + b".end{background:red}")
            refused = one("reload", revision=6)
            assert (refused["error"], refused["revision"]) == ("InvalidOwnedJourneyStylesheet", 6), refused
            assert one("current") == back
            routes[CSS] = ROUTES[CSS]
            routes[START] = ("text/html", ROUTES[START][1] + b"<!-- another body -->")
            refused = one("reload", revision=6)
            assert (refused["error"], refused["revision"]) == ("InvalidOwnedJourneyDocument", 6), refused
            assert one("current") == back
            routes[START] = ROUTES[START]
            updated = one("reload", revision=6)
            assert updated["forward"] and updated["revision"] == 7
            assert native_state(updated) == native_state(back)
            forward = one("forward", revision=7)
            assert forward["path"] == NEXT and forward["revision"] == 8
            assert ledger == ([START, CSS, START, CSS, NEXT, CSS, START, CSS] +
                              [START, CSS, START, START, CSS, NEXT, CSS]), ledger
            child.stdin.close()
            assert child.wait(timeout=6) == 0
            assert not child.stderr.read()
    return {"reloaded": native_state(reloaded), "back_reloaded": native_state(updated),
            "forward": native_state(forward), "requests": ledger}


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--chromium", type=Path)
    parser.add_argument("--native", type=Path)
    parser.add_argument("--font-regular", type=Path)
    args = parser.parse_args()
    assert args.chromium or args.native
    result = {}
    if args.chromium:
        result["chromium"] = chrome(args)
    if args.native:
        result["native"] = native(args)
    if args.native and args.chromium:
        for key in ("reloaded", "back_reloaded", "forward"):
            compared = {k: v for k, v in result["chromium"][key].items() if k != "history_length"}
            assert compared == result["native"][key], (key, compared, result["native"][key])
    print(json.dumps(result, indent=2, sort_keys=True))
