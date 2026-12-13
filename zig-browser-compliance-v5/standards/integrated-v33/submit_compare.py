#!/usr/bin/env python3
"""Paired, digest-pinned owned loopback GET form, history and rollback."""
import argparse
from contextlib import contextmanager
from pathlib import Path
import json
import os
import resource
import selectors
import subprocess
import sys
import tempfile
import time

# Verify the existing fixtures and fixture-helper source before importing it.
from hashlib import file_digest

HELPER = "67a36614d54793c7817c1bb9d05f82b29c6b88fd090cd5b5214f3dadaf2e62e5"
HERE = Path(__file__).resolve().parent
# Portable when packaged together; the sibling path is this workbench's
# staged predecessor and still needs the exact same helper digest.
HELPER_DIR = HERE if (HERE/"value_compare.py").is_file() else HERE.parent/"browser-form-value"
sys.dont_write_bytecode = True
with (HELPER_DIR/"value_compare.py").open("rb") as fd:
    if file_digest(fd, "sha256").hexdigest() != HELPER:
        raise ValueError("Exact pinned value_compare helper missing")
sys.path.insert(0, str(HELPER_DIR))
from value_compare import (BASE, CSS, FONT_B, FONT_R, PAGE, PINS, REPLAY, SIZE, WIRE, INTERIOR,
                           CAPTURE_ORIGIN, VALUES, assets, changed, demand, digest, glyph_proof,
                           inks, load_replay, rect_points, ring_pixels, serve, sha)

ORACLE = "84732e70cf80997f8893fe98e0042f5ad8e192223ebcaf9a5fe110084096d9c8"
PINS = {**PINS, "oracle.json": ORACLE,
        "results.html": "c70f05e6c76e11f02b05e403e7a28015de5e8eb4dbbdd5fcbaccd75bdf4c26f9",
        "submit.png": "5e5b481e40fa4649ea40499870d6dacc2387cce94dd826d25b180a72683d2901",
        "forward.png": "5e5b481e40fa4649ea40499870d6dacc2387cce94dd826d25b180a72683d2901"}
TEXT = VALUES["accent"]
RESULT = "/results?q=caf%C3%A9+%26+tea%2B%3F"
ID, GO = "query", "go"


def flags(exe, port, a, profile, target=None, result_digest=None):
    cmd = [str(exe),str(port),*BASE,"--document-path",PAGE,"--capture-origin",CAPTURE_ORIGIN,
           "--capture-sheet",CSS,"--font-regular",str(a.font_regular),"--font-bold",str(a.font_bold),
           "--owned-form-edit",PINS[profile+".html"],ID,PINS["theme.css"]]
    if target is not None:
        cmd.extend(("--owned-form-result",target,result_digest or PINS["results.html"]))
    return cmd


class State:
    def __init__(self, raw):
        self.raw = raw
        self.value = json.loads(raw)

    def __getitem__(self, key):
        return self.value[key]


@contextmanager
def session(cmd):
    """Read NDJSON with bounded buffered stdout and no unbounded stderr pipe."""
    with tempfile.TemporaryDirectory(prefix="submit-probe-") as tmp, tempfile.TemporaryFile() as stderr:
        env = {"PATH":"/usr/bin:/bin","HOME":tmp,"LANG":"C.UTF-8","LC_ALL":"C.UTF-8"}
        child = subprocess.Popen(cmd, cwd=tmp, env=env, stdin=subprocess.PIPE,
                                 stdout=subprocess.PIPE, stderr=stderr, bufsize=0)
        try:
            reader = selectors.DefaultSelector()
            reader.register(child.stdout, selectors.EVENT_READ)
            buffer = bytearray()
            def exchange(cmd=None):
                if cmd is not None:
                    raw = json.dumps(cmd, ensure_ascii=False).encode("utf-8")+b"\n"
                    demand(child.stdin.write(raw)==len(raw), ("Short stdin write",cmd))
                end = time.monotonic()+10
                while b"\n" not in buffer:
                    demand(reader.select(max(0,end-time.monotonic())), ("No native reply before deadline",cmd))
                    chunk = os.read(child.stdout.fileno(), 65536)
                    if not chunk:
                        stderr.seek(0)
                        raise ValueError(("Native stdout ended unexpectedly",cmd,stderr.read(4096)))
                    buffer.extend(chunk)
                    demand(len(buffer) <= 2_200_000, "Native NDJSON byte limit")
                i = buffer.index(b"\n")+1
                data = bytes(buffer[:i])
                del buffer[:i]
                return State(data)
            try:
                yield exchange
                child.stdin.close()
                rc = child.wait(timeout=8)
                stderr.seek(0)
                err = stderr.read(4096)
                demand(rc==0 and not err and not buffer and not child.stdout.read(1), ("Native teardown",rc,err))
            finally:
                reader.close()
        finally:
            if child.poll() is None:
                child.kill()
                child.wait(timeout=4)
            child.stdin.close()
            child.stdout.close()


def invoke(send, current, verb, **fields):
    response = send({"command":verb,"revision":current["revision"],**fields})
    demand("error" not in response.value and response["revision"] == current["revision"]+1,
           (verb,"did not commit a new revision",response.value.get("error")))
    demand(send({"command":"current"}).raw == response.raw, (verb,"published bytes"))
    return response


def refuse(send, current, cmd, wire, extra=()):
    before = list(wire)
    result = send(cmd)
    demand(isinstance(result.value.get("error"),str) and result["revision"] == current["revision"], (cmd,result.value))
    demand(send({"command":"current"}).raw == current.raw, (cmd,"retained state changed on refusal"))
    demand(wire == before+list(extra), (cmd,"unexpected wire on refusal",wire))
    return result["error"]


def check_start(state, *, value, focused, forward):
    demand((state["path"],state["field_id"],state["submit_id"],state["value"],state["focused"],
            state["valueMissing"],state["back"],state["forward"]) ==
           (PAGE,ID,GO,value,focused,value=="",False,forward),
           ("Start state", {k:v for k,v in state.value.items() if k!="frame"}))


def check_result(state, target):
    demand((state["path"],state["back"],state["forward"],state["focused"],state["field_id"],state["value"],
            state["submit_id"],state["valueMissing"]) ==
           (target,True,False,None,None,None,None,None), ("Result state",{k:v for k,v in state.value.items() if k!="frame"}))


def route_set(src,profile,target):
    return {**assets(src,profile),target:("text/html",src["results.html"])}


def get(path):
    return ["GET",path]


def paint(a, replay, state):
    frame = state["frame"]
    demand((frame["viewport"]["width"],frame["viewport"]["height"])==SIZE,"Exact viewport")
    svg = frame["svg"]
    nodes = replay.verify_svg(svg)
    with tempfile.TemporaryDirectory(prefix="submit-raster-") as name:
        tmp = Path(name)
        v,p = tmp/"snapshot.svg",tmp/"snapshot.png"
        v.write_text(svg)
        rc,_,_ = replay.proc([str(a.inkscape),str(v),"--batch-process","--export-area-page",
                              "--export-type=png","--export-width=420","--export-height=260",
                              f"--export-filename={p}"],tmp,timeout=15)
        demand(rc==0 and p.is_file(),"Sanitized native raster")
        raw = p.read_bytes()
    rgb = replay.rgb(raw)
    return raw,rgb,{"svg_sha256":sha(svg.encode()),"nodes":nodes,"rgb_sha256":sha(rgb.tobytes())}


def paired_paint(a, replay, src, profile, events):
    raw0, initial, i0 = paint(a,replay,events[0])
    raw1, back, i1 = paint(a,replay,events[4])
    raw2, result, i2 = paint(a,replay,events[3])
    chrome_initial, chrome_back, chrome_result = (replay.rgb(src[key]) for key in ("load.png","back.png","submit.png"))
    field = rect_points(INTERIOR)
    ring = ring_pixels(chrome_initial)
    demand(len(ring)==1352 and ring_pixels(initial)==ring_pixels(back)==ring,"Control border mask")
    demand(not inks(initial,field) and bool(inks(back,field)), "Restored nonempty painted input")
    diff = changed(initial,back)
    demand(diff and diff <= field, ("Back paint containment",len(diff)))
    i1["typed_glyph"] = glyph_proof(back,chrome_back,profile+": Back")
    i1["changed_pixels"] = len(diff)
    rr = rect_points((0,0,176,24))
    glyph = inks(result,rr)
    demand(glyph and inks(result,rect_points((0,0,*SIZE)))==glyph, "Result frame must paint only visible Return ink")
    # Reuse the static raster matcher with a 24 px high crop rooted at y=32;
    # this changes only coordinate origin, not either renderer's glyphs.
    rg, cg = initial.copy(), chrome_initial.copy()
    for im,source in ((rg,result),(cg,chrome_result)):
        im.paste((255,255,255),INTERIOR)
        im.paste(source.crop((0,0,160,24)),(8,32))
    i2["return_glyph"] = glyph_proof(rg,cg,profile+": Return")
    if a.images_dir:
        for stage,raw in (("load",raw0),("back",raw1),("result",raw2)):
            (a.images_dir/f"{profile}-{stage}-zig.png").write_bytes(raw)
    return {"initial":i0,"back":i1,"result":i2}


def summarize(row,wire):
    return {"frame_sha256":sha(json.dumps(row["frame"],sort_keys=True,ensure_ascii=False).encode()),
            "state":{k:v for k,v in row.value.items() if k!="frame"},"requests":len(wire)}


def canonical(a,replay,src,profile,oracle):
    target = RESULT+("&go=search" if profile=="named" else "")
    routes = route_set(src,profile,target)
    expected = [get(path) for path in oracle["GET"]]
    demand(expected == [get(PAGE),get(CSS),get(target),get(CSS)]*2,"Chromium exact ledger")
    resets=[]
    with serve(routes) as (port,wire), session(flags(a.candidate,port,a,profile,target)) as send:
        cur = send()
        demand(cur["revision"]==1,"Initial revision")
        check_start(cur,value="",focused=None,forward=False)
        events,timeline=[cur],[summarize(cur,wire)]
        for name,cmd in (
            ("stale_submit",{"command":"submit","revision":0,"id":GO}),
            ("wrong_submitter",{"command":"submit","revision":1,"id":ID}),
            ("override_query",{"command":"submit","revision":1,"id":GO,"value":"override"}),
            ("override_target",{"command":"submit","revision":1,"id":GO,"target":target}),
            ("input_line_limit",{"command":"fill","revision":1,"id":ID,"value":"x"*4500}),
            ("no_back",{"command":"back","revision":1}),
            ("no_forward",{"command":"forward","revision":1}),
        ):
            resets.append([name,refuse(send,cur,cmd,wire)])
        for verb,kwargs in (
            ("submit",{"id":GO}),
            ("fill",{"id":ID,"value":TEXT}),
            ("submit",{"id":GO}),
            ("back",{}),
            ("forward",{}),
        ):
            cur = invoke(send,cur,verb,**kwargs)
            events.append(cur)
            timeline.append(summarize(cur,wire))
        demand(wire==expected, (profile,wire,expected))
        demand([x["requests"] for x in timeline]==[r["requests"] for r in oracle["rows"]]==[2,2,2,4,6,8],
               (profile,"Milestone request counts"))
        check_start(events[1],value="",focused=ID,forward=False)
        check_start(events[2],value=TEXT,focused=ID,forward=False)
        check_result(events[3],target)
        check_start(events[4],value=TEXT,focused=None,forward=True)
        check_result(events[5],target)
        demand(events[1]["frame"]==events[0]["frame"],"Logical validation focus must not fake a focus paint")
        demand(events[4]["frame"]==events[2]["frame"],"Back must restore exact rendered typed form")
        demand(events[3]["frame"]==events[5]["frame"],"Forward result frame must match the first result")
        for state,reference in zip(events,oracle["rows"],strict=True):
            demand(state["path"]==reference["path"],("Navigation oracle",state["path"],reference["path"]))
            if reference["value"] is not None:
                demand(state["value"]==reference["value"] and state["valueMissing"]==reference["missing"],"Form value oracle")
            demand(state["focused"] == (ID if reference["focus"]=="input" else None),"Logical focus oracle")
        return {"target":target,"ledger":wire,"steps":timeline,"refusals":resets,
                "paint":paired_paint(a,replay,src,profile,events)}


def rollback(a,src,profile,target):
    routes = route_set(src,profile,target)
    failed = []
    with serve(routes) as (port,wire), session(flags(a.candidate,port,a,profile,target)) as send:
        initial = send()
        wrong = invoke(send,initial,"fill",id=ID,value="not authorized")
        failed.append(["unlisted_target",refuse(send,wrong,{"command":"submit","revision":wrong["revision"],"id":GO},wire)])
        filled = invoke(send,wrong,"fill",id=ID,value=TEXT)
        routes[target] = ("text/html",src["results.html"]+b" ")
        failed.append(["wrong_result",refuse(send,filled,{"command":"submit","revision":filled["revision"],"id":GO},
                                             wire,(get(target),))])
        routes[target] = ("text/html",src["results.html"])
        routes[CSS] = ("text/css",src["theme.css"]+b" ")
        failed.append(["wrong_sheet",refuse(send,filled,{"command":"submit","revision":filled["revision"],"id":GO},
                                            wire,(get(target),get(CSS)))])
        routes[CSS] = ("text/css",src["theme.css"])
        result = invoke(send,filled,"submit",id=GO)
        check_result(result,target)
        routes[PAGE] = ("text/html",src[profile+".html"]+b" ")
        failed.append(["wrong_start_on_back",refuse(send,result,{"command":"back","revision":result["revision"]},
                                                     wire,(get(PAGE),))])
        routes[PAGE] = ("text/html; charset=iso-8859-1",src[profile+".html"])
        failed.append(["wrong_start_charset_on_back",refuse(send,result,{"command":"back","revision":result["revision"]},
                                                             wire,(get(PAGE),))])
        routes[PAGE] = ("text/html",src[profile+".html"])
        back = invoke(send,result,"back")
        check_start(back,value=TEXT,focused=None,forward=True)
        value = VALUES["literal_spaces"]
        edited = invoke(send,back,"fill",id=ID,value=value)
        demand(edited["value"]==value and edited["forward"],"Fill retained frozen Forward")
        failed.append(["rejected_replacement",refuse(send,edited,{"command":"submit","revision":edited["revision"],"id":GO},wire)])
        routes[target] = ("text/html",src["results.html"]+b" ")
        failed.append(["wrong_result_on_forward",refuse(send,edited,{"command":"forward","revision":edited["revision"]},
                                                        wire,(get(target),))])
        routes[target] = ("text/html",src["results.html"])
        copied = list(wire)
        forward = invoke(send,edited,"forward")
        check_result(forward,target)
        demand(wire==copied+[get(target),get(CSS)] and forward["frame"]==result["frame"],
               "Forward used edited value or changed pinned frame")
        back_again = invoke(send,forward,"back")
        check_start(back_again,value=value,focused=None,forward=True)
        demand(back_again["frame"]==edited["frame"] and wire==copied+[get(target),get(CSS),get(PAGE),get(CSS)],
               "Back did not restore the edited form entry")
        return {"refusals":failed,"ledger":wire,"forward_result":forward["path"],"form_value_after_second_back":back_again["value"]}


def initial_charset_refusal(a,src):
    target = RESULT+"&go=search"
    routes = route_set(src,"named",target)
    routes[PAGE] = ("text/html; charset=iso-8859-1", src["named.html"])
    with serve(routes) as (port,wire):
        run = subprocess.run(flags(a.candidate,port,a,"named",target),input=b"",
                             capture_output=True,timeout=10)
        demand(run.returncode==1 and not run.stdout and run.stderr and wire==[get(PAGE)],
               ("initial charset must refuse before CSS",run.returncode,wire))
        return {"wire":wire,"refused_before_publication":True}

def retained_edit(a,src):
    target = RESULT+"&go=search"
    def run(exe):
        with serve(route_set(src,"named",target)) as (port,wire), session(flags(exe,port,a,"named")) as send:
            cur = send()
            failed = refuse(send,cur,{"command":"submit","revision":cur["revision"],"id":GO},wire)
            changed = invoke(send,cur,"fill",id=ID,value=TEXT)
            demand(wire==WIRE and changed["value"]==TEXT, "Edit-only branch")
            return failed,cur.raw,changed.raw
    old,new=run(a.baseline),run(a.candidate)
    demand(old==new,"Edit-only compatibility: branch changed when no result pin was supplied")
    return {"unchanged":True,"refused_submit":new[0],"initial_ndjson_sha256":sha(new[1]),"fill_ndjson_sha256":sha(new[2]),"ledger":WIRE}


def main():
    p = argparse.ArgumentParser(description=__doc__)
    for name in ("fixture-dir","replay","font-regular","font-bold","candidate","baseline","output"):
        p.add_argument("--"+name,type=lambda v:Path(v).absolute(),required=True)
    p.add_argument("--candidate-sha256",required=True)
    p.add_argument("--baseline-sha256",required=True)
    p.add_argument("--images-dir",type=lambda v:Path(v).absolute())
    p.add_argument("--inkscape",type=lambda v:Path(v).absolute(),default=Path("/usr/bin/inkscape"))
    a = p.parse_args()
    resource.setrlimit(resource.RLIMIT_CORE,(0,0))
    resource.setrlimit(resource.RLIMIT_STACK,(8388608,8388608))
    demand(digest(a.font_regular)==FONT_R and digest(a.font_bold)==FONT_B,"Pinned Noto assets")
    demand(digest(a.baseline)==a.baseline_sha256 and digest(a.candidate)==a.candidate_sha256,"Pinned native builds")
    replay = load_replay(a.replay,REPLAY)
    src = {name:(a.fixture_dir/name).read_bytes() for name in PINS}
    demand({name:sha(raw) for name,raw in src.items()}==PINS,"Unchanged fixtures")
    oracle = {("named" if r["named_submitter"] else "unnamed"):r for r in json.loads(src["oracle.json"])["runs"]}
    for stage,idx in (("load",0),("submit",3),("back",4),("forward",5)):
        demand(sha(replay.rgb(src[stage+".png"]).tobytes())==oracle["named"]["rows"][idx]["frame_rgb"],
               (stage,"Exact Chromium frame"))
    if a.images_dir:
        a.images_dir.mkdir(exist_ok=True)
    verified = retained_edit(a,src)
    report={"scope":"Owned, passive digest-pinned loopback GET form, logical focus and one frozen history entry. No original-site or standards credit.",
            "candidate_sha256":a.candidate_sha256,"baseline_sha256":a.baseline_sha256,
            "fixture_pins":PINS,"retained_edit_only":verified,"journeys":{}}
    for profile,ref in oracle.items():
        report["journeys"][profile] = canonical(a,replay,src,profile,ref)
    report["rollback_and_frozen_forward"] = rollback(a,src,"named",RESULT+"&go=search")
    report["initial_charset_refusal"] = initial_charset_refusal(a,src)
    with a.output.open("x",encoding="utf-8") as file:
        json.dump(report,file,indent=2,sort_keys=True,ensure_ascii=False)
        file.write("\n")


if __name__=="__main__":
    main()
