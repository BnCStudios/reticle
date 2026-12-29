//! Which part of the document each render command changes, from top to bottom, so that a page paints only
//! what it shows and nothing is cut that should not be.

const std = @import("std");
const layout = @import("layout");
const render = @import("render");
const breaks = @import("breaks.zig");

const Allocator = std.mem.Allocator;
const Rect = layout.Rect;

pub const Place = struct {
    top: f32 = std.math.inf(f32),
    bottom: f32 = -std.math.inf(f32),
    /// Where what this command begins ends: its last command.
    end: u32 = 0,

    pub fn isBetween(self: Place, top: f32, bottom: f32) bool {
        return self.top < bottom and self.bottom > top;
    }

    fn include(self: *Place, other: Place) void {
        self.top = @min(self.top, other.top);
        self.bottom = @max(self.bottom, other.bottom);
    }
};

const Open = struct {
    index: usize,
    matrix: render.Affine2D,
    clip: Place,
};

/// Fills `places`, one for each command, and adds what has to stay whole: lines, pictures and
/// boxes that are no higher than `small`, as cells of a table are.
pub fn make(gpa: Allocator, page: *const render.PageContext, places: []Place, small: f32, wholes: *std.ArrayList(breaks.Whole)) error{OutOfMemory}!void {
    const commands = page.render_list.commands.items;
    var open: std.ArrayList(Open) = .empty;
    defer open.deinit(gpa);
    for (commands, places, 0..) |*command, *place, i| {
        place.* = .{ .end = @intCast(commands.len) };
        const last: Open = open.getLastOrNull() orelse .{ .index = 0, .matrix = .identity, .clip = .{ .top = -std.math.inf(f32), .bottom = std.math.inf(f32) } };
        switch (command.kind) {
            .push_transform => try open.append(gpa, .{ .index = i, .matrix = last.matrix.multiply(command.matrix), .clip = last.clip }),
            .push_clip => {
                const own = spanOf(last.matrix, command.rect);
                try open.append(gpa, .{ .index = i, .matrix = last.matrix, .clip = common(last.clip, own) });
            },
            .push_layer => try open.append(gpa, .{ .index = i, .matrix = last.matrix, .clip = last.clip }),
            .pop_transform, .pop_clip, .pop_layer => {
                const begun = open.pop() orelse continue;
                const all = &places[begun.index];
                all.end = @intCast(i);
                if (all.top <= all.bottom) {
                    const filters = commands[begun.index].filters;
                    const more: f32 = @floatFromInt(filters.extraPadPx());
                    all.top -= more;
                    all.bottom += more;
                    if (open.items.len > 0) places[open.items[open.items.len - 1].index].include(all.*);
                }
            },
            else => {
                const span = common(last.clip, spanOf(last.matrix, painted(page, command)));
                if (!(span.top <= span.bottom)) continue;
                place.top = span.top;
                place.bottom = span.bottom;
                if (open.items.len > 0) places[last.index].include(place.*);
                const rect = switch (command.kind) {
                    .draw_image => command.rect,
                    .draw_text => lineOf(command, 0.9, 0.1),
                    else => if (command.rect.h > small) continue else inner(command.rect),
                };
                const whole = common(last.clip, spanOf(last.matrix, rect));
                if (whole.top < whole.bottom) try wholes.append(gpa, .{ .top = whole.top, .bottom = whole.bottom });
            },
        }
    }
    for (open.items, 0..) |begun, i| {
        // Without an end it paints until the last command.
        const all = places[begun.index];
        for (open.items[0..i]) |outer| places[outer.index].include(all);
    }
}

fn spanOf(matrix: render.Affine2D, rect: Rect) Place {
    const all = matrix.transformRectBounds(rect);
    return .{ .top = all.y, .bottom = all.y + all.h };
}

fn common(a: Place, b: Place) Place {
    return .{ .top = @max(a.top, b.top), .bottom = @min(a.bottom, b.bottom) };
}

/// Cells share a border, but the next one may still start on another page.
fn inner(rect: Rect) Rect {
    return .{ .x = rect.x, .y = rect.y, .w = rect.w, .h = rect.h - @min(rect.h / 2, 4) };
}

/// A line of text as high as its letters usually are, not as fonts say.
fn lineOf(command: *const render.RenderCommand, above: f32, below: f32) Rect {
    if (command.line.isVertical()) return command.rect;
    const size = command.font.size;
    return .{ .x = command.rect.x, .y = command.baseline - above * size, .w = command.rect.w, .h = (above + below) * size };
}

/// What a command can change without its transforms and clips. Text counts a little less, so that a
/// page shows no lines that belong to the ones beside it.
fn painted(page: *const render.PageContext, command: *const render.RenderCommand) Rect {
    const extra = page.nodeExtra(command.node_id);
    switch (command.kind) {
        .draw_text => return lineOf(command, 0.65, 0.05),
        .fill_rect, .rounded_rect => {
            const ex = extra orelse return command.rect;
            var by: f32 = 0;
            for (page.getShadows(ex.shadows)) |shadow| if (!shadow.inset) {
                by = @max(by, shadowReach(shadow) + @max(@abs(shadow.offset_x), @abs(shadow.offset_y)));
            };
            return grown(command.rect, by);
        },
        .stroke_outline => return grown(command.rect, if (extra) |ex| ex.outline.outerExtent() else command.stroke_width),
        else => return command.rect,
    }
}

/// How far a shadow without an offset stands out of its box.
pub fn shadowReach(shadow: render.BoxShadow) f32 {
    return @max(0, shadow.spread_radius) + 2 * shadow.blur_radius + 2;
}

pub fn grown(rect: Rect, by: f32) Rect {
    return .{ .x = rect.x - by, .y = rect.y - by, .w = rect.w + 2 * by, .h = rect.h + 2 * by };
}
