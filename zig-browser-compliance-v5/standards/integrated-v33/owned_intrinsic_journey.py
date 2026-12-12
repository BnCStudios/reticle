"""Same-input Chromium resize and recertified integer hit geometry."""
import argparse
import json
from pathlib import Path
import subprocess
from xml.etree import ElementTree

from playwright.sync_api import sync_playwright
from owned_inline_journey import base, command, older, pinned, rendered_link
from product_journey import CHROME, CSS, FONT, REVISION, START, check, digest, document, receive

DEST = "/docs/alternate.html"
SCRIPT = """
const a=document.getElementById('target');
let changed=false;
a.addEventListener('click',e=>{
  if(!changed){e.preventDefault();changed=true;a.textContent='Go';a.href='alternate.html';}
});
"""
FIRST = document("Continue", "<script>" + SCRIPT + "</script>")
DESTINATION = document("Landed").replace(b'id="target"', b'id="done"')
SHEET = (b'a{display:block;width:120px;height:40px;font-family:"Noto Sans";'
         b'font-size:16px;color:#112233;text-decoration:none}'
         b'#target{width:max-content}')


def chrome_record(page, origin):
    action = page.locator("a")
    box = action.bounding_box()
    return {"path": page.url.removeprefix(origin), "label": action.text_content(), "href": action.get_attribute("href"),
            "color": action.evaluate("(e)=>getComputedStyle(e).color"),
            "rect_64": {k: round(v * 64) for k, v in box.items()}}


def native_record(state):
    frame = state["frame"]
    action, = frame["actions"]
    rect = {k: v * 64 for k, v in action["rect"].items()}
    if (x := action.get("horizontal_64")) is not None:
        check((x["x_px64"] + x["width_px64"] + 63) // 64 - action["rect"]["x"] == action["rect"]["width"], x)
        rect["width"], rect["x"] = x["width_px64"], x["x_px64"]
    fill = rendered_link(state)["link"][3]
    rgb = ", ".join(str(int(fill[i:i+2], 16)) for i in (1, 3, 5))
    return {"path": state["path"], "label": action["name"], "href": action["href"],
            "color": f"rgb({rgb})", "rect_64": rect}


def compare(args, browser):
    with older() as (port, requests, assets, routes):
        origin = f"http://127.0.0.1:{port}"
        over = {START: ("text/html", FIRST), DEST: ("text/html", DESTINATION), CSS: ("text/css", SHEET)}
        routes.update(over)
        assets.update({p: digest(body) for p, (_, body) in over.items()})
        with browser.new_context(service_workers="block", viewport={"width": 450, "height": 240}, device_scale_factor=1) as context:
            context.route("**/*", lambda route: route.continue_() if route.request.method == "GET" and route.request.url in {origin + path for path in routes} else route.abort())
            page = context.new_page()
            check(page.goto(origin + START).ok, "initial")
            chrome = [chrome_record(page, origin)]
            check(page.evaluate("document.elementFromPoint(76,15).id") == "target", "inside fractional right edge")
            page.mouse.click(76, 15)
            chrome.append(chrome_record(page, origin))
            check(requests == [START, CSS] and chrome[1]["label"] == "Go", chrome)
            check(page.evaluate("document.elementFromPoint(30,15).id") != "target", "outside new right edge")
            check(page.evaluate("document.elementFromPoint(29,15).id") == "target", "inside new right edge")
            page.mouse.click(30, 15)
            check(requests == [START, CSS], requests)
            with page.expect_navigation(wait_until="load"):
                page.mouse.click(29, 15)
            chrome.append(chrome_record(page, origin))
            for op in ("back", "forward"):
                getattr(page, "go_" + op)(wait_until="load")
                chrome.append(chrome_record(page, origin))
        expected = requests.copy()
        requests.clear()
        cmd = pinned(args, port, assets, DEST, CSS) + ["--owned-click-event"]
        with subprocess.Popen(cmd, stdin=subprocess.PIPE, stdout=subprocess.PIPE) as child:
            first = receive(child)
            native = [native_record(first)]
            changed = command(child, first, "click", x=76, y=15)
            check(changed["revision"] == first["revision"] + 1 and not changed["back"] and not changed["forward"] and
                  requests == [START, CSS], changed)
            native.append(native_record(changed))
            for state, x, failure in ((first, 76, "StaleRevision"), (changed, 30, "NoNavigationHit")):
                check(command(child, state, "click", x=x, y=15).get("error") == failure, failure)
                check(receive(child, {"command": "current"}) == changed and requests == [START, CSS], requests)
            first_glyphs = ElementTree.fromstring(first["frame"]["svg"]).findall(".//*[@data-kind='trusted-glyph']")
            changed_glyphs = ElementTree.fromstring(changed["frame"]["svg"]).findall(".//*[@data-kind='trusted-glyph']")
            check(len(first_glyphs) == 8 and len(changed_glyphs) == 2 and first["frame"]["svg"] != changed["frame"]["svg"], "real repaint")
            state = command(child, changed, "click", x=29, y=15)
            for op in ("back", "forward"):
                native.append(native_record(state))
                state = command(child, state, op)
            native.append(native_record(state))
            child.stdin.close()
            check(child.wait(timeout=8) == 0, "native exit")
        check(native == chrome and requests == expected, (native, chrome, requests, expected))
        requests.clear()
        unowned = subprocess.run(base(args, port), input=b"", capture_output=True, timeout=8)
        check(unowned.returncode != 0 and not unowned.stdout and b"UnsupportedIntrinsicInlineSize" in unowned.stderr and
              requests == [START, CSS], (unowned.stderr, requests))
        return {"sources": assets, "native": native, "chrome": chrome, "requests": expected,
                "scope_controls": ["old_revision_refusal", "new_outside_hit_refusal", "unowned_link_refusal"],
                "glyph_counts": [len(first_glyphs), len(changed_glyphs)]}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for name in ("native", "chromium", "font-regular", "output"):
        parser.add_argument("--" + name, required=True)
    args = parser.parse_args()
    check(digest(Path(args.chromium).read_bytes()) == CHROME, "Chrome identity changed")
    check(digest(Path(args.font_regular).read_bytes()) == FONT, "face identity changed")
    with sync_playwright() as play:
        browser = play.chromium.launch(executable_path=args.chromium, chromium_sandbox=True, headless=True)
        check(browser.new_browser_cdp_session().send("Browser.getVersion")["revision"] == REVISION, "Chrome revision")
        result = {"case": compare(args, browser), "native_sha256": digest(Path(args.native).read_bytes()),
                  "chromium_sha256": CHROME, "font_sha256": FONT}
    Path(args.output).write_text(json.dumps(result, indent=2, sort_keys=True) + "\n")


if __name__ == "__main__":
    main()
