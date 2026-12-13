//! Initial, author-painted controls. Source values belong to the parser,
//! not an editable form session. No native skin, action or transport is
//! inferred from a visible label. Layout and glyphs use ordinary owners.
const std = @import("std");
const cascade = @import("cascade");
const layout = @import("layout");
const token = @import("intake_tokens.zig");
const sizing = @import("box_sizing_adapter.zig");
const literalValue = @import("owned_form_value.zig").literalValue;
const eq = std.ascii.eqlIgnoreCase;
const hold = error.UnsupportedSourceControl;

pub const Kind = enum { text, input_button, button };

pub const Surface = struct {
    kind: Kind,
    height: u32,
    center_inset: u32,

    /// The used text origin is inset by half the free content height.
    /// The ordinary painter draws one border-box background, never the
    /// resulting inner edge. Original computed padding stays untouched.
    pub fn apply(self: Surface, used: *cascade.Style, computed: *cascade.Computed) void {
        used.height = .{ .px = self.height };
        used.padding_top.?.px += self.center_inset;
        used.padding_bottom.?.px += self.center_inset;
        if (!computed.text_align_authored) {
            used.text_align = if (self.kind == .text) .start else .center;
            computed.style.text_align = used.text_align;
        }
        used.white_space = if (self.kind == .button) .normal else .pre;
    }
};

fn role(element: *const cascade.Element) ?Kind {
    const button = eq(element.tag, "button");
    if ((!button and !eq(element.tag, "input")) or element.xml_names or
        element.html_type_values != .folded or element.disabled or
        element.focus != false or element.focus_within != false) return null;
    var kind: ?Kind = null;
    for (element.attributes) |attr| {
        if (eq(attr.name, "type")) {
            if (kind != null) return null;
            kind = if (eq(attr.value, "button"))
                if (button) .button else .input_button
            else if (!button and eq(attr.value, "text"))
                .text
            else
                return null;
        } else if (!token.isAny(attr.name, &.{ "id", "class", "style", "name", "value" })) return null;
    }
    // Missing type means Text only on input. An implicit button may submit.
    if (button and kind == null) return null;
    return kind orelse .text;
}

fn width(edge: cascade.BorderEdge) u32 {
    return if (edge.style == .none) 0 else edge.width;
}

/// A button's *content* is its label; the button value is only submit data.
/// Initial support is for one real, nonblank text child, not nested markup.
pub fn plainButtonLabel(doc: anytype, index: usize) bool {
    if (index + 1 >= doc.nodes.len) return false;
    const child = doc.nodes[index + 1];
    const owner = std.math.cast(u16, index) orelse return false;
    return child.parent == owner and child.kind == .text and
        std.mem.trim(u8, child.value, token.spaces).len != 0 and
        (index + 2 == doc.nodes.len or doc.nodes[index + 2].parent != owner);
}

/// Require authored typography on the actual control, even if body and
/// control happen to compute to the same face. A UA control does not take
/// its parent's font just because our normal block would inherit it.
pub fn classify(element: *const cascade.Element, computed: *const cascade.Computed, plain_label: bool) ?Surface {
    const kind = role(element) orelse return null;
    if (kind == .button and !plain_label) return null;
    const style = &computed.style;
    if (style.display != .block or style.appearance != .none or
        (style.position orelse .static) != .static or (style.float orelse .none) != .none or
        (style.clear orelse .none) != .none or style.hasColumns() or style.aspect_ratio != null or
        style.box_sizing != .border_box or style.width == null or style.width.? != .px or style.width.?.px == 0 or
        style.min_width != null or style.max_width != null or style.min_height != null or style.max_height != null or
        style.hasCornerPaint() or style.background_color == null or style.color == null or
        style.background_image != null or (style.background_clip orelse .border_box) != .border_box or
        style.box_shadow != null or style.outline_style != null or style.filter != null or
        style.backdrop_filter != null or style.clip != null or style.clip_path != null or
        (style.opacity orelse 1) != 1 or (style.visibility orelse .visible) != .visible or
        (style.overflow_x orelse .visible) != .visible or (style.overflow_y orelse .visible) != .visible or
        style.direction == .rtl or (style.text_transform orelse .none) != .none or
        (style.text_align orelse .start) == .justify or (style.text_align_last orelse .auto) != .auto or
        (style.text_indent orelse 0) != 0 or (style.letter_spacing orelse 0) != 0 or
        (style.text_decoration_line orelse .none) != .none or style.vertical_align != null or
        style.white_space != null or style.text_wrap_mode != null or style.text_overflow != null or
        !computed.direct_control_text or style.font_size == null or style.font_family == null or
        ((style.font_weight orelse 400) != 400 and !computed.font_weight_authored)) return null;
    const first = style.font_family.?.at(0) orelse return null;
    if (first != .name or !eq(first.name, "Noto Sans")) return null;
    const edges = style.borders orelse return null;
    if (edges.style_explicit_mask != 0b1111) return null;
    for (edges.edges) |edge| if (edge.style != .none and edge.style != .solid) return null;
    const top = sizing.paddingPixels(style.padding_top) orelse return null;
    const bottom = sizing.paddingPixels(style.padding_bottom) orelse return null;
    const left = sizing.paddingPixels(style.padding_left) orelse return null;
    const right = sizing.paddingPixels(style.padding_right) orelse return null;
    if (@as(u64, left) + right + width(edges.get(.left)) + width(edges.get(.right)) >= style.width.?.px) return null;
    const line = cascade.LineHeight.definitePx(style.line_height, computed.font_px) orelse return null;
    if (line <= 0 or line > layout.max_metric or @floor(line) != line) return null;
    const auto = @as(u64, top) + bottom + width(edges.get(.top)) + width(edges.get(.bottom)) + @as(u32, @intFromFloat(line));
    if (auto > layout.max_document_height) return null;
    const height: u32 = if (style.height == null or style.height.? == .auto) @intCast(auto) else sizing.fixedHeight(style.height) orelse return null;
    // Keep half-pixel vertical centering out of an integral padding owner.
    if (height < auto or (height - auto) % 2 != 0) return null;
    return .{ .kind = kind, .height = height, .center_inset = @intCast((height - auto) / 2) };
}

/// Parse exactly once. The attribute index has already resolved supported
/// entities. Do not reinterpret literal data as markup, and do not display
/// unproved raw character references as if they were text.
pub fn initialValue(arena: std.mem.Allocator, kind: Kind, attributes: []const cascade.Attribute) ![]const u8 {
    if (kind == .button) return hold;
    const raw = for (attributes) |attr| {
        if (eq(attr.name, "value")) break attr.value;
    } else return "";
    for (raw, 0..) |byte, i| {
        if (byte == '&' and i + 1 < raw.len and (std.ascii.isAlphabetic(raw[i + 1]) or raw[i + 1] == '#')) return hold;
    }
    // HTML text state sanitization strips, never space-folds, CR and LF.
    const value = if (kind == .text and std.mem.indexOfAny(u8, raw, "\r\n") != null) strip: {
        const output = try arena.alloc(u8, raw.len);
        var count: usize = 0;
        for (raw) |byte| {
            if (byte == '\r' or byte == '\n') continue;
            output[count] = byte;
            count += 1;
        }
        break :strip output[0..count];
    } else raw;
    if (!literalValue(value)) return hold;
    return value;
}

/// A control is one visible, passive plan and at most one measured line.
/// Never let a wrapping or overflowing value paint as ordinary page text.
pub fn verify(frame: anytype, slot: usize, plan: anytype, metrics: ?*const layout.TextMetrics) !void {
    if (slot >= frame.result.boxes_written) return hold;
    const field = &frame.boxes[slot];
    const box = field.geometry;
    const span = frame.spans[slot];
    if (field.source_node != plan.id or box.id != plan.id or field.hidden_box_paint or box.actionable or
        box.visible_text_overflow or box.continuations != null or box.horizontal != null or
        box.rect.width != plan.style.width.?.px or box.rect.height != plan.style.height.?.px or
        box.line_count != @as(usize, @intFromBool(span.len != 0))) return hold;
    if (span.len == 0) {
        if (plan.source_control == .button) return hold;
        return;
    }
    if (box.first_line >= frame.result.lines_written) return hold;
    const line = frame.lines[box.first_line];
    const font = line.font orelse return hold;
    const strut = metrics orelse return hold;
    const edges = plan.style.borders orelse return hold;
    const unit = layout.subpixels_per_px;
    const x = @as(u64, box.rect.x) + plan.style.padding_left.?.px + width(edges.get(.left));
    const end = @as(u64, box.rect.x) + box.rect.width -| (@as(u64, plan.style.padding_right.?.px) + width(edges.get(.right)));
    const y = @as(u64, box.rect.y) + plan.style.padding_top.?.px + width(edges.get(.top));
    const bottom = @as(u64, box.rect.y) + box.rect.height -| (@as(u64, plan.style.padding_bottom.?.px) + width(edges.get(.bottom)));
    if (line.node_id != plan.id or line.byte_start != 0 or line.byte_end != span.len or
        font.x_64 < x * unit or @as(u64, font.x_64) + font.advance_64 > end * unit or
        font.top_64 != y * unit or @as(u64, font.top_64) + font.line_height_64 != bottom * unit or
        font.line_height_64 < @as(u64, strut.face.normal_line_height) * unit) return hold;
}

test "source controls text and input-button data never become nested HTML" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const alloc = arena.allocator();
    try std.testing.expectEqualStrings("  A&B  ", try initialValue(alloc, .text, &.{.{ .name = "VALUE", .value = "  A\r\n&\nB  " }}));
    try std.testing.expectEqualStrings("A & B", try initialValue(alloc, .input_button, &.{.{ .name = "value", .value = "A & B" }}));
    try std.testing.expectEqualStrings("", try initialValue(alloc, .text, &.{}));
    try std.testing.expectError(hold, initialValue(alloc, .button, &.{}));
    for ([_][]const u8{ "\x00", "&unknown;", "&#x88;", "tab\there", "\xff" }) |bad|
        try std.testing.expectError(hold, initialValue(alloc, .text, &.{.{ .name = "value", .value = bad }}));
    try std.testing.expectError(hold, initialValue(alloc, .input_button, &.{.{ .name = "value", .value = "a\nb" }}));
}

test "source controls use authored font and line rather than UA or body guesses" {
    const css =
        "input{display:block;appearance:none;box-sizing:border-box;width:176px;background:white;border:2px solid #345678;padding:6px;margin:0}" ++
        "input{font-family:'Noto Sans';font-size:16px;line-height:24px;color:#112233}";
    const program = try cascade.parse(css);
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    var element = cascade.Element{ .tag = "input", .html_type_values = .folded, .focus = false, .focus_within = false };
    var computed = try program.computeResolved(element, &.{}, null, .{}, arena.allocator());
    const natural = classify(&element, &computed, false) orelse return error.MissingNaturalControl;
    try std.testing.expectEqual(Surface{ .kind = .text, .height = 40, .center_inset = 0 }, natural);
    element.attributes = &.{.{ .name = "type", .value = "BuTTOn" }};
    computed = try program.computeResolved(element, &.{}, "height:60px", .{}, arena.allocator());
    const tall = classify(&element, &computed, false) orelse return error.MissingTallControl;
    try std.testing.expectEqual(Surface{ .kind = .input_button, .height = 60, .center_inset = 10 }, tall);
    var used = computed.style;
    tall.apply(&used, &computed);
    try std.testing.expectEqual(@as(u32, 16), used.padding_top.?.px);
    try std.testing.expectEqual(@as(u32, 6), computed.style.padding_top.?.px);
    try std.testing.expect(used.text_align == .center and used.white_space == .pre);
    element.tag = "button";
    try std.testing.expect(classify(&element, &computed, false) == null);
    try std.testing.expect(classify(&element, &computed, true).?.kind == .button);
    element.tag = "input";
    for ([_][]const u8{ "auto", "password", "submit", "checkbox", "email", "number" }) |bad| {
        element.attributes = &.{.{ .name = "type", .value = bad }};
        try std.testing.expect(classify(&element, &computed, false) == null);
    }
    element.attributes = &.{};
    const parent = computed;
    const child = try (try cascade.parse("input{font-size:16px}")).computeResolved(element, &.{}, null, parent, arena.allocator());
    try std.testing.expect(!child.direct_control_text);
    for ([_][]const u8{ "height:39px", "height:41px", "appearance:auto", "padding-left:50%", "width:2px", "direction:rtl", "opacity:.5", "text-transform:uppercase" }) |override| {
        const bad = try program.computeResolved(element, &.{}, override, .{}, arena.allocator());
        try std.testing.expect(classify(&element, &bad, false) == null);
    }
}
