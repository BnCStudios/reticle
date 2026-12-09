"""Bounded first-party HTML/CSS/JS fixtures against the actual styled Zig CLI.

Each row is one behavioral scenario. SVG geometry and paint are checked against
fixture-authored expectations, not a second implementation of the same engine.
This is integration regression evidence, not browser or WPT conformance.
"""
import argparse
from dataclasses import dataclass
from http.server import BaseHTTPRequestHandler, HTTPServer
import json
from pathlib import Path
import subprocess
from threading import Thread
import xml.etree.ElementTree as ET

NS = "{http://www.w3.org/2000/svg}"
KEYS = ("x", "y", "width", "height")
SNAP = ("--scripted",)
ACT = ("--activate", "1", "go")


@dataclass(frozen=True)
class Case:
    feature: str
    document: str
    argv: tuple = SNAP
    actions: tuple = ()
    generation: int = 1
    diagnostic: str = ""
    rectangles: tuple = ()
    glyphs: tuple = ()
    viewport: tuple = (480, 260)
    network: tuple = ()
    paint_boxes: int | None = None


def click(key, body):
    return f'<script data-on-click="{key}">{body}</script>'


def ctl(key, text, attrs=""):
    return f'<button id="{key}" {attrs}>{text}</button>'


def style(css):
    return f"<style>{css}</style>"


def active(*pairs):
    return tuple(pairs)


def build():
    cases = []
    keeper = ctl("go", "Go") + click("go", 'dom.setText("go","Done");')
    alternate = ctl("next", "Next", "hidden") + click("next", 'dom.setText("next","Complete");')
    swap = ctl("go", "Go") + alternate + click("go", 'dom.setHidden("go",true);dom.setHidden("next",false);')
    done = active(("go", "Done"))
    go = active(("go", "Go"))
    nxt = active(("next", "Next"))
    complete = active(("next", "Complete"))
    mutate = (
        ("entity normalization", 'dom.setText("go","A & B");', "A & B"),
        ("literal angle brackets", 'dom.setText("go","<ok>");', "<ok>"),
        ("author label rename", 'dom.setText("go","Join team");', "Join team"),
        ("collapsed whitespace", 'dom.setText("go","Join   now");', "Join now"),
        ("conditional branch", 'if (2 < 3) {dom.setText("go","Accept");} else {dom.setText("go","Reject");}', "Accept"),
        ("ternary evaluated argument", 'dom.setText("go",false ? "Wrong" : "Right");', "Right"),
        ("concatenated argument", 'const a="Check"; dom.setText("go",a + " in");', "Check in"),
        ("read-your-writes", 'dom.setText("go","Draft");if (dom.getText("go")==="Draft") {dom.setText("go","Final");}', "Final"),
        ("decoded prior label", 'if(dom.getText("go")==="A & B"){dom.setText("go","Decoded");}', "Decoded"),
        ("short circuit host side effect", 'false && dom.setText("go","Wrong");dom.setText("go","Final");', "Final"),
    )
    for label, script, value in mutate:
        seed = "A &amp; B" if label == "decoded prior label" else "Go"
        cases.append(Case("mutation: " + label, ctl("go", seed) + click("go", script), ACT, active(("go", value)), 2))

    for label, css, left, right, color in (
        ("type", "button{color:#123456}", "", "", "#123456"),
        ("class", ".chosen{color:#aa4488}", "", 'class="chosen"', "#aa4488"),
        ("ID", "#go{color:#008866}", "", "", "#008866"),
        ("selector list", ".absent, #go{color:#654321}", "", "", "#654321"),
        ("attribute presence", "[data-kind]{color:#124578}", "", 'data-kind="open"', "#124578"),
        ("attribute equality", "[data-kind=primary]{color:#552299}", "", 'data-kind="primary"', "#552299"),
        ("direct child", "main > #go{color:#654333}", "<main>", "", "#654333"),
        ("descendant", "main #go{color:#2244aa}", "<main><section>", "", "#2244aa"),
        ("first child", "#go:first-child{color:#3377aa}", "<main>", "", "#3377aa"),
        ("important rule", "#go{color:#221199 !important}", "", 'style="color:#ff0022"', "#221199"),
    ):
        tail = left.replace("<", "</") if left in ("", "<main>") else "</section></main>"
        source = style(css) + left + ctl("go", "Go", right) + tail + click("go", 'dom.setText("go","Yes");')
        cases.append(Case("paint after script: " + label, source, ACT, active(("go", "Yes")), 2, glyphs=((color, 3),)))

    geometries = (
        ("content box extent", "width:90px;height:24px", (16,16,106,40)),
        ("border box extent", "width:90px;height:34px;box-sizing:border-box", (16,16,90,34)),
        ("asymmetric padding", "width:90px;height:24px;padding:3px 6px 9px 12px", (16,16,108,36)),
        ("zero padding", "width:90px;height:24px;padding:0", (16,16,90,24)),
        ("one margin side", "width:90px;height:24px;margin-left:14px", (30,16,106,40)),
        ("top margin", "width:90px;height:24px;margin-top:11px", (16,27,106,40)),
        ("uniform margin", "width:90px;height:24px;margin:5px", (21,21,106,40)),
        ("solid edge", "width:90px;height:24px;border-width:2px;border-color:#224477", (16,16,110,44)),
        ("border-box padding", "width:110px;height:38px;box-sizing:border-box;padding:2px 3px 4px 9px;border-width:2px", (16,16,110,38)),
        ("height ownership", "height:52px;width:100px;background-color:#125688", (16,16,116,68)),
    )
    for label, css, rect in geometries:
        cases.append(Case("paint/action geometry: " + label, style(f"#go{{{css}}}")+keeper,
                          ACT, done, 2, rectangles=(("go", rect),)))

    for label, source, args, expected, gen in (
        ("baseline hidden successor", swap,SNAP,go,1),
        ("reveal successor",swap,ACT,nxt,2),
        ("two-step success",swap,ACT+("--activate","2","next"),complete,3),
        ("initially disabled successor",ctl("go","Go")+ctl("next","Next","disabled")+click("go",'dom.setDisabled("next",false);dom.setDisabled("go",true);')+click("next",'dom.setText("next","Done");'),ACT,nxt,2),
        ("hide the sole mapped action",ctl("go","Go")+click("go",'dom.setHidden("go",true);'),ACT,(),2),
        ("enable and reveal one successor",ctl("go","Go")+ctl("next","Next","hidden disabled")+click("go",'dom.setHidden("go",true);dom.setDisabled("next",false);dom.setHidden("next",false);')+click("next",'dom.setText("next","Done");'),ACT,nxt,2),
        ("CSS hides revealed successor",style("#next{display:none}")+swap,ACT,(),2),
        ("disabled successor remains unmapped",ctl("go","Go")+ctl("next","Next","hidden disabled")+click("go",'dom.setHidden("go",true);dom.setHidden("next",false);')+click("next",'dom.setText("next","Done");'),ACT,(),2),
        ("ordered preserved sibling",swap+ctl("third","Third")+click("third",'dom.setText("third","Done");'),ACT,active(("next","Next"),("third","Third")),2),
        ("change own control availability",ctl("go","Go")+click("go",'dom.setDisabled("go",true);'),ACT,(),2),
    ):
        paint_boxes = {
            "baseline hidden successor": 1,
            "reveal successor": 1,
            "two-step success": 1,
            "initially disabled successor": 2,
            "hide the sole mapped action": 0,
            "enable and reveal one successor": 1,
            "CSS hides revealed successor": 0,
            "disabled successor remains unmapped": 1,
            "ordered preserved sibling": 2,
            "change own control availability": 1,
        }[label]
        cases.append(Case("journey: " + label, source, args, expected, gen, paint_boxes=paint_boxes))

    for label, source, args, diagnostic in (
        ("stale initial revision",keeper,("--activate","2","go"),"StaleGeneration"),
        ("stale second transition",swap,ACT+("--activate","1","next"),"StaleGeneration"),
        ("future second transition",swap,ACT+("--activate","3","next"),"StaleGeneration"),
        ("old hidden control before second step",swap,ACT+("--activate","2","go"),"InactiveControl"),
        ("hidden HTML attribute",ctl("go","Go","hidden")+click("go",'dom.setText("go","Gone");'),ACT,"InactiveControl"),
        ("hidden CSS selector",style("#go{display:none}")+keeper,ACT,"InactiveControl"),
        ("hidden parent CSS",style("section{display:none}")+"<section>"+keeper+"</section>",ACT,"InactiveControl"),
        ("disabled control",ctl("go","Go","disabled")+click("go",'dom.setText("go","Gone");'),ACT,"InactiveControl"),
        ("unknown control",keeper,("--activate","1","absent"),"UnknownElement"),
        ("noninteractive candidate",'<p id="go">Go</p>'+click("go",'dom.setText("go","Gone");'),ACT,"InactiveControl"),
    ):
        cases.append(Case("revision/eligibility: " + label,source,args,diagnostic=diagnostic))

    bad_scripts = (
        ("unknown host name", 'dom.unknown("go");', "HostRejected"),
        ("invalid identifier lookup", 'dom.setText("absent","Later");', "HostRejected"),
        ("invalid string type", 'dom.setText("go",12);', "HostRejected"),
        ("invalid disabled value", 'dom.setDisabled("go","no");', "HostRejected"),
        ("invalid hidden value", 'dom.setHidden("go",2);', "HostRejected"),
        ("unknown binding", 'unknown;', "MissingBinding"),
        ("constant reassignment", 'const x=2; x=3;', "ImmutableBinding"),
        ("invalid syntax after a journal edit", 'let x = ;', "InvalidSyntax"),
        ("unclosed string after an edit", "'open", "InvalidString"),
        ("out-of-range host arity", 'dom.setText("go");', "HostRejected"),
    )
    for label, suffix, diagnostic in bad_scripts:
        cases.append(Case("atomic script rejection: " + label,
                          ctl("go","Go")+click("go",'dom.setText("go","No partial frame");'+suffix), ACT,
                          diagnostic=diagnostic))

    for label, source, args, want, gen, diag in (
        ("inline binding",ctl("go","Go",'''onclick="dom.setText('go','Inline')"'''),ACT,active(("go","Inline")),2,""),
        ("empty inline handler rejected",ctl("go","Go",'onclick=""'),SNAP,(),1,"EmptyHandler"),
        ("duplicate block handler",keeper+click("go",'dom.setText("go","Other");'),SNAP,(),1,"DuplicateHandler"),
        ("duplicate inline and block handler",keeper.replace('id="go"', '''id="go" onclick="dom.setText('go','Other')"'''),SNAP,(),1,"DuplicateHandler"),
        ("external handler blocked",ctl("go","Go")+'<script data-on-click="go" src="fixtures/script.js"></script>',SNAP,(),1,"ExternalOrUnsupportedScript"),
        ("inert template handler",ctl("go","Go")+"<template>"+click("go",'dom.setText("go","Other");')+"</template>",SNAP,(),1,""),
        ("unbound control stays visible",ctl("go","Go"),SNAP,(),1,""),
        ("unbound control cannot activate",ctl("go","Go"),ACT,(),1,"NoHandler"),
        ("script without binding stays inert",ctl("go","Go")+'<script>dom.setText("go","No")</script>',SNAP,(),1,""),
        ("multiple IDs source order",keeper+ctl("next","Next")+click("next",'dom.setText("next","Other");'),SNAP,active(("go","Go"),("next","Next")),1,""),
    ):
        cases.append(Case("binding: " + label,source,args,want,gen,diag,
                          paint_boxes=1 if label == "unbound control stays visible" else None))

    for label, args, expected, viewport, fail in (
        ("regular viewport",(),go,(450,240),""),
        ("wide viewport",("--viewport","640","480"),go,(640,480),""),
        ("medium responsive breakpoint",("--viewport","300","240"),active(("small","Small"),),(300,240),""),
        ("one pixel above breakpoint",("--viewport","301","240"),go,(301,240),""),
        ("minimal viewport",("--viewport","58","40"),active(("small","Small"),),(58,40),""),
        ("invisible after full scroll",("--scroll","120"),(),(450,240),""),
        ("partially visible after scroll",("--scroll","31"),go,(450,240),""),
        ("bad viewport width",("--viewport","57","120"),(),(450,240),"usage:"),
        ("negative scroll",("--scroll","-1"),(),(450,240),"usage:"),
        ("incompatible script/viewport",("--scripted","--viewport","640","480"),(),(450,240),"usage:"),
    ):
        doc = style("@media(max-width:300px){#go{display:none}}@media(min-width:301px){#small{display:none}}")+keeper+ctl("small","Small")
        cases.append(Case("media/viewport: " + label,doc,args,expected,diagnostic=fail,viewport=viewport))

    for label, source, args, diag, expect, gen in (
        ("exact stdin cap",keeper+" "*(65536-len(keeper)),SNAP,"",go,1),
        ("over stdin cap",keeper+" "*(65537-len(keeper)),SNAP,"InputLimit",(),1),
        ("reveal unsupported layout",'<p id="status">Ready</p><section id="bad" hidden><table></table></section>'+ctl("go","Go")+click("go",'dom.setText("status","Changed");dom.setHidden("bad",false);'),ACT,"UnsupportedElement",(),1),
        ("malformed dormant syntax remains inert",ctl("go","Go")+click("go","let x = ;"),SNAP,"",go,1),
        ("autonomous script does not run",keeper+"<script>dom.setHidden('go',true)</script>",SNAP,"",go,1),
        ("eight explicit activations",keeper,tuple(x for n in range(1,9) for x in ("--activate",str(n),"go")),"",done,9),
        ("ninth activation rejected",keeper,tuple(x for n in range(1,10) for x in ("--activate",str(n),"go")),"usage:",(),1),
        ("partial command rejected",keeper,("--activate","1"),"usage:",(),1),
        ("ordinary cancellation preserves staged label",ctl("go","Go")+click("go",'event.preventDefault();dom.setText("go","Stopped");'),ACT,"",active(("go","Stopped"),),2),
        ("unsupported CSS fails before handler",style("#go{unknown-attribute:5px}")+keeper,ACT,"UnsupportedProperty",(),1),
    ):
        cases.append(Case("bounded entry: " + label,source,args,expect,gen,diag))

    for label, code, headers, source, args, diag, expect, gen in (
        ("HTML success",200,{"Content-Type":"text/html"},keeper,ACT,"",done,2),
        ("HTML type case and charset",200,{"Content-Type":"TEXT/HTML; charset=utf-8"},swap,ACT,"",nxt,2),
        ("explicit identity encoding",200,{"Content-Type":"text/html","Content-Encoding":"identity"},swap,ACT+("--activate","2","next"),"",complete,3),
        ("wrong media",200,{"Content-Type":"text/plain"},keeper,ACT,"NotHtml",(),1),
        ("missing media",200,{},keeper,ACT,"NotHtml",(),1),
        ("redirect not followed",302,{"Content-Type":"text/html","Location":"/fixture"},keeper,ACT,"RedirectNotAllowed",(),1),
        ("non-success",404,{"Content-Type":"text/html"},keeper,ACT,"UnexpectedStatus",(),1),
        ("unsupported response encoding",200,{"Content-Type":"text/html","Content-Encoding":"gzip"},keeper,ACT,"ContentEncodingNotAllowed",(),1),
        ("exact HTML body cap",200,{"Content-Type":"text/html"},keeper+" "*(16384-len(keeper)),ACT,"",done,2),
        ("oversized HTML body",200,{"Content-Type":"text/html"},keeper+" "*(16385-len(keeper)),ACT,"PayloadTooLarge",(),1),
    ):
        cases.append(Case("loopback: "+label,source,args,expect,gen,diag,network=(code,tuple(headers.items()))))
    if len(cases) != 100 or len({(c.document, c.argv, c.network) for c in cases}) != 100:
        raise ValueError("expected 100 distinct scenarios")
    return cases


def run_process(binary, case):
    args = case.argv
    encoded = case.document.encode("utf-8")
    if not case.network:
        return subprocess.run([str(binary),"snapshot",*args],input=encoded,capture_output=True,timeout=5)
    seen = []
    code, headers = case.network

    class Fixture(BaseHTTPRequestHandler):
        def log_message(self, *_):
            pass
        def do_GET(self):
            seen.append(self.path)
            self.send_response(code)
            for key,value in headers:
                self.send_header(key,value)
            self.send_header("Content-Length",str(len(encoded)))
            self.end_headers()
            try:
                self.wfile.write(encoded)
            except BrokenPipeError:
                pass

    with HTTPServer(("127.0.0.1",0),Fixture) as server:
        server.timeout = 1.5
        thread = Thread(target=server.handle_request,daemon=True)
        thread.start()
        completed = subprocess.run([str(binary),str(server.server_port),*args],capture_output=True,timeout=5)
        thread.join(2)
        if seen != ["/fixture"] or thread.is_alive():
            raise AssertionError(f"unexpected loopback exchange: {seen!r}")
        return completed


def verify(completed, case):
    if case.diagnostic:
        expected = 2 if case.diagnostic == "usage:" else 1
        assert completed.returncode == expected and not completed.stdout, (
            completed.returncode, completed.stdout[:80], completed.stderr)
        assert case.diagnostic.encode() in completed.stderr, completed.stderr
        return
    assert (completed.returncode, completed.stderr) == (0,b""), (completed.returncode, completed.stderr)
    frame = json.loads(completed.stdout)
    assert frame["schema"] == "zig-styled-browser/1"
    assert frame["generation"] == case.generation, frame["generation"]
    svg = ET.fromstring(frame["svg"])
    w,h = case.viewport
    assert svg.get("viewBox") == f"0 0 {w} {h}", svg.get("viewBox")
    assert frame["viewport"] == {"width":w,"height":h}
    named = "--scripted" in case.argv or "--activate" in case.argv or case.network
    actions = tuple((a.get("key"),a["name"]) for a in frame["actions"])
    expected_actions = case.actions if named else tuple((None,name) for _,name in case.actions)
    assert actions == expected_actions, (actions,expected_actions)
    paint = {
        tuple(float(el.attrib[k]) for k in KEYS)
        for el in svg.findall(NS+"rect") if all(k in el.attrib for k in KEYS)
    }
    if case.paint_boxes is not None:
        assert len(paint) == case.paint_boxes, (len(paint), case.paint_boxes)
    positions = {}
    for action in frame["actions"]:
        rect = tuple(action["rect"][k] for k in KEYS)
        x,y,width,height = rect
        assert 0 <= x < x+width <= w and 0 <= y < y+height <= h, rect
        assert rect in paint, rect
        positions[action.get("key")] = rect
    for key, rect in case.rectangles:
        assert positions[key] == rect, (positions[key],rect)
    fills = [el.get("fill") for el in svg.iter() if el.get("data-kind") == "glyph"]
    for color, count in case.glyphs:
        assert fills.count(color) == count, (color, fills.count(color), count)


def main():
    if not __debug__:
        raise SystemExit("refusing to run with verification assertions disabled")
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--zig",type=Path,required=True,help="native zig-styled-browser executable")
    parser.add_argument("--output",type=Path,required=True)
    args = parser.parse_args()
    binary = args.zig.resolve()
    corpus = build()
    rows = []
    for index, case in enumerate(corpus,1):
        row = {"id":f"INT{index:03}","track":"css_js_integration","feature":case.feature,
               "status":"pass","evidence":"zig_integration"}
        try:
            completed = run_process(binary,case)
            verify(completed,case)
        except (FileNotFoundError, PermissionError) as error:
            row.update(status="not_run",detail=str(error))
        except (AssertionError, subprocess.TimeoutExpired, ValueError, KeyError, ET.ParseError, OSError) as error:
            row.update(status="fail",detail=str(error))
        rows.append(row)
    args.output.write_text(json.dumps(rows,indent=2)+"\n",encoding="utf-8")
    tally = {s:sum(r["status"]==s for r in rows) for s in ("pass","fail","not_run")}
    print(f"integration: {tally}")
    return int(tally["pass"] != len(rows))


if __name__ == "__main__":
    raise SystemExit(main())
