//! Diagnostic driver for the production native intake entry. No HTTP,
//! navigation, scripted DOM, privilege change or input dispatch.
const std = @import("std");
const intake = @import("intake");
const layout = @import("layout");
const cascade = @import("cascade");
const backend = @import("trusted_text");
const cases = @import("scrollbar_cases");

const font_regular = "/usr/share/fonts/truetype/noto/NotoSans-Regular.ttf";
const digest = "89c3c497f618fdaa0b2d1e98fef93582f28c71debd2c4a8cdf41f190ced2909d";

pub fn main(init: std.process.Init) !void {
    const raw = try std.Io.Dir.cwd().readFileAlloc(init.io, font_regular, init.gpa, .limited(524288));
    defer init.gpa.free(raw);
    var d: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(raw, &d, .{});
    if (raw.len != 512672 or !std.mem.eql(u8, &std.fmt.bytesToHex(d, .lower), digest))
        return error.UncertifiedAuthoredNoto;
    // Same ordinary host backend and exact installed calibrated face as
    // existing local ordinary fixture proofs, parsed rather than simulated.
    const fonts = try backend.FontSet.init(raw, null);
    const provider = fonts.provider();
    const family = (try cascade.FontFamily.parse("\"Noto Sans\"")).stack;
    const glyph = provider.resolve(provider.ctx, .{ .family = family, .font_px = 16, .weight = 400, .text = "A" }) orelse
        return error.UnprovedRealAuthoredGlyph;
    const advance = glyph.advances_64['A' - ' '];
    // Noto pinned head/hhea/hmtx: units/em 1000, ascent/descent
    // 1069/-293, gap 0, nominal A advance 639 font units.
    if (glyph.face_id != 1 or glyph.ascent_64 != 1095 or glyph.descent_64 != 300 or
        glyph.normal_line_height != 22 or advance != 654 or !glyph.ordinary_cell_ink)
        return error.UnprovedCalibratedNotoMetrics;
    var buf: [1024]u8 = undefined;
    var stdout = std.Io.File.stdout().writerStreaming(init.io, &buf);
    const out = &stdout.interface;
    const opt: layout.Options = .{ .width = 128, .height = 64, .outer = 0, .padding = 0, .gap = 0 };
    try cases.runNoProvider(intake, opt, init.gpa, out);
    try out.print("Noto Sans: exact {s}, A advance 654/64, ascent 1095/64, descent 300/64\n", .{digest});
    try out.flush();
    try cases.runKnownTrustedAppearanceHold(intake, opt, init.gpa, provider, out);
    try cases.runTrustedSplitHiddenBfc(intake, opt, init.gpa, provider, glyph.face_id, advance, out);
}
