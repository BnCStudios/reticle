"""Same-input Chrome auto scroll restoration after viewport resize."""
import argparse
import json
from pathlib import Path
import subprocess

from playwright.sync_api import sync_playwright
from owned_resize_journey import AFTER, BEFORE, CSS, DEST, HEAD, ROSTER, ROUTES, START, TAIL, chrome_state, native_state, serve
from product_journey import CHROME, FONT, REVISION, check, digest, receive

HISTORY_VIEW = {"width": 380, "height": 480}
HISTORY_ROSTER = ROSTER + ROSTER
HISTORY_ROUTES = ROUTES | {
    DEST: ("text/html", HEAD + b'<a class="end" href="index.html">Landed</a>'
           b'<div class="space"></div><div class="space"></div>' + TAIL),
}


def oracle(args, browser):
    with serve(HISTORY_ROUTES) as (port, requests), browser.new_context(
            service_workers="block", viewport=BEFORE, device_scale_factor=1) as ctx:
        origin = f"http://127.0.0.1:{port}"
        ctx.route("**/*", lambda route: route.continue_() if route.request.method == "GET" and
                  route.request.url in {origin + path for path in HISTORY_ROUTES} else route.abort())
        page = ctx.new_page()
        check(page.goto(origin + START).ok, "initial Chrome navigation")
        if args.manual:
            page.evaluate("history.scrollRestoration = 'manual'")
        check(page.evaluate("history.scrollRestoration") == ("manual" if args.manual else "auto"), "history mode")
        page.evaluate("scrollTo(0,999)")
        page.set_viewport_size(AFTER)
        page.wait_for_function("scrollY === 260")
        first = chrome_state(page, origin)
        with page.expect_navigation(wait_until="load"):
            page.mouse.click(69, 400)
        if args.manual:
            page.evaluate("history.scrollRestoration = 'manual'")
        check(page.url == origin + DEST and requests == ROSTER, requests)
        page.evaluate("scrollTo(0,80)")
        page.set_viewport_size(HISTORY_VIEW)
        page.wait_for_function("scrollY === 80")
        destination = chrome_state(page, origin)
        rows = [first, destination]
        offsets = [0, 0] if args.manual else [200, 80]
        for direction, offset, prefix in zip(("back", "forward"), offsets, (6, 8)):
            getattr(page, "go_" + direction)(wait_until="load")
            page.wait_for_function("(offset) => scrollY === offset", arg=offset)
            rows.append(chrome_state(page, origin))
            if not args.manual and direction == "back":
                check(not page.evaluate("document.elementFromPoint(69,400)?.closest('a')"), rows[-1])
                check(page.evaluate("document.elementFromPoint(69,460)?.textContent") == "End", rows[-1])
                page.mouse.click(69, 400)
                check(page.url == origin + START, page.url)
            check(requests == HISTORY_ROSTER[:prefix] and rows[-1]["viewport"] == HISTORY_VIEW, (requests, rows[-1]))
        return rows


def native(args, chrome):
    responses = HISTORY_ROUTES.copy()
    with serve(responses) as (port, requests):
        command = [args.native, str(port), "--document-path", START, "--local-journey", "--font-regular", args.font_regular,
                   "--owned-scroll", "--viewport", "450", "240"]
        for path in (START, DEST):
            command += ["--owned-static-route", path, digest(HISTORY_ROUTES[path][1]), CSS, digest(HISTORY_ROUTES[CSS][1])]
        if not args.manual:
            command += ["--owned-auto-restore"]
            denied = subprocess.run([arg for arg in command if arg != "--owned-scroll"], input=b"", capture_output=True, timeout=8)
            check(denied.returncode != 0 and not denied.stdout and not requests and
                  b"UnsupportedOwnedScrollRestoration" in denied.stderr, denied.stderr)
        with subprocess.Popen(command, stdin=subprocess.PIPE, stdout=subprocess.PIPE) as child:
            state = receive(child)

            def run(name, **fields):
                return receive(child, {"command": name, "revision": state["revision"], **fields})

            state = run("scroll", offset_y=999)
            state = run("resize", **AFTER)
            first = state
            check(native_state(first) == chrome[0], (native_state(first), chrome[0]))
            state = run("click", x=69, y=400)
            check(state["path"] == DEST and requests == ROSTER, (state, requests))
            state = run("scroll", offset_y=80)
            state = run("resize", **HISTORY_VIEW)
            destination = state
            check(native_state(destination) == chrome[1], (native_state(destination), chrome[1]))
            # A changed on-roster response still returns no history update.
            # The successful comparison and control have separate GET ledgers.
            responses[CSS] = ("text/css", responses[CSS][1] + b"\n")
            failed = run("back")
            check(failed.get("error") == "InvalidOwnedJourneyStylesheet" and failed["revision"] == destination["revision"],
                  (failed, destination))
            check(receive(child, {"command": "current"}) == destination and requests == HISTORY_ROSTER[:6], requests)
            failed_requests = requests[4:]
            del requests[4:]
            responses[CSS] = HISTORY_ROUTES[CSS]
            rows = [first, destination]
            for direction, prefix, back in (("back", 6, False), ("forward", 8, True)):
                previous = state
                state = run(direction)
                check(state["revision"] == previous["revision"] + 1 and state["back"] == back and state["forward"] != back, state)
                stale = receive(child, {"command": "click", "revision": first["revision"], "x": 69, "y": 400})
                check(stale.get("error") == "StaleRevision" and requests == HISTORY_ROSTER[:prefix], (stale, requests))
                if not args.manual and direction == "back":
                    check(run("click", x=69, y=400).get("error") == "NoNavigationHit", state)
                    check(receive(child, {"command": "current"}) == state and requests == HISTORY_ROSTER[:prefix], requests)
                rows.append(state)
            child.stdin.close()
            check(child.wait(timeout=8) == 0, "native exit")
        rows = [native_state(row) for row in rows]
        check(rows == chrome, (rows, chrome))
        return {"frames": rows, "failed_reauth_requests": failed_requests}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for arg in ("chromium", "font-regular", "output"):
        parser.add_argument("--" + arg, required=True)
    parser.add_argument("--native")
    args = parser.parse_args()
    check(digest(Path(args.chromium).read_bytes()) == CHROME, "Chromium digest")
    check(digest(Path(args.font_regular).read_bytes()) == FONT, "font digest")
    report = {"request_roster": HISTORY_ROSTER, "pins": {p: digest(b) for p, (_, b) in HISTORY_ROUTES.items()}}
    with sync_playwright() as play:
        browser = play.chromium.launch(executable_path=args.chromium, chromium_sandbox=True, headless=True)
        check(browser.new_browser_cdp_session().send("Browser.getVersion")["revision"] == REVISION, "Chromium revision")
        for mode in ("auto", "manual"):
            args.manual = mode == "manual"
            chrome = oracle(args, browser)
            report[mode] = {"chrome": chrome, "native": native(args, chrome) if args.native else None}
        browser.close()
    Path(args.output).write_text(json.dumps(report, indent=2) + "\n")


if __name__ == "__main__":
    main()
