"""Check byte-exact mixed rules and declaration winners via the native paint entry point."""
import argparse
from hashlib import sha256
import json
from pathlib import Path
import re
from playwright.sync_api import sync_playwright
import scheme_diff as base

CSS_PIN="9caac977a0af0c2229abd397eee3345899c4020da2a1a0b711c1cc543fe3719d"

def fixture(css,content):
    return f"<!doctype html><style>button{{display:block;width:140px;height:30px;padding:0;border-width:0}}{css}</style>{content}"

def main():
    p=argparse.ArgumentParser(description=__doc__)
    for key in ("chromium","native","source","output"): p.add_argument("--"+key,required=True,type=lambda x:Path(x).resolve())
    a=p.parse_args()
    assert sha256(a.chromium.read_bytes()).hexdigest()==base.PIN
    source=a.source.read_bytes()
    assert sha256(source).hexdigest()==CSS_PIN
    rule=re.search(rb"\[data-bs-theme=dark\]\{color-scheme:dark;[^{}]+\}",source).group()
    assert rule.count(b";--")==52
    functions="".join(f"<button style='background:var({bg});color:var({fg})'>{i}</button>" for i,(bg,fg) in enumerate([
       ("--bs-body-bg","--bs-body-color"),("--bs-primary-bg-subtle","--bs-primary-text-emphasis"),
       ("--bs-border-color","--bs-warning-text-emphasis"),("--bs-secondary-bg","--bs-form-invalid-color"),
       ("--bs-highlight-bg","--bs-highlight-color"),("--bs-tertiary-bg","--bs-form-valid-color")]))
    hot=fixture(rule.decode(),"<header data-bs-theme='dark'><button>UA</button>"+functions+"</header>")
    many="".join(f"--pad-{i}:{i};" for i in range(11))
    interleaved=fixture(".panel{color-scheme:light;--bg:#123456!important;"+many+
        "color-scheme:dark !important;--bg:#eeeeee;color-scheme:light;--fg:#bbedff}"
        ".panel{color-scheme:light;--fg:#e7dddd}.swatch{background:var(--bg);color:var(--fg)}",
        '<section class="panel"><button>InheritDark</button><button class="swatch">Winners</button></section>')
    rows=[]
    with sync_playwright() as pw:
        b=pw.chromium.launch(executable_path=str(a.chromium),chromium_sandbox=True,
           args=["--disable-background-networking","--disable-sync","--host-resolver-rules=MAP * ~NOTFOUND"])
        for name,html in (("frozen-second-rule",hot),("interleaved-priority-and-order",interleaved)):
            for pref in ("light","dark"):
                _,expected=base.chromium(b,html,pref)
                _,candidate=base.capture_native(a.native,html,pref)
                assert expected==candidate,(name,pref,expected,candidate)
                native=base.run_native(a.native,html,pref)
                receipt=json.loads(native.stdout)["certificate"]
                assert receipt["exact_compact_rules"]==1,receipt
                assert receipt["custom_declarations_examined"]==0,receipt
                rows.append({"name":name,"pref":pref,"paired":expected,"receipt":receipt})
        b.close()
    refused=[]
    for reason,body in (("UnsupportedProperty",many+"color-scheme:dark;shape-outside:circle()"),
                        ("UnsupportedValue",many+"color-scheme:normal light"),
                        ("DeclarationLimit",many+"color-scheme:dark;"+"color:red;"*8)):
        html=fixture(".panel{"+body+"}",'<section class="panel"><button>Text</button></section>')
        r=base.run_native(a.native,html,"light")
        s=r.stderr.decode()
        assert r.returncode==1 and not r.stdout and "normalized rule 2" in s and reason in s,(reason,s)
        refused.append({"reason":reason,"atomic":True,"diagnosis":s.strip()})
    count=sum(len(r["paired"]) for r in rows)
    a.output.write_text(json.dumps({"scope":"Byte-exact mixed CSS rule, explicit paint and fallback priorities; not full Dashboard render.",
      "bootstrap_sha256":CSS_PIN,"exact_theme_rule_sha256":sha256(rule).hexdigest(),
      "chromium_sha256":base.PIN,"native_sha256":sha256(a.native.read_bytes()).hexdigest(),
      "paired_paints":count,"rows":rows,"refused":refused},indent=2)+"\n")
    print(f"{count} exact mixed-rule paired native paints; {len(refused)} atomic diagnostic controls.")
if __name__=="__main__": main()
