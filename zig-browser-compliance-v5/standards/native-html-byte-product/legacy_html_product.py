"""Verify HTML byte decoding through the normal styled CLI and Chromium."""
import argparse
import hashlib
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from io import BytesIO
import json
from pathlib import Path
import re
import subprocess
import threading
from xml.etree import ElementTree as ET

from fontTools.ttLib import TTFont
from PIL import Image
from playwright.sync_api import sync_playwright

PIN = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
FONT = "89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d"
DOCUMENT, STYLESHEET = "/check.html", "/check.css"
WIDTH, HEIGHT = 128, 64
CSS = (b'.probe{display:block;width:96px;height:24px;background:#dce8f4;color:#050607;'
       b'font:16px/24px "Noto Sans",sans-serif;}')
BOMS = {"utf-8": b"\xef\xbb\xbf"}
SVG = "{http://www.w3.org/2000/svg}"
XHTML = "{http://www.w3.org/1999/xhtml}"
ENCODING = re.compile(r"HTML byte input: ([\w-]+) via ([\w_]+); (\d+) response bytes, (\d+) UTF-8 bytes")


def sha(body):
    return hashlib.sha256(body).hexdigest()


def cases():
    bogus = '<meta charset=windows-1251>'
    contexts = {
        "title": "<title>Suppressed " + bogus + "</title>",
        "style": "<style>/* " + bogus + " */</style>",
        "inert-script-data": '<script type="application/json">"' + bogus + '"</script>',
    }
    variants = {
        "meta": ("windows-1252", "<meta charset=windows-1252>", "text/html", ""),
        "meta-pragma": ("iso-8859-15", '<meta content="text/html; charset=iso-8859-15" http-equiv=content-type>', "text/html", ""),
        "meta-alias": ("windows-1252", "<meta charset=latin1>", "text/html", ""),
        "transport": ("windows-1252", "<meta charset=iso-8859-15>", "text/html; charset=windows-1252", ""),
        "bom": ("utf-8", "<meta charset=windows-1252>", "text/html; charset=windows-1251", "utf-8"),
    }
    words = ("Café", "Maïs", "Façade")
    for context, owner in contexts.items():
        for kind, (encoding, declare, header, bom) in variants.items():
            for word in words:
                raw = (f'<!doctype html><html><head>{owner}{declare}<link rel=stylesheet href="{STYLESHEET}">'
                       f'</head><body><div class=probe id=probe>{word}</div></body></html>').encode(encoding)
                yield f"{context}/{kind}/{word}", BOMS.get(bom,b"")+raw, header, encoding, word, kind in ("meta","meta-pragma","meta-alias")


def css_rgb(value):
    return tuple(int(x) for x in re.fullmatch(r"rgb\((\d+), (\d+), (\d+)\)",value).groups())


def svg_rgb(value):
    assert len(value)==7 and value[0]=="#"
    return tuple(int(value[i:i+2],16) for i in (1,3,5))


def native_observation(exe, port, font, requests, raw, expected_encoding, expected_word, cmap):
    requests.clear()
    args = [str(exe.resolve()),str(port),"--document-path", DOCUMENT, "--http-html-bytes", "--certify-static",
            "--fixed-first-frame", "--standards-body-flow", "--font-regular", str(font.resolve()),
            "--viewport", str(WIDTH),str(HEIGHT)]
    out = subprocess.run(args, capture_output=True, timeout=8)
    assert requests == ["GET " + DOCUMENT, "GET " + STYLESHEET], (args,requests,out.stderr)
    match = ENCODING.search(out.stderr.decode())
    assert match and int(match[3]) == len(raw),(args,out.stderr)
    enc, provenance = match.group(1,2)
    if out.returncode:
        assert out.stdout == b"", (args,out.stderr,out.stdout[:100])
        return {"encoded_as":enc,"provenance":provenance,"refusal":out.stderr.decode().strip().splitlines()[-1]}
    frame = json.loads(out.stdout)
    assert frame["schema"] == "zig-styled-browser/1" and frame["certificate"]["rules_admitted"] == 1
    assert frame["certificate"]["source_sha256"] == sha(CSS) and not frame["actions"]
    if enc == expected_encoding:
        decoded = raw.decode("utf-8-sig" if enc=="utf-8" else enc).encode()
        assert frame["certificate"]["document_sha256"] == sha(decoded)
    doc = ET.fromstring(frame["svg"])
    records = [r for r in doc.iter(SVG+"rect") if r.get("fill") == "#dce8f4"]
    assert len(records) == 1
    paint = records[0]
    glyphs = []
    for use in doc.iter(SVG+"use"):
        assert use.get("data-kind") == "trusted-glyph" and use.get("fill") == "#050607"
        part = re.fullmatch(r"#n([tu])1-(\d+)",use.get("href"))
        assert part,use.attrib
        val = int(part[2])
        glyphs.append(cmap[val] if part[1] == "t" else val)
    if enc == expected_encoding:
        assert glyphs == [cmap[ord(c)] for c in expected_word]
    return {"encoded_as": enc, "provenance": provenance, "trusted_glyphs":glyphs,
            "background":list(svg_rgb(paint.get("fill"))),
            "rect":[float(paint.get(k)) for k in ("x","y","width","height")],
            "svg_sha256": sha(frame["svg"].encode()),"svg":frame["svg"]}


def screenshot_pixels(image):
    return Image.open(BytesIO(image)).convert("RGB")


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    for k in ("native","chromium","font","out"):
        parser.add_argument("--"+k,type=Path,required=True)
    parser.add_argument("--baseline", type=Path)
    args=parser.parse_args()
    assert sha(args.chromium.read_bytes()) == PIN and sha(args.font.read_bytes()) == FONT
    with TTFont(args.font) as font:
        cmap={cp:font.getGlyphID(name) for cp,name in font.getBestCmap().items()}
    requests=[]
    raw=b""
    header="text/html"
    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            requests.append("GET "+self.path)
            if self.path == DOCUMENT:
                content, mime = raw, header
            elif self.path == STYLESHEET:
                content, mime = CSS, "text/css"
            else:
                self.send_error(404); return
            self.send_response(200); self.send_header("Content-Type", mime)
            self.send_header("Content-Security-Policy","default-src 'none'; style-src 'self' 'unsafe-inline'")
            self.send_header("Content-Length",str(len(content))); self.end_headers()
            self.wfile.write(content)
        def log_message(self,*_):
            pass
    report={}
    server=ThreadingHTTPServer(("127.0.0.1",0),Handler)
    thread=threading.Thread(target=server.serve_forever,daemon=True); thread.start()
    viewport={"width":WIDTH,"height":HEIGHT}
    try:
        with sync_playwright() as pw:
            b=pw.chromium.launch(executable_path=str(args.chromium.resolve()),chromium_sandbox=True,
                                 args=["--font-render-hinting=none"])
            page=b.new_page(viewport=viewport, java_script_enabled=False, service_workers="block", device_scale_factor=1)
            raster=b.new_page(viewport=viewport, java_script_enabled=False, service_workers="block", device_scale_factor=1)
            origin=f"http://127.0.0.1:{server.server_port}"
            page.route("**/*", lambda r: r.continue_() if r.request.url in (origin+DOCUMENT,origin+STYLESHEET) else r.abort())
            raster.route("**/*", lambda r:r.abort())
            cdp=page.context.new_cdp_session(page)
            cdp.send("DOM.enable"); cdp.send("CSS.enable")
            for name,raw,header,enc,word,previous_refusal in cases():
                requests.clear()
                page.goto(origin+DOCUMENT)
                assert requests == ["GET "+DOCUMENT,"GET "+STYLESHEET], (name,requests)
                chrome = page.evaluate("""()=>{const node=document.querySelector('#probe');const r=node.getBoundingClientRect();return {
                  encoded_as:document.characterSet.toLowerCase(), text:node.textContent, rect:[r.x,r.y,r.width,r.height],
                  background:getComputedStyle(node).backgroundColor };}""")
                root=cdp.send("DOM.getDocument")["root"]["nodeId"]
                probe=cdp.send("DOM.querySelector",{"nodeId":root,"selector":"#probe"})["nodeId"]
                fonts=cdp.send("CSS.getPlatformFontsForNode",{"nodeId":probe})["fonts"]
                assert len(fonts)==1 and fonts[0]["familyName"]=="Noto Sans", (name,fonts)
                assert chrome["encoded_as"] == enc and chrome["text"] == word, (name,chrome)
                ref=screenshot_pixels(page.screenshot())
                zig=native_observation(args.native,server.server_port,args.font,requests,raw,enc,word,cmap)
                if "refusal" in zig:
                    raise ValueError((name,zig))
                assert zig["encoded_as"] == chrome["encoded_as"] and zig["rect"] == chrome["rect"] and zig["background"] == list(css_rgb(chrome["background"]))
                raster.set_content("<!doctype html><style>html,body{margin:0}</style>"+zig.pop("svg"))
                native=screenshot_pixels(raster.screenshot())
                delta=sum(ref.getpixel((x,y))!=native.getpixel((x,y)) for y in range(HEIGHT) for x in range(WIDTH))
                assert native.getpixel((100,30)) == ref.getpixel((100,30)) == (220,232,244), name
                control=None
                if args.baseline:
                    control=native_observation(args.baseline,server.server_port,args.font,requests,raw,enc,word,cmap)
                    control.pop("svg",None)
                    if previous_refusal:
                        assert control.get("refusal","").endswith("UnsupportedText") and control["encoded_as"]=="windows-1251", (name,control)
                    else:
                        assert control==zig, (name,control,zig)
                report[name]={"document_sha256":sha(raw),"stylesheet_sha256":sha(CSS),"native":zig,"chromium":chrome,
                              "viewport_differing_rgb_pixels":delta,"baseline":control}
            b.close()
    finally:
        server.shutdown(); server.server_close(); thread.join()
    variants=list(report.values())
    assert len(variants)==45
    data={"matches_text_charset_box_and_css":len(variants),"whole_rgb_exact":sum(r["viewport_differing_rgb_pixels"]==0 for r in variants),
          "total_pixels_per_frame":WIDTH*HEIGHT,"max_differing_rgb_pixels":max(r["viewport_differing_rgb_pixels"] for r in variants),
          "pre_fix_zero_byte_refusals":sum("refusal" in (r["baseline"] or {}) for r in variants),
          "native_sha256":sha(args.native.read_bytes()),"case_receipt":sha(json.dumps(report,sort_keys=True).encode()),
          "new_wpt_or_site_credit":0,"cases":report}
    args.out.write_text(json.dumps(data,indent=2)+"\n")
    print({k:v for k,v in data.items() if k!="cases"})


if __name__=="__main__":
    main()
