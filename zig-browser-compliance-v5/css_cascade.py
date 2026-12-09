"""100 authored CSS/HTML cascade contracts through the real Zig snapshot executable.

These are bounded Zig-engine expectations, not Web Platform Tests or claims of
independent browser agreement. Named gaps retain the exact current rejection:
an unexpected different error or successful result fails for manual reclassification.
"""
import argparse
from dataclasses import dataclass
import json
from pathlib import Path
import subprocess


@dataclass(frozen=True)
class Case:
    feature: str
    html: str
    expected: tuple
    diagnosis: str = ""
    is_gap: bool = False


def item(label, rgb=None, action=True):
    return (label, rgb, action)


def fixture(rules, body):
    return f"<style>{rules}</style>{body}"


def single(feature, rules, target, rgb=None, action=True, label="Confirm"):
    return Case(feature, fixture(rules, target), (item(label, rgb, action),))


def cases():
    A, B, C = "#123456", "#56789a", "#abcdef"
    p, q = "<button>Confirm</button>", "<button class=go>Confirm</button>"
    out = [
        # Rule priority and per-property resolution.
        single("type selector ASCII case folding", f"BuTtOn{{color:{A}}}", p, A),
        single("later equal specificity", f"button{{color:{A}}}button{{color:{B}}}", p, B),
        single("class outranks later type", f".go{{color:{A}}}button{{color:{B}}}", q, A),
        single("ID outranks later compound without ID", f"#go{{color:{A}}}button.go[data-x]{{color:{B}}}",
               "<button id=go class=go data-x>Confirm</button>", A),
        single("normal inline outranks author ID", f"#go{{color:{A}}}",
               f"<button id=go style='color:{B}'>Confirm</button>", B),
        single("important author outranks normal inline", f"button{{color:{A}!important}}",
               f"<button style='color:{B}'>Confirm</button>", A),
        single("important inline outranks important author ID", f"#go{{color:{A}!important}}",
               f"<button id=go style='color:{B} !IMPORTANT'>Confirm</button>", B),
        single("important specificity beats later important type", f".go{{color:{B}!important}} button{{color:{A}!important}}", q, B),
        single("later equal important declaration", f"button{{color:{A}!important}}button{{color:{B}!important}}", p, B),
        single("later declaration within a rule", f"button{{color:{A};color:{B}}}", p, B),
        # Grouped/structural matching, paired with negative branches.
        single("group matching low-specificity branch", f"#unused,button{{color:{A}}}.go{{color:{B}}}", q, B),
        single("group matching maximum-specificity branch", f"button,#present{{color:{A}}}.go{{color:{B}}}", "<button class=go id=present>Confirm</button>", A),
        single("compound requires every class", f".go.checked{{color:{A}}}button{{color:{B}}}", q, B),
        single("universal compound", f"*.go{{color:{A}}}", q, A),
        single("ID value matching is case sensitive", f"#go{{color:{A}}}", "<button id=GO>Confirm</button>"),
        single("class value matching is case sensitive", f".go{{color:{A}}}", "<button class=GO>Confirm</button>"),
        single("matching direct parent", f"main > button{{color:{A}}}", f"<main>{p}</main>", A),
        single("child combinator does not reach through wrapper", f"main > button{{color:{A}}}", f"<main><section>{p}</section></main>"),
        single("descendant crosses wrapper", f"main button{{color:{A}}}", f"<main><section>{p}</section></main>", A),
        single("descendant chain can select farther candidate ancestor", f"main > .outer button{{color:{A}}}",
               f"<main><section class=outer><div class=outer>{p}</div></section></main>", A),
        # Attribute operators and case.
        single("presence with empty value", f"[data-key]{{color:{A}}}", "<button data-key=''>Confirm</button>", A),
        single("presence excludes missing", f"[data-key]{{color:{A}}}", p),
        single("quoted equality", f"[data-key='go now']{{color:{A}}}", "<button data-key='go now'>Confirm</button>", A),
        single("unquoted equality", f"[data-key=go]{{color:{A}}}", "<button data-key=go>Confirm</button>", A),
        single("explicit ASCII insensitive equality", f"[data-key='gO' i]{{color:{A}}}", "<button data-key=GO>Confirm</button>", A),
        single("explicit sensitive equality", f"[data-key='go' s]{{color:{A}}}", "<button data-key=GO>Confirm</button>"),
        single("CSS whitespace token match", f"[data-key~='go']{{color:{A}}}", "<button data-key='yes&#9;go next'>Confirm</button>", A),
        single("language match accepts dash suffix", f"[lang|='en']{{color:{A}}}", "<button lang=en-US>Confirm</button>", A),
        single("prefix match", f"[data-key^='start']{{color:{A}}}", "<button data-key=start-more>Confirm</button>", A),
        single("suffix match", f"[data-key$='tail']{{color:{A}}}", "<button data-key=before-tail>Confirm</button>", A),
        # HTML context and normalization.
        single("substring match after ASCII reference", f"[data-key*='a&b']{{color:{A}}}", "<button data-key='before-a&amp;b-after'>Confirm</button>", A),
        single("HTML attribute names ignore case", f"[DATA-KEY='go']{{color:{A}}}", "<button Data-Key=go>Confirm</button>", A),
        single("duplicate HTML attributes first wins", f"[data-key='late']{{color:{A}}}", "<button data-key=early DATA-KEY=late>Confirm</button>"),
        single("named character reference in attribute decodes once", f"[data-key='&lt;']{{color:{A}}}", "<button data-key='&amp;lt;'>Confirm</button>", A),
        single("numeric HTML reference derives ID", f"#go{{color:{A}}}", "<button id='g&#x6f;'>Confirm</button>", A),
        single("numeric HTML reference splits class tokens", f".a.b{{color:{A}}}", "<button class='a&#32;b'>Confirm</button>", A),
        single("attribute value containing CSS quote punctuation", f"[data-key='x,{{a}};']{{color:{A}}}", "<button data-key='x,{a};'>Confirm</button>", A),
        single("double quoted attribute in selector", f'[data-key="literal"]{{color:{A}}}', "<button data-key=literal>Confirm</button>", A),
        single("language match excludes bare prefix", f"[lang|='en']{{color:{A}}}", "<button lang=english>Confirm</button>"),
        single("word matching excludes substring", f"[data-key~='go']{{color:{A}}}", "<button data-key=ongoing>Confirm</button>"),
        # Real structure and control pseudo states.
        Case("first child counts elements not text", fixture(f"section > button:first-child{{color:{A}}}", "<section>Word<button>First</button><button>Last</button></section>"),
             (item("Word", None, False), item("First", A), item("Last"))),
        Case("last child sees hidden element sibling", fixture(f"button:last-child{{color:{A}}}", "<section><button>First</button><button hidden>Last</button></section>"), (item("First"),)),
        Case("sole element child matches both positions", fixture(f"button:first-child:last-child{{color:{A}}}", f"<section><!-- comment -->{p}</section>"), (item("Confirm", A),)),
        single("explicit document root ancestry", f":root > body > button{{color:{A}}}", f"<html><body>{p}</body></html>", A),
        single("disabled boolean value false still disables", f"button:disabled{{color:{A}}}", "<button disabled=false>Confirm</button>", A, False),
        single("enabled state excludes disabled compound", f"button:enabled{{color:{A}}}", "<button disabled>Confirm</button>", None, False),
        single("disabled fieldset propagates disabled state", f":disabled{{color:{A}}}", f"<fieldset disabled>{p}</fieldset>", A, False),
        Case("first legend exception only", fixture(f"button:disabled{{color:{A}}}", "<fieldset disabled><legend><button>Exempt</button></legend><legend><button>Not exempt</button></legend></fieldset>"), (item("Exempt"), item("Not exempt", A, False))),
        single("ordinary fieldset does not disable buttons", f"button:disabled{{color:{A}}}", f"<fieldset>{p}</fieldset>"),
        single("button matches enabled without attributes", f"button:enabled{{color:{A}}}", p, A),
        # Media boundary at documented 640×480 projection.
        single("screen query active", f"@media screen{{button{{color:{A}}}}}", p, A),
        single("print query inactive", f"@media print{{button{{color:{A}}}}}", p),
        single("all query active", f"@media all{{button{{color:{A}}}}}", p, A),
        single("inclusive min-width", f"@media (min-width:640px){{button{{color:{A}}}}}", p, A),
        single("exclusive min-width neighbor", f"@media (min-width:641px){{button{{color:{A}}}}}", p),
        single("inclusive max-height", f"@media (max-height:480px){{button{{color:{A}}}}}", p, A),
        single("exclusive max-height neighbor", f"@media (max-height:479px){{button{{color:{A}}}}}", p),
        single("exact height", f"@media (height:480px){{button{{color:{A}}}}}", p, A),
        single("landscape matches", f"@media (orientation:landscape){{button{{color:{A}}}}}", p, A),
        single("portrait does not match", f"@media (orientation:portrait){{button{{color:{A}}}}}", p),
        # Media composition, embedding and ordering.
        single("comma alternatives OR media match", f"@media print, screen and (width:640px){{button{{color:{A}}}}}", p, A),
        single("AND false operand suppresses rule", f"@media screen and (width:639px){{button{{color:{A}}}}}", p),
        single("nested true query preserves cascade order", "button{color:%s}@media screen{@media (width:640px){button{color:%s}}}" % (A,B), p, B),
        single("nested false outer prevents matched child", "@media print{@media (width:640px){button{color:%s}}}" % B, p),
        Case("style attribute media matches before nested rules", f"<style media='(width:640px)'>@media screen{{button{{color:{A}}}}}</style>{p}", (item("Confirm", A),)),
        Case("inactive stylesheet attribute prevents application", f"<style media=print>button{{color:{A}}}</style>{p}", (item("Confirm"),)),
        Case("source order between multiple style blocks", f"<style>button{{color:{A}}}</style>{p}<style>button{{color:{B}}}</style>", (item("Confirm", B),)),
        Case("inactive later stylesheet cannot override", f"<style>button{{color:{A}}}</style><style media=print>button{{color:{B}}}</style>{p}", (item("Confirm", A),)),
        single("group below an equal-priority rule", f"@media screen{{button{{color:{A}}}}}button{{color:{B}}}", p, B),
        single("nested group source order with three values", "button{color:%s}@media all{button{color:%s}@media (height:480px){button{color:%s}}}" % (A,B,C), p, C),
        # Projection/display/inheritance behavior.
        single("text color inherits down wrappers", f"main{{color:{A}}}", f"<main><div>{p}</div></main>", A),
        single("near inherited color wins", f"main{{color:{A}}} section{{color:{B}}}", f"<main><section>{p}</section></main>", B),
        single("explicit declaration overrides inherited important color", f"main{{color:{A}!important}}button{{color:{B}}}", f"<main>{p}</main>", B),
        Case("hidden attribute removes descendants", f"<main hidden>{p}</main><button>Visible</button>", (item("Visible"),)),
        Case("important display none dominates inline display block", fixture("button.hide{display:none!important}", "<button class=hide style='display:block'>Remove</button><button>Visible</button>"), (item("Visible"),)),
        Case("descendant cannot override hidden ancestor", fixture("section{display:none}button{display:block}", f"<section>{p}</section><button>Visible</button>"), (item("Visible"),)),
        Case("disabled geometry remains represented", "<button disabled>Disabled</button><button>Enabled</button>", (item("Disabled", None, False), item("Enabled"))),
        Case("inert template descendants never actions", "<template><button>Template</button></template><button>Visible</button>", (item("Visible"),)),
        Case("script style-like text never enters cascade", f"<script>const sample = '<style>button{{color:{A}}}</style>';</script>{p}", (item("Confirm"),)),
        Case("stylesheet-like markup inside comment ignored", f"<!-- <style>button{{color:{A}}}</style> -->{p}", (item("Confirm"),)),
        # Lexical resource boundaries and independent matching effects.
        single("selector leading CSS comment", f"/* heading */button{{color:{A}}}", p, A),
        single("top-level comment after first rule", f"button{{color:{A}}}/* heading */ .go{{color:{B}}}", q, B),
        single("color three-digit hex expansion", "button{color:#abc}", p, "#aabbcc"),
        single("color keyword", "button{color:navy}", p, "#000080"),
        single("color case-insensitive hex", "button{color:#AAbBcC}", p, "#aabbcc"),
        Case("author display and color have independent winners", fixture(f"#keep{{color:{A}}}button.go{{color:{B};display:none}} button.go#keep{{display:block}}", "<button id=keep class=go>Confirm</button>"), (item("Confirm", A),)),
        Case("32 active simple rules accepted", fixture("button{}" * 31 + f"button{{color:{A}}}", p), (item("Confirm", A),)),
        Case("33 active simple rules reject without partial", fixture("button{}" * 33, p), (), "RuleLimit"),
        Case("exact next boundary below max-height false", fixture(f"@media (max-height:480px){{button{{color:{B}}}}} @media (max-height:479px){{button{{color:{A}}}}}", p), (item("Confirm", B),)),
        Case("two scoped display rules leave unrelated control available", fixture("main > button{display:none}section > button[data-off]{display:none}", f"<main>{p}</main><section><button data-off>Off</button><button>Visible</button></section>"), (item("Visible"),)),
        # Known standards gaps: exact present rejection, not a passing capability.
        Case("gap: adjacent sibling selector", fixture("p+button{color:red}", "<p>Hint</p>"+p), (), "UnsupportedSelector", True),
        Case("gap: general sibling selector", fixture("p~button{color:red}", "<p>Hint</p>"+p), (), "UnsupportedSelector", True),
        Case("gap: structural nth-child selector", fixture("button:nth-child(2){color:red}", p*2), (), "UnsupportedSelector", True),
        Case("gap: functional negation selector", fixture("button:not(.x){color:red}", p), (), "UnsupportedSelector", True),
        Case("gap: dynamic hover selector", fixture("button:hover{color:red}", p), (), "UnsupportedSelector", True),
        Case("gap: generated before pseudo-element", fixture("button::before{content:'X'}", p), (), "UnsupportedSelector", True),
        Case("gap: grid positioning", fixture("button{display:grid}", p), (), "UnsupportedValue", True),
        Case("gap: absolute positioning", fixture("button{position:absolute}", p), (), "UnsupportedProperty", True),
        Case("gap: media relative units", fixture("@media (min-width:40em){button{color:red}}", p), (), "UnsupportedMedia", True),
        Case("gap: CSS font face at-rule", fixture("@font-face{font-family:fixture}", p), (), "UnsupportedAtRule", True),
    ]
    if len(out) != 100 or len({x.feature for x in out}) != 100 or len({x.html for x in out}) != 100:
        raise ValueError("expected exactly 100 distinct labeled native fixtures")
    return out


def normalize(data):
    if data["schema"] != "zig-css-intake/1":
        raise ValueError("unexpected native snapshot schema")

    def color(x):
        if x is None:
            return None
        return "#" + "".join(f"{x[k]:02x}" for k in ("r", "g", "b"))

    return tuple((r["text"], color(r["box"]["color"]), r["box"]["geometry"]["actionable"])
                 for r in data["boxes"])


def run_case(exe, index, case):
    result = dict(id=f"CSS-C{index:03}", track="css_cascade", feature=case.feature, evidence="zig_contract")
    try:
        proc = subprocess.run([exe, "snapshot"], input=case.html.encode(), capture_output=True, timeout=5)
    except (FileNotFoundError, PermissionError) as exc:
        return dict(result, status="not_run", detail=type(exc).__name__)
    except (subprocess.TimeoutExpired, OSError) as exc:
        return dict(result, status="fail", detail=type(exc).__name__)
    stderr = proc.stderr.decode(errors="replace").strip()
    if case.diagnosis:
        expected = f"zig-css-intake: {case.diagnosis}"
        if proc.returncode == 1 and not proc.stdout and stderr == expected:
            return dict(result, status="gap" if case.is_gap else "pass", detail=case.diagnosis)
        return dict(result, status="fail",
                    detail=f"{'stale gap or changed rejection' if case.is_gap else 'changed rejection'}: expected {expected}; exit={proc.returncode}; stderr={stderr}; stdout bytes={len(proc.stdout)}")
    if proc.returncode != 0 or stderr:
        return dict(result, status="fail", detail=f"exit={proc.returncode}; {stderr}")
    try:
        observed = normalize(json.loads(proc.stdout))
    except (ValueError, KeyError, TypeError) as exc:
        return dict(result, status="fail", detail=f"invalid observation: {type(exc).__name__}")
    if observed != case.expected:
        return dict(result, status="fail", detail=f"expected {case.expected!r}; observed {observed!r}")
    return dict(result, status="pass")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--zig", type=lambda p: str(Path(p).resolve()), required=True,
                        help="path to the installed zig-css-intake executable")
    parser.add_argument("--output", type=Path, required=True)
    args = parser.parse_args()
    rows = [run_case(args.zig, i, case) for i, case in enumerate(cases(), 1)]
    args.output.write_text(json.dumps(rows, indent=2, sort_keys=True)+"\n", encoding="utf8")
    return int(any(row["status"] in {"fail", "not_run"} for row in rows))


if __name__ == "__main__":
    raise SystemExit(main())
