"""Same-input Chromium comparison of owned link activation propagation."""
import argparse
import json
from pathlib import Path
import subprocess

from playwright.sync_api import sync_playwright

from owned_inline_journey import chrome_row, command, pinned, rendered_link
from product_journey import ALT, ALT_CSS, CHROME, CSS, FONT, NEXT, NEXT_CSS, REVISION, START, check, digest, fixture, receive

INITIALIZE = """
const link=document.getElementById('target');
const body=document.querySelector('body');
const html=document.documentElement;
let order='';
link.textContent='Ready';
"""
CASES = {
    "capture_target_bubble": ("""
        link.addEventListener('click',()=>{order+='t';},false);
        body.addEventListener('click',()=>{order+='b';});
        html.addEventListener('click',()=>{order+='h';});
        document.addEventListener('click',()=>{link.href=order==='DHBCTtbh'?'nested/alternate.html':'next.html';});
        link.addEventListener('click',()=>{order+='C';},true);
        html.addEventListener('click',()=>{order+='H';},true);
        document.addEventListener('click',()=>{order+='D';},true);
        link.addEventListener('click',()=>{order+='T';},true);
        body.addEventListener('click',()=>{order+='B';},true);
    """, ALT),
    "snapshot_per_phase": ("""
        const skip=()=>{order+='X';};
        const add=()=>{order+='A';};
        const same=()=>{order+='S';};
        link.addEventListener('click',same);
        link.addEventListener('click',same,false);
        link.addEventListener('click',same,true);
        link.addEventListener('click',()=>{link.addEventListener('click',skip,true);
            link.addEventListener('click',add); order+='C';},true);
        body.addEventListener('click',()=>{order+='B'; document.addEventListener('click',()=>{
            link.href=order==='BSCSA'?'nested/alternate.html':'next.html';
        });},true);
    """, ALT),
    "guard_initially_points_elsewhere": ("""
        document.addEventListener('click',()=>{order+='D';});
        html.addEventListener('click',()=>{order+='H';});
        body.addEventListener('click',()=>{order+='B';});
        link.addEventListener('click',()=>{order+='T';});
        document.addEventListener('click',()=>{link.href=order==='TBHD'?'next.html':'nested/alternate.html';});
    """, NEXT),
}


def compare(args, browser, name, script, expected):
    markup = "<script>" + INITIALIZE + script + "</script>"
    with fixture(markup) as (port, requests, assets):
        origin = f"http://127.0.0.1:{port}"
        with browser.new_context(service_workers="block", viewport={"width": 450, "height": 240}, device_scale_factor=1) as context:
            context.route("**/*", lambda route: route.continue_() if route.request.method == "GET" and route.request.url in {origin + path for path in assets} else route.abort())
            page = context.new_page()
            check(page.goto(origin + START).ok, name)
            chrome = [chrome_row(page, origin)]
            box = page.locator("#target").bounding_box()
            point = {"x": int(box["x"] + box["width"] / 2), "y": int(box["y"] + box["height"] / 2)}
            for step in ("click", "back", "click", "back", "forward"):
                if step == "click":
                    with page.expect_navigation(wait_until="load"):
                        page.mouse.click(point["x"], point["y"])
                    check(page.url == origin + expected, (name, page.url))
                else:
                    getattr(page, "go_" + step)(wait_until="load")
                chrome.append(chrome_row(page, origin))
        chrome_requests = requests.copy()
        requests.clear()
        cmd = pinned(args, port, assets, ALT, ALT_CSS)
        cmd += ["--owned-static-route", NEXT, assets[NEXT], NEXT_CSS, assets[NEXT_CSS]]
        cmd += ["--owned-parent-edge", ALT, "../next.html", NEXT]
        with subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE) as child:
            state = receive(child)
            native = [rendered_link(state)]
            for bad, expected_error in [
                ({"command": "click", "revision": state["revision"] + 1, **point}, "StaleRevision"),
                ({"command": "click", "revision": state["revision"], "x": 0, "y": 0}, "NoNavigationHit"),
                ({"command": "activate", "revision": state["revision"], "id": 1000}, "UnknownNavigationAction"),
            ]:
                check(receive(child, bad).get("error") == expected_error and requests == [START, CSS], (name, bad))
            check(receive(child, {"command": "current"}) == state, "failed activations changed frame")
            for step in ("click", "back", "activate", "back", "forward"):
                if step == "click":
                    state = command(child, state, step, **point)
                elif step == "activate":
                    state = command(child, state, step, id=state["frame"]["actions"][0]["id"])
                else:
                    state = command(child, state, step)
                check("error" not in state, (name, state))
                native.append(rendered_link(state))
            child.stdin.close()
            check(child.wait(timeout=8) == 0, name)
        check(native == chrome and requests == chrome_requests, (name, native, chrome, requests, chrome_requests))
        return {"chrome": chrome, "native": native, "requests": requests.copy(), "source_sha256": assets,
                "stale_missed_and_unknown_did_not_dispatch": True}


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
        report = {"scope": "authored trusted owned-click action path only", "cases": {
            name: compare(args, browser, name, source, expected) for name, (source, expected) in CASES.items()
        }, "native_sha256": digest(Path(args.native).read_bytes()), "chromium_sha256": CHROME, "font_sha256": FONT}
    Path(args.output).write_text(json.dumps(report, indent=2, sort_keys=True) + "\n")


if __name__ == "__main__":
    main()
