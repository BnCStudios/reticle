"""Compare physical keyboard focus, ink, and link navigation across resize."""
import argparse
import json
from io import BytesIO
from pathlib import Path
import resource
import subprocess

from PIL import Image
from playwright.sync_api import sync_playwright

from owned_keyboard_journey import ROUTES, argv, native_state
from owned_resize_journey import BEFORE, CSS, DEST, ROSTER, START, serve
from product_journey import CHROME, FONT, REVISION, check, digest, receive

AFTER = {"width": 380, "height": 240}
ROUTES = ROUTES | {CSS: ("text/css", ROUTES[CSS][1] + b"@media(max-width:400px){a{width:70px}}")}
FOCUSES = (None, "First", "Second", "Second", "First", None, None, "First")
WIRES = (2, 2, 2, 2, 2, 4, 6, 6)


def chrome_state(page, origin):
    row = page.evaluate("""() => {
        const f = document.activeElement;
        return {
            focus: f.tagName === 'BODY' ? null : f.textContent,
            actions: [...document.querySelectorAll('a')].map(a => {
                const {x,y,width,height} = a.getBoundingClientRect();
                return {name:a.textContent, href:a.getAttribute('href'), rect:{x,y,width,height}};
            }),
            offset_y: scrollY
        };
    }""")
    row["path"] = page.url.removeprefix(origin)
    row["outline"] = {}
    with Image.open(BytesIO(page.screenshot())) as shot:
        rgb = shot.convert("RGB")
        for action in row["actions"]:
            x, y, w, h = (action["rect"][k] for k in ("x", "y", "width", "height"))
            ink = rgb.crop((x, y, x + w, y + h)).getcolors(maxcolors=w * h)
            count = {color: pixels for pixels, color in ink}.get((52, 86, 120), 0)
            row["outline"][action["name"]] = count
    return row


def chrome(args):
    with serve(ROUTES) as (port, requests), sync_playwright() as pw:
        origin = f"http://127.0.0.1:{port}"
        browser = pw.chromium.launch(executable_path=args.chromium, chromium_sandbox=True, args=[
            "--disable-background-networking", "--disable-sync",
            "--host-resolver-rules=MAP * ~NOTFOUND, EXCLUDE 127.0.0.1",
        ])
        check(browser.new_browser_cdp_session().send("Browser.getVersion")["revision"] == REVISION, "Chromium revision")
        ctx = browser.new_context(viewport=BEFORE, service_workers="block", java_script_enabled=False)
        permitted = {origin + p for p in ROUTES}
        ctx.route("**/*", lambda r: r.continue_() if r.request.method == "GET" and r.request.url in permitted else r.abort())
        p = ctx.new_page()
        check(p.goto(origin + START).ok, "initial route")
        rows = [chrome_state(p, origin)]
        for step in ("Tab", "Tab", "resize", "Shift+Tab", "Enter", "back", "Tab"):
            if step == "resize":
                p.set_viewport_size(AFTER)
            elif step == "Enter":
                with p.expect_navigation(wait_until="load"):
                    p.keyboard.press(step)
                check(p.url == origin + DEST, p.url)
            elif step == "back":
                p.go_back(wait_until="load")
                check(p.url == origin + START, p.url)
            else:
                p.keyboard.press(step)
            rows.append(chrome_state(p, origin))
            check(len(requests) == WIRES[len(rows) - 1], requests)
        check(requests == ROSTER + ROSTER[:2], requests)
        check(tuple(r["focus"] for r in rows) == FOCUSES, rows)
        check(rows[2]["outline"]["Second"] == 624 and rows[3]["outline"]["Second"] == 424, rows)
        check(all(a["rect"]["width"] == (120 if i < 3 else 70)
                  for i,r in enumerate(rows) for a in r["actions"]), rows)
        browser.close()
        return rows


def native(args, expected, baseline):
    with serve(ROUTES) as (port, requests):
        flags = argv(args, port, ROUTES) + ["--viewport", str(BEFORE["width"]), str(BEFORE["height"])]
        if baseline:
            flags[0] = args.baseline
        with subprocess.Popen(flags, stdin=subprocess.PIPE, stdout=subprocess.PIPE) as p:
            state = receive(p)
            rows = [native_state(state)]
            for n, step in enumerate(("tab", "tab", "resize", "shift_tab", "enter", "back", "tab"), 1):
                revision = state["revision"]
                cmd = {"revision": revision, "command": "key", "key": step}
                if step == "resize":
                    cmd = {"revision": revision, "command": "resize", **AFTER}
                elif step == "back":
                    cmd = {"revision": revision, "command": "back"}
                prior = state
                state = receive(p, cmd)
                if baseline and step == "resize":
                    check(state.get("error") == "UnsupportedOwnedViewportScope", state)
                    check(receive(p, {"command":"current"}) == prior and requests == ROSTER[:2], requests)
                    p.stdin.close()
                    check(p.wait(timeout=8) == 0, "baseline close")
                    return {"first_divergence": step, "error": state["error"], "prior_rows": rows}
                check(state["revision"] == revision + 1, state)
                check(requests == (ROSTER + ROSTER[:2])[:WIRES[n]], requests)
                check(receive(p, cmd).get("error") == "StaleRevision", "stale command")
                current = native_state(state)
                check(current == expected[n], (step, current, expected[n]))
                rows.append(current)
                if step == "resize":
                    check(state["focus_id"] == prior["focus_id"], state["focus_id"])
                    check([a["id"] for a in state["frame"]["actions"]] ==
                          [a["id"] for a in prior["frame"]["actions"]], "action identity")
                    invalid = receive(p, dict(command="resize", revision=state["revision"], width=380, height=60))
                    check(invalid.get("error") in ("UnsupportedOwnedKeyboardRoster", "UncertifiedOwnedScroll"), invalid)
                    check(receive(p, {"command":"current"}) == state and requests == ROSTER[:2], requests)
                    noop = receive(p, dict(command="resize", revision=state["revision"], **AFTER))
                    check(noop == state and requests == ROSTER[:2], noop)
            check(rows == expected, rows)
            p.stdin.close()
            check(p.wait(timeout=8) == 0, "candidate close")
            return {"rows": rows, "wire": requests}


def main():
    p = argparse.ArgumentParser(description=__doc__)
    for name in ("chromium", "font-regular", "baseline", "output"):
        p.add_argument("--" + name, required=True)
    p.add_argument("--native")
    a = p.parse_args()
    check(digest(Path(a.chromium).read_bytes()) == CHROME, "Chromium digest")
    check(digest(Path(a.font_regular).read_bytes()) == FONT, "font digest")
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    resource.setrlimit(resource.RLIMIT_STACK, (8388608, 8388608))
    oracle = chrome(a)
    result = {
        "scope": "Authored loopback journey with scripts off; not site or WPT credit.",
        "pins": {path: digest(body) for path, (_, body) in ROUTES.items()},
        "reference": oracle,
        "baseline": native(a, oracle, True),
        "candidate": native(a, oracle, False) if a.native else None,
    }
    with Path(a.output).open("x", encoding="utf-8") as out:
        json.dump(result, out, indent=2)
        out.write("\n")


if __name__ == "__main__":
    main()
