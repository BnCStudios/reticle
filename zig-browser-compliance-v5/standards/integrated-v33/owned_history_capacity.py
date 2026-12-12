"""Same-input physical clicks at the bounded owned history frontier."""
from argparse import ArgumentParser
from contextlib import contextmanager
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import subprocess
from threading import Thread

from owned_inline_journey import command, rendered_link
from product_journey import CHROME, FONT, REVISION, digest, document, native_fills, receive

A, B, C, CSS, JS = "/handbook/index.html", "/handbook/step.html", "/handbook/confirm.html", "/handbook/theme.css", "/handbook/confirm.js"
NAV = [("loop", B), ("again", A)] * 3 + [("finish", C)]
LINKS = {
    A: (("loop", "Repeat handbook", "step.html"), ("finish", "Confirm now", "confirm.html")),
    B: (("again", "Back to handbook", "index.html"),),
    C: (("target", "Confirm", "index.html"),),
}
CODE = b"""const action=document.getElementById('target');
let first=true;
action.addEventListener('click',e=>{
  if(first){ first=false; e.preventDefault(); action.textContent='Confirmed'; }
  else { action.textContent='Must not publish'; action.href='index.html'; }
});
"""


def simple(path):
    if path==C:
        return document("Confirm", '<script src="confirm.js"></script>', href="index.html")
    return ('<!doctype html><html><head><link rel="stylesheet" href="theme.css"></head><body>'
            + ''.join(f'<a id="{id_}" href="{href}">{label}</a>' for id_,label,href in LINKS[path]) + '</body></html>').encode()


ROUTES = {path: ("text/html",simple(path)) for path in (A,B,C)}
ROUTES[CSS] = ("text/css",b"a{display:block;width:146px;height:30px;color:#243653;text-decoration:none}")
ROUTES[JS] = ("text/javascript",CODE)


@contextmanager
def serve():
    wire=[]
    routes=dict(ROUTES)
    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            wire.append(self.path)
            if self.path not in routes:
                self.send_error(404)
                return
            mime,body=routes[self.path]
            self.send_response(200)
            self.send_header("Content-Type",mime)
            self.send_header("Content-Length",str(len(body)))
            self.send_header("Cache-Control","no-store")
            self.end_headers()
            self.wfile.write(body)
        def log_message(self,*_):
            pass
    with ThreadingHTTPServer(("127.0.0.1",0),Handler) as server:
        t=Thread(target=server.serve_forever,kwargs={"poll_interval":0.04},daemon=True)
        t.start()
        try:
            yield server.server_port,wire,routes
        finally:
            server.shutdown()
            t.join()


def at(el):
    box=el.bounding_box()
    point={"x":int(box["x"]+box["width"]/2),"y":int(box["y"]+box["height"]/2)}
    assert el.evaluate("(el,[x,y])=>document.elementFromPoint(x,y)===el",list(point.values()))
    return point


def ref(exe):
    from playwright.sync_api import sync_playwright

    assert digest(exe.read_bytes())==CHROME
    with serve() as (port,wire,_),sync_playwright() as p:
        origin=f"http://127.0.0.1:{port}"
        browser=p.chromium.launch(executable_path=exe,chromium_sandbox=True,
                                  args=["--disable-background-networking","--disable-sync"])
        assert browser.new_browser_cdp_session().send("Browser.getVersion")["revision"]==REVISION
        with browser.new_context(service_workers="block",viewport={"width":450,"height":240},device_scale_factor=1) as ctx:
            issues=[]
            allowed={origin+path for path in ROUTES}
            def intercept(r):
                if r.request.method=="GET" and r.request.url in allowed:
                    r.continue_()
                else:
                    issues.append(r.request.url)
                    r.abort()
            ctx.route("**/*",intercept)
            page=ctx.new_page()
            page.on("pageerror",lambda e:issues.append(str(e)))
            assert page.goto(origin+A,wait_until="load").ok
            points=[]
            for id_,path in NAV:
                point=at(page.locator("#"+id_))
                points.append(point)
                with page.expect_navigation(wait_until="load"):
                    page.mouse.click(**point)
                assert page.url==origin+path,page.url
            assert page.locator("#target").inner_text()=="Confirm"
            point=at(page.locator("#target"))
            points.append(point)
            before=wire[:]
            page.mouse.click(**point)
            assert page.locator("#target").inner_text()=="Confirmed"
            assert page.url==origin+C and wire==before and not issues,(wire,issues)
        browser.close()
    pre_last=[asset for path in [A]+[path for _,path in NAV[:-1]] for asset in (path,CSS)]
    assert wire[:len(pre_last)]==pre_last and wire[len(pre_last)]==C and sorted(wire[len(pre_last)+1:])==sorted([CSS,JS]),wire
    return {"points":points,"request_paths":wire,"held_path":C,"text":"Confirmed","canceled_added_wire":False}


def native(exe,font,expected,candidate):
    assert digest(font.read_bytes())==FONT
    d=lambda p: digest(ROUTES[p][1])
    def pin(path): return [path,d(path),CSS,d(CSS)]
    with serve() as (port,wire,_):
        args=[exe,str(port),"--local-journey","--document-path",A,"--font-regular",font,"--owned-click-event",
              "--owned-static-route",*pin(A),"--owned-static-route",*pin(B),
              "--owned-classic-route",*pin(C),JS,d(JS),str(len(CODE))]
        with subprocess.Popen(args,stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.PIPE) as child:
            view=receive(child)
            assert (view["path"],view["revision"])==(A,1)
            for idx, ((_,path),point) in enumerate(zip(NAV,expected["points"],strict=False),2):
                view=command(child,view,"click",**point)
                assert (view["path"],view["revision"])==(path,idx),view
            before=wire[:]
            assert before[:-2]==expected["request_paths"][:-2] and before[-2:]==[CSS,JS]
            assert rendered_link(view)["link"][0]=="Confirm" and view["back"] and not view["forward"]
            point=expected["points"][-1]
            observed=command(child,view,"click",**point)
            assert wire==before
            now=receive(child,{"command":"current"})
            if candidate:
                assert observed["revision"]==9 and observed["path"]==C and "error" not in observed
                assert observed["back"] and not observed["forward"] and now==observed
                assert rendered_link(observed)["link"][0]==expected["text"] and observed["frame"]["svg"]!=view["frame"]["svg"]
                assert native_fills(observed["frame"])==native_fills(view["frame"])
                denied=command(child,observed,"click",**point)
                assert (denied.get("error"),denied["revision"])==("HistoryLimit",9) and wire==before
                assert receive(child,{"command":"current"})==observed
                consumed=command(child,observed,"click",**point)
                assert (consumed.get("error"),consumed["revision"])==("InvalidInlineState",9) and wire==before
                assert receive(child,{"command":"current"})==observed
                back=command(child,observed,"back")
                assert (back["path"],back["revision"],back["forward"])==(A,10,True)
                fresh=command(child,back,"forward")
                assert (fresh["path"],fresh["revision"],fresh["forward"])==(C,11,False)
                assert rendered_link(fresh)["link"][0]=="Confirm" and wire[len(before):]==[A,CSS,C,CSS,JS]
                fresh_cancel=command(child,fresh,"click",**point)
                assert fresh_cancel["revision"]==12 and rendered_link(fresh_cancel)["link"][0]=="Confirmed"
                assert wire[len(before):]==[A,CSS,C,CSS,JS]
            else:
                assert (observed.get("error"),observed["revision"])==("HistoryLimit",8) and now==view
            child.stdin.close()
            assert child.wait(timeout=8)==0 and not child.stderr.read()
    return {"sha256":digest(exe.read_bytes()),"request_paths":wire,"current_revision":now["revision"],
            "held_path":now["path"],"text":rendered_link(now)["link"][0],"error":observed.get("error"),"canceled_added_wire":False}


def forward_control(exe,font,points):
    # This separate branch runs even on the original release, proving the
    # underlying stale realm / forward transaction contract already exists.
    d=lambda p: digest(ROUTES[p][1])
    def pin(path): return [path,d(path),CSS,d(CSS)]
    with serve() as (port,wire,routes):
        args=[exe,str(port),"--local-journey","--document-path",A,"--font-regular",font,"--owned-click-event",
              "--owned-static-route",*pin(A),"--owned-static-route",*pin(B),
              "--owned-classic-route",*pin(C),JS,d(JS),str(len(CODE))]
        with subprocess.Popen(args,stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.PIPE) as child:
            start=receive(child)
            cpoint,tpoint=points[-2:]
            current=command(child,start,"click",**cpoint)
            assert (current["path"],current["revision"])==(C,2)
            canceled=command(child,current,"click",**tpoint)
            assert canceled["revision"]==3 and rendered_link(canceled)["link"][0]=="Confirmed"
            arrived=command(child,canceled,"click",**tpoint)
            assert (arrived["path"],arrived["revision"])==(A,4)
            back=command(child,arrived,"back")
            assert (back["path"],back["revision"],back["forward"])==(C,5,True)
            held=command(child,back,"click",**tpoint)
            assert held["revision"]==6 and held["forward"] and rendered_link(held)["link"][0]=="Confirmed"
            before=wire[:]
            routes[A]=("text/html",ROUTES[A][1]+b"<!-- changed source -->")
            failed=command(child,held,"click",**tpoint)
            assert (failed.get("error"),failed["revision"])==("InvalidOwnedJourneyDocument",6)
            assert receive(child,{"command":"current"})==held and wire[len(before):]==[A]
            stale=command(child,held,"click",**tpoint)
            assert (stale.get("error"),stale["revision"])==("InvalidInlineState",6)
            assert wire[len(before):]==[A] and receive(child,{"command":"current"})==held
            routes[A]=ROUTES[A]
            ahead=command(child,held,"forward")
            assert (ahead["path"],ahead["revision"],ahead["forward"])==(A,7,False)
            assert ahead["frame"]==start["frame"] and wire[len(before):]==[A,A,CSS]
            child.stdin.close()
            assert child.wait(timeout=8)==0 and not child.stderr.read()
    return {"failure":failed["error"],"failed_request_paths":[A],"revision_retained":6,
            "forward_preserved":True,"consumed_refusal":stale["error"],"restored_revision":7}


if __name__=="__main__":
    p=ArgumentParser(description=__doc__)
    for name in ("chromium","native","font"):
        p.add_argument("--"+name,type=Path,required=True)
    p.add_argument("--candidate",action="store_true")
    args=p.parse_args()
    chrome=ref(args.chromium)
    old=native(args.native,args.font,chrome,args.candidate)
    print(json.dumps({"assets":{r:digest(b) for r,(_,b) in ROUTES.items()},"chromium":chrome,"native":old,
                      "forward_control":forward_control(args.native,args.font,chrome["points"])},sort_keys=True,indent=2))
