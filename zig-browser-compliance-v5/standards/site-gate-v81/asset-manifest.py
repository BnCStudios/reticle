import argparse,hashlib,json,os
from collections import Counter
from pathlib import Path
p=argparse.ArgumentParser()
for k in ("root","roster","pins"):p.add_argument("--"+k,type=Path,required=True)
a=p.parse_args();root=a.root.resolve()
roster=json.loads(a.roster.read_bytes()); pins=json.loads(a.pins.read_bytes())
sizes={r["bytes"] for r in pins.values()}; expected={r["sha256"] for r in pins.values()}
# Search only named browser test captures/worktrees; no unrelated projects,
# Git metadata, browser profiles, caches, or arbitrary home files.
roots=sorted(set([*root.glob("dashboard-static-v24"),*root.glob("wide-conformance-v*"),
                  *root.glob("site-comparison-v17"),*root.glob("visuals")]))
matches={}
for base in roots:
 if not base.is_dir() or base.is_symlink():continue
 for d,dirs,files in os.walk(base,followlinks=False):
  dirs[:]=sorted([n for n in dirs if not n.startswith(".") and n not in {
   "zig-pkg","sandbox-home","node_modules","working-inputs","chromium","chromium-reference-local"}])
  for n in sorted(files):
   file=Path(d)/n
   if file.is_symlink() or file.suffix not in {".css",".http",".body",".bin"}:continue
   if file.stat().st_size not in sizes:continue
   sha=hashlib.sha256(file.read_bytes()).hexdigest()
   if sha in expected:matches.setdefault(sha,[]).append(file.relative_to(root).as_posix())
rows=[]
for record in roster["rows"]:
 slots=[]
 for l in record["links"]:
  if l["noscript"] or l["template"]:continue
  z=l["url"]; pin=pins.get(z); paths=sorted(matches.get(pin["sha256"],[])) if pin else []
  slots.append(dict(url=z,known_pin=pin,matching_archive_paths=paths,
                    disposition="held_exact_match" if paths else ("historical_pin_body_missing" if pin else "no_known_pin_in_examined_evidence"),
                    same_origin=l["same_origin"],query=l["query"],media=l["media"],
                    crossorigin=l["crossorigin"],integrity=l["integrity"]))
 assert len(slots)==record["direct_stylesheet_occurrences"]
 rows.append(dict(url=record["url"],final_url=record["final_url"],
                  main_html_sha256=record["main_html_sha256"],ordered_stylesheet_occurrences=slots,
                  availability=dict(Counter(x["disposition"] for x in slots)),
                  complete_direct_stylesheet_set=all(x["matching_archive_paths"] for x in slots)))
print(json.dumps({"scope":"No-network workspace-only direct stylesheet asset inventory, not browser DOM/requests; full http response provenance not inferred from matching payload; fetched assets, nested imports, fonts and script semantics are out of scope.",
 "manifest":roster["input_proof"],"historical_pin_count":len(pins),"searched_named_roots":[r.relative_to(root).as_posix() for r in roots],
 "counts_unique":dict(Counter(x["disposition"] for x in {t["url"]:t for row in rows for t in row["ordered_stylesheet_occurrences"]}.values())),
 "rows":rows},indent=2))
