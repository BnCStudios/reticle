//! Pages as PDF.
//!
//! - document: the objects of a file; content: drawing operators; breaks: where pages end
//! - plan: what each render command changes; painter: one page from the commands that it shows
//! - box: backgrounds, shadows, borders, pictures; text: letters; links: where links are and lead
//! - pictures: pixels, also for what has no other form; fonts, subset: fonts with the glyphs in use
//!
//! Text stays text, and boxes stay shapes. Gradients, blurred shadows, filters and uneven round borders
//! become pictures of that part. The same page always gives the same bytes.

const std = @import("std");
const layout = @import("layout");
const render = @import("render");
const breaks = @import("breaks.zig");
const content = @import("content.zig");
const document_mod = @import("document.zig");
const links = @import("links.zig");
const painter_mod = @import("painter.zig");
const plan = @import("plan.zig");

const Allocator = std.mem.Allocator;
const Document = document_mod.Document;

pub const Target = links.Target;
pub const Resolver = links.Resolver;
pub const Error = error{ OutOfMemory, WriteFailed, PdfTooLarge, InvalidPaper, InvalidDimensions } || layout.LayoutError;

/// In points, of which an inch has 72.
pub const Paper = struct {
    width: f32,
    height: f32,

    pub const a4: Paper = .{ .width = 595.276, .height = 841.89 };
    pub const letter: Paper = .{ .width = 612, .height = 792 };

    pub fn turned(self: Paper) Paper {
        return .{ .width = self.height, .height = self.width };
    }
};

/// In points.
pub const Margins = struct {
    top: f32 = 28.8,
    right: f32 = 28.8,
    bottom: f32 = 28.8,
    left: f32 = 28.8,

    pub fn all(width: f32) Margins {
        return .{ .top = width, .right = width, .bottom = width, .left = width };
    }
};

/// What a page has to be in PDF.
const largest_paper = 14400;
/// How far a page that is too wide shrinks to fit, as in Chrome.
const most_shrunk = 2;

pub const Options = struct {
    paper: Paper = .a4,
    margins: Margins = .{},
    /// Whether to paint what lies behind text: colours, pictures and shadows of boxes.
    background: bool = true,
    title: []const u8 = "",
    /// Without it only links within the document lead somewhere.
    links: ?Resolver = null,
    max_pages: usize = 2000,
    max_bytes: u64 = 1 << 30,

    /// The window that a document has to be laid out for, so that one CSS pixel becomes `scale` / 96 inches.
    pub fn window(self: *const Options, scale: f32) error{InvalidPaper}!struct { width: u32, height: u32 } {
        const inside = try self.content();
        if (!(scale > 0)) return error.InvalidPaper;
        const pixel = 0.75 * scale;
        const most: f32 = @floatFromInt(render.pipeline.max_viewport_dim);
        const width = @round(inside.width / pixel);
        const height = @floor(inside.height / pixel);
        if (width > most or height > most) return error.InvalidPaper;
        return .{ .width = @intFromFloat(@max(width, 1)), .height = @intFromFloat(@max(height, 1)) };
    }

    /// What the margins leave.
    fn content(self: *const Options) error{InvalidPaper}!Paper {
        for ([_]f32{ self.paper.width, self.paper.height }) |side| if (!(side >= 1 and side <= largest_paper)) return error.InvalidPaper;
        const m = self.margins;
        for ([_]f32{ m.top, m.right, m.bottom, m.left }) |side| if (!(side >= 0)) return error.InvalidPaper;
        const inside: Paper = .{ .width = self.paper.width - m.left - m.right, .height = self.paper.height - m.top - m.bottom };
        return if (inside.width >= 1 and inside.height >= 1) inside else error.InvalidPaper;
    }
};

pub const Result = struct {
    pages: usize,
    /// Whether something is missing because the document was too long, or too much of it had to be painted.
    truncated: bool,
};

/// Writes the whole document to `out`. The width of its window fills the width of the paper. The page is
/// the same afterwards, unless it runs out of memory; then it has to be made again.
pub fn write(gpa: Allocator, page: *render.PageContext, options: Options, out: *std.Io.Writer) Error!Result {
    const whole: render.picture.Whole = try .show(page);
    const result = writeShown(gpa, page, options, whole.root.geom.padding.w, out);
    try whole.restore();
    return result;
}

fn writeShown(gpa: Allocator, page: *const render.PageContext, options: Options, window: f32, out: *std.Io.Writer) Error!Result {
    const inside = try options.content();
    const size = page.tree.nodes.items[page.tree.root].geom.border;
    const width = std.math.clamp(@ceil(size.w - 0.5), @max(1, window), @max(1, window) * most_shrunk);
    const unit = inside.width / width;
    const page_height = @max(1, inside.height / unit);

    var arena: std.heap.ArenaAllocator = .init(gpa);
    defer arena.deinit();
    const places = try gpa.alloc(plan.Place, page.render_list.commands.items.len);
    defer gpa.free(places);
    var wholes: std.ArrayList(breaks.Whole) = .empty;
    defer wholes.deinit(gpa);
    try plan.make(gpa, page, places, page_height / 8, &wholes);
    const pages = try breaks.find(gpa, size.h, @floor(page_height), std.math.clamp(options.max_pages, 1, 1 << 20), wholes.items);
    defer gpa.free(pages.edges);

    var doc: Document = try .init(gpa, out, options.max_bytes);
    defer doc.deinit();
    const fonts = try doc.reserve();
    const states = try doc.reserve();
    const parent = try doc.reserve();
    const sheets = try arena.allocator().alloc(document_mod.Ref, pages.count());
    for (sheets) |*sheet| sheet.* = try doc.reserve();

    var painter: painter_mod.Painter = .{
        .gpa = gpa,
        .arena = arena.allocator(),
        .doc = &doc,
        .page = page,
        .places = places,
        .background = options.background,
        .fonts = if (page.fonts) |library| .{ .library = library } else null,
        .fonts_ref = fonts,
        .states_ref = states,
        .content = .{ .gpa = gpa },
    };
    defer painter.deinit();
    var text: std.ArrayList(u8) = .empty;
    defer text.deinit(gpa);
    var targets: Targets = .{ .arena = arena.allocator(), .page = page, .resolver = options.links };
    // Points from the lower left corner of the paper to pixels from the top left corner of what it shows.
    const base: render.Affine2D = .{ .a = unit, .d = -unit, .e = options.margins.left, .f = options.paper.height - options.margins.top };

    for (sheets, 0..) |sheet, i| {
        painter.content.bytes.clearRetainingCapacity();
        try painter.content.matrix(base, "cm");
        try painter.show(pages.edges[i], pages.edges[i + 1], width, page_height);
        const drawing = try doc.reserve();
        try doc.stream(drawing, "", painter.content.bytes.items);
        text.clearRetainingCapacity();
        try text.print(gpa, "<</Type/Page/Parent {f}/MediaBox[0 0 ", .{parent});
        for ([_]f32{ options.paper.width, options.paper.height }) |side| {
            try content.appendNumber(gpa, &text, side, 3);
            try text.append(gpa, ' ');
        }
        try text.print(gpa, "]/Contents {f}/Group<</S/Transparency/CS/DeviceRGB/I true>>", .{drawing});
        try painter.resources(&text);
        if (painter.links.items.len > 0) {
            try text.appendSlice(gpa, "/Annots[");
            for (painter.links.items) |area| {
                const target = try targets.of(area.link) orelse continue;
                try text.appendSlice(gpa, "<</Type/Annot/Subtype/Link/F 4/Border[0 0 0]/Rect[");
                try appendRect(gpa, &text, base.transformRectBounds(area.rect));
                switch (target) {
                    .address => |address| {
                        try text.appendSlice(gpa, "]/A<</S/URI/URI");
                        try links.appendAddress(gpa, &text, address);
                        try text.appendSlice(gpa, ">>>>");
                    },
                    .y => |y| {
                        const at = pages.at(y);
                        try text.print(gpa, "]/Dest[{f}/XYZ null ", .{sheets[at]});
                        try content.appendNumber(gpa, &text, base.apply(0, @max(0, y - pages.edges[at])).y, 3);
                        try text.appendSlice(gpa, " null]>>");
                    },
                }
            }
            try text.append(gpa, ']');
        }
        try text.appendSlice(gpa, ">>");
        try doc.object(sheet, text.items);
    }

    try painter.finish();
    text.clearRetainingCapacity();
    try text.appendSlice(gpa, "<</Type/Pages/Kids[");
    for (sheets) |sheet| try text.print(gpa, "{f} ", .{sheet});
    try text.print(gpa, "]/Count {d}>>", .{sheets.len});
    try doc.object(parent, text.items);

    text.clearRetainingCapacity();
    try text.print(gpa, "<</Type/Catalog/Pages {f}", .{parent});
    if (languageOf(page)) |language| try text.print(gpa, "/Lang({s})", .{language});
    if (options.title.len > 0) try text.appendSlice(gpa, "/ViewerPreferences<</DisplayDocTitle true>>");
    try text.appendSlice(gpa, ">>");
    const root = try doc.reserve();
    try doc.object(root, text.items);

    text.clearRetainingCapacity();
    try text.appendSlice(gpa, "<</Producer(reticle)");
    if (options.title.len > 0) {
        try text.appendSlice(gpa, "/Title");
        try document_mod.textString(gpa, &text, options.title[0..@min(options.title.len, 4096)]);
    }
    try text.appendSlice(gpa, ">>");
    const info = try doc.reserve();
    try doc.object(info, text.items);
    try doc.finish(root, info);
    return .{ .pages = sheets.len, .truncated = pages.truncated or painter.truncated };
}

/// Its two corners.
fn appendRect(gpa: Allocator, out: *std.ArrayList(u8), rect: layout.Rect) error{OutOfMemory}!void {
    for ([_]f32{ rect.x, rect.y, rect.x + rect.w, rect.y + rect.h }) |side| {
        try content.appendNumber(gpa, out, side, 3);
        try out.append(gpa, ' ');
    }
}

fn languageOf(page: *const render.PageContext) ?[]const u8 {
    const language = page.doc.getAttr(page.doc.html_id, "lang") orelse return null;
    if (language.len == 0 or language.len > 64) return null;
    for (language) |c| if (!std.ascii.isAlphanumeric(c) and c != '-') return null;
    return language;
}

/// Where links lead, each looked up once.
const Targets = struct {
    arena: Allocator,
    page: *const render.PageContext,
    resolver: ?Resolver,
    known: std.AutoHashMapUnmanaged(u32, ?Known) = .empty,
    /// Where the elements with a name are.
    names: ?std.StringHashMapUnmanaged(layout.NodeId) = null,

    const Known = union(enum) { address: []const u8, y: f32 };

    fn of(self: *Targets, link: u32) error{OutOfMemory}!?Known {
        const entry = try self.known.getOrPut(self.arena, link);
        if (!entry.found_existing) {
            entry.value_ptr.* = null;
            entry.value_ptr.* = try self.find(link);
        }
        return entry.value_ptr.*;
    }

    fn find(self: *Targets, link: u32) error{OutOfMemory}!?Known {
        const href = std.mem.trim(u8, self.page.doc.getAttr(link, "href") orelse return null, " \t\r\n\x0c");
        const target: Target = if (href.len > 0 and href[0] == '#') .{ .place = href[1..] } else blk: {
            const resolver = self.resolver orelse return null;
            break :blk (resolver.resolve(resolver.ctx, self.arena, href) catch |err| return if (err == error.OutOfMemory) error.OutOfMemory else null) orelse return null;
        };
        switch (target) {
            .address => |address| return if (links.isAllowed(address)) .{ .address = address } else null,
            .place => |name| {
                if (name.len == 0) return .{ .y = 0 };
                const plain = std.Uri.percentDecodeInPlace(try self.arena.dupe(u8, name));
                const box = try self.boxOf(plain) orelse return if (std.ascii.eqlIgnoreCase(name, "top")) .{ .y = 0 } else null;
                return .{ .y = self.page.tree.nodes.items[box].geom.border.y };
            },
        }
    }

    fn boxOf(self: *Targets, name: []const u8) error{OutOfMemory}!?layout.NodeId {
        if (self.names == null) {
            var names: std.StringHashMapUnmanaged(layout.NodeId) = .empty;
            for (self.page.layout_to_dom.items, 0..) |node, box| {
                if (node >= self.page.doc.nodes.items.len) continue;
                const own = self.page.doc.getAttr(node, "id") orelse self.page.doc.getAttr(node, "name") orelse continue;
                const known = try names.getOrPut(self.arena, own);
                if (!known.found_existing) known.value_ptr.* = @intCast(box);
            }
            self.names = names;
        }
        return self.names.?.get(name);
    }
};

test {
    _ = breaks;
    _ = content;
    _ = document_mod;
    _ = links;
    _ = @import("subset.zig");
    _ = @import("text.zig");
}
