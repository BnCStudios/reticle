"""Pinned Chromium oracle for the expectations in Zig's linear timing unit tests.

The WAAPI is used solely as a Chromium inspection interface. It is not a Zig
implementation feature. This script does not launch or benchmark Zig itself.
"""
import argparse
import hashlib
import json
import math
from pathlib import Path

from playwright.sync_api import sync_playwright

CHROMIUM_SHA256 = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
TOLERANCE = 1e-9
CASES = [
    ("integer-boundaries", 1000, 200, 3, "both", "normal", [
        (199, 0, 0), (200, 0, 0), (1199.5, 0, .9995), (1200, 1, 0), (3200, 2, 1), (5000, 2, 1),
    ]),
    ("negative-delay", 1000, -1500, 2, "both", "alternate", [
        (-250, 1, .75), (0, 1, .5), (500, 1, 0),
    ]),
    ("fractional-alternate", 100, 0, 2.25, "forwards", "alternate", [
        (100, 1, 1), (125, 1, .75), (225, 2, .25),
    ]),
    ("fractional-alternate-reverse", 100, 0, 2.25, "forwards", "alternate-reverse", [
        (0, 0, 1), (100, 1, 0), (225, 2, .75),
    ]),
    ("zero-duration-finite", 0, 50, 2.25, "both", "normal", [
        (49, 0, 0), (50, 2, .25),
    ]),
    ("zero-duration-infinite-alternate-reverse", 0, 50, "Infinity", "both", "alternate-reverse", [
        (49, 0, 1), (50, "Infinity", 1),
    ]),
    ("zero-duration-infinite-reverse", 0, 50, "Infinity", "both", "reverse", [
        (49, 0, 1), (50, "Infinity", 0),
    ]),
    ("infinite-repeat", 4, 1, "Infinity", "none", "alternate", [
        (0, None, None), (14, 3, .75), (4000002, 1000000, .25),
    ]),
]
KNOWN_DISAGREEMENT = ("zero-duration-infinite-alternate-reverse", 50)
OBSERVE = """([times, options]) => {
    if (options.iterations === 'Infinity') options.iterations = Infinity;
    const animation = document.querySelector('#proof').animate(
        [{opacity: 0}, {opacity: 1}], options);
    animation.pause();
    const rows = times.map(t => {
        animation.currentTime = t;
        const result = animation.effect.getComputedTiming();
        return [result.currentIteration === Infinity ? 'Infinity' : result.currentIteration, result.progress];
    });
    animation.cancel();
    return rows;
}"""

def matches(observed, expected):
    if observed[0] != expected[0]:
        return False
    if observed[1] is None or expected[1] is None:
        return observed[1] is expected[1]
    return math.isclose(observed[1], expected[1], abs_tol=TOLERANCE, rel_tol=0)

def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--chromium", required=True, type=lambda p: Path(p).resolve())
    parser.add_argument("--output", required=True, type=Path)
    args = parser.parse_args()
    if hashlib.sha256(args.chromium.read_bytes()).hexdigest() != CHROMIUM_SHA256:
        raise ValueError("not the pinned headless Chromium binary")

    rows = []
    with sync_playwright() as playwright:
        browser = playwright.chromium.launch(
            executable_path=str(args.chromium), chromium_sandbox=True,
            args=["--disable-background-networking", "--disable-sync",
                  "--host-resolver-rules=MAP * ~NOTFOUND"],
        )
        page = browser.new_page(offline=True)
        page.set_content('<p id="proof">synthetic animation timing fixture</p>')
        for name, duration, delay, iterations, fill, direction, samples in CASES:
            timing = dict(duration=duration, delay=delay, iterations=iterations, fill=fill, direction=direction)
            result = page.evaluate(OBSERVE, [[row[0] for row in samples], timing])
            for (local_time, expected_iteration, expected_progress), observed in zip(samples, result, strict=True):
                expected = [expected_iteration, expected_progress]
                agrees = matches(observed, expected)
                known = (name, local_time) == KNOWN_DISAGREEMENT
                if known:
                    if agrees or observed != ["Infinity", 0]:
                        raise AssertionError((name, local_time, observed, "known discrepancy changed"))
                elif not agrees:
                    raise AssertionError((name, local_time, observed, expected))
                rows.append(dict(case=name, local_time_ms=local_time, timing=timing,
                                 native_unit_expectation=expected, chromium=observed,
                                 within_tolerance=agrees))
        version = browser.version
        browser.close()

    report = dict(
        scope="Synthetic Chromium getComputedTiming() versus explicit spec expectations used by the Zig timing unit tests; the script does not invoke Zig.",
        chromium=dict(version=version, sha256=CHROMIUM_SHA256),
        progress_absolute_tolerance=TOLERANCE,
        compared_samples=len(rows),
        matches=sum(row["within_tolerance"] for row in rows),
        specification="https://www.w3.org/TR/web-animations-1/#calculating-the-directed-progress",
        known_disagreement="Zero-duration, infinite alternate-reverse after-fill: Web Animations §4.9.1 uses forwards direction for an infinite current iteration; pinned Chromium samples reverse.",
        columns=["current_iteration", "directed_linear_progress"],
        rows=rows,
    )
    args.output.parent.mkdir(parents=True, exist_ok=True)
    args.output.write_text(json.dumps(report, indent=2, allow_nan=False) + "\n")
    print(f'{report["matches"]}/{report["compared_samples"]} agree; one known semantic disagreement.')

if __name__ == "__main__":
    main()
