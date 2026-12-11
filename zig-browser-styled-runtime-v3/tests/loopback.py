"""Black-box tests for the one-process styled Zig browser."""
import base64
import hashlib
import json
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path
import socket
import subprocess
import sys
from threading import Thread
import unittest
import xml.etree.ElementTree as ET

CLI = Path(sys.argv.pop(1)).resolve()
CONFIRM_FIXTURE = Path(__file__).resolve().parents[2] / "zig-browser-js-dom-v4/fixtures/confirm.html"
if len(sys.argv) > 1 and sys.argv[1] == "--confirm-fixture":
    CONFIRM_FIXTURE = Path(sys.argv[2])
    del sys.argv[1:3]

NS = "{http://www.w3.org/2000/svg}"
RECT = ("x", "y", "width", "height")
PAGE = b"""<style>.hide{display:none}.ready{color:#123456}</style>
<h1>Volunteer check-in</h1>
<section class=hide><button style="display:block;color:#fedcba">SECRET</button></section>
<button class=ready>Confirm shift</button><button disabled>Waitlist</button>"""


def exchange(body, content_type=b"text/html", args=(), *, framing="length", declared=None, early_close=False):
    with socket.socket() as listener:
        listener.bind(("127.0.0.1", 0))
        listener.listen(1)
        listener.settimeout(3)
        port = listener.getsockname()[1]
        with subprocess.Popen([CLI, str(port), *args], stdout=subprocess.PIPE, stderr=subprocess.PIPE) as process:
            try:
                with listener.accept()[0] as peer:
                    peer.settimeout(2)
                    request = b""
                    while b"\r\n\r\n" not in request:
                        chunk = peer.recv(1024 - len(request))
                        if not chunk:
                            raise RuntimeError("incomplete request")
                        request += chunk
                    if request.split(b"\r\n", 1)[0] != b"GET /fixture HTTP/1.1":
                        raise RuntimeError(f"unexpected request: {request!r}")
                    header = b"HTTP/1.1 200 OK\r\nContent-Type: " + content_type
                    if framing == "length":
                        actual = len(body) if declared is None else declared
                        header += f"\r\nContent-Length: {actual}".encode()
                    elif framing == "chunked":
                        header += b"\r\nTransfer-Encoding: chunked"
                    elif framing != "close":
                        raise ValueError(framing)
                    try:
                        peer.sendall(header + b"\r\nConnection: close\r\n\r\n")
                        if framing == "chunked":
                            for i in range(0, len(body), 16384):
                                chunk = body[i:i+16384]
                                peer.sendall(f"{len(chunk):x}\r\n".encode() + chunk + b"\r\n")
                            peer.sendall(b"0\r\n\r\n")
                        else:
                            peer.sendall(body)
                    except (BrokenPipeError, ConnectionResetError):
                        if not early_close:
                            raise
                out, err = process.communicate(timeout=3)
                return process.returncode, out, err
            finally:
                if process.poll() is None:
                    process.kill()
                    process.communicate()


def exchange_assets(document, responses, args=(), *, document_path="/fixture"):
    requests = []

    class Handler(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass

        def do_GET(self):
            requests.append((self.path, self.headers.get("Accept")))
            payload = ((200, "text/html", document) if self.path == document_path
                       else responses.get(self.path, (404, "text/plain", b"Missing")))
            code, content_type, data = payload
            self.send_response(code)
            if 300 <= code < 400:
                self.send_header("Location", "/must-not-follow.css")
            self.send_header("Content-Type", content_type)
            self.send_header("Content-Length", str(len(data)))
            self.end_headers()
            try:
                self.wfile.write(data)
            except (BrokenPipeError, ConnectionResetError):
                pass

    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as server:
        thread = Thread(target=server.serve_forever, kwargs={"poll_interval":0.02}, daemon=True)
        thread.start()
        try:
            result = subprocess.run([CLI, str(server.server_port), *args], capture_output=True, timeout=7)
        finally:
            server.shutdown()
            thread.join(timeout=2)
    return result, requests


DOCUMENT_BYTES = 1024 * 1024


def large_document(size):
    first = b"<!doctype html><!--"
    last = (b"--><button id=proof data-on-click=\"dom.setText('proof','Loaded');\">Confirm after long comment</button>"
            b"<script data-on-click=proof>dom.setText('proof','Loaded');</script>")
    space = size - len(first) - len(last)
    return first + "☕".encode() * (space // 3) + b" " * (space % 3) + last


def svg_parts(snapshot):
    root = ET.fromstring(snapshot["svg"])
    controls = [el for el in root.findall(NS + "rect")
                if all(k in el.attrib for k in RECT) and el.get("data-kind") is None]
    glyphs = [el for el in root.iter() if el.get("data-kind") == "glyph"]
    return root, controls, glyphs


class StyledRuntimeTests(unittest.TestCase):
    def snapshot(self, body):
        code, out, err = exchange(body)
        self.assertEqual((code, err), (0, b""))
        return json.loads(out)

    def test_snapshot_tree_capacity_on_same_size_wide_and_deep_pages(self):
        start = b"<!doctype html><html><body><div hidden>"
        end = b"</div><button>Render proof</button></body></html>"
        wide = b"<span></span>" * (4096 - 5)
        deep = b"<span>" * 61 + b"</span>" * 61

        def padded(contents, size):
            return start + contents + b"<!--" + b" " * (size - len(contents) - 7) + b"-->" + end

        size = len(wide) + 64
        wide_frame = self.snapshot(padded(wide, size))
        deep_frame = self.snapshot(padded(deep, size))
        self.assertEqual(wide_frame["actions"][0]["id"], 4095)
        wide_action, = wide_frame["actions"]
        deep_action, = deep_frame["actions"]
        self.assertEqual(wide_action["rect"], deep_action["rect"])
        self.assertEqual(wide_action["name"], deep_action["name"])
        for contents, expected in ((wide + b"<span></span>", b"NodeLimit"),
                                   (b"<span>" * 62 + b"</span>" * 62, b"DepthLimit")):
            code, out, err = exchange(padded(contents, size))
            self.assertEqual((code, out), (1, b""))
            self.assertIn(expected, err)

    def test_stable_js_reveals_panel_without_retargeting_a_published_action(self):
        body = (Path(__file__).parent / "fixtures/stable_flow.html").read_bytes()
        code, output, err = exchange(body, args=("--stable",))
        self.assertEqual((code, err), (0, b""))
        original = json.loads(output)
        opened, finish, _ = original["actions"]
        code, output, err = exchange(body, args=("--stable", "--activate", "1", opened["key"]))
        self.assertEqual((code, err), (0, b""))
        updated = json.loads(output)
        self.assertEqual(updated["generation"], 2)
        self.assertEqual(updated["actions"][1]["key"], finish["key"])
        self.assertEqual(updated["actions"][1]["rect"]["y"] - finish["rect"]["y"], 32)
        code, output, err = exchange(body, args=("--stable", "--activate", "1", opened["key"],
                                                 "--activate", "1", finish["key"]))
        self.assertEqual((code, output), (1, b""))
        self.assertIn(b"StaleGeneration", err)

    def test_hidden_subtree_changes_neither_paint_nor_agent_output(self):
        before = self.snapshot(PAGE)
        after = self.snapshot(PAGE.replace(b"SECRET", b"Totally different hidden text").replace(b"fedcba", b"cc0000"))
        self.assertEqual(before, after)
        self.assertEqual([action["name"] for action in before["actions"]], ["Confirm shift"])
        _, controls, glyphs = svg_parts(before)
        self.assertEqual(len(controls), 2)  # enabled and disabled, never hidden
        self.assertNotIn("#fedcba", [glyph.get("fill") for glyph in glyphs])

    def test_action_rectangle_and_css_color_match_burin_svg(self):
        result = self.snapshot(PAGE)
        self.assertEqual((result["schema"], result["generation"]), ("zig-styled-browser/1", 1))
        root, controls, glyphs = svg_parts(result)
        self.assertEqual((int(root.get("width")), int(root.get("height"))),
                         (result["viewport"]["width"], result["viewport"]["height"]))
        action, = result["actions"]
        actual = tuple(float(controls[0].get(k)) for k in RECT)
        self.assertEqual(tuple(action["rect"][k] for k in RECT), actual)
        self.assertEqual(sum(glyph.get("fill") == "#123456" for glyph in glyphs), len("Confirmshift"))
        self.assertNotEqual(controls[0].get("fill"), controls[1].get("fill"))

    def test_inline_color_prefers_cascade_value_and_moves_box_after_reveal(self):
        original = self.snapshot(PAGE)
        updated = self.snapshot(PAGE.replace(b"display:none", b"display:block").replace(
            b'class=ready>', b'class=ready style="color:#ab00cd">'))
        self.assertEqual([a["name"] for a in updated["actions"]], ["SECRET", "Confirm shift"])
        self.assertGreater(updated["actions"][1]["rect"]["y"], original["actions"][0]["rect"]["y"])
        _, _, glyphs = svg_parts(updated)
        self.assertIn("#ab00cd", [g.get("fill") for g in glyphs])
        self.assertNotIn("#123456", [g.get("fill") for g in glyphs])

    def test_hidden_and_clipped_controls_have_no_rect_or_glyph(self):
        hidden = b'<button style="display:none">Invisible</button>'
        prefix = b"<p>Filler row</p>" * 12
        before = self.snapshot(prefix + hidden + b"<button>Offscreen</button>")
        after = self.snapshot(prefix + hidden + b"<button>Different offscreen</button>")
        self.assertEqual(before, after)
        self.assertEqual(before["actions"], [])
        self.assertEqual(svg_parts(before)[1], [])

    def test_rejected_styles_send_no_partial_snapshot(self):
        code, out, err = exchange(b"<style>@media (prefers-reduced-motion:bogus){p{color:#ff0000}}</style><button>Join</button>")
        self.assertEqual((code, out), (1, b""))
        self.assertIn(b"zig-styled-browser:", err)

    def test_full_specificity_and_ties_reach_glyph_paint(self):
        result = self.snapshot(b"""
<style>
button{color:#220000}.pick{color:#330000}#one{color:#440000}
#one{color:#550000}.pick{color:#660000}
</style>
<button id=one class=pick>A</button><button class=pick>B</button><button>C</button>""")
        self.assertEqual([action["name"] for action in result["actions"]], ["A", "B", "C"])
        self.assertEqual([glyph.get("fill") for glyph in svg_parts(result)[2]],
                         ["#550000", "#660000", "#220000"])

    def test_inherited_text_color_and_default_control_color_keep_distinct_paint(self):
        result = self.snapshot(b'<section style="color:#19588c"><button>A</button></section><button>B</button>')
        self.assertEqual([action["name"] for action in result["actions"]], ["A", "B"])
        self.assertEqual([glyph.get("fill") for glyph in svg_parts(result)[2]], ["#19588c", "#ffffff"])

    def test_aggregate_stylesheet_rule_budget_has_no_partial_snapshot(self):
        rule = b'.pick{color:#123456}'
        base = rule * 16
        body = lambda a, b: b'<style>' + a + b'</style><style>' + b + b'</style><button class=pick>Join</button>'
        self.assertEqual([a["name"] for a in self.snapshot(body(base, base))["actions"]], ["Join"])
        code, out, err = exchange(body(base, base + rule))
        self.assertEqual((code, out), (1, b""))
        self.assertIn(b"RuleLimit", err)

    def test_authored_dimensions_match_glyph_flow_action_rect_and_burin_box(self):
        page = (b'<style>button{width:140px;height:70px}#confirm{width:96px}</style>'
                b'<button id=confirm style="height:44px">Confirm</button><button>Default</button>')
        result = self.snapshot(page)
        a, b = [item["rect"] for item in result["actions"]]
        self.assertEqual(a, dict(x=16, y=16, width=112, height=60))
        self.assertEqual(b, dict(x=16, y=82, width=156, height=86))
        root, boxes, _ = svg_parts(result)
        self.assertIsNotNone(root)
        self.assertEqual([tuple(a[k] for k in RECT), tuple(b[k] for k in RECT)],
                         [tuple(float(box.get(k)) for k in RECT) for box in boxes])

    def test_percentage_width_constraint_matches_burin_and_action_geometry(self):
        result = self.snapshot(
            b'<button style="width:50%;max-width:155px;box-sizing:border-box">Confirm</button>')
        rect = result["actions"][0]["rect"]
        self.assertEqual(rect, dict(x=16, y=16, width=155, height=34))
        _, boxes, _ = svg_parts(result)
        self.assertEqual(tuple(rect[k] for k in RECT),
                         tuple(float(boxes[0].get(k)) for k in RECT))
        self.assertEqual(self.snapshot(
            b'<button style="width:50%">Confirm</button>')["actions"][0]["rect"]["width"], 225)

    def test_invalid_dimensions_are_rejected_without_partial_snapshot(self):
        for css, error in ((b"width:12.5%", b"UnsupportedFractionalWidthScope"),
                           (b"width:80%", b"InvalidMetrics"),
                           (b"width:10000px", b"InvalidMetrics"),
                           (b"height:4px", b"InvalidMetrics"),
                           (b"width:1px", b"InvalidMetrics")):
            with self.subTest(css=css):
                source = b'<button style="' + css + b'">Confirm</button>'
                code, out, err = exchange(source)
                self.assertEqual((code, out), (1, b""))
                self.assertIn(error, err)

    def test_fractional_percentage_width_projects_only_in_the_certified_fixed_scope(self):
        doc = (b"<!doctype html><style>body{margin:0}"
               b"div{width:33.3%;height:15px;background:#125099}</style><div></div>")
        flags = ("--certify-static", "--standards-body-flow", "--viewport", "400", "80")
        opt_out = self.stdin_capture(doc, *flags)
        self.assertEqual((opt_out.returncode, opt_out.stdout), (1, b""))
        self.assertIn(b"UnsupportedFractionalWidthScope", opt_out.stderr)
        result = self.stdin_capture(doc, *flags, "--fixed-first-frame")
        self.assertEqual((result.returncode, result.stderr), (0, b""))
        _, boxes, _ = svg_parts(json.loads(result.stdout))
        box, = [r for r in boxes if r.get("fill") == "#125099"]
        self.assertEqual(tuple(float(box.get(k)) for k in RECT), (0, 0, 133, 15))

    def test_expanded_capture_bounds_distinct_routes_and_authored_occurrences(self):
        routes = [f"/style{i:02d}.css" for i in range(1, 34)]
        responses = {route: (200, "text/css",
                            b"div{background:#14568a}" if i == 0 else
                            b"div{background:#267841}")
                     for i, route in enumerate(routes)}

        def markup(hrefs):
            links = [f'<link rel="stylesheet" href="{r}">'.encode() for r in hrefs]
            return (b"<!doctype html><style>body{margin:0}div{width:30px;height:15px}</style>"
                    + b"".join(links) + b"<div></div>")

        def args(names, expanded):
            values = ["--document-path", "/fixture", "--capture-origin", "https://fixture.invalid",
                      "--certify-static", "--fixed-first-frame", "--standards-body-flow",
                      "--viewport", "100", "80"]
            for route in names:
                values.extend(("--capture-sheet", route))
            # The flag can follow the capture list; ordering is not a capability.
            if expanded:
                values.append("--expand-captured-css-budget")
            return values

        cases = (
            ("legacy identity bound", routes[:9], routes[:9], False, (), b"InvalidCaptureStylesheetIdentity"),
            ("legacy occurrence bound", [routes[0]] * 9, routes[:1], False,
             routes[:1] * 8, b"StylesheetLimit"),
            ("expanded distinct and ordered duplicate", [*routes[:23], routes[0]], routes[:23], True,
             [*routes[:23], routes[0]], None),
            ("expanded exact bound", routes[:32], routes[:32], True, routes[:32], None),
            ("managed capture exceeds legacy 256-rule cap", routes[:32], routes[:32], True, routes[:32], None),
            ("managed capture accepts the exact aggregate rule cap", routes[:32], routes[:32], True, routes[:32], None),
            ("managed capture rejects the next aggregate rule", routes[:32], routes[:32], True, routes[:32], b"RuleLimit"),
            ("expanded identity bound", routes, routes, True, (), b"InvalidCaptureStylesheetRoute"),
            ("expanded occurrence bound", [routes[0]] * 33, routes[:1], True,
             routes[:1] * 32, b"StylesheetLimit"),
            ("identity remains allowlisted", [routes[0],routes[1]], routes[:1], True,
             routes[:1], b"UnlistedCaptureStylesheet"),
        )
        for name, hrefs, names, expanded, requested, error in cases:
            with self.subTest(name=name):
                live_responses = responses
                if name == "expanded exact bound":
                    # Independently witness all 32 fetches with final sheets empty.
                    live_responses = {**responses, **{
                        route:(200, "text/css", b"/* empty sheet */") for route in routes[29:32]
                    }}
                if name == "managed capture exceeds legacy 256-rule cap":
                    live_responses = {
                        route: (status, mime, body * 9)
                        for route, (status, mime, body) in responses.items()
                    }
                elif name in ("managed capture accepts the exact aggregate rule cap",
                            "managed capture rejects the next aggregate rule"):
                    # Unauthenticated, managed fixed capture has a 512-rule
                    # aggregate cap: 2 inline rules + 30*16 + 2*15 linked.
                    # The negative case adds one linked rule with identical
                    # route/occurrence counts, well below transport byte limits.
                    live_responses = {}
                    for i, route in enumerate(routes[:32]):
                        status, mime, body = responses[route]
                        count = 16 if i < 30 else 15
                        if i == 31 and error is not None:
                            count += 1
                        live_responses[route] = status, mime, body * count
                response, req = exchange_assets(markup(hrefs), live_responses, args(names, expanded))
                if error in (b"InvalidCaptureStylesheetIdentity", b"InvalidCaptureStylesheetRoute"):
                    self.assertEqual(req, [])
                else:
                    self.assertEqual(req, [("/fixture", "text/html"), *((route,"text/css") for route in requested)])
                if error is not None:
                    self.assertEqual((response.returncode, response.stdout), (1, b""))
                    self.assertIn(error, response.stderr)
                else:
                    self.assertEqual((response.returncode, response.stderr), (0, b""))
                    _, boxes, _ = svg_parts(json.loads(response.stdout))
                    color = "#14568a" if hrefs[-1] == routes[0] else "#267841"
                    self.assertIn(color, [e.get("fill") for e in boxes])

    def test_linked_stylesheets_follow_document_cascade_without_preprocessing(self):
        doc = (b'<style>button{background:#883344;color:white}</style>'
               b'<link rel=stylesheet href="/css/first.css">'
               b'<link rel=stylesheet href="second.css" media="(min-width:400px)">'
               b'<style>button{color:#fedcba}</style><button>Join desk</button>')
        sheets = {
            "/css/first.css": (200, "text/css; charset=UTF-8", b"button{width:120px;height:38px;background:#125099}"),
            "/second.css": (200, "text/css", b"button{width:150px;background:#245870}"),
        }
        r, calls = exchange_assets(doc, sheets)
        self.assertEqual((r.returncode, r.stderr), (0, b""))
        self.assertEqual(calls, [("/fixture","text/html"),("/css/first.css","text/css"),("/second.css","text/css")])
        frame = json.loads(r.stdout)
        self.assertEqual(frame["actions"][0]["name"], "Join desk")
        self.assertEqual(frame["actions"][0]["rect"]["width"], 166)
        self.assertIn("#245870",[e.get("fill") for e in svg_parts(frame)[1]])
        self.assertIn("#fedcba",[e.get("fill") for e in svg_parts(frame)[2]])
        narrow, narrow_calls = exchange_assets(doc,sheets,("--viewport","360","220"))
        self.assertEqual(narrow.returncode, 0, narrow.stderr)
        self.assertEqual(narrow_calls,[("/fixture","text/html"),("/css/first.css","text/css")])
        self.assertEqual(json.loads(narrow.stdout)["actions"][0]["rect"]["width"], 136)
        frozen = self.stdin_capture(doc)
        self.assertEqual((frozen.returncode,frozen.stdout),(1,b""))
        self.assertIn(b"UnsupportedExternalStylesheet",frozen.stderr)

    def test_document_path_resolves_relative_and_root_stylesheets_at_the_same_origin(self):
        page="/docs/demo/"
        source=b'<link rel=stylesheet href="style.css"><link rel=stylesheet href="/css/theme.css"><button>Join</button>'
        sheets={
            "/docs/demo/style.css":(200,"text/css",b"button{width:80px;background:#cc3300}"),
            "/css/theme.css":(200,"text/css",b"button{background:#228844}"),
        }
        r,calls=exchange_assets(source,sheets,("--document-path",page),document_path=page)
        self.assertEqual(r.returncode,0,r.stderr)
        self.assertEqual(calls,[(page,"text/html"),("/docs/demo/style.css","text/css"),("/css/theme.css","text/css")])
        self.assertIn("#228844",[e.get("fill") for e in svg_parts(json.loads(r.stdout))[1]])
        for path in ("//elsewhere.invalid/","/foo/../bar/","/foo/?q=1","/foo/%2e"):
            r,calls=exchange_assets(source,{},("--document-path",path))
            self.assertEqual((r.returncode,r.stdout,calls),(1,b"",[]))
            self.assertIn(b"InvalidDocumentPath",r.stderr)

    def test_stylesheet_ingress_accepts_exact_aggregate_limit_and_refuses_one_extra_byte(self):
        source=b'<link rel=stylesheet href="big.css"><link rel=stylesheet href="tail.css"><button>Join</button>'
        rule=b"button{width:90px}"
        tail=b"button{background:#118a25}"
        cap=256*1024
        large=b" "*(cap-len(rule)-len(tail))+rule
        for additional in (b"",b" "):
            sheets={"/big.css":(200,"text/css",large),"/tail.css":(200,"text/css",tail+additional)}
            r,calls=exchange_assets(source,sheets)
            self.assertEqual(calls,[("/fixture","text/html"),("/big.css","text/css"),("/tail.css","text/css")])
            if additional:
                self.assertEqual((r.returncode,r.stdout),(1,b""))
                self.assertIn(b"StylesheetLimit",r.stderr)
            else:
                self.assertEqual(r.returncode,0,r.stderr)
                self.assertIn("#118a25",[e.get("fill") for e in svg_parts(json.loads(r.stdout))[1]])

    def test_verified_linked_css_uses_larger_compiler_source_budget(self):
        doc=b'<link rel=stylesheet href="long.css"><button>Join</button>'
        # Whitespace inside the active rule is retained by the media
        # flattener, so this genuinely crosses its former 16 KiB ceiling.
        css=b"button{"+b" "*20480+b"background:#166733}"
        r,calls=exchange_assets(doc,{"/long.css":(200,"text/css",css)})
        self.assertEqual(calls,[("/fixture","text/html"),("/long.css","text/css")])
        self.assertEqual(r.returncode,0,r.stderr)
        self.assertIn("#166733",[e.get("fill") for e in svg_parts(json.loads(r.stdout))[1]])
        frozen=self.stdin_capture(b"<style>"+css+b"</style><button>Join</button>")
        self.assertEqual((frozen.returncode,frozen.stdout),(1,b""))
        self.assertIn(b"SourceLimit",frozen.stderr)

    def test_stylesheet_integrity_gates_exact_bytes_before_cascade(self):
        sheet=b'@charset "UTF-8";button{background:#14568a}'
        token=lambda hash, body:hash.__name__.removeprefix("openssl_").encode()+b"-"+base64.b64encode(hash(body).digest())
        good=token(hashlib.sha384,sheet)
        bad=token(hashlib.sha384,sheet+b" ")
        weaker=token(hashlib.sha256,sheet)
        cases=[(good,sheet,True),(good,sheet+b" ",False),(weaker+b" "+bad,sheet,False),(bad+b" "+good,sheet,True)]
        for metadata,content,ok in cases:
            page=(b'<link rel=stylesheet href="secure.css" integrity="'+metadata+b'"><button>Join</button>')
            r,calls=exchange_assets(page,{"/secure.css":(200,"text/css",content)})
            self.assertEqual(calls,[("/fixture","text/html"),("/secure.css","text/css")])
            if ok:
                self.assertEqual(r.returncode,0,r.stderr)
                self.assertIn("#14568a",[e.get("fill") for e in svg_parts(json.loads(r.stdout))[1]])
            else:
                self.assertEqual((r.returncode,r.stdout),(1,b""))
                self.assertIn(b"StylesheetIntegrityMismatch",r.stderr)

    def test_stable_page_pins_stylesheets_to_navigation_and_never_refetches_on_activation(self):
        source=(b'<link rel=stylesheet href="/sheet.css">'
                b"<button id=proof data-on-click=\"dom.setText('proof','Loaded');\">Join</button>")
        sheets={"/sheet.css":(200,"text/css",b"#proof{width:120px;height:44px;background:#285a79}")}
        initial,calls=exchange_assets(source,sheets,("--stable",))
        self.assertEqual((initial.returncode, calls),(0,[("/fixture","text/html"),("/sheet.css","text/css")]))
        before=json.loads(initial.stdout)
        key=before["actions"][0]["key"]
        updated, trace=exchange_assets(source,sheets,("--stable","--activate","1",key))
        self.assertEqual((updated.returncode, trace),(0,[("/fixture","text/html"),("/sheet.css","text/css")]))
        after=json.loads(updated.stdout)
        self.assertEqual((before["generation"],after["generation"]),(1,2))
        self.assertEqual(after["actions"],[{**before["actions"][0],"name":"Loaded"}])
        colors=lambda snapshot:[r.get("fill") for r in svg_parts(snapshot)[1]]
        self.assertIn("#285a79",colors(before))
        self.assertEqual(colors(before),colors(after))

    def test_stylesheet_capability_denies_unapproved_references_before_network(self):
        for ref in (b'http://other.invalid/a.css',b'//other.invalid/a.css',b'../escape.css',
                    b'/css/%2fother.css',b'/css/a.css?q=1',b'/css/folder/../a.css',b''):
            with self.subTest(ref=ref):
                doc=b'<link rel=stylesheet href="'+ref+b'"><button>Join</button>'
                r,calls=exchange_assets(doc,{})
                self.assertEqual((r.returncode,r.stdout,calls),(1,b"",[("/fixture","text/html")]))
                self.assertIn(b"InvalidStylesheetReference",r.stderr)
        for attrs in (b'integrity="sha256-unsupported"',b'crossorigin=anonymous',b'referrerpolicy=no-referrer'):
            doc=b'<link rel=stylesheet href="/file.css" '+attrs+b'><button>Join</button>'
            r,calls=exchange_assets(doc,{})
            self.assertEqual((r.returncode,r.stdout,calls),(1,b"",[("/fixture","text/html")]))
            self.assertIn(b"UnsupportedStylesheetPolicy",r.stderr)
        doc=b'<base href="/elsewhere/"><link rel=stylesheet href="normal.css"><button>Join</button>'
        r,calls=exchange_assets(doc,{})
        self.assertEqual((r.returncode,r.stdout,calls),(1,b"",[("/fixture","text/html")]))
        self.assertIn(b"UnsupportedStylesheetPolicy",r.stderr)
        inert_doc = b'<template><link rel=stylesheet href="wrong.css"></template><link rel=stylesheet href="/no.css" disabled><button>Join</button>'
        r,calls=exchange_assets(inert_doc,{})
        self.assertEqual((r.returncode,calls),(0,[("/fixture","text/html")]))

    def test_stylesheet_http_and_css_limits_fail_without_publishing_partial_frame(self):
        doc=b'<link rel=stylesheet href="/site.css"><button>Join</button>'
        cases=[
            ((302,"text/css",b""),b"RedirectNotAllowed"),
            ((404,"text/css",b""),b"UnexpectedStatus"),
            ((200,"text/html",b"<b>not CSS</b>"),b"NotStylesheet"),
            ((200,"text/css; charset=iso-8859-1",b"button{}"),b"UnsupportedStylesheetEncoding"),
            ((200,"text/css",b"x"*(256*1024+1)),b"StylesheetLimit"),
            ((200,"text/css",b"/*" + bytes([255]) + b"*/"),b"InvalidStylesheetEncoding"),
            ((200,"text/css",b'@import "/must-not-follow.css";'),b"UnsupportedAtRule"),
        ]
        for response,error in cases:
            with self.subTest(error=error):
                r,calls=exchange_assets(doc,{"/site.css":response})
                self.assertEqual((r.returncode,r.stdout,calls),(1,b"",[("/fixture","text/html"),("/site.css","text/css")]))
                self.assertIn(error,r.stderr)
        five=b'<link rel=stylesheet href="/site.css">'*5+b'<button>Join</button>'
        r,calls=exchange_assets(five,{"/site.css":(200,"text/css",b"button{color:#f00}")})
        self.assertEqual((r.returncode,r.stdout,len(calls)),(1,b"",5))
        self.assertIn(b"StylesheetLimit",r.stderr)

    def stdin_capture(self, body, *args):
        return subprocess.run([CLI, "snapshot", *args], input=body, capture_output=True, timeout=5)

    def test_identical_fixture_over_network_and_stdin(self):
        native = self.stdin_capture(PAGE)
        code, out, err = exchange(PAGE)
        self.assertEqual((native.returncode, native.stderr), (code, err))
        self.assertEqual(native.stdout, out)

    def test_different_viewport_lays_out_shared_glyphs_and_actions(self):
        document = b"<p>Wide enough to wrap only in the narrow panel</p><button>Confirm</button>"
        narrow = self.stdin_capture(document, "--viewport", "200", "240")
        wide = self.stdin_capture(document, "--viewport", "450", "240")
        self.assertEqual((narrow.returncode, wide.returncode), (0, 0))
        smaller, normal = json.loads(narrow.stdout), json.loads(wide.stdout)
        self.assertGreater(smaller["actions"][0]["rect"]["y"], normal["actions"][0]["rect"]["y"])
        for actual, width in ((smaller, 200), (normal, 450)):
            picture, controls, _ = svg_parts(actual)
            self.assertEqual((picture.get("width"), picture.get("height")), (str(width), "240"))
            self.assertEqual(tuple(actual["actions"][0]["rect"][k] for k in RECT),
                             tuple(float(controls[0].get(k)) for k in RECT))

    def test_scroll_removes_old_action_and_translates_visible_glyphs(self):
        body = b"<button>Top</button>" + 9*b"<p>Filler</p>" + b"<button>Bottom</button>"
        normal = self.stdin_capture(body)
        scrolled = self.stdin_capture(body, "--scroll", "300")
        self.assertEqual((normal.returncode, scrolled.returncode), (0, 0))
        self.assertEqual([x["name"] for x in json.loads(normal.stdout)["actions"]], ["Top"])
        result = json.loads(scrolled.stdout)
        self.assertEqual([x["name"] for x in result["actions"]], ["Bottom"])
        _, controls, glyphs = svg_parts(result)
        self.assertEqual(len(controls), 1)
        self.assertTrue(glyphs)
        self.assertEqual(tuple(result["actions"][0]["rect"][k] for k in RECT),
                         tuple(float(controls[0].get(k)) for k in RECT))

    def test_partial_viewport_clips_the_action_rect_and_glyphs(self):
        result = self.stdin_capture(b"<button>Confirm</button>", "--viewport", "450", "28", "--scroll", "25")
        self.assertEqual((result.returncode, result.stderr), (0, b""))
        frame = json.loads(result.stdout)
        action, = frame["actions"]
        self.assertEqual(action["rect"], dict(x=16, y=0, width=418, height=25))
        _, controls, glyphs = svg_parts(frame)
        self.assertEqual(float(controls[0].get("y")), 0)
        svg = ET.fromstring(frame["svg"])
        clipped = [g for g in svg.findall(NS + "g") if g.get("clip-path") and g.find(NS + "use") is not None]
        self.assertEqual(len(clipped), len(glyphs))
        self.assertTrue(all(",-1.0)" in glyph.get("transform") for glyph in glyphs))

    def test_invalid_cli_options_never_emit_partial_frames(self):
        for args in (("--viewport", "57", "240"), ("--viewport", "200", "0"),
                     ("--viewport", "200", "200", "--viewport", "200", "200"),
                     ("--scroll", "-1"), ("--scroll", "16777217"), ("--scroll", "1", "--bad")):
            r = self.stdin_capture(PAGE, *args)
            self.assertEqual((r.returncode, r.stdout), (2, b""), args)

    def test_stdin_document_budget_preserves_tail_and_protects_every_mode(self):
        below = large_document(65536 + 513)
        exact = large_document(DOCUMENT_BYTES)
        above = large_document(DOCUMENT_BYTES + 1)
        for mode in ((), ("--scripted",), ("--stable",)):
            with self.subTest(mode=mode):
                for document in (below, exact):
                    accepted = self.stdin_capture(document, *mode)
                    self.assertEqual((accepted.returncode, accepted.stderr), (0, b""))
                    self.assertEqual([a["name"] for a in json.loads(accepted.stdout)["actions"]],
                                     ["Confirm after long comment"])
                rejected = self.stdin_capture(above, *mode)
                self.assertEqual((rejected.returncode, rejected.stdout), (1, b""))
                self.assertIn(b"InputLimit", rejected.stderr)

    def test_http_streaming_document_budget_for_each_body_framing(self):
        at_limit = large_document(DOCUMENT_BYTES)
        expected = self.stdin_capture(at_limit)
        self.assertEqual((expected.returncode, expected.stderr), (0, b""))
        too_large = at_limit + b" "
        for framing in ("length", "chunked", "close"):
            with self.subTest(framing=framing):
                code, out, err = exchange(at_limit, framing=framing)
                self.assertEqual((code, out, err), (0, expected.stdout, b""))
                code, out, err = exchange(too_large, framing=framing, early_close=True)
                self.assertEqual((code, out), (1, b""))
                self.assertIn(b"InputLimit", err)
        for mode in (("--scripted",), ("--stable",)):
            with self.subTest(mode=mode):
                code, out, err = exchange(large_document(160000), args=mode)
                self.assertEqual((code, err), (0, b""))
                self.assertEqual([x["name"] for x in json.loads(out)["actions"]],
                                 ["Confirm after long comment"])

    def test_truncated_http_document_has_no_partial_snapshot(self):
        body = large_document(160000)
        code, out, err = exchange(body[:-9], declared=len(body))
        self.assertEqual((code, out), (1, b""))
        self.assertIn(b"Incomplete", err)

    def test_bordered_background_css_boxes_remain_one_action(self):
        source = (b'<style>main > .primary[data-ui="normal"]{width:150px;height:38px;padding:4px;'
                  b'border-width:3px;border-color:#ad3652;background-color:#133957;color:#ffffff}</style>'
                  b'<main><button data-ui=normal class=primary>Confirm</button></main><button>Other</button>')
        actual = self.snapshot(source)
        self.assertEqual([a["name"] for a in actual["actions"]], ["Confirm", "Other"])
        action = actual["actions"][0]["rect"]
        self.assertEqual(action["width"], 164)
        _, boxes, glyphs = svg_parts(actual)
        self.assertEqual(sum(x.get("fill") == "#133957" for x in boxes), 1)
        self.assertEqual(sum(x.get("fill") == "#ad3652" for x in boxes), 4)
        self.assertTrue(glyphs)
        background = next(x for x in boxes if x.get("fill") == "#133957")
        self.assertEqual(tuple(float(background.get(k)) for k in RECT), tuple(action[k] for k in RECT))

    def test_non_control_background_does_not_inherit_or_bind_action(self):
        actual = self.snapshot(b'<p style="background-color:#123456">Note</p><button>Confirm</button>')
        self.assertEqual([a["name"] for a in actual["actions"]], ["Confirm"])
        _, boxes, glyphs = svg_parts(actual)
        self.assertEqual(sum(x.get("fill") == "#123456" for x in boxes), 1)
        self.assertNotIn("#123456", [x.get("fill") for x in glyphs])

    def test_native_script_from_live_http_revises_actual_burin_frame(self):
        source = CONFIRM_FIXTURE.read_bytes()
        code, before, err = exchange(source, args=("--scripted",))
        self.assertEqual((code, err), (0, b""))
        code, after, err = exchange(source, args=("--activate", "1", "confirm"))
        self.assertEqual((code, err), (0, b""))
        first, second = json.loads(before), json.loads(after)
        self.assertEqual((first["generation"], second["generation"]), (1, 2))
        self.assertEqual([(a["key"], a["name"]) for a in first["actions"]], [("confirm", "Confirm shift")])
        self.assertEqual([(a["key"], a["name"]) for a in second["actions"]], [("finish", "Finish check-in")])
        self.assertNotEqual(first["svg"], second["svg"])
        _, boxes, _ = svg_parts(second)
        for action in second["actions"]:
            self.assertIn(tuple(action["rect"][k] for k in RECT),
                          [tuple(float(box.get(k)) for k in RECT) for box in boxes])
        code, out, err = exchange(source, args=("--activate", "1", "confirm", "--activate", "1", "finish"))
        self.assertEqual((code, out), (1, b""))
        self.assertIn(b"StaleGeneration", err)

    def test_callback_collection_updates_visible_action_in_one_revision(self):
        source = b"""<style>#apply{width:180px;height:36px}</style>
<button id=apply>Calculate total</button>
<script data-on-click=apply>
  const multiplier = new Number(2);
  const sum = [1,,3].map(x => x * multiplier).reduce((a,b) => a+b, 0);
  dom.setText('apply', String.fromCharCode(84,111,116,97,108) + ': ' + sum);
</script>"""
        code, before, error = exchange(source, args=("--scripted",))
        self.assertEqual((code, error), (0, b""))
        code, after, error = exchange(source, args=("--activate", "1", "apply"))
        self.assertEqual((code, error), (0, b""))
        before, after = json.loads(before), json.loads(after)
        self.assertEqual((before["generation"], after["generation"]), (1, 2))
        old_action, = before["actions"]
        new_action, = after["actions"]
        self.assertEqual((old_action["name"], new_action["name"]), ("Calculate total", "Total: 8"))
        self.assertEqual(old_action["rect"], new_action["rect"])
        self.assertNotEqual(before["svg"], after["svg"])
        _, boxes, _ = svg_parts(after)
        self.assertIn(tuple(new_action["rect"][k] for k in RECT),
                      [tuple(float(box.get(k)) for k in RECT) for box in boxes])

    def test_responsive_styles_change_the_visible_button_and_svg(self):
        doc = (b'<style>.compact{display:none}@media screen and (max-width:300px){'
               b'main > .compact{display:block;background-color:#348093}'
               b'main > .normal{display:none}}</style>'
               b'<main><button class=compact>Compact</button><button class=normal>Standard</button></main>')
        for width, expected in ((200, "Compact"), (450, "Standard")):
            response = self.stdin_capture(doc, "--viewport", str(width), "240")
            self.assertEqual((response.returncode, response.stderr), (0, b""))
            frame = json.loads(response.stdout)
            self.assertEqual([action["name"] for action in frame["actions"]], [expected])
            _, boxes, _ = svg_parts(frame)
            self.assertEqual("#348093" in [x.get("fill") for x in boxes], width == 200)

    def test_wrong_http_media_type_has_no_partial_snapshot(self):
        code, out, err = exchange(PAGE, b"text/plain")
        self.assertEqual((code, out), (1, b""))
        self.assertIn(b"NotHtml", err)

    def test_fixed_first_frame_scroll_behavior_keeps_paint_and_actions(self):
        def source(behavior):
            return (b"<!doctype html><style>:root{" + behavior +
                    b"}button{background-color:#348093}</style><button id=a>Continue</button>")

        base = self.stdin_capture(source(b"color:#123456"), "--certify-static")
        self.assertEqual(base.returncode, 0, base.stderr)
        expected = json.loads(base.stdout)
        for value in (b"auto", b"smooth"):
            with self.subTest(value=value):
                doc = source(b"color:#123456;scroll-behavior:" + value)
                strict = self.stdin_capture(doc, "--certify-static")
                self.assertEqual((strict.returncode, strict.stdout), (1, b""))
                fixed = self.stdin_capture(doc, "--certify-static", "--fixed-first-frame")
                self.assertEqual(fixed.returncode, 0, fixed.stderr)
                result = json.loads(fixed.stdout)
                self.assertEqual(result["svg"], expected["svg"])
                self.assertEqual(result["actions"], expected["actions"])
                self.assertEqual(result["certificate"]["scope"], "static-css-admission-v1/fixed-scroll-offset")
                self.assertEqual(result["certificate"]["fixed_scroll_declarations"], 1)
                self.assertNotEqual(result["certificate"]["source_sha256"],
                                    expected["certificate"]["source_sha256"])
        bad = self.stdin_capture(source(b"scroll-behavior:var(--unknown)"),
                                 "--certify-static", "--fixed-first-frame")
        self.assertEqual((bad.returncode, bad.stdout), (1, b""))

    def test_fixed_first_frame_rejects_other_modes_before_paint(self):
        for args in ((), ("--certify-static", "--scroll", "0"),
                     ("--certify-static", "--scroll", "2"),
                     ("--certify-static", "--stable"),
                     ("--certify-static", "--scripted"),
                     ("--certify-static", "--activate", "1", "a"),
                     ("--certify-static", "--fixture-block-flow")):
            with self.subTest(args=args):
                parsed = self.stdin_capture(PAGE, "--fixed-first-frame", *args)
                self.assertEqual((parsed.returncode, parsed.stdout), (2, b""))
                self.assertTrue(parsed.stderr.startswith(b"usage: zig-styled-browser"))
        fragment = subprocess.run([CLI, "49321", "--document-path", "/fixture#anchor",
                                   "--certify-static", "--fixed-first-frame"],
                                  capture_output=True, timeout=3)
        self.assertEqual((fragment.returncode, fragment.stdout), (1, b""))
        self.assertIn(b"InvalidDocumentPath", fragment.stderr)


if __name__ == "__main__":
    unittest.main(verbosity=2)
