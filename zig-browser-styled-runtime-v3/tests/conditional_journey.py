"""Explicit local conditional GET transaction: one origin, no live visits."""
from argparse import ArgumentParser
from contextlib import contextmanager
from hashlib import sha256
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import json
from pathlib import Path
import selectors
import subprocess
from threading import Thread

PIN="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
A="/docs/start.html"
B="/docs/next.html"
C="/docs/theme.css"
OTHER="/docs/new.css"
HEAD=b'<!doctype html><html><head><link rel="stylesheet" href="theme.css"></head><body>'
TAIL=b"</body></html>"
COLOR1="#112233"
COLOR2="#315273"
COLOR3="#794532"

def css(color):
    return (f"html,body{{margin:0}} a{{display:block;width:120px;height:28px;color:{color};text-decoration:none}}").encode()

class Site:
    def __init__(self):
        self.routes={
            A: ("text/html", HEAD+b'<a href="next.html">Next</a>'+TAIL, '"start"'),
            B: ("text/html", HEAD+b'<a href="start.html">Back</a>'+TAIL, '"next"'),
            C: ("text/css", css(COLOR1), '"c1"'),
        }
        self.force_wrong_css_304=False
        self.no_store_css=False
        self.calls=[]

    def color(self,color,tag):
        self.routes[C]=("text/css", css(color), tag)

@contextmanager
def serve():
    site=Site()
    class Handler(BaseHTTPRequestHandler):
        def do_GET(self):
            route=site.routes.get(self.path)
            if route is None:
                self.send_error(404)
                return
            mime,body,tag=route
            conditional=self.headers.get("If-None-Match")
            matches=conditional==tag
            use_304=matches or self.path==C and site.force_wrong_css_304
            status=304 if use_304 else 200
            no_store=self.path==C and site.no_store_css
            effective='"wrong"' if self.path==C and site.force_wrong_css_304 else tag
            sent=b"" if use_304 else body
            site.calls.append([self.path,conditional,status,len(sent)])
            self.send_response(status)
            if not use_304:
                self.send_header("Content-Type",mime)
                self.send_header("Content-Length",str(len(body)))
            self.send_header("Cache-Control","no-store" if no_store else "no-cache")
            self.send_header("ETag",effective)
            self.end_headers()
            if sent:
                self.wfile.write(sent)

        def log_message(self,*_args):
            pass
    with ThreadingHTTPServer(("127.0.0.1",0),Handler) as server:
        t=Thread(target=server.serve_forever,kwargs={"poll_interval":0.05},daemon=True)
        t.start()
        try:
            yield server.server_port,site
        finally:
            server.shutdown()
            t.join()

def reference(exe):
    from playwright.sync_api import sync_playwright
    assert sha256(exe.read_bytes()).hexdigest()==PIN
    with serve() as (port,site), sync_playwright() as pw:
        browser=pw.chromium.launch(executable_path=str(exe.resolve()),chromium_sandbox=True,
                                    args=["--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1"])
        # Do NOT install a Playwright route interceptor: it disables
        # Chromium's HTTP cache and hides the propagation we observe.
        ctx=browser.new_context(service_workers="block")
        page=ctx.new_page()
        origin=f"http://127.0.0.1:{port}"
        requested=[]
        page.on("request",lambda r:requested.append(r.url))
        assert page.goto(origin+A).ok
        first=page.locator("a").evaluate("e=>getComputedStyle(e).color")
        assert page.reload().ok
        assert page.locator("a").evaluate("e=>getComputedStyle(e).color")==first
        site.color(COLOR2,'"c2"')
        assert page.reload().ok
        changed=page.locator("a").evaluate("e=>getComputedStyle(e).color")
        assert changed=="rgb(49, 82, 115)" and first=="rgb(17, 34, 51)"
        assert all(u in (origin+A,origin+C) for u in requested),requested
        assert [x[:3] for x in site.calls]==[
            [A,None,200],[C,None,200],[A,None,200],[C,'"c1"',304],[A,None,200],[C,'"c1"',200]
        ],site.calls
        ctx.close()
        browser.close()
    return {"first":first,"changed":changed,"wire":site.calls}

def native(exe, font):
    with serve() as (port,site):
        args=[exe,str(port),"--document-path",A,"--local-journey","--revalidate-local","--font-regular",font]
        with subprocess.Popen(args,stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.PIPE) as process:
            def one(cmd=None,**fields):
                if cmd:
                    process.stdin.write(json.dumps({"command":cmd,**fields}).encode()+b"\n")
                    process.stdin.flush()
                with selectors.DefaultSelector() as query:
                    query.register(process.stdout,selectors.EVENT_READ)
                    assert query.select(7),"CLI did not flush"
                    return json.loads(process.stdout.readline())

            start=one()
            assert (start["revision"],start["path"])==(1,A) and COLOR1 in start["frame"]["svg"],start
            refresh=one("reload",revision=1)
            assert (refresh["revision"],refresh["frame"])==(2,start["frame"]),refresh
            assert [x[:3] for x in site.calls]==[[A,None,200],[C,None,200],[A,None,200],[C,'"c1"',304]],site.calls
            assert site.calls[2][3]>0 and site.calls[3][3]==0
            site.color(COLOR2,'"c2"')
            changed=one("reload",revision=2)
            assert changed["revision"]==3 and COLOR2 in changed["frame"]["svg"] and COLOR1 not in changed["frame"]["svg"],changed
            assert [x[:3] for x in site.calls[-2:]]==[[A,None,200],[C,'"c1"',200]],site.calls
            link=changed["frame"]["actions"][0]["id"]
            branch=one("activate",revision=3,id=link)
            assert branch["path"]==B and branch["revision"]==4
            assert [x[:3] for x in site.calls[-2:]]==[[B,None,200],[C,None,200]],site.calls
            back=one("back",revision=4)
            assert back["forward"] and back["frame"]==changed["frame"] and back["revision"]==5
            warm=one("reload",revision=5)
            assert warm["revision"]==6 and warm["forward"] and warm["frame"]==back["frame"]
            assert [x[:3] for x in site.calls[-2:]]==[[A,None,200],[C,None,200]],site.calls

            site.force_wrong_css_304=True
            failed=one("reload",revision=6)
            assert (failed.get("error"),failed["revision"])==("UnprovedNotModified",6),failed
            assert one("current")==warm
            site.force_wrong_css_304=False
            assert [x[:3] for x in site.calls[-2:]]==[[A,None,200],[C,'"c2"',304]],site.calls
            site.color(COLOR3,'"c3"')
            site.no_store_css=True
            uncacheable=one("reload",revision=6)
            assert uncacheable["revision"]==7 and uncacheable["forward"] and COLOR3 in uncacheable["frame"]["svg"]
            assert [x[:3] for x in site.calls[-2:]]==[[A,None,200],[C,'"c2"',200]],site.calls
            repeated=one("reload",revision=7)
            assert repeated["revision"]==8 and repeated["frame"]==uncacheable["frame"]
            assert [x[:3] for x in site.calls[-2:]]==[[A,None,200],[C,None,200]],site.calls
            current_count=len(site.calls)
            forward=one("forward",revision=8)
            assert forward["revision"]==9 and forward["path"]==B and forward["frame"]==branch["frame"]
            assert len(site.calls)==current_count
            process.stdin.close()
            assert process.wait(timeout=7)==0 and not process.stderr.read()
    with serve() as (port, selected):
        command=[exe,str(port),"--document-path",A,"--local-journey","--revalidate-local","--font-regular",font]
        with subprocess.Popen(command,stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.PIPE) as browser:
            def get():
                with selectors.DefaultSelector() as wait:
                    wait.register(browser.stdout,selectors.EVENT_READ)
                    assert wait.select(7),"CLI did not flush changed href result"
                return json.loads(browser.stdout.readline())
            old=get()
            assert old["revision"]==1 and COLOR1 in old["frame"]["svg"]
            # A newly fetched HTML response changes the selected href.
            # Even the same opaque tag for two URLs grants no byte reuse.
            selected.routes[A]=("text/html", HEAD.replace(b"theme.css",b"new.css")+b'<a href="next.html">Fresh link</a>'+TAIL, '"new-doc"')
            selected.routes[OTHER]=("text/css", css(COLOR2), '"c1"')
            browser.stdin.write(b'{"command":"reload","revision":1}\n')
            browser.stdin.flush()
            new=get()
            assert new["revision"]==2 and COLOR2 in new["frame"]["svg"] and COLOR1 not in new["frame"]["svg"],new
            assert [a["name"] for a in new["frame"]["actions"]]==["Fresh link"]
            assert [x[:3] for x in selected.calls]==[[A,None,200],[C,None,200],[A,None,200],[OTHER,None,200]]
            browser.stdin.close()
            assert browser.wait(timeout=7)==0 and not browser.stderr.read()
    with serve() as (port, denied_scope):
        command=[exe,str(port),"--document-path",A,"--local-journey","--revalidate-local","--font-regular",font]
        for extra in (["--recover-static-html","--parser-live-dom"], ["--capture-origin","https://react.dev"],
                      ["--http-html-bytes"], ["--owned-static-route",A,sha256(denied_scope.routes[A][1]).hexdigest(),
                                              C,sha256(denied_scope.routes[C][1]).hexdigest()]):
            denied=subprocess.run(command+extra,input=b"",capture_output=True,timeout=7)
            assert denied.returncode!=0 and not denied.stdout and b"InvalidRevalidatedJourneyScope" in denied.stderr,denied
        assert not denied_scope.calls,denied_scope.calls

    with serve() as (port, unsolicited):
        unsolicited.force_wrong_css_304=True
        new=[exe,str(port),"--document-path",A,"--local-journey","--revalidate-local","--font-regular",font]
        denied=subprocess.run(new,input=b"",capture_output=True,timeout=7)
        assert denied.returncode!=0 and not denied.stdout and b"UnexpectedNotModified" in denied.stderr,denied
        assert [x[:3] for x in unsolicited.calls]==[[A,None,200],[C,None,304]]
    misused=subprocess.run([exe,"snapshot","--revalidate-local"],input=b"<p>unread</p>",capture_output=True,timeout=7)
    assert misused.returncode!=0 and not misused.stdout and b"InvalidRevalidatedJourneyScope" in misused.stderr,misused
    return {"first":COLOR1,"changed":COLOR2,"rollback":failed["error"],"last_forward":forward["path"],"wire":site.calls,
            "unsolicited_refused":True,"wrong_command_refused":True,"scope_excluded_before_wire":True,
            "fresh_href_wire":selected.calls}


if __name__=="__main__":
    p=ArgumentParser()
    p.add_argument("--chromium",type=Path)
    p.add_argument("--native",type=Path)
    p.add_argument("--font",type=Path)
    args=p.parse_args()
    assert args.native or args.chromium
    report={}
    if args.chromium:
        report["chromium"]=reference(args.chromium)
    if args.native:
        report["native"]=native(args.native,args.font)
    if args.chromium and args.native:
        assert report["chromium"]["wire"]==report["native"]["wire"][:6]
    print(json.dumps(report,indent=2,sort_keys=True))
