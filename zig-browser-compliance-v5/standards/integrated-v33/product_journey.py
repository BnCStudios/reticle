"""Authored local Chrome differential, not site/WPT credit.

No injected listeners or style patches. Compare one production journey process per
case; stop at the first observable difference. No claim about internal DOM, glyph
pixels, back-forward cache semantics or the full event stream.
"""
import argparse
from contextlib import contextmanager
import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import selectors
import subprocess
import threading
import xml.etree.ElementTree as ET

from playwright.sync_api import sync_playwright

CHROME = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
REVISION = "@03768130ff041b65ae5b9ec12e4f1902756ffb44"
FONT = "89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d"
START = "/docs/index.html"
CSS = "/docs/theme.css"
JS = "/docs/app.js"
NEXT = "/docs/next.html"
ALT = "/docs/nested/alternate.html"
ALT_CSS = "/docs/nested/theme.css"
NEXT_CSS = "/docs/next.css"
LISTEN = """const target = document.getElementById("target");
target.addEventListener("click", () => { target.href = "nested/alternate.html"; });"""
MUTATE = LISTEN + '\ntarget.textContent = "Ready";'
CASES = {
    "static": "",
    "inline": "<script>" + MUTATE + "</script>",
    "external": '<script src="app.js"></script>',
    "listener_only": "<script>" + LISTEN + "</script>",
}
STAGES = ("document", "linked_css", "script_requests", "action_box_and_color",
          "action_label_and_href", "click_destination", "back", "forward")


def check(condition, evidence):
    if not condition:
        raise ValueError(evidence)


def digest(data):
    return hashlib.sha256(data).hexdigest()


def document(label, script="", href="next.html", css="theme.css"):
    return (f'<!doctype html><html><head><link rel="stylesheet" href="{css}"></head>'
            f'<body><a id="target" href="{href}">{label}</a>{script}</body></html>').encode()


@contextmanager
def fixture(script):
    routes = {
        START: ("text/html", document("Next", script)),
        NEXT: ("text/html", document("Default", href="nested/alternate.html", css="next.css")),
        ALT: ("text/html", document("Alternate", href="../next.html")),
        CSS: ("text/css", b"a{display:block;width:120px;height:28px;color:#112233;text-decoration:none}"),
        NEXT_CSS: ("text/css", b"a{display:block;width:104px;height:30px;color:#445566;text-decoration:none}"),
        ALT_CSS: ("text/css", b"a{display:block;width:108px;height:32px;color:#224466;text-decoration:none}"),
        JS: ("text/javascript", MUTATE.encode()),
    }
    requests = []

    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            mime, body = routes.get(self.path, ("text/plain", b"unexpected"))
            requests.append(self.path)
            self.send_response(200 if self.path in routes else 404)
            self.send_header("Content-Type", mime)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, *_):
            pass

    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        thread = threading.Thread(target=server.serve_forever, args=(0.04,), daemon=True)
        thread.start()
        try:
            yield server.server_port, requests, {p: digest(body) for p, (_, body) in routes.items()}
        finally:
            server.shutdown()
            thread.join()


def chrome_link(action):
    color = action.evaluate("a=>getComputedStyle(a).color")
    check(color.startswith("rgb(") and color.endswith(")"), color)
    rgb = tuple(map(int, color[4:-1].split(", ")))
    check(len(rgb) == 3 and all(0 <= x <= 255 for x in rgb), color)
    return [action.inner_text(), action.get_attribute("href"), action.bounding_box(),
            "#" + "".join(f"{channel:02x}" for channel in rgb)]


def reference(browser, origin, requests, assets, case):
    errors = []
    with browser.new_context(service_workers="block", viewport={"width": 450, "height": 240},
                             device_scale_factor=1) as context:
        def route(r):
            if r.request.method == "GET" and r.request.url in {origin + p for p in assets}:
                return r.continue_()
            errors.append(r.request.url)
            r.abort()

        context.route("**/*", route)
        page = context.new_page()
        page.set_default_timeout(6000)
        page.on("pageerror", lambda exc: errors.append(str(exc)))
        check(page.goto(origin + START).ok, "Chrome navigation")
        initial = requests.copy()
        check(sorted(initial) == sorted([START, CSS] + ([JS] if case == "external" else [])), initial)
        action = page.locator("#target")
        box = action.bounding_box()
        x, y = [int(box[pos] + box[dim] / 2) for pos, dim in (("x", "width"), ("y", "height"))]
        check(action.evaluate("(a,[x,y])=>document.elementFromPoint(x,y)===a", [x, y]), box)
        color = action.evaluate("a=>getComputedStyle(a).color")
        label = action.inner_text()
        href = action.get_attribute("href")
        check(color == "rgb(17, 34, 51)" and href == "next.html", (color, href))
        check(label == ("Ready" if case in ("inline", "external") else "Next"), label)
        stages = [START, [CSS], sorted(set(initial) - {START, CSS}),
                  [box, ["#112233"]], [label, href]]
        with page.expect_navigation(wait_until="load"):
            page.mouse.click(x, y)
        for step, expected in ((None, NEXT if case == "static" else ALT),
                               (page.go_back, START), (page.go_forward, NEXT if case == "static" else ALT)):
            if step:
                step(wait_until="load")
            check(page.url == origin + expected, page.url)
            stages.append({"path": expected, "link": chrome_link(page.locator("#target"))})
        check(not errors, errors)
        return stages, {"x": x, "y": y}


def receive(child, command=None):
    if command:
        child.stdin.write(json.dumps(command, separators=(",", ":")).encode() + b"\n")
        child.stdin.flush()
    with selectors.DefaultSelector() as selector:
        selector.register(child.stdout, selectors.EVENT_READ)
        check(selector.select(timeout=8), "CLI timeout")
        line = child.stdout.readline()
    check(line, "CLI exited before publishing frame")
    return json.loads(line)


def native_fills(frame):
    glyphs = ET.fromstring(frame["svg"]).findall(".//*[@data-kind='trusted-glyph']")
    return sorted({glyph.get("fill") for glyph in glyphs})


def observations(child, requests, point):
    row = receive(child)
    yield row.get("path") if requests[:1] == [START] else requests[:1]
    yield [p for p in requests if p == CSS]
    yield sorted(p for p in requests[1:] if p != CSS)
    frame = row["frame"]
    check(frame["viewport"] == {"width": 450, "height": 240}, frame["viewport"])
    if len(frame["actions"]) != 1:
        yield {"actions": len(frame["actions"])}
        return
    action = frame["actions"][0]
    yield [action["rect"], native_fills(frame)]
    yield [action["name"], action["href"]]
    for name in ("click", "back", "forward"):
        payload = point if name == "click" else {}
        row = receive(child, {"command": name, "revision": row["revision"], **payload})
        if "error" in row:
            yield row
            continue
        frame = row["frame"]
        actions = frame["actions"]
        if len(actions) != 1:
            yield {"path": row["path"], "actions": len(actions)}
            continue
        action = actions[0]
        fills = native_fills(frame)
        yield {"path": row["path"], "link": [action["name"], action["href"], action["rect"],
                                               fills[0] if len(fills) == 1 else fills]}


def compare(browser, args, case):
    with fixture(CASES[case]) as (port, requests, assets):
        ref, point = reference(browser, f"http://127.0.0.1:{port}", requests, assets, case)
        chrome_requests = requests.copy()
        requests.clear()
        rows = [{"stage": key, "chrome": value, "status": "not_reached"}
                for key, value in zip(STAGES, ref, strict=True)]
        first = None
        cmd = [args.native, str(port), "--document-path", START, "--local-journey",
               "--font-regular", args.font_regular]
        with subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE) as child:
            try:
                stream = observations(child, requests, point)
                for row in rows:
                    row["native"] = next(stream)
                    if row["native"] != row["chrome"]:
                        row["status"] = "different"
                        first = row["stage"]
                        break
                    row["status"] = "match"
                child.stdin.close()
                check(child.wait(timeout=6) == 0, "native process failed")
            finally:
                if child.poll() is None:
                    child.kill()
        return {"first_difference": first, "routes_sha256": assets, "input": point,
                "chrome_requests": chrome_requests, "native_requests": requests, "stages": rows}


def main():
    p = argparse.ArgumentParser(description=__doc__)
    for name in ("native", "chromium", "font-regular", "output"):
        p.add_argument("--" + name, required=True, type=Path)
    p.add_argument("--strict", action="store_true", help="Require every script and control case to match")
    args = p.parse_args()
    args.native = args.native.resolve()
    check(digest(args.chromium.read_bytes()) == CHROME, "wrong Chromium")
    check(digest(args.font_regular.read_bytes()) == FONT, "wrong font")
    with sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=str(args.chromium.resolve()), chromium_sandbox=True)
        version = browser.new_browser_cdp_session().send("Browser.getVersion")
        check(version["revision"] == REVISION, version)
        cases = {name: compare(browser, args, name) for name in CASES}
        browser.close()
    result = {"schema": 2, "profile": "--local-journey", "scope": "authored-local-observations-only",
              "native_sha256": digest(args.native.read_bytes()), "chromium_sha256": CHROME,
              "revision": REVISION, "font_sha256": FONT, "cases": cases}
    args.output.write_text(json.dumps(result, indent=2, sort_keys=True) + "\n")
    for name, case in cases.items():
        print(name, case["first_difference"] or "matched observed stages")
    if cases["static"]["first_difference"] or (args.strict and any(c["first_difference"] for c in cases.values())):
        raise SystemExit(1)


if __name__ == "__main__":
    main()
