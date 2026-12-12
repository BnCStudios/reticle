"""Real closed-loopback 304 + pinned history, viewport and style qualification."""
from argparse import ArgumentParser
from contextlib import contextmanager
from hashlib import sha256
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import selectors
import subprocess
from threading import Thread

from owned_reload import BODY, CHROME_SHA, CLOSING, CSS, HEAD, INITIAL, NEXT, RESIZED, START, STYLE, native_state

SMALL = {"width": 360, "height": 480}
NEXT_BODY = BODY.replace(b'next.html', b'index.html').replace(b'>Start<', b'>Landed<').replace(b'>End<', b'>Return<')
DOCUMENTS = {START: HEAD + BODY + CLOSING, NEXT: HEAD + NEXT_BODY + CLOSING}
TAG = '"authored-style-1"'
STOCK_PAINT = "#527394"


def digest(body):
    return sha256(body).hexdigest()


class Witness:
    def __init__(self):
        self.documents = dict(DOCUMENTS)
        self.css = STYLE
        self.tag = TAG
        self.force_304 = False
        self.no_store = False
        self.wire = []


@contextmanager
def serve():
    state = Witness()

    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            route = self.path
            validator = self.headers.get("If-None-Match")
            if route in state.documents:
                mime, contents, status, etag, policy = "text/html; charset=utf-8", state.documents[route], 200, None, "no-cache"
            elif route == CSS:
                ordinary_304 = validator == state.tag
                status = 304 if ordinary_304 or state.force_304 else 200
                mime, contents = "text/css; charset=utf-8", b"" if status == 304 else state.css
                etag = '"wrong"' if state.force_304 else state.tag
                policy = "no-store" if state.no_store else "no-cache"
            else:
                state.wire.append([route, validator, 404, 0])
                self.send_response(404)
                self.send_header("Content-Length", "0")
                self.end_headers()
                return
            state.wire.append([route, validator, status, len(contents)])
            self.send_response(status)
            self.send_header("Cache-Control", policy)
            if etag is not None:
                self.send_header("ETag", etag)
            if status == 200:
                self.send_header("Content-Type", mime)
                self.send_header("Content-Length", str(len(contents)))
            self.end_headers()
            if contents:
                self.wfile.write(contents)

        def log_message(self, *_args):
            pass

    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        t = Thread(target=server.serve_forever, kwargs={"poll_interval": 0.05}, daemon=True)
        t.start()
        try:
            yield server.server_port, state
        finally:
            server.shutdown()
            t.join()


def reference(binary):
    from playwright.sync_api import sync_playwright

    assert digest(binary.read_bytes()) == CHROME_SHA
    with serve() as (port, state), sync_playwright() as pw:
        browser = pw.chromium.launch(executable_path=binary, chromium_sandbox=True, args=[
            "--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1", "--disable-background-networking", "--disable-sync",
        ])
        # No route interceptor (it would disable Chromium's HTTP cache).
        origin = f"http://127.0.0.1:{port}"
        context = browser.new_context(viewport=INITIAL, service_workers="block", device_scale_factor=1)
        page = context.new_page()
        requests = []
        page.on("request", lambda req: requests.append(req.url))

        def view():
            return page.evaluate("""() => {
              const actions = [...document.querySelectorAll('a')].flatMap(e => {
                const r=e.getBoundingClientRect(), x=Math.max(r.x,0), y=Math.max(r.y,0);
                const width=Math.min(innerWidth,r.right)-x, height=Math.min(innerHeight,r.bottom)-y;
                return width > 0 && height > 0 && document.elementFromPoint(x+width/2,y+height/2)===e ?
                  [{name:e.textContent,href:e.getAttribute('href'),rect:{x,y,width,height}}] : [];
              });
              return {path:location.pathname,width:innerWidth,height:innerHeight,offset_y:scrollY,
                max_y:document.scrollingElement.scrollHeight-innerHeight,actions};
            }""")

        def offset(y):
            page.wait_for_function("y => scrollY === y", arg=y)

        def stock_style():
            assert page.locator(".end").evaluate("e => getComputedStyle(e).backgroundColor") == "rgb(82, 115, 148)"
            assert page.locator(".end").evaluate("e => e.getBoundingClientRect().width") == 70

        assert page.goto(origin + START).ok
        page.evaluate("scrollTo(0, 999)")
        offset(440)
        page.set_viewport_size(RESIZED)
        offset(260)
        at_resize = view()
        assert page.reload().ok
        offset(260)
        reloaded = view()
        stock_style()
        assert at_resize == reloaded
        assert [x[:3] for x in state.wire] == [[START, None, 200], [CSS, None, 200],
                                                [START, None, 200], [CSS, TAG, 304]], state.wire
        page.get_by_text("End", exact=True).click()
        page.wait_for_url(origin + NEXT)
        page.evaluate("scrollTo(0, 172)")
        offset(172)
        page.set_viewport_size(SMALL)
        offset(172)
        next_before = view()

        page.go_back()
        page.wait_for_url(origin + START)
        offset(200)
        back = view()
        assert page.reload().ok
        offset(200)
        back_reloaded = view()
        stock_style()
        assert back == back_reloaded
        page.go_forward()
        page.wait_for_url(origin + NEXT)
        offset(172)
        forward = view()
        assert next_before == forward
        assert set(requests) <= {origin + p for p in (*DOCUMENTS, CSS)}, requests
        browser.close()
    return {"reloaded": reloaded, "back_reloaded": back_reloaded, "forward": forward,
            "wire": state.wire}


def args_for(exe, port, font, include_conditional=True):
    flags = [exe, str(port), "--document-path", START, "--local-journey",
             "--font-regular", font, "--owned-scroll", "--owned-auto-restore"]
    if include_conditional:
        flags.append("--revalidate-local")
    for route, html in DOCUMENTS.items():
        flags.extend(("--owned-static-route", route, digest(html), CSS, digest(STYLE)))
    return flags


def old_gate(exe, font):
    with serve() as (port, state):
        proc = subprocess.run(args_for(exe, port, font), input=b"", capture_output=True, timeout=7)
        assert proc.returncode != 0 and not proc.stdout and not state.wire, proc
        assert b"InvalidRevalidatedJourneyScope" in proc.stderr, proc.stderr
        return {"no_requests": True, "stderr": proc.stderr.decode().strip()}


@contextmanager
def journey_client(command):
    with subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE) as child:
        def one(cmd=None, **values):
            if cmd:
                child.stdin.write(json.dumps({"command": cmd, **values}).encode() + b"\n")
                child.stdin.flush()
            with selectors.DefaultSelector() as selector:
                selector.register(child.stdout, selectors.EVENT_READ)
                assert selector.select(7), "CLI did not flush a view"
            raw = child.stdout.readline()
            assert raw, "Native CLI closed before publishing the next view"
            return json.loads(raw)
        yield one
        child.stdin.close()
        assert child.wait(timeout=7) == 0 and not child.stderr.read()


def plain_native(exe, font):
    # Existing network/profile on the same source should still work without
    # conditional mode; this demonstrates a genuine pre-existing join gap.
    with serve() as (port, state):
        with journey_client(args_for(exe, port, font, False)) as one:
            assert one()["revision"] == 1
            assert one("scroll", revision=1, offset_y=999)["offset_y"] == 440
            resized = one("resize", revision=2, **RESIZED)
            reloaded = one("reload", revision=3)
            assert reloaded["frame"] == resized["frame"]
            end = next(a for a in reloaded["frame"]["actions"] if a["name"] == "End")
            assert one("activate", revision=4, id=end["id"])["path"] == NEXT
            assert one("scroll", revision=5, offset_y=172)["offset_y"] == 172
            before_back = one("resize", revision=6, **SMALL)
            back = one("back", revision=7)
            restored = one("reload", revision=8)
            forward = one("forward", revision=9)
            assert back["forward"] and restored["forward"] and forward["path"] == NEXT
            assert back["offset_y"] == restored["offset_y"] == 200
            assert native_state(forward) == native_state(before_back)
            assert len(state.wire) == 12 and all(row[1] is None and row[2] == 200 for row in state.wire)
    return {"reloaded": native_state(reloaded), "back_reloaded": native_state(restored),
            "forward": native_state(forward), "wire": state.wire}


def native(exe, font):
    with serve() as (port, state):
        with journey_client(args_for(exe, port, font)) as one:
            def wire(path, css_validator, css_status):
                assert [x[:3] for x in state.wire[-2:]] == [[path, None, 200], [CSS, css_validator, css_status]], state.wire
                assert state.wire[-1][3] == (0 if css_status == 304 else len(state.css))

            start = one()
            assert start["revision"] == 1 and start["offset_y"] == 0 and start["max_y"] == 440
            wire(START, None, 200)
            seen = len(state.wire)
            scrolled = one("scroll", revision=1, offset_y=999)
            resized = one("resize", revision=2, **RESIZED)
            assert scrolled["offset_y"] == 440 and resized["offset_y"] == 260 and len(state.wire) == seen
            reloaded = one("reload", revision=3)
            assert reloaded["revision"] == 4 and reloaded["frame"] == resized["frame"]
            assert STOCK_PAINT in reloaded["frame"]["svg"]
            wire(START, TAG, 304)
            end = next(a for a in reloaded["frame"]["actions"] if a["name"] == "End")
            moved = one("activate", revision=4, id=end["id"])
            assert moved["path"] == NEXT and moved["revision"] == 5
            wire(NEXT, None, 200)
            seen = len(state.wire)
            scrolled_next = one("scroll", revision=5, offset_y=172)
            resized_next = one("resize", revision=6, **SMALL)
            assert scrolled_next["offset_y"] == resized_next["offset_y"] == 172 and len(state.wire) == seen

            back = one("back", revision=7)
            assert back["revision"] == 8 and back["forward"] and back["offset_y"] == 200
            assert native_state(back)["height"] == SMALL["height"]
            wire(START, None, 200)

            # Loose or mismatched 304 cannot publish a new revision or
            # evict the old validator. Check full view and Forward branch.
            state.force_304 = True
            failed = one("reload", revision=8)
            assert (failed["error"], failed["revision"]) == ("UnprovedNotModified", 8)
            assert one("current") == back
            wire(START, TAG, 304)
            state.force_304 = False
            state.css = STYLE + b".end{background:red}"
            state.tag = '"not-authorized"'
            changed = one("reload", revision=8)
            assert (changed["error"], changed["revision"]) == ("InvalidOwnedJourneyStylesheet", 8)
            assert one("current") == back
            wire(START, TAG, 200)
            state.css, state.tag = STYLE, TAG
            # Fresh top-level HTML is always separately pinned; no CSS
            # request occurs after a mismatched source document.
            state.documents[START] += b"<!--different authored bytes-->"
            seen = len(state.wire)
            bad_document = one("reload", revision=8)
            assert (bad_document["error"], bad_document["revision"]) == ("InvalidOwnedJourneyDocument", 8)
            assert one("current") == back
            assert len(state.wire) == seen + 1 and state.wire[-1][:3] == [START, None, 200]
            state.documents[START] = DOCUMENTS[START]

            state.no_store = True
            expired = one("reload", revision=8)
            assert expired["revision"] == 9 and expired["frame"] == back["frame"] and expired["forward"]
            wire(START, TAG, 304)
            # The no-store 304 was usable for this frame only. The next
            # GET must be unconditional; the in-memory layout still works.
            seen = len(state.wire)
            painted = one("scroll", revision=9, offset_y=175)
            held = one("scroll", revision=10, offset_y=200)
            assert painted["offset_y"] == 175 and STOCK_PAINT in painted["frame"]["svg"]
            assert held["revision"] == 11 and held["frame"] == expired["frame"] and len(state.wire) == seen
            unretained = one("reload", revision=11)
            assert len(state.wire) == seen + 2 and unretained["frame"] == held["frame"]
            wire(START, None, 200)
            state.no_store = False
            warm = one("reload", revision=12)
            wire(START, None, 200)
            assert warm["revision"] == 13 and warm["forward"] and warm["offset_y"] == 200
            # Even with an identical CSS path and tag on both docs, allow
            # no cross-owner validator reuse on Forward.
            state.force_304 = True
            denied = one("forward", revision=13)
            assert (denied["error"], denied["revision"]) == ("UnexpectedNotModified", 13)
            assert one("current") == warm
            wire(NEXT, None, 304)
            state.force_304 = False
            forward = one("forward", revision=13)
            assert forward["revision"] == 14 and not forward["forward"] and forward["back"]
            assert native_state(forward) == native_state(resized_next)
            wire(NEXT, None, 200)
            assert STOCK_PAINT in forward["frame"]["svg"]
            assert all(p in (*DOCUMENTS, CSS) for p, *_ in state.wire)
    return {"reloaded": native_state(reloaded), "back_reloaded": native_state(warm), "forward": native_state(forward),
            "wire": state.wire, "refusal_names": [failed["error"], changed["error"], bad_document["error"], denied["error"]]}


if __name__ == "__main__":
    cli = ArgumentParser(description=__doc__)
    for name in ("native", "prior-native", "chromium", "font"):
        cli.add_argument("--" + name, type=Path)
    args = cli.parse_args()
    assert args.chromium or args.native or args.prior_native
    report = {}
    if args.chromium:
        report["chromium"] = reference(args.chromium.resolve(strict=True))
    if args.prior_native:
        report["prior_native"] = old_gate(args.prior_native.resolve(strict=True), args.font.resolve(strict=True))
        report["prior_plain_native"] = plain_native(args.prior_native.resolve(strict=True), args.font.resolve(strict=True))
        if args.chromium:
            for key in ("reloaded", "back_reloaded", "forward"):
                assert report["chromium"][key] == report["prior_plain_native"][key], key
    if args.native:
        report["native"] = native(args.native.resolve(strict=True), args.font.resolve(strict=True))
    if args.native and args.chromium:
        for key in ("reloaded", "back_reloaded", "forward"):
            assert report["chromium"][key] == report["native"][key], key
        assert report["chromium"]["wire"][:4] == report["native"]["wire"][:4]
    print(json.dumps(report, indent=2, sort_keys=True))
