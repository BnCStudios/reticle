"""Pinned authored Chrome comparison for the guarded static root-scroll product path."""
import argparse
import json
import subprocess
from pathlib import Path
from playwright.sync_api import sync_playwright
from product_journey import CHROME, FONT, REVISION, check, digest, receive

VIEW = {"width": 450, "height": 240}
PATH = "/docs/index.html"
CSS = "/docs/theme.css"
DEST = "/docs/nested/alternate.html"
OTHER = "/docs/next.html"
OPAQUE = "html,body{margin:0}a{display:block;width:120px;height:40px;color:#112233;text-decoration:none}.space{height:280px}"
HEADER = ".banner{background:#223344;position:fixed;top:0;left:240px;width:80px;height:28px}"
HEAD = '<!doctype html><html><head><link rel="stylesheet" href="theme.css"></head><body>'
MARKUP = '<a id="top" href="next.html">Start</a><div class="space"></div><a id="mid" href="nested/alternate.html">Middle</a><div class="space"></div><a id="end" href="next.html">End</a>'
BANNER = '<div class="banner"></div>'


def rect(page, selector):
    box = page.locator(selector).bounding_box()
    return {k: round(v) for k, v in box.items()}


def run_fixture(args, browser, fixed):
    from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
    from threading import Thread
    source = (HEAD + (BANNER if fixed else "") + MARKUP + "</body></html>").encode()
    css = (OPAQUE + (HEADER if fixed else "")).encode()
    routes = {PATH: ("text/html", source), CSS: ("text/css", css)}
    target = (HEAD + '<a id="done" href="index.html">Landed</a></body></html>').replace('href="theme.css"', 'href="/docs/theme.css"').encode()
    routes[DEST] = ("text/html", target)
    routes[OTHER] = ("text/html", target)
    requests = []

    class H(BaseHTTPRequestHandler):
        def do_GET(self):
            requests.append(self.path)
            mime, data = routes.get(self.path, ("text/plain", b""))
            self.send_response(200 if self.path in routes else 404)
            self.send_header("Content-Type", mime)
            self.send_header("Content-Length", len(data))
            self.end_headers()
            self.wfile.write(data)

        def log_message(self, *_):
            pass

    with ThreadingHTTPServer(("127.0.0.1", 0), H) as server:
        thread = Thread(target=server.serve_forever, kwargs={"poll_interval": 0.05}, daemon=True)
        thread.start()
        try:
            port = server.server_port
            origin = f"http://127.0.0.1:{port}"
            chrome = []
            with browser.new_context(service_workers="block", viewport=VIEW, device_scale_factor=1) as ctx:
                ctx.route("**/*", lambda route: route.continue_() if route.request.method == "GET" and route.request.url in {origin + path for path in routes} else route.abort())
                page = ctx.new_page()
                check(page.goto(origin + PATH).ok, "navigation")
                for target in (0, 160, 320, 340, 999, -10):
                    page.evaluate("(y)=>window.scrollTo(0,y)", target)
                    actual = page.evaluate("window.scrollY")
                    hits = page.evaluate("""() => [...document.querySelectorAll('a')].flatMap(a=>{
                        const r=a.getBoundingClientRect(), y0=Math.max(0,r.top),y1=Math.min(innerHeight,r.bottom);
                        return y0<y1 && document.elementFromPoint(r.x+r.width/2,(y0+y1)/2)===a ? [{
                          name:a.textContent,href:a.getAttribute('href'),x:r.x,y:y0,width:r.width,height:y1-y0
                        }] : [];
                    })""")
                    chrome.append({"requested_y": target, "offset_y": actual, "visible": hits,
                                   "fixed": rect(page, ".banner") if fixed else None})
                if not fixed:
                    page.evaluate("window.scrollTo(0,340)")
                    with page.expect_navigation(wait_until="load"):
                        page.mouse.click(30, 10)
                    check(page.url == origin + DEST, page.url)
            chrome_requests = requests.copy()
            check(chrome_requests == ([PATH, CSS] if fixed else [PATH, CSS, DEST, CSS]), requests)
            check([row["offset_y"] for row in chrome] == [0,160,320,340,440,0], chrome)
            check([len(row["visible"]) for row in chrome] == [1,1,1,1,1,1], chrome)
            requests.clear()
            command = [args.native, str(port), "--document-path", PATH, "--local-journey",
                       "--font-regular", args.font_regular, "--owned-scroll"]
            for path in (PATH, DEST, OTHER):
                command += ["--owned-static-route", path, digest(routes[path][1]), CSS, digest(css)]
            if fixed:
                refusal = subprocess.run(command, input=b"", capture_output=True, timeout=8)
                check(refusal.returncode != 0 and not refusal.stdout and requests == [PATH, CSS]
                      and (b"UnsupportedFixedScope" in refusal.stderr or b"UnsupportedOwnedScrollScope" in refusal.stderr),
                      (refusal.stderr, requests))
                return {"chrome": chrome, "requests": requests.copy(), "refusal": refusal.stderr.decode()}
            unauthorized = subprocess.run(command + ["--owned-click-event"], input=b"", capture_output=True, timeout=8)
            check(unauthorized.returncode != 0 and not unauthorized.stdout and not requests and
                  b"UnsupportedOwnedScrollScope" in unauthorized.stderr, unauthorized.stderr)
            native = []
            with subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE) as child:
                state = receive(child)
                first = state
                stale_checked = False
                for index, expected in enumerate(chrome):
                    if index:
                        previous = state
                        state = receive(child, {"command": "scroll", "revision": previous["revision"],
                                                  "offset_y": expected["requested_y"]})
                        check("error" not in state and state["revision"] == previous["revision"] + 1
                              and not state["back"] and not state["forward"], state)
                    check(state["offset_y"] == expected["offset_y"] and state["max_y"] == 440, state)
                    check(requests == [PATH, CSS], requests)
                    action, = state["frame"]["actions"]
                    check(expected["visible"] == [{"name": action["name"], "href": action["href"], **action["rect"]}], action)
                    native.append({"offset_y": state["offset_y"], "id": action["id"], "visible": expected["visible"]})
                    if index == 1:
                        for command_, error in [
                            ({"command": "click", "revision": first["revision"], "x": 10, "y": 10}, "StaleRevision"),
                            ({"command": "activate", "revision": state["revision"], "id": first["frame"]["actions"][0]["id"]}, "UnknownNavigationAction"),
                            ({"command": "click", "revision": state["revision"], "x": 10, "y": 10}, "NoNavigationHit"),
                            ({"command": "scroll", "revision": first["revision"], "offset_y": 0}, "StaleRevision"),
                        ]:
                            check(receive(child, command_).get("error") == error, command_)
                        check(receive(child, {"command": "current"}) == state and requests == [PATH, CSS], "rejected command changed publication")
                        stale_checked = True
                check(native[1]["id"] == native[2]["id"] == native[3]["id"], "middle link identity changed with clipping")
                unchanged = receive(child, {"command": "scroll", "revision": state["revision"], "offset_y": -700})
                check(unchanged == state, "no-op did not retain revision")
                state = receive(child, {"command": "scroll", "revision": state["revision"], "offset_y": 340})
                landed = receive(child, {"command": "click", "revision": state["revision"], "x": 30, "y": 10})
                check(landed.get("path") == DEST and landed["back"] and requests == chrome_requests, landed)
                child.stdin.close()
                check(child.wait(timeout=8) == 0, "native exit")
            return {"source_sha256": digest(source), "css_sha256": digest(css), "chrome": chrome,
                    "native": native, "requests": requests.copy(), "stale_checked": stale_checked}
        finally:
            server.shutdown()
            thread.join()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for arg in ("native", "chromium", "font-regular", "output"):
        parser.add_argument("--" + arg, required=True)
    args = parser.parse_args()
    check(digest(Path(args.chromium).read_bytes()) == CHROME, "Chromium digest")
    check(digest(Path(args.font_regular).read_bytes()) == FONT, "font digest")
    with sync_playwright() as play:
        browser = play.chromium.launch(executable_path=args.chromium, chromium_sandbox=True, headless=True)
        check(browser.new_browser_cdp_session().send("Browser.getVersion")["revision"] == REVISION, "Chromium revision")
        report = {name: run_fixture(args, browser, fixed) for name, fixed in (("flow", False), ("fixed", True))}
        report["native_sha256"] = digest(Path(args.native).read_bytes())
        report["chromium_sha256"] = CHROME
        report["font_sha256"] = FONT
    Path(args.output).write_text(json.dumps(report, indent=2, sort_keys=True) + "\n")


if __name__ == "__main__":
    main()
