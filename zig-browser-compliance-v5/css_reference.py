#!/usr/bin/env python3
"""100 CSS visibility projections: browser when available; independent XPath otherwise.

Browser tests compare getComputedStyle(display) on self-authored DOM, never
paint/screenshots/latency. lxml independently evaluates authored XPath 1.0
expressions over the DOM and must not be treated as a browser CSS implementation.
Only stdlib required to start. lxml is an optional verification dependency.
"""
from __future__ import annotations

import argparse
from dataclasses import dataclass
from html import escape
from html.parser import HTMLParser
import json
import os
from pathlib import Path
import shutil
import subprocess
import tempfile


@dataclass(frozen=True)
class Probe:
    id: str
    feature: str
    selector: str
    xpath: str
    markup: str

    def zig_html(self):
        return f"<style>{self.selector}{{display:none}}</style>{self.markup}"


def quote(value):
    assert "'" not in value
    return "'" + value + "'"


def qattr(value):
    return '"' + escape(value, quote=True) + '"'


def btn(label, attrs=""):
    return f"<button{(' ' + attrs) if attrs else ''}>{label}</button>"


def byclass(name):
    return f"contains(concat(' ',normalize-space(@class),' '),{quote(' ' + name + ' ')})"


def fixtures():
    probes = []

    def add(feature, selector, xpath, markup):
        probes.append(Probe(f"CSS-R{len(probes)+1:03d}", feature, selector, xpath, "<main>" + markup + "</main>"))

    attrs = ["data-role", "data-kind", "data-flag", "aria-label", "data-mode",
             "data-intent", "data-x", "data-state", "data-caption", "data-rank"]
    for attr in attrs:
        add(f"presence of {attr} including an empty value", f"button[{attr}]", f".//button[@{attr}]",
            btn("Empty", attr + '=""') + btn("Missing", "data-other=yes") + btn("Present", attr + "=ok"))

    equals = [
        ("Harbor", "harbor", "Harborview"), ("next shift", "next  shift", "next shift now"),
        ("rail:2", "rail:20", "Rail:2"), ("r1, r2", "r1,r2", "r1; r2"),
        ("Blue & Gold", "Blue Gold", "Blue & gold"), ("a=b", "a:B", "a = b"),
        ("[ready]", "ready", "[Ready]"), ("two / three", "two/three", "two /  three"),
        ("007", "7", "0007"), ("route_1", "route-1", "route_11"),
    ]
    for a,b,c in equals:
        add(f"exact quoted attribute equality: {a}", f'button[data-role="{a}"]', f".//button[@data-role={quote(a)}]",
            btn("Target", "data-role="+qattr(a)) + btn("Decoy", "data-role="+qattr(b)) + btn("Near", "data-role="+qattr(c)))

    patterns = [
        ("~= token", "~=", "ready", "later ready now", "already", "ready-now"),
        ("~= leading token", "~=", "red", "red green", "tired green", "red-blue"),
        ("~= trailing token", "~=", "desk", "front desk", "desk-top", "front-desktop"),
        ("|= language subtag", "|=", "en", "en-US", "english", "len-GB"),
        ("|= exact language", "|=", "fr", "fr", "fre", "x-fr"),
        ("^= prefix", "^=", "ticket-", "ticket-007", "hticket-007", "ticket"),
        ("^= exact prefix", "^=", "gate", "gate", "Gate", "tailgate"),
        ("$= file suffix", "$=", ".css", "base.css", "base.css.map", "base.CSS"),
        ("$= exact suffix", "$=", "done", "done", "Done", "done-now"),
        ("*= quoted substring", "*=", ": ready", "State: ready now", "State:ready", "State: Ready"),
    ]
    for feature,op,a,b,c,d in patterns:
        val=quote(a)
        expr={"~=":lambda:f"contains(concat(' ',normalize-space(@data-name),' '),{quote(' '+a+' ')})",
              "|=":lambda:f"@data-name={val} or starts-with(@data-name,{quote(a+'-')})",
              "^=":lambda:f"starts-with(@data-name,{val})",
              "$=":lambda:f"substring(@data-name,string-length(@data-name)-string-length({val})+1)={val}",
              "*=":lambda:f"contains(@data-name,{val})"}[op]()
        add(feature,f'button[data-name{op}"{a}"]',f".//button[{expr}]",
            "".join(btn(label,"data-name="+qattr(x)) for label,x in (("Hit",b),("Near",c),("Other",d))))

    for index,(desired,other) in enumerate([("Click","Clock"),("Review","Revieew"),("Keep","Kee-P"),("Ship","Ships"),("TaskA","Task2"),("L1","L2"),("GO","No"),("a-b","a_b"),("EaSt","west"),("Red Blue","RedBlue")]):
        expr="translate(@data-case,'ABCDEFGHIJKLMNOPQRSTUVWXYZ','abcdefghijklmnopqrstuvwxyz')"
        labels=("Alternative","Target","Near") if index % 2 else ("Target","Alternative","Near")
        add(f"ASCII case-insensitive exact matching: {desired}",f'button[data-case="{desired}" i]',f".//button[{expr}={quote(desired.lower())}]",
            "".join(btn(label,"data-case="+qattr(value)) for label,value in zip(labels,(desired.swapcase(),desired.lower(),other))))

    # Branch depths and sibling controls distinguish direct child from descendant.
    branches = [
        (".deck", f"*[{byclass('deck')}]", '<section class=deck>', '</section>'),
        ("#deck", "*[@id='deck']", '<section id=deck>', '</section>'),
        ("section.deck", f"section[{byclass('deck')}]", '<section class=deck>', '</section>'),
        ("section[data-scope]", "section[@data-scope]", '<section data-scope>', '</section>'),
        ("*[data-scope=outer]", "*[@data-scope='outer']", '<section data-scope=outer>', '</section>'),
        ("#a.deck", f"*[@id='a' and {byclass('deck')}]", '<section id=a class=deck>', '</section>'),
        ("section.deck[data-scope]", f"section[{byclass('deck')} and @data-scope]", '<section class=deck data-scope>', '</section>'),
        ("main > section", "section[parent::main]", '<section>', '</section>'),
        ("main section.deck", f"section[ancestor::main and {byclass('deck')}]", '<section class=deck>', '</section>'),
        ("main > .deck", f"*[{byclass('deck')} and parent::main]", '<section class=deck>', '</section>'),
    ]
    for sel,node,opening,closing in branches:
        markup=opening+btn("Direct")+'<div>'+btn("Nested")+'<section>'+btn("Deep")+'</section></div>'+closing+btn("Peer")
        add(f"direct child of {sel}",sel+" > button",f".//{node}/button",markup)
        add(f"transitive descendant of {sel}",sel+" button",f".//{node}//button",markup)

    for x,y in [("draft","ready"),("early","late"),("active","closed"),("high","low"),("red","blue"),
                ("volunteer","visitor"),("new","old"),("before","after"),("local","remote"),("alpha","beta")]:
        add(f"compound class tokens {x} and {y}",f"button.{x}.{y}",f".//button[{byclass(x)} and {byclass(y)}]",
            btn("Both",f'class="{y} {x}"')+btn("Only one",f"class={x}")+btn("Superstring",f'class="{x} {y}x"'))

    mixes=[
        ("#left","@id='left'","id=left", ".right",byclass("right"),"class=right"),
        ("[data-left]","@data-left","data-left", "[data-right]","@data-right","data-right"),
        (".accent",byclass("accent"),"class=accent", ".muted",byclass("muted"),"class=muted"),
        ('[data-level="1"]',"@data-level='1'","data-level=1", '[data-level="3"]',"@data-level='3'","data-level=3"),
        ("[data-label=\"a,b\"]","@data-label='a,b'",'data-label="a,b"', ".explicit",byclass("explicit"),"class=explicit"),
        ("#yellow","@id='yellow'","id=yellow","[data-flag=blue]","@data-flag='blue'","data-flag=blue"),
        (".on",byclass("on"),"class=on", "[data-off]","@data-off","data-off"),
        ("[name='test']","@name='test'","name=test",".ack",byclass("ack"),"class=ack"),
        (".large",byclass("large"),"class=large","#small","@id='small'","id=small"),
        ("[data-check~=ready]",f"contains(concat(' ',normalize-space(@data-check),' '),' ready ')",'data-check="not ready"',"#go","@id='go'","id=go"),
    ]
    for x,xp,xa,y,yp,ya in mixes:
        add(f"selector list union button{x}, button{y}",f"button{x}, button{y}",f".//button[{xp} or {yp}]",
            btn("Left",xa)+btn("Middle", "class=neither")+btn("Right",ya))

    xforms=[
        ("first-child","not(preceding-sibling::*)",btn("First")+btn("Second")),
        ("last-child","not(following-sibling::*)",btn("First")+btn("Last")),
        ("first-child","not(preceding-sibling::*)","<span>Header</span>"+btn("After header")),
        ("last-child","not(following-sibling::*)",btn("Before footer")+"<span>Footer</span>"),
        ("first-child","not(preceding-sibling::*)","<section>\n<!-- marker -->"+btn("After comment")+btn("Other")+"</section>"),
        ("last-child","not(following-sibling::*)","<section>"+btn("Before")+"<span>Divider</span>"+btn("After")+"\n</section>"),
        ("first-child","not(preceding-sibling::*)","<section>"+btn("A")+"</section><section>"+btn("B")+"</section>"),
        ("last-child","not(following-sibling::*)","<section>"+btn("A")+"</section><section>"+btn("B")+"<span>After</span></section>"),
        ("first-child","not(preceding-sibling::*)","<section><span>Before</span>"+btn("Pod")+"</section>"+btn("Peer")),
        ("last-child","not(following-sibling::*)","<section>"+btn("One")+"<!-- tail --></section><section>"+btn("Two")+btn("Three")+"</section>"),
    ]
    for k,(sel,xp,markup) in enumerate(xforms,1):
        add(f"{sel} with independent sibling structure {k}",f"button:{sel}",f".//button[{xp}]",markup)

    # Different complex combinations, specifically not repetitions of the simple families.
    combos=[
        ("section#desk > button.loud[data-intent]", f".//section[@id='desk']/button[{byclass('loud')} and @data-intent]", '<section id=desk>'+btn("Match","class=loud data-intent")+btn("Missing","class=loud")+'</section>'),
        ("section[data-a] div[data-b] > button:first-child", ".//div[@data-b and ancestor::section[@data-a]]/button[not(preceding-sibling::*)]", '<section data-a><div data-b>'+btn("Match")+btn("Next")+'</div><div>'+btn("Wrong")+'</div></section>'),
        ("section[data-a] > div[data-b] button:last-child", ".//div[@data-b and parent::section[@data-a]]//button[not(following-sibling::*)]", '<section data-a><div data-b><div>'+btn("Match")+'</div></div><div>'+btn("Wrong")+'</div></section>'),
        ("main > [data-scope] [data-slot] > button.go", f".//*[@data-slot and ancestor::*[@data-scope and parent::main]]/button[{byclass('go')}]", '<section data-scope><div><div data-slot>'+btn("Match","class=go")+btn("Other")+'</div></div></section>'),
        ("section[data-role|=en] button[data-state^=do]", ".//section[@data-role='en' or starts-with(@data-role,'en-')]//button[starts-with(@data-state,'do')]", '<section data-role=en-us>'+btn("Done","data-state=done")+btn("Wait","data-state=waiting")+'</section><section data-role=fr>'+btn("Other","data-state=done")+'</section>'),
        ("section button[data-state$=go], main > button#override", ".//section//button[substring(@data-state,string-length(@data-state)-1)='go'] | ./button[@id='override']", '<section>'+btn("Inner","data-state=ready-go")+btn("No","data-state=go-now")+'</section>'+btn("Override","id=override")),
        ("main > section > #match[data-ready]", ".//section[parent::main]/button[@id='match' and @data-ready]", '<section>'+btn("Match","id=match data-ready")+'<div>'+btn("Nested","data-ready")+'</div></section>'),
        ("div[data-a][data-b] > button:last-child", ".//div[@data-a and @data-b]/button[not(following-sibling::*)]", '<div data-a data-b>'+btn("First")+btn("Last")+'</div><div data-a>'+btn("No")+'</div>'),
        ("section[lang=en] button[data-text*=go i]", ".//section[@lang='en']//button[contains(translate(@data-text,'ABCDEFGHIJKLMNOPQRSTUVWXYZ','abcdefghijklmnopqrstuvwxyz'),'go')]", '<section lang=en>'+btn("Match","data-text=GOahead")+btn("Other","data-text=wait")+'</section>'),
        ("main > button.work[data-role~=todo]:first-child, section > button.done", f"./button[{byclass('work')} and contains(concat(' ',normalize-space(@data-role),' '),' todo ') and not(preceding-sibling::*)] | .//section/button[{byclass('done')}]", btn("First",'class=work data-role="urgent todo"')+btn("Next",'class=work data-role=todo')+'<section>'+btn("Done","class=done")+'</section>'),
    ]
    for k,(s,x,m) in enumerate(combos,1):
        add(f"combined relationship/qualifiers {k}",s,x,m)
    assert len(probes)==100 and len({p.zig_html() for p in probes}) == 100
    return probes


def lxml_reference(probes):
    from lxml import html
    result = {}
    for p in probes:
        # The wrapper keeps the main element from becoming the synthetic XPath container.
        root = html.fragment_fromstring(p.markup, create_parent="div").find("main")
        hidden={e for e in root.xpath(p.xpath)}
        result[p.id]=["".join(e.itertext()) for e in root.xpath(".//button") if e not in hidden]
    return result


class Output(HTMLParser):
    active = False
    data = ""
    def handle_starttag(self, tag, attrs):
        if tag == "pre" and ("id","css-result") in attrs:
            self.active = True
    def handle_endtag(self, tag):
        if tag == "pre" and self.active:
            self.active=False
    def handle_data(self, data):
        if self.active:
            self.data += data


def browser_reference(probes, chromium):
    rules=[]
    docs=[]
    for p in probes:
        # Each fixture uses only controlled, unescaped top-level selector branch
        # commas. The sole quoted comma is an explicit attribute value case.
        import re
        arms = re.split(r',(?=(?:[^"]*"[^"]*")*[^"]*$)',p.selector)
        rules.append(",".join("#" + p.id + " " + s.strip() for s in arms)+"{display:none}")
        docs.append(f'<div id="{p.id}" class="css-probe">{p.markup}</div>')
    doc=("<!doctype html><meta charset=utf-8><style>"+"\n".join(rules)+"</style>"+"\n".join(docs)
        +'<pre id="css-result"></pre><script>document.getElementById("css-result").textContent=JSON.stringify(Object.fromEntries('
        +'[...document.querySelectorAll(".css-probe")].map(d=>[d.id,[...d.querySelectorAll("button")].filter(b=>getComputedStyle(b).display!=="none").map(b=>b.textContent)])));</script>')
    with tempfile.TemporaryDirectory(prefix="css-reference-") as workspace:
        temp=Path(workspace)
        page=temp/"fixture.html"
        page.write_text(doc,encoding="utf-8")
        proc = subprocess.run([str(chromium),"--headless","--dump-dom","--disable-background-networking",
                               "--no-first-run","--no-default-browser-check","--disable-sync",
                               f"--user-data-dir={temp/'profile'}",page.as_uri()],
                               capture_output=True,timeout=45,encoding="utf-8",errors="replace")
        if proc.returncode:
            raise RuntimeError("normal Chromium harness exited " + str(proc.returncode) + ": " + proc.stderr.strip()[:300])
        output=Output(); output.feed(proc.stdout)
        result=json.loads(output.data)
        if set(result)!={p.id for p in probes} or not all(isinstance(value,list) and all(isinstance(s,str) for s in value) for value in result.values()):
            raise ValueError("The browser did not return all fixture results")
        return result


def native_visible(zig, probe):
    r=subprocess.run([str(zig),"snapshot"],input=probe.zig_html().encode(),capture_output=True,timeout=4)
    if r.returncode:
        raise ValueError(f"Zig rejected fixture: {r.stderr.decode(errors='replace').strip()[:300]}")
    frame=json.loads(r.stdout)
    if frame.get("schema")=="zig-css-intake/1":
        return [item["text"] for item in frame["boxes"] if item["box"]["control"]]
    if frame.get("schema")=="zig-styled-browser/1":
        return [item["name"] for item in frame["actions"]]
    raise ValueError("Zig did not return a known snapshot schema")


def main():
    parser=argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--zig",required=True,type=Path,help="zig-css-intake or zig-styled-browser executable")
    parser.add_argument("--output",required=True,type=Path)
    parser.add_argument("--chromium",type=Path,help="Optional confirmed Chromium; when supplied no automatic fallback")
    args=parser.parse_args()
    probes=fixtures()
    found = args.chromium or next((Path(found) for name in ("chromium","chromium-browser","google-chrome","chrome") if (found:=shutil.which(name))), None)
    result=None
    browser_note="no runnable Chromium launcher detected"
    if found is not None:
        if not os.access(found,os.X_OK):
            browser_note="Chromium launcher missing or not executable"
        else:
            try:
                result=browser_reference(probes,found.absolute())
            except (OSError,ValueError,RuntimeError,subprocess.TimeoutExpired) as exc:
                browser_note=str(exc)
    evidence="browser_reference" if result is not None or args.chromium is not None else "css_reference"
    not_run_reason=browser_note
    if result is None and args.chromium is None:
        try:
            result=lxml_reference(probes)
        except ImportError:
            not_run_reason=browser_note+"; optional lxml unavailable"
    rows=[]
    for p in probes:
        row={"id":p.id,"track":"css-reference","feature":p.feature,"status":"not_run","evidence":evidence}
        if result is None:
            row["detail"]={"reason":not_run_reason,"browser_verified":False}
        else:
            detail={"reference":"chromium-computed-display" if evidence=="browser_reference" else "lxml-authored-xpath-dom-projection",
                    "browser_verified":evidence=="browser_reference","expected_visible":result[p.id]}
            if not detail["browser_verified"]:
                detail["browser_unavailable"]=browser_note
            try:
                visible=native_visible(args.zig.absolute(),p)
                detail["zig_visible"]=visible
                row["status"]="pass" if visible==result[p.id] else "fail"
            except OSError as exc:
                row["status"]="not_run"
                detail["reason"]=str(exc)
            except (ValueError,KeyError,subprocess.TimeoutExpired) as exc:
                row["status"]="fail"
                detail["reason"]=str(exc)
            row["detail"]=detail
        rows.append(row)
    args.output.write_text(json.dumps(rows,ensure_ascii=False,indent=2)+"\n",encoding="utf-8")
    print({s:sum(row["status"]==s for row in rows) for s in ("pass","fail","not_run")})
    return 1 if any(row["status"]=="fail" for row in rows) else 0


if __name__=="__main__":
    raise SystemExit(main())
