"""Seal unique, full fixture passes without counting sampled refusals or authored cases."""
import argparse
from hashlib import sha256
import json
from pathlib import Path

HERE = Path(__file__).resolve().parent
def read(path):return json.loads(path.read_bytes())
def hash_file(path):return sha256(path.read_bytes()).hexdigest()

def main():
    cli = argparse.ArgumentParser(description=__doc__)
    cli.add_argument("--render-native", type=Path,required=True)
    cli.add_argument("--specified-native", type=Path,required=True)
    cli.add_argument("--computed-native", type=Path,required=True)
    cli.add_argument("--output", type=Path,required=True)
    args = cli.parse_args()
    previous = read(HERE.parent/"goal-css51/release-css-progress.json")
    standing = set(previous["verified_urls"])
    revision = previous["revision"]
    denominator = previous["denominator"]
    chrome = previous["chromium_sha256"]
    assert denominator==40514 and len(standing)==previous["verified"]==628
    added = {}
    proof_names = ["layout-preflight.json","layout-exact.json","authored-layout.json","render-retention-integrated.json"]
    for lane, exe, retained, roster in (
        ("specified",args.specified_native,268,34),("computed",args.computed_native,128,12)
    ):
        paired, prior = f"paired-{lane}.json", f"retained-{lane}.json"
        proof_names += [paired, prior]
        pc = read(HERE/paired)
        rc = read(HERE/prior)
        pin = hash_file(exe)
        for report in (pc,rc):
            assert report["wpt_revision"] == revision and report["population"] == denominator
            assert report["native_sha256"] == pin and report["kind"] == lane
        assert pc["fresh_chromium_sha256"] == chrome and pc["admitted"] == roster
        ids = set(pc["verified_ids"])
        assert ids == {r["id"] for r in pc["results"] if r["live_complete"] and r["fresh_chromium"]["status"]=="match"}
        assert ids.isdisjoint(standing)
        assert len(set(rc["retained_old_ids"])) == rc["admitted"] == retained
        assert set(rc["retained_old_ids"]) <= standing and not rc["lost_prior_ids"]
        added[lane] = sorted(ids)
    assert not (set(added["specified"]) & set(added["computed"]))
    pre = read(HERE/proof_names[0]); render = read(HERE/proof_names[1])
    controls = read(HERE/proof_names[2]); retained = read(HERE/proof_names[3])
    pin = hash_file(args.render_native)
    assert pre["candidate_sha256"] == render["candidate_sha256"] == controls["candidate_sha256"] == retained["native_sha256"] == pin
    assert chrome == render["chromium_sha256"] == controls["chromium_sha256"] == retained["chromium_sha256"]
    assert pre["revision"] == render["revision"] == retained["revision"] == revision
    assert pre["mode"] == "native_preflight_only_no_score" and pre["sample_count"] == 355
    assert render["sample_count"] == pre["native_accepted_count"] == 1 and not render["lost_ids"]
    assert len(controls["non_score_controls"]) == 6
    assert all(r["outcome"]["status"]=="pass" and r["outcome"]["different_pixels"]==0 for r in controls["non_score_controls"])
    assert retained["retained"] == len(retained["results"]) == 211 and not retained["lost"]
    assert all(r["retained"] and r["url"] in standing for r in retained["results"])
    new_render = set(render["gained_vs_same_profile_v51_ids"])
    extra_verified = set(render["gained_vs_sealed_v51_ids"])
    assert new_render <= extra_verified and extra_verified.isdisjoint(standing)
    added["render_new_behavior"] = sorted(new_render)
    added["render_existing_newly_verified"] = sorted(extra_verified - new_render)
    winners = {i for group in added.values() for i in group}
    assert len(winners) == sum(map(len,added.values()))
    verified = standing | winners
    output = dict(revision=revision,chromium_sha256=chrome,denominator=denominator,previous=len(standing),
        verified=len(verified),added=len(winners),pct=100*len(verified)/denominator,target=4052,remaining=4052-len(verified),
        integrated_renderer_sha256=pin,earlier_render_retained=211,earlier_cssom_retained=396,
        added_by_lane=added,verified_urls=sorted(verified),
        proof_sha256={n:hash_file(HERE/n) for n in proof_names})
    args.output.write_text(json.dumps(output,indent=2)+"\n")
    print({k:v for k,v in output.items() if k not in ("verified_urls","proof_sha256","added_by_lane")})

if __name__ == "__main__": main()
