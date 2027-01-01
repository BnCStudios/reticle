//! What is around the page: tabs, buttons, the address and what finds text. They are small pages of the
//! browser's own, in engines that load nothing and run no script, so their text fields edit like all others.
const std = @import("std");
const engine_mod = @import("engine");
const dom_runtime = @import("dom_runtime");
const compat = @import("compat.zig");
const gate = @import("gate.zig");
const omnibox = @import("omnibox.zig");
const pages = @import("pages.zig");
const paint = @import("paint.zig");
const view = @import("view.zig");

/// What can be clicked, by the `id` that it has in the page.
pub const Target = union(enum) {
    none,
    /// By the number of the tab, as the row can show some that are gone.
    tab: u64,
    close_tab: u64,
    new_tab,
    back,
    forward,
    reload,
    address,
    compat,
    zoom,
    minimize,
    maximize,
    close_window,
    find_text,
    find_next,
    find_previous,
    find_close,

    fn of(id: []const u8) ?Target {
        inline for (@typeInfo(Target).@"union".field_names, @typeInfo(Target).@"union".field_types) |name, Payload| {
            if (Payload == void) {
                if (std.mem.eql(u8, id, name)) return @unionInit(Target, name, {});
            } else if (std.mem.startsWith(u8, id, name ++ "-")) {
                return @unionInit(Target, name, std.fmt.parseInt(u64, id[name.len + 1 ..], 10) catch return null);
            }
        }
        return null;
    }
};

pub const TabLook = struct { number: u64, title: []const u8, is_loading: bool };

/// All that the bar shows.
pub const Look = struct {
    /// In units of the screen.
    width: u32,
    tabs: []const TabLook,
    shown: usize,
    url: []const u8,
    can_back: bool,
    can_forward: bool,
    /// Whether the site is told that this is a Chrome.
    compat: compat.Look = .none,
    zoom: f32,
    is_editing: bool,
    /// Whether the pointer may light something up, and what.
    hover: Target,
    /// Which part of its turn the sign of a loading page is in, out of `turn`.
    phase: u32,
    needs_controls: bool,
    /// Shown before the address for a while.
    notice: ?[]const u8 = null,
};
pub const turn = 8;

const max_tab = 220;
const min_tab = 56;
const button_width = 36;
const controls_width = 3 * 44;

/// Which tabs there is room for, and how wide each one is. The one on display is always among them.
pub const Row = struct {
    first: usize,
    count: usize,
    width: u32,

    pub fn of(width: u32, tabs: usize, shown: usize, needs_controls: bool) Row {
        const taken = button_width + 16 + @as(u32, if (needs_controls) controls_width else 0);
        const room = @max(min_tab, width -| taken);
        const count = @min(tabs, room / min_tab);
        const each: u32 = if (count == 0) max_tab else @min(max_tab, room / @as(u32, @intCast(count)));
        return .{ .first = @min(shown -| count / 2, tabs - count), .count = count, .width = each };
    }
};

const tab_gap = 2;
const tab_padding = 2 * 10;
const cross_width = 24;
const sign_width = 20;

/// What is left for the title of a tab, after the signs in it.
pub fn titleWidth(tab_width: u32, has_close: bool, is_loading: bool) u32 {
    return tab_width -| (tab_gap + tab_padding + @as(u32, if (has_close) cross_width else 0) + @as(u32, if (is_loading) sign_width else 0));
}

/// A page of the browser's own, and how it looked when it was painted last.
const Strip = struct {
    gpa: std.mem.Allocator,
    engine: engine_mod.BrowserEngine,
    pixels: []gate.Pixel = &.{},
    painted: ?struct { revision: u64, size: view.Size, scale: f32 } = null,

    fn init(gpa: std.mem.Allocator, options: engine_mod.engine.EngineOptions, html: []const u8) !Strip {
        var self: Strip = .{ .gpa = gpa, .engine = try .init(gpa, options) };
        errdefer self.engine.deinit();
        try self.engine.navigateHtmlWithHeaders("about:blank", html, .{});
        return self;
    }

    fn deinit(self: *Strip) void {
        self.gpa.free(self.pixels);
        self.engine.deinit();
        self.* = undefined;
    }

    /// Fails for nothing but a mistake in this file.
    fn node(self: *Strip, id: []const u8) dom_runtime.NodeId {
        return self.engine.dom().getElementById(id).?;
    }

    fn setText(self: *Strip, id: []const u8, text: []const u8) !void {
        const doc = self.engine.dom();
        const old = try doc.getTextContent(self.gpa, self.node(id));
        defer self.gpa.free(old);
        if (!std.mem.eql(u8, old, text)) try doc.setTextContent(self.node(id), text);
    }

    fn setClass(self: *Strip, id: []const u8, class: []const u8) !void {
        const doc = self.engine.dom();
        if (!std.mem.eql(u8, doc.getAttribute(self.node(id), "class") orelse "", class)) try doc.setAttribute(self.node(id), "class", class);
    }

    pub fn value(self: *Strip, id: []const u8) ![]u8 {
        return dom_runtime.forms.getValue(self.engine.dom(), self.gpa, self.node(id));
    }

    /// Gives a field the keyboard, with all of its text chosen.
    pub fn edit(self: *Strip, id: []const u8, text: ?[]const u8) !void {
        if (text) |new| try dom_runtime.forms.setValue(self.engine.dom(), self.node(id), new);
        _ = try self.engine.focusNode(self.node(id));
        try self.engine.selectFieldText(self.node(id), .human);
    }

    pub fn targetAt(self: *Strip, x: i32, y: i32) !Target {
        const doc = self.engine.dom();
        var next = try self.engine.hitTestDom(@floatFromInt(x), @floatFromInt(y));
        while (next) |id| : (next = parentOf(doc, id)) if (doc.getAttribute(id, "id")) |name| if (Target.of(name)) |target| return target;
        return .none;
    }

    /// Whether it had to be painted anew.
    pub fn update(self: *Strip, size: view.Size, scale: f32) !bool {
        const revision = try self.engine.documentRevision();
        if (self.painted) |last| if (last.revision == revision and std.meta.eql(last.size, size) and last.scale == scale) return false;
        const pixels = try paint.paint(self.gpa, &self.engine, size, scale, &.{});
        self.gpa.free(self.pixels);
        self.pixels = pixels;
        self.painted = .{ .revision = revision, .size = size, .scale = scale };
        return true;
    }
};

pub fn parentOf(doc: *const dom_runtime.Dom, id: dom_runtime.NodeId) ?dom_runtime.NodeId {
    const parent = (doc.get(id) orelse return null).parent;
    return if (doc.get(parent) == null) null else parent;
}

pub const Bar = struct {
    gpa: std.mem.Allocator,
    top: Strip,
    finder: Strip,
    /// What the row of tabs was made of.
    tabs_html: std.ArrayList(u8) = .empty,

    /// `options` are for both pages, whose size does not count.
    pub fn init(gpa: std.mem.Allocator, options: engine_mod.engine.EngineOptions) !Bar {
        var own = options;
        own.viewport_width = view.finder_width;
        own.viewport_height = view.finder_height;
        var finder: Strip = try .init(gpa, own, finder_html);
        errdefer finder.deinit();
        own.viewport_height = view.bar_height;
        var top: Strip = try .init(gpa, own, bar_html);
        errdefer top.deinit();
        return .{ .gpa = gpa, .top = top, .finder = finder };
    }

    pub fn deinit(self: *Bar) void {
        self.tabs_html.deinit(self.gpa);
        self.top.deinit();
        self.finder.deinit();
        self.* = undefined;
    }

    /// Of the window, for one without a title bar.
    pub fn showControls(self: *Bar, are_needed: bool) !void {
        try self.top.engine.dom().setInnerHTML(self.top.node("controls"), if (are_needed) controls_html else "");
    }

    pub fn show(self: *Bar, look: *const Look) !void {
        try self.showTabs(look);
        const top = &self.top;
        inline for (.{ .{ "back", look.can_back }, .{ "forward", look.can_forward } }) |button| {
            const lit = std.meta.eql(look.hover, @unionInit(Target, button[0], {}));
            try top.setClass(button[0], if (!button[1]) "button off" else if (lit) "button lit" else "button");
        }
        const is_loading = look.shown < look.tabs.len and look.tabs[look.shown].is_loading;
        try top.setClass("reload", if (look.hover == .reload) "button lit" else "button");
        try top.setClass("reload-sign", if (is_loading) "off" else "");
        try top.setClass("stop-sign", if (is_loading) "" else "off");
        const parts = omnibox.partsOf(look.url);
        try top.setClass("address", if (look.is_editing) "editing" else if (look.hover == .address) "lit" else "");
        const note = look.notice orelse parts.note;
        try top.setText("note", note);
        try top.setClass("note", if (note.len == 0) "off" else if (std.mem.eql(u8, note, "File")) "file" else "");
        try top.setText("server", cut(parts.server, 256));
        try top.setText("rest", if (parts.server.len == 0 and parts.rest.len == 0) "Search or type an address" else cut(parts.rest, 512));
        var buffer: [16]u8 = undefined;
        const percent = std.fmt.bufPrint(&buffer, "{d}%", .{@as(u32, @intFromFloat(@round(look.zoom * 100)))}) catch unreachable;
        try top.setText("zoom", percent);
        try top.setClass("zoom", if (look.zoom == 1) "off" else if (look.hover == .zoom) "lit" else "");
        const is_lit = look.hover == .compat;
        try top.setClass("compat", switch (look.compat) {
            .none => "off",
            .off => if (look.is_editing) "off" else if (is_lit) "lit" else "",
            .on => if (is_lit) "on lit" else "on",
        });
        if (look.needs_controls) inline for (.{ "minimize", "maximize", "close_window" }) |name|
            try top.setClass(name, if (std.meta.eql(look.hover, @unionInit(Target, name, {}))) "lit" else "");
    }

    fn showTabs(self: *Bar, look: *const Look) !void {
        const row: Row = .of(look.width, look.tabs.len, look.shown, look.needs_controls);
        var html: std.Io.Writer.Allocating = .init(self.gpa);
        defer html.deinit();
        const out = &html.writer;
        for (look.tabs[row.first..][0..row.count], row.first..) |tab, i| {
            const is_cross_lit = std.meta.eql(look.hover, Target{ .close_tab = tab.number });
            const class = if (i == look.shown) "tab shown" else if (is_cross_lit or std.meta.eql(look.hover, Target{ .tab = tab.number })) "tab lit" else "tab";
            try out.print("<div class=\"{s}\" id=\"tab-{d}\" style=\"width:{d}px\">", .{ class, tab.number, row.width - tab_gap });
            if (tab.is_loading) try out.print(loading_sign, .{look.phase * 360 / turn});
            const has_close = row.width >= 90 or i == look.shown;
            try out.print("<span class=\"title\" style=\"width:{d}px\">{f}</span>", .{ titleWidth(row.width, has_close, tab.is_loading), pages.text(cut(tab.title, 200)) });
            if (has_close) try out.print("<span class=\"cross{s}\" id=\"close_tab-{d}\">" ++ cross_sign ++ "</span>", .{ if (is_cross_lit) " lit" else "", tab.number });
            try out.writeAll("</div>");
        }
        try out.print("<div class=\"plus{s}\" id=\"new_tab\">" ++ plus_sign ++ "</div>", .{if (look.hover == .new_tab) " lit" else ""});
        if (std.mem.eql(u8, html.written(), self.tabs_html.items)) return;
        self.tabs_html.clearRetainingCapacity();
        try self.tabs_html.appendSlice(self.gpa, html.written());
        try self.top.engine.dom().setInnerHTML(self.top.node("tabs"), self.tabs_html.items);
    }

    /// `total` is null while nothing is looked for.
    pub fn showFound(self: *Bar, at: usize, total: ?usize, is_capped: bool, hover: Target) !void {
        var buffer: [64]u8 = undefined;
        const count = if (total) |n| (if (n == 0) "No results" else std.fmt.bufPrint(&buffer, "{d} of {d}{s}", .{ at + 1, n, if (is_capped) "+" else "" }) catch unreachable) else "";
        try self.finder.setText("count", count);
        try self.finder.setClass("count", if (total == 0) "none" else "");
        inline for (.{ "find_previous", "find_next", "find_close" }) |name|
            try self.finder.setClass(name, if (std.meta.eql(hover, @unionInit(Target, name, {}))) "button lit" else "button");
    }
};

/// At most `max` bytes, and whole characters of them.
fn cut(text: []const u8, max: usize) []const u8 {
    if (text.len <= max) return text;
    var end = max;
    while (end > 0 and text[end] & 0xc0 == 0x80) end -= 1;
    return text[0..end];
}

const loading_sign = "<svg class=\"turning\" width=\"14\" height=\"14\" viewBox=\"0 0 16 16\"><path d=\"M8 2a6 6 0 1 1-6 6\" transform=\"rotate({d} 8 8)\" fill=\"none\" stroke=\"#1a73e8\" stroke-width=\"2\"/></svg>";
const cross_sign = "<svg width=\"16\" height=\"16\" viewBox=\"0 0 16 16\"><path d=\"M4.5 4.5l7 7M11.5 4.5l-7 7\" fill=\"none\" stroke=\"#5f6368\" stroke-width=\"1.4\"/></svg>";
const plus_sign = "<svg width=\"16\" height=\"16\" viewBox=\"0 0 16 16\"><path d=\"M8 3v10M3 8h10\" fill=\"none\" stroke=\"#5f6368\" stroke-width=\"1.6\"/></svg>";

fn sign(comptime path: []const u8) []const u8 {
    return "<svg width=\"18\" height=\"18\" viewBox=\"0 0 18 18\"><path d=\"" ++ path ++ "\" fill=\"none\" stroke=\"#3c4043\" stroke-width=\"1.7\"/></svg>";
}

const common_css =
    \\* { box-sizing: border-box; }
    \\body { margin: 0; overflow: hidden; font: 13px/1.3 system-ui, sans-serif; color: #202124; cursor: default; }
    \\.button { position: absolute; width: 32px; height: 32px; padding: 7px; border-radius: 16px; }
    \\.button.off { opacity: 0.3; }
    \\.lit { background: #e4e6ea; }
    \\input { border: 0; outline: 0; padding: 0; margin: 0; background: transparent; color: #202124; font: inherit; }
;

const bar_html = "<!doctype html><meta charset=\"utf-8\"><style>" ++ common_css ++
    \\body { height: 78px; background: #dee1e6; position: relative; }
    \\#tabs { position: absolute; left: 6px; right: 0; top: 0; height: 38px; white-space: nowrap; }
    \\.tab { position: relative; float: left; height: 32px; margin: 6px 2px 0 0; padding: 8px 10px 0; border-radius: 8px 8px 0 0; }
    \\.tab.shown { background: #fff; }
    \\.tab.lit { background: #cdd1d8; }
    \\.turning { float: left; margin: 1px 6px 0 0; }
    \\.title { float: left; height: 18px; overflow: hidden; white-space: nowrap; text-overflow: ellipsis; }
    \\.cross { position: absolute; right: 6px; top: 7px; width: 18px; height: 18px; padding: 1px; border-radius: 9px; }
    \\.cross.lit { background: #b9bec7; }
    \\.plus { float: left; width: 28px; height: 28px; margin: 7px 0 0 2px; padding: 6px; border-radius: 14px; }
    \\.plus.lit { background: #cdd1d8; }
    \\#controls { position: absolute; right: 0; top: 0; }
    \\#controls div { float: left; width: 44px; height: 32px; padding: 7px 13px; background: #dee1e6; }
    \\#controls div.lit { background: #cdd1d8; }
    \\#tools { position: absolute; left: 0; right: 0; top: 38px; height: 40px; background: #fff; border-bottom: 1px solid #dadce0; }
    \\#back { left: 8px; top: 3px; } #forward { left: 42px; top: 3px; } #reload { left: 76px; top: 3px; }
    \\#address { position: absolute; left: 116px; right: 12px; top: 4px; height: 31px; padding: 0 14px; border-radius: 16px; background: #f1f3f4; border: 1px solid #f1f3f4; font-size: 14px; line-height: 29px; }
    \\#address.lit { background: #e8eaed; }
    \\#address.editing { background: #fff; border: 2px solid #1a73e8; padding: 0 13px; line-height: 27px; }
    \\#address input { display: none; width: 100%; height: 27px; font-size: 14px; }
    \\#address.editing input { display: block; }
    \\#address.editing #where { display: none; }
    \\#where { height: 29px; margin-right: 24px; overflow: hidden; white-space: nowrap; text-overflow: ellipsis; color: #70757a; }
    \\#server { color: #202124; }
    \\#note { display: inline-block; height: 20px; line-height: 20px; margin-right: 8px; padding: 0 8px; border-radius: 10px; font-size: 12px; background: #fce8e6; color: #a50e0e; }
    \\#note.file { background: #e4e6ea; color: #3c4043; }
    \\#signs { position: absolute; right: 20px; top: 9px; }
    \\#compat { float: right; height: 22px; padding: 0 7px; border-radius: 11px; font-size: 12px; line-height: 22px; }
    \\#compat.lit { background: #dadce0; }
    \\#compat.on { padding: 0 10px 0 8px; background: #feefc3; color: #7a4f01; }
    \\#compat.on.lit { background: #fde293; }
    \\#lamp { float: left; width: 8px; height: 8px; margin: 7px 0; border: 1px solid #9aa0a6; border-radius: 4px; }
    \\#compat.on #lamp { border-color: #e37400; background: #f9ab00; }
    \\#compat span { display: none; float: left; margin-left: 6px; }
    \\#compat.on span { display: block; }
    \\#zoom { float: right; margin-right: 6px; height: 22px; line-height: 22px; padding: 0 10px; border-radius: 11px; font-size: 12px; background: #d2e3fc; color: #174ea6; }
    \\#zoom.lit { background: #aecbfa; }
    \\#note.off, #zoom.off, #compat.off, #reload-sign.off, #stop-sign.off { display: none; }
    \\</style><div id="tabs"></div><div id="controls"></div><div id="tools">
++ "<div class=\"button\" id=\"back\">" ++ sign("M15 9H4M9 4L4 9l5 5") ++ "</div><div class=\"button\" id=\"forward\">" ++ sign("M3 9h11M9 4l5 5-5 5") ++ "</div>" ++
    "<div class=\"button\" id=\"reload\"><div id=\"reload-sign\">" ++ sign("M14.5 9a5.5 5.5 0 1 1-1.8-4.1M13.5 1.8v3.6h-3.6") ++ "</div><div id=\"stop-sign\">" ++ sign("M4 4l10 10M14 4L4 14") ++ "</div></div>" ++
    "<div id=\"address\"><input id=\"typed\" type=\"text\" autocomplete=\"off\"><div id=\"where\"><span id=\"note\"></span><span id=\"server\"></span><span id=\"rest\"></span></div></div><div id=\"signs\"><div id=\"compat\"><div id=\"lamp\"></div><span>Compat</span></div><div id=\"zoom\"></div></div></div>";

const controls_html = "<div id=\"minimize\">" ++ sign("M4 12h10") ++ "</div><div id=\"maximize\">" ++ sign("M4.5 4.5h9v9h-9z") ++ "</div><div id=\"close_window\">" ++ sign("M4 4l10 10M14 4L4 14") ++ "</div>";

const finder_html = "<!doctype html><meta charset=\"utf-8\"><style>" ++ common_css ++
    \\body { height: 44px; position: relative; background: #fff; border: 1px solid #c4c7cc; border-top: 0; }
    \\#find_text { position: absolute; left: 12px; top: 6px; width: 180px; height: 30px; padding: 0 10px; border-radius: 6px; background: #f1f3f4; line-height: 30px; }
    \\#find_text input { width: 160px; height: 30px; font-size: 14px; }
    \\#count { position: absolute; left: 196px; top: 13px; width: 88px; text-align: right; color: #5f6368; font-size: 12px; }
    \\#count.none { color: #c5221f; }
    \\#find_previous { left: 290px; top: 5px; } #find_next { left: 324px; top: 5px; } #find_close { left: 360px; top: 5px; }
    \\</style><div id="find_text"><input id="wanted" type="text" autocomplete="off"></div><div id="count"></div>
++ "<div class=\"button\" id=\"find_previous\">" ++ sign("M4 11l5-5 5 5") ++ "</div><div class=\"button\" id=\"find_next\">" ++ sign("M4 7l5 5 5-5") ++ "</div><div class=\"button\" id=\"find_close\">" ++ sign("M4 4l10 10M14 4L4 14") ++ "</div>";
