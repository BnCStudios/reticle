"""Compare pinned stock shaped advances with Chromium CSS Range geometry."""
import argparse
import hashlib
import itertools
import json
from pathlib import Path
import re
import shutil
import subprocess
import tempfile

from playwright.sync_api import sync_playwright

CHROME = "b47c4d3973e01c41a2cd72b36e44c9140c364fa44739e6cc59faea3c3e769614"
FACES = (
    ("Inter", 400, 80, "inter_regular"),
    ("Inter", 600, 180, "inter_bold"),
    ("DejaVu Sans Mono", 500, 100, "mono_regular"),
    ("DejaVu Sans Mono", 700, 200, "mono_bold"),
)
WORDS = ("Installation", "Get started with Tailwind CSS", "Woven words", "AVATAR",
         "Open file", "Type 204", "Tailwind", "Visual", "Fast", "Guides")
TAGS = {"Inter": ("cv02", "cv03", "cv04", "cv11"), "DejaVu Sans Mono": ("ss02", "zero")}
PROBE = """
const std = @import("std");
const stock = @import("src/stock_font_fallback.zig");
const Case = struct { none: bool, face: stock.Id, px: u16, spacing: f64, text: []const u8, features: []const [4]u8 };
const cases = [_]Case{
@CASES@
};
test "stock tracking range probe" {
    const face = try stock.StockFaces.init(.{
        @embedFile("face0.ttf"), @embedFile("face1.ttf"),
        @embedFile("face2.ttf"), @embedFile("face3.ttf"),
    });
    for (cases, 0..) |item, index| {
        var slots: [stock.limit]stock.Slot = undefined;
        var substitutions: [stock.limit]u16 = undefined;
        const attempt = if (item.none)
            face.positionMonoWithoutLigatures(item.face, item.px, item.text, item.features, slots[0..item.text.len])
        else
            face.positionWithTracking(item.face, item.px, item.text, item.features,
                item.spacing, slots[0..item.text.len], substitutions[0..item.text.len]);
        const found = attempt catch |err| {
            std.debug.print("hold {d} {s}\\n", .{ index, @errorName(err) });
            continue;
        };
        std.debug.print("run {d}", .{index});
        for (slots[1..item.text.len]) |slot|
            std.debug.print(" {d}", .{(slot.draw_pen_65536 + 1023) / 1024});
        std.debug.print(" {d}\\n", .{found});
    }
}
"""
RANGES = """cases => cases.map(([family, weight, , , px, spacing, text, features, none]) => {
    const span = document.createElement('span');
    span.style.cssText = 'position:absolute;left:0;top:0;width:max-content;white-space:nowrap';
    span.style.fontFamily = '"' + family + '"';
    span.style.fontWeight = weight;
    span.style.fontSize = px + 'px';
    span.style.letterSpacing = spacing + 'px';
    span.style.fontFeatureSettings = features.map(tag => '"' + tag + '"').join(', ');
    if (none) span.style.fontVariantLigatures = 'none';
    span.textContent = text;
    document.body.append(span);
    const widths = [], range = document.createRange();
    for (let i = 1; i <= text.length; i++) {
        range.setStart(span.firstChild, 0);
        range.setEnd(span.firstChild, i);
        widths.push(range.getBoundingClientRect().width * 64);
    }
    span.remove();
    return widths;
})"""


def same_fonts(paths):
    for (family, _, weight, _), expected in zip(FACES, paths, strict=True):
        resolved = subprocess.run(["fc-match", "-f", "%{file}", f"{family}:weight={weight}"],
                                  check=True, capture_output=True, text=True, timeout=10).stdout
        if Path(resolved).read_bytes() != expected.read_bytes():
            raise ValueError(f"host fontconfig does not select the pinned {family} face")


def chrome_widths(binary, cases):
    if hashlib.sha256(binary.read_bytes()).hexdigest() != CHROME:
        raise ValueError("wrong Chromium revision")
    with sync_playwright() as pw:
        with pw.chromium.launch(executable_path=str(binary), chromium_sandbox=True) as browser:
            page = browser.new_page(offline=True, service_workers="block",
                                    viewport={"width": 1280, "height": 800})
            page.route("**/*", lambda route: route.abort())
            return page.evaluate(RANGES, cases)


def native_widths(zig, fonts, cases, work):
    records = []
    for _, _, _, face, px, spacing, word, features, none in cases:
        tags = ",".join(json.dumps(tag) + ".*" for tag in features)
        records.append(f".{{.none={str(none).lower()},.face=.{face},.px={px},.spacing={spacing},"
                       f".text={json.dumps(word)},.features=&.{{{tags}}}}},")
    with tempfile.TemporaryDirectory(dir=work) as tmp:
        out = Path(tmp)
        shutil.copytree(Path(__file__).resolve().parents[1] / "src", out / "src")
        for i, font in enumerate(fonts):
            if not (0 < font.stat().st_size <= 1_048_576):
                raise ValueError("bad font size")
            shutil.copyfile(font, out / f"face{i}.ttf")
        (out / "probe.zig").write_text(PROBE.replace("@CASES@", "\n".join(records)))
        result = subprocess.run([zig, "test", "-O", "ReleaseSafe", "-fstrip", "-fno-llvm", "-fno-lld",
                                 "--test-filter", "stock tracking range probe", "--cache-dir", "cache",
                                 "probe.zig"], cwd=out, capture_output=True, check=True, text=True, timeout=45)
    runs = {int(i): list(map(int, v.split())) for i, v in re.findall(r"run (\d+) ([0-9 ]+)", result.stderr)}
    held = {int(i): v for i, v in re.findall(r"hold (\d+) (\w+)", result.stderr)}
    return runs, held


def main():
    p = argparse.ArgumentParser(description=__doc__)
    p.add_argument("--zig", required=True, type=Path)
    p.add_argument("--chromium", required=True, type=Path)
    p.add_argument("--fonts", required=True, nargs=4, type=Path)
    p.add_argument("--work", required=True, type=Path)
    a = p.parse_args()
    a.work.mkdir(parents=True, exist_ok=True)
    same_fonts(a.fonts)
    cases = [(*face, px, spacing, word, TAGS[face[0]], False) for face, px, spacing, word in
             itertools.product(FACES, (12, 14, 18, 30), (-.75, -.45, 0, .25, 1.2), WORDS)]
    expected = {i for i, (_, _, _, _, _, spacing, word, _, _) in enumerate(cases)
                if spacing == 0 or (word.isascii() and word.isalpha())}
    # Each pseudo and authored run has its own rounding boundary. Cover
    # printable neutral fragments, mixed punctuation and real code text.
    code = ("tailwindcss", "@tailwindcss/vite", "@import", "npm run dev", "package.json",
            "<head>", "ffi", "a0a", "a==>b", "0/0", *map(chr, range(33, 127)))
    mono = FACES[2]
    for px, text in itertools.product((8, 12, 14, 18, 30, 96), code):
        expected.add(len(cases))
        cases.append((*mono, px, 0, text, TAGS[mono[0]], True))
    for face, enabled in ((FACES[0], TAGS[mono[0]]), (FACES[3], TAGS[mono[0]]),
                          (mono, ("ss02",)), (mono, ("zero",)), (mono, ("ss02", "zero", "cv02"))):
        cases.append((*face, 14, 0, "ffi0", enabled, True))
    reference = chrome_widths(a.chromium.resolve(), cases)
    runs, held = native_widths(a.zig.resolve(), a.fonts, cases, a.work)
    if set(runs) != expected or set(held) != set(range(len(cases))) - expected:
        raise AssertionError("unexpected stock-run admission")
    if set(held.values()) != {"UnsupportedStockFontRun"}:
        raise AssertionError("wrong reason for held runs")
    different = [i for i, value in runs.items() if value != reference[i]]
    if different:
        raise AssertionError([(cases[i], runs[i], reference[i]) for i in different[:4]])
    print(f"{len(runs)} admitted runs, {sum(map(len, runs.values()))} exact Chrome widths, "
          f"{len(held)} bounded refusals")


if __name__ == "__main__":
    main()
