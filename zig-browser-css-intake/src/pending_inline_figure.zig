//! Geometry producer for a proved ordinary zero-edge Figure with one inline
//! literal-source replaced child whose bytes have not arrived. Never enrolls
//! or fetches a route and cannot create a completed frame. The caller owns
//! DOM/CSS provenance, real source chain, document revision and response state.
const std = @import("std");
const layout = @import("layout");
const cascade = @import("cascade");
const unit = layout.subpixels_per_px;

pub const Error = error{ UnprovedPendingLiteralFigureSource, UnprovedPendingLiteralFigureGeometry };

pub const Authored = struct {
    figure: u32,
    image: u32,
    direct_parent: u32,
    /// An already-normalized, exact root path from the sole authored src.
    /// It is not an HTML URL resolution service or a srcset descriptor.
    literal_route: []const u8,
    width: u16,
    height: u16,
};

pub const LineStrut = struct { above_64: u32, below_64: u32 };

pub const Prepared = struct {
    authored: Authored,
    fit: layout.OrdinaryRasterFigure,

    pub fn initialize(author: Authored, source_owned_strut: LineStrut) Error!Prepared {
        if (author.direct_parent == 0 or author.figure <= author.direct_parent or author.image <= author.figure or
            author.literal_route.len > 512 or !cascade.StaticBackground.rootResourcePath(author.literal_route) or
            !std.mem.endsWith(u8, author.literal_route, ".png") or
            author.width == 0 or author.height == 0 or author.width > 1536 or author.height > 1536)
            return error.UnprovedPendingLiteralFigureSource;
        const line = std.math.add(u32, source_owned_strut.above_64, source_owned_strut.below_64) catch
            return error.UnprovedPendingLiteralFigureGeometry;
        if (line == 0 or line > 128 * unit)
            return error.UnprovedPendingLiteralFigureGeometry;
        return .{ .authored = author, .fit = .{
            .width = author.width,
            .height = author.height,
            .strut_above_64 = source_owned_strut.above_64,
            .strut_below_64 = source_owned_strut.below_64,
        } };
    }

    /// The compositor's native final, exact principal content box owns the
    /// child origin. The broker consumes only the returned real child box;
    /// the Figure's trailing strut stays in layout and isn't image ink.
    pub fn bind(
        self: *const Prepared,
        viewport: layout.Options,
        final: layout.Box,
        proven_parent: u32,
        proven_child: u32,
        same_route: []const u8,
    ) Error!Placed {
        if (viewport.scroll_y != 0 or final.id != self.authored.figure or
            proven_parent != self.authored.direct_parent or proven_child != self.authored.image or
            !std.mem.eql(u8, self.authored.literal_route, same_route) or final.visible != null or
            final.actionable or final.continuations != null or final.line_count != 0 or final.visible_text_overflow)
            return error.UnprovedPendingLiteralFigureGeometry;
        const horizontal = final.horizontal orelse layout.HorizontalGeometry{
            .x_px64 = std.math.mul(u32, final.rect.x, unit) catch return error.UnprovedPendingLiteralFigureGeometry,
            .width_px64 = std.math.mul(u32, final.rect.width, unit) catch return error.UnprovedPendingLiteralFigureGeometry,
            .content_px64 = std.math.mul(u32, final.rect.width, unit) catch return error.UnprovedPendingLiteralFigureGeometry,
        };
        const vertical = final.precise orelse layout.VerticalGeometry{
            .y_64 = std.math.mul(u32, final.rect.y, unit) catch return error.UnprovedPendingLiteralFigureGeometry,
            .height_64 = std.math.mul(u32, final.rect.height, unit) catch return error.UnprovedPendingLiteralFigureGeometry,
        };
        if (horizontal.width_px64 != horizontal.content_px64 or
            @as(u64, horizontal.x_px64) + horizontal.width_px64 > std.math.maxInt(u32) - unit or
            @as(u64, vertical.y_64) + vertical.height_64 > std.math.maxInt(u32) - unit)
            return error.UnprovedPendingLiteralFigureGeometry;
        const used = self.fit.used(horizontal.content_px64) catch return error.UnprovedPendingLiteralFigureGeometry;
        const viewport_end = @as(u64, viewport.height) * unit;
        if (used.line_64 != vertical.height_64 or !std.meta.eql(horizontal.project(vertical), final.rect) or
            @min(@as(u64, vertical.y_64), @as(u64, final.rect.y) * unit) < viewport_end)
            return error.UnprovedPendingLiteralFigureGeometry;
        const child_x = std.math.add(u32, horizontal.x_px64, used.x_64) catch return error.UnprovedPendingLiteralFigureGeometry;
        const child_y = std.math.add(u32, vertical.y_64, used.y_64) catch return error.UnprovedPendingLiteralFigureGeometry;
        const h: layout.HorizontalGeometry = .{ .x_px64 = child_x, .width_px64 = used.width_64, .content_px64 = used.width_64 };
        const v: layout.VerticalGeometry = .{ .y_64 = child_y, .height_64 = used.height_64 };
        return .{
            .figure = self.authored.figure,
            .literal_route = self.authored.literal_route,
            .width_attr = self.authored.width,
            .height_attr = self.authored.height,
            .child = .{
                .id = self.authored.image,
                .horizontal = h,
                .precise = v,
                .rect = h.project(v),
                .visible = null,
                .first_line = 0,
                .line_count = 0,
                .actionable = false,
            },
        };
    }
};

pub const Placed = struct {
    figure: u32,
    literal_route: []const u8,
    width_attr: u16,
    height_attr: u16,
    child: layout.Box,
};

test "literal reserve reuses exact fractional inline Figure, not its full line height" {
    const leaf = try Prepared.initialize(.{
        .figure = 21,
        .image = 23,
        .direct_parent = 17,
        .literal_route = "/art/test.png",
        .width = 40,
        .height = 15,
    }, .{ .above_64 = 15 * unit, .below_64 = 5 * unit });
    const h: layout.HorizontalGeometry = .{ .x_px64 = 12 * unit, .width_px64 = 32 * unit + 32, .content_px64 = 32 * unit + 32 };
    const v: layout.VerticalGeometry = .{ .y_64 = 800 * unit + 11, .height_64 = 20 * unit };
    const box: layout.Box = .{
        .id = 21,
        .horizontal = h,
        .precise = v,
        .rect = h.project(v),
        .visible = null,
        .first_line = 0,
        .line_count = 0,
        .actionable = false,
    };
    const placed = try leaf.bind(.{ .width = 1280, .height = 800 }, box, 17, 23, "/art/test.png");
    try std.testing.expectEqual(@as(u32, 780), placed.child.precise.?.height_64);
    try std.testing.expectEqual(v.y_64 + 180, placed.child.precise.?.y_64);
    try std.testing.expectEqual(@as(u32, 23), placed.child.id);
    try std.testing.expectError(error.UnprovedPendingLiteralFigureGeometry, leaf.bind(.{ .width = 1280, .height = 801 }, box, 17, 23, "/art/test.png"));
    try std.testing.expectError(error.UnprovedPendingLiteralFigureGeometry, leaf.bind(.{ .width = 1280, .height = 800, .scroll_y = 1 }, box, 17, 23, "/art/test.png"));
    try std.testing.expectError(error.UnprovedPendingLiteralFigureGeometry, leaf.bind(.{ .width = 1280, .height = 800 }, box, 17, 23, "/art/other.png"));
    try std.testing.expectError(error.UnprovedPendingLiteralFigureGeometry, leaf.bind(.{ .width = 1280, .height = 800 }, box, 16, 23, "/art/test.png"));
}
