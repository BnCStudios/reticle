"""Compare one opt-in closed parent-relative hop on exact schema-2 inputs."""
import argparse
from collections import Counter
import json
from pathlib import Path
import subprocess

from playwright.sync_api import sync_playwright

from owned_classic_controls import controls
from owned_inline_journey import chrome_row, command, pinned, rendered_link
from product_journey import ALT, ALT_CSS, CASES, CHROME, CSS, FONT, JS, MUTATE, NEXT, NEXT_CSS, REVISION, START, check, digest, fixture, receive

EDGE = ["--owned-parent-edge", ALT, "../next.html", NEXT]


def request_stage(expected, raw):
    """Document first; sibling CSS/JS are concurrent in Chromium."""
    return bool(raw) and raw[0] == expected[0] and Counter(raw[1:]) == Counter(expected[1:])


def validate_request_stages(expected, native, chrome):
    check(len(native) == len(chrome) == len(expected), "navigation request stage count")
    for index, (wanted, actual, reference) in enumerate(zip(expected, native, chrome, strict=True)):
        # Native is deliberately sequential so that stylesheet and DOM
        # admission precede external script requests. Never sort globally:
        # the same request on a different visit is a real mismatch.
        check(actual == wanted and request_stage(wanted, reference),
              {"stage": index, "expected": wanted, "native": actual, "chromium": reference})


def compare(args, browser, case):
    with fixture(CASES[case]) as (port, requests, assets):
        baseline = json.loads(Path(__file__).with_name("product-journey-history-9a93b5f.json").read_text())["cases"][case]["routes_sha256"]
        check(assets == baseline, "fixture digest changed")
        origin = f"http://127.0.0.1:{port}"
        with browser.new_context(service_workers="block", viewport={"width": 450, "height": 240}, device_scale_factor=1) as context:
            context.route("**/*", lambda route: route.continue_() if route.request.method == "GET" and route.request.url in {origin + path for path in assets} else route.abort())
            page = context.new_page()
            check(page.goto(origin + START).ok, "initial Chrome frame")
            chrome = [chrome_row(page, origin)]
            chrome_stages = [requests.copy()]
            start = len(requests)
            points = []
            for step in ("click", "back", "forward", "click", "back", "forward"):
                if step == "click":
                    target = page.locator("#target")
                    box = target.bounding_box()
                    point = {"x": int(box["x"] + box["width"] / 2), "y": int(box["y"] + box["height"] / 2)}
                    check(target.evaluate("(a,[x,y])=>document.elementFromPoint(x,y)===a", list(point.values())), point)
                    points.append(point)
                    with page.expect_navigation(wait_until="load"):
                        page.mouse.click(point["x"], point["y"])
                else:
                    getattr(page, "go_" + step)(wait_until="load")
                chrome.append(chrome_row(page, origin))
                chrome_stages.append(requests[start:])
                start = len(requests)
        requests.clear()
        cmd = pinned(args, port, assets, ALT, ALT_CSS)
        if case == "external":
            cmd += ["--owned-classic-script", JS, assets[JS], str(len(MUTATE.encode()))]
        full_routes = cmd + ["--owned-static-route", NEXT, assets[NEXT], NEXT_CSS, assets[NEXT_CSS]]
        with subprocess.Popen(full_routes + EDGE, stdin=subprocess.PIPE, stdout=subprocess.PIPE) as child:
            state = receive(child)
            native = [rendered_link(state)]
            native_stages = [requests.copy()]
            start = len(requests)
            index = 0
            for step in ("click", "back", "forward", "click", "back", "forward"):
                if step == "click":
                    if case in ("inline", "external"):
                        state = command(child, state, "click", **points[index])
                    else:
                        state = command(child, state, "activate", id=state["frame"]["actions"][0]["id"])
                    index += 1
                else:
                    state = command(child, state, step)
                check("error" not in state, state)
                native.append(rendered_link(state))
                native_stages.append(requests[start:])
                start = len(requests)
            child.stdin.close()
            check(child.wait(timeout=8) == 0, "owned parent exit")
        check(native == chrome, {"native": native, "chrome": chrome})
        initial = [START, CSS] + ([JS] if case == "external" else [])
        nested = [ALT, ALT_CSS]
        target = [NEXT, NEXT_CSS]
        wanted = [initial, nested, initial, nested, target, nested, target]
        validate_request_stages(wanted, native_stages, chrome_stages)
        check(sum(native_stages, []) == requests, "unattributed native request")
        receipt = {"chrome": chrome, "native": native, "requests": requests.copy(), "source_sha256": assets,
                   "request_stages": {"native": native_stages, "chromium": chrome_stages}}
        requests.clear()
        for invalid in (cmd + EDGE, full_routes + EDGE[:-1] + ["/next.html"],
                        full_routes + ["--owned-parent-edge", START, "../docs/next.html", NEXT]):
            rejected = subprocess.run(invalid, input=b"", capture_output=True, timeout=8)
            check(rejected.returncode != 0 and not rejected.stdout and not requests, "unproved edge reached transport")
        with subprocess.Popen(full_routes, stdin=subprocess.PIPE, stdout=subprocess.PIPE) as child:
            first = receive(child)
            refused = command(child, first, "click", **points[0])
            check(refused.get("error") == "InvalidAnchorHref" and requests == initial + [ALT, ALT_CSS], refused)
            child.stdin.close()
            check(child.wait(timeout=8) == 0, "strict policy process exit")
        requests.clear()
        wrong_raw = ["--owned-parent-edge", ALT, "../index.html", START]
        with subprocess.Popen(full_routes + wrong_raw, stdin=subprocess.PIPE, stdout=subprocess.PIPE) as child:
            first = receive(child)
            refused = command(child, first, "click", **points[0])
            check(refused.get("error") == "UnsupportedOwnedParentLink" and requests == initial + [ALT, ALT_CSS], refused)
            check(receive(child, {"command": "current"}) == first, "different raw href changed publication")
            child.stdin.close()
            check(child.wait(timeout=8) == 0, "different href process exit")
        receipt["rejects_raw_href_other_than_exact_edge"] = True
        receipt["rejects_edge_from_inline_origin_before_network"] = True
        receipt["rejects_missing_target_pin_before_network"] = True
        receipt["rejects_wrong_canonical_target_before_network"] = True
        receipt["without_edge_refuses_existing_parent_href"] = True
        return receipt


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
        report = {"scope": "exact authored trusted loopback closed edge", "cases": {name: compare(args, browser, name) for name in ("inline", "listener_only", "external")},
                  "native_sha256": digest(Path(args.native).read_bytes()), "chromium_sha256": CHROME, "font_sha256": FONT}
    report["external_controls"] = controls(args)
    Path(args.output).write_text(json.dumps(report, indent=2, sort_keys=True) + "\n")


if __name__ == "__main__":
    main()
