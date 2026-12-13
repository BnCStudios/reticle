"""Compare exact authored initial search form paint, not interaction."""
import argparse
from hashlib import sha256
from pathlib import Path
import importlib.util
import json
import resource
import subprocess
import tempfile
from PIL import Image, ImageChops

FONT = "89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d"
FIXTURE = {
    "named.html": "6376b1f909c6b5d210d49f697e5092e5d87c6c2f407ec4426657ba8fb35c9a4a",
    "unnamed.html": "8b07c42d5e0e7bc8391b81d68a2d8b70bbc95fe9c751b724e5b56b60589eb74a",
    "theme.css": "785612eb8214e34f5ca89db506a7c4e4e6ebf5f3a1930c80eadc79fe65e57792",
    "load.png": "882cd5d5befd3350f00ae4be53f8b981571c858d7b07e4d0dcc18b58aed4746d",
}
SIZE = 420, 260
RING = 52, 86, 120


def load_replay_module(path):
    spec = importlib.util.spec_from_file_location("static_replay", path)
    if spec is None or spec.loader is None:
        raise ValueError("missing replay runner")
    module = importlib.util.module_from_spec(spec)
    spec.loader.exec_module(module)
    module.VIEW = SIZE
    module.BASE = ["--certify-static", "--fixed-first-frame", "--standards-body-flow", "--viewport", "420", "260"]
    return module


def sha(data):
    return sha256(data).hexdigest()


def pixels(rgb):
    bounds = [(0, 0, 420, 24), (2, 26, 174, 62), (2, 66, 88, 102)]
    regions = {}
    for name, (x0, y0, x1, y1) in zip(("label", "input_interior", "submit_label"), bounds, strict=True):
        ink = [(x, y) for y in range(y0, y1) for x in range(x0, x1) if max(rgb.getpixel((x, y))) < 180]
        regions[name] = {"pixels": len(ink), "bounds": [min(x for x, _ in ink), min(y for _, y in ink),
                                                      max(x for x, _ in ink), max(y for _, y in ink)] if ink else None}
    return regions


def rings(rgb):
    return {(x, y) for y in range(rgb.height) for x in range(rgb.width) if rgb.getpixel((x, y)) == RING}


def main():
    p = argparse.ArgumentParser(description=__doc__)
    for arg in ("fixture-dir", "replay", "font-regular", "font-bold", "baseline", "output"):
        p.add_argument("--" + arg, type=Path, required=True)
    p.add_argument("--candidate", type=Path)
    p.add_argument("--require-matched", action="store_true")
    a = p.parse_args()
    resource.setrlimit(resource.RLIMIT_CORE, (0, 0))
    resource.setrlimit(resource.RLIMIT_STACK, (8388608, 8388608))
    replay = load_replay_module(a.replay)
    assert sha(a.font_regular.read_bytes()) == FONT
    assert sha(a.font_bold.read_bytes()) == "e83493c945848ecd4a9ad0f6d19164541a0d3e23a9c952304a00a46e00272ac5"
    fixture = {name: (a.fixture_dir / name).read_bytes() for name in FIXTURE}
    assert {name: sha(body) for name, body in fixture.items()} == FIXTURE
    chromium = replay.rgb(fixture["load.png"])
    reference = rings(chromium)
    assert len(reference) == 1352
    assert pixels(chromium)["input_interior"]["pixels"] == 0
    out = {"fixture_sha256": FIXTURE, "chromium_ink": pixels(chromium), "chromium_border_pixels": len(reference), "cases": {}}
    for engine, exe in [("baseline", a.baseline), ("candidate", a.candidate)]:
        if exe is None:
            continue
        out[engine+"_sha256"] = sha(exe.read_bytes())
        for profile in ("named", "unnamed"):
            with tempfile.TemporaryDirectory(prefix="form-init-") as folder:
                tmp = Path(folder)
                assets = {"/start": (fixture[profile+".html"], "text/html"), "/theme.css": (fixture["theme.css"], "text/css")}
                proof, svg = replay.native(exe.resolve(), "https://form-reference.invalid", "/start", assets,
                                           {"regular": a.font_regular, "bold": a.font_bold}, tmp)
                if svg is not None:
                    source, target = tmp/"frame.svg", tmp/"frame.png"
                    source.write_text(svg)
                    code, _, _ = replay.proc(["/usr/bin/inkscape", str(source), "--batch-process", "--export-area-page",
                                               "--export-type=png", "--export-width=420", "--export-height=260",
                                               f"--export-filename={target}"], tmp, timeout=15)
                    assert code == 0 and target.is_file()
                    data = target.read_bytes()
                    native = replay.rgb(data)
                    painted = rings(native)
                    proof.update(ink=pixels(native), border_pixels=len(painted), border_mask_exact=painted == reference,
                                 different_pixels=sum(any(rgb) for rgb in ImageChops.difference(native, chromium).getdata()),
                                 png_sha256=sha(data))
                    if a.require_matched and engine == "candidate":
                        assert painted == reference, proof
                        assert proof["ink"]["input_interior"]["pixels"] == 0, proof
                        for region in ("label", "submit_label"):
                            got = proof["ink"][region]
                            expected = out["chromium_ink"][region]
                            assert got["pixels"] > 40 and all(abs(l-r) <= 2 for l,r in zip(got["bounds"], expected["bounds"], strict=True)), (profile, region, got, expected)
                    if engine == "candidate":
                        a.output.with_name(profile + "-zig.png").write_bytes(data)
                elif a.require_matched and engine == "candidate":
                    raise ValueError(proof)
                out["cases"][f"{profile}_{engine}"] = proof
                print(profile, engine, proof, flush=True)
    with a.output.open("x", encoding="utf-8") as f:
        json.dump(out, f, sort_keys=True, indent=2)
        f.write("\n")


if __name__ == "__main__":
    main()
