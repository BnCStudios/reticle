//! Authored closed-document + one linked stylesheet; no input dispatch.
const std = @import("std");

const page = "<!doctype html><html><head><link rel=stylesheet href=/fixture.css></head><body>" ++
    "<div class=subject></div><div class=marker></div></body></html>";
const Fixture = struct {
    // The earlier closed authored bytes remain an intentional negative for
    // the pre-existing linked container measurement precondition.
    const base = "html,body{margin:0}.subject{display:block;width:32px;height:20px;background-color:#f22}" ++
        ".marker{display:block;width:72px;height:24px;background-color:#264}";
    const responses = [_][]const u8{
        base,
        base ++ ".subject{scrollbar-width:none}",
        base ++ ".subject{scrollbar-width:none;display:none}",
        base ++ ".subject{overflow:hidden}",
        base ++ ".subject{overflow:hidden;scrollbar-width:none}",
        base ++ "body{scrollbar-width:none}",
        base ++ ".subject{scrollbar-width:none}.subject::-webkit-scrollbar{width:19px}",
        base ++ ".subject{scrollbar-width:thin}",
    };
    // A separate authored paired positive fixture actually generates a
    // measured ordinary query container and an independently active button.
    // Neither the old document/stylesheet bytes nor their preexisting hold
    // are changed to bypass the measured-container contract.
    const measured_page = "<!doctype html><html><head><link rel=stylesheet href=/fixture.css></head><body>" ++
        "<div class=subject></div><div class=marker><button class=calibration type=button></button></div></body></html>";
    const calibration = ".marker{container-type:inline-size}" ++
        ".calibration{display:block;appearance:none;box-sizing:border-box;border:none;padding:0;margin:0;" ++
        "width:24px;height:20px;background:#b31}" ++
        "@container (width >= 70px){.calibration{background:lime;width:40px}}";
    const measured = block: {
        var pairs: [responses.len][]const u8 = undefined;
        for (responses, 0..) |original, i| pairs[i] = original ++ calibration;
        break :block pairs;
    };
    const Input = struct { html: []const u8, css: []const u8 };
    fn load(raw: *anyopaque, key: []const u8, room: usize) anyerror![]const u8 {
        const input: *const Input = @ptrCast(@alignCast(raw));
        if (!std.mem.eql(u8, key, "/fixture.css")) return error.UnlistedFixture;
        if (input.css.len > room) return error.StylesheetLimit;
        return input.css;
    }
    fn prepare(raw: *anyopaque, html: []const u8, sheets: []const []const u8) bool {
        const input: *const Input = @ptrCast(@alignCast(raw));
        return std.mem.eql(u8, html, input.html) and sheets.len == 1 and std.mem.eql(u8, sheets[0], input.css);
    }
    fn enroll(_: *anyopaque, _: []const u8) bool {
        return false;
    }
    fn complete(_: *anyopaque) bool {
        return true;
    }
};

fn require(ok: bool) !void {
    if (!ok) return error.AuthoredScrollbarWitnessChanged;
}

fn verifyError(actual: anyerror!void, expected: anyerror) !void {
    if (actual) |_| return error.AuthoredScrollbarUnexpectedFrame else |seen| {
        if (seen != expected) return seen;
    }
}

fn keep(expected: anytype, actual: anytype) !void {
    try require(std.meta.eql(expected.result, actual.result));
    try require(std.meta.eql(expected.body_geometry, actual.body_geometry));
    const before = expected.boxes[0..expected.result.boxes_written];
    const after = actual.boxes[0..actual.result.boxes_written];
    for (before, after) |a, b| {
        try require(std.meta.eql(a.geometry, b.geometry));
        try require(a.source_node == b.source_node and a.control == b.control and a.disabled == b.disabled);
        try require(std.meta.eql(a.background_color, b.background_color) and
            std.meta.eql(a.color, b.color) and a.hidden_box_paint == b.hidden_box_paint);
    }
    for (expected.lines[0..expected.result.lines_written], actual.lines[0..actual.result.lines_written]) |a, b|
        try require(std.meta.eql(a, b));
    try require(expected.hit(2, 2) == actual.hit(2, 2));
    // x=30 cannot hit the 24px base width. It has a real action only
    // after the independent measured query sets the button width to 40px.
    const old_action = expected.hit(30, 24) orelse return error.ExpectedMeasuredAction;
    try require(actual.hit(30, 24) == old_action);
    try require(expected.hit(40, 24) == null and actual.hit(40, 24) == null);
}

fn preferences(comptime intake: type, input: *Fixture.Input) intake.Preferences {
    return .{
        .scroll_behavior = .static_fixed_offset,
        .initial_pointer_outside = true,
        .initial_focus = .fresh_scripts_off,
        .fragmentless_initial_snapshot = true,
        .body_geometry = .standards_block_fixture,
        .reference_runtime = .chromium_158_linux_headless_stock,
        .capture_sheet_budget = true,
        .linked_container_generation = 1,
        .capture_faces = .{ .ctx = input, .prepare = Fixture.prepare, .enroll = Fixture.enroll, .complete = Fixture.complete },
    };
}

fn measured(receipt: anytype) !void {
    const calibration = receipt.container_frame orelse return error.ExpectedMeasuredContainer;
    try require(calibration.owner != 0 and calibration.applied == 1);
    try require(calibration.used_inline_px64 == 72 * 64);
}

fn kind(receipt: anytype) !@TypeOf(receipt.proved_scrollbar_none.?.first.?.kind) {
    const proof = receipt.proved_scrollbar_none orelse return error.ExpectedUsedScrollbarOwner;
    try require(proof.matched == 1);
    const owner = proof.first orelse return error.ExpectedUsedScrollbarOwner;
    return owner.kind;
}

fn checkpoint(trace: ?*std.Io.Writer, line: []const u8) !void {
    const w = trace orelse return;
    try w.writeAll(line);
    try w.flush();
}

/// No-metrics execution is a real independently constrained authority.
/// Both held BFC wires and the two formerly failed fixture grammars stay
/// exactly as authored. No fabricated non-null font provider is used.
pub fn run(comptime intake: type, options: anytype) !void {
    try runNoProvider(intake, options, std.testing.allocator, null);
}

pub fn runNoProvider(comptime intake: type, options: anytype, a: std.mem.Allocator, trace: ?*std.Io.Writer) !void {
    const old = try a.create(intake.Frame);
    defer a.destroy(old);
    old.* = .{};
    const candidate = try a.create(intake.Frame);
    defer a.destroy(candidate);
    candidate.* = .{};
    var input: Fixture.Input = .{ .html = page, .css = Fixture.responses[0] };
    const loader: intake.StylesheetLoader = .{ .ctx = &input, .load = Fixture.load };
    const prefs = preferences(intake, &input);
    var receipt: intake.Certification = .{};
    try checkpoint(trace, "old-unmeasured: start\n");
    try verifyError(intake.buildWithPreferences(a, page, options, prefs, loader, &receipt, old), error.UnprovenContainerFrame);
    try require(receipt.proved_scrollbar_none == null);
    try checkpoint(trace, "old-unmeasured: UnprovenContainerFrame\n");

    input = .{ .html = Fixture.measured_page, .css = Fixture.measured[0] };
    receipt = .{};
    try checkpoint(trace, "old-20px-measured: start\n");
    try intake.buildWithPreferences(a, input.html, options, prefs, loader, &receipt, old);
    try measured(receipt);
    try require(receipt.proved_scrollbar_none == null and old.hit(30, 24) != null and old.hit(40, 24) == null);
    try checkpoint(trace, "old-20px-measured: 72px query owner and live x=30 hit\n");
    input.css = Fixture.measured[1];
    receipt = .{};
    try intake.buildWithPreferences(a, input.html, options, prefs, loader, &receipt, candidate);
    try measured(receipt);
    try keep(old, candidate);
    try require(try kind(receipt) == .non_scrollbox);
    try checkpoint(trace, "non-scrollbox-none: used geometry/paint/hit parity\n");
    input.css = Fixture.measured[2];
    receipt = .{};
    try intake.buildWithPreferences(a, input.html, options, prefs, loader, &receipt, candidate);
    try measured(receipt);
    try require(try kind(receipt) == .display_suppressed);
    try require(old.hit(30, 24) == candidate.hit(30, 4) and candidate.hit(30, 20) == null);
    try checkpoint(trace, "display-none-none: absent subject, same action at new used y\n");

    // Close explicit legacy guards. Both old no-font hidden-BFC cases were
    // genuine requests for formatting ownership, not a cue to infer no UI.
    input.css = Fixture.measured[1];
    receipt = .{};
    try intake.buildWithPreferences(a, input.html, options, prefs, loader, &receipt, candidate);
    try keep(old, candidate);
    for ([_]struct { usize, anyerror }{
        .{ 3, error.UnsupportedFloatScope },
        .{ 4, error.UnsupportedFloatScope },
        .{ 5, error.UnprovedScrollbarWidthOwner },
        .{ 6, error.UncertifiedStylesheet },
        .{ 7, error.UncertifiedStylesheet },
    }) |item| {
        input.css = Fixture.measured[item[0]];
        receipt = .{};
        if (trace) |w| {
            try w.print("untrusted/authored case {d}: start\n", .{item[0]});
            try w.flush();
        }
        try verifyError(intake.buildWithPreferences(a, input.html, options, prefs, loader, &receipt, candidate), item[1]);
        try keep(old, candidate);
        const retained = candidate.retained_scrollbar_none orelse return error.ExpectedUsedScrollbarOwner;
        const inherited_owner = retained.first orelse return error.ExpectedUsedScrollbarOwner;
        try require(receipt.proved_scrollbar_none == null and inherited_owner.kind == .non_scrollbox);
        if (trace) |w| {
            try w.print("untrusted/authored case {d}: {s}; earlier frame unchanged\n", .{ item[0], @errorName(item[1]) });
            try w.flush();
        }
    }
}

pub const TrustedScene = struct {
    // A distinct authored page genuinely consumes a registered real font.
    // The hidden BFC stays empty, as ordinary hidden-BFC publication does
    // not grant arbitrary child or clipped label shaping.
    pub const html = "<!doctype html><html><head><link rel=stylesheet href=/fixture.css></head><body>" ++
        "<div class=subject></div><div class=marker><button class=calibration type=button>A</button></div></body></html>";
    const font = "font-family:\"Noto Sans\";font-size:16px;font-weight:400;line-height:24px;";
    pub const baseline = Fixture.base ++
        "html,body{" ++ font ++ "}.subject{overflow:hidden}.marker{container-type:inline-size;height:28px}" ++
        ".calibration{display:block;appearance:none;box-sizing:border-box;border:none;padding:0;margin:0;" ++
        font ++ "width:24px;height:24px;background:#b31}" ++
        "@container (width >= 70px){.calibration{background:lime;width:40px}}";
    pub const none = baseline ++ ".subject{scrollbar-width:none}";
};

/// R3 exercised these exact original bytes. Its genuine labeled author-painted
/// button is outside the existing empty measured-control authority. Keep the
/// known refusal, rather than modifying that original render contract.
pub fn runKnownTrustedAppearanceHold(comptime intake: type, options: anytype, a: std.mem.Allocator, provider: intake.TextMetricsProvider, trace: *std.Io.Writer) !void {
    const frame = try a.create(intake.Frame);
    defer a.destroy(frame);
    frame.* = .{};
    var input: Fixture.Input = .{ .html = TrustedScene.html, .css = TrustedScene.baseline };
    const loader: intake.StylesheetLoader = .{ .ctx = &input, .load = Fixture.load };
    var prefs = preferences(intake, &input);
    prefs.text_metrics = provider;
    var receipt: intake.Certification = .{};
    try checkpoint(trace, "trusted-original-appearance: start\n");
    try verifyError(intake.buildWithPreferences(a, input.html, options, prefs, loader, &receipt, frame), error.UnsupportedAuthorAppearanceScope);
    try require(frame.result.boxes_written == 0 and frame.result.lines_written == 0 and receipt.proved_scrollbar_none == null);
    try checkpoint(trace, "trusted-original-appearance: UnsupportedAuthorAppearanceScope; no frame\n");
}

pub const SplitScene = struct {
    // The scoped hidden BFC is genuinely empty. Its text/child clipping is
    // a separate existing production boundary, not a scrollbar feature.
    // Measure an ordinary sibling glyph and an independent empty query
    // button using existing owners instead of copying an unproved label.
    pub const html = "<!doctype html><html><head><link rel=stylesheet href=/fixture.css></head><body>" ++
        "<div class=subject></div><div class=marker><button class=calibration type=button></button></div>" ++
        "<p class=glyph>A</p></body></html>";
    pub const baseline = Fixture.base ++
        "html,body{" ++ TrustedScene.font ++ "}.subject{overflow:hidden}.marker{container-type:inline-size;height:28px}" ++
        ".calibration{display:block;appearance:none;box-sizing:border-box;border:none;padding:0;margin:0;" ++
        TrustedScene.font ++ "width:24px;height:24px;background:#b31}" ++
        ".glyph{display:block;width:72px;height:24px;margin:0;padding:0;border:none;" ++
        TrustedScene.font ++ "color:#123;background-color:#ddd;text-align:left}" ++
        "@container (width >= 70px){.calibration{background:lime;width:40px}}";
    pub const none = baseline ++ ".subject{scrollbar-width:none}";
};

fn splitGlyph(frame: anytype, face_id: u32, advance64: u32) !u32 {
    const action = frame.hit(30, 24) orelse return error.ExpectedMeasuredAction;
    try require(frame.hit(40, 24) == null);
    var glyph_node: ?u32 = null;
    for (frame.boxes[0..frame.result.boxes_written]) |box| {
        const content = frame.label(box.geometry.id) orelse continue;
        if (!std.mem.eql(u8, content, "A")) continue;
        try require(glyph_node == null and box.geometry.id == box.source_node and box.geometry.id != action and !box.control);
        const rect = box.geometry.rect;
        try require(rect.x == 0 and rect.y == 48 and rect.width == 72 and rect.height == 24 and frame.hit(rect.x + 3, rect.y + 5) == null);
        glyph_node = box.geometry.id;
    }
    const node = glyph_node orelse return error.ExpectedRealSiblingLabel;
    var rows: usize = 0;
    for (frame.lines[0..frame.result.lines_written]) |line| if (line.node_id == node) {
        const font = line.font orelse return error.ExpectedLiveTrustedFont;
        try require(font.face_id == face_id and font.font_px == 16 and font.advance_64 == advance64 and
            font.line_height_64 == 24 * 64 and line.byte_start == 0 and line.byte_end == 1 and line.rect.width > 0);
        rows += 1;
    };
    try require(rows == 1);
    return node;
}

/// Separate real trusted glyph, owned empty BFC, and live empty measured
/// control. Never impart its sibling's focus/hit to the glyph or BFC.
pub fn runTrustedSplitHiddenBfc(comptime intake: type, options: anytype, a: std.mem.Allocator, provider: intake.TextMetricsProvider, face_id: u32, advance64: u32, trace: *std.Io.Writer) !void {
    const control = try a.create(intake.Frame);
    defer a.destroy(control);
    control.* = .{};
    const got = try a.create(intake.Frame);
    defer a.destroy(got);
    got.* = .{};
    var input: Fixture.Input = .{ .html = SplitScene.html, .css = SplitScene.baseline };
    const loader: intake.StylesheetLoader = .{ .ctx = &input, .load = Fixture.load };
    const no_provider = preferences(intake, &input);
    var prefs = no_provider;
    prefs.text_metrics = provider;
    var split_options = options;
    split_options.height = 96; // the full document and visible 24px sibling line
    var receipt: intake.Certification = .{};
    try checkpoint(trace, "trusted-split-hidden-bfc: baseline start\n");
    try intake.buildWithPreferences(a, input.html, split_options, prefs, loader, &receipt, control);
    try measured(receipt);
    try require(receipt.proved_scrollbar_none == null);
    const real_glyph = try splitGlyph(control, face_id, advance64);
    try checkpoint(trace, "trusted-split-hidden-bfc: measured control, separate owned real glyph, and native hit verified\n");

    input.css = SplitScene.none;
    receipt = .{};
    try intake.buildWithPreferences(a, input.html, split_options, prefs, loader, &receipt, got);
    try measured(receipt);
    try keep(control, got);
    try require(try splitGlyph(got, face_id, advance64) == real_glyph);
    try require(try kind(receipt) == .hidden_bfc);
    const owner = receipt.proved_scrollbar_none.?.first.?;
    try require(owner.axes.x == .hidden and owner.axes.y == .hidden and owner.subject != real_glyph and
        owner.subject != got.hit(30, 24).? and owner.subject_open < input.html.len and
        std.mem.startsWith(u8, input.html[owner.subject_open..], "<div class=subject>"));
    try checkpoint(trace, "trusted-split-hidden-bfc: identical geometry/glyph/hit, separate hidden/hidden owner\n");

    // Same positive input without calibrated metrics must not treat the
    // host as an unclipped box or erase the last successful frame.
    receipt = .{};
    try verifyError(intake.buildWithPreferences(a, input.html, split_options, no_provider, loader, &receipt, got), error.UnsupportedFloatScope);
    try keep(control, got);
    try require(try splitGlyph(got, face_id, advance64) == real_glyph and receipt.proved_scrollbar_none == null);
    const kept = got.retained_scrollbar_none orelse return error.ExpectedUsedScrollbarOwner;
    try require(std.meta.eql(kept.first.?, owner));
    try checkpoint(trace, "trusted-split-hidden-bfc: same input without metrics held; verified frame retained\n");
}
