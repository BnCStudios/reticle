//! Source-owned, homogeneous English cell text in the captured static font.
//! Measure min/max, then reshape every line at the actual solved Grid area.
//! A line borrows the exact normalized source bytes, including ligature spans.
const std = @import("std");
const dom = @import("dom");
const css = @import("cascade");
const layout = @import("layout");
const font = @import("browser_font_contract");
const hold = error.UnprovedCapturedCellText;
const max_bytes = 256;
const max_lines = 24;

pub const Alignment = enum { start, center, end };
pub const Line = struct {
    start: u16,
    end: u16,
    local_x_64: u32,
    local_y_64: u32,
    baseline_64: u32,
    ink: font.OutlineRunInk,
    shape: font.CapturedLatinRun,
    glyphs: []const font.CapturedGlyphCluster,
};
pub const Intrinsic = struct { minimum_64: u32, maximum_64: u32 };
pub const Measured = struct {
    source: u32,
    row_source: u32,
    generation: u32,
    label: []const u8,
    actual_content_width_64: u32,
    block_64: u32,
    line_64: u32,
    px: f64,
    color: css.Color,
    intrinsic: Intrinsic,
    lines: []const Line,
};

fn normalRun(text: []const u8, wrapping: bool) !void {
    if (text.len == 0 or text.len > max_bytes or text[0] == ' ' or text[text.len - 1] == ' ' or
        std.mem.indexOf(u8, text, "  ") != null)
        return hold;
    // Word-space wrapping only. Keep nonbreaking, zero-width, discretionary,
    // bidi and CJK behavior in their own native line-breaking branches.
    const view = std.unicode.Utf8View.init(text) catch return hold;
    var it = view.iterator();
    while (it.nextCodepoint()) |cp| {
        if (wrapping and (cp == '-' or cp == '/' or cp == 0x00ad or
            (cp >= 0x2010 and cp <= 0x2014) or cp == 0x00a0)) return hold;
    }
}

fn position(provider: font.TextMetricsProvider, request: font.FontRequest, original: []const u8, ink: bool, output: []font.CapturedGlyphCluster) !font.CapturedLatinRun {
    const shape = provider.position_captured_latin_clusters orelse return hold;
    var req = request;
    req.text = original;
    req.measure_outline_run_ink = ink;
    const run = shape(provider.ctx, req, output) orelse return hold;
    if (run.cluster_count == 0 or run.cluster_count > output.len or run.width_64 == 0 or
        run.face.face_id == 0 or (ink and run.face.measured_outline_run_ink == null))
        return hold;
    var byte: usize = 0;
    var width: u32 = 0;
    for (output[0..run.cluster_count]) |c| {
        if (c.byte_start != byte or c.byte_len == 0 or byte + c.byte_len > original.len or
            c.glyph_id == 0 or c.layout_advance_64 == 0 or c.draw_pen_65536 / 1024 != width)
            return hold;
        const fresh = original[byte..][0..c.byte_len];
        if (!std.unicode.utf8ValidateSlice(fresh)) return hold;
        byte += c.byte_len;
        width = std.math.add(u32, width, c.layout_advance_64) catch return hold;
    }
    if (byte != original.len or width != run.width_64) return hold;
    return run;
}

pub noinline fn intrinsic(provider: font.TextMetricsProvider, request: font.FontRequest, bytes: []const u8, wrapping: bool) !Intrinsic {
    try normalRun(bytes, wrapping);
    var buffer: [max_bytes]font.CapturedGlyphCluster = undefined;
    const complete = try position(provider, request, bytes, false, &buffer);
    if (!wrapping) return .{ .minimum_64 = complete.width_64, .maximum_64 = complete.width_64 };
    var words = std.mem.splitScalar(u8, bytes, ' ');
    var min: u32 = 0;
    while (words.next()) |word| {
        const tested = try position(provider, request, word, false, &buffer);
        if (tested.face.face_id != complete.face.face_id) return hold;
        min = @max(min, tested.width_64);
    }
    if (min > complete.width_64) return hold;
    return .{ .minimum_64 = min, .maximum_64 = complete.width_64 };
}

/// Inputs come from the real native layout slot, not a Chromium measurement.
/// Allocations are in the formatting transaction arena and cannot publish
/// anything until the owner, same-revision frame and paint scope bind.
pub noinline fn measure(
    alloc: std.mem.Allocator,
    provider: font.TextMetricsProvider,
    request: font.FontRequest,
    source_id: u32,
    row_source_id: u32,
    generation: u32,
    bytes: []const u8,
    width_64: u32,
    line_64: u32,
    wrapping: bool,
    alignment: Alignment,
    color: css.Color,
) !Measured {
    if (source_id == 0 or row_source_id == 0 or row_source_id >= source_id or generation == 0 or
        width_64 == 0 or width_64 > layout.max_viewport_axis * 64 or line_64 == 0 or line_64 > layout.max_metric * 64)
        return hold;
    const extremes = try intrinsic(provider, request, bytes, wrapping);
    // Preserve unsupported visible overflow, rather than clipping an item
    // and claiming typography geometry in a narrower containing block.
    if (width_64 < extremes.minimum_64) return hold;
    var staged: [max_lines]Line = undefined;
    var cells: [max_bytes]font.CapturedGlyphCluster = undefined;
    var at: usize = 0;
    var n: usize = 0;
    var document_face: ?u32 = null;
    while (at < bytes.len) {
        if (n == max_lines) return hold;
        var end: usize = bytes.len;
        if (wrapping and at == 0 and extremes.maximum_64 <= width_64) {
            end = bytes.len;
        } else if (wrapping) {
            var best: ?usize = null;
            for (at + 1..bytes.len + 1) |candidate| {
                if (candidate < bytes.len and bytes[candidate] != ' ') continue;
                const shape = try position(provider, request, bytes[at..candidate], false, &cells);
                if (shape.width_64 > width_64) break;
                best = candidate;
            }
            end = best orelse return hold;
        }
        // Re-shape exactly the selected line. A copied prefix of the
        // paragraph is not an authenticated glyph/GPOS assignment.
        const solved = try position(provider, request, bytes[at..end], true, &cells);
        if (solved.width_64 > width_64 or (document_face != null and document_face.? != solved.face.face_id))
            return hold;
        document_face = solved.face.face_id;
        const offset = width_64 - solved.width_64;
        const x = switch (alignment) {
            .start => 0,
            .end => offset,
            .center => if (offset % 2 == 0) offset / 2 else return hold,
        };
        var typ: layout.TextMetrics = .{ .face = solved.face, .font_px = request.font_px, .line_height = layout.ceilPx(line_64), .line_height_64 = line_64 };
        if (solved.face.pinned_capture_integral_baseline) {
            // Existing captured profile rounds the measured face strut in
            // device pixels without rounding the authored line boxes.
            const asc = layout.ceilPx(solved.face.ascent_64 -| 31) * 64;
            const desc = layout.ceilPx(solved.face.descent_64 -| 31) * 64;
            if (asc + desc > line_64) return hold;
            typ.calibrated_baseline_64 = asc + (line_64 - asc - desc) / 128 * 64;
        }
        const strut = typ.strutExtents() orelse return hold;
        if (strut[0] < 0 or strut[0] > line_64) return hold;
        const local_y = std.math.mul(u32, @intCast(n), line_64) catch return hold;
        const baseline = local_y + @as(u32, @intCast(strut[0]));
        const copied = try alloc.dupe(font.CapturedGlyphCluster, cells[0..solved.cluster_count]);
        staged[n] = .{ .start = @intCast(at), .end = @intCast(end), .local_x_64 = x, .local_y_64 = local_y, .baseline_64 = baseline, .ink = solved.face.measured_outline_run_ink.?, .shape = solved, .glyphs = copied };
        n += 1;
        at = end + @intFromBool(end < bytes.len);
    }
    return .{
        .source = source_id,
        .row_source = row_source_id,
        .generation = generation,
        .label = bytes,
        .actual_content_width_64 = width_64,
        .block_64 = std.math.mul(u32, @intCast(n), line_64) catch return hold,
        .line_64 = line_64,
        .px = request.font_px,
        .color = color,
        .intrinsic = extremes,
        .lines = try alloc.dupe(Line, staged[0..n]),
    };
}

/// Commit authentic captured-font cluster paint to its existing native
/// cell slot. Layout width, row source, generation, optical metrics and
/// line fit have already been proved. The anchor remains an independent
/// row owner; this operation never creates or changes a hit target.
pub noinline fn publish(self: anytype, doc: dom.Document, slot: usize, generation: u32, tape: *const Measured) !void {
    const guard = error.UnprovedCapturedCellTextPaint;
    if (slot >= self.result.boxes_written or tape.source == 0 or tape.source > doc.nodes.len or
        tape.row_source == 0 or tape.row_source >= tape.source or generation != tape.generation or generation == 0 or
        doc.nodes[tape.source - 1].parent != @as(?u16, @intCast(tape.row_source - 1)))
        return guard;
    const owner = &self.boxes[slot];
    const box = &owner.geometry;
    const h = box.horizontal orelse layout.HorizontalGeometry{ .x_px64 = box.rect.x * 64, .width_px64 = box.rect.width * 64, .content_px64 = box.rect.width * 64 };
    const v = box.precise orelse layout.VerticalGeometry.fromRect(box.rect);
    if (owner.source_node != tape.source or box.id != tape.source or h.content_px64 != tape.actual_content_width_64 or
        v.height_64 != tape.block_64 or box.line_count != 0 or self.spans[slot].len != 0 or
        box.continuations != null or owner.control or box.actionable or owner.intrinsic_overlay or
        owner.opacity != 1 or owner.used_padding.left != 0 or owner.used_padding.top != 0 or
        owner.used_padding.right != 0 or owner.used_padding.bottom != 0 or
        owner.border_edges != null or owner.border_width != 0 or owner.background_color != null or
        tape.label.len == 0 or tape.lines.len == 0 or !std.unicode.utf8ValidateSlice(tape.label))
        return guard;
    if (tape.label.len > self.labels.len - self.used or tape.lines.len > self.lines.len - self.result.lines_written)
        return error.InputLimit;
    var sequence: usize = 0;
    var records: usize = 0;
    for (tape.lines, 0..) |line, i| {
        if (line.start != sequence or line.end <= line.start or line.end > tape.label.len or
            line.local_y_64 != tape.line_64 * i or line.baseline_64 < line.local_y_64 or
            line.baseline_64 > line.local_y_64 + tape.line_64 or line.glyphs.len == 0 or
            line.shape.cluster_count != line.glyphs.len or
            @as(u64, line.local_x_64) + line.shape.width_64 > tape.actual_content_width_64 or
            line.shape.face.face_id != tape.lines[0].shape.face.face_id)
            return guard;
        var byte: usize = line.start;
        var advance: u32 = 0;
        for (line.glyphs) |glyph| {
            if (@as(usize, glyph.byte_start) + line.start != byte or glyph.byte_len == 0 or
                byte + glyph.byte_len > line.end or glyph.draw_pen_65536 / 1024 != advance or
                glyph.layout_advance_64 == 0 or glyph.glyph_id == 0) return guard;
            if (glyph.byte_len > 1) {
                const original = tape.label[byte..][0..glyph.byte_len];
                const single = std.unicode.utf8ByteSequenceLength(original[0]) catch return guard;
                if (single == 1) {
                    if (original.len > 4) return guard;
                    for (original) |ch| if (!std.ascii.isAlphabetic(ch)) return guard;
                } else if (single != original.len) return guard;
                records += 1;
            }
            byte += glyph.byte_len;
            advance = std.math.add(u32, advance, glyph.layout_advance_64) catch return guard;
        }
        if (byte != line.end or advance != line.shape.width_64) return guard;
        if (byte < tape.label.len and tape.label[byte] != ' ') return guard;
        sequence = byte + @intFromBool(byte < tape.label.len);
    }
    if (sequence != tape.label.len or records > self.unicode_glyphs.len - self.unicode_glyph_count or
        (records != 0 and self.unicode_glyph_count != 0 and self.unicode_glyphs[self.unicode_glyph_count - 1].byte_start >= self.used) or
        @as(u64, h.x_px64) + h.content_px64 > std.math.maxInt(u32) - 64 or
        @as(u64, v.y_64) + v.height_64 > std.math.maxInt(u32) - 64)
        return guard;

    // Same native Line and sparse direct-glyph records used by Frame
    // paint and unicodeSelectionSpan. No failure path after the commit.
    const first = self.result.lines_written;
    const start = self.used;
    @memcpy(self.labels[start..][0..tape.label.len], tape.label);
    var records_at = self.unicode_glyph_count;
    for (tape.lines, self.lines[first..][0..tape.lines.len]) |line, *dest| {
        const x = h.x_px64 + line.local_x_64;
        const y = v.y_64 + line.local_y_64;
        const vertical: layout.VerticalGeometry = .{ .y_64 = y, .height_64 = tape.line_64 };
        dest.* = .{
            .node_id = tape.source,
            .byte_start = line.start,
            .byte_end = line.end,
            .rect = vertical.toRect(x / 64, layout.ceilPx(x % 64 + line.shape.width_64)),
            .font = .{ .face_id = line.shape.face.face_id, .font_px = tape.px, .baseline_64 = v.y_64 + line.baseline_64, .x_64 = x, .advance_64 = line.shape.width_64, .top_64 = y, .line_height_64 = tape.line_64 },
        };
        for (line.glyphs) |glyph| {
            const local = @as(usize, line.start) + glyph.byte_start;
            const index = start + local;
            self.glyph_origins_64[index] = x + glyph.draw_pen_65536 / 1024;
            self.glyph_draw_sub64[index] = @intCast(glyph.draw_pen_65536 % 1024);
            if (glyph.byte_len > 1) {
                self.unicode_glyphs[records_at] = .{
                    .byte_start = index,
                    .byte_len = glyph.byte_len,
                    .glyph_id = glyph.glyph_id,
                    .advance_64 = glyph.layout_advance_64,
                    .source = if (tape.label[local] < 128) .captured_latin_ligature else .captured_latin_scalar,
                };
                records_at += 1;
            }
        }
    }
    self.unicode_glyph_count = records_at;
    self.used = start + tape.label.len;
    self.spans[slot] = .{ .start = start, .len = tape.label.len };
    owner.color = tape.color;
    box.first_line = first;
    box.line_count = tape.lines.len;
    self.result.lines_written += tape.lines.len;
}
