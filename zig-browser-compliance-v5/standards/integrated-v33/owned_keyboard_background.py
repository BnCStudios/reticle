"""Physical root/background blur in the existing explicit static keyboard scope."""
from argparse import ArgumentParser
import json
from pathlib import Path
import subprocess

from owned_keyboard_journey import BEFORE, CSS, DEST, ROUTES, START, argv, chrome_state, native_state, serve
from product_journey import CHROME, FONT, REVISION, digest, receive

# Sample both body-height bands and the blank viewport beneath the body.
POINTS = ((260, 10), (260, 46), (260, 150))


def key(child, row, k):
    return receive(child, {"command": "key", "revision": row["revision"], "key": k})


def click(child, row, point, revision=None):
    return receive(child, {"command": "click", "revision": row["revision"] if revision is None else revision,
                           "x": point[0], "y": point[1]})


def current(child):
    return receive(child, {"command": "current"})


def chrome(browser, point):
    with serve(ROUTES) as (port, wire), browser.new_context(
        service_workers="block", viewport=BEFORE, device_scale_factor=1,
    ) as ctx:
        origin = f"http://127.0.0.1:{port}"
        allow = {origin + path for path in ROUTES}
        outside = []
        def route(r):
            if r.request.method == "GET" and r.request.url in allow:
                r.continue_()
            else:
                outside.append(r.request.url)
                r.abort()
        ctx.route("**/*", route)
        page = ctx.new_page()
        assert page.goto(origin + START, wait_until="load").ok
        page.keyboard.press("Tab")
        page.keyboard.press("Tab")
        focused = chrome_state(page, origin)
        hit = page.evaluate("([x,y]) => document.elementFromPoint(x,y).tagName", point)
        assert hit in ("HTML","BODY") and focused["focus"] == "Second"
        start_wire = wire[:]
        page.mouse.click(*point)
        blurred = chrome_state(page,origin)
        assert blurred["focus"] is None and blurred["path"] == START
        page.keyboard.press("Enter")
        assert chrome_state(page,origin) == blurred
        page.keyboard.press("Tab")
        retab = chrome_state(page,origin)
        assert wire == start_wire == [START,CSS] and not outside
        return {"hit":hit, "point":point, "states":[focused,blurred,retab],"requests":wire[:]}


def native(args, stock, candidate):
    point = stock["point"]
    with serve(ROUTES) as (port, wire), subprocess.Popen(
        argv(args,port,ROUTES), stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE,
    ) as child:
        start = receive(child)
        assert click(child,start,point).get("error") == "NoNavigationHit" and current(child) == start
        first = key(child,start,"tab")
        second = key(child,first,"tab")
        assert second["revision"] == 3 and native_state(second) == stock["states"][0]
        stale = click(child,second,point,revision=first["revision"])
        assert stale.get("error") == "StaleRevision" and current(child) == second
        outside = click(child,second,(BEFORE["width"], point[1]))
        assert outside.get("error") == "NoNavigationHit" and current(child) == second
        result = click(child,second,point)
        assert wire == stock["requests"] and not second["back"] and not second["forward"]
        if candidate:
            assert result["revision"] == 4 and current(child) == result and not result["back"] and not result["forward"]
            assert native_state(result) == stock["states"][1] and result["frame"] == start["frame"]
            nofocus = key(child,result,"enter")
            assert nofocus == result and wire == stock["requests"]
            nohit = click(child,result,point)
            assert nohit.get("error") == "NoNavigationHit" and current(child) == result
            first = key(child,result,"tab")
            assert first["revision"] == 5 and native_state(first) == stock["states"][2]
            landed = key(child,first,"enter")
            assert (landed["path"],landed["revision"]) == (DEST,6) and wire == [START,CSS,DEST,CSS]
            back = receive(child,{"command":"back","revision":6})
            assert back["path"] == START and back["revision"] == 7 and back["forward"]
            second = key(child,key(child,back,"tab"),"tab")
            held_wire = wire[:]
            again = click(child,second,point)
            assert (again["path"],again["revision"],again["forward"]) == (START,10,True)
            assert current(child) == again and native_state(again) == stock["states"][1] and wire == held_wire
            ahead = receive(child,{"command":"forward","revision":again["revision"]})
            assert (ahead["path"],ahead["revision"],ahead["forward"]) == (DEST,11,False)
            assert wire == held_wire + [DEST,CSS]
        else:
            assert result.get("error") == "NoNavigationHit" and result["revision"] == 3 and current(child) == second
        child.stdin.close()
        assert child.wait(timeout=8) == 0 and not child.stderr.read()
    return {"error":result.get("error"),"revision_after_click":result["revision"],
            "requests":wire[:], "stale_and_outside_retained":True}


def negative_and_target_controls(args):
    scope_results = {}
    # The existing non-keyboard profile intentionally does not admit :focus.
    inert = ROUTES | {CSS: ("text/css",ROUTES[CSS][1].split(b"a:focus{",1)[0])}
    for scope in ("owned", "unowned"):
        with serve(inert) as (port, wire):
            if scope == "owned":
                opts = [item for item in argv(args, port, inert) if item != "--owned-keyboard"]
            else:
                opts = [args.native,str(port),"--local-journey","--document-path",START,"--font-regular",args.font_regular]
            with subprocess.Popen(opts, stdin=subprocess.PIPE, stdout=subprocess.PIPE, stderr=subprocess.PIPE) as child:
                first = receive(child)
                response = click(child, first, POINTS[0])
                assert response.get("error") == "NoNavigationHit" and current(child) == first and wire == [START,CSS]
                child.stdin.close()
                assert child.wait(timeout=8)==0 and not child.stderr.read()
            scope_results[scope] = True
    variants = (
        (b"</body>", b"<button>Another control</button></body>", "UnsupportedOwnedScrollScope"),
        (b'<a id="first"', b'<a tabindex="2" id="first"', "UnsupportedOwnedKeyboardRoster"),
    )
    for orig, altered, expected_error in variants:
        fixture = ROUTES | {START: ("text/html", ROUTES[START][1].replace(orig,altered))}
        with serve(fixture) as (port, wire):
            blocked = subprocess.run(argv(args,port,fixture),input=b"",capture_output=True,timeout=8)
            assert blocked.returncode and not blocked.stdout and expected_error.encode() in blocked.stderr, blocked.stderr
            assert wire == [START,CSS]
    with serve(ROUTES) as (port, wire), subprocess.Popen(
        argv(args,port,ROUTES),stdin=subprocess.PIPE,stdout=subprocess.PIPE,stderr=subprocess.PIPE,
    ) as child:
        first = receive(child)
        focused = key(child,first,"tab")
        target = native_state(focused)["actions"][1]["rect"]
        point = (target["x"]+target["width"]//2,target["y"]+target["height"]//2)
        next_page = click(child,focused,point)
        assert next_page["revision"] == 3 and next_page["path"] == DEST and next_page["back"]
        assert wire == [START,CSS,DEST,CSS]
        child.stdin.close()
        assert child.wait(timeout=8)==0 and not child.stderr.read()
    return {"non_keyboard_scopes_refuse":scope_results,"another_authored_control_is_not_a_blank_hit":True,
            "actual_target_retains_navigation":True}


if __name__ == "__main__":
    from playwright.sync_api import sync_playwright

    a=ArgumentParser(description=__doc__)
    for k in ("chromium","native","font-regular"):
        a.add_argument("--"+k,required=True,type=Path)
    a.add_argument("--candidate",action="store_true")
    args=a.parse_args()
    assert digest(args.chromium.read_bytes()) == CHROME and digest(args.font_regular.read_bytes()) == FONT
    with sync_playwright() as pw:
        browser=pw.chromium.launch(executable_path=args.chromium,chromium_sandbox=True,
                                   args=["--disable-background-networking","--disable-sync"])
        assert browser.new_browser_cdp_session().send("Browser.getVersion")["revision"] == REVISION
        rows=[chrome(browser,point) for point in POINTS]
        browser.close()
    results=[native(args,row,args.candidate) for row in rows]
    print(json.dumps({"assets":{p:digest(b) for p,(_,b) in ROUTES.items()},"chrome":rows,"native":results,
                      "scope_and_target_controls":negative_and_target_controls(args),
                      "native_sha256":digest(args.native.read_bytes()),"chrome_sha256":CHROME},indent=2,sort_keys=True))
