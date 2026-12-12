"""Pinned Chrome physical keyboard focus, activation, and reloaded history."""
import argparse
import json
from pathlib import Path
import subprocess
from io import BytesIO
from xml.etree import ElementTree

from PIL import Image
from playwright.sync_api import sync_playwright
from owned_resize_journey import BEFORE, CSS, DEST, HEAD, ROSTER, START, TAIL, serve
from product_journey import CHROME, FONT, REVISION, check, digest, receive

HISTORY_ROSTER = ROSTER + ROSTER
FOCUS_COLOR = "#345678"
STYLE = (b"html,body{margin:0}a{display:block;width:120px;height:40px;color:#112233;text-decoration:none}"
         b"a:focus{outline:2px solid #345678;outline-offset:-2px}")
ROUTES = {
    START: ("text/html", HEAD + b'<a id="first" href="next.html">First</a><a id="second" href="next.html">Second</a>' + TAIL),
    DEST: ("text/html", HEAD + b'<a id="return" href="index.html">Return</a><a id="other" href="index.html">Other</a>' + TAIL),
    CSS: ("text/css", STYLE),
}
STEPS = ("Tab", "Tab", "Shift+Tab", "Enter", "Tab", "back", "Tab", "forward", "Tab")
ORDERS = (None, "First", "Second", "First", None, "Return", None, "First", None, "Return")


def chrome_state(page, origin):
    result = page.evaluate("""() => {
        const focused = document.activeElement;
        const actions = [...document.querySelectorAll('a')].map(a=>{
            const r=a.getBoundingClientRect();
            return {name:a.textContent, href:a.getAttribute('href'), rect:{x:r.x,y:r.y,width:r.width,height:r.height}};
        });
        return {focus:focused.tagName==='BODY' ? null : focused.textContent, actions, offset_y:scrollY};
    }""")
    result["path"] = page.url.removeprefix(origin)
    with Image.open(BytesIO(page.screenshot())) as shot:
        rgb = shot.convert("RGB")
        result["outline"] = {}
        for action in result["actions"]:
            r = action["rect"]
            crop = rgb.crop((r["x"], r["y"], r["x"]+r["width"], r["y"]+r["height"]))
            result["outline"][action["name"]] = dict((px, count) for count, px in crop.getcolors(maxcolors=r["width"]*r["height"])).get((52,86,120), 0)
    check(sum(result["outline"].values()) == (0 if result["focus"] is None else 624), result)
    return result


def native_state(frame):
    outline = {action["name"]: 0 for action in frame["frame"]["actions"]}
    focused = None
    for action in frame["frame"]["actions"]:
        if frame["focus_id"] == action["id"]:
            focused = action["name"]
    root = ElementTree.fromstring(frame["frame"]["svg"])
    for item in root.iter():
        if item.get("fill") != FOCUS_COLOR:
            continue
        check(item.tag.endswith("}polygon") and focused is not None, item.tag)
        vertices = [tuple(map(float, p.split(","))) for p in item.get("points").split()]
        area2 = sum(x0*y1-x1*y0 for (x0,y0),(x1,y1) in zip(vertices, vertices[1:] + vertices[:1]))
        outline[focused] += int(abs(area2) / 2)
    return {"focus": focused, "outline": outline, "offset_y": frame["offset_y"], "path": frame["path"],
            "actions": [{k:a[k] for k in ("name","href","rect")} for a in frame["frame"]["actions"]]}


def chromium(browser):
    with serve(ROUTES) as (port, requests), browser.new_context(
            service_workers="block", viewport=BEFORE, device_scale_factor=1) as ctx:
        origin = f"http://127.0.0.1:{port}"
        ctx.route("**/*", lambda route: route.continue_() if route.request.method == "GET" and
                  route.request.url in {origin + path for path in ROUTES} else route.abort())
        page = ctx.new_page()
        check(page.goto(origin+START).ok, "load")
        rows = [chrome_state(page, origin)]
        for name in STEPS:
            if name in ("back", "forward"):
                getattr(page, "go_"+name)(wait_until="load")
            elif name == "Enter":
                with page.expect_navigation(wait_until="load"):
                    page.keyboard.press(name)
            else:
                page.keyboard.press(name)
            rows.append(chrome_state(page, origin))
        check(tuple(row["focus"] for row in rows) == ORDERS and requests == HISTORY_ROSTER, (rows, requests))
        return rows


def argv(args, port, routes):
    command = [args.native, str(port), "--document-path", START, "--local-journey", "--font-regular", args.font_regular,
               "--owned-scroll", "--owned-keyboard", "--owned-auto-restore"]
    for path in (START, DEST):
        command += ["--owned-static-route", path, digest(routes[path][1]), CSS, digest(routes[CSS][1])]
    return command


def native(args, chrome):
    with serve(ROUTES) as (port, requests):
        command = argv(args, port, ROUTES)
        denied = subprocess.run([arg for arg in command if arg not in ("--owned-scroll","--owned-auto-restore")],
                                input=b"", capture_output=True, timeout=8)
        check(denied.returncode != 0 and not denied.stdout and not requests and
              b"UnsupportedOwnedKeyboardScope" in denied.stderr, denied.stderr)
        with subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE) as child:
            state = receive(child)
            rows = [native_state(state)]
            for i, name in enumerate(STEPS):
                previous = state
                if name in ("back", "forward"):
                    command = {"command":name,"revision":state["revision"]}
                else:
                    command = {"command":"key","revision":state["revision"],"key":name.replace("+","_").lower()}
                state = receive(child, command)
                check(state["revision"] == previous["revision"] + 1, state)
                rows.append(native_state(state))
                expected = 2 if i < 3 else 4 if i < 5 else 6 if i < 7 else 8
                check(requests == HISTORY_ROSTER[:expected], requests)
                refused = receive(child, command)
                check(refused.get("error") == "StaleRevision", refused)
                if i == 1:
                    refused = receive(child, {"command":"key","revision":state["revision"],"key":"tab"})
                    check(refused.get("error") == "UnsupportedKeyboardBoundary", refused)
                    check(receive(child, {"command":"current"}) == state and requests == HISTORY_ROSTER[:2], requests)
            child.stdin.close()
            check(child.wait(timeout=8) == 0, "exit")
        check(rows == chrome, (rows, chrome))
    routes = ROUTES | {START: ("text/html", ROUTES[START][1].replace(b'id="first"',b'id="first" tabindex="2"'))}
    with serve(routes) as (port, requests):
        denied = subprocess.run(argv(args, port, routes), input=b"", capture_output=True, timeout=8)
        check(denied.returncode != 0 and not denied.stdout and requests == ROSTER[:2] and
              b"UnsupportedOwnedKeyboardRoster" in denied.stderr, denied.stderr)
    return rows


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for arg in ("chromium", "font-regular", "output"):
        parser.add_argument("--"+arg, required=True)
    parser.add_argument("--native")
    args = parser.parse_args()
    check(digest(Path(args.chromium).read_bytes()) == CHROME, "Chromium digest")
    check(digest(Path(args.font_regular).read_bytes()) == FONT, "font digest")
    with sync_playwright() as play:
        browser = play.chromium.launch(executable_path=args.chromium, chromium_sandbox=True, headless=True)
        check(browser.new_browser_cdp_session().send("Browser.getVersion")["revision"] == REVISION, "Chromium revision")
        chrome = chromium(browser)
        browser.close()
    report = {"request_roster": HISTORY_ROSTER, "chrome": chrome, "native": native(args,chrome) if args.native else None,
              "pins": {p:digest(b) for p,(_,b) in ROUTES.items()}}
    Path(args.output).write_text(json.dumps(report, indent=2)+"\n")


if __name__ == "__main__":
    main()
