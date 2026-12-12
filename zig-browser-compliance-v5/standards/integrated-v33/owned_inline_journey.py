"""Exact older and current authored inputs through the same production CLI."""
import argparse
from contextlib import contextmanager
import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import subprocess
import threading

from playwright.sync_api import sync_playwright

from product_journey import CASES, CHROME, CSS, FONT, JS, REVISION, START, check, digest, document, fixture, receive, reference, native_fills


@contextmanager
def older():
    path = "/docs/alternate.html"
    listener = """const target = document.getElementById("target");
target.addEventListener("click", () => { target.href = "alternate.html"; });"""
    html = document("Next", "<script>" + listener + '\ntarget.textContent = "Ready";</script>')
    css = b"a{display:block;width:120px;height:28px;color:#112233;text-decoration:none}"
    routes = {START: ("text/html", html), path: ("text/html", document("Alternate")), CSS: ("text/css", css)}
    requests = []

    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            requests.append(self.path)
            mime, body = routes.get(self.path, ("text/plain", b"unlisted"))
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
            yield server.server_port, requests, {path: digest(body) for path, (_, body) in routes.items()}, routes
        finally:
            server.shutdown()
            thread.join()


def base(args, port):
    return [args.native, str(port), "--document-path", START, "--local-journey", "--font-regular", args.font_regular]


def pinned(args, port, assets, path, sheet):
    return base(args, port) + ["--owned-inline-route", START, assets[START], CSS, assets[CSS],
                              "--owned-static-route", path, assets[path], sheet, assets[sheet]]


def command(child, frame, operation, **extra):
    return receive(child, {"command": operation, "revision": frame["revision"], **extra})


def rendered_link(row):
    frame = row["frame"]
    action, = frame["actions"]
    color, = set(native_fills(frame))
    return {"path": row["path"], "link": [action["name"], action["href"], action["rect"], color]}


def chrome_old(browser, port, requests, routes):
    origin = f"http://127.0.0.1:{port}"
    with browser.new_context(service_workers="block", viewport={"width": 450, "height": 240}, device_scale_factor=1) as context:
        context.route("**/*", lambda route: route.continue_() if route.request.method == "GET" and route.request.url in {origin + path for path in routes} else route.abort())
        page = context.new_page()
        check(page.goto(origin + START).ok, "older inline page")
        target = page.locator("#target")
        box = target.bounding_box()
        point = {"x": int(box["x"] + box["width"] / 2), "y": int(box["y"] + box["height"] / 2)}
        check(target.evaluate("(a,[x,y])=>document.elementFromPoint(x,y)===a", list(point.values())), point)
        values = [chrome_row(page, origin)]
        with page.expect_navigation(wait_until="load"):
            page.mouse.click(point["x"], point["y"])
        values.append(chrome_row(page, origin))
        page.go_back(wait_until="load")
        values.append(chrome_row(page, origin))
        page.go_forward(wait_until="load")
        values.append(chrome_row(page, origin))
        return values, point, requests.copy()


def chrome_row(page, origin):
    anchor = page.locator("#target")
    rgb = anchor.evaluate("a=>getComputedStyle(a).color")
    color = "#" + "".join(f"{int(c):02x}" for c in rgb.removeprefix("rgb(").removesuffix(")").split(", "))
    return {"path": page.url.removeprefix(origin), "link": [anchor.inner_text(), anchor.get_attribute("href"), anchor.bounding_box(), color]}


def cases(args, browser):
    output = {}
    with older() as (port, requests, assets, routes):
        path = "/docs/alternate.html"
        baseline = json.loads(Path(__file__).with_name("product-journey-e5e9da5.json").read_text())["cases"]["inline"]["routes_sha256"]
        check(all(baseline[key] == value for key, value in assets.items()), assets)
        chrome, point, chrome_requests = chrome_old(browser, port, requests, assets)
        requests.clear()
        cmd = pinned(args, port, assets, path, CSS)
        with subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE) as child:
            first = receive(child)
            native = [rendered_link(first)]
            check(native == chrome[:1], native)
            stale = command(child, {"revision": first["revision"] + 1}, "click", **point)
            check(stale["error"] == "StaleRevision", stale)
            missed = command(child, first, "click", x=0, y=0)
            check(missed["error"] == "NoNavigationHit", missed)
            check(requests == [START, CSS], requests)
            landed = command(child, first, "click", **point)
            native.append(rendered_link(landed))
            back = command(child, landed, "back")
            native.append(rendered_link(back))
            forward = command(child, back, "forward")
            native.append(rendered_link(forward))
            child.stdin.close()
            check(child.wait(timeout=8) == 0, "owned journey exit")
        check(native == chrome, {"native": native, "chrome": chrome})
        check(requests == chrome_requests, {"native": requests, "chrome": chrome_requests})
        output["older"] = {"chrome": chrome, "native": native, "requests": requests.copy(), "digests": assets}
        requests.clear()
        bad_doc = pinned(args, port, {**assets, START: "0" * 64}, path, CSS)
        failed = subprocess.run(bad_doc, input=b"", capture_output=True, timeout=8)
        check(failed.returncode != 0 and not failed.stdout and b"InvalidOwnedJourneyDocument" in failed.stderr and requests == [START], requests)
        requests.clear()
        bad_css = pinned(args, port, {**assets, CSS: "0" * 64}, path, CSS)
        failed = subprocess.run(bad_css, input=b"", capture_output=True, timeout=8)
        check(failed.returncode != 0 and not failed.stdout and b"InvalidOwnedJourneyStylesheet" in failed.stderr and requests == [START, CSS], requests)
        requests.clear()
        with subprocess.Popen(base(args, port), stdin=subprocess.PIPE, stdout=subprocess.PIPE) as child:
            plain = receive(child)
            check(rendered_link(plain)["link"][0] == "Next", plain)
            child.stdin.close()
            check(child.wait(timeout=8) == 0, "inert journey exit")
        requests.clear()
        unlisted = "/docs/unrelated.html"
        with subprocess.Popen(pinned(args, port, {**assets, unlisted: assets[path]}, unlisted, CSS),
                              stdin=subprocess.PIPE, stdout=subprocess.PIPE) as child:
            start = receive(child)
            refusal = command(child, start, "click", **point)
            check(refusal["error"] == "UnlistedOwnedJourneyRoute" and requests == [START, CSS], refusal)
            check(receive(child, {"command": "current"}) == start, "unlisted route changed publication")
            child.stdin.close()
            check(child.wait(timeout=8) == 0, "unlisted route exit")
        requests.clear()
        with subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE) as child:
            start = receive(child)
            landed = command(child, start, "click", **point)
            original = routes[START]
            try:
                routes[START] = (original[0], original[1] + b" ")
                refused = command(child, landed, "back")
                check(refused.get("error") == "InvalidOwnedJourneyDocument", refused)
                check(requests == [START, CSS, path, CSS, START], requests)
                check(receive(child, {"command": "current"}) == landed, "failed Back changed publication")
            finally:
                routes[START] = original
            back = command(child, landed, "back")
            check(back["revision"] == landed["revision"] + 1 and rendered_link(back) == chrome[2], back)
            check(requests == [START, CSS, path, CSS, START, START, CSS], requests)
            child.stdin.close()
            check(child.wait(timeout=8) == 0, "retried Back exit")
        output["controls"] = {"failed_back_retains_current_frame_then_retries": True, "unlisted_destination_never_fetched": True, "digest_refused_before_css_fetch": True, "wrong_css_zero_output": True, "default_profile_inert": True,
                              "stale_and_missed_hits_no_requests": True}
    # An explicit HTML and CSS pin authenticates bytes, not a new resource
    # class. Keep the external classic-script frontier visible and fail
    # closed rather than losing the script or fetching it without authority.
    with fixture(CASES["external"]) as (port, requests, assets):
        path, sheet = "/docs/nested/alternate.html", "/docs/nested/theme.css"
        chrome, _ = reference(browser, f"http://127.0.0.1:{port}", requests, assets, "external")
        check(JS in requests and chrome[4] == ["Ready", "next.html"], chrome)
        chrome_requests = requests.copy()
        requests.clear()
        held = subprocess.run(pinned(args, port, assets, path, sheet),
                              input=b"", capture_output=True, timeout=8)
        check(held.returncode != 0 and not held.stdout and b"InlineMarkup" in held.stderr, held.stderr)
        check(requests == [START, CSS], requests)
        output["external_without_script_authority"] = {
            "chrome_initial_label_and_href": chrome[4],
            "chrome_requests": chrome_requests,
            "native_requests": requests.copy(),
            "native_error": "InlineMarkup",
            "native_stdout_bytes": 0,
            "history": "not reached",
            "digests": assets,
        }
    for case, expected in (("inline", "Ready"), ("listener_only", "Next")):
        with fixture(CASES[case]) as (port, requests, assets):
            path, sheet = "/docs/nested/alternate.html", "/docs/nested/theme.css"
            chrome, point = reference(browser, f"http://127.0.0.1:{port}", requests, assets, case)
            requests.clear()
            with subprocess.Popen(pinned(args, port, assets, path, sheet), stdin=subprocess.PIPE, stdout=subprocess.PIPE) as child:
                first = receive(child)
                visible = rendered_link(first)
                check(visible["link"][:2] == [expected, "next.html"], visible)
                check(visible["link"][2:] == [chrome[3][0], chrome[3][1][0]], visible)
                bad = command(child, first, "activate", id=first["frame"]["actions"][0]["id"])
                check(bad.get("error") == "InvalidAnchorHref", bad)
                check(requests == [START, CSS, path, sheet], requests)
                check(receive(child, {"command": "current"}) == first, "failed candidate publication")
                retry = command(child, first, "click", **point)
                check(retry.get("error") == "InvalidInlineState", retry)
                check(requests == [START, CSS, path, sheet], requests)
                check(receive(child, {"command": "current"}) == first, "consumed owner changed publication")
                child.stdin.close()
                check(child.wait(timeout=8) == 0, "owned journey exit")
            output[case] = {"native_first": visible, "native_requests": requests.copy(), "error": bad["error"],
                            "chrome_destination": chrome[5], "history": "not reached", "digests": assets,
                            "consumed_owner_retry_without_fetch": True}
    return output


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for param in ("native", "chromium", "font-regular", "output"):
        parser.add_argument("--" + param, required=True)
    args = parser.parse_args()
    check(digest(Path(args.chromium).read_bytes()) == CHROME, "Chromium SHA mismatch")
    check(digest(Path(args.font_regular).read_bytes()) == FONT, "font SHA mismatch")
    with sync_playwright() as p:
        browser = p.chromium.launch(executable_path=args.chromium, chromium_sandbox=True, headless=True)
        cdp = browser.new_browser_cdp_session()
        check(cdp.send("Browser.getVersion")["revision"] == REVISION, "Chromium revision mismatch")
        report = {"scope": "exact authored trusted loopback fixture only", "cases": cases(args, browser),
                  "native_sha256": hashlib.sha256(Path(args.native).read_bytes()).hexdigest(),
                  "chromium_sha256": CHROME, "font_sha256": FONT, "reference_revision": REVISION}
    Path(args.output).write_text(json.dumps(report, indent=2, sort_keys=True) + "\n")


if __name__ == "__main__":
    main()
