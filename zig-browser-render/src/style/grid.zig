const std = @import("std");
const css_mod = @import("css");
const layout_mod = @import("layout");
const page_mod = @import("../page.zig");
const style_map = @import("../style_map.zig");

const RenderError = page_mod.RenderError;
const StyleMap = style_map.StyleMap;

pub fn map(m: *StyleMap) RenderError!void {
    const page = m.page;
    const cs = m.cs;
    const out = &m.out;

    if (cs.get("grid-template-columns")) |gtc| {
        const tracks = layout_mod.parseTrackList(page.allocator, gtc) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => null,
        };
        if (tracks) |tr| {
            errdefer page.allocator.free(tr);
            try page.track_slices.append(page.allocator, tr);
            out.grid_template_columns = tr;
        }
    }
    if (cs.get("grid-template-rows")) |gtr| {
        const tracks = layout_mod.parseTrackList(page.allocator, gtr) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => null,
        };
        if (tracks) |tr| {
            errdefer page.allocator.free(tr);
            try page.track_slices.append(page.allocator, tr);
            out.grid_template_rows = tr;
        }
    }
    if (cs.get("grid-column")) |gc| {
        const parsed = parseGridPlacement(gc);
        out.grid_column_start = parsed.start;
        out.grid_column_span = parsed.span;
    }
    if (cs.get("grid-row")) |gr| {
        const parsed = parseGridPlacement(gr);
        out.grid_row_start = parsed.start;
        out.grid_row_span = parsed.span;
    }
}

fn parseGridPlacement(raw: []const u8) struct { start: u16, span: u16 } {
    const s = css_mod.parser.trimCss(raw);
    if (std.mem.indexOfScalar(u8, s, '/')) |slash| {
        const lhs = css_mod.parser.trimCss(s[0..slash]);
        const rhs = css_mod.parser.trimCss(s[slash + 1 ..]);
        const start = std.fmt.parseInt(u16, lhs, 10) catch 0;
        if (std.ascii.startsWithIgnoreCase(rhs, "span")) {
            const sp = std.fmt.parseInt(u16, css_mod.parser.trimCss(rhs[4..]), 10) catch 1;
            return .{ .start = start, .span = @max(1, sp) };
        }
        const end = std.fmt.parseInt(u16, rhs, 10) catch 0;
        if (start > 0 and end > start) {
            return .{ .start = start, .span = end - start };
        }
        return .{ .start = start, .span = 1 };
    }
    if (std.ascii.startsWithIgnoreCase(s, "span")) {
        const sp = std.fmt.parseInt(u16, css_mod.parser.trimCss(s[4..]), 10) catch 1;
        return .{ .start = 0, .span = @max(1, sp) };
    }
    const start = std.fmt.parseInt(u16, s, 10) catch 0;
    return .{ .start = start, .span = 1 };
}
