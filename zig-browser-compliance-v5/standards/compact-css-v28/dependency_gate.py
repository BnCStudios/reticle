"""Static CSS dependency controls: unpainted flow and inherited computed values."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
from playwright.sync_api import sync_playwright

PIN="b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
SIZING="button{display:block;width:var(--size);height:30px;padding:0;border-width:0;background:#1355a1}"
INHERITED="main{--basis:20px;--size:var(--basis)}button{--basis:90px}"
REGISTER='@property --size{syntax:"<length>";inherits:false;initial-value:8px}'
CONTROLS=[
    ("hidden-predecessor-base","aside{width:80px;visibility:hidden}button{display:block;width:40px;height:30px;padding:0;border-width:0}",
     "<aside></aside><button>Probe</button>",None),
    ("hidden-predecessor-aspect-ratio","aside{width:80px;aspect-ratio:2;visibility:hidden}button{display:block;width:40px;height:30px;padding:0;border-width:0}",
     "<aside></aside><button>Probe</button>",None),
    ("computed-before-inheriting",INHERITED+SIZING,"<main><button>P</button></main>",20),
    ("registration-noninherited",REGISTER+INHERITED+SIZING,"<main><button>P</button></main>",None),
]

def main():
    p=argparse.ArgumentParser(description=__doc__)
    for name in ("chromium","native","output"):
        p.add_argument("--"+name,type=lambda s:Path(s).resolve(),required=True)
    a=p.parse_args()
    assert hashlib.sha256(a.chromium.read_bytes()).hexdigest()==PIN
    rows=[]
    with sync_playwright() as pw:
        browser=pw.chromium.launch(executable_path=str(a.chromium),chromium_sandbox=True,
          args=["--disable-background-networking","--disable-sync","--host-resolver-rules=MAP * ~NOTFOUND"])
        context=browser.new_context(offline=True,java_script_enabled=False,viewport={"width":640,"height":240})
        for name,css,body,native_width in CONTROLS:
            src=("<!doctype html><html><head><style>"+css+"</style></head><body>"+body+"</body></html>").encode()
            page=context.new_page()
            page.set_content(src.decode())
            measured=page.evaluate("""() => {
              const b=document.querySelector('button'), a=document.querySelector('aside');
              return {width:b.getBoundingClientRect().width,y:b.getBoundingClientRect().y,
                  size:getComputedStyle(b).getPropertyValue('--size').trim(),
                  basis:getComputedStyle(b).getPropertyValue('--basis').trim(),
                  hidden_height:a ? a.getBoundingClientRect().height : null,
                  hidden_visibility:a ? getComputedStyle(a).visibility : null};
            }""")
            page.close()
            proc=subprocess.run([str(a.native),"snapshot","--certify-static","--viewport","640","240"],
                                input=src,capture_output=True,timeout=8)
            if native_width is None:
                assert (proc.returncode,proc.stdout)==(1,b""),(name,proc.returncode,proc.stderr)
                paint=None
            else:
                proc.check_returncode()
                snap=json.loads(proc.stdout)
                paint=snap["actions"][0]["rect"]["width"]
                assert paint==native_width==measured["width"]
                assert snap["certificate"]["scope"]=="static-css-admission-v1"
            rows.append({"id":name,"chromium":measured,"native_width":paint,
                         "native_error":proc.stderr.decode().strip(),"document_sha256":hashlib.sha256(src).hexdigest()})
        browser.close()
    assert rows[1]["chromium"]["y"]-rows[0]["chromium"]["y"]==40
    assert rows[0]["chromium"]["hidden_height"]==0
    assert rows[1]["chromium"]["hidden_height"]==40 and rows[1]["chromium"]["hidden_visibility"]=="hidden"
    assert rows[2]["chromium"]["size"]=="20px" and rows[2]["chromium"]["basis"]=="90px"
    assert rows[3]["chromium"]["size"]=="8px" and rows[3]["chromium"]["width"]==8
    a.output.parent.mkdir(parents=True,exist_ok=True)
    a.output.write_text(json.dumps({"scope":"Four owned fixtures; comparative geometry, not a full stylesheet or screenshot.",
        "pinned_chromium_sha256":PIN,"native_sha256":hashlib.sha256(a.native.read_bytes()).hexdigest(),
        "cases":rows},indent=2)+"\n")
    print("Hidden predecessor moves button +40px; inherited width 20px; registered non-inherited width 8px.")

if __name__=="__main__":
    main()
