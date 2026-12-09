"""Manually reviewed, byte-locked upstream staging JSON scripts."""
import argparse, collections, hashlib, importlib.util, json
from pathlib import Path
import yaml
HERE=Path(__file__).resolve().parent
spec=importlib.util.spec_from_file_location("extra_closed",HERE/"extra-closed.py")
extra=importlib.util.module_from_spec(spec);spec.loader.exec_module(extra)
CATALOG={
 "parse-primitives": ("18e2d1616790cc1ddc2fda1c344edf3c6f9c0bd62a2d9b5ddd888b50b71dc486", "JSON scalar parsing and ordinary object brand with literal inputs"),
 "stringify-missing-arguments": ("99f0f10e69930bda84a593483a9158b7a4e79cc70ab7c58a89ac891e77360e44", "Omitted value returns undefined"),
 "stringify-primitives": ("2f194a08d27a859bdad0079cb7d53f40b5157f32d0d24a7cd91ef11386aebd46", "Primitive and boxed values, empty local function, reference to JSON.stringify"),
 "stringify-ignore-noncallable-toJSON": ("4a40af2551c130bff4dc16f3a60c669f1c48e864d50a687709c38a30fcd3bbf6", "Ordinary nested data records with noncallable toJSON"),
 "stringify-replacer-array-edgecase-jsid-elements": ("b45c7c3f6c82ff103ab34cd9dfa9753940e98258ebfb128bf01ccd983c5d40f6", "Bounded own for-in keys from one literal object and numeric replacers"),
 "stringify-replacer-array-skipped-element": ("d8b370a0ab859f2d4bcc64856c02471f54ae5609c74a7e89198840038fd15091", "Literal replacer arrays, local constant-return toString function, primitive inputs"),
 "stringify-special-escapes": ("e463042ea2b95db1b86cf856d598f021ad27e494f89bb4f8d466b816473770e1", "Only direct JSON.stringify of literal control characters and surrogate strings"),
 "stringify-dropping-elements": ("95c1624d71d943901809d65f5cf7a0999c1bc1ec9387144c8e4a6a24aa519321", "Literal arrays and objects with empty local functions as own data"),
}
EXPANDED={
 "stringify-call-replacer-once": ("2328214f2ddfe4b65aa82e5df0e6fe856541570045a970bdb0300478c74ee5e4", "Single bounded replacer with captured side-effect counter"),
 "stringify-call-toJSON-once": ("d3c1b3d79e10139b7b40c82b4d2dab32b2f8d37346a64f20afa01462548b93bd", "Nested callable toJSON, verifying it is invoked at most once per property visit"),
 "stringify-toJSON-arguments": ("e9364fe730d46aeeee14376f533a157f39e84c2c0f512e1a21fb59c68d9205db", "toJSON receives exactly the local property key"),
 "stringify-replacer-with-array-indexes": ("7bcc464e597a1aef8d456f9d8278c86753d6388c44e6a57b2526232e7d3cda17", "Five-element literal array with callback validating key, value, and actual receiver"),
 "parse-arguments": ("89b71057c79bbdd0328f4c0887f25f852d4eb70d0a628dd28de545f3b0042ebe", "Omitted text argument throws SyntaxError"),
 "parse-reviver": ("d02b2f307e98acca91ed5e9c28bddac2b8abcd62d4f21ab9f5c2da8a8b0dae43", "Primitive numeric transformation of small literal trees; no callback on parse failure"),
 "stringify-replacer": ("832a2b9ad572b66152bc72b2b434fa8cdc6ad9b3619698675a8ff5b7b5e76bd1", "Local pure bounded replacers and intentional ordinary JSON data cycles confirmed via TypeError"),
}
def main():
    cli=argparse.ArgumentParser(__doc__)
    cli.add_argument("--native",type=Path,required=True)
    cli.add_argument("--output",type=Path,required=True)
    cli.add_argument("--expanded",action="store_true")
    a=cli.parse_args()
    base=extra.base
    names={f"test/staging/sm/JSON/{name}.js":data for name,data in (CATALOG|EXPANDED if a.expanded else CATALOG).items()}
    paths=[(p,b) for p,b in base.inventory(extra.repo) if p in names]
    if len(paths)!=len(names):raise ValueError("missing catalog path")
    chrome,version,chash=base.chromium_identity(next(p for p in Path("chromium-reference-local/browsers").rglob("chrome-headless-shell") if p.is_file()),base.CHROMIUM_VERSION)
    if chash!=extra.f.it.CHROME_SHA:raise ValueError("wrong Chromium binary")
    prior=extra.prior()
    for f in ("extra-closed-static-integrated.json","extra-expanded-static-integrated.json","classes-static-integrated.json"):
        prior.update(json.loads((HERE/f).read_bytes())["verified_ids"])
    details,queue={},[]
    for path,blob,raw in base.all_blobs(extra.repo,paths):
        digest,note=names[path]
        if hashlib.sha256(raw).hexdigest()!=digest:raise ValueError("changed cold-reviewed bytes")
        src=raw.decode()
        meta=yaml.safe_load(base.META.search(src)[1])
        if any(meta.get(k) for k in ("flags","negative","includes")):raise ValueError("changed harness requirements")
        modes=["non_strict","strict"]
        details[path]=dict(blob=blob,sha256=digest,modes=modes,review=note)
        queue.extend(dict(path=path,id=f"{path}#{mode}",mode=mode,source=src,
                          syntactic_host_assertions=src.count("assert.sameValue(")+src.count("assert.throws("),includes=[]) for mode in modes)
    # Use the pinned official assert.throws implementation; the shared observer
    # omitted it from assertion cardinality even when that exact helper ran it.
    bridge=extra.d.array_compare
    install=bridge.install_bridge
    def count_throws(helpers):
        scope,original=install(helpers)
        old='["sameValue", "notSameValue", "compareArray"]'
        js=scope["JAVASCRIPT"]
        if js.count(old)!=1:raise ValueError("checked reference observer changed")
        scope["JAVASCRIPT"]=js.replace(old,'["sameValue", "notSameValue", "compareArray", "throws"]',1)
        return scope,original
    bridge.install_bridge=count_throws
    try:
        results=list(extra.d.paired(chrome,str(a.native.resolve()),queue,extra.d.helper_sources(extra.repo)))
    finally:bridge.install_bridge=install
    groups=collections.defaultdict(list)
    for r in results:groups[r["path"]].append(r)
    good={p for p,rs in groups.items() if {r["mode"] for r in rs}==set(details[p]["modes"]) and len(rs)==2 and
          all(r["zig"]==r["chromium"]=="match" and r["expectation"]["assertions"]>0 for r in rs)}
    report=dict(pin=extra.pin,standalone=53832,browser=dict(version=version,sha256=chash),
                native_sha256=extra.sha(a.native.read_bytes()),admitted_details=details,
                attempted_modes=len(results),verified_all_required_modes=len(good),
                verified_ids=sorted(good),new_ids=sorted(good-prior),unique_new_verified=len(good-prior),results=results)
    a.output.write_text(json.dumps(report,indent=2,sort_keys=True)+"\n")
    print("New exact:",sorted(good-prior))
if __name__=="__main__":main()
