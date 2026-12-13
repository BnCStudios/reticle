#!/usr/bin/env python3
"""Scripts-off, loopback-only reference. No site or conformance credit."""
from contextlib import contextmanager
from hashlib import sha256
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
import os
from io import BytesIO
from tempfile import TemporaryDirectory
from xml.sax.saxutils import escape
from PIL import Image
from pathlib import Path
import resource
import sys
from threading import Thread

from playwright.sync_api import sync_playwright

CHROME = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
FONT = "89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d"
SIZE = {"width": 420, "height": 260}
START, CSS = "/start", "/theme.css"
TERM = "café & tea+?"
RESULT = "/results?q=caf%C3%A9+%26+tea%2B%3F"
HEAD = b'<!doctype html><html><head><link rel="stylesheet" href="/theme.css"></head><body>'
END = b'</body></html>'
SHEET = (b'html,body,form{margin:0;padding:0}form,label{display:block}'
         b'body,label,input,button,a{font-family:"Noto Sans";font-size:16px;line-height:24px;color:#112233}'
         b'input,button{display:block;appearance:none;box-sizing:border-box;width:176px;height:40px;'
         b'background:#fff;border:2px solid #345678;padding:6px;margin:0}'
         b'button{width:90px}a{display:block;width:176px;height:40px;text-decoration:none}')


def routes(named):
    extra = b' name="go" value="search"' if named else b''
    done = RESULT + ("&go=search" if named else "")
    return done, {
        START: ("text/html", HEAD + b'<form action="/results" method="get">'
                b'<label for="query">Search terms</label><input id="query" type="text" name="q" required>'
                b'<button id="go" type="submit"' + extra + b'>Search</button></form>' + END),
        CSS: ("text/css", SHEET),
        done: ("text/html", HEAD + b'<a href="/start">Return</a>' + END),
    }


def check(test, detail):
    if not test:
        raise ValueError(detail)


@contextmanager
def serve(bodies):
    seen = []
    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            seen.append(self.path)
            if self.path not in bodies:
                self.send_error(404)
                return
            mime, body = bodies[self.path]
            self.send_response(200)
            self.send_header("Content-Type", mime + "; charset=utf-8")
            self.send_header("Content-Length", str(len(body)))
            self.send_header("Cache-Control", "no-store")
            self.send_header("Content-Security-Policy", "default-src 'none'; style-src 'self'; form-action 'self'")
            self.end_headers()
            self.wfile.write(body)

        def log_message(self, *_):
            pass

    with ThreadingHTTPServer(("127.0.0.1", 0), Handler) as srv:
        t = Thread(target=srv.serve_forever, kwargs={"poll_interval": .05}, daemon=True)
        t.start()
        try:
            yield f"http://127.0.0.1:{srv.server_port}", seen
        finally:
            srv.shutdown()
            t.join()


def observe(page, action, seen, out=None):
    row = page.evaluate("""() => {
      const term = document.querySelector("input"), a=document.activeElement;
      const controls=[...document.querySelectorAll("input,button,a")].map(e=>{
        const {x,y,width:w,height:h}=e.getBoundingClientRect(), s=getComputedStyle(e);
        if (x<0||y<0||w<=0||h<=0||x+w>innerWidth||y+h>innerHeight||s.visibility!=="visible"||
            s.opacity==="0"||document.elementFromPoint(x+w/2,y+h/2)!==e) throw Error("invisible control");
        return {tag:e.localName, name:e.name, label:e.labels?.[0]?.textContent || e.textContent, rect:[x,y,w,h]};
      });
      return {path:location.pathname+location.search, viewport:[innerWidth,innerHeight],
              focus:a.localName==="body" ? null:a.localName, controls,
              value:term?.value ?? null, missing:term?.validity.valueMissing ?? null,
              invalid:term?.matches(":invalid") ?? null};
    }""")
    # Examine the physical frame as well as hit testing. A narrow caret
    # alone cannot satisfy the filled-text check. Avoid validation popover
    # compositing while checking the visible, unfocused back-restored text.
    if action in ("load","back","submit","forward"):
        bitmap = page.screenshot(caret="initial")
        if out is not None:
            (out/f"{action}.png").write_bytes(bitmap)
        with Image.open(BytesIO(bitmap)) as im:
            rgb = im.convert("RGB")
            row["frame_rgb"] = sha256(rgb.tobytes()).hexdigest()
            if action in ("load", "back"):
                label = rgb.crop((0,0,176,24))
                row["label_ink"] = sum(n for n,color in label.getcolors(176*24) if max(color)<180)
                check(row["label_ink"]>40,action)
            for c in row["controls"]:
                x,y,w,h = c["rect"]
                if c["tag"] in ("input", "button"):
                    panel = rgb.crop((x,y,x+w,y+h))
                    edge = {color:n for n,color in panel.getcolors(w*h)}.get((52,86,120),0)
                    check(edge==(w*h-(w-4)*(h-4)), (c,edge))
                    c["border_ink"] = edge
                    crop = rgb.crop((x+8,y+8,x+w-8,y+h-8))
                else:
                    crop = rgb.crop((x,y,x+w,y+24))
                ink = sum(n for n,(r,g,b) in crop.getcolors(maxcolors=crop.width*crop.height) if max(r,g,b)<180)
                if c["tag"]=="input" and action=="load":
                    check(ink==0, (action,c,ink))
                else:
                    check(ink>40, (action,c,ink))
                c["ink"] = ink
                c["interior_rgb"] = sha256(crop.tobytes()).hexdigest()
    row.update(action=action, requests=len(seen))
    check(row["viewport"] == [SIZE["width"], SIZE["height"]], row)
    return row


def click(page, row, tag):
    [r] = [c["rect"] for c in row["controls"] if c["tag"]==tag]
    x,y,w,h = r
    page.mouse.click(x+w/2, y+h/2)


def run(browser, named, out=None):
    done, bodies = routes(named)
    with serve(bodies) as (origin, seen):
        ctx = browser.new_context(viewport=SIZE, device_scale_factor=1, service_workers="block",
                                  java_script_enabled=False)
        rejected = []
        def intercept(r):
            if r.request.method=="GET" and r.request.url in {origin+p for p in bodies}:
                r.continue_()
            else:
                rejected.append(r.request.url)
                r.abort()
        ctx.route("**/*", intercept)
        p = ctx.new_page()
        p.set_default_timeout(6000)
        check(p.goto(origin+START).ok, "initial")
        rows = [observe(p,"load",seen,out)]
        click(p,rows[-1],"button")
        p.screenshot()
        rows.append(observe(p,"blank submit",seen,out))
        check(rows[-1]["missing"] and rows[-1]["invalid"] and rows[-1]["focus"]=="input", rows)
        check(seen==[START,CSS] and not rejected, [seen,rejected])
        click(p,rows[-1],"input")
        p.keyboard.insert_text(TERM)
        rows.append(observe(p,"fill",seen,out))
        check(rows[-1]["value"]==TERM and not rows[-1]["invalid"], rows)
        with p.expect_navigation(url=origin+done,wait_until="load"):
            click(p,rows[-1],"button")
        rows.append(observe(p,"submit",seen,out))
        p.go_back(wait_until="load")
        rows.append(observe(p,"back",seen,out))
        p.go_forward(wait_until="load")
        rows.append(observe(p,"forward",seen,out))
        ctx.close()
        check(not rejected, rejected)
        check(seen==[START,CSS,done,CSS]*2, [rows,seen])
        check([r["requests"] for r in rows]==[2,2,2,4,6,8], rows)
        check([r["path"] for r in rows]==[START,START,START,done,START,done], rows)
        check([r["focus"] for r in rows]==[None,"input","input",None,None,None], rows)
        check([r["value"] for r in rows]==["","",TERM,None,TERM,None], rows)
        check([r["missing"] for r in rows]==[True,True,False,None,False,None], rows)
        for i in (0,1,2,4):
            c = rows[i]["controls"]
            check([e["rect"] for e in c]==[[0,24,176,40],[0,64,90,40]], c)
            check(c[0]["label"]=="Search terms" and c[0]["name"]=="q", c)
            check(c[1]["label"]=="Search" and c[1]["name"]==("go" if named else ""), c)
        check(rows[3]["controls"]==rows[5]["controls"], rows)
        check(rows[3]["frame_rgb"]==rows[5]["frame_rgb"], rows)
        check(rows[0]["label_ink"]==rows[4]["label_ink"], rows)
        return {"named_submitter":named,"fixture":{k:sha256(v[1]).hexdigest() for k,v in bodies.items()},
                "rows":rows,"GET":seen,"rejected":rejected}


def pinned_fonts(root, font):
    check(sha256(font.read_bytes()).hexdigest()==FONT, "Noto Sans digest")
    (root/"fonts").mkdir()
    (root/"fonts"/"NotoSans-Regular.ttf").symlink_to(font.resolve())
    config = root/"fonts.conf"
    config.write_text(f"<fontconfig><dir>{escape(str(root))}/fonts</dir>"
                      f"<cachedir>{escape(str(root))}/cache</cachedir></fontconfig>")
    return {**os.environ, "FONTCONFIG_FILE":str(config)}


def main(path, font, out=None):
    resource.setrlimit(resource.RLIMIT_CORE, (0,0))
    resource.setrlimit(resource.RLIMIT_STACK, (8388608,8388608))
    check(sha256(path.read_bytes()).hexdigest()==CHROME, "Chromium digest")
    with TemporaryDirectory(prefix="journey-font-") as root, sync_playwright() as pw:
        b = pw.chromium.launch(executable_path=str(path.resolve()), chromium_sandbox=True,
                               env=pinned_fonts(Path(root),font), args=[
            "--disable-background-networking", "--disable-sync",
            "--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1"])
        if out is not None:
            out.mkdir(exist_ok=True)
            for named, name in [(True,"named.html"), (False,"unnamed.html")]:
                done, bodies = routes(named)
                (out/name).write_bytes(bodies[START][1])
                (out/"theme.css").write_bytes(bodies[CSS][1])
                (out/"results.html").write_bytes(bodies[done][1])
        receipt = {"sha256":CHROME, "version":b.version, "scripts":False,"font":FONT, "term":TERM,
                   "runs":[run(b,named,out if named else None) for named in (False, True)]}
        for lhs,rhs in zip(*(r["rows"] for r in receipt["runs"])):
            check(lhs.get("frame_rgb")==rhs.get("frame_rgb"), (lhs,rhs))
        b.close()
    print(json.dumps(receipt, sort_keys=True, indent=2, ensure_ascii=False))


if __name__ == "__main__":
    main(Path(sys.argv[1]), Path(sys.argv[2] if len(sys.argv)>2 else "/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf"),
         Path(sys.argv[3]) if len(sys.argv)>3 else None)
