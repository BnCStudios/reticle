//! Bounded used position coordinates for the standards-body static profile.
const std = @import("std");
const cascade = @import("cascade");
const layout = @import("layout");

/// Source-attested direct-body, passive block with authored definite
/// block start. Only its hypothetical *inline* coordinate is missing.
/// Its normal-flow block cursor never participates in this contract.
pub const RootBody = union(enum) { explicit: u32, implied_standards };

pub const RootStaticInline = struct {
    source: u32,
    body_owner: RootBody,
    top: u32,
    width: u32,
    height: u32,

    pub fn atBodyContentStart(self: RootStaticInline, current_source: u32, current_body: RootBody, body_rect: layout.Rect, padding: layout.Insets, body_content_width: u32, viewport_width: u32) error{UnsupportedPositionStaticInset}!i64 {
        if (self.source == 0 or current_source != self.source or !std.meta.eql(current_body, self.body_owner) or
            (self.body_owner == .explicit and (self.body_owner.explicit == 0 or self.body_owner.explicit == self.source)) or
            self.width == 0 or self.height == 0 or padding.left > layout.max_viewport_axis or padding.right > layout.max_viewport_axis or
            body_content_width == 0 or body_rect.width != @as(u64, body_content_width) + padding.left + padding.right or
            body_rect.x > viewport_width or body_rect.width > viewport_width - body_rect.x or
            self.top > layout.max_document_height or self.height > layout.max_document_height - self.top)
            return error.UnsupportedPositionStaticInset;
        const inline_start = body_rect.x + padding.left;
        if (inline_start > viewport_width or self.width > viewport_width - inline_start)
            return error.UnsupportedPositionStaticInset;
        return inline_start;
    }
};

/// Exact local passive fractional absolute origin. CSS px64 placement
/// is not the stock one-pixel physical projection used when painting.
pub const RootFractionalOpaque = struct {
    source: u32,
    body_owner: RootBody,
    x_64: u32,
    y_64: u32,
    width_64: u32,
    exact_fractional_width: bool,
    height: u32,

    pub fn bind(source: u32, owner: RootBody, left: ?cascade.Offset, top: ?cascade.Offset, width: u32, height: u32) ?RootFractionalOpaque {
        if (width > layout.max_viewport_axis) return null;
        return bindUsed(source, owner, left, top, width * layout.subpixels_per_px, false, height);
    }

    pub fn bindFractionalWidth(source: u32, owner: RootBody, left: ?cascade.Offset, top: ?cascade.Offset, authored: layout.FractionalWidth, height: u32) ?RootFractionalOpaque {
        if (authored.unit != .px) return null;
        const exact = authored.resolve(0) catch return null;
        return bindUsed(source, owner, left, top, exact, true, height);
    }

    fn bindUsed(source: u32, owner: RootBody, left: ?cascade.Offset, top: ?cascade.Offset, width_64: u32, fractional: bool, height: u32) ?RootFractionalOpaque {
        const x = stockPositiveLength64(left) orelse return null;
        const y = stockPositiveLength64(top) orelse return null;
        const unit = layout.subpixels_per_px;
        if (source == 0 or (owner == .explicit and (owner.explicit == 0 or owner.explicit >= source)) or
            width_64 == 0 or width_64 > layout.max_viewport_axis * unit or height == 0 or height > layout.max_viewport_axis or
            (x % unit == 0 and y % unit == 0 and width_64 % unit == 0 and !fractional)) return null;
        return .{ .source = source, .body_owner = owner, .x_64 = x, .y_64 = y, .width_64 = width_64, .exact_fractional_width = fractional, .height = height };
    }

    /// The fixed width and height are eligible for the normal detached
    /// layout directly. Do not send a real fractional width through the
    /// auto/shrink-to-fit branch or substitute a rounded integer width.
    pub fn detachFractionalWidth(self: RootFractionalOpaque, block: layout.Block, margin: layout.Margins) Error!layout.Block {
        const authored = block.fractional_width orelse return error.UnsupportedFractionalPosition;
        if (!self.exact_fractional_width or block.id != self.source or authored.unit != .px or
            (authored.resolve(0) catch return error.UnsupportedFractionalPosition) != self.width_64 or
            block.content_width != null or block.relative_width != null or block.content_height != self.height or
            block.relative_height != null or !std.meta.eql(margin, layout.Margins{}) or
            !std.meta.eql(block.auto_margin, layout.AutoMargins{}))
            return error.UnsupportedFractionalPosition;
        var detached = block;
        detached.margin = .{};
        return detached;
    }

    /// Used after existing detached absolute layout. This only replaces the
    /// placement phase; it neither estimates box dimensions nor adds a new
    /// containing block or root scroll range.
    pub fn place(self: RootFractionalOpaque, current_body: RootBody, original: *layout.Box, opt: layout.Options) Error!void {
        const unit = layout.subpixels_per_px;
        if (!std.meta.eql(current_body, self.body_owner) or original.id != self.source or
            original.actionable or original.line_count != 0 or original.continuations != null or
            original.precise != null or original.rect.x != 0 or original.rect.y != 0 or
            original.rect.height != self.height or
            @as(u64, self.x_64) + self.width_64 > @as(u64, opt.width) * unit or
            @as(u64, self.y_64) + @as(u64, self.height) * unit > @as(u64, layout.max_document_height) * unit)
            return error.UnsupportedFractionalPosition;
        if (self.exact_fractional_width) {
            const measured = original.horizontal orelse return error.UnsupportedFractionalPosition;
            if (measured.x_px64 != 0 or measured.width_px64 != self.width_64 or measured.content_px64 != self.width_64 or
                !std.meta.eql(measured.project(layout.VerticalGeometry.fromRect(original.rect)), original.rect))
                return error.UnsupportedFractionalPosition;
        } else if (original.horizontal != null or original.rect.width * unit != self.width_64) {
            return error.UnsupportedFractionalPosition;
        }
        const v: layout.VerticalGeometry = .{ .y_64 = self.y_64, .height_64 = self.height * unit };
        const h: layout.HorizontalGeometry = .{ .x_px64 = self.x_64, .width_px64 = self.width_64, .content_px64 = self.width_64 };
        original.rect = h.project(v);
        original.horizontal = if (self.x_64 % unit == 0 and self.width_64 % unit == 0) null else h;
        original.precise = v.optional();
        const shown = layout.clipVertical(original.rect, original.precise, opt.height, opt.scroll_y);
        original.visible = if (shown) |part| part.rect else null;
        original.visible_precise = if (shown) |part| part.precise else null;
    }

    const Error = error{UnsupportedFractionalPosition};
};

/// One actual solid physical border occupies the whole outer box
/// because the corresponding content dimension is authored zero.
/// Retain the semantic edge and layout box; DPR1 quantization happens
/// at the border writer after the exact initial-containing-block anchor.
pub const RootBorderBand = struct {
    pub const Side = enum { top, right, bottom, left };
    pub const Error = error{UnsupportedPositionScope};
    const Inline = union(enum) { initial_containing: u32, body_content };
    pub const Origin = struct { x_64: u32, y_64: u32 };

    source: u32,
    body_owner: RootBody,
    side: Side,
    inline_anchor: Inline,
    top_64: u32,
    content_width: u32,
    content_height: u32,
    thickness: u32,

    pub fn bind(source: u32, owner: RootBody, left: ?cascade.Offset, top: ?cascade.Offset, side: Side, width: u32, height: u32, thickness: u32) ?RootBorderBand {
        const vertical = side == .left or side == .right;
        if (source == 0 or (owner == .explicit and (owner.explicit == 0 or owner.explicit >= source)) or
            thickness == 0 or thickness > layout.max_viewport_axis or width > layout.max_viewport_axis or height > layout.max_viewport_axis or
            (if (vertical) width != 0 or height == 0 else height != 0 or width == 0)) return null;
        const anchor: Inline = if (left == null or left.? == .auto)
            .body_content
        else
            .{ .initial_containing = stockPositiveLength64(left) orelse return null };
        return .{ .source = source, .body_owner = owner, .side = side, .inline_anchor = anchor, .top_64 = stockPositiveLength64(top) orelse return null, .content_width = width, .content_height = height, .thickness = thickness };
    }

    pub fn edges(self: RootBorderBand) layout.Insets {
        return switch (self.side) {
            .top => .{ .top = self.thickness },
            .right => .{ .right = self.thickness },
            .bottom => .{ .bottom = self.thickness },
            .left => .{ .left = self.thickness },
        };
    }

    fn outerWidth(self: RootBorderBand) u32 {
        return self.content_width + self.edges().left + self.edges().right;
    }

    fn outerHeight(self: RootBorderBand) u32 {
        return self.content_height + self.edges().top + self.edges().bottom;
    }

    pub fn origin(self: RootBorderBand, active_body: RootBody, body: ?layout.Rect, padding: layout.Insets, content_width: u32, opt: layout.Options) Error!Origin {
        if (!std.meta.eql(self.body_owner, active_body)) return error.UnsupportedPositionScope;
        const unit = layout.subpixels_per_px;
        const x: u32 = switch (self.inline_anchor) {
            .initial_containing => |exact| exact,
            .body_content => bound: {
                // Reuse the actual ordinary-body content edge, never a
                // preceding Grid item's position or the document origin.
                const inline_owner: RootStaticInline = .{ .source = self.source, .body_owner = self.body_owner, .top = self.top_64 / unit, .width = self.outerWidth(), .height = self.outerHeight() };
                const px = inline_owner.atBodyContentStart(self.source, active_body, body orelse return error.UnsupportedPositionScope, padding, content_width, opt.width) catch return error.UnsupportedPositionScope;
                break :bound @as(u32, @intCast(px)) * unit;
            },
        };
        if (@as(u64, x) + @as(u64, self.outerWidth()) * unit > @as(u64, opt.width) * unit or
            @as(u64, self.top_64) + @as(u64, self.outerHeight()) * unit > @as(u64, layout.max_document_height) * unit)
            return error.UnsupportedPositionScope;
        return .{ .x_64 = x, .y_64 = self.top_64 };
    }

    pub fn place(self: RootBorderBand, actual: *layout.Box, origin64: Origin, opt: layout.Options) Error!void {
        const unit = layout.subpixels_per_px;
        if (actual.id != self.source or actual.actionable or actual.line_count != 0 or actual.continuations != null or
            actual.horizontal != null or actual.precise != null or actual.rect.x != 0 or actual.rect.y != 0 or
            actual.rect.width != self.outerWidth() or actual.rect.height != self.outerHeight() or origin64.y_64 != self.top_64 or
            @as(u64, origin64.x_64) + @as(u64, self.outerWidth()) * unit > @as(u64, opt.width) * unit or
            @as(u64, origin64.y_64) + @as(u64, self.outerHeight()) * unit > @as(u64, layout.max_document_height) * unit)
            return error.UnsupportedPositionScope;
        const h: layout.HorizontalGeometry = .{ .x_px64 = origin64.x_64, .width_px64 = self.outerWidth() * unit, .content_px64 = self.content_width * unit };
        const z: layout.VerticalGeometry = .{ .y_64 = origin64.y_64, .height_64 = self.outerHeight() * unit };
        actual.rect = h.project(z);
        actual.horizontal = if (origin64.x_64 % unit == 0) null else h;
        actual.precise = z.optional();
        const visible = layout.clipVertical(actual.rect, actual.precise, opt.height, opt.scroll_y);
        actual.visible = if (visible) |v| v.rect else null;
        actual.visible_precise = if (visible) |v| v.precise else null;
    }

    pub fn documentPaint(self: RootBorderBand, measured: layout.Box) Error!layout.Rect {
        const unit = layout.subpixels_per_px;
        const y = measured.precise orelse layout.VerticalGeometry.fromRect(measured.rect);
        if (measured.id != self.source or measured.actionable or measured.line_count != 0 or measured.continuations != null or
            measured.rect.width != self.outerWidth() or y.y_64 != self.top_64 or y.height_64 != self.outerHeight() * unit)
            return error.UnsupportedPositionScope;
        if (measured.horizontal) |h| {
            if (h.width_px64 != self.outerWidth() * unit or h.content_px64 != self.content_width * unit or
                !std.meta.eql(h.project(y), measured.rect)) return error.UnsupportedPositionScope;
        }
        return y.snapRect(measured.rect.x, measured.rect.width);
    }
};

fn stockPositiveLength64(a: ?cascade.Offset) ?u32 {
    const value = a orelse return null;
    const px: f64 = switch (value) {
        .px => |v| @floatFromInt(v),
        .length_percentage => |length| if (length.percent == 0) length.px else return null,
        else => return null,
    };
    if (!std.math.isFinite(px) or px < 0 or px > layout.max_viewport_axis) return null;
    // CSSOM keeps this used-layout tick (e.g. 239.17 -> 239.15625);
    // paint-device nearest rounding is performed after the exact origin.
    return @intFromFloat(@floor(px * layout.subpixels_per_px));
}

pub const Placement = struct {
    position: cascade.Position = .static,
    top: ?cascade.Offset = null,
    right: ?cascade.Offset = null,
    bottom: ?cascade.Offset = null,
    left: ?cascade.Offset = null,
    level: ?i32 = null,
    parent: ?usize = null,
    /// True only for existing admitted ordinary absolute SVG Plans.
    integral_svg_origin: bool = false,
    default_svg_clip: bool = false,
    static_position_parent: ?usize = null,
    owned_auto_port: ?usize = null,
    /// Inline hypothetical box at an empty immediate padding-box owner.
    /// The body layout resolves the vertical offset before adding margin.
    inline_static_block_start: bool = false,
    root_static_inline: ?RootStaticInline = null,
    root_fractional_opaque: ?RootFractionalOpaque = null,
    root_border_band: ?RootBorderBand = null,
    sticky_port: enum { visible, hidden, clip, unproved } = .visible,
    margin: [4]?cascade.MarginLength = @splat(null),
    auto_top: bool = false,
    auto_right: bool = false,
    auto_bottom: bool = false,
    auto_left: bool = false,

    pub fn fromStyle(style: cascade.Style, parent: ?usize) Placement {
        return .{
            .position = style.position orelse .static,
            .top = style.top,
            .right = style.right,
            .bottom = style.bottom,
            .left = style.left,
            .level = if (style.z_index) |z| if (z == .level) z.level else null else null,
            .parent = parent,
            .sticky_port = switch (style.overflow_y orelse .visible) {
                .visible => if ((style.overflow_x orelse .visible) == .visible) .visible else .unproved,
                .hidden => if (style.overflow_x == .hidden) .hidden else .unproved,
                .clip => if (style.overflow_x == .clip) .clip else .unproved,
                else => .unproved,
            },
            .margin = .{ style.margin_top, style.margin_right, style.margin_bottom, style.margin_left },
            .auto_top = isAutoMargin(style.margin_top),
            .auto_right = isAutoMargin(style.margin_right),
            .auto_bottom = isAutoMargin(style.margin_bottom),
            .auto_left = isAutoMargin(style.margin_left),
        };
    }

    pub fn absoluteMargins(self: Placement, width: u32) !layout.Margins {
        return .{
            .top = try usedMargin(self.margin[0], width),
            .right = try usedMargin(self.margin[1], width),
            .bottom = try usedMargin(self.margin[2], width),
            .left = try usedMargin(self.margin[3], width),
        };
    }

    pub fn paintOrder(self: Placement) i64 {
        if (self.position == .static) return 0;
        const z = self.level orelse 0;
        return @as(i64, z) * 2 + 1;
    }
};

/// Admit only the occupied first-child edge of a passive, auto-height
/// ordinary block. These are the already filtered normal-flow members;
/// an absolute box can neither occupy the edge nor donate a margin.
pub fn allowPositionedLeadingStrut(blocks: []layout.Block, placements: []const Placement, source_slots: []const usize) void {
    for (placements) |place| {
        if (!place.position.outOfFlow()) continue;
        // Do not newly admit a page when an out-of-flow box still
        // needs a hypothetical normal-flow coordinate.
        if (place.position != .absolute or place.top == null or place.top.? != .px or
            place.left == null or place.left.? != .px or
            !isAutoPositionInset(place.bottom) or !isAutoPositionInset(place.right) or
            place.inline_static_block_start or place.owned_auto_port != null)
            return;
    }
    for (blocks, 0..) |owner, p| {
        if (!ordinaryStrutMember(owner, placements[source_slots[p]]) or
            owner.text.len != 0 or owner.content_height != null or owner.flow_parent != null or owner.margin.top != 0)
            continue;
        var child: ?usize = null;
        for (blocks[p + 1 ..], p + 1..) |member, i| {
            if (member.flow_parent != p) continue;
            if (child != null) {
                child = null;
                break;
            }
            child = i;
        }
        const i = child orelse continue;
        const member = blocks[i];
        if (!ordinaryStrutMember(member, placements[source_slots[i]]) or
            placements[source_slots[i]].position != .static or
            member.text.len != 0 or (member.content_height orelse 0) == 0 or member.margin.top <= 0 or member.margin.bottom != 0)
            continue;
        for (blocks[i + 1 ..]) |later| {
            if (later.flow_parent == i) break;
        } else {
            blocks[p].allow_nested_leading_margin = true;
        }
    }
}

fn ordinaryStrutMember(block: layout.Block, place: Placement) bool {
    return block.id != 0 and block.kind == .text and !block.flow_root and
        block.floating == null and block.clear_float == .none and block.columns == null and
        block.flex_row == null and !block.flex_item and block.flex_overflow == .visible and
        block.grid_template == null and block.grid_item == null and block.grid_owner == null and
        block.aspect_ratio == null and block.relative_height == null and
        block.min_height == null and block.max_height == null and
        block.owned_auto_column_gap == null and block.tab_role == .none and
        place.level == null and (place.position == .static or
        (place.position == .relative and isAutoPositionInset(place.top) and
            isAutoPositionInset(place.right) and isAutoPositionInset(place.bottom) and isAutoPositionInset(place.left)));
}

fn isAutoPositionInset(offset: ?cascade.Offset) bool {
    return offset == null or offset.? == .auto;
}

fn isAutoMargin(margin: ?cascade.MarginLength) bool {
    return if (margin) |m| m == .auto else false;
}

fn usedMargin(margin: ?cascade.MarginLength, width: u32) !i32 {
    return switch (margin orelse return 0) {
        .auto => 0,
        .px => |px| px,
        .px64 => error.UnsupportedFractionalMargin,
        .cqw => error.UnprovenContainerFrame,
        .ordinary_affine => error.UnsupportedMarginContainingBlock,
        .percent => |percent| blk: {
            const scaled = @as(i64, percent) * width;
            if (@mod(scaled, 100) != 0) return error.UnsupportedFractionalMargin;
            const px = @divExact(scaled, 100);
            if (@abs(px) > layout.max_viewport_axis) return error.UnsupportedMarginValue;
            break :blk @intCast(px);
        },
    };
}

pub const Insets = struct {
    before: ?i64,
    after: ?i64,

    fn available(self: Insets, dimension: u32, before_margin: i64, after_margin: i64) !u32 {
        const space = @max(0, @as(i64, dimension) - (self.before orelse 0) - (self.after orelse 0) -
            before_margin - after_margin);
        if (space > layout.max_viewport_axis) return error.UnsupportedPositionSize;
        return @intCast(space);
    }
};

pub const Axis = enum { horizontal, vertical };

pub fn uniformInsets(value: u32) layout.Insets {
    return .{ .top = value, .right = value, .bottom = value, .left = value };
}

/// CSS Positioned Layout §4: a preferred aspect ratio turns the auto
/// axis into the ratio-dependent size, rather than independently applying
/// stretch-fit to both axes. Empty positioned leaves have zero intrinsic
/// content contribution. Inset-modified stretch uses the original physical
/// padding box for percentage sizes and the inset-constrained available
/// space only to determine an otherwise automatic stretch axis.
fn resolveAbsoluteRatio(block: layout.Block, detached: *layout.Block, containing: layout.Rect, x: Insets, y: Insets, auto_x: bool, auto_y: bool, margin: layout.Margins, inline_edge: u32, block_edge: u32) !void {
    const ratio = block.aspect_ratio.?;
    if (block.kind != .text or block.text.len != 0 or block.stretch.any() or block.percent_padding.any() or
        block.fractional_width != null or block.intrinsic_width != null or block.rtl_containing or
        block.flex_item or block.flex_row != null or block.grid_template != null or
        block.columns != null or block.floating != null or block.flow_root)
        return error.UnsupportedAspectRatio;

    const px_x: ?layout.Width = if (block.content_width) |px| .{ .px = px } else if (block.relative_width) |pct| .{ .percent = pct } else null;
    const px_y: ?layout.Width = if (block.content_height) |px| .{ .px = px } else if (block.relative_height) |pct| .{ .percent = pct } else null;
    const ub = try layout.HeightBounds.resolve(block.min_width, block.max_width, containing.width, block.box_sizing, inline_edge);
    const vb = try layout.HeightBounds.resolve(block.min_height, block.max_height, containing.height, block.box_sizing, block_edge);
    var width = ub.definite(try layout.resolveHeightBound(px_x, containing.width, block.box_sizing, inline_edge));
    var height = vb.definite(try layout.resolveHeightBound(px_y, containing.height, block.box_sizing, block_edge));
    if (width == null and height == null) {
        if (auto_x and !auto_y) {
            height = vb.definite((try y.available(containing.height, margin.top, margin.bottom)) -| block_edge);
        } else if (!auto_x) {
            width = ub.definite((try x.available(containing.width, margin.left, margin.right)) -| inline_edge);
        } else {
            // Both axes have automatic insets and neither supplies a
            // size. Intrinsic contributions and ratio-coupled constraints
            // need a separate proof, even for a leaf with decorations.
            return error.UnsupportedAspectRatio;
        }
    }
    if (width == null)
        width = try layout.ratioTransfer(ratio, height.?, block_edge, inline_edge, block.box_sizing, true, ub)
    else if (height == null)
        height = try layout.ratioTransfer(ratio, width.?, inline_edge, block_edge, block.box_sizing, false, vb);

    detached.content_width = width.? + if (block.box_sizing == .border_box) inline_edge else 0;
    detached.content_height = height.? + if (block.box_sizing == .border_box) block_edge else 0;
    detached.relative_width = null;
    detached.relative_height = null;
    detached.min_width = null;
    detached.max_width = null;
    detached.min_height = null;
    detached.max_height = null;
    detached.aspect_ratio = null;
}

/// Absolute layout has an inset-modified available size, but percentage sizes
/// and margins retain the original containing block as their basis. Re-express
/// one auto axis in the authored box-sizing basis without changing the other axis.
pub fn sizeAbsolute(block: layout.Block, fallback_padding: u32, containing: layout.Rect, x: Insets, y: Insets, auto_x: bool, auto_y: bool, margin: layout.Margins) !layout.Block {
    const padding = block.padding orelse uniformInsets(fallback_padding);
    const border = block.border_edges orelse uniformInsets(block.border_width);
    const inline_edge = padding.left + padding.right + border.left + border.right;
    const block_edge = padding.top + padding.bottom + border.top + border.bottom;
    var detached = block;
    detached.margin = .{};
    detached.auto_margin = .{};
    if (block.aspect_ratio != null) {
        try resolveAbsoluteRatio(block, &detached, containing, x, y, auto_x, auto_y, margin, inline_edge, block_edge);
        return detached;
    }
    const stretch = block.stretch;
    if (stretch.any()) {
        if (block.kind != .text or block.flex_row != null or block.flex_item or
            block.grid_template != null or block.aspect_ratio != null or block.percent_padding.any())
            return error.UnsupportedStretchScope;
        if (stretch.inlineAxis()) {
            const available = try x.available(containing.width, margin.left, margin.right);
            const value = try layout.stretchValue(available, 0, 0, inline_edge, block.box_sizing);
            if (stretch.width) detached.content_width = value;
            if (stretch.min_width) detached.min_width = .{ .px = value };
            if (stretch.max_width) detached.max_width = .{ .px = value };
        }
        if (stretch.blockAxis()) {
            const available = try y.available(containing.height, margin.top, margin.bottom);
            const value = try layout.stretchValue(available, 0, 0, block_edge, block.box_sizing);
            if (stretch.height) detached.content_height = value;
            if (stretch.min_height) detached.min_height = .{ .px = value };
            if (stretch.max_height) detached.max_height = .{ .px = value };
        }
        detached.stretch = .{};
    }
    if (block.relative_width == null and detached.content_width == null) {
        const available = try x.available(containing.width, margin.left, margin.right);
        if (auto_x) {
            const contribution = try layout.intrinsicInlineSize(block);
            const content_available = available -| inline_edge;
            const used_64 = @min(contribution.max_64, @max(contribution.min_64, content_available * layout.subpixels_per_px));
            if (used_64 % layout.subpixels_per_px != 0) return error.UnsupportedPositionIntrinsicWidth;
            const used_px = used_64 / layout.subpixels_per_px;
            detached.content_width = used_px + if (block.box_sizing == .border_box) inline_edge else 0;
        } else {
            detached.content_width = if (block.box_sizing == .border_box) available else available -| inline_edge;
        }
    }
    if (detached.content_height == null and block.relative_height == null and !auto_y) {
        const available = try y.available(containing.height, margin.top, margin.bottom);
        detached.content_height = if (block.box_sizing == .border_box) available else available -| block_edge;
    }
    return detached;
}

pub fn axisOrigin(inset: Insets, dimension: u32, size: u32, before_margin: i64, after_margin: i64, auto_before: bool, auto_after: bool, auto_inset: bool, axis: Axis) !i64 {
    if (inset.before) |before| {
        if (!auto_inset and auto_before) {
            const remaining = @as(i64, dimension) - before - inset.after.? - size - after_margin;
            if (!auto_after) return before + remaining;
            if (axis == .horizontal and remaining < 0) return before;
            if (@mod(remaining, 2) != 0) return error.UnsupportedFractionalMargin;
            return before + @divExact(remaining, 2);
        }
        return before + before_margin;
    }
    return @as(i64, dimension) - (inset.after orelse return error.UnsupportedPositionStaticInset) - after_margin - size;
}

pub fn used(value: ?cascade.Offset, dimension: ?u32) !?i64 {
    const v = value orelse return null;
    return switch (v) {
        .auto => null,
        .px => |n| n,
        .percent => |percent| blk: {
            const size = dimension orelse break :blk null;
            const product = @as(i64, percent) * size;
            if (@mod(product, 100) != 0) return error.UnsupportedFractionalPosition;
            break :blk @divExact(product, 100);
        },
        .length_percentage => |length| blk: {
            if (length.percent != 0 and dimension == null) break :blk null;
            const n = length.px + length.percent * @as(f64, @floatFromInt(dimension orelse 0)) / 100;
            const px = @round(n);
            if (!std.math.isFinite(n) or @abs(n) > 32768 or @abs(px - n) > 1e-8)
                return error.UnsupportedFractionalPosition;
            break :blk @intFromFloat(px);
        },
    };
}

pub fn delta(before: ?i64, after: ?i64) i64 {
    return before orelse -(after orelse 0);
}

pub fn shift(box: *layout.Box, lines: []layout.Line, x_shift: i64, y_shift: i64, opt: layout.Options) !void {
    return shiftCore(box, lines, x_shift, y_shift, opt, false);
}

/// This ordinary replaced SVG carries no lines. Retain an already-used
/// fractional vertical parent phase independently of the clipping projection.
pub fn shiftOwnedSvgY64(box: *layout.Box, x_shift: i64, y_shift_64: i64, opt: layout.Options) !void {
    if (box.line_count != 0 or box.actionable or box.horizontal != null or box.precise != null or box.continuations != null)
        return error.UnsupportedPositionContainingBlock;
    const unit = layout.subpixels_per_px;
    var v = layout.VerticalGeometry.fromRect(box.rect);
    const x = @as(i64, box.rect.x) + x_shift;
    const y64 = @as(i64, v.y_64) + y_shift_64;
    if (x < 0 or x + box.rect.width > layout.max_viewport_axis or y64 < 0 or
        y64 + v.height_64 > @as(i64, layout.max_document_height) * unit)
        return error.UnsupportedPositionClipping;
    v.y_64 = @intCast(y64);
    box.rect = v.toRect(@intCast(x), box.rect.width);
    box.precise = v.optional();
    const clip = layout.clipVertical(box.rect, box.precise, opt.height, opt.scroll_y);
    box.visible = if (clip) |c| c.rect else null;
    box.visible_precise = if (clip) |c| c.precise else null;
    box.actionable = false;
}

pub fn shiftOwnedColumnItem(box: *layout.Box, lines: []layout.Line, x_shift: i64, y_shift: i64, opt: layout.Options) !void {
    return shiftCore(box, lines, x_shift, y_shift, opt, true);
}

fn shiftCore(box: *layout.Box, lines: []layout.Line, x_shift: i64, y_shift: i64, opt: layout.Options, preserve_inline: bool) !void {
    const unit = layout.subpixels_per_px;
    var v = box.precise orelse layout.VerticalGeometry.fromRect(box.rect);
    const x = @as(i64, box.rect.x) + x_shift;
    const y64 = @as(i64, v.y_64) + y_shift * unit;
    if (x < 0 or x + box.rect.width > layout.max_viewport_axis or y64 < 0 or
        y64 + v.height_64 > @as(i64, layout.max_document_height) * unit) return error.UnsupportedPositionClipping;
    v.y_64 = @intCast(y64);
    if (if (preserve_inline and box.horizontal != null) &box.horizontal.? else null) |h| {
        const x64 = @as(i64, h.x_px64) + x_shift * unit;
        if (x64 < 0 or x64 + h.width_px64 > @as(i64, layout.max_viewport_axis) * unit)
            return error.UnsupportedPositionClipping;
        h.x_px64 = @intCast(x64);
        box.rect = h.project(v);
    } else box.rect = v.toRect(@intCast(x), box.rect.width);
    box.precise = v.optional();
    const clipped = layout.clipVertical(box.rect, box.precise, opt.height, opt.scroll_y);
    box.visible = if (clipped) |c| c.rect else null;
    box.visible_precise = if (clipped) |c| c.precise else null;
    box.actionable = false;
    for (lines[box.first_line..][0..box.line_count]) |*line| {
        line.rect.x = @intCast(@as(i64, line.rect.x) + x_shift);
        line.rect.y = @intCast(@as(i64, line.rect.y) + y_shift);
        if (line.font) |*font| {
            font.x_64 = @intCast(@as(i64, font.x_64) + x_shift * unit);
            font.top_64 = @intCast(@as(i64, font.top_64) + y_shift * unit);
            font.baseline_64 += y_shift * unit;
        }
    }
}

test "absolute preferred ratio chooses the original containing block percentage basis" {
    const b = layout.Block{
        .id = 1,
        .text = "",
        .relative_height = 50,
        .aspect_ratio = .{ .wide = 2, .tall = 1 },
        .max_width = .{ .px = 90 },
        .box_sizing = .border_box,
        .padding = .{ .left = 5, .right = 5, .top = 3, .bottom = 3 },
    };
    const rect: layout.Rect = .{ .x = 0, .y = 0, .width = 300, .height = 120 };
    const detached = try sizeAbsolute(b, 0, rect, .{ .before = 20, .after = 45 }, .{ .before = 3, .after = 18 }, false, false, .{});
    try std.testing.expectEqual(@as(?u32, 90), detached.content_width);
    try std.testing.expectEqual(@as(?u32, 60), detached.content_height);
    try std.testing.expect(detached.relative_height == null and detached.aspect_ratio == null);
}

test "absolute preferred ratio transfers out of the only inset-definite axis" {
    const b = layout.Block{ .id = 1, .text = "", .aspect_ratio = .{ .wide = 2, .tall = 1 } };
    const rect: layout.Rect = .{ .x = 0, .y = 0, .width = 300, .height = 120 };
    const detached = try sizeAbsolute(b, 0, rect, .{ .before = null, .after = 5 }, .{ .before = 20, .after = 30 }, true, false, .{});
    try std.testing.expectEqual(@as(?u32, 140), detached.content_width);
    try std.testing.expectEqual(@as(?u32, 70), detached.content_height);
    try std.testing.expectError(error.UnsupportedAspectRatio, sizeAbsolute(b, 0, rect, .{ .before = null, .after = 5 }, .{ .before = 20, .after = null }, true, true, .{}));
}

test "source-attested root inline anchor uses the resolved body content edge and absolute document top" {
    const fixture: RootStaticInline = .{ .source = 12, .body_owner = .{ .explicit = 6 }, .top = 50, .width = 110, .height = 10 };
    const body: layout.Rect = .{ .x = 17, .y = 20, .width = 200, .height = 140 };
    const pad: layout.Insets = .{ .left = 7, .right = 3 };
    try std.testing.expectEqual(24, try fixture.atBodyContentStart(12, .{ .explicit = 6 }, body, pad, 190, 320));
    const absolute: layout.Rect = .{ .x = 24, .y = fixture.top, .width = fixture.width, .height = fixture.height };
    const first = layout.clipVertical(absolute, null, 48, 0);
    try std.testing.expect(first == null);
    const replay = layout.clipVertical(absolute, null, 48, 46);
    const clipped: layout.Rect = .{ .x = 24, .y = 4, .width = 110, .height = 10 };
    try std.testing.expectEqual(clipped, replay.?.rect);
    try std.testing.expectError(error.UnsupportedPositionStaticInset, fixture.atBodyContentStart(12, .implied_standards, body, pad, 190, 320));
    try std.testing.expectError(error.UnsupportedPositionStaticInset, fixture.atBodyContentStart(11, .{ .explicit = 6 }, body, pad, 190, 320));
    try std.testing.expectError(error.UnsupportedPositionStaticInset, fixture.atBodyContentStart(12, .{ .explicit = 6 }, body, pad, 191, 320));
    try std.testing.expectError(error.UnsupportedPositionStaticInset, fixture.atBodyContentStart(12, .{ .explicit = 6 }, body, .{ .left = std.math.maxInt(u32) }, 190, 320));
    var implied = fixture;
    implied.body_owner = .implied_standards;
    try std.testing.expectEqual(24, try implied.atBodyContentStart(12, .implied_standards, body, pad, 190, 320));
    var overflow = fixture;
    overflow.width = 297;
    try std.testing.expectError(error.UnsupportedPositionStaticInset, overflow.atBodyContentStart(12, .{ .explicit = 6 }, body, pad, 190, 320));
}

test "direct-body passive absolute stores exact CSS px64 and only snaps projected paint" {
    const owner: RootBody = .{ .explicit = 2 };
    const proof = RootFractionalOpaque.bind(5, owner, .{ .length_percentage = .{ .px = 239.17, .percent = 0 } }, .{ .length_percentage = .{ .px = 52.5, .percent = 0 } }, 5, 8).?;
    const unit = layout.subpixels_per_px;
    try std.testing.expectEqual(@as(u32, 239 * unit + 10), proof.x_64);
    try std.testing.expectEqual(@as(u32, 52 * unit + 32), proof.y_64);
    var natural: layout.Box = .{
        .id = 5,
        .rect = .{ .x = 0, .y = 0, .width = 5, .height = 8 },
        .visible = null,
        .first_line = 0,
        .line_count = 0,
        .actionable = false,
    };
    const options: layout.Options = .{ .width = 320, .height = 48, .scroll_y = 46 };
    const untouched = natural;
    try std.testing.expectError(error.UnsupportedFractionalPosition, proof.place(.implied_standards, &natural, options));
    try std.testing.expectEqualDeep(untouched, natural);
    try proof.place(owner, &natural, options);
    try std.testing.expectEqual(@as(u32, 239 * unit + 10), natural.horizontal.?.x_px64);
    try std.testing.expectEqual(@as(u32, 52 * unit + 32), natural.precise.?.y_64);
    try std.testing.expectEqual(@as(u32, 6 * unit + 32), natural.visible_precise.?.y_64);
    try std.testing.expectEqual(layout.Rect{ .x = 239, .y = 53, .width = 5, .height = 8 }, natural.precise.?.snapRect(natural.rect.x, natural.rect.width));

    try std.testing.expect(RootFractionalOpaque.bind(5, owner, .{ .length_percentage = .{ .px = -0.5, .percent = 0 } }, .{ .px = 5 }, 5, 8) == null);
    try std.testing.expect(RootFractionalOpaque.bind(5, owner, .{ .length_percentage = .{ .px = 2.5, .percent = 0.5 } }, .{ .px = 5 }, 5, 8) == null);
    try std.testing.expect(RootFractionalOpaque.bind(5, owner, .{ .px = 2 }, .{ .px = 5 }, 5, 8) == null);
    try std.testing.expect(RootFractionalOpaque.bind(5, owner, .{ .auto = {} }, .{ .px = 5 }, 5, 8) == null);
}

test "detached passive fractional width remains typed and snaps after the actual source offset" {
    const owner: RootBody = .implied_standards;
    const authored: layout.FractionalWidth = .{ .significand = 575, .scale = 1, .unit = .px };
    const box: layout.Block = .{ .id = 5, .text = "", .fractional_width = authored, .content_height = 8 };
    const p = RootFractionalOpaque.bindFractionalWidth(5, owner, .{ .length_percentage = .{ .px = 64.5, .percent = 0 } }, .{ .px = 4 }, authored, 8).?;
    const detached = try p.detachFractionalWidth(box, .{});
    try std.testing.expect(detached.content_width == null);
    try std.testing.expectEqualDeep(authored, detached.fractional_width.?);
    var reversed = authored;
    reversed.unit = .percent;
    try std.testing.expect(RootFractionalOpaque.bindFractionalWidth(5, owner, .{ .px = 64 }, .{ .px = 4 }, reversed, 8) == null);
    try std.testing.expectError(error.UnsupportedFractionalPosition, p.detachFractionalWidth(box, .{ .left = 1 }));
    const opt: layout.Options = .{ .width = 200, .height = 100, .outer = 0, .padding = 0, .gap = 0 };
    var result: [1]layout.Box = undefined;
    var no_lines: [0]layout.Line = .{};
    _ = try layout.layout(&.{detached}, opt, &result, &no_lines);
    const u = layout.subpixels_per_px;
    try std.testing.expectEqual(57 * u + u / 2, result[0].horizontal.?.width_px64);
    try p.place(owner, &result[0], opt);
    try std.testing.expectEqual(64 * u + u / 2, result[0].horizontal.?.x_px64);
    try std.testing.expectEqual(layout.Rect{ .x = 65, .y = 4, .width = 57, .height = 8 }, result[0].rect);
}

test "one border owns an explicitly zero content axis and all stock phases" {
    const body: RootBody = .implied_standards;
    const u = layout.subpixels_per_px;
    const opt: layout.Options = .{ .width = 320, .height = 200, .scroll_y = 46 };
    const horizontal = RootBorderBand.bind(10, body, null, .{ .length_percentage = .{ .px = 64.5, .percent = 0 } }, .bottom, 72, 0, 5).?;
    const at = try horizontal.origin(body, .{ .x = 17, .y = 17, .width = 240, .height = 120 }, .{ .left = 11, .right = 9 }, 220, opt);
    try std.testing.expectEqual(28 * u, at.x_64);
    var natural: layout.Box = .{ .id = 10, .rect = .{ .x = 0, .y = 0, .width = 72, .height = 5 }, .visible = null, .first_line = 0, .line_count = 0, .actionable = false };
    try horizontal.place(&natural, at, opt);
    try std.testing.expectEqual(64 * u + u / 2, natural.precise.?.y_64);
    try std.testing.expectEqual(layout.Rect{ .x = 28, .y = 65, .width = 72, .height = 5 }, try horizontal.documentPaint(natural));
    try std.testing.expectEqual(18 * u + u / 2, natural.visible_precise.?.y_64);
    try std.testing.expect(RootBorderBand.bind(10, body, .{ .px = 0 }, .{ .px = 0 }, .left, 3, 72, 5) == null);
    try std.testing.expect(RootBorderBand.bind(10, body, .{ .px = 0 }, .{ .percent = 10 }, .left, 0, 72, 5) == null);
    try std.testing.expectError(error.UnsupportedPositionScope, horizontal.origin(.{ .explicit = 3 }, null, .{}, 220, opt));
}
