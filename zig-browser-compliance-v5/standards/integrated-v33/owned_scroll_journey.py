"""Pinned authored Chrome comparison for the guarded static root-scroll product path."""
import argparse
from io import BytesIO
from xml.etree import ElementTree
import json
import subprocess
from pathlib import Path
from PIL import Image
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


def history_row(page, origin):
    action = page.evaluate("""()=>[...document.querySelectorAll('a')].map(a=>{
      const r=a.getBoundingClientRect(), y=Math.max(0,r.top), height=Math.min(innerHeight,r.bottom)-y;
      return height>0 && document.elementFromPoint(r.x+r.width/2,y+height/2)===a ?
        {name:a.textContent,href:a.getAttribute('href'),rect:{x:r.x,y,width:r.width,height}} : null;
    }).filter(Boolean)""")
    check(len(action) == 1, action)
    return {"path": page.url.removeprefix(origin), "offset_y": page.evaluate("scrollY"),
            "scrolling_height": page.evaluate("document.scrollingElement.scrollHeight"), "action": action[0]}


def native_row(view):
    action, = view["frame"]["actions"]
    return {"path": view["path"], "offset_y": view["offset_y"], "scrolling_height": view["max_y"] + VIEW["height"],
            "action": {k: action[k] for k in ("name", "href", "rect")}}


def run_fixture(args, browser, fixed, refusal=None, wheel=False):
    # Pixel-wheel deltas chosen independently of absolute scroll targets.
    # The second pointer is on the fixed rectangle in the fixed variant.
    steps = ((0, 0, 0, 0, 0), (160, 160, 30, 10, 160), (320, 160, 260, 10, 320),
             (340, 20, 30, 10, 340), (999, 900, 440, 230, 440), (-10, -900, 10, 210, 0))

    def move_view(page, requested, delta, x, y, want):
        if wheel:
            if delta:
                page.mouse.move(x, y)
                page.mouse.wheel(0, delta)
            page.wait_for_function("(y)=>scrollY===y", arg=want)
        else:
            page.evaluate("(y)=>window.scrollTo(0,y)", requested)

    def scroll_command(revision, requested, delta, x, y):
        if wheel:
            return {"command": "wheel", "revision": revision, "x": x, "y": y, "delta_y": delta}
        return {"command": "scroll", "revision": revision, "offset_y": requested}
    from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
    from threading import Thread
    source = (HEAD + (BANNER if fixed else "") + MARKUP + "</body></html>").encode()
    css = (OPAQUE + (HEADER if fixed else "")).encode()
    routes = {PATH: ("text/html", source), CSS: ("text/css", css)}
    target = (HEAD + '<a id="done" href="index.html">Landed</a></body></html>').replace('href="theme.css"', 'href="/docs/theme.css"').encode()
    routes[DEST] = ("text/html", target)
    routes[OTHER] = ("text/html", target)
    if refusal == "overlap":
        routes[CSS] = ("text/css", css.replace(b"left:240px", b"left:60px"))
    elif refusal == "off_viewport":
        routes[CSS] = ("text/css", css.replace(b"left:240px", b"left:440px"))
    elif refusal == "fixed_text":
        routes[PATH] = ("text/html", source.replace(BANNER.encode(), b'<div class="banner">Text</div>'))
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
            command = [args.native, str(port), "--document-path", PATH, "--local-journey",
                       "--font-regular", args.font_regular, "--owned-scroll"]
            for path in (PATH, DEST, OTHER):
                command += ["--owned-static-route", path, digest(routes[path][1]), CSS, digest(routes[CSS][1])]
            if refusal:
                failed = subprocess.run(command, input=b"", capture_output=True, timeout=8)
                check(failed.returncode != 0 and not failed.stdout and requests == [PATH, CSS]
                      and (b"UnsupportedFixedScope" in failed.stderr or b"UnsupportedOwnedScrollFixed" in failed.stderr),
                      (refusal, failed.stderr, requests))
                return {"reason": failed.stderr.decode(), "requests": requests.copy()}
            chrome = []
            with browser.new_context(service_workers="block", viewport=VIEW, device_scale_factor=1) as ctx:
                ctx.route("**/*", lambda route: route.continue_() if route.request.method == "GET" and route.request.url in {origin + path for path in routes} else route.abort())
                page = ctx.new_page()
                check(page.goto(origin + PATH).ok, "navigation")
                for target, delta, x, y, want in steps:
                    move_view(page, target, delta, x, y, want)
                    actual = page.evaluate("window.scrollY")
                    hits = page.evaluate("""() => [...document.querySelectorAll('a')].flatMap(a=>{
                        const r=a.getBoundingClientRect(), y0=Math.max(0,r.top),y1=Math.min(innerHeight,r.bottom);
                        return y0<y1 && document.elementFromPoint(r.x+r.width/2,(y0+y1)/2)===a ? [{
                          name:a.textContent,href:a.getAttribute('href'),x:r.x,y:y0,width:r.width,height:y1-y0
                        }] : [];
                    })""")
                    held = rect(page, ".banner") if fixed else None
                    if held:
                        check(held == {"x": 240, "y": 0, "width": 80, "height": 28}, held)
                        with Image.open(BytesIO(page.screenshot(clip=held))) as screenshot:
                            rgb = screenshot.convert("RGB")
                            check(rgb.size == (80, 28) and rgb.getcolors() == [(2240, (34, 51, 68))], rgb.getcolors())
                    chrome.append({"requested_y": target, "offset_y": actual, "visible": hits, "fixed": held})
                page.evaluate("history.scrollRestoration = 'manual'")
                move_view(page, 340, 340, 30, 10, 340)
                with page.expect_navigation(wait_until="load"):
                    page.mouse.click(30, 10)
                check(page.url == origin + DEST, page.url)
                page.evaluate("history.scrollRestoration = 'manual'")
                chrome_history = [history_row(page, origin)]
                for step in ("back", "forward"):
                    getattr(page, "go_" + step)(wait_until="load")
                    page.wait_for_function("window.scrollY === 0")
                    chrome_history.append(history_row(page, origin))
            chrome_requests = requests.copy()
            check(chrome_requests == [PATH, CSS, DEST, CSS, PATH, CSS, DEST, CSS], requests)
            check([row["offset_y"] for row in chrome] == [0,160,320,340,440,0], chrome)
            check([len(row["visible"]) for row in chrome] == [1,1,1,1,1,1], chrome)
            default_history = None
            if not fixed:
                requests.clear()
                with browser.new_context(service_workers="block", viewport=VIEW, device_scale_factor=1) as ctx:
                    ctx.route("**/*", lambda route: route.continue_() if route.request.method == "GET" and route.request.url in {origin + path for path in routes} else route.abort())
                    page = ctx.new_page()
                    check(page.goto(origin + PATH).ok, "default history original")
                    check(page.evaluate("history.scrollRestoration") == "auto", "not default auto restoration")
                    page.evaluate("window.scrollTo(0,340)")
                    with page.expect_navigation(wait_until="load"):
                        page.mouse.click(30, 10)
                    page.go_back(wait_until="load")
                    page.wait_for_function("window.scrollY === 340")
                    default_history = {"back": history_row(page, origin), "requests": requests.copy()}
            requests.clear()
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
                        target, delta, x, y, _ = steps[index]
                        state = receive(child, scroll_command(previous["revision"], target, delta, x, y))
                        check("error" not in state and state["revision"] == previous["revision"] + 1
                              and not state["back"] and not state["forward"], state)
                    check(state["offset_y"] == expected["offset_y"] and state["max_y"] == 440, state)
                    check(requests == [PATH, CSS], requests)
                    action, = state["frame"]["actions"]
                    check(expected["visible"] == [{"name": action["name"], "href": action["href"], **action["rect"]}], action)
                    fixed_native = None
                    if fixed:
                        panel, = ElementTree.fromstring(state["frame"]["svg"]).findall(".//*[@fill='#223344']")
                        check(panel.tag.endswith("}rect"), panel.tag)
                        fixed_native = {k: int(float(panel.get(k))) for k in ("x", "y", "width", "height")}
                        check(fixed_native == expected["fixed"], fixed_native)
                    native.append({"offset_y": state["offset_y"], "id": action["id"], "visible": expected["visible"], "fixed": fixed_native})
                    if index == 1:
                        for command_, error in [
                            ({"command": "click", "revision": first["revision"], "x": 10, "y": 10}, "StaleRevision"),
                            ({"command": "activate", "revision": state["revision"], "id": first["frame"]["actions"][0]["id"]}, "UnknownNavigationAction"),
                            ({"command": "click", "revision": state["revision"], "x": 10, "y": 10}, "NoNavigationHit"),
                            ({"command": "scroll", "revision": first["revision"], "offset_y": 0}, "StaleRevision"),
                        ]:
                            check(receive(child, command_).get("error") == error, command_)
                        if wheel:
                            for cmd, error in [
                                (scroll_command(first["revision"], 0, -160, 10, 10), "StaleRevision"),
                                (scroll_command(state["revision"], 0, -160, 450, 0), "InvalidScrollPointer"),
                                (scroll_command(state["revision"], 0, -160, 0, 240), "InvalidScrollPointer"),
                                ({**scroll_command(state["revision"], 0, -160, 10, 10), "offset_y": 0}, "InvalidJourneyCommand"),
                                ({"command": "wheel", "revision": state["revision"], "y": 0, "delta_y": -160}, "InvalidJourneyCommand"),
                            ]:
                                check(receive(child, cmd).get("error") == error, cmd)
                        check(receive(child, {"command": "current"}) == state and requests == [PATH, CSS], "rejected command changed publication")
                        stale_checked = True
                check(native[1]["id"] == native[2]["id"] == native[3]["id"], "middle link identity changed with clipping")
                unchanged = receive(child, scroll_command(state["revision"], -700, -2147483648, 1, 1))
                check(unchanged == state, "no-op did not retain revision")
                state = receive(child, scroll_command(state["revision"], 340, 340, 30, 10))
                landed = receive(child, {"command": "click", "revision": state["revision"], "x": 30, "y": 10})
                check(landed.get("path") == DEST and landed["back"] and requests == chrome_requests[:4], landed)
                native_history = [native_row(landed)]
                current = landed
                for step, prefix_len in (("back", 6), ("forward", 8)):
                    previous = current
                    current = receive(child, {"command": step, "revision": previous["revision"]})
                    check(current["revision"] == previous["revision"] + 1 and current["offset_y"] == 0 and
                          requests == chrome_requests[:prefix_len], current)
                    check(receive(child, {"command": "activate", "revision": state["revision"], "id": native[3]["id"]}).get("error") == "StaleRevision", current)
                    check(receive(child, {"command": "activate", "revision": current["revision"], "id": native[3]["id"]}).get("error") == "UnknownNavigationAction", current)
                    check(receive(child, {"command": "current"}) == current and requests == chrome_requests[:prefix_len], requests)
                    native_history.append(native_row(current))
                check(native_history == chrome_history, (native_history, chrome_history))
                child.stdin.close()
                check(child.wait(timeout=8) == 0, "native exit")
            return {"source_sha256": digest(source), "css_sha256": digest(css), "chrome": chrome,
                    "native": native, "requests": requests.copy(), "stale_checked": stale_checked,
                    "manual_history": {"chrome": chrome_history, "native": native_history, "requests": chrome_requests},
                    "chromium_default_history": default_history,
                    "wheel": [dict(delta_y=d, x=x, y=y) for _, d, x, y, _ in steps] if wheel else None}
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
        report["fixed_controls"] = {name: run_fixture(args, browser, True, refusal=name) for name in ("overlap", "off_viewport", "fixed_text")}
        report["wheel"] = {name: run_fixture(args, browser, fixed, wheel=True) for name, fixed in (("flow", False), ("fixed", True))}
        report["native_sha256"] = digest(Path(args.native).read_bytes())
        report["chromium_sha256"] = CHROME
        report["font_sha256"] = FONT
    Path(args.output).write_text(json.dumps(report, indent=2, sort_keys=True) + "\n")


if __name__ == "__main__":
    main()
