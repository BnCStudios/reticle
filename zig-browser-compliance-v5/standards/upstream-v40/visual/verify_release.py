"""Tie the marked visual evidence, suite cohort and failed Dashboard to one binary."""
import argparse
from hashlib import sha256
import json
from pathlib import Path
from shutil import copy2
from tempfile import TemporaryDirectory
import subprocess
import sys

MARGIN="css/css-flexbox/flexbox_margin.html"
ITEMS="css/css-flexbox/flex-container-margin.html"
STRETCH="css/css-flexbox/flexbox_justifycontent-stretch.html"

def read(path):
    return json.loads(path.read_text())

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("output",type=Path)
    p.add_argument("binary",type=Path)
    p.add_argument("--allow-pending-cohort",action="store_true")
    a=p.parse_args()
    folder=a.output
    pin=sha256(a.binary.read_bytes()).hexdigest()
    wpt=read(folder/"wpt-release/wpt-exact.json")
    assert wpt["native_sha256"]==pin
    assert set((MARGIN,ITEMS,STRETCH))<=wpt["cases"].keys() and len(wpt["cases"])==6
    for name,row in wpt["cases"].items():
        assert row["chromium_pair"]["status"]=="pass"
        for side in ("test","reference"):
            raw=(folder/"wpt-release"/f"{Path(name).stem}-{side}.html").read_bytes()
            assert sha256(raw).hexdigest()==row[side]["sha256"]
            n=row[side]["native"]
            if n["exit"]:
                assert n["exit"]==1 and n["stdout_bytes"]==0
        if name==MARGIN:
            assert row["native_pair"]["status"]=="pass" and row["native_pair"]["different_pixels"]==0
            for side in ("test","reference"):
                assert row[side]["cross_engine"]["different_pixels"]==0
            assert row["test"]["prior_actual"]["exit"]==1
        elif name==STRETCH:
            assert row["native_pair"]["status"]=="pass" and row["native_pair"]["different_pixels"]==0
            assert row["test"]["prior_actual"]["exit"]==1
        elif name==ITEMS:
            assert row["test"]["cross_engine"]["different_pixels"]==0
            assert row["test"]["prior_actual"]["exit"]==1
            if row["reference"]["native"]["exit"]:
                assert row["native_pair"]["status"]=="unsupported"
        elif row["native_pair"]["status"]=="unsupported":
            assert any(row[side]["native"]["exit"] for side in ("test","reference"))
    l=read(folder/"latin-release/latin-proof.json")
    assert l["current"]["binary_sha256"]==pin and l["prior"]["exit"]==1 and not l["prior"]["stdout_bytes"]
    assert not l["current"]["exit"] and l["current"]["typography"]=="trusted-noto-latin-unhinted/1"
    assert sha256((folder/"latin-release/latin.html").read_bytes()).hexdigest()==l["document_sha256"]
    placements=[g for row in l["native_glyphs"].values() for g in row]
    assert len(placements)==27 and sum(ord(g["character"])>127 for g in placements)==6
    assert max(abs(delta) for r in l["ink_bounds"].values() for delta in r["native_minus_chromium"])<=3
    assert len(l["guards"])==3 and all(r["exit"]==1 and not r["stdout_bytes"] for r in l["guards"].values())
    d=read(folder/"dashboard-admission-delta.json")
    assert d["current_native_sha256"]==pin and len(d["pairs"])==7
    modern=[r for r in d["pairs"] if r["mode"]!="strict"]
    assert all(r["current"]["disposition"]=="atomic-refusal" for r in d["pairs"])
    assert len(modern)==5 and all(r["additional_admitted_before_refusal"]>=2 and
        r["current"]["proven_absent"]>=r["baseline"]["proven_absent"]+7 for r in modern)
    cohort=folder/"flex-wpt-release.json"
    if not a.allow_pending_cohort or cohort.exists():
        broad=read(cohort)
        assert broad["native_sha256"]==pin and broad["summary"]["selected"]==608
        successes={r["test"] for r in broad["results"] if r["standards_body"]["status"]=="pass"}
        assert {MARGIN,STRETCH}<=successes
        print("608 sealed flex-purpose pairs accounted for;",len(successes),"native passes")
    journey=next(candidate for parent in Path(__file__).resolve().parents
                 for candidate in (parent/"wide-conformance-v39/visual/verify_release.py",
                                   parent/"zig-browser-compliance-v5/standards/journey-v39/visual/verify_release.py")
                 if candidate.is_file())
    evidence=folder/"journey-release"
    if (evidence/"452-open-native.png").is_file():
        subprocess.run([sys.executable,str(journey),str(evidence),str(a.binary)],check=True)
    else:
        # Released archive avoids re-bundling the verified identical v39
        # captures and sources. Overlay only the v40 binary-bound receipt.
        with TemporaryDirectory(prefix="v40-journey-evidence-") as tmp:
            merged=Path(tmp)
            for item in journey.parent.iterdir():
                if item.is_file():
                    copy2(item,merged/item.name)
            for item in evidence.iterdir():
                if item.is_file():
                    copy2(item,merged/item.name)
            subprocess.run([sys.executable,str(journey),str(merged),str(a.binary)],check=True)
    print(f"Paired WPT bytes, Latin glyphs and guarded Bootstrap cutoff verified at {pin}")

if __name__=="__main__":
    main()
