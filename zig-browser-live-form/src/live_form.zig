const std = @import("std");
const dom = @import("dom");

pub const input_cap = 64 * 1024;
const node_cap = 1024;
const no_parent = std.math.maxInt(u32);

pub const Kind = enum(u32) { root = 1, text, heading, paragraph, button, container, link };
const Result = enum(u32) { applied = 0, stale, invalid, unavailable };
const Load = enum(u32) { loaded = 0, too_large, invalid, exhausted };

pub const ViewNode = struct {
    kind: Kind,
    parent: ?u32,
    text: []const u8,
    action: ?u32,
    disabled: bool,
};

const Node = struct {
    kind: Kind,
    parent: u32,
    start: usize,
    len: usize,
    action: u32,
    disabled: bool,
};

const Frame = struct {
    labels: [input_cap * 2]u8 = undefined,
    items: [node_cap]Node = undefined,
    count: usize = 0,
    used: usize = 0,

    fn append(self: *Frame, kind: Kind, parent: u32, disabled: bool) !u32 {
        if (self.count == self.items.len) return error.ViewLimit;
        const index: u32 = @intCast(self.count);
        self.items[index] = .{
            .kind = kind,
            .parent = parent,
            .start = self.used,
            .len = 0,
            .action = if (kind == .button) index + 1 else 0,
            .disabled = disabled,
        };
        self.count += 1;
        return index;
    }

    fn appendLabel(self: *Frame, index: u32, input: []const u8) !void {
        const node = &self.items[index];
        std.debug.assert(node.start + node.len == self.used);
        var i: usize = 0;
        while (i < input.len) {
            if (if (input[i] == '&') entity(input[i..]) else null) |decoded| {
                var encoded: [4]u8 = undefined;
                const n = std.unicode.utf8Encode(decoded.codepoint, &encoded) catch unreachable;
                try self.write(index, encoded[0..n]);
                i += decoded.len;
                continue;
            }
            try self.write(index, input[i..][0..1]);
            i += 1;
        }
    }

    fn write(self: *Frame, index: u32, bytes: []const u8) !void {
        if (bytes.len > self.labels.len - self.used) return error.TextLimit;
        @memcpy(self.labels[self.used..][0..bytes.len], bytes);
        self.used += bytes.len;
        self.items[index].len += bytes.len;
    }

    fn label(self: *const Frame, n: Node) []const u8 {
        return self.labels[n.start..][0..n.len];
    }
};

const Entity = struct { codepoint: u21, len: usize };

fn entity(source: []const u8) ?Entity {
    const stop = std.mem.indexOfScalar(u8, source[0..@min(source.len, 14)], ';') orelse return null;
    const name = source[1..stop];
    const cp: u21 = if (std.mem.eql(u8, name, "amp"))
        '&'
    else if (std.mem.eql(u8, name, "lt"))
        '<'
    else if (std.mem.eql(u8, name, "gt"))
        '>'
    else if (std.mem.eql(u8, name, "quot"))
        '"'
    else if (std.mem.eql(u8, name, "apos"))
        '\''
    else if (std.mem.eql(u8, name, "nbsp"))
        0xa0
    else if (name.len > 1 and name[0] == '#') blk: {
        const hex = name.len > 2 and (name[1] == 'x' or name[1] == 'X');
        const digits = name[(if (hex) @as(usize, 2) else 1)..];
        if (digits.len == 0) return null;
        for (digits) |ch| {
            if (!std.ascii.isDigit(ch) and !(hex and std.ascii.isHex(ch))) return null;
        }
        const parsed = std.fmt.parseInt(u32, digits, if (hex) 16 else 10) catch return null;
        if (parsed == 0 or parsed > 0x10ffff or (parsed >= 0xd800 and parsed <= 0xdfff)) return null;
        break :blk @intCast(parsed);
    } else return null;
    return .{ .codepoint = cp, .len = stop + 1 };
}

const Projection = struct {
    output: u32 = no_parent,
    label_owner: ?u32 = null,
    hidden: bool = false,
    disabled: bool = false,
};

pub const Engine = struct {
    staging: [input_cap]u8 = undefined,
    scratch: [256 * 1024]u8 = undefined,
    maps: [node_cap]Projection = undefined,
    frames: [2]Frame = .{ .{}, .{} },
    front: u1 = 0,
    rev: u32 = 0,
    picked: u32 = 0,

    fn state(self: *const Engine) *const Frame {
        return &self.frames[self.front];
    }

    pub fn displayCount(self: *const Engine) usize {
        return self.state().count;
    }

    pub fn displayNode(self: *const Engine, index: usize) ?ViewNode {
        const frame = self.state();
        if (index >= frame.count) return null;
        const node = frame.items[index];
        return .{
            .kind = node.kind,
            .parent = if (node.parent == no_parent) null else node.parent,
            .text = frame.label(node),
            .action = if (node.action == 0) null else node.action,
            .disabled = node.disabled or (node.action != 0 and self.picked != 0),
        };
    }

    pub fn load(self: *Engine, len: usize) Load {
        if (len > self.staging.len) return .too_large;
        if (self.rev == std.math.maxInt(u32)) return .exhausted;
        const next: u1 = self.front ^ 1;
        const frame = &self.frames[next];
        frame.count = 0;
        frame.used = 0;
        self.project(frame, self.staging[0..len]) catch return .invalid;
        self.front = next;
        self.rev += 1;
        self.picked = 0;
        return .loaded;
    }

    fn project(self: *Engine, frame: *Frame, source: []const u8) !void {
        var scratch = std.heap.FixedBufferAllocator.init(&self.scratch);
        const doc = try dom.parse(scratch.allocator(), source, .{ .bytes = input_cap, .nodes = node_cap, .depth = 64 });
        defer doc.deinit(scratch.allocator());
        _ = try frame.append(.root, no_parent, false);
        for (doc.nodes, 0..) |raw, i| {
            var mapping: Projection = if (raw.parent) |p| self.maps[p] else .{ .output = 0 };
            if (!mapping.hidden and raw.kind == .element) {
                const name = raw.value;
                // The parser borrows element names directly from source, so the
                // end offset of this slice anchors the opening tag attributes.
                const offset = @intFromPtr(name.ptr) - @intFromPtr(source.ptr) + name.len;
                const attrs = source[offset..];
                mapping.hidden = discardedSubtree(name) or attr(attrs, "hidden");
                if (dom.eq(name, "fieldset") and attr(attrs, "disabled")) mapping.disabled = true;
                if (!mapping.hidden and mapping.label_owner == null) {
                    if (elementKind(name)) |kind| {
                        const disabled = kind == .button and (mapping.disabled or attr(attrs, "disabled"));
                        mapping.output = try frame.append(kind, mapping.output, disabled);
                        if (kind == .button or kind == .link) mapping.label_owner = mapping.output;
                    }
                }
            } else if (!mapping.hidden and raw.kind == .text) {
                if (mapping.label_owner) |owner| {
                    try frame.appendLabel(owner, raw.value);
                } else if (dom.trim(raw.value).len != 0) {
                    const output = try frame.append(.text, mapping.output, false);
                    try frame.appendLabel(output, raw.value);
                }
            }
            self.maps[i] = mapping;
        }
        for (frame.items[0..frame.count], 0..) |*n, i| {
            if (n.kind == .button or n.kind == .link) {
                n.len = compactLabel(frame.labels[n.start..][0..n.len]);
            }
            std.debug.assert(n.parent == no_parent or n.parent < i);
            std.debug.assert(n.start <= frame.used and n.len <= frame.used - n.start);
        }
    }

    pub fn act(self: *Engine, observed: u32, id: u32) Result {
        if (observed != self.rev) return .stale;
        if (id == 0 or id > self.state().count) return .invalid;
        const n = self.state().items[id - 1];
        if (n.action != id) return .invalid;
        if (n.disabled or self.picked != 0 or self.rev == std.math.maxInt(u32)) return .unavailable;
        self.rev += 1;
        self.picked = id;
        return .applied;
    }
};

fn compactLabel(text: []u8) usize {
    var n: usize = 0;
    var pending = false;
    for (text) |byte| {
        if (std.ascii.isWhitespace(byte)) {
            pending = n != 0;
        } else {
            if (pending) {
                text[n] = ' ';
                n += 1;
                pending = false;
            }
            text[n] = byte;
            n += 1;
        }
    }
    return n;
}

fn discardedSubtree(name: []const u8) bool {
    for ([_][]const u8{ "head", "script", "style", "template", "iframe", "object", "svg", "math", "canvas", "noscript" }) |tag| {
        if (dom.eq(name, tag)) return true;
    }
    return false;
}

fn elementKind(name: []const u8) ?Kind {
    if (dom.eq(name, "button")) return .button;
    if (dom.eq(name, "a")) return .link;
    if (dom.eq(name, "p")) return .paragraph;
    if (name.len == 2 and std.ascii.toLower(name[0]) == 'h' and name[1] >= '1' and name[1] <= '6') return .heading;
    for ([_][]const u8{ "main", "section", "article", "div", "form", "fieldset", "header", "footer", "nav", "ul", "ol", "li" }) |tag| {
        if (dom.eq(name, tag)) return .container;
    }
    return null;
}

fn attr(src: []const u8, desired: []const u8) bool {
    var i: usize = 0;
    while (i < src.len) {
        if (std.ascii.isWhitespace(src[i]) or src[i] == '/') {
            i += 1;
            continue;
        }
        if (src[i] == '>') break;
        const start = i;
        while (i < src.len and !std.ascii.isWhitespace(src[i]) and src[i] != '=' and src[i] != '/' and src[i] != '>') : (i += 1) {}
        if (i == start) {
            i += 1;
            continue;
        }
        if (dom.eq(src[start..i], desired)) return true;
        while (i < src.len and std.ascii.isWhitespace(src[i])) : (i += 1) {}
        if (i == src.len or src[i] != '=') continue;
        i += 1;
        while (i < src.len and std.ascii.isWhitespace(src[i])) : (i += 1) {}
        if (i == src.len or src[i] == '>') break;
        if (src[i] == '"' or src[i] == '\'') {
            const q = src[i];
            i += 1;
            while (i < src.len and src[i] != q) : (i += 1) {}
            if (i < src.len) i += 1;
        } else {
            while (i < src.len and src[i] != '>' and !std.ascii.isWhitespace(src[i])) : (i += 1) {}
        }
    }
    return false;
}

var engine: Engine = .{};

export fn input_buffer() [*]u8 {
    return &engine.staging;
}
export fn load_page(len: u32) u32 {
    return @backingInt(engine.load(len));
}
export fn generation() u32 {
    return engine.rev;
}
export fn node_count() u32 {
    return @intCast(engine.state().count);
}
fn getNode(i: u32) ?Node {
    const frame = engine.state();
    return if (i < frame.count) frame.items[i] else null;
}
export fn node_kind(i: u32) u32 {
    return if (getNode(i)) |n| @backingInt(n.kind) else 0;
}
export fn node_parent(i: u32) u32 {
    return if (getNode(i)) |n| n.parent else no_parent;
}
export fn node_text_ptr(i: u32) ?[*]const u8 {
    return if (getNode(i)) |n| engine.state().label(n).ptr else null;
}
export fn node_text_len(i: u32) u32 {
    return if (getNode(i)) |n| @intCast(n.len) else 0;
}
export fn node_action(i: u32) u32 {
    return if (getNode(i)) |n| n.action else 0;
}
export fn node_disabled(i: u32) u32 {
    return if (getNode(i)) |n| @intFromBool(n.disabled or (n.action != 0 and engine.picked != 0)) else 0;
}
export fn last_action() u32 {
    return engine.picked;
}
export fn activate(rev: u32, id: u32) u32 {
    return @backingInt(engine.act(rev, id));
}

fn testLoad(e: *Engine, input: []const u8) Load {
    @memcpy(e.staging[0..input.len], input);
    return e.load(input.len);
}

fn testEngine() !*Engine {
    const e = try std.testing.allocator.create(Engine);
    e.front = 0;
    e.rev = 0;
    e.picked = 0;
    for (&e.frames) |*frame| {
        frame.count = 0;
        frame.used = 0;
    }
    return e;
}

test "HTML order, inert links and entity-decoded names derive from one projection" {
    const e = try testEngine();
    defer std.testing.allocator.destroy(e);
    try std.testing.expectEqual(Load.loaded, testLoad(e, "<main><h2>Planting</h2><p>Choose</p><button>Sign <b>up</b> &amp; save &#x2713;</button><a href='https://example.test'>Why?</a></main>"));
    const f = e.state();
    try std.testing.expectEqual(@as(usize, 8), f.count);
    try std.testing.expectEqual(Kind.heading, f.items[2].kind);
    try std.testing.expectEqual(Kind.button, f.items[6].kind);
    try std.testing.expectEqualStrings("Sign up & save ✓", f.label(f.items[6]));
    try std.testing.expectEqualStrings("Why?", f.label(f.items[7]));
    try std.testing.expectEqual(@as(u32, 0), f.items[7].action);
}

test "raw script style hidden and attribute quoted text cannot synthesize actions" {
    const e = try testEngine();
    defer std.testing.allocator.destroy(e);
    try std.testing.expectEqual(Load.loaded, testLoad(e, "<main><script>\"<button>a</button>\"</script><style>x{}</style><section hidden><button>quiet</button></section><button title='disabled'>Ready</button><button DISABLED='false'>No</button></main>"));
    const f = e.state();
    try std.testing.expectEqual(@as(usize, 4), f.count);
    try std.testing.expect(!f.items[2].disabled);
    try std.testing.expect(f.items[3].disabled);
    try std.testing.expectEqual(Result.unavailable, e.act(e.rev, f.items[3].action));
    try std.testing.expectEqual(@as(u32, 1), e.rev);
}

test "failed document leaves prior view, IDs and selected action unchanged" {
    const e = try testEngine();
    defer std.testing.allocator.destroy(e);
    try std.testing.expectEqual(Load.loaded, testLoad(e, "<button>One</button>"));
    try std.testing.expectEqual(Result.applied, e.act(e.rev, e.state().items[1].action));
    const before = e.rev;
    const id = e.picked;
    try std.testing.expectEqual(Load.invalid, testLoad(e, "<button>Broken"));
    try std.testing.expectEqual(Load.invalid, testLoad(e, "\xff"));
    try std.testing.expectEqual(Load.too_large, e.load(input_cap + 1));
    try std.testing.expectEqual(before, e.rev);
    try std.testing.expectEqual(id, e.picked);
    try std.testing.expectEqualStrings("One", e.state().label(e.state().items[1]));
}

test "same label document replacement invalidates old observation even when IDs coincide" {
    const e = try testEngine();
    defer std.testing.allocator.destroy(e);
    try std.testing.expectEqual(Load.loaded, testLoad(e, "<button>Confirm</button>"));
    const rev = e.rev;
    const id = e.state().items[1].action;
    try std.testing.expectEqual(Load.loaded, testLoad(e, "<button>Confirm</button>"));
    try std.testing.expectEqual(id, e.state().items[1].action);
    try std.testing.expectEqual(Result.stale, e.act(rev, id));
    try std.testing.expectEqual(@as(u32, 0), e.picked);
    try std.testing.expectEqual(Result.applied, e.act(e.rev, id));
    try std.testing.expectEqual(Result.unavailable, e.act(e.rev, id));
}

test "foreign markup remains inert and visible action labels normalize whitespace" {
    const e = try testEngine();
    defer std.testing.allocator.destroy(e);
    try std.testing.expectEqual(Load.loaded, testLoad(e, "<svg><button>Foreign</button></svg><button>  Confirm \n<b>shift</b>  </button>"));
    try std.testing.expectEqual(@as(usize, 2), e.displayCount());
    try std.testing.expectEqualStrings("Confirm shift", e.displayNode(1).?.text);
}

test "node pressure does not change the published document" {
    const e = try testEngine();
    defer std.testing.allocator.destroy(e);
    try std.testing.expectEqual(Load.loaded, testLoad(e, "<p>Original</p>"));
    const fragment = "<p>item</p>";
    for (0..node_cap) |i| @memcpy(e.staging[i * fragment.len ..][0..fragment.len], fragment);
    try std.testing.expectEqual(Load.invalid, e.load(fragment.len * node_cap));
    try std.testing.expectEqual(@as(u32, 1), e.rev);
    try std.testing.expectEqualStrings("Original", e.displayNode(2).?.text);
}
