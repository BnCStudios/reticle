"""Check release proof artifacts, independent of the fixture capture loop."""
import argparse
from hashlib import sha256
import json
from pathlib import Path

def main():
    p=argparse.ArgumentParser(description=__doc__)
    p.add_argument("report_dir",type=Path)
    p.add_argument("native",type=Path)
    a=p.parse_args()
    cur,old=[json.loads((a.report_dir/name).read_text()) for name in ("linked-proof.json","prior-v37-linked-proof.json")]
    pin=sha256(a.native.read_bytes()).hexdigest()
    assert cur["native_sha256"]==pin and old["native_sha256"]!=pin
    assert cur["cases"].keys()==old["cases"].keys()
    for key,row in cur["cases"].items():
        for item,suffix in (("document_sha256","html"),("stylesheet_sha256","css")):
            assert row[item]==old["cases"][key][item]==sha256((a.report_dir/f"{key}.{suffix}").read_bytes()).hexdigest()
        if row["native"]["exit"]:
            assert not row["native"]["stdout_bytes"]
            assert not (a.report_dir/f"{key}-native.png").exists()
    assert all(cur["scoped_contract"].values()),cur["scoped_contract"]
    for key in ("underlined-block","absent-abbr"):
        assert old["cases"][key]["native"]["exit"]==1 and cur["cases"][key]["native"]["exit"]==0
    for key in ("underlined-link","guard-outline-intersection","latin-text"):
        assert cur["cases"][key]["native"]["exit"]==1
    assert not old["cases"]["rgb-variable"]["native"]["exit"] and cur["cases"]["rgb-variable"]["selected_rgb_match"]
    diff=cur["underline_only_picture_difference"]
    assert all(abs(i-j)<=1 for i,j in zip(diff["chromium"]["ink_difference_bbox"],diff["native"]["ink_difference_bbox"],strict=True))
    assert diff["native"]["ink_difference_bbox"][3]-diff["native"]["ink_difference_bbox"][1]==2
    d=json.loads((a.report_dir/"dashboard-admission-delta.json").read_text())
    assert d["current_native_sha256"]==pin and len(d["pairs"])==7
    for row in d["pairs"]:
        assert row["current"]["disposition"]=="atomic-refusal"
        if row["mode"]=="strict" and row["motion"]=="no-preference":
            assert row["additional_admitted_before_refusal"]==0
        else:
            assert row["additional_admitted_before_refusal"]==2
            assert row["current"]["proven_absent"]-row["baseline"]["proven_absent"]==(13 if row["mode"]=="strict" else 14)
            assert row["current"]["reason"]=="UnsupportedSelector"
    print(f"{len(cur['cases'])} identical linked fixtures, 5 scope checks and 7 exact Dashboard replays verified at {pin}")

if __name__=="__main__":
    main()
