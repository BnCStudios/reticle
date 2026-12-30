//! Pages whose numbers are larger than any screen, or no numbers at all.

const std = @import("std");
const css = @import("css");
const font = @import("font");
const render = @import("render");
const testing = std.testing;

/// Every kind of box and of painting, each with the class `x`.
const body =
    \\<div class=x>ab <span class=x>cd</span></div>
    \\<div class=x style="display:flex"><p class=x>ab</p><p>cd</p></div>
    \\<div class=x style="display:grid"><p class=x>ab</p><p>cd</p></div>
    \\<span class=x style="display:inline-grid;position:relative;align-items:center"><p class=x>ab</p><b class=x style="position:absolute;inset:0;justify-self:end">b</b><b class=x style="position:absolute">b</b></span>
    \\<span class=x style="display:inline-flex;position:relative;justify-content:center"><p class=x>ab</p><b class=x style="position:absolute">b</b></span>
    \\<div class=x style="position:absolute">ab</div><div class=x style="float:left">ab</div>
    \\<table class=x><tr class=x><td class=x>a<td>b</table>
    \\<textarea class=x>你a</textarea><input class=x value=a>
    \\<svg class=x width=20 height=20><circle cx=5 cy=5 r=5 /></svg>
;

const style =
    \\<!doctype html><style>html,body{margin:0;font-family:Shapes}
    \\div,p{border:1px dashed red;border-radius:3px;background:linear-gradient(red,blue);box-shadow:1px 1px 2px red}
    \\
;

const Painter = struct {
    file: []u8,
    fonts: font.Library,

    fn init() !Painter {
        const file = try font.synthetic.build(testing.allocator, .{ .capitals = true });
        errdefer testing.allocator.free(file);
        var fonts: font.Library = .init(testing.allocator, .{});
        errdefer fonts.deinit();
        try fonts.addBytes(file);
        return .{ .file = file, .fonts = fonts };
    }

    fn deinit(self: *Painter) void {
        self.fonts.deinit();
        testing.allocator.free(self.file);
    }

    /// The page may paint anything, but it has to come to an end.
    fn paint(self: *Painter, html: []const u8) !void {
        errdefer std.debug.print("page: {s}\n", .{html});
        var page = try render.renderPage(testing.allocator, html, .{ .viewport_width = 48, .viewport_height = 32, .fonts = &self.fonts });
        page.deinit();
    }

    fn declare(self: *Painter, property: []const u8, value: []const u8) !void {
        const html = try std.fmt.allocPrint(testing.allocator, "{s}.x{{{s}:{s}}}</style>{s}", .{ style, property, value, body });
        defer testing.allocator.free(html);
        try self.paint(html);
    }
};

test "a page may give every property a number without sense" {
    var painter: Painter = try .init();
    defer painter.deinit();
    const values = [_][]const u8{
        "2e9px",                "-2e9px",                "3e38px",          "1e-40px",
        "calc(infinity * 1px)", "calc(-infinity * 1px)", "calc(NaN * 1px)", "3e38",
        "-3e38",                "99999999999",           "3e38%",
    };
    for (css.properties.names) |property| for (values) |value| {
        const supports = css.properties.find(property).?.supports orelse continue;
        if (supports(value)) try painter.declare(property, value);
    };
}

test "a page may give functions and lists numbers without sense" {
    var painter: Painter = try .init();
    defer painter.deinit();
    const templates = [_][2][]const u8{
        .{ "transform", "translate(#px, #px)" },
        .{ "transform", "scale(#) rotate(#deg) skew(#deg)" },
        .{ "transform", "matrix(#, #, #, #, #, #)" },
        .{ "filter", "blur(#px) brightness(#) hue-rotate(#deg)" },
        .{ "filter", "drop-shadow(#px #px 3px red) contrast(#)" },
        .{ "box-shadow", "#px #px #px #px red, inset #px #px 4px #px blue" },
        .{ "text-shadow", "#px #px #px red" },
        .{ "border-radius", "#px / #%" },
        .{ "border", "#px dotted red" },
        .{ "outline", "#px solid red" },
        .{ "background", "linear-gradient(#deg, red #px, blue #%)" },
        .{ "background", "repeating-linear-gradient(red #px, blue #px)" },
        .{ "background", "radial-gradient(circle at #px #px, red, blue #px)" },
        .{ "background", "linear-gradient(red, blue) #px #px / #px #px" },
        .{ "background", "linear-gradient(red, blue) #px #% / 1px .001px" },
        .{ "clip-path", "inset(#px round #px)" },
        .{ "clip-path", "circle(#px at #px #px)" },
        .{ "grid-template-columns", "repeat(auto-fill, #px) minmax(#px, #fr)" },
        .{ "grid-template-columns", "#fr #fr #%" },
        .{ "grid-area", "# / # / span # / span #" },
        .{ "flex", "# # #px" },
        .{ "gap", "#px #%" },
        .{ "font", "#px/# Shapes" },
        .{ "color", "rgba(#, #, #, #)" },
        .{ "color", "oklch(# # #)" },
        .{ "animation", "a #s #s # alternate both" },
    };
    const numbers = [_][]const u8{ "2e9", "-2e9", "3e38", "-3e38", "1e39", "1e-40", "4294967296" };
    for (templates) |t| for (numbers) |number| {
        const value = try std.mem.replaceOwned(u8, testing.allocator, t[1], "#", number);
        defer testing.allocator.free(value);
        try painter.declare(t[0], value);
    };
}

test "a page may give attributes numbers without sense" {
    var painter: Painter = try .init();
    defer painter.deinit();
    const pages = [_][]const u8{
        "<img width=# height=# src=x><img width=#% height=#% src=x>",
        "<table border=1><tr><td colspan=# rowspan=#>a<td>b</table>",
        "<textarea rows=# cols=#>a</textarea><input size=# maxlength=#>",
        "<ol start=#><li value=#>a</ol>",
        "<svg width=# height=#><rect width=5 height=5 /></svg>",
        "<svg viewBox='# # # #' width=20 height=20><rect width=5 height=5 /></svg>",
        "<svg width=20 height=20><circle r=# /><circle cx=# cy=# r=5 stroke=red stroke-width=# /></svg>",
        "<svg width=20 height=20><rect x=# y=# width=# height=# rx=# ry=# stroke=red stroke-dasharray='# 1' /></svg>",
        "<svg width=20 height=20><path stroke=red d='M0 0Q# # 9 9C# # 1 1 # #A# # # 0 1 9 #T# #S# # # #Z' /></svg>",
        "<svg width=20 height=20><g transform='translate(# #) scale(#) rotate(#)'><path d='M0 0L9 9L0 9' /></g></svg>",
    };
    for (pages) |template| for ([_][]const u8{ "2e9", "-2e9", "1e19", "3e38", "-3e38", "1e39", "1e-40", "4294967296", "-1" }) |number| {
        const html = try std.mem.replaceOwned(u8, testing.allocator, template, "#", number);
        defer testing.allocator.free(html);
        try painter.paint(html);
    };
}
