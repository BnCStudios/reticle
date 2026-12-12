"""Observe real Chromium click cancellation and retained state on unchanged input."""
import argparse
import json
from pathlib import Path
import subprocess

from playwright.sync_api import sync_playwright

from owned_inline_journey import chrome_row, command, pinned, rendered_link
from product_journey import ALT, ALT_CSS, CHROME, CSS, FONT, NEXT, NEXT_CSS, REVISION, START, check, digest, fixture, receive

SOURCE = """
const link=document.getElementById('target');
const body=document.querySelector('body');
let count=0;
let previous;
document.addEventListener('click', e=>{
    if(e.target===link && e.currentTarget===document && e.eventPhase===1 &&
       e.type==='click' && e.cancelable && e.bubbles && !e.defaultPrevented) {
        count+=1;
        if(count===1) { previous=e; e.preventDefault(); }
    }
},true);
link.addEventListener('click', e=>{
    if(e.currentTarget===link && e.eventPhase===2 && e===previous && e.defaultPrevented) count+=1;
});
body.addEventListener('click', e=>{
    if(count===3 && e!==previous && !e.defaultPrevented && e.eventPhase===3 &&
       e.currentTarget===body && e.target===link) link.href='nested/alternate.html';
});
"""
REPAINT = """
const link=document.getElementById('target');
let first=true;
link.addEventListener('click',e=>{
  if(first){first=false;e.preventDefault();link.textContent='Confirmed';link.href='nested/alternate.html';}
});
"""
STALE = """let previous; document.addEventListener('click',e=>{
    if(previous===undefined){previous=e;e.preventDefault();} else {previous.preventDefault();}
});"""
MUTATE = """const link=document.getElementById('target');
document.addEventListener('click',e=>{link.textContent='';e.preventDefault();});"""

WRONG_RECEIVER = """document.addEventListener('click',e=>{
    const stop=e.preventDefault;
    ({stop:stop}).stop();
});"""


def launch(args, port, assets):
    return pinned(args, port, assets, ALT, ALT_CSS) + [
        "--owned-static-route", NEXT, assets[NEXT], NEXT_CSS, assets[NEXT_CSS],
        "--owned-parent-edge", ALT, "../next.html", NEXT,
    ]


def compare(args, browser, source, repaints):
    with fixture("<script>" + source + "</script>") as (port, requests, assets):
        origin = f"http://127.0.0.1:{port}"
        with browser.new_context(service_workers="block", viewport={"width": 450, "height": 240}, device_scale_factor=1) as ctx:
            ctx.route("**/*", lambda route: route.continue_() if route.request.method == "GET" and route.request.url in {origin + path for path in assets} else route.abort())
            page = ctx.new_page()
            check(page.goto(origin + START).ok, "initial")
            chrome = [chrome_row(page, origin)]
            box = page.locator("#target").bounding_box()
            point = {"x": int(box["x"] + box["width"] / 2), "y": int(box["y"] + box["height"] / 2)}
            page.mouse.click(point["x"], point["y"])
            check(requests == [START, CSS] and page.url == origin + START, requests)
            chrome.append(chrome_row(page, origin))
            with page.expect_navigation(wait_until="load"):
                page.mouse.click(point["x"], point["y"])
            check(page.url == origin + ALT, page.url)
            chrome.append(chrome_row(page, origin))
            for op in ("back", "forward"):
                getattr(page, "go_" + op)(wait_until="load")
                chrome.append(chrome_row(page, origin))
        chrome_requests = requests.copy()
        requests.clear()
        cmd = launch(args, port, assets)
        old = subprocess.run(cmd, input=b"", capture_output=True, timeout=8)
        check(old.returncode != 0 and not old.stdout and b"HostRejected" in old.stderr and requests == [START, CSS], old.stderr)
        requests.clear()
        with subprocess.Popen(cmd + ["--owned-click-event"], stdin=subprocess.PIPE, stdout=subprocess.PIPE) as child:
            initial = receive(child)
            native = [rendered_link(initial)]
            canceled = command(child, initial, "click", **point)
            check(canceled["revision"] == initial["revision"] + 1 and (canceled["frame"] != initial["frame"]) == repaints and
                  not canceled["back"] and not canceled["forward"] and requests == [START, CSS], canceled)
            check(command(child, initial, "click", **point).get("error") == "StaleRevision", "old activation can replay")
            painted = rendered_link(canceled)
            if repaints:
                check(painted["link"][:2] == ["Confirmed", "nested/alternate.html"] and
                      painted["link"][2] == native[0]["link"][2] and canceled["frame"]["svg"] != initial["frame"]["svg"], painted)
            native.append(painted)
            current = command(child, canceled, "activate", id=canceled["frame"]["actions"][0]["id"])
            for op in ("back", "forward"):
                native.append(rendered_link(current))
                current = command(child, current, op)
            native.append(rendered_link(current))
            child.stdin.close()
            check(child.wait(timeout=8) == 0, "owned process exit")
        check(chrome == native and requests == chrome_requests, (chrome, native, requests, chrome_requests))
        return {"chrome": chrome, "native": native, "requests": requests.copy(), "source_sha256": assets,
                "no_capability_refuses": True, "canceled_advance_invalidates_old_revision": True}


def controls(args):
    result = {}
    for name, code, error in (("stale_event_cannot_affect_new_turn", STALE, "HostRejected"),
                              ("unpaintable_canceled_mutation_never_publishes", MUTATE, "UnsupportedOwnedLinkProjection"),
                              ("wrong_receiver_cannot_cancel", WRONG_RECEIVER, "ScriptThrow")):
        with fixture("<script>" + code + "</script>") as (port, requests, assets):
            with subprocess.Popen(launch(args, port, assets) + ["--owned-click-event"], stdin=subprocess.PIPE, stdout=subprocess.PIPE) as child:
                current = receive(child)
                point = {"x": 12, "y": 12}
                if code == STALE:
                    current = command(child, current, "click", **point)
                failed = command(child, current, "click", **point)
                check(failed.get("error") == error, failed)
                check(receive(child, {"command": "current"}) == current and requests == [START, CSS], requests)
                check(command(child, current, "click", **point).get("error") == "InvalidInlineState", "consumed turn retried")
                child.stdin.close()
                check(child.wait(timeout=8) == 0, "controls exit")
                result[name] = True
    return result


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for param in ("native", "chromium", "font-regular", "output"):
        parser.add_argument("--" + param, required=True)
    args = parser.parse_args()
    check(digest(Path(args.chromium).read_bytes()) == CHROME, "Chromium SHA mismatch")
    check(digest(Path(args.font_regular).read_bytes()) == FONT, "font SHA mismatch")
    with sync_playwright() as p:
        browser = p.chromium.launch(executable_path=args.chromium, chromium_sandbox=True, headless=True)
        cdp = browser.new_browser_cdp_session()
        check(cdp.send("Browser.getVersion")["revision"] == REVISION, "Chromium revision mismatch")
        report = {"scope": "one authenticated action with explicit event authority", "case": compare(args, browser, SOURCE, False),
                  "repaint": compare(args, browser, REPAINT, True),
                  "native_sha256": digest(Path(args.native).read_bytes()), "chromium_sha256": CHROME,
                  "font_sha256": FONT, "controls": controls(args)}
    Path(args.output).write_text(json.dumps(report, indent=2, sort_keys=True) + "\n")


if __name__ == "__main__":
    main()
