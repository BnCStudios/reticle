"""Check all authored linked-proof assertions and truthful scoped geometry."""
from pathlib import Path
import json
import sys

report = json.loads((Path(sys.argv[1])/"linked-proof.json").read_text())
assert len(report["scoped_contract"]) >= 5 and all(report["scoped_contract"].values()),report["scoped_contract"]
assert report["cases"]["underlined-link"]["native"]["exit"] != 0, "Live anchors require a separate paint/action model"
u = report["underline_only_picture_difference"]
a,b = (u[x]["ink_difference_bbox"] for x in ("chromium","native"))
assert len(a)==len(b)==4 and max(abs(x-y) for x,y in zip(a,b)) <= 1, u
assert a[3]-a[1] == b[3]-b[1], u
assert u["native"]["pixels_changed"] > 0
print(f"{len(report['scoped_contract'])} core linked checks and actual underline extent/atomic refusals verified")
