"""Compare the source-backed parser's SVG-child boundaries against Chromium."""
import argparse
import hashlib
import json
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory
import sys
from playwright.sync_api import sync_playwright

sys.path.insert(0,str(Path(__file__).resolve().parent.parent))
from chromium_gate import chromium_identity

OK=(
    ("paths-and-use","<svg><path d='M0 0'/><use href='#p'/></svg><p>After</p>"),
    ("nested-group","<svg><g><path d='M0 0'/></g><g><circle r='1'/></g></svg><p>After</p>"),
    ("no-attributes","<svg><path/><use/><g/></svg>"),
    ("space-after-unquoted","<svg><use href=#p /><path d='M0 0' /></svg>"),
    ("unquoted-slash-is-value","<svg><path fill=red/></path><g/></svg>"),
    ("double-quoted-slash","<svg><use href=\"#p/\"/><path/></svg>"),
    ("svg-root","<svg/><div>Next</div>"),
    ("svg-title-html-children","<svg><title><span>Title</span></title><path/></svg>"),
    ("foreign-object","<svg><foreignObject><div>Text</div><svg><path/></svg></foreignObject><path/></svg>"),
    ("description-html-children","<svg><desc><div>Text</div></desc><path/></svg>"),
)
STRICT=(
    ("html-nonvoid","<div><span/></div>"),
    ("foreign-object-html-nonvoid","<svg><foreignObject><div/></foreignObject></svg>"),
    ("unquoted-slash-lacks-close","<svg><path fill=red/></svg>"),
)

def compare(a):
    browser_path,version,digest=chromium_identity(a.chromium,"158.0.8127.107")
    executable=a.native.resolve(strict=True)
    entries=[]
    with sync_playwright() as pw, TemporaryDirectory(prefix="svg-tree-check-") as scratch:
        browser=pw.chromium.launch(executable_path=str(browser_path),chromium_sandbox=True,args=["--disable-background-networking","--disable-sync"])
        page=browser.new_page(offline=True)
        input_file=Path(scratch)/"fixture.html"
        for label,source in (*OK,*STRICT):
            data=source.encode()
            input_file.write_bytes(data)
            native=subprocess.run([str(executable),"inspect",str(input_file)],capture_output=True,timeout=5)
            page.set_content(source)
            chrome=page.evaluate("""() => {
                const visit = parent => Array.from(parent.children, n=>[
                    n.localName.toLowerCase(),n.namespaceURI,visit(n)]);
                return visit(document.body);
            }""")
            if (label,source) in STRICT:
                assert native.returncode==1 and not native.stdout and b"UnsupportedEndTag" in native.stderr
                result="strict_source_subset_rejects_chromium_recovers"
            else:
                native.check_returncode()
                rows=json.loads(native.stdout)["nodes"]
                def native_tree(parent=None):
                    return [[r["value"].lower(),native_tree(i)] for i,r in enumerate(rows)
                            if r["kind"]=="element" and r["parent"]==parent]
                def compare_tree(tree):
                    return [[name,compare_tree(child)] for name,ns,child in tree]
                if native_tree()!=compare_tree(chrome):
                    raise ValueError((label,native_tree(),chrome))
                result="native_tree_matches_chromium_structure"
            entries.append({"id":label,"source":source,"source_sha256":hashlib.sha256(data).hexdigest(),
                            "chromium_tree":chrome,"status":result})
        browser.close()
    a.output.write_text(json.dumps({"scope":"Author fixtures. Native only compares parent/child names and does not yet expose namespaces.",
          "chromium":{"version":version,"sha256":digest},"native_sha256":hashlib.sha256(executable.read_bytes()).hexdigest(),
          "rows":entries},indent=2)+"\n")
    print(f"{len(OK)} tree structures match; {len(STRICT)} deliberate strict-subset rejections retained.")


if __name__=="__main__":
    p=argparse.ArgumentParser(description=__doc__)
    for field in ("chromium","native","output"):
        p.add_argument("--"+field,type=Path,required=True)
    compare(p.parse_args())
