//! Page.printToPDF prints the live document, including changes made by scripts.
const std = @import("std");
const pdf = @import("pdf");
const ServedPage = @import("served_page.zig").ServedPage;
const Passed = @import("worker.zig").Passed;
const params = @import("server_emulation.zig");

fn flag(obj: std.json.ObjectMap, key: []const u8) !bool {
    const value = obj.get(key) orelse return false;
    return if (value == .bool) value.bool else error.InvalidParams;
}

fn points(obj: std.json.ObjectMap, key: []const u8, inches: f64) !f32 {
    const n = try params.number(obj, key) orelse inches;
    if (n < 0 or n > 200) return error.InvalidParams;
    return @floatCast(n * 72);
}

pub fn print(page: *ServedPage, passed: *const Passed) !void {
    const parsed = try params.parameters(page, passed);
    defer parsed.deinit();
    const obj = parsed.value.object;
    if (obj.get("transferMode")) |mode| {
        if (mode != .string or !std.mem.eql(u8, mode.string, "ReturnAsBase64"))
            return page.fail(passed, .invalid_params, "Only ReturnAsBase64 is supported");
    }
    for ([_][]const u8{ "pageRanges", "headerTemplate", "footerTemplate" }) |key| {
        if (obj.get(key)) |value| {
            if (value != .string or value.string.len != 0) return error.InvalidParams;
        }
    }
    for ([_][]const u8{ "displayHeaderFooter", "preferCSSPageSize", "generateTaggedPDF", "generateDocumentOutline" }) |key| {
        if (try flag(obj, key)) return page.fail(passed, .server_error, "Unsupported print option");
    }
    const scale = try params.number(obj, "scale") orelse 1;
    if (scale < 0.1 or scale > 2) return error.InvalidParams;
    const paper: pdf.Paper = .{
        .width = try points(obj, "paperWidth", 8.5),
        .height = try points(obj, "paperHeight", 11),
    };
    const gpa = page.worker.gpa;
    const engine = &page.page.engine;
    const title = try engine.titleAlloc(gpa);
    defer gpa.free(title);
    const sheet: pdf.Options = .{
        .paper = if (try flag(obj, "landscape")) paper.turned() else paper,
        .margins = .{
            .top = try points(obj, "marginTop", 0.4),
            .bottom = try points(obj, "marginBottom", 0.4),
            .left = try points(obj, "marginLeft", 0.4),
            .right = try points(obj, "marginRight", 0.4),
        },
        .title = title,
        .background = try flag(obj, "printBackground"),
        // Leave space for the message envelope, session and request identifiers.
        .max_bytes = (passed.client.limits.max_message_bytes -| 128) / 4 * 3,
    };
    const window = try sheet.window(@floatCast(scale));

    // A print layout must not dispatch resize events to the live document.
    const st = engine.state;
    const old = engine.preferences();
    const width = st.options.viewport_width;
    const height = st.options.viewport_height;
    defer {
        engine.setPreferences(old);
        st.options.viewport_width = width;
        st.options.viewport_height = height;
        st.layout_dirty = true;
    }
    var wanted = old;
    wanted.medium = .print;
    engine.setPreferences(wanted);
    st.options.viewport_width = window.width;
    st.options.viewport_height = window.height;
    st.layout_dirty = true;

    var out: std.Io.Writer.Allocating = .init(gpa);
    defer out.deinit();
    const result = try @import("reading.zig").writePdf(gpa, engine, sheet, &out.writer);
    if (result.truncated) return page.fail(passed, .server_error, "Document too large to print");
    const encoder = std.base64.standard.Encoder;
    const data = try gpa.alloc(u8, encoder.calcSize(out.written().len));
    defer gpa.free(data);
    page.answer(passed, .{ .data = encoder.encode(data, out.written()) });
}
