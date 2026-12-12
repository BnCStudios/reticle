"""One exact classic script per explicitly trusted linked loopback page."""
from argparse import ArgumentParser
from collections import Counter
from contextlib import contextmanager
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import subprocess
from threading import Thread

from owned_inline_journey import chrome_row, command, rendered_link
from product_journey import CHROME, FONT, REVISION, check, digest, document, receive

A, B, C = "/docs/index.html", "/docs/nested/step.html", "/docs/final.html"
AS, BS, CS = "/docs/start.css", "/docs/nested/theme.css", "/docs/final.css"
AJ, BJ = "/docs/app.js", "/docs/nested/app.js"


def script(label, route):
    return (f'const anchor = document.getElementById("target"); anchor.textContent="{label}";'
            f'anchor.addEventListener("click", () => {{ anchor.href="{route}"; }});').encode()


def sheet(width, height, color):
    return f"a{{display:block;width:{width}px;height:{height}px;color:{color};text-decoration:none}}".encode()


ROUTES = {
    A: ("text/html", document("Book pending", '<script src="app.js"></script>', href="final.html", css="start.css")),
    B: ("text/html", document("Draft pending", '<script src="app.js"></script>', href="alternate.html")),
    C: ("text/html", document("All done", href="index.html", css="final.css")),
    AS: ("text/css", sheet(120, 28, "#112233")),
    BS: ("text/css", sheet(148, 33, "#265383")),
    CS: ("text/css", sheet(104, 31, "#225544")),
    AJ: ("text/javascript", script("Book ready", "nested/step.html")),
    BJ: ("text/javascript", script("Draft ready", "/docs/final.html")),
}
STEPS = ("click", "reload", "click", "back", "reload", "forward", "back", "back", "forward")
DOCS = (A, B, B, C, B, B, C, B, A, B)
REQUESTS = {A: [A, AS, AJ], B: [B, BS, BJ], C: [C, CS]}


@contextmanager
def serve():
    routes = dict(ROUTES)
    wire = []

    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            mime, body = routes.get(self.path, ("text/plain", b""))
            status = 200 if self.path in routes else 404
            wire.append(self.path)
            self.send_response(status)
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Type", mime)
            self.send_header("Content-Length", str(len(body)))
            self.end_headers()
            if body:
                self.wfile.write(body)

        def log_message(self, *_):
            pass

    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        thread = Thread(target=server.serve_forever, kwargs={"poll_interval": 0.04}, daemon=True)
        thread.start()
        try:
            yield server.server_port, routes, wire
        finally:
            server.shutdown()
            thread.join()


def bound(exe, port, font):
    return [exe, str(port), "--document-path", A, "--local-journey", "--font-regular", font]


def pin(route, css, body=None):
    return [route, digest(ROUTES[route][1] if body is None else body), css, digest(ROUTES[css][1])]


def opts(exe, port, font, alternate_html=None):
    return bound(exe, port, font) + [
        "--owned-classic-route", *pin(A, AS), AJ, digest(ROUTES[AJ][1]), str(len(ROUTES[AJ][1])),
        "--owned-classic-route", *pin(B, BS, alternate_html), BJ, digest(ROUTES[BJ][1]), str(len(ROUTES[BJ][1])),
        "--owned-static-route", *pin(C, CS),
    ]


def expect_states(states):
    check(tuple(v["path"] for v in states) == DOCS, states)
    check(states[1] == states[2] == states[4] == states[5] == states[7] == states[9], states)
    check(states[0] == states[8] and states[3] == states[6], states)
    check([states[i]["link"][0] for i in (0, 1, 3)] == ["Book ready", "Draft ready", "All done"], states)
    check([states[i]["link"][2]["width"] for i in (0, 1, 3)] == [120, 148, 104], states)
    check([states[i]["link"][3] for i in (0, 1, 3)] == ["#112233", "#265383", "#225544"], states)


def reference(exe):
    from playwright.sync_api import sync_playwright

    assert digest(exe.read_bytes()) == CHROME
    with serve() as (port, routes, wire), sync_playwright() as pw:
        origin = f"http://127.0.0.1:{port}"
        browser = pw.chromium.launch(executable_path=exe, chromium_sandbox=True,
                                     args=["--disable-background-networking", "--disable-sync"])
        assert browser.new_browser_cdp_session().send("Browser.getVersion")["revision"] == REVISION
        ctx = browser.new_context(service_workers="block", viewport={"width": 450, "height": 240}, device_scale_factor=1)
        outside, errors = [], []

        def route(r):
            if r.request.method == "GET" and r.request.url in {origin + p for p in routes}:
                r.continue_()
            else:
                outside.append(r.request.url)
                r.abort()

        ctx.route("**/*", route)
        page = ctx.new_page()
        page.on("pageerror", lambda err: errors.append(str(err)))
        page.goto(origin + A, wait_until="load")
        states = [chrome_row(page, origin)]
        groups = [wire[:]]
        points = []
        for op in STEPS:
            start = len(wire)
            if op == "click":
                link = page.locator("#target")
                box = link.bounding_box()
                point = {"x": int(box["x"] + box["width"] / 2), "y": int(box["y"] + box["height"] / 2)}
                assert link.evaluate("(a,[x,y]) => document.elementFromPoint(x,y)===a", list(point.values()))
                points.append(point)
                with page.expect_navigation(wait_until="load"):
                    page.mouse.click(point["x"], point["y"])
            elif op == "reload":
                page.reload(wait_until="load")
            else:
                getattr(page, "go_" + op)(wait_until="load")
            states.append(chrome_row(page, origin))
            groups.append(wire[start:])
        check(not outside and not errors, (outside, errors))
        browser.close()
    expect_states(states)
    for path, stage in zip(DOCS, groups, strict=True):
        want = REQUESTS[path]
        assert stage and stage[0] == want[0] and Counter(stage[1:]) == Counter(want[1:]), (path, stage)
    return {"states": states, "requests": groups, "click_points": points}


def native(exe, font, points):
    assert digest(font.read_bytes()) == FONT
    with serve() as (port, _, wire), subprocess.Popen(opts(exe, port, font), stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                                      stderr=subprocess.PIPE) as child:
        frame = receive(child)
        states = [rendered_link(frame)]
        groups = [wire[:]]
        hits = iter(points)
        for idx, op in enumerate(STEPS, 2):
            start = len(wire)
            frame = command(child, frame, op, **(next(hits) if op == "click" else {}))
            assert frame["revision"] == idx and "error" not in frame, frame
            if idx in (5, 6):
                assert frame["forward"], frame
            states.append(rendered_link(frame))
            groups.append(wire[start:])
        child.stdin.close()
        assert child.wait(timeout=8) == 0 and not child.stderr.read()
    expect_states(states)
    assert groups == [REQUESTS[p] for p in DOCS], groups
    return {"states": states, "requests": groups}


def controls(exe, font):
    with serve() as (port, routes, wire):
        cmd = opts(exe, port, font)
        script_b_index = cmd.index(BJ)
        invalid = {}
        for label, extra in (("mixed_legacy", ["--owned-classic-script", AJ, digest(ROUTES[AJ][1]), "13"]),
                             ("conditional", ["--revalidate-local"]), ("scroll", ["--owned-scroll"])):
            invalid[label] = cmd + extra
        for label, route in (("css_collision", BS), ("doc_collision", A), ("external_origin", "https://unreached.invalid/app.js"),
                             ("same_route_conflicting_pin", AJ)):
            bad = cmd[:]
            bad[script_b_index] = route
            invalid[label] = bad
        for name, argv in invalid.items():
            p = subprocess.run(argv, input=b"", capture_output=True, timeout=8)
            assert p.returncode and not p.stdout and not wire, (name, p, wire)

        with subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE) as child:
            first = receive(child)
            ready = rendered_link(first)
            wire.clear()
            altered = ROUTES[BJ][1].replace(b"Draft", b"Other")
            assert len(altered) == len(ROUTES[BJ][1]) and altered != ROUTES[BJ][1]
            routes[BJ] = ("text/javascript", altered)
            failed = command(child, first, "activate", id=first["frame"]["actions"][0]["id"])
            assert failed.get("error") and failed["revision"] == first["revision"]
            assert wire == REQUESTS[B] and receive(child, {"command": "current"}) == first
            routes[BJ] = ROUTES[BJ]
            renewed = command(child, first, "reload")
            assert rendered_link(renewed) == ready and wire[-3:] == REQUESTS[A]
            second = command(child, renewed, "activate", id=renewed["frame"]["actions"][0]["id"])
            assert rendered_link(second)["link"][0] == "Draft ready"
            back = command(child, second, "back")
            assert back["forward"] and rendered_link(back) == ready
            routes[BJ] = ("text/javascript", altered)
            denied_forward = command(child, back, "forward")
            assert denied_forward.get("error") and denied_forward["revision"] == back["revision"]
            assert receive(child, {"command": "current"}) == back and wire[-3:] == REQUESTS[B]
            routes[BJ] = ROUTES[BJ]
            forward = command(child, back, "forward")
            assert rendered_link(forward) == rendered_link(second)
            child.stdin.close()
            assert child.wait(timeout=8) == 0 and not child.stderr.read()

        cases = {
            "unexpected_src": ROUTES[B][1].replace(b'src="app.js"', b'src="other.js"'),
            "async": ROUTES[B][1].replace(b'<script ', b'<script async '),
            "module": ROUTES[B][1].replace(b'<script ', b'<script type="module" '),
            "crossorigin": ROUTES[B][1].replace(b'<script ', b'<script crossorigin="use-credentials" '),
        }
        for name, document_bytes in cases.items():
            routes[B] = ("text/html", document_bytes)
            wire.clear()
            with subprocess.Popen(opts(exe, port, font, document_bytes), stdin=subprocess.PIPE, stdout=subprocess.PIPE,
                                  stderr=subprocess.PIPE) as child:
                first = receive(child)
                refused = command(child, first, "activate", id=first["frame"]["actions"][0]["id"])
                assert refused.get("error") and refused["revision"] == first["revision"], (name, refused)
                assert wire == REQUESTS[A] + [B, BS] and receive(child, {"command": "current"}) == first, (name, wire)
                child.stdin.close()
                assert child.wait(timeout=8) == 0 and not child.stderr.read()
        wire.clear()
        with subprocess.Popen(bound(exe, port, font), stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE) as child:
            observed = rendered_link(receive(child))
            assert observed["link"][0] == "Book pending" and wire == [A, AS]
            child.stdin.close()
            assert child.wait(timeout=8) == 0 and not child.stderr.read()
        # A previously passive document cannot borrow the descendant's
        # pin; an ordinary click grants exactly the newly selected entry.
        wire.clear()
        passive_a = document("Book passive", href="nested/step.html", css="start.css")
        routes[A], routes[B] = ("text/html", passive_a), ROUTES[B]
        passive_first = bound(exe, port, font) + [
            "--owned-static-route", *pin(A, AS, passive_a),
            "--owned-classic-route", *pin(B, BS), BJ, digest(ROUTES[BJ][1]), str(len(ROUTES[BJ][1])),
            "--owned-static-route", *pin(C, CS),
        ]
        with subprocess.Popen(passive_first, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE) as child:
            first = receive(child)
            assert rendered_link(first)["link"][0] == "Book passive" and wire == [A, AS]
            linked = command(child, first, "activate", id=first["frame"]["actions"][0]["id"])
            assert rendered_link(linked)["link"][0] == "Draft ready" and wire == [A, AS] + REQUESTS[B]
            child.stdin.close()
            assert child.wait(timeout=8) == 0 and not child.stderr.read()
    return {"pretransport_invalid": list(invalid), "pinned_markup_held_before_script_fetch": list(cases),
            "entry_preparation_rollback": failed["error"], "forward_rollback": denied_forward["error"],
            "ordinary_inert": True, "passive_entry_no_script_request": True, "linked_entry_own_script": True}


def prior(exe, font):
    with serve() as (port, _, wire):
        p = subprocess.run(opts(exe, port, font), input=b"", capture_output=True, timeout=8)
        assert p.returncode and not p.stdout and not wire
        return {"wire": wire, "stderr": p.stderr.decode().splitlines()[-1]}


if __name__ == "__main__":
    p = ArgumentParser(description=__doc__)
    for name in ("native", "prior-native", "chromium", "font"):
        p.add_argument("--" + name, type=Path)
    args = p.parse_args()
    assert args.native or args.prior_native or args.chromium
    report = {"routes_sha256": {route: digest(resource[1]) for route, resource in ROUTES.items()}}
    if args.chromium:
        report["chromium"] = reference(args.chromium.resolve(strict=True))
    if args.prior_native:
        report["prior_native"] = prior(args.prior_native.resolve(strict=True), args.font.resolve(strict=True))
    if args.native:
        exe, font = args.native.resolve(strict=True), args.font.resolve(strict=True)
        points = report.get("chromium", {}).get("click_points", [{"x": 68, "y": 22}, {"x": 82, "y": 24}])
        report["native"] = native(exe, font, points)
        report["controls"] = controls(exe, font)
        if args.chromium:
            assert report["native"]["states"] == report["chromium"]["states"]
    print(json.dumps(report, indent=2, sort_keys=True))
