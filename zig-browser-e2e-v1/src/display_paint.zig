const std = @import("std");
const assert = std.debug.assert;
const burin = @import("burin");

pub const viewport_width: u32 = 800;
pub const viewport_height: u32 = 480;
pub const max_instances: usize = 192;
pub const max_title_bytes: usize = 48;
pub const max_body_lines: usize = 4;
pub const max_line_bytes: usize = 36;
pub const max_svg_bytes: usize = 64 * 1024;

pub const clear_color: burin.theme.Color = .{ 0.07, 0.09, 0.13, 1.0 };

pub const PaintedFrame = struct {
    instances: [max_instances]burin.instance.Instance = undefined,
    count: usize = 0,
    title_len: usize = 0,
    line_count: usize = 0,
    frame_digest: u64 = 0,

    pub fn slice(self: *const PaintedFrame) []const burin.instance.Instance {
        return self.instances[0..self.count];
    }

    pub fn assertInvariants(self: *const PaintedFrame) void {
        assert(self.count <= max_instances);
        assert(self.count >= 3);
        assert(self.title_len <= max_title_bytes);
        assert(self.line_count <= max_body_lines);
        var prev_z: u32 = 0;
        for (self.instances[0..self.count], 0..) |*inst, idx| {
            assert(std.enums.fromInt(burin.instance.Kind, inst.kind) != null);
            assert(std.math.isFinite(inst.rect[0]) and std.math.isFinite(inst.rect[1]));
            assert(std.math.isFinite(inst.rect[2]) and std.math.isFinite(inst.rect[3]));
            assert(inst.rect[2] >= 0.0 and inst.rect[3] >= 0.0);
            if (idx > 0) assert(inst.z_order >= prev_z);
            prev_z = inst.z_order;
        }
    }
};

fn fnv1aUpdate(hash: u64, bytes: []const u8) u64 {
    var h = hash;
    for (bytes) |b| {
        h ^= b;
        h *%= 0x100000001b3;
    }
    return h;
}

fn fnv1aBytes(bytes: []const u8) u64 {
    return fnv1aUpdate(0xcbf29ce484222325, bytes);
}

fn pushInstance(frame: *PaintedFrame, inst: burin.instance.Instance) void {
    if (frame.count >= max_instances) return;
    frame.instances[frame.count] = inst;
    frame.count += 1;
}

fn extractTitle(html: []const u8, out: *[max_title_bytes]u8) usize {
    const open_tag = "<title>";
    const close_tag = "</title>";
    const start_idx = std.mem.indexOf(u8, html, open_tag) orelse return 0;
    const content_start = start_idx + open_tag.len;
    const end_rel = std.mem.indexOf(u8, html[content_start..], close_tag) orelse return 0;
    const raw = std.mem.trim(u8, html[content_start .. content_start + end_rel], " \t\r\n");
    const n = @min(raw.len, max_title_bytes);
    @memcpy(out[0..n], raw[0..n]);
    return n;
}

fn extractPlainText(html: []const u8, out_lines: *[max_body_lines][max_line_bytes]u8, out_lens: *[max_body_lines]usize) usize {
    var in_tag = false;
    var line_idx: usize = 0;
    var col: usize = 0;
    var pending_space = false;

    const scan_limit = @min(html.len, 16 * 1024);
    for (html[0..scan_limit]) |ch| {
        if (ch == '<') {
            in_tag = true;
            if (col > 0 and line_idx + 1 < max_body_lines) {
                out_lens[line_idx] = col;
                line_idx += 1;
                col = 0;
                pending_space = false;
            }
            continue;
        }
        if (ch == '>') {
            in_tag = false;
            continue;
        }
        if (in_tag) continue;
        if (ch == '\r' or ch == '\n' or ch == '\t' or ch == ' ') {
            if (col > 0) pending_space = true;
            continue;
        }
        if (ch < 0x20 or ch > 0x7E) continue;
        if (line_idx >= max_body_lines) break;
        if (pending_space and col < max_line_bytes) {
            out_lines[line_idx][col] = ' ';
            col += 1;
            pending_space = false;
        }
        if (col < max_line_bytes) {
            out_lines[line_idx][col] = ch;
            col += 1;
        }
    }
    if (col > 0 and line_idx < max_body_lines) {
        out_lens[line_idx] = col;
        line_idx += 1;
    }
    return line_idx;
}

fn emitTextGlyphs(
    frame: *PaintedFrame,
    text: []const u8,
    start_x: f32,
    y: f32,
    advance: f32,
    glyph_w: f32,
    glyph_h: f32,
    color: [4]f32,
    node_base: u32,
    z_order: *u32,
) void {
    var x = start_x;
    for (text, 0..) |ch, idx| {
        if (frame.count >= max_instances) break;
        if (ch >= 0x21 and ch <= 0x7E) {
            pushInstance(frame, .{
                .rect = .{ x, y, glyph_w, glyph_h },
                .fill_rgba = color,
                .kind = @backingInt(burin.instance.Kind.glyph),
                .flags = burin.instance.Instance.packGlyphCodepoint(ch),
                .node_id = node_base + @as(u32, @intCast(idx)),
                .z_order = z_order.*,
            });
            z_order.* += 1;
        }
        x += advance;
    }
}

pub fn paintDocument(status_code: u16, html: []const u8) PaintedFrame {
    var frame: PaintedFrame = .{};
    var z: u32 = 0;

    pushInstance(&frame, .{
        .rect = .{ 0.0, 0.0, @floatFromInt(viewport_width), @floatFromInt(viewport_height) },
        .fill_rgba = clear_color,
        .kind = @backingInt(burin.instance.Kind.rect),
        .node_id = 1,
        .z_order = z,
    });
    z += 1;

    const header_accent: [4]f32 = if (status_code >= 200 and status_code < 300)
        .{ 0.14, 0.38, 0.64, 1.0 }
    else
        .{ 0.62, 0.22, 0.22, 1.0 };

    pushInstance(&frame, .{
        .rect = .{ 16.0, 16.0, @as(f32, @floatFromInt(viewport_width)) - 32.0, 56.0 },
        .radii = .{ 10.0, 10.0, 10.0, 10.0 },
        .fill_rgba = header_accent,
        .border_rgba = .{ 0.24, 0.56, 0.84, 1.0 },
        .kind = @backingInt(burin.instance.Kind.rect),
        .flags = burin.instance.Instance.FLAG_GRADIENT,
        .node_id = 2,
        .z_order = z,
    });
    z += 1;

    pushInstance(&frame, .{
        .rect = .{ 16.0, 88.0, @as(f32, @floatFromInt(viewport_width)) - 32.0, @as(f32, @floatFromInt(viewport_height)) - 104.0 },
        .radii = .{ 12.0, 12.0, 12.0, 12.0 },
        .fill_rgba = .{ 0.11, 0.14, 0.20, 1.0 },
        .border_rgba = .{ 0.24, 0.30, 0.42, 1.0 },
        .border_width = 1.5,
        .kind = @backingInt(burin.instance.Kind.rect),
        .node_id = 3,
        .z_order = z,
    });
    z += 1;

    var title_buf: [max_title_bytes]u8 = @splat(0);
    const title_len = extractTitle(html, &title_buf);
    frame.title_len = title_len;
    const title_slice: []const u8 = if (title_len > 0) title_buf[0..title_len] else "Untitled";
    emitTextGlyphs(&frame, title_slice, 32.0, 34.0, 11.0, 9.0, 18.0, .{ 0.96, 0.98, 1.0, 1.0 }, 100, &z);

    var lines: [max_body_lines][max_line_bytes]u8 = undefined;
    var lens: [max_body_lines]usize = @splat(0);
    const line_count = extractPlainText(html, &lines, &lens);
    frame.line_count = line_count;

    var row: usize = 0;
    while (row < line_count) : (row += 1) {
        const y: f32 = 116.0 + @as(f32, @floatFromInt(row)) * 32.0;
        emitTextGlyphs(
            &frame,
            lines[row][0..lens[row]],
            36.0,
            y,
            9.5,
            8.0,
            15.0,
            .{ 0.84, 0.88, 0.95, 1.0 },
            @as(u32, @intCast(1000 + row * 100)),
            &z,
        );
    }

    frame.frame_digest = fnv1aBytes(std.mem.sliceAsBytes(frame.slice()));
    frame.assertInvariants();
    return frame;
}

pub fn exportSvg(frame: *const PaintedFrame, out_buf: []u8) ![]const u8 {
    frame.assertInvariants();
    var writer = std.Io.Writer.fixed(out_buf);
    try burin.svg_export.writeSvg(&writer, viewport_width, viewport_height, clear_color, frame.slice());
    return writer.buffered();
}

pub fn digestSvg(svg_bytes: []const u8) u64 {
    return fnv1aBytes(svg_bytes);
}

test "deterministic burin paint and svg export" {
    const sample = "<html><head><title>B20 Proof</title></head><body><h1>Sluice Burin Sinebar</h1><p>Deterministic E2E</p></body></html>";
    const f1 = paintDocument(200, sample);
    const f2 = paintDocument(200, sample);
    try std.testing.expectEqual(f1.count, f2.count);
    try std.testing.expectEqual(f1.frame_digest, f2.frame_digest);
    try std.testing.expect(f1.count > 10);

    var svg_buf_a: [max_svg_bytes]u8 = undefined;
    var svg_buf_b: [max_svg_bytes]u8 = undefined;
    const svg_a = try exportSvg(&f1, &svg_buf_a);
    const svg_b = try exportSvg(&f2, &svg_buf_b);
    try std.testing.expectEqualStrings(svg_a, svg_b);
    try std.testing.expect(std.mem.indexOf(u8, svg_a, "<svg ") != null);
    try std.testing.expect(std.mem.indexOf(u8, svg_a, "</svg>") != null);
    try std.testing.expectEqual(digestSvg(svg_a), digestSvg(svg_b));
}
