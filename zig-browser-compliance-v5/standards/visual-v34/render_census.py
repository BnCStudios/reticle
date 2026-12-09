"""Render the full pinned corpus and narrower run evidence without pooling scopes."""
import argparse
import json
from pathlib import Path

def main():
    p=argparse.ArgumentParser(description=__doc__)
    for x in ("census","html-input","css","output"):
        p.add_argument("--"+x,required=True,type=Path)
    a=p.parse_args()
    def read(x):return json.loads(x.read_bytes())
    m=read(a.census)
    w=m["wpt"]["manifest_by_directory"]
    js=m["test262"]
    html=read(a.html_input)
    assert html["revision"]==m["pins"]["wpt"]
    add=[v for v in html["results"] if "git_blob" in v and v["status"]=="compared"]
    h=m["html_parser"]
    h_count=h["verified_prior_unique_records"]+len(add)
    h_doc=h["previous_lanes"]["document"]["eligible"]+h["previous_lanes"]["selectedcontent"]["compared"]+sum(x["mode"]=="document" for x in add)
    h_frag=h["previous_lanes"]["fragment"]["eligible"]+sum(x["mode"]=="fragment" for x in add)
    assert h_doc+h_frag==h_count
    c=read(a.css)["summary"]
    out=["# Full pinned web standards test inventory",
      "",
      "These counts cover the pinned suites, not every requirement in the specifications. WPT counts unique manifest test IDs within each runner type, not individual testharness assertions. Test262 counts source files, not expanded strict/non-strict modes. None of these figures is a browser compliance percentage.","",
      "| Suite or directory | Test paths | Test variants | Support paths |","|---|---:|---:|---:|"]
    for k,title in [("(all WPT)","Entire WPT manifest"),("css","WPT css/"),("html","WPT html/"),("dom","WPT dom/")]:
        t=w[k]; out.append(f"| {title} | {t['test_paths']:,} | {t['test_variants']:,} | {t['support_paths']:,} |")
    vend=w["(all WPT)"]["by_kind"]["test262"]["variants"]
    out.extend([f"| Standalone Test262 | {js['standalone']:,} | Not expanded | {js['support']:,} JS fixtures + {len(js['non_javascript_paths'])} non-JS files |","",
      f"Entire WPT includes **{vend:,} vendored Test262** variants, leaving **{w['(all WPT)']['test_variants']-vend:,}** other variants. Do not add the vendored copy to the separately pinned standalone suite. The HTML and DOM folders aren't a complete census of every Web API used by websites; the entire WPT row includes the other directories.",
      "",
      "## What we actually measured","",
      f"- **HTML parser:** {h['files']} fixture files, **{h['records']:,} records** ({h['document_records']:,} document, {h['fragment_records']:,} fragment). Deduplicated closed lanes compared **{h_count:,}** ({h_doc:,} document + {h_frag:,} fragment); **{h['records']-h_count:,}** not compared. The new inert-input lane adds {len(add)} upstream records. The closed lanes match Chromium in 1,302 cases and upstream in 1,303; the remainder include reference disagreements, not blanket failures. This parser corpus is separate from broad WPT html/ API/rendering coverage.",
      f"- **CSS:** **{c['executed_native']:,}** sealed default-mode cases attempted in Zig; **{c['with_archived_reference']:,}** have a Chromium observation ({c['archived_reference_errors']} timed out); **{c['without_reference']:,}** enrolled cases still have no Chromium run. **{c['paired']['both_match_upstream_relationship']:,}** pairs agree with the upstream relationship in both engines. Zig outcomes: **{c['zig']['unsupported']:,}** unsupported, **{c['zig']['mismatch']:,}** mismatch, **{c['zig']['pass']:,}** native relationship matches, **{c['zig']['inconclusive_uniform_raster']:,}** uniform/inconclusive. **{w['css']['test_variants']-c['eligible']:,}** CSS variants are outside this sealed default adapter. Smaller named profiles are separate, not blindly added.",
      f"- **JavaScript:** **{js['standalone']:,}** standalone files, of which **{js['baseline_profile_at_revision']['paired']:,}** matched in the closed standalone Test262 profile and **{js['baseline_profile_at_revision']['Counts']['outside_adapter']:,}** remain outside that profile. The separate 14-file exponential/logarithm slice used the WPT-vendored pin and is not added to the 399 at the standalone pin.",
      "",
      "## Complete WPT runner types","",
      "| Runner type | WPT paths | WPT variants | CSS paths / variants | HTML paths / variants | DOM paths / variants |","|---|---:|---:|---:|---:|---:|"])
    for kind,t in w["(all WPT)"]["by_kind"].items():
        more=[]
        for spec in ("css","html","dom"):
            v=w[spec]["by_kind"].get(kind,{"paths":0,"variants":0})
            more.append(f"{v['paths']:,} / {v['variants']:,}")
        out.append(f"| {kind} | {t['paths']:,} | {t['variants']:,} | "+" | ".join(more)+" |")
    out.extend(["","## Standalone Test262 by top-level group","","| Group | Standalone files | JS fixtures |","|---|---:|---:|"])
    for name,count in js["standalone_by_directory"].items():
        out.append(f"| {name} | {count:,} | {js['support_by_directory'].get(name,0):,} |")
    for label,groups in [("CSS module directories",m["wpt"]["css_by_directory"]),("HTML module directories",m["wpt"]["html_by_directory"]),("All WPT directories",w)]:
        out.extend(["",f"## {label}","","| Directory | Test paths | Variants | Support |","|---|---:|---:|---:|"])
        for name,row in groups.items():
            out.append(f"| {name} | {row['test_paths']:,} | {row['test_variants']:,} | {row['support_paths']:,} |")
    out.extend(["","## Provenance","",
      "- [Web Platform Tests manifest process](https://web-platform-tests.org/running-tests/custom-runner.html). WPT pin: "+m["pins"]["wpt"]+". All test entry Git blob IDs match the manifest; 17 manifest entries in third-party tool support were missing or differed (listed in the JSON).",
      "- [TC39 Test262](https://github.com/tc39/test262). Standalone pin: "+m["pins"]["test262"]+".",
      "- The companion full-suite-census.json preserves all counts and their classification, including the raw scope boundaries.",""])
    a.output.write_text("\n".join(out))
    print(h_count,h_doc,h_frag,len(add))
if __name__=="__main__":main()
