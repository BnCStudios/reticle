"""Pinned Chrome oracle for byte-aware passive HTML navigation, not WPT credit.

All fixtures are immutable authored localhost data; keep requests on the same
explicit loopback authority. No new resource kind, injected listener or page patch.
"""
import argparse
from contextlib import contextmanager
from hashlib import sha256
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import resource
import selectors
from subprocess import PIPE, Popen, run
from threading import Thread
from urllib.parse import urlsplit
from xml.etree import ElementTree as ET

from playwright.sync_api import sync_playwright

CHROME = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
REV = "@03768130ff041b65ae5b9ec12e4f1902756ffb44"
FONT = "89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d"
START, NEXT = "/docs/transport-le.html", "/docs/nested/bom-be.html"
THIRD, THIRD_TEXT = "/docs/meta-utf8.html", "Third and final"


def document(label, link, ref, meta=""):
    return (f'<!doctype html><html><head>{meta}<link rel="stylesheet" href="{ref}"></head>'
            f'<body><a id="target" href="{link}">{label}</a></body></html>')


def response(raw, mime="text/html", headers=(), status=200):
    return status, mime, headers, raw


def css(size, color, prefix=b"", mime="text/css"):
    return response(prefix + f'a{{display:block;width:{size}px;height:26px;color:#{color};text-decoration:none}}'.encode(), mime)


ROUTES = {
    START: response(document("Open next", "nested/bom-be.html", "root.css").encode("utf-16-le"),
                    "text/html; charset=UTF-16LE"),
    NEXT: response(b"\xfe\xff" + document("Open third", "/docs/meta-utf8.html", "main.css").encode("utf-16-be"),
                   "text/html; charset=windows-1251"),
    THIRD: response(document("Third and final", "transport-le.html", "end.css", "<meta charset=utf-8>").encode()),
    "/docs/snapshot.html": response('<!doctype html><html><head><link rel="stylesheet" href="snapshot.css"></head>'
                                    .encode("utf-16-le")+ '<body><p>Plain text</p></body></html>'.encode("utf-16-le"),
                                    "text/html; charset=UTF-16LE"),
    "/docs/snapshot.css": response(b"p{color:#112233}", "text/css; charset=UTF-8"),
    "/docs/root.css": css(82, "112233", mime="text/css; charset=UTF-8"),
    "/docs/nested/main.css": css(96, "445566", b"\xef\xbb\xbf/*caf\xc3\xa9*/"),
    "/docs/unlabelled.css": css(91, "aa4400"),
    "/docs/end.css": css(117, "221166", b"/*caf\xc3\xa9*/"),
    "/docs/control-css.html": response(document("Held CSS", "transport-le.html", "unlabelled.css").encode("utf-16-le"),
                                      "text/html; charset=UTF-16LE"),
    "/docs/explicit-css-preamble.html": response(document("CSS proven", "transport-le.html", "declared.css")
                                               .encode("utf-16-le"), "text/html; charset=UTF-16LE"),
    "/docs/declared.css": css(104, "554433", b'@charset "UTF-8";/*caf\xc3\xa9*/'),
    "/docs/control-refresh.html": response(document("Held refresh", "transport-le.html", "root.css").encode(),
                                          headers=(("Refresh", "0;url=transport-le.html"),)),
    "/docs/transaction.html": response(document("Open held", "control-refresh.html", "end.css",
                                                  "<meta charset=utf-8>").encode()),
    "/docs/control-mime.html": response(b"not HTML", "text/plain"),
    "/docs/control-redirect.html": response(b"", headers=(("Location", START),), status=302),
    "/docs/control-gzip.html": response(b"not a permitted coding", headers=(("Content-Encoding", "gzip"),)),
    "/docs/control-raw-cap.html": response(b"x" * (1024 * 1024 + 1)),
    "/docs/control-decoded-cap.html": response(b"\x80" * 460000, "text/html; charset=windows-1252"),
}
POSITIVES = {
    START: ("UTF-16LE", "Open next", "nested/bom-be.html", 82, "#112233"),
    NEXT: ("UTF-16BE", "Open third", "/docs/meta-utf8.html", 96, "#445566"),
    THIRD: ("UTF-8", THIRD_TEXT, "transport-le.html", 117, "#221166"),
}
VISITS = (START, NEXT, START, NEXT, NEXT, THIRD)
REJECTIONS = {
    "control-css": ("UnsupportedStylesheetEncoding", ["/docs/unlabelled.css"]),
    "control-refresh": ("UnsupportedDocumentRefresh", []),
    "control-mime": ("NotHtml", []),
    "control-redirect": ("RedirectNotAllowed", []),
    "control-gzip": ("ContentEncodingNotAllowed", []),
    "control-raw-cap": (None, []),
    "control-decoded-cap": ("DecodedInputTooLarge", []),
}
SHEET = {START: "/docs/root.css", NEXT: "/docs/nested/main.css", THIRD: "/docs/end.css"}
sha = lambda body: sha256(body).hexdigest()


@contextmanager
def fixture():
    requests = []

    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            requests.append(self.path)
            code, mime, headers, raw = ROUTES.get(self.path, response(b"unexpected", status=404))
            self.send_response(code)
            for name, value in (*headers, ("Content-Type", mime), ("Content-Length", str(len(raw)))):
                self.send_header(name, value)
            self.end_headers()
            try:
                self.wfile.write(raw)
            except (BrokenPipeError, ConnectionResetError):
                pass

        def log_message(self, *_):
            pass

    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        thread = Thread(target=server.serve_forever, args=(0.04,), daemon=True)
        thread.start()
        try:
            yield server.server_port, requests
        finally:
            server.shutdown()
            thread.join()


def reference(chrome, port):
    def launch(p):
        return p.chromium.launch(executable_path=str(chrome), chromium_sandbox=True,
                                 args=["--no-proxy-server", "--disable-sync", "--disable-background-networking",
                                       "--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1, EXCLUDE localhost"])

    origin = f"http://127.0.0.1:{port}"
    stages = []
    with sync_playwright() as p, launch(p) as browser:
        version = browser.new_browser_cdp_session().send("Browser.getVersion")
        assert version["revision"] == REV, version
        with browser.new_context(service_workers="block", java_script_enabled=False,
                                 viewport={"width": 320, "height": 180}, device_scale_factor=1) as context:
            context.route("**/*", lambda r: r.continue_() if r.request.method == "GET" and
                          r.request.url in {origin + path for path in ROUTES} else r.abort())
            page = context.new_page()

            def click():
                with page.expect_navigation(wait_until="load"):
                    page.mouse.click(48, 20)

            for i, visit in enumerate(VISITS):
                if i == 0:
                    assert page.goto(origin + START).ok
                elif i in (1, 5):
                    click()
                elif i == 2:
                    page.go_back(wait_until="load")
                elif i == 3:
                    page.go_forward(wait_until="load")
                else:
                    page.reload(wait_until="load")
                assert page.url == origin + visit
                action = page.locator("#target")
                encoding, text, href, width, color = POSITIVES[visit]
                seen = action.evaluate("""a => ({
                    encoding:document.characterSet, color:getComputedStyle(a).color,
                    text:a.textContent, href:a.getAttribute('href'), hit:document.elementFromPoint(48,20)===a })""")
                rgb = tuple(int(color[i:i+2], 16) for i in (1, 3, 5))
                assert seen == dict(encoding=encoding, color=f"rgb{rgb}", text=text, href=href,
                                    hit=True), (visit, seen)
                box = action.bounding_box()
                assert box == {"x": 8, "y": 8, "width": width, "height": 26}, box
                stages.append(dict(path=urlsplit(page.url).path, text=text, href=href, rect=box, color=color,
                                   encoding=seen["encoding"], hit=seen["hit"]))
            assert page.goto(origin + "/docs/control-css.html").ok
            held = page.locator("#target").evaluate("""a=>({encoding:document.characterSet,
                       display:getComputedStyle(a).display,color:getComputedStyle(a).color})""")
            assert held == dict(encoding="UTF-16LE", display="inline", color="rgb(0, 0, 238)"), held
            assert page.goto(origin + "/docs/explicit-css-preamble.html").ok
            preamble = page.locator("#target")
            assert preamble.evaluate("""a=>[document.characterSet,getComputedStyle(a).color]""") == [
                "UTF-16LE", "rgb(85, 68, 51)"]
            assert preamble.bounding_box() == {"x": 8, "y": 8, "width": 104, "height": 26}
    return stages, held


def cli(native, font, port, path, *args):
    return [str(native), str(port), "--document-path", path, "--local-journey",
            "--font-regular", str(font), "--viewport", "320", "180", *args]


def receive(child, command=None):
    if command:
        child.stdin.write(json.dumps(command, separators=(",", ":")).encode() + b"\n")
        child.stdin.flush()
    with selectors.DefaultSelector() as selector:
        selector.register(child.stdout, selectors.EVENT_READ)
        assert selector.select(timeout=8), "CLI timeout"
    line = child.stdout.readline()
    assert line, child.stderr.read().decode()
    return json.loads(line)


def observe_frame(row):
    frame = row["frame"]
    assert len(frame["actions"]) == 1, row
    action = frame["actions"][0]
    glyphs = ET.fromstring(frame["svg"]).findall(".//*[@data-kind='trusted-glyph']")
    fill, = sorted({glyph.get("fill") for glyph in glyphs})
    return dict(path=row["path"], text=action["name"], href=action["href"], rect=action["rect"], color=fill)


def examine_native(native, font, port, expected, requests):
    observed = []
    child = Popen(cli(native, font, port, START, "--http-html-bytes"), stdin=PIPE, stdout=PIPE, stderr=PIPE)
    try:
        row = receive(child)
        for i, name in enumerate((None, "click", "back", "forward", "reload", "click")):
            if name:
                flags = dict(x=48, y=20) if name == "click" else {}
                row = receive(child, dict(command=name, revision=row["revision"], **flags))
            stage = observe_frame(row)
            assert stage == {k:v for k,v in expected[i].items() if k not in ("encoding", "hit")}, (name, stage)
            observed.append(stage)
        child.stdin.close()
        assert child.wait(timeout=8) == 0, child.stderr.read().decode()
        native_requests = requests[:]
        # Passive history uses retained frame entries with no repeat fetch.
        # Reload must fetch actual raw HTML and its own CSS again.
        assert native_requests == [asset for p in (START, NEXT, NEXT, THIRD) for asset in (p, SHEET[p])], native_requests
    finally:
        if child.poll() is None:
            child.kill()
            child.wait()
    return observed, native_requests


def retained_refusal(native, font, port, requests):
    entry, refused = "/docs/transaction.html", "/docs/control-refresh.html"
    child = Popen(cli(native, font, port, entry, "--http-html-bytes"), stdin=PIPE, stdout=PIPE, stderr=PIPE)
    try:
        initial = receive(child)
        failure = receive(child, dict(command="click", revision=initial["revision"], x=48, y=20))
        after = receive(child, dict(command="current"))
        assert failure == dict(error="UnsupportedDocumentRefresh", revision=initial["revision"], path=entry), failure
        assert initial == after and not after["back"] and not after["forward"], after
        assert requests == [entry, "/docs/end.css", refused], requests
        child.stdin.close()
        assert child.wait(timeout=8) == 0, child.stderr.read().decode()
        return dict(refusal=failure, retained_frame_sha=sha(json.dumps(after["frame"], sort_keys=True).encode()),
                    requests=requests[:])
    finally:
        if child.poll() is None:
            child.kill()
            child.wait()


def snapshot(exe, font, port, path):
    return run(cli(exe, font, port, path)[0:4] + ["--font-regular", str(font), "--viewport", "320", "180",
                "--certify-static", "--standards-body-flow", "--http-html-bytes"],
               input=b"", capture_output=True, timeout=9)


def single(native, font, port, route, *flags):
    result = run(cli(native, font, port, route, *flags), input=b"", capture_output=True, timeout=9)
    return dict(exit=result.returncode, stdout_bytes=len(result.stdout), error=result.stderr.decode().strip(),
                frame_sha256=sha(result.stdout))


def main():
    ap = argparse.ArgumentParser(description=__doc__)
    for name in ("baseline", "chromium", "font-regular", "output"):
        ap.add_argument("--" + name, type=Path, required=True)
    ap.add_argument("--candidate", type=Path)
    args = ap.parse_args()
    assert sha(args.chromium.read_bytes()) == CHROME and sha(args.font_regular.read_bytes()) == FONT
    resource.setrlimit(resource.RLIMIT_STACK, (8192 * 1024, 8192 * 1024))
    for name in ("baseline", "chromium", "font_regular"):
        setattr(args, name, getattr(args, name).resolve())
    report = dict(scope="authored Chromium/passive journey only; no WPT credit", chromium=CHROME, font=FONT,
                  baseline_sha256=sha(args.baseline.read_bytes()), fixture={route:dict(status=code, mime=mime,
                  headers=headers, bytes=len(data), sha256=sha(data)) for route,(code,mime,headers,data) in ROUTES.items()})
    with fixture() as (port, requests):
        expected, held = reference(args.chromium, port)
        report.update(chromium_stages=expected, chromium_requests=requests[:], chromium_unlabelled_css=held)
        assert set(requests) == {asset for visit in (START, NEXT, THIRD) for asset in (visit, SHEET[visit])} | {"/docs/control-css.html", "/docs/unlabelled.css", "/docs/explicit-css-preamble.html", "/docs/declared.css"}
        requests.clear()
        baseline_aware = single(args.baseline, args.font_regular, port, START, "--http-html-bytes")
        assert baseline_aware["exit"] != 0 and baseline_aware["stdout_bytes"] == 0 and not requests, baseline_aware
        baseline_raw = single(args.baseline, args.font_regular, port, START)
        assert baseline_raw["exit"] != 0 and baseline_raw["stdout_bytes"] == 0 and requests == [START], baseline_raw
        baseline_raw["requests"] = requests[:]
        report.update(baseline_flag=baseline_aware, baseline_raw=baseline_raw)
        requests.clear()
        false_css = snapshot(args.baseline, args.font_regular, port, "/docs/control-css.html")
        # Old one-shot accepted and counted the bare CSS rule before a
        # separate unsupported-anchor typography hold. No paint claim.
        assert false_css.returncode != 0 and false_css.stdout == b"" and requests == [
            "/docs/control-css.html", "/docs/unlabelled.css"], (false_css.stderr, requests)
        assert b"CSS admission progress: 1 rules admitted" in false_css.stderr, false_css.stderr
        assert false_css.stderr.strip().endswith(b"UnsupportedTrustedTypographyElement"), false_css.stderr
        report["baseline_false_stylesheet"] = dict(native_rule_admitted=True, chrome_style_not_applied=True,
                                                   native_paint=False, requests=requests[:])
        requests.clear()
        old_snapshot = snapshot(args.baseline, args.font_regular, port, "/docs/snapshot.html")
        assert old_snapshot.returncode == 0 and requests == ["/docs/snapshot.html", "/docs/snapshot.css"], old_snapshot.stderr
        report["baseline_positive_one_shot_sha256"] = sha(old_snapshot.stdout)
        if args.candidate is not None:
            native = args.candidate.resolve()
            report["candidate_sha256"] = sha(native.read_bytes())
            requests.clear()
            report["native_stages"], report["native_requests"] = examine_native(native, args.font_regular, port, expected, requests)
            requests.clear()
            with Popen(cli(native,args.font_regular,port,"/docs/explicit-css-preamble.html","--http-html-bytes"),
                       stdin=PIPE, stdout=PIPE, stderr=PIPE) as child:
                preamble = observe_frame(receive(child))
                child.stdin.close()
                assert child.wait(timeout=8) == 0, child.stderr.read().decode()
            assert preamble == dict(path="/docs/explicit-css-preamble.html", text="CSS proven",
                                    href="transport-le.html", color="#554433",
                                    rect=dict(x=8, y=8, width=104, height=26)) and requests == [
                                        "/docs/explicit-css-preamble.html", "/docs/declared.css"], preamble
            report["native_explicit_css_preamble"] = preamble
            report["negatives"] = {}
            for key, (error, extra_routes) in REJECTIONS.items():
                requests.clear()
                path = "/docs/" + key + ".html"
                refusal = single(native, args.font_regular, port, path, "--http-html-bytes")
                assert refusal["exit"] != 0 and refusal["stdout_bytes"] == 0 and requests == [path, *extra_routes], refusal
                if error:
                    assert refusal["error"].endswith(error), refusal
                report["negatives"][key] = {**refusal, "requests": requests[:]}
            requests.clear()
            refusal = single(native, args.font_regular, port, START, "--http-html-bytes", "--revalidate-local")
            assert refusal["exit"] != 0 and refusal["stdout_bytes"] == 0 and not requests, refusal
            report["negatives"]["revalidated-map-remains-separate"] = refusal
            requests.clear()
            report["negatives"]["transaction-retains-revision"] = retained_refusal(native, args.font_regular, port, requests)
            requests.clear()
            raw = single(native, args.font_regular, port, START)
            assert raw == {k:v for k,v in baseline_raw.items() if k != "requests"} and requests == [START], raw
            report["candidate_legacy_raw"] = {**raw, "requests": requests[:]}
            # Plain byte-identical one-shot API authored control remains stable.
            requests.clear()
            new = snapshot(native, args.font_regular, port, "/docs/snapshot.html")
            assert new.returncode == 0 and old_snapshot.stdout == new.stdout and old_snapshot.stderr == new.stderr
            assert requests == ["/docs/snapshot.html", "/docs/snapshot.css"]
            report["one_shot_unchanged"] = sha(new.stdout)
            requests.clear()
            held = snapshot(native, args.font_regular, port, "/docs/control-css.html")
            assert held.returncode != 0 and held.stdout == b"" and held.stderr.strip().endswith(b"UnsupportedStylesheetEncoding")
            assert requests == ["/docs/control-css.html", "/docs/unlabelled.css"]
            report["negatives"]["one-shot-false-css-now-refused"] = dict(error=held.stderr.decode(),requests=requests[:])
    args.output.write_text(json.dumps(report, sort_keys=True, indent=2) + "\n")


if __name__ == "__main__":
    main()
