const std = @import("std");
const recovered_html = @import("browser_tree");
const dom = @import("dom");
const cascade = @import("cascade");
const intake = @import("intake");
const layout = @import("layout");

// The caller has already loaded and content-pinned this single local
// resource. The recovered document can select only this web URL, not a host
// path, redirect, or general stylesheet loader.
fn isPinnedAhem(row: recovered_html.DomRow) bool {
    if (row.kind != .element or row.origin != .authored or row.start_tag == null or
        !std.mem.eql(u8, row.value, "link")) return false;
    var href = false;
    var rel = false;
    for (row.attributes) |attr| {
        if (attr.namespace != null) return false;
        if (std.mem.eql(u8, attr.name, "href")) {
            href = std.mem.eql(u8, attr.value, "/fonts/ahem.css");
        } else if (std.mem.eql(u8, attr.name, "rel")) {
            rel = std.ascii.eqlIgnoreCase(attr.value, "stylesheet");
        } else if (std.mem.eql(u8, attr.name, "type")) {
            if (!std.ascii.eqlIgnoreCase(attr.value, "text/css")) return false;
        } else if (std.mem.eql(u8, attr.name, "media")) {
            if (!std.ascii.eqlIgnoreCase(attr.value, "all") and
                !std.ascii.eqlIgnoreCase(attr.value, "screen")) return false;
        } else return false;
    }
    return href and rel;
}

fn isCapturedStylesheet(row: recovered_html.DomRow) bool {
    if (row.kind != .element or row.origin != .authored or row.start_tag == null or
        !std.mem.eql(u8, row.value, "link")) return false;
    var href = false;
    var rel = false;
    for (row.attributes) |attr| {
        if (attr.namespace != null) return false;
        if (std.mem.eql(u8, attr.name, "href")) {
            href = attr.value.len > 0;
        } else if (std.mem.eql(u8, attr.name, "rel")) {
            rel = std.ascii.eqlIgnoreCase(dom.trim(attr.value), "stylesheet");
        } else if (std.mem.eql(u8, attr.name, "type")) {
            if (!std.ascii.eqlIgnoreCase(dom.trim(attr.value), "text/css")) return false;
        } else if (!std.mem.eql(u8, attr.name, "media") and !std.mem.eql(u8, attr.name, "integrity")) return false;
    }
    return href and rel;
}

/// Passive sheet omission is valid only for authored links in the actual
/// HTML head. Do not extend the existing app/stream/navigation authority.
fn isInactiveHeadStylesheet(rows: []const recovered_html.DomRow, index: usize) bool {
    const row = rows[index];
    const head_index = row.parent orelse return false;
    if (head_index >= index or row.kind != .element or row.origin != .authored or row.start_tag == null or
        !std.mem.eql(u8, row.value, "link")) return false;
    const head = rows[head_index];
    if (head.parent == null or head.parent.? != 0 or rows[0].kind != .element or
        !std.mem.eql(u8, rows[0].value, "html") or head.kind != .element or
        !std.mem.eql(u8, head.value, "head")) return false;
    const html_namespace = "http://www.w3.org/1999/xhtml";
    for ([_]recovered_html.DomRow{ rows[0], head, row }) |node|
        if (!std.mem.eql(u8, node.namespace orelse return false, html_namespace)) return false;

    var href: ?[]const u8 = null;
    var rel: ?[]const u8 = null;
    var kind: ?[]const u8 = null;
    var disabled = false;
    for (row.attributes) |attr| {
        if (attr.namespace != null) return false;
        if (std.mem.eql(u8, attr.name, "href")) href = attr.value
        else if (std.mem.eql(u8, attr.name, "rel")) rel = attr.value
        else if (std.mem.eql(u8, attr.name, "type")) kind = attr.value
        else if (std.mem.eql(u8, attr.name, "disabled")) disabled = true
        else if (!std.mem.eql(u8, attr.name, "media") and !std.mem.eql(u8, attr.name, "integrity") and
            !std.mem.eql(u8, attr.name, "id") and !std.mem.eql(u8, attr.name, "class")) return false;
    }
    return intake.recoveredInactiveStylesheet(rel, href, disabled, kind);
}

pub fn prepare(allocator: std.mem.Allocator, source: []const u8, options: layout.Options, prefs: intake.Preferences, receipt: *intake.Certification, page: *intake.Frame) !void {
    return prepareWithCapture(allocator, source, options, prefs, null, receipt, page);
}

pub fn prepareWithCapture(allocator: std.mem.Allocator, source: []const u8, options: layout.Options, prefs: intake.Preferences, capture: ?intake.StylesheetLoader, receipt: *intake.Certification, page: *intake.Frame) !void {
    if (prefs.recovered_parser_live_dom) return error.InvalidStageTree;
    // Conservative byte prefilter also sees dropped or inert tokens.
    // The only external authority is an explicit same-origin CSS capture.
    for ([_][]const u8{ "<script", "<noscript", "<template", "<iframe", "<object", "<embed", "<frameset", "<base" }) |deny| {
        if (std.ascii.findIgnoreCase(source, deny) != null) return error.UnsupportedRecoveredDocumentScope;
    }
    if (std.mem.indexOfScalar(u8, source, 0) != null) return error.UnsupportedRecoveredDocumentScope;
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const parsed = try recovered_html.parseDomWithMode(a, source, .{ .bytes = intake.max_input, .nodes = intake.max_snapshot_nodes, .depth = 64 });
    return prepareProjection(allocator, a, source, parsed, options, prefs, capture, receipt, page);
}

/// Executes only the explicitly selected, local classic-inline parser host.
/// No remote/captured/staged stylesheet authority is reachable from here.
pub fn prepareLive(allocator: std.mem.Allocator, source: []const u8, options: layout.Options, prefs: intake.Preferences, receipt: *intake.Certification, page: *intake.Frame, executor: recovered_html.ParserTreeExecutor) !void {
    if (!prefs.recovered_static_html or !prefs.recovered_parser_live_dom) return error.InvalidStageTree;
    try validateLiveSource(source);
    var arena: std.heap.ArenaAllocator = .init(allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const live = try recovered_html.parseLiveDom(a, source, .{ .bytes = max_live_bytes, .nodes = 4096, .depth = 64 }, executor);
    if (live.scripts_executed != 1) return error.UnsupportedParserLiveScriptCount;
    return prepareProjection(allocator, a, source, live.document, options, prefs, null, receipt, page);
}

pub const max_live_bytes = 64 * 1024;

fn validateLiveSource(source: []const u8) !void {
    if (source.len > max_live_bytes) return error.InputTooLarge;
    if (std.mem.indexOfScalar(u8, source, 0) != null) return error.UnsupportedRecoveredDocumentScope;
    // Conservative input policy also sees detached elements and discarded
    // tokens. Unlike the static branch, one admitted classic script may run.
    for ([_][]const u8{
        "<noscript", "<template", "<iframe",   "<frame",  "<object", "<embed",  "<base",  "<link",
        "<meta",     "<img",      "<picture",  "<source", "<audio",  "<video",  "<track", "<input",
        "<button",   "<select",   "<textarea", "<form",   "<dialog", "<canvas", "<svg",   "<math",
    }) |deny| {
        if (std.ascii.findIgnoreCase(source, deny) != null) return error.UnsupportedRecoveredDocumentScope;
    }
}

fn prepareProjection(allocator: std.mem.Allocator, a: std.mem.Allocator, source: []const u8, parsed: recovered_html.DomProjection, options: layout.Options, prefs: intake.Preferences, capture: ?intake.StylesheetLoader, receipt: *intake.Certification, page: *intake.Frame) !void {
    if (parsed.mode != .standards) {
        receipt.blocked = .{ .rule = .{ .index = 0, .offset = 0 }, .reason = "StandardsDoctypeRequired" };
        return error.UncertifiedStylesheet;
    }
    const nodes = try a.alloc(dom.Node, parsed.rows.len);
    const attrs = try a.alloc(intake.TreeAttrs, parsed.rows.len);
    var loaded_stock_link = false;
    for (parsed.rows, 0..) |row, i| {
        if (row.namespace) |ns| if (!std.mem.eql(u8, ns, "http://www.w3.org/1999/xhtml")) return error.UnsupportedRecoveredNamespace;
        const stock_sheet = prefs.pinned_ahem != null and isPinnedAhem(row);
        const captured_sheet = capture != null and isCapturedStylesheet(row);
        const inactive_sheet = !prefs.recovered_parser_live_dom and isInactiveHeadStylesheet(parsed.rows, i);
        if (stock_sheet) {
            if (loaded_stock_link) return error.UnsupportedRecoveredExternalResource;
            loaded_stock_link = true;
        }
        const props = try a.alloc(cascade.Attribute, row.attributes.len);
        for (row.attributes, props) |attr, *prop| {
            if (prefs.recovered_parser_live_dom and (std.ascii.eqlIgnoreCase(attr.name, "hidden") or
                std.ascii.eqlIgnoreCase(attr.name, "contenteditable") or std.ascii.eqlIgnoreCase(attr.name, "tabindex") or
                std.ascii.eqlIgnoreCase(attr.name, "autofocus"))) return error.UnsupportedParserLiveAttribute;
            if (attr.namespace != null or std.ascii.startsWithIgnoreCase(attr.name, "on") or
                std.ascii.eqlIgnoreCase(attr.name, "src") or std.ascii.eqlIgnoreCase(attr.name, "srcset") or
                std.ascii.eqlIgnoreCase(attr.name, "srcdoc") or
                (std.ascii.eqlIgnoreCase(attr.name, "href") and !std.mem.eql(u8, row.value, "link")))
                return error.UnsupportedRecoveredExternalResource;
            if (!stock_sheet and !captured_sheet and !inactive_sheet and
                std.mem.eql(u8, row.value, "link") and std.mem.eql(u8, attr.name, "rel")) {
                var tokens = std.mem.tokenizeAny(u8, attr.value, " \t\r\n\x0c");
                while (tokens.next()) |token| {
                    var allowed = false;
                    for ([_][]const u8{ "help", "author", "reviewer", "match", "mismatch", "bookmark" }) |rel|
                        allowed = allowed or std.ascii.eqlIgnoreCase(token, rel);
                    if (!allowed) return error.UnsupportedRecoveredExternalResource;
                }
            }
            if (std.mem.eql(u8, row.value, "meta") and std.mem.eql(u8, attr.name, "http-equiv"))
                return error.UnsupportedRecoveredExternalResource;
            prop.* = .{ .name = attr.name, .value = attr.value };
        }
        if (row.kind == .element and std.mem.eql(u8, row.value, "style")) {
            const tag = row.start_tag orelse return error.UnverifiedRecoveredStylesheet;
            if (row.origin != .authored) return error.UnverifiedRecoveredStylesheet;
            const raw = try intake.recoveredStyleBytes(source, tag.start, tag.end);
            const child = if (i + 1 < parsed.rows.len and parsed.rows[i + 1].parent == @as(u16, @intCast(i)))
                parsed.rows[i + 1]
            else
                null;
            if (child) |part| {
                if (part.kind != .text or !std.mem.eql(u8, raw, part.value)) return error.UnverifiedRecoveredStylesheet;
            } else if (raw.len != 0) return error.UnverifiedRecoveredStylesheet;
        }
        nodes[i] = .{ .kind = row.kind, .parent = row.parent, .value = row.value };
        attrs[i] = .{ .attributes = props };
    }
    try intake.buildCertifiedRecoveredTreeWithCapture(allocator, source, .{ .nodes = nodes }, attrs, options, prefs, capture, receipt, page);
}

test "recovered static paragraph close preserves bytes and stylesheet" {
    const source = "<!-- license --><!doctype html><style>body{margin:0}p{width:48px;height:24px;margin:0;background:red}</style><p><p>";
    const a = std.testing.allocator;
    const opts: layout.Options = .{ .width = 800, .height = 600, .outer = 0, .padding = 0, .gap = 0 };
    const frame = try a.create(intake.Frame);
    defer a.destroy(frame);
    frame.* = .{};
    var receipt: intake.Certification = .{};
    try prepare(a, source, opts, .{ .body_geometry = .standards_block_fixture, .recovered_static_html = true }, &receipt, frame);
    try std.testing.expectEqual(@as(usize, 2), frame.result.boxes_written);
    try std.testing.expectEqualStrings("static-css-admission-v1/standards-body/recovered-html", receipt.scope);
    var expect: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(source, &expect, .{});
    try std.testing.expectEqual(std.fmt.bytesToHex(expect, .lower), receipt.document_sha256);
}

test "recover gates risky scope before preparing any frame" {
    const a = std.testing.allocator;
    const opts: layout.Options = .{ .width = 800, .height = 600, .outer = 0, .padding = 0, .gap = 0 };
    const prefs: intake.Preferences = .{ .body_geometry = .standards_block_fixture, .recovered_static_html = true };
    const frame = try a.create(intake.Frame);
    defer a.destroy(frame);
    frame.* = .{};
    var r: intake.Certification = .{};
    try std.testing.expectError(error.UnsupportedRecoveredDocumentScope, prepare(a, "<!doctype html><div></div><SCRIPT></SCRIPT>", opts, prefs, &r, frame));
    try std.testing.expectError(error.UnsupportedRecoveredExternalResource, prepare(a, "<!doctype html><link rel=stylesheet href=x>", opts, prefs, &r, frame));
    try std.testing.expectError(error.UncertifiedStylesheet, prepare(a, "<div></div>", opts, prefs, &r, frame));
    try std.testing.expectEqual(@as(usize, 0), frame.result.boxes_written);
}

test "recovered passive clip preserves normal flow for optional shell closes" {
    const a = std.testing.allocator;
    const opts: layout.Options = .{ .width = 180, .height = 140, .outer = 0, .padding = 0, .gap = 0 };
    const FixtureFont = struct {
        // There is no material text in this proof. Fail if a renderer asks
        // for a glyph instead of inventing synthetic text metrics.
        const anchor: u8 = 0;
        fn resolve(_: *const anyopaque, _: intake.FontRequest) ?intake.FaceMetrics {
            return null;
        }
    };
    const prefs: intake.Preferences = .{
        .body_geometry = .standards_block_fixture,
        .recovered_static_html = true,
        .reference_runtime = .chromium_158_linux_headless_stock,
        .text_metrics = .{ .ctx = &FixtureFont.anchor, .resolve = FixtureFont.resolve },
    };
    const source = "<!doctype html><html class='owner'><meta charset=utf-8><style>" ++
        "body{margin:0}.carrier{overflow-clip-margin:7px}" ++
        ".host{width:50px;height:40px;overflow:clip;overflow-clip-margin:inherit}" ++
        ".ink{width:75px;height:65px;background:green}</style>";
    const scene = "<div class=carrier><div class=host><div class=ink></div></div></div>";
    const page = try a.create(intake.Frame);
    defer a.destroy(page);
    page.* = .{};
    var receipt: intake.Certification = .{};
    try prepare(a, source ++ scene, opts, prefs, &receipt, page);
    try std.testing.expectEqualStrings("static-css-admission-v1/standards-body/recovered-html/trusted-typography", receipt.scope);
    try std.testing.expectEqual(@as(usize, 3), page.result.boxes_written);
    try std.testing.expectEqual(@as(usize, 0), page.result.lines_written);
    try std.testing.expectEqual(@as(u32, 40), page.body_geometry.?.height);
    try std.testing.expectEqual(@as(u32, 47), page.result.document_height);
    try std.testing.expectEqual(layout.Rect{ .x = 0, .y = 0, .width = 75, .height = 65 }, page.boxes[2].geometry.rect);
    try std.testing.expectEqual(@as(?layout.Rect, .{ .x = 0, .y = 0, .width = 57, .height = 47 }), page.boxes[2].geometry.visible);
    for (page.boxes[0..page.result.boxes_written]) |box| {
        try std.testing.expect(!box.geometry.actionable);
    }

    // A focusable host is not a passive source. Do not partially emit it
    // or treat a failed passive proof as an unclipped rectangular fallback.
    page.* = .{};
    receipt = .{};
    try std.testing.expectError(error.UncertifiedStylesheet, prepare(a,
        source ++ "<div class=carrier><div class=host tabindex=0><div class=ink></div></div></div>",
        opts, prefs, &receipt, page));
    try std.testing.expectEqual(@as(usize, 0), page.result.boxes_written);
    try std.testing.expectEqualStrings("UnsupportedProperty", receipt.blocked.?.reason);

    // A real two-axis CSS clip with no typed clip-margin winner must
    // remain unsupported in the recovered route and ordinary strict
    // intake alike. Neither raw .clip nor static paint is a proof.
    const unowned_clip = "<!doctype html><style>body{margin:0}" ++
        ".host{width:50px;height:40px;overflow:clip}" ++
        ".ink{width:75px;height:65px;background:green}</style>" ++
        "<div class=host><div class=ink></div></div>";
    page.* = .{};
    receipt = .{};
    try std.testing.expectError(error.UnsupportedFlexOverflow, prepare(a, unowned_clip, opts, prefs, &receipt, page));
    try std.testing.expectEqual(@as(usize, 0), page.result.boxes_written);

    var strict = prefs;
    strict.recovered_static_html = false;
    page.* = .{};
    receipt = .{};
    try std.testing.expectError(error.UnsupportedFlexOverflow, intake.buildWithPreferences(a,
        unowned_clip, opts, strict, null, &receipt, page));
    try std.testing.expectEqual(@as(usize, 0), page.result.boxes_written);
}

test "recovered passive boxless shorthand floats and positioning leave the inherited inline line" {
    const Font = struct {
        const context: u8 = 0;
        fn resolve(_: *const anyopaque, request: intake.FontRequest) ?intake.FaceMetrics {
            if (request.font_px != 12) return null;
            return .{
                .face_id = 71,
                .ascent_64 = 640,
                .descent_64 = 192,
                .normal_line_height = 14,
                .advances_64 = @splat(5 * layout.subpixels_per_px),
            };
        }
    };
    const fixture = struct {
        const base = "<!doctype html><meta charset=utf-8><style>" ++
            "body{margin:0;font-size:12px;line-height:14px}p{margin:0}" ++
            "div.wrapper{display:contents;background:red;color:green}" ++
            "div.wrapper>span{color:blue;display:inline}body>span{color:red}";
        const end = "</style><p>Wi</p><div class=wrapper>P<span>A</span>S<span>S</span></div>";
    };
    const allocator = std.testing.allocator;
    const opts: layout.Options = .{ .width = 128, .height = 64, .outer = 0, .padding = 0, .gap = 0 };
    const prefs: intake.Preferences = .{
        .body_geometry = .standards_block_fixture,
        .reference_runtime = .chromium_158_linux_headless_stock,
        .recovered_static_html = true,
        .text_metrics = .{ .ctx = &Font.context, .resolve = Font.resolve },
    };
    const frame = try allocator.create(intake.Frame);
    defer allocator.destroy(frame);
    frame.* = .{};
    inline for ([_][]const u8{ "float:right", "position:absolute;right:0", "position:fixed;right:0" }) |layout_css| {
        var receipt: intake.Certification = .{};
        try prepare(allocator, fixture.base ++ "div.wrapper{" ++ layout_css ++ "}" ++ fixture.end, opts, prefs, &receipt, frame);
        try std.testing.expectEqual(@as(usize, 2), frame.result.boxes_written);
        try std.testing.expectEqual(@as(usize, 2), frame.result.lines_written);
        const line = frame.boxes[1];
        try std.testing.expectEqualStrings("PASS", frame.label(line.geometry.id).?);
        try std.testing.expectEqual(@as(u32, 14), line.geometry.rect.y);
        try std.testing.expect(!line.geometry.actionable and line.background_color == null and frame.hit(3, 17) == null);
        const green: cascade.Color = .{ .r = 0, .g = 128, .b = 0 };
        const blue: cascade.Color = .{ .r = 0, .g = 0, .b = 255 };
        for ([_]cascade.Color{ green, blue, green, blue }, 0..) |color, j|
            try std.testing.expectEqual(@as(?cascade.Color, color), frame.textColorAt(1, j));
    }
    const retained = frame.boxes[1].geometry;
    const negative = [_]struct { source: []const u8, expected: anyerror }{
        .{ .source = fixture.base ++ "div.wrapper>span{background-color:inherit}" ++ fixture.end, .expected = error.UnsupportedContentsScope },
        .{ .source = fixture.base ++ "div.wrapper{font-size:14px}" ++ fixture.end, .expected = error.UnsupportedMixedFontRun },
        .{ .source = fixture.base ++ "div.wrapper{position:sticky}" ++ fixture.end, .expected = error.UnsupportedContentsScope },
        .{ .source = fixture.base ++ "body{display:contents}" ++ fixture.end, .expected = error.UncertifiedStylesheet },
        .{ .source = fixture.base ++ "</style><p>Wi</p><div class=wrapper><button>Go</button>Text</div>", .expected = error.UncertifiedStylesheet },
        .{ .source = fixture.base ++ "</style><p>Wi</p><div class=wrapper tabindex=0>Text</div>", .expected = error.UncertifiedStylesheet },
    };
    for (negative) |probe| {
        var receipt: intake.Certification = .{};
        try std.testing.expectError(probe.expected, prepare(allocator, probe.source, opts, prefs, &receipt, frame));
        try std.testing.expectEqualDeep(retained, frame.boxes[1].geometry);
    }
}

test "recovered fragment white space preserves line bytes without changing the body strut" {
    const Face = struct {
        const context: u8 = 0;
        fn resolve(_: *const anyopaque, request: intake.FontRequest) ?intake.FaceMetrics {
            if (request.font_px != 12) return null;
            return .{
                .face_id = 71,
                .ascent_64 = 640,
                .descent_64 = 192,
                .normal_line_height = 14,
                .advances_64 = @splat(5 * layout.subpixels_per_px),
            };
        }
    };
    const prelude = "<!doctype html><meta charset=utf-8><style>" ++
        "body{margin:0;font-size:12px;line-height:14px}p{margin:0}" ++
        "div{display:contents;white-space:pre;color:blue;background:red}";
    const source = prelude ++ "</style><p>Wi</p><div>AA  A\n BB B\nC</div>\n  ";
    const allocator = std.testing.allocator;
    const opts: layout.Options = .{ .width = 128, .height = 96, .outer = 0, .padding = 0, .gap = 0 };
    const prefs: intake.Preferences = .{
        .body_geometry = .standards_block_fixture,
        .reference_runtime = .chromium_158_linux_headless_stock,
        .recovered_static_html = true,
        .text_metrics = .{ .ctx = &Face.context, .resolve = Face.resolve },
    };
    const frame = try allocator.create(intake.Frame);
    defer allocator.destroy(frame);
    frame.* = .{};
    var receipt: intake.Certification = .{};
    try prepare(allocator, source, opts, prefs, &receipt, frame);
    try std.testing.expectEqual(@as(usize, 2), frame.result.boxes_written);
    try std.testing.expectEqual(@as(usize, 4), frame.result.lines_written);
    const box = frame.boxes[1];
    const label = frame.label(box.geometry.id).?;
    try std.testing.expectEqualStrings("AA  A\n BB B\nC", label);
    try std.testing.expectEqual(@as(usize, 3), box.geometry.line_count);
    const expected = [_][]const u8{ "AA  A", " BB B", "C" };
    for (frame.lines[box.geometry.first_line..][0..3], expected, 0..) |line, want, j| {
        try std.testing.expectEqualStrings(want, label[line.byte_start..line.byte_end]);
        try std.testing.expectEqual(@as(u32, @intCast(14 * (j + 1))), line.rect.y);
        try std.testing.expectEqual(@as(u32, @intCast(want.len * 5 * layout.subpixels_per_px)), line.font.?.advance_64);
    }
    const blue: cascade.Color = .{ .r = 0, .g = 0, .b = 255 };
    try std.testing.expectEqual(@as(?cascade.Color, blue), frame.textColorAt(1, 0));
    try std.testing.expect(!box.geometry.actionable and frame.hit(3, 17) == null and box.background_color == null);

    const refusals = [_]struct { source: []const u8, expected: anyerror }{
        .{ .source = prelude ++ "div{font-size:14px}</style><p>Wi</p><div>A\nB</div>", .expected = error.UnsupportedMixedFontRun },
        .{ .source = prelude ++ "</style><p>Wi</p><div>A\n<span>B</span></div>", .expected = error.UnsupportedContentsScope },
        .{ .source = prelude ++ "</style><p>Wi</p><div>A\n\nB</div>", .expected = error.UnsupportedContentsScope },
        .{ .source = prelude ++ "</style><p>Wi</p><div>A\tB\nC</div>", .expected = error.UnsupportedContentsScope },
        .{ .source = prelude ++ "div{white-space:pre-wrap}</style><p>Wi</p><div>A\nB</div>", .expected = error.UnsupportedContentsScope },
        .{ .source = prelude ++ "div{white-space:break-spaces}</style><p>Wi</p><div>A\nB</div>", .expected = error.UnsupportedContentsScope },
        .{ .source = prelude ++ "</style><p>Wi</p><div><button>Go</button>A\nB</div>", .expected = error.UncertifiedStylesheet },
    };
    for (refusals) |blocked| {
        receipt = .{};
        try std.testing.expectError(blocked.expected, prepare(allocator, blocked.source, opts, prefs, &receipt, frame));
        try std.testing.expectEqualDeep(box.geometry, frame.boxes[1].geometry);
        try std.testing.expectEqualStrings("AA  A\n BB B\nC", frame.label(box.geometry.id).?);
    }

    // These independent case shapes distinguish the two source whitespace
    // transformations and ensure a plain normal-flow run never borrows
    // mandatory breaks simply because its original text contains them.
    const variants = [_]struct { css: []const u8, raw: []const u8, text: []const u8, lines: usize }{
        .{ .css = "pre-line", .raw = "  AA  A   \n  BB  B  \n  C  ", .text = "AA A\nBB B\nC", .lines = 3 },
        .{ .css = "pre", .raw = "A\r\n  B C", .text = "A\n  B C", .lines = 2 },
        .{ .css = "normal", .raw = "AA  A\n BB B\n C", .text = "AA A BB B C", .lines = 1 },
    };
    inline for (variants) |variant| {
        const html = prelude ++ "div{white-space:" ++ variant.css ++ "}</style><p>Wi</p><div>" ++ variant.raw ++ "</div>\n";
        receipt = .{};
        try prepare(allocator, html, opts, prefs, &receipt, frame);
        try std.testing.expectEqual(@as(usize, 2), frame.result.boxes_written);
        const owner = frame.boxes[1].geometry;
        try std.testing.expectEqual(variant.lines, owner.line_count);
        try std.testing.expectEqualStrings(variant.text, frame.label(owner.id).?);
        try std.testing.expect(!owner.actionable);
    }
}
