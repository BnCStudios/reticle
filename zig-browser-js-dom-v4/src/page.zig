const std = @import("std");
const dom = @import("dom");
const layout = @import("layout");
const intake = @import("intake");
const vm = @import("vm");
const events = @import("events");

pub const max_input = intake.max_input;
pub const max_sealed_stylesheet_bytes = intake.stylesheet_byte_limit;
pub const max_sealed_stylesheets = intake.max_linked_stylesheets;
pub const max_dispatches: usize = 8;
pub const max_mutations: usize = 64;
const max_ids = 128;
const max_handlers = 32;
const max_text = 192;
pub const view: layout.Options = .{ .width = 480, .height = 260, .outer = 16, .padding = 8, .cell_width = 10, .line_height = 18 };

pub const InputModality = enum { agent, pointer, keyboard };

const Range = struct { start: usize, end: usize };
const Element = struct {
    id: []const u8,
    index: u32,
    parent: ?u32,
    inner: ?Range,
    insert: usize,
    hidden: ?Range,
    disabled: ?Range,
    can_disable: bool,
};
const Handler = struct {
    id: []const u8,
    source: []const u8,
    capture: bool = false,
};
const Attr = struct { key: []const u8, value: []const u8, range: Range };

const Tag = struct {
    source: []const u8,
    at: usize,
    end: usize,

    fn init(source: []const u8, name: []const u8) !Tag {
        const after = offset(source, name) + name.len;
        var quote: ?u8 = null;
        for (source[after..], after..) |c, i| {
            if (quote) |q| {
                if (c == q) quote = null;
            } else switch (c) {
                '"', '\'' => quote = c,
                '>' => return .{ .source = source, .at = after, .end = i },
                else => {},
            }
        }
        return error.InvalidMarkup;
    }

    fn next(self: *Tag) !?Attr {
        const s = self.source;
        while (self.at < self.end and ws(s[self.at])) self.at += 1;
        if (self.at == self.end) return null;
        if (s[self.at] == '/' and self.at + 1 == self.end) {
            self.at = self.end;
            return null;
        }
        const begin = self.at;
        while (self.at < self.end and !ws(s[self.at]) and s[self.at] != '=') : (self.at += 1) {}
        if (begin == self.at) return error.InvalidAttribute;
        const key = s[begin..self.at];
        while (self.at < self.end and ws(s[self.at])) self.at += 1;
        var value: []const u8 = "";
        var end = begin + key.len;
        if (self.at < self.end and s[self.at] == '=') {
            self.at += 1;
            while (self.at < self.end and ws(s[self.at])) self.at += 1;
            if (self.at == self.end) return error.InvalidAttribute;
            const q = s[self.at];
            if (q == '\'' or q == '"') {
                self.at += 1;
                const start = self.at;
                while (self.at < self.end and s[self.at] != q) self.at += 1;
                if (self.at == self.end) return error.InvalidAttribute;
                value = s[start..self.at];
                self.at += 1;
            } else {
                const start = self.at;
                while (self.at < self.end and !ws(s[self.at])) self.at += 1;
                value = s[start..self.at];
            }
            end = self.at;
        }
        return .{ .key = key, .value = value, .range = .{ .start = begin, .end = end } };
    }
};

fn ws(c: u8) bool {
    return c == ' ' or c == '\t' or c == '\r' or c == '\n' or c == '\x0c';
}

fn offset(source: []const u8, value: []const u8) usize {
    return @intFromPtr(value.ptr) - @intFromPtr(source.ptr);
}

fn equal(a: []const u8, b: []const u8) bool {
    return std.mem.eql(u8, a, b);
}

fn closing(source: []const u8, start: usize, tag: []const u8) !usize {
    var at = start;
    while (std.mem.indexOfScalarPos(u8, source, at, '<')) |i| {
        at = i + 1;
        if (source.len - i < tag.len + 3 or source[i + 1] != '/' or !dom.eq(source[i + 2 ..][0..tag.len], tag)) continue;
        var end = i + 2 + tag.len;
        while (end < source.len and ws(source[end])) end += 1;
        if (end < source.len and source[end] == '>') return i;
    }
    return error.NoClosingTag;
}

const Index = struct {
    elements: [max_ids]Element = undefined,
    count: usize = 0,
    handlers: [max_handlers]Handler = undefined,
    handler_count: usize = 0,

    fn find(self: *const Index, id: []const u8) ?usize {
        for (self.elements[0..self.count], 0..) |element, i| if (equal(element.id, id)) return i;
        return null;
    }

    fn findByNode(self: *const Index, node: u32) ?usize {
        for (self.elements[0..self.count], 0..) |element, i| if (element.index == node) return i;
        return null;
    }

    fn byNode(self: *const Index, node: u32) ?[]const u8 {
        for (self.elements[0..self.count]) |element| if (element.index == node) return element.id;
        return null;
    }

    fn addHandler(self: *Index, id: []const u8, source: []const u8, capture: bool) !void {
        if (self.handler_count == max_handlers) return error.HandlerLimit;
        if (self.handlerFor(id, capture) != null) return error.DuplicateHandler;
        self.handlers[self.handler_count] = .{ .id = id, .source = source, .capture = capture };
        self.handler_count += 1;
    }

    fn handlerFor(self: *const Index, id: []const u8, capture: bool) ?[]const u8 {
        for (self.handlers[0..self.handler_count]) |item| {
            if (item.capture == capture and equal(item.id, id)) return item.source;
        }
        return null;
    }

    fn hasAnyHandler(self: *const Index, id: []const u8) bool {
        for (self.handlers[0..self.handler_count]) |item| if (equal(item.id, id)) return true;
        return false;
    }

    fn hasRouteHandler(self: *const Index, element: Element) bool {
        var current: ?Element = element;
        var hops: usize = 0;
        while (current) |item| : (hops += 1) {
            if (hops > events.max_depth) return false;
            if (self.hasAnyHandler(item.id)) return true;
            current = if (item.parent) |parent_node|
                if (self.findByNode(parent_node)) |idx| self.elements[idx] else null
            else
                null;
        }
        return false;
    }
};

fn index(allocator: std.mem.Allocator, source: []const u8, sealed_profile: bool) !Index {
    const document = try dom.parse(allocator, source, .{ .bytes = max_input, .nodes = 1024, .depth = 64 });
    defer document.deinit(allocator);
    var result: Index = .{};
    nodes: for (document.nodes, 0..) |node, i| {
        if (node.kind != .element) continue;
        var tag = try Tag.init(source, node.value);
        var id: ?[]const u8 = null;
        var click: ?[]const u8 = null;
        var click_capture: ?[]const u8 = null;
        var inline_click: ?[]const u8 = null;
        var hidden: ?Range = null;
        var disabled: ?Range = null;
        var script_plain = true;
        while (try tag.next()) |attr| {
            if (dom.eq(attr.key, "id")) {
                if (id != null) return error.DuplicateIdAttribute;
                if (attr.value.len == 0 or attr.value.len > 64) return error.InvalidId;
                for (attr.value) |c| if (!(std.ascii.isAlphanumeric(c) or c == '-' or c == '_')) return error.InvalidId;
                id = attr.value;
            } else if (dom.eq(attr.key, "hidden")) {
                if (hidden != null) return error.DuplicateHiddenAttribute;
                hidden = attr.range;
            } else if (dom.eq(attr.key, "disabled")) {
                if (disabled != null) return error.DuplicateDisabledAttribute;
                disabled = attr.range;
            } else if (dom.eq(attr.key, "data-on-click")) {
                if (click != null or click_capture != null) return error.DuplicateHandlerAttribute;
                click = attr.value;
            } else if (dom.eq(attr.key, "data-on-click-capture")) {
                if (click != null or click_capture != null) return error.DuplicateHandlerAttribute;
                click_capture = attr.value;
            } else if (dom.eq(attr.key, "onclick")) {
                if (inline_click != null) return error.DuplicateHandlerAttribute;
                inline_click = attr.value;
            } else if (dom.eq(attr.key, "src") or (dom.eq(attr.key, "type") and !dom.eq(attr.value, "text/javascript"))) {
                script_plain = false;
            }
        }
        if (dom.eq(node.value, "script")) {
            var p = node.parent;
            while (p) |ancestor| : (p = document.nodes[ancestor].parent) {
                const name = document.nodes[ancestor].value;
                if (dom.eq(name, "template") or dom.eq(name, "svg") or dom.eq(name, "math") or dom.eq(name, "noscript")) break;
            } else {
                const capture_phase = click_capture != null;
                const handler_target = click orelse click_capture orelse {
                    if (sealed_profile) return error.UnboundScriptedStartup;
                    continue :nodes;
                };
                if (!script_plain) return error.ExternalOrUnsupportedScript;
                const stop = try closing(source, tag.end + 1, node.value);
                try result.addHandler(handler_target, source[tag.end + 1 .. stop], capture_phase);
            }
            continue;
        }
        const key = id orelse continue;
        if (dom.eq(node.value, "button")) if (inline_click) |handler_text| {
            if (handler_text.len == 0) return error.EmptyHandler;
            if (std.mem.indexOfScalar(u8, handler_text, '&') != null) return error.UnsupportedHandlerEntity;
            try result.addHandler(key, handler_text, false);
        };
        if (result.count == max_ids) return error.IdLimit;
        if (result.find(key) != null) return error.DuplicateId;
        var parent_node: ?u32 = null;
        var p = node.parent;
        while (p) |ancestor| : (p = document.nodes[ancestor].parent) {
            const candidate: u32 = @intCast(ancestor + 1);
            if (result.byNode(candidate) != null) {
                parent_node = candidate;
                break;
            }
        }
        const can_text = dom.eq(node.value, "p") or dom.eq(node.value, "button") or dom.eq(node.value, "h1") or dom.eq(node.value, "h2") or dom.eq(node.value, "li");
        var inner: ?Range = null;
        if (can_text) {
            const close = try closing(source, tag.end + 1, node.value);
            const text = source[tag.end + 1 .. close];
            if (std.mem.indexOfScalar(u8, text, '<') == null) inner = .{ .start = tag.end + 1, .end = close };
        }
        result.elements[result.count] = .{
            .id = key,
            .index = @intCast(i + 1),
            .parent = parent_node,
            .inner = inner,
            .insert = offset(source, node.value) + node.value.len,
            .hidden = hidden,
            .disabled = disabled,
            .can_disable = dom.eq(node.value, "button"),
        };
        result.count += 1;
    }
    return result;
}

const Change = struct {
    hidden: ?bool = null,
    disabled: ?bool = null,
    text: ?[max_text]u8 = null,
    len: usize = 0,
};

const Journal = struct {
    source: []const u8,
    index: *const Index,
    changes: [max_ids]Change = @splat(.{}),
    calls: usize = 0,
    failed: bool = false,
    active_context: ?events.Context = null,
    prevent_default: bool = false,
    stop_propagation: bool = false,
    stop_immediate: bool = false,
    follow_up: ?events.Event = null,

    fn handle(self: *Journal, event: events.Context) !events.Flow {
        if (event.event.kind != .click) return error.UnexpectedTypedEvent;
        if (event.listener.id == 0 or event.listener.id > self.index.handler_count) return error.UnexpectedTypedEvent;
        const handler = self.index.handlers[event.listener.id - 1];
        self.active_context = event;
        self.prevent_default = false;
        self.stop_propagation = false;
        self.stop_immediate = false;
        self.follow_up = null;
        defer self.active_context = null;
        var state: vm.State = .{};
        _ = try state.run(handler.source, .{ .ctx = self, .call = call });
        if (self.failed) return error.HostMutationRejected;
        return .{
            .prevent_default = self.prevent_default,
            .stop_propagation = self.stop_propagation,
            .stop_immediate = self.stop_immediate,
            .enqueue = self.follow_up,
        };
    }

    fn call(opaque_self: *anyopaque, name: []const u8, args: []const vm.Value) ?vm.Value {
        const self: *Journal = @ptrCast(@alignCast(opaque_self));
        const result = self.perform(name, args) orelse {
            self.failed = true;
            return null;
        };
        return result;
    }

    fn perform(self: *Journal, name: []const u8, args: []const vm.Value) ?vm.Value {
        if (self.calls >= max_mutations) return null;
        self.calls += 1;
        if (equal(name, "event.preventDefault")) {
            if (args.len != 0) return null;
            self.prevent_default = true;
            return .undefined;
        }
        if (equal(name, "event.stopPropagation")) {
            if (args.len != 0) return null;
            self.stop_propagation = true;
            return .undefined;
        }
        if (equal(name, "event.stopImmediatePropagation")) {
            if (args.len != 0) return null;
            self.stop_immediate = true;
            return .undefined;
        }
        if (equal(name, "event.defaultPrevented")) {
            if (args.len != 0) return null;
            const ctx = self.active_context orelse return null;
            return .{ .boolean = ctx.default_prevented or self.prevent_default };
        }
        if (equal(name, "event.phase")) {
            if (args.len != 0) return null;
            const ctx = self.active_context orelse return null;
            const phase_name: []const u8 = switch (ctx.phase) {
                .capturing => "capturing",
                .at_target => "at_target",
                .bubbling => "bubbling",
            };
            return .{ .string = vm.String.init(phase_name) catch return null };
        }
        if (equal(name, "event.target")) {
            if (args.len != 0) return null;
            const ctx = self.active_context orelse return null;
            const target_id = self.index.byNode(ctx.event.target) orelse return null;
            return .{ .string = vm.String.init(target_id) catch return null };
        }
        if (equal(name, "event.currentTarget")) {
            if (args.len != 0) return null;
            const ctx = self.active_context orelse return null;
            const current_id = self.index.byNode(ctx.current_target) orelse return null;
            return .{ .string = vm.String.init(current_id) catch return null };
        }
        if (equal(name, "event.enqueueClick")) {
            if (args.len != 1 or args[0] != .string or self.follow_up != null) return null;
            const n = self.index.find(args[0].string.slice()) orelse return null;
            const element = self.index.elements[n];
            const change = &self.changes[n];
            const is_hidden = change.hidden orelse (element.hidden != null);
            const is_disabled = element.can_disable and (change.disabled orelse (element.disabled != null));
            if (is_hidden or is_disabled) return null;
            self.follow_up = .{ .kind = .click, .target = element.index };
            return .undefined;
        }
        if (args.len == 0 or args[0] != .string) return null;
        const n = self.index.find(args[0].string.slice()) orelse return null;
        const change = &self.changes[n];
        const element = self.index.elements[n];
        if (equal(name, "dom.setText")) {
            if (args.len != 2 or args[1] != .string or element.inner == null) return null;
            const value = args[1].string.slice();
            if (value.len > max_text) return null;
            for (value) |byte| if (byte < ' ' or byte > '~') return null;
            change.text = @splat(0);
            @memcpy(change.text.?[0..value.len], value);
            change.len = value.len;
            return .undefined;
        } else if (equal(name, "dom.setHidden")) {
            if (args.len != 2 or args[1] != .boolean) return null;
            change.hidden = args[1].boolean;
            return .undefined;
        } else if (equal(name, "dom.setDisabled")) {
            if (args.len != 2 or args[1] != .boolean or !element.can_disable) return null;
            change.disabled = args[1].boolean;
            return .undefined;
        } else if (equal(name, "dom.isDisabled")) {
            if (args.len != 1 or !element.can_disable) return null;
            return .{ .boolean = change.disabled orelse (element.disabled != null) };
        } else if (equal(name, "dom.getText")) {
            if (args.len != 1 or element.inner == null) return null;
            if (change.text) |*value| return .{ .string = vm.String.init(value[0..change.len]) catch return null };
            const body = element.inner.?;
            var buf: [max_text]u8 = undefined;
            const decoded = decodeText(self.source[body.start..body.end], &buf) orelse return null;
            return .{ .string = vm.String.init(decoded) catch return null };
        } else if (equal(name, "dom.isHidden")) {
            if (args.len != 1) return null;
            return .{ .boolean = change.hidden orelse (element.hidden != null) };
        }
        return null;
    }
};

fn decodeText(input: []const u8, out: []u8) ?[]const u8 {
    var i: usize = 0;
    var n: usize = 0;
    const entities = .{ .{ "&amp;", '&' }, .{ "&lt;", '<' }, .{ "&gt;", '>' }, .{ "&quot;", '"' }, .{ "&apos;", '\'' } };
    while (i < input.len) {
        if (n == out.len) return null;
        if (input[i] == '&') {
            inline for (entities) |entity| {
                if (std.mem.startsWith(u8, input[i..], entity[0])) {
                    out[n] = entity[1];
                    n += 1;
                    i += entity[0].len;
                    break;
                }
            } else return null;
        } else {
            out[n] = input[i];
            n += 1;
            i += 1;
        }
    }
    return out[0..n];
}

const Splice = struct { range: Range, text: []const u8, escape: bool = false };

fn escape(output: *std.Io.Writer, value: []const u8) !void {
    for (value) |c| switch (c) {
        '&' => try output.writeAll("&amp;"),
        '<' => try output.writeAll("&lt;"),
        '>' => try output.writeAll("&gt;"),
        '"' => try output.writeAll("&quot;"),
        '\'' => try output.writeAll("&apos;"),
        else => try output.writeByte(c),
    };
}
fn less(_: void, a: Splice, b: Splice) bool {
    return if (a.range.start == b.range.start) a.range.end < b.range.end else a.range.start < b.range.start;
}

fn apply(journal: *const Journal, writer: *std.Io.Writer) !void {
    var edits: [max_ids * 3]Splice = undefined;
    var n: usize = 0;
    for (journal.index.elements[0..journal.index.count], journal.changes[0..journal.index.count]) |item, *change| {
        if (change.hidden) |hide| {
            if (hide and item.hidden == null) {
                edits[n] = .{ .range = .{ .start = item.insert, .end = item.insert }, .text = " hidden" };
                n += 1;
            } else if (!hide and item.hidden != null) {
                edits[n] = .{ .range = item.hidden.?, .text = "" };
                n += 1;
            }
        }
        if (change.disabled) |disabled| {
            if (disabled and item.disabled == null) {
                edits[n] = .{ .range = .{ .start = item.insert, .end = item.insert }, .text = " disabled" };
                n += 1;
            } else if (!disabled and item.disabled != null) {
                edits[n] = .{ .range = item.disabled.?, .text = "" };
                n += 1;
            }
        }
        if (change.text) |*text| {
            edits[n] = .{ .range = item.inner.?, .text = text[0..change.len], .escape = true };
            n += 1;
        }
    }
    std.mem.sort(Splice, edits[0..n], {}, less);
    var at: usize = 0;
    for (edits[0..n]) |e| {
        if (e.range.start < at) return error.OverlappingActions;
        try writer.writeAll(journal.source[at..e.range.start]);
        if (e.escape) try escape(writer, e.text) else try writer.writeAll(e.text);
        at = e.range.end;
    }
    try writer.writeAll(journal.source[at..]);
}

pub const SealedStylesheet = struct {
    pub const Entry = struct { href: []const u8, sha256: [32]u8, bytes: []const u8 };
    const Owned = struct { href: []const u8, bytes: []const u8 };

    a: std.mem.Allocator,
    document_sha256: [32]u8,
    sheets: [max_sealed_stylesheets]Owned = undefined,
    count: usize = 0,

    pub fn init(a: std.mem.Allocator, document_sha256: [32]u8, href: []const u8, expected: [32]u8, body: []const u8) !SealedStylesheet {
        return initMany(a, document_sha256, &.{.{ .href = href, .sha256 = expected, .bytes = body }});
    }

    pub fn initMany(a: std.mem.Allocator, document_sha256: [32]u8, entries: []const Entry) !SealedStylesheet {
        if (entries.len == 0 or entries.len > max_sealed_stylesheets) return error.StylesheetLimit;
        var remaining: usize = max_sealed_stylesheet_bytes;
        for (entries, 0..) |entry, i| {
            const href = entry.href;
            if (href.len == 0 or href.len > 512 or
                std.mem.indexOfAny(u8, href, "?#:%&\\") != null or std.mem.startsWith(u8, href, "//"))
                return error.UnsupportedStylesheetPolicy;
            for (href) |c| if (c <= ' ' or c >= 0x7f) return error.UnsupportedStylesheetPolicy;
            for (entries[0..i]) |prior| {
                if (std.mem.eql(u8, prior.href, href)) return error.UnlistedCaptureStylesheet;
            }
            if (entry.bytes.len == 0 or entry.bytes.len > remaining) return error.StylesheetLimit;
            remaining -= entry.bytes.len;
            if (!std.mem.eql(u8, &sha256(entry.bytes), &entry.sha256)) return error.StylesheetIntegrityMismatch;
        }
        var result: SealedStylesheet = .{ .a = a, .document_sha256 = document_sha256 };
        errdefer result.deinit();
        for (entries) |entry| {
            const owned_href = try a.dupe(u8, entry.href);
            errdefer a.free(owned_href);
            const owned_body = try a.dupe(u8, entry.bytes);
            result.sheets[result.count] = .{ .href = owned_href, .bytes = owned_body };
            result.count += 1;
        }
        return result;
    }

    pub fn deinit(self: SealedStylesheet) void {
        for (self.sheets[0..self.count]) |sheet| {
            self.a.free(sheet.href);
            self.a.free(sheet.bytes);
        }
    }

    fn sha256(bytes: []const u8) [32]u8 {
        var digest: [32]u8 = undefined;
        std.crypto.hash.sha2.Sha256.hash(bytes, &digest, .{});
        return digest;
    }

    const Load = struct {
        pinned: *const SealedStylesheet,
        next: usize = 0,

        fn load(ctx: *anyopaque, href: []const u8, remaining: usize) ![]const u8 {
            const self: *Load = @ptrCast(@alignCast(ctx));
            if (self.next == self.pinned.count) return error.UnlistedCaptureStylesheet;
            const sheet = self.pinned.sheets[self.next];
            if (!std.mem.eql(u8, href, sheet.href)) return error.UnlistedCaptureStylesheet;
            if (sheet.bytes.len > remaining) return error.StylesheetLimit;
            self.next += 1;
            return sheet.bytes;
        }
    };
};

pub const Page = struct {
    a: std.mem.Allocator,
    source: []u8,
    map: Index,
    frame: *intake.Frame,
    styles: ?*const SealedStylesheet = null,
    generation: u32 = 1,
    last_click_prevented: ?bool = null,

    pub fn init(a: std.mem.Allocator, html: []const u8) !Page {
        return initCandidate(a, html, null);
    }

    pub fn initWithStyles(a: std.mem.Allocator, html: []const u8, styles: *const SealedStylesheet) !Page {
        if (html.len > max_input) return error.InputLimit;
        if (!std.mem.eql(u8, &SealedStylesheet.sha256(html), &styles.document_sha256))
            return error.StylesheetIntegrityMismatch;
        return initCandidate(a, html, styles);
    }

    fn initCandidate(a: std.mem.Allocator, html: []const u8, styles: ?*const SealedStylesheet) !Page {
        if (html.len > max_input) return error.InputLimit;
        const source = try a.dupe(u8, html);
        errdefer a.free(source);
        const frame = try a.create(intake.Frame);
        errdefer a.destroy(frame);
        frame.* = .{};
        const map = try index(a, source, styles != null);
        if (styles) |sealed| {
            var state: SealedStylesheet.Load = .{ .pinned = sealed };
            try intake.buildWithStyles(a, source, view, .{ .ctx = &state, .load = SealedStylesheet.Load.load }, frame);
            if (state.next != sealed.count) return error.UnlistedCaptureStylesheet;
        } else {
            try intake.build(a, source, view, frame);
        }
        return .{ .a = a, .source = source, .map = map, .frame = frame, .styles = styles };
    }

    pub fn deinit(self: *Page) void {
        self.a.free(self.source);
        self.a.destroy(self.frame);
    }

    pub fn activate(self: *Page, expected: u32, id: []const u8) !void {
        return self.activateTarget(expected, id, .agent);
    }

    pub fn activateKeyboard(self: *Page, expected: u32, id: []const u8) !void {
        return self.activateTarget(expected, id, .keyboard);
    }

    pub fn activatePointer(self: *Page, expected: u32, x: u32, y: u32) !void {
        if (expected != self.generation) return error.StaleGeneration;
        const hit_id = self.hitTestActionable(x, y) orelse return error.NoActionableTargetAtPoint;
        return self.activateTarget(expected, hit_id, .pointer);
    }

    pub fn hitTestActionable(self: *const Page, x: u32, y: u32) ?[]const u8 {
        var matched: ?[]const u8 = null;
        for (self.frame.boxes[0..self.frame.result.boxes_written]) |box| {
            if (!box.geometry.actionable) continue;
            const rect = box.geometry.visible orelse continue;
            if (x >= rect.x and x < rect.x + rect.width and y >= rect.y and y < rect.y + rect.height) {
                if (self.map.byNode(box.source_node)) |id| matched = id;
            }
        }
        return matched;
    }

    pub fn actionRect(self: *const Page, id: []const u8) ?layout.Rect {
        const idx = self.map.find(id) orelse return null;
        const element = self.map.elements[idx];
        for (self.frame.boxes[0..self.frame.result.boxes_written]) |box| {
            if (box.source_node == element.index and box.geometry.actionable) {
                return box.geometry.visible;
            }
        }
        return null;
    }

    fn activateTarget(self: *Page, expected: u32, id: []const u8, modality: InputModality) !void {
        _ = modality;
        if (expected != self.generation) return error.StaleGeneration;
        const next = std.math.add(u32, expected, 1) catch return error.GenerationLimit;
        const element = self.map.elements[self.map.find(id) orelse return error.UnknownElement];
        for (self.frame.boxes[0..self.frame.result.boxes_written]) |box| {
            if (box.source_node == element.index and box.geometry.actionable) break;
        } else return error.InactiveControl;
        if (!self.map.hasRouteHandler(element)) return error.NoHandler;
        var journal: Journal = .{ .source = self.source, .index = &self.map };
        var event_state: events.State = .{};
        for (self.map.elements[0..self.map.count]) |item| {
            try event_state.addNode(item.index, item.parent);
        }
        for (self.map.handlers[0..self.map.handler_count], 0..) |handler, i| {
            const target_idx = self.map.find(handler.id) orelse continue;
            const target_node = self.map.elements[target_idx].index;
            try event_state.addListener(.{
                .node = target_node,
                .kind = .click,
                .id = @intCast(i + 1),
                .capture = handler.capture,
            });
        }
        event_state.assertInvariants();
        try event_state.enqueue(.{ .kind = .click, .target = element.index });
        const drain = try event_state.dispatchDrain(max_dispatches, &journal, Journal.handle);
        if (drain.invoked == 0) return error.UnexpectedDispatch;
        var output: std.Io.Writer.Allocating = .init(self.a);
        defer output.deinit();
        try apply(&journal, &output.writer);
        var candidate = try initCandidate(self.a, output.written(), self.styles);
        candidate.generation = next;
        candidate.last_click_prevented = drain.first_default_prevented;
        self.deinit();
        self.* = candidate;
    }

    pub fn idForNode(self: *const Page, node: u32) ?[]const u8 {
        return self.map.byNode(node);
    }

    pub fn hasHandler(self: *const Page, id: []const u8) bool {
        const idx = self.map.find(id) orelse return self.map.hasAnyHandler(id);
        return self.map.hasRouteHandler(self.map.elements[idx]);
    }

    pub fn snapshot(self: *const Page, out: *std.Io.Writer) !void {
        var svg: std.Io.Writer.Allocating = .init(self.a);
        defer svg.deinit();
        try svg.writer.print("<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 {d} {d}\">", .{ view.width, view.height });
        const Action = struct { id: []const u8, label: []const u8, rect: layout.Rect };
        var actions: [layout.max_blocks]Action = undefined;
        var count: usize = 0;
        for (self.frame.boxes[0..self.frame.result.boxes_written]) |item| {
            const box = item.geometry;
            if (box.visible == null and !box.visible_text_overflow) continue;
            const rect: layout.Rect = box.visible orelse .{ .x = 0, .y = 0, .width = 0, .height = 0 };
            const text = self.frame.label(box.id).?;
            if (item.control) try svg.writer.print("<rect x=\"{d}\" y=\"{d}\" width=\"{d}\" height=\"{d}\" fill=\"{s}\"/>", .{
                rect.x, rect.y, rect.width, rect.height, if (item.disabled) "#687285" else "#143f73",
            });
            if (box.actionable) if (self.map.findByNode(item.source_node)) |idx| {
                const element = self.map.elements[idx];
                if (self.map.hasRouteHandler(element)) {
                    actions[count] = .{ .id = element.id, .label = text, .rect = rect };
                    count += 1;
                }
            };
            for (self.frame.lines[box.first_line..][0..box.line_count]) |line| {
                if (line.rect.y >= view.height) continue;
                try svg.writer.print("<text font-family=\"monospace\" x=\"{d}\" y=\"{d}\" fill=\"", .{ line.rect.x, line.rect.y + 14 });
                if (item.color) |c| {
                    try svg.writer.print("#{x:0>2}{x:0>2}{x:0>2}", .{ c.r, c.g, c.b });
                } else try svg.writer.writeAll(if (item.control) "#ffffff" else "#18232d");
                try svg.writer.writeAll("\">");
                try escape(&svg.writer, text[line.byte_start..line.byte_end]);
                try svg.writer.writeAll("</text>");
            }
        }
        try svg.writer.writeAll("</svg>");
        try std.json.Stringify.value(.{
            .schema = "zig-js-page/1",
            .generation = self.generation,
            .click_default_prevented = self.last_click_prevented,
            .actions = actions[0..count],
            .svg = svg.written(),
        }, .{}, out);
    }
};

test "parse-script failure rolls back an earlier staged edit in the same Page" {
    const a = std.testing.allocator;
    var page = try Page.init(a, "<p id=status>Ready</p><button id=go>Go</button><script data-on-click=go>dom.setText('status','Never'); dom.setText('missing','oops');</script>");
    defer page.deinit();
    if (page.activate(1, "go")) |_| return error.ExpectedFailure else |_| {}
    try std.testing.expectEqual(@as(u32, 1), page.generation);
    try std.testing.expectEqualStrings("Ready", page.frame.label(page.map.elements[page.map.find("status").?].index).?);
}

test "rejected layout preserves action and revision; another action can then commit" {
    const a = std.testing.allocator;
    var page = try Page.init(a, "<p id=status>Ready</p><section id=bad hidden><table></table></section><button id=go>Go</button><button id=retry>Retry</button><script data-on-click=go>dom.setText('status','Never');dom.setHidden('bad',false);</script><script data-on-click=retry>dom.setText('status','Saved');</script>");
    defer page.deinit();
    try std.testing.expectError(error.UnsupportedElement, page.activate(1, "go"));
    try std.testing.expectEqual(@as(u32, 1), page.generation);
    try std.testing.expectEqualStrings("Ready", page.frame.label(page.map.elements[page.map.find("status").?].index).?);
    try page.activate(1, "retry");
    try std.testing.expectEqual(@as(u32, 2), page.generation);
    try std.testing.expectEqualStrings("Saved", page.frame.label(page.map.elements[page.map.find("status").?].index).?);
}

test "ancestor capture, target, bubble, stopPropagation, and follow-up queue run in deterministic order" {
    const a = std.testing.allocator;
    const html =
        \\<section id="panel">
        \\  <p id="log">Init</p>
        \\  <button id="go">Go</button>
        \\  <button id="stop">Stop</button>
        \\  <button id="next" disabled>Next</button>
        \\</section>
        \\<script data-on-click-capture="panel">
        \\  dom.setText('log', dom.getText('log') + '|C:' + event.target());
        \\</script>
        \\<script data-on-click="go">
        \\  dom.setText('log', dom.getText('log') + '|T:' + event.phase());
        \\  dom.setDisabled('next', false);
        \\  event.enqueueClick('next');
        \\</script>
        \\<script data-on-click="next">
        \\  dom.setText('log', dom.getText('log') + '|N:' + event.currentTarget());
        \\</script>
        \\<script data-on-click="stop">
        \\  dom.setText('log', 'Stopped');
        \\  event.stopPropagation();
        \\  event.preventDefault();
        \\</script>
        \\<script data-on-click="panel">
        \\  dom.setText('log', dom.getText('log') + '|B:' + event.target());
        \\</script>
    ;
    var page = try Page.init(a, html);
    defer page.deinit();
    try page.activate(1, "go");
    try std.testing.expectEqual(@as(u32, 2), page.generation);
    try std.testing.expectEqual(@as(?bool, false), page.last_click_prevented);
    try std.testing.expectEqualStrings(
        "Init|C:go|T:at_target|B:go|C:next|N:next|B:next",
        page.frame.label(page.map.elements[page.map.find("log").?].index).?,
    );
    try page.activate(2, "stop");
    try std.testing.expectEqual(@as(u32, 3), page.generation);
    try std.testing.expectEqual(@as(?bool, true), page.last_click_prevented);
    try std.testing.expectEqualStrings(
        "Stopped",
        page.frame.label(page.map.elements[page.map.find("log").?].index).?,
    );
}

test "dispatch budget and mutation budget overflow roll back cleanly without partial frame" {
    const a = std.testing.allocator;
    const loop_html =
        \\<p id="status">Ready</p>
        \\<button id="loop">Loop</button>
        \\<script data-on-click="loop">
        \\  dom.setText('status', 'Mutated');
        \\  event.enqueueClick('loop');
        \\</script>
    ;
    var loop_page = try Page.init(a, loop_html);
    defer loop_page.deinit();
    try std.testing.expectError(error.DispatchBudgetExceeded, loop_page.activate(1, "loop"));
    try std.testing.expectEqual(@as(u32, 1), loop_page.generation);
    try std.testing.expectEqualStrings("Ready", loop_page.frame.label(loop_page.map.elements[loop_page.map.find("status").?].index).?);

    const hidden_follow_up =
        \\<p id="status">Ready</p>
        \\<button id="go">Go</button>
        \\<button id="secret" hidden>Secret</button>
        \\<script data-on-click="go">
        \\  dom.setText('status', 'Mutated');
        \\  event.enqueueClick('secret');
        \\</script>
        \\<script data-on-click="secret">dom.setText('status', 'Leaked');</script>
    ;
    var hidden_page = try Page.init(a, hidden_follow_up);
    defer hidden_page.deinit();
    if (hidden_page.activate(1, "go")) |_| return error.ExpectedFailure else |_| {}
    try std.testing.expectEqual(@as(u32, 1), hidden_page.generation);
    try std.testing.expectEqualStrings("Ready", hidden_page.frame.label(hidden_page.map.elements[hidden_page.map.find("status").?].index).?);
}

test "human pointer, human keyboard, and agent activation produce byte-for-byte identical frames" {
    const a = std.testing.allocator;
    const html = @embedFile("parity_fixture");
    var agent_page = try Page.init(a, html);
    defer agent_page.deinit();
    var pointer_page = try Page.init(a, html);
    defer pointer_page.deinit();
    var keyboard_page = try Page.init(a, html);
    defer keyboard_page.deinit();

    const approve_rect = pointer_page.actionRect("approve") orelse return error.ExpectedActionRect;
    try std.testing.expectError(error.NoActionableTargetAtPoint, pointer_page.activatePointer(1, 0, 0));
    try std.testing.expectEqual(@as(u32, 1), pointer_page.generation);

    try agent_page.activate(1, "approve");
    try pointer_page.activatePointer(1, approve_rect.x + 1, approve_rect.y + 1);
    try keyboard_page.activateKeyboard(1, "approve");

    var out_agent: std.Io.Writer.Allocating = .init(a);
    defer out_agent.deinit();
    var out_pointer: std.Io.Writer.Allocating = .init(a);
    defer out_pointer.deinit();
    var out_keyboard: std.Io.Writer.Allocating = .init(a);
    defer out_keyboard.deinit();

    try agent_page.snapshot(&out_agent.writer);
    try pointer_page.snapshot(&out_pointer.writer);
    try keyboard_page.snapshot(&out_keyboard.writer);

    try std.testing.expectEqualStrings(out_agent.written(), out_pointer.written());
    try std.testing.expectEqualStrings(out_agent.written(), out_keyboard.written());
}

fn expectLinkedStatus(page: *const Page, expected: []const u8) !void {
    const status = page.map.elements[page.map.find("status").?].index;
    for (page.frame.boxes[0..page.frame.result.boxes_written]) |item| {
        if (item.source_node != status) continue;
        try std.testing.expectEqualStrings(expected, page.frame.label(item.geometry.id).?);
        const color = item.color orelse return error.ExpectedLinkedColor;
        try std.testing.expectEqual(@as(u8, 0x13), color.r);
        try std.testing.expectEqual(@as(u8, 0x7a), color.g);
        try std.testing.expectEqual(@as(u8, 0x5b), color.b);
        return;
    }
    return error.ExpectedStatusBox;
}

test "owned linked CSS colors both generations and survives rejected host mutation" {
    const a = std.testing.allocator;
    const html = "<link rel=stylesheet href=style.css><p id=status>Ready</p><button id=go>Go</button><button id=bad>Bad</button><script data-on-click=go>dom.setText('status','Saved');</script><script data-on-click=bad>dom.setText('status','Never');dom.setText('missing','oops');</script>";
    const css = "#status{color:#137a5b}";
    var host: [css.len]u8 = undefined;
    @memcpy(&host, css);
    const sealed = try SealedStylesheet.init(a, SealedStylesheet.sha256(html), "style.css", SealedStylesheet.sha256(css), &host);
    defer sealed.deinit();
    @memset(&host, ' ');
    var page = try Page.initWithStyles(a, html, &sealed);
    defer page.deinit();
    try expectLinkedStatus(&page, "Ready");
    if (page.activate(1, "bad")) |_| return error.ExpectedFailure else |_| {}
    try std.testing.expectEqual(@as(u32, 1), page.generation);
    try expectLinkedStatus(&page, "Ready");
    try page.activate(1, "go");
    try std.testing.expectEqual(@as(u32, 2), page.generation);
    try expectLinkedStatus(&page, "Saved");
}

test "sealed stylesheet authority refuses wrong digest, wrong document and wrong href" {
    const a = std.testing.allocator;
    const html = "<link rel=stylesheet href=other.css><p id=status>Ready</p>";
    const css = "#status{color:#137a5b}";
    const body_pin = SealedStylesheet.sha256(css);
    const doc_pin = SealedStylesheet.sha256(html);
    try std.testing.expectError(error.StylesheetIntegrityMismatch, SealedStylesheet.init(a, doc_pin, "style.css", @splat(0), css));
    const sealed = try SealedStylesheet.init(a, doc_pin, "style.css", body_pin, css);
    defer sealed.deinit();
    try std.testing.expectError(error.StylesheetIntegrityMismatch, Page.initWithStyles(a, "<p>Other</p>", &sealed));
    try std.testing.expectError(error.UnlistedCaptureStylesheet, Page.initWithStyles(a, html, &sealed));
}

test "sealed linked sheets retain cascade order and ownership across actions" {
    const a = std.testing.allocator;
    const html = "<link rel=stylesheet href=base.css><link rel=stylesheet href=override.css><p id=status>Ready</p><button id=go>Go</button><button id=bad>Bad</button><script data-on-click=go>dom.setText('status','Saved');</script><script data-on-click=bad>dom.setText('status','Never');dom.setText('missing','oops');</script>";
    const base = "#status{color:#882211}";
    const override = "#status{color:#137a5b}";
    var host: [override.len]u8 = undefined;
    @memcpy(&host, override);
    const pins = [_]SealedStylesheet.Entry{
        .{ .href = "base.css", .sha256 = SealedStylesheet.sha256(base), .bytes = base },
        .{ .href = "override.css", .sha256 = SealedStylesheet.sha256(override), .bytes = &host },
    };
    const sealed = try SealedStylesheet.initMany(a, SealedStylesheet.sha256(html), &pins);
    defer sealed.deinit();
    @memset(&host, ' ');
    var page = try Page.initWithStyles(a, html, &sealed);
    defer page.deinit();
    try expectLinkedStatus(&page, "Ready");
    if (page.activate(1, "bad")) |_| return error.ExpectedFailure else |_| {}
    try std.testing.expectEqual(@as(u32, 1), page.generation);
    try expectLinkedStatus(&page, "Ready");
    try page.activate(1, "go");
    try std.testing.expectEqual(@as(u32, 2), page.generation);
    try expectLinkedStatus(&page, "Saved");
}

test "sealed linked sheets enforce exact occurrence order and shared byte limit" {
    const a = std.testing.allocator;
    const both = "<link rel=stylesheet href=base.css><link rel=stylesheet href=override.css><p id=status>Ready</p>";
    const one = "<link rel=stylesheet href=base.css><p id=status>Ready</p>";
    const css = "#status{color:#137a5b}";
    const digest = SealedStylesheet.sha256(css);
    const base: SealedStylesheet.Entry = .{ .href = "base.css", .sha256 = digest, .bytes = css };
    const override: SealedStylesheet.Entry = .{ .href = "override.css", .sha256 = digest, .bytes = css };
    const missing = try SealedStylesheet.initMany(a, SealedStylesheet.sha256(both), &.{base});
    defer missing.deinit();
    try std.testing.expectError(error.UnlistedCaptureStylesheet, Page.initWithStyles(a, both, &missing));
    const extra = try SealedStylesheet.initMany(a, SealedStylesheet.sha256(one), &.{ base, override });
    defer extra.deinit();
    try std.testing.expectError(error.UnlistedCaptureStylesheet, Page.initWithStyles(a, one, &extra));
    const reversed = try SealedStylesheet.initMany(a, SealedStylesheet.sha256(both), &.{ override, base });
    defer reversed.deinit();
    try std.testing.expectError(error.UnlistedCaptureStylesheet, Page.initWithStyles(a, both, &reversed));
    try std.testing.expectError(error.UnlistedCaptureStylesheet, SealedStylesheet.initMany(a, SealedStylesheet.sha256(both), &.{ base, base }));
    const large = try a.alloc(u8, max_sealed_stylesheet_bytes);
    defer a.free(large);
    @memset(large, ' ');
    const at_max: SealedStylesheet.Entry = .{ .href = base.href, .sha256 = SealedStylesheet.sha256(large), .bytes = large };
    try std.testing.expectError(error.StylesheetLimit, SealedStylesheet.initMany(a, SealedStylesheet.sha256(both), &.{ at_max, override }));
}
