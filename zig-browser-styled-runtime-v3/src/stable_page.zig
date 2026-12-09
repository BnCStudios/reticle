const std = @import("std");
const html = @import("browser_tree");
const dom = @import("dom");
const cascade = @import("cascade");
const intake = @import("intake");
const vm = @import("vm");
const paint = @import("painter");
const layout = @import("layout");

const Allocator = std.mem.Allocator;
const Key = u32;
const max_nodes = 128;
const max_edits = 16;
const PageText = struct {
    bytes: [256]u8 = undefined,
    len: usize,
    fn from(source: []const u8) ?PageText {
        if (source.len > 256) return null;
        var out: PageText = .{ .len = source.len };
        @memcpy(out.bytes[0..out.len], source);
        return out;
    }
    fn slice(self: *const PageText) []const u8 {
        return self.bytes[0..self.len];
    }
};
pub const options: layout.Options = .{ .width = 440, .height = 300, .padding = 0, .gap = 0 };

const Row = struct {
    key: Key,
    parent: ?Key,
    kind: dom.Kind,
    value: []const u8,
    start_tag: ?html.Span = null,
    attrs: []const cascade.Attribute = &.{},
    hidden: ?bool = null,
    changed_text: ?PageText = null,
};
const Tree = struct {
    rows: [max_nodes]Row = undefined,
    len: usize = 0,
    next_key: Key = 1,

    fn allocate(self: *Tree) !Key {
        const key = self.next_key;
        self.next_key = std.math.add(Key, key, 1) catch return error.NodeLimit;
        return key;
    }

    fn read(self: *Tree) []Row {
        return self.rows[0..self.len];
    }

    fn locate(self: *Tree, key: Key) ?usize {
        for (self.read(), 0..) |row, i| if (row.key == key) return i;
        return null;
    }

    fn named(self: *Tree, id: []const u8) !usize {
        if (id.len == 0) return error.UnknownElement;
        var result: ?usize = null;
        for (self.read(), 0..) |row, i| {
            const name = attribute(row, "id") orelse continue;
            if (!equal(name, id)) continue;
            if (result != null) return error.AmbiguousElement;
            result = i;
        }
        return result orelse error.UnknownElement;
    }

    // This prototype mutates only leaf text and clones only ordinary buttons.
    // Keep DOM traversal order separate from NodeKey allocation.
    fn endOfTextChildren(self: *Tree, i: usize) !usize {
        const key = self.rows[i].key;
        var end = i + 1;
        while (end < self.len and self.rows[end].parent == key) : (end += 1) {
            if (self.rows[end].kind != .text) return error.UnsupportedTreeEdit;
        }
        return end;
    }

    fn update(self: *Tree, key: Key, edit: Change) !void {
        const i = self.locate(key) orelse return error.UnknownElement;
        const row = self.rows[i];
        if (row.kind != .element) return error.UnsupportedTreeEdit;
        switch (edit) {
            .hidden => |hidden| {
                if (!equal(row.value, "section") and !equal(row.value, "button")) return error.UnsupportedTreeEdit;
                self.rows[i].hidden = hidden;
            },
            .text => |text| {
                if (!equal(row.value, "button") and !equal(row.value, "p")) return error.UnsupportedTreeEdit;
                const end = try self.endOfTextChildren(i);
                const begin = i + 1;
                const remaining = self.len - end;
                const add: usize = if (text.len == 0) 0 else 1;
                const new_len = begin + add + remaining;
                if (new_len > max_nodes) return error.NodeLimit;
                if (begin + add <= end) {
                    std.mem.copyForwards(Row, self.rows[begin + add .. new_len], self.rows[end..self.len]);
                } else {
                    std.mem.copyBackwards(Row, self.rows[begin + add .. new_len], self.rows[end..self.len]);
                }
                self.len = new_len;
                if (add == 1) self.rows[begin] = .{
                    .key = try self.allocate(),
                    .parent = key,
                    .kind = .text,
                    .value = "",
                    .changed_text = text,
                };
            },
            .replace => {
                if (!equal(row.value, "button")) return error.UnsupportedTreeEdit;
                const end = try self.endOfTextChildren(i);
                const fresh = try self.allocate();
                self.rows[i].key = fresh;
                self.rows[i].start_tag = null;
                for (self.rows[i + 1 .. end]) |*child| {
                    child.parent = fresh;
                    child.key = try self.allocate();
                    child.start_tag = null;
                }
            },
        }
    }
};
const Change = union(enum) { hidden: bool, text: PageText, replace: void };
const Edit = struct { key: Key, change: Change };

fn equal(a: []const u8, b: []const u8) bool {
    return std.mem.eql(u8, a, b);
}
fn attribute(row: Row, name: []const u8) ?[]const u8 {
    for (row.attrs) |a| if (equal(a.name, name)) return a.value;
    return null;
}
const Journal = struct {
    tree: *Tree,
    edits: [max_edits]Edit = undefined,
    len: usize = 0,

    fn call(raw: *anyopaque, name: []const u8, args: []const vm.Value) ?vm.Value {
        const self: *Journal = @ptrCast(@alignCast(raw));
        if (self.len == max_edits or args.len == 0 or args[0] != .string) return null;
        const target = self.tree.named(args[0].string.slice()) catch return null;
        const change: Change = if (equal(name, "dom.setHidden") and args.len == 2 and args[1] == .boolean)
            .{ .hidden = args[1].boolean }
        else if (equal(name, "dom.setText") and args.len == 2 and args[1] == .string) b: {
            for (args[1].string.slice()) |c| if (c < ' ' or c > '~') return null;
            break :b .{ .text = PageText.from(args[1].string.slice()) orelse return null };
        } else if (equal(name, "dom.replaceButton") and args.len == 1)
            .{ .replace = {} }
        else
            return null;
        self.edits[self.len] = .{ .key = self.tree.rows[target].key, .change = change };
        self.len += 1;
        return .undefined;
    }
};

const Published = struct {
    frame: *intake.Frame,
    json: []const u8,

    fn deinit(self: Published, a: Allocator) void {
        a.destroy(self.frame);
        a.free(self.json);
    }
};
const Ids = struct {
    bytes: [max_nodes][10]u8 = undefined,
    handles: [max_nodes]?[]const u8 = @splat(null),

    fn lookup(ptr: *const anyopaque, row: u32) ?[]const u8 {
        const self: *const Ids = @ptrCast(@alignCast(ptr));
        return if (row > 0 and row <= self.handles.len) self.handles[row - 1] else null;
    }
};

const Stylesheets = struct {
    const Sheet = struct { href: []const u8, bytes: []const u8 };
    entries: [intake.max_linked_stylesheets]Sheet = undefined,
    len: usize = 0,

    fn lookup(self: *const Stylesheets, href: []const u8, remaining: usize) !?[]const u8 {
        for (self.entries[0..self.len]) |sheet| {
            if (!std.mem.eql(u8, href, sheet.href)) continue;
            if (sheet.bytes.len > remaining) return error.StylesheetLimit;
            return sheet.bytes;
        }
        return null;
    }

    fn cached(ctx: *anyopaque, href: []const u8, remaining: usize) anyerror![]const u8 {
        const self: *const Stylesheets = @ptrCast(@alignCast(ctx));
        return (try self.lookup(href, remaining)) orelse error.StylesheetNotInRevision;
    }
};

const InitialStylesheets = struct {
    a: Allocator,
    source: intake.StylesheetLoader,
    sheets: *Stylesheets,

    fn capture(ctx: *anyopaque, href: []const u8, remaining: usize) anyerror![]const u8 {
        const self: *InitialStylesheets = @ptrCast(@alignCast(ctx));
        if (try self.sheets.lookup(href, remaining)) |known| return known;
        if (self.sheets.len == self.sheets.entries.len) return error.StylesheetLimit;
        const bytes = try self.source.load(self.source.ctx, href, remaining);
        if (bytes.len > remaining) return error.StylesheetLimit;
        // The transport view may be overwritten by the next request. Only
        // captured bytes survive navigation; later revisions have no socket.
        const captured = try self.a.dupe(u8, bytes);
        const name = try self.a.dupe(u8, href);
        self.sheets.entries[self.sheets.len] = .{ .href = name, .bytes = captured };
        self.sheets.len += 1;
        return captured;
    }
};

fn project(a: Allocator, tree: *Tree, revision: u32, loader: ?intake.StylesheetLoader) !Published {
    var nodes: [max_nodes]dom.Node = undefined;
    var attrs: [max_nodes]intake.TreeAttrs = undefined;
    var ids: Ids = .{};
    for (tree.read(), 0..) |*row, i| {
        const parent = if (row.parent) |key| tree.locate(key) orelse return error.InvalidStageTree else null;
        nodes[i] = .{
            .kind = row.kind,
            .parent = if (parent) |p| @intCast(p) else null,
            .value = if (row.changed_text) |*t| t.slice() else row.value,
        };
        attrs[i] = .{ .attributes = row.attrs, .hidden_override = row.hidden };
        if (attribute(row.*, "data-on-click") != null and equal(row.value, "button")) {
            ids.handles[i] = try std.fmt.bufPrint(&ids.bytes[i], "{d}", .{row.key});
        }
    }
    const frame = try a.create(intake.Frame);
    errdefer a.destroy(frame);
    frame.* = .{};
    try intake.buildTreeWithStyles(a, .{ .nodes = nodes[0..tree.len] }, attrs[0..tree.len], options, loader, frame);
    var output: std.Io.Writer.Allocating = .init(a);
    defer output.deinit();
    try paint.paintFrame(a, frame, options, revision, .{ .state = &ids, .lookup = Ids.lookup }, &output.writer);
    return .{ .frame = frame, .json = try output.toOwnedSlice() };
}

/// An experimental document session, deliberately not the default browser path.
/// HTML is parsed exactly once. CSS and paint read the same typed tree as the JS
/// host. Shadow edits, geometry and paint are all validated before committing.
pub const Page = struct {
    a: Allocator,
    arena: std.heap.ArenaAllocator,
    tree: Tree,
    published: Published,
    stylesheets: Stylesheets = .{},
    linked_css: bool = false,
    revision: u32 = 1,

    pub fn init(a: Allocator, source: []const u8) !Page {
        return initWithStyles(a, source, null);
    }

    pub fn initWithStyles(a: Allocator, source: []const u8, loader: ?intake.StylesheetLoader) !Page {
        var arena: std.heap.ArenaAllocator = .init(a);
        errdefer arena.deinit();
        const aa = arena.allocator();
        const bytes = try aa.dupe(u8, source);
        const rows = try html.parseDom(aa, bytes, .{ .bytes = intake.max_input, .nodes = max_nodes, .depth = 64 });
        var tree: Tree = .{};
        for (rows) |row| {
            if (row.namespace) |ns| if (!equal(ns, "http://www.w3.org/1999/xhtml")) return error.UnsupportedStageNamespace;
            const props = try aa.alloc(cascade.Attribute, row.attributes.len);
            for (row.attributes, props) |from, *to| to.* = .{ .name = from.name, .value = from.value };
            const key = try tree.allocate();
            const parent = if (row.parent) |p| tree.rows[p].key else null;
            tree.rows[tree.len] = .{
                .key = key,
                .parent = parent,
                .kind = row.kind,
                .value = row.value,
                .start_tag = row.start_tag,
                .attrs = props,
            };
            tree.len += 1;
        }
        var sheets: Stylesheets = .{};
        var initial: InitialStylesheets = undefined;
        const nav_loader: ?intake.StylesheetLoader = if (loader) |first| use: {
            initial = .{ .a = aa, .source = first, .sheets = &sheets };
            break :use .{ .ctx = &initial, .load = InitialStylesheets.capture };
        } else null;
        const published = try project(a, &tree, 1, nav_loader);
        return .{ .a = a, .arena = arena, .tree = tree, .published = published, .stylesheets = sheets, .linked_css = loader != null };
    }

    pub fn deinit(self: *Page) void {
        self.published.deinit(self.a);
        self.arena.deinit();
    }

    pub fn activate(self: *Page, expected: u32, key: Key) !void {
        if (expected != self.revision) return error.StaleGeneration;
        const i = self.tree.locate(key) orelse return error.UnknownElement;
        const next = std.math.add(u32, self.revision, 1) catch return error.GenerationLimit;
        const script = attribute(self.tree.rows[i], "data-on-click") orelse return error.NoHandler;
        const frame = self.published.frame;
        for (frame.boxes[0..frame.result.boxes_written]) |box| {
            if (box.source_node == i + 1 and box.geometry.actionable and box.geometry.visible != null) break;
        } else return error.InactiveControl;
        var journal: Journal = .{ .tree = &self.tree };
        var state: vm.State = .{};
        _ = try state.run(script, .{ .ctx = &journal, .call = Journal.call });
        var candidate = self.tree;
        for (journal.edits[0..journal.len]) |edit| try candidate.update(edit.key, edit.change);
        const loader: ?intake.StylesheetLoader = if (self.linked_css)
            .{ .ctx = &self.stylesheets, .load = Stylesheets.cached }
        else
            null;
        const published = try project(self.a, &candidate, next, loader);
        self.published.deinit(self.a);
        self.published = published;
        self.tree = candidate;
        self.revision = next;
    }

    pub fn snapshot(self: *const Page) []const u8 {
        return self.published.json;
    }
};

test "a rejected relayout cannot publish a staged tree edit or consume an identity" {
    var page = try Page.init(std.testing.allocator,
        \\<p id="label">Original<div>
        \\<button id="bad" data-on-click="dom.setText('label','Changed'); dom.setHidden('bad-panel',false);">Try</button>
        \\<section id="bad-panel" hidden><img></section>
        \\<button id="good" data-on-click="dom.setText('label','Good');">Good</button></div>
    );
    defer page.deinit();
    const snapshot_before = try std.testing.allocator.dupe(u8, page.snapshot());
    defer std.testing.allocator.free(snapshot_before);
    const next_key = page.tree.next_key;
    const bad = page.tree.rows[try page.tree.named("bad")].key;
    const good = page.tree.rows[try page.tree.named("good")].key;
    try std.testing.expectError(error.UnsupportedElement, page.activate(1, bad));
    try std.testing.expectEqual(@as(u32, 1), page.revision);
    try std.testing.expectEqual(next_key, page.tree.next_key);
    try std.testing.expectEqualStrings(snapshot_before, page.snapshot());
    try page.activate(1, good);
    try std.testing.expectEqual(@as(u32, 2), page.revision);
    try std.testing.expectEqual(good, page.tree.rows[try page.tree.named("good")].key);
    try std.testing.expectError(error.StaleGeneration, page.activate(1, good));
}

test "new clone has no authored location and retired key never resolves" {
    var page = try Page.init(std.testing.allocator,
        \\<button id="source" data-on-click="dom.replaceButton('source');">Keep me</button>
    );
    defer page.deinit();
    const first = page.tree.rows[try page.tree.named("source")];
    try std.testing.expect(first.start_tag != null);
    try page.activate(1, first.key);
    const second = page.tree.rows[try page.tree.named("source")];
    try std.testing.expect(second.key > first.key);
    try std.testing.expect(second.start_tag == null);
    try std.testing.expectError(error.UnknownElement, page.activate(2, first.key));
    try page.activate(2, second.key);
    try std.testing.expect(page.tree.rows[try page.tree.named("source")].key > second.key);
}

test "BigInt failure cannot publish staged page edits and a retry keeps stable keys" {
    var page = try Page.init(std.testing.allocator,
        \\<p id="label">Original<div>
        \\<button id="bad" data-on-click="dom.setText('label',String(2n**80n)); 1n/0n;">Bad</button>
        \\<button id="good" data-on-click="dom.setText('label',String(2n**80n));">Good</button></div>
    );
    defer page.deinit();
    const before = try std.testing.allocator.dupe(u8, page.snapshot());
    defer std.testing.allocator.free(before);
    const bad = page.tree.rows[try page.tree.named("bad")].key;
    const good = page.tree.rows[try page.tree.named("good")].key;
    const next_key = page.tree.next_key;
    try std.testing.expectError(error.BigIntRangeError, page.activate(1, bad));
    try std.testing.expectEqual(@as(u32, 1), page.revision);
    try std.testing.expectEqual(next_key, page.tree.next_key);
    try std.testing.expectEqualStrings(before, page.snapshot());
    try page.activate(1, good);
    try std.testing.expectEqual(@as(u32, 2), page.revision);
    try std.testing.expectEqual(good, page.tree.rows[try page.tree.named("good")].key);
    const label = try page.tree.named("label");
    try std.testing.expectEqualStrings("1208925819614629174706176", page.tree.rows[label + 1].changed_text.?.slice());
    try std.testing.expect(!std.mem.eql(u8, before, page.snapshot()));
}

test "exhausted BigInt transaction cannot publish a journal after a successful action" {
    const a = std.testing.allocator;
    var source: std.Io.Writer.Allocating = .init(a);
    defer source.deinit();
    const out = &source.writer;
    try out.writeAll("<p id='label'>Start<div><button id='good' data-on-click=\"dom.setText('label','First');\">First</button>" ++
        "<button id='bad' data-on-click=\"dom.setText('label','Uncommitted');let x=1n<<4095n;");
    for (0..34) |_| try out.writeAll("x+1n;");
    try out.writeAll("\">Bad</button></div>");
    var page = try Page.init(a, source.written());
    defer page.deinit();
    const good = page.tree.rows[try page.tree.named("good")].key;
    const bad = page.tree.rows[try page.tree.named("bad")].key;
    try page.activate(1, good);
    const before = try a.dupe(u8, page.snapshot());
    defer a.free(before);
    const next_key = page.tree.next_key;
    try std.testing.expectError(error.BigIntLimit, page.activate(2, bad));
    try std.testing.expectEqual(@as(u32, 2), page.revision);
    try std.testing.expectEqual(next_key, page.tree.next_key);
    try std.testing.expectEqualStrings(before, page.snapshot());
    const label = try page.tree.named("label");
    try std.testing.expectEqualStrings("First", page.tree.rows[label + 1].changed_text.?.slice());
}
