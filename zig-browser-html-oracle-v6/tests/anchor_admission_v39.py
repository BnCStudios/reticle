"""Closed local-link policy versus pinned Chromium, without clicking or fetching."""
import argparse
from hashlib import sha256
from html import unescape
import json
from pathlib import Path
import subprocess
from tempfile import TemporaryDirectory

from template_contents_wpt import PIN, chromium_identity, parse_pre

# id, exact opening, surrounding prefix/suffix, expected path or refusal
OK = [
    ("absolute-root", "<a href='/guide'>", "", "Guide</a>", "/guide"),
    ("root-path", "<a href=/>", "", "Root</a>", "/"),
    ("relative-sibling", "<a href=next>", "", "Next</a>", "/docs/next"),
    ("relative-subdirectory", "<a href=guide/start.html>", "", "Start</a>", "/docs/guide/start.html"),
    ("relative-trailing-slash", "<a href=next/>", "", "Next</a>", "/docs/next/"),
    ("root-trailing-slash", "<a href=/docs/next/>", "", "Next</a>", "/docs/next/"),
    ("encoded-slash", "<a HREF='&#x2f;guide/start'>", "", "Start</a>", "/guide/start"),
    ("case-insensitive-self", "<A HrEF='/welcome' TARGET='_SeLf'>", "", "Hello</A>", "/welcome"),
    ("empty-target-defaults-self", "<a target='' href='/welcome'>", "", "Hello</a>", "/welcome"),
    ("quote-greater-than", "<a title='before > after href=/bad' href='next'>", "", "Next</a>", "/docs/next"),
    ("non-ascii-title-irrelevant", "<a title='éø' href=next>", "", "Next</a>", "/docs/next"),
    ("non-ascii-prefix-span-bytes", "<a href='next'>", "pré ", "Next</a>", "/docs/next"),
    ("dot-inside-safe-segment", "<a href='a..b.html'>", "", "Next</a>", "/docs/a..b.html"),
    ("comment-base-inactive", "<a href=next>", "<!--<base href=/other/>-->", "Next</a>", "/docs/next"),
    ("template-base-inactive", "<a href=next>", "<template><base href=/other/></template>", "Next</a>", "/docs/next"),
]
DENIED = [
    ("duplicate-first-is-safe", "<a href=next HREF='/other'>", "", "Next</a>", "DuplicateAnchorHref"),
    ("duplicate-first-is-invalid", "<a href='javascript:noop' href=/safe>", "", "Next</a>", "DuplicateAnchorHref"),
    ("download-request", "<a href='/bundle' download>", "", "Next</a>", "UnsupportedAnchorBehavior"),
    ("ping-side-effect", "<a href='/next' ping='/tracking'>", "", "Next</a>", "UnsupportedAnchorBehavior"),
    ("default-handler-not-trusted", "<a href='/next' data-on-click='noop'>", "", "Next</a>", "UnsupportedAnchorBehavior"),
    ("inline-event-not-trusted", "<a href='/next' onclick='void 0'>", "", "Next</a>", "UnsupportedAnchorBehavior"),
    ("alternative-window", "<a href='/next' target='_blank'>", "", "Next</a>", "UnsupportedAnchorTarget"),
    ("trimming-target-not-whitelisted", "<a href='/next' target=' _self '>", "", "Next</a>", "UnsupportedAnchorTarget"),
    ("duplicate-target-first-self", "<a href='/x' target='_self' target='_blank'>", "", "Next</a>", "UnsupportedAnchorTarget"),
    ("empty-href", "<a href=''>", "", "Next</a>", "InvalidAnchorHref"),
    ("missing-href", "<a title='href=next'>", "", "Next</a>", "MissingAnchorHref"),
    ("typed-javascript", "<a href='JaVaScRiPt&#58;void(0)'>", "", "Next</a>", "InvalidAnchorHref"),
    ("authority-marker", "<a href='//example.test/x'>", "", "Next</a>", "InvalidAnchorHref"),
    ("absolute-only-loopback-not-implicitly-granted", "<a href='http://127.0.0.1:9999/x'>", "", "Next</a>", "InvalidAnchorHref"),
    ("entity-disguised-authority", "<a href='&#47;&#47;example.test/x'>", "", "Next</a>", "InvalidAnchorHref"),
    ("percent-escape", "<a href='x%2Fy'>", "", "Next</a>", "InvalidAnchorHref"),
    ("escaped-backslash", "<a href='/a&#x5C;b'>", "", "Next</a>", "InvalidAnchorHref"),
    ("dot-segments", "<a href='../parent'>", "", "Next</a>", "InvalidAnchorHref"),
    ("query-state", "<a href='next?q=x'>", "", "Next</a>", "InvalidAnchorHref"),
    ("fragment-only", "<a href='#main'>", "", "Next</a>", "InvalidAnchorHref"),
    ("creeping-whitespace", "<a href=' next '>", "", "Next</a>", "InvalidAnchorHref"),
    ("empty-live-base", "<a href=next>", "<base>", "Next</a>", "AnchorBaseNotAllowed"),
    ("earlier-live-base-href", "<a href=next>", "<base href=/other/>", "Next</a>", "AnchorBaseNotAllowed"),
    ("later-live-base-target", "<a href=next>", "", "Next</a><base target=_blank>", "AnchorBaseNotAllowed"),
    ("nested-approved-base-is-not-live", "<a href=next>", "<template>", "Next</a></template>", "NotAuthoredAnchor"),
    ("comment-fake-anchor", "<a href=next>", "<!--", "-->", "NotAuthoredAnchor"),
    ("rawtext-fake-anchor", "<a href=next>", "<textarea>", "</textarea>", "NotAuthoredAnchor"),
    ("foreign-fake-anchor", "<a href=next>", "<svg>", "Next</a></svg>", "NotAuthoredAnchor"),
    ("quoted-fake-anchor", "<a href=next>", "<div title='", "'></div>", "NotAuthoredAnchor"),
    ("non-anchor-with-href", "<button href='/x'>", "", "Next</button>", "NotAuthoredAnchor"),
]
EXTRA = [
    {"id":"truncated-opening-span", "source":"<a href='/next'>Next</a>", "tag":{"start":0,"end":10},
     "expected":"NotAuthoredAnchor"},
    {"id":"left-shifted-opening-span", "source":"x<a href='/next'>Next</a>", "tag":{"start":0,"end":17},
     "expected":"NotAuthoredAnchor"},
    {"id":"range-beyond-document", "source":"<a href='/next'>Next</a>", "tag":{"start":0,"end":1000},
     "expected":"InvalidAnchorSourceSpan"},
]
ORIGIN = "http://127.0.0.1:17739"
DOCUMENT_PATH = "/docs/index"


def observations(exe, cases):
    payload = json.dumps(cases, ensure_ascii=True).replace("<", "\\u003c")
    harness = '''<!doctype html><meta charset=utf-8>
<meta http-equiv="Content-Security-Policy" content="default-src 'none'; script-src 'nonce-anchor-policy'">
<pre id="result"></pre><script nonce="anchor-policy">
const cases=''' + payload + ''', parser = new DOMParser(), origin = "http://127.0.0.1:17739";
document.querySelector('#result').textContent=JSON.stringify(cases.map(({id,source,document_path})=>{
  const document=parser.parseFromString(source,"text/html");
  const anchor=document.querySelector('a'), base=document.querySelector('base');
  const authoredHref=anchor?.getAttribute('href') ?? null;
  const reference={id, authored_href:authoredHref, has_base:base!==null, namespace:anchor?.namespaceURI??null,
                   target:anchor?.getAttribute('target')??null, download:anchor?.hasAttribute('download')??false};
  if (authoredHref!==null) {
    try {
      const baseURL=new URL(base?.getAttribute('href')??document_path,origin);
      const resolved=new URL(authoredHref,baseURL);
      reference.protocol=resolved.protocol;
      reference.origin=resolved.origin;
      reference.pathname=resolved.pathname;
    } catch {}
  }
  return reference;
}));
</script>'''
    with TemporaryDirectory(prefix="anchor-policy-") as t:
        root=Path(t)
        fixture=root/"fixture.html"
        fixture.write_text(harness,encoding="utf-8")
        run=subprocess.run([str(exe),"--headless","--dump-dom","--disable-background-networking",
                           "--disable-sync","--no-first-run","--host-resolver-rules=MAP * ~NOTFOUND",
                           f"--user-data-dir={root/'profile'}",fixture.as_uri()],
                           text=True,capture_output=True,timeout=30,check=True)
    output=json.loads(parse_pre(run.stdout,"result"))
    assert [r["id"] for r in output]==[r["id"] for r in cases]
    return {r["id"]:r for r in output}


def main():
    p=argparse.ArgumentParser(description=__doc__)
    for path in ("chromium","native","output"):
        p.add_argument("--"+path,type=Path,required=True)
    a=p.parse_args()
    exe,version,binary=chromium_identity(a.chromium,PIN)
    cases=[]
    for ident,opening,prefix,suffix,expected in OK+DENIED:
        start=len(prefix.encode())
        end=start+len(opening.encode())
        cases.append({"id":ident,"source":prefix+opening+suffix,"document_path":DOCUMENT_PATH,
                      "tag":{"start":start,"end":end},"expected":expected})
    cases.extend({**r,"document_path":DOCUMENT_PATH} for r in EXTRA)
    ref=observations(exe,cases)
    evidence=[]; success=True
    for row in cases:
        msg={k:row[k] for k in ("source","document_path","tag")}
        run=subprocess.run([str(a.native.resolve())],input=json.dumps(msg),text=True,capture_output=True,timeout=5,check=True)
        native=json.loads(run.stdout)
        expected=row["expected"]
        chromium=ref[row["id"]]
        source_bytes=row["source"].encode()
        if expected.startswith("/"):
            matched=(native["status"]=="admitted" and native["path"]==expected and native["tag"]==row["tag"]
                     and native["href"]==chromium["authored_href"] and native["path"]==chromium["pathname"]
                     and chromium["origin"]==ORIGIN and native["source_sha256"]==sha256(source_bytes).hexdigest())
            if matched:
                name_span=native["href_name"]
                value_span=native["href_value"]
                matched=(row["tag"]["start"]<=name_span["start"]<name_span["end"]<=value_span["start"]
                         <value_span["end"]<row["tag"]["end"]
                         and source_bytes[name_span["start"]:name_span["end"]].lower()==b"href"
                         and unescape(source_bytes[value_span["start"]:value_span["end"]].decode())==native["href"])
        else:
            matched=native["status"]=="refused" and native["reason"]==expected and "path" not in native
        success &= matched
        evidence.append({"id":row["id"],"status":"pass" if matched else "mismatch",
                         "expected":expected,"native":native,"chromium_observation":chromium})
    report={"schema":1,"chromium":{"version":version,"sha256":binary},
            "scope":"Authored detached URL/anchor observations only; no click, navigation, resource fetch, or upstream script. Refusals are policy choices and do not imply Chromium also refuses.",
            "admitted":len(OK),"refused":len(DENIED)+len(EXTRA),"verified":sum(r["status"]=="pass" for r in evidence),
            "rows":evidence}
    a.output.write_text(json.dumps(report,indent=2)+"\n")
    print(f"Anchor admission: {report['verified']}/{len(evidence)} verified")
    return 0 if success else 1


if __name__=="__main__":
    raise SystemExit(main())
