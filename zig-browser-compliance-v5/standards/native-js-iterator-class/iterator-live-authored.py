"""Replay unchanged parser-live HTML through real Chromium and optional installed product."""
import argparse
import json
from pathlib import Path
import sys

p = argparse.ArgumentParser(description=__doc__)
p.add_argument('--helper-root', required=True)
p.add_argument('--chrome', required=True, type=Path)
p.add_argument('--previous', type=Path)
p.add_argument('--candidate', type=Path)
args = p.parse_args()
sys.path.insert(0, args.helper_root)
from parser_live_render import (ACTIVE, CHROMIUM_158, authored_pixels,
                                expect_native, run, sha, sync_playwright, view)

src = Path(__file__).with_name('iterator-live-authored.html').read_bytes()
assert sha(args.chrome.read_bytes()) == CHROMIUM_158
boxes = [('joined-correctly', (0, 0, 96, 24), '#1e40af')]
with sync_playwright() as p:
    browser = p.chromium.launch(executable_path=str(args.chrome), headless=True, chromium_sandbox=True)
    context = browser.new_context(viewport={'width':160,'height':90}, device_scale_factor=1, offline=True,
                                  timezone_id='America/Los_Angeles', service_workers='block')
    pixels, geometry = view(context, src, ['joined-correctly','before'])
    assert pixels == authored_pixels(boxes)
    assert geometry == {'joined-correctly': [[0,0,96,24],'rgb(30, 64, 175)'], 'before': None}
    evidence = dict(original_sha256=sha(src), chromium_rgb_sha256=sha(pixels), exact_rgb_geometry=geometry,
                    candidate_verified=False)
    if args.previous:
        previous = run(str(args.previous.resolve()), ACTIVE, src)
        assert previous.returncode and not previous.stdout
        evidence['previous_refusal'] = previous.stderr.decode().splitlines()[-1]
    if args.candidate:
        evidence.update(expect_native(str(args.candidate.resolve()),src,boxes,pixels,context))
        evidence['candidate_verified'] = True
    context.close()
    browser.close()
    print(json.dumps(evidence, indent=2))
