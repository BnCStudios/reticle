//! Drives one browser through one page. Both browsers receive the same method
//! calls with the same parameters.

const std = @import("std");
const judge = @import("judge.zig");
const pages = @import("pages.zig");
const png = @import("png.zig");
const session = @import("session.zig");

const Session = session.Session;
const Value = std.json.Value;

pub const Sample = struct {
    evidence: judge.Evidence,
    /// Request-to-reply wall time seen by the driver. Diagnostic only: the
    /// browsers do different work per slice, e.g. Chrome lays out for `style`
    /// and the v2 engine only for `box`, so the two sides are not comparable.
    ns: ?u64 = null,
};

pub const Samples = std.enums.EnumArray(judge.Slice, Sample);

pub const Outcome = struct {
    samples: Samples,
    /// The transport broke, so the browser must be restarted.
    lost: bool = false,
};

const Problem = union(enum) { unsupported: []const u8, failed: []const u8 };

pub fn collect(arena: std.mem.Allocator, io: std.Io, s: *Session, page: *const pages.Page, html: []const u8) !Outcome {
    var c: Collector = .{ .arena = arena, .io = io, .s = s, .page = page };
    var samples: Samples = .initUndefined();
    var root: i64 = 0;

    c.load(html) catch |err| {
        const evidence = try c.explain(err);
        return .{ .samples = .initFill(.{ .evidence = evidence }), .lost = c.lost };
    };
    var loss: judge.Evidence = undefined;
    for (std.enums.values(judge.Slice)) |slice| {
        // A broken transport cannot answer anything else; a refusal can.
        if (c.lost) {
            samples.set(slice, .{ .evidence = loss });
            continue;
        }
        const sample = switch (slice) {
            .dom => c.dom(&root),
            .style => c.style(),
            .box => c.box(root),
            .pixels => c.pixels(),
        } catch |err| failed: {
            const evidence = try c.explain(err);
            if (c.lost) loss = evidence;
            break :failed Sample{ .evidence = evidence };
        };
        samples.set(slice, sample);
    }
    return .{ .samples = samples, .lost = c.lost };
}

/// Evidence for a browser that could not be asked at all.
pub fn unavailable(reason: []const u8) Outcome {
    return .{ .samples = .initFill(.{ .evidence = .{ .failed = reason } }) };
}

const Collector = struct {
    arena: std.mem.Allocator,
    io: std.Io,
    s: *Session,
    page: *const pages.Page,
    problem: ?Problem = null,
    lost: bool = false,

    fn explain(self: *Collector, err: anyerror) !judge.Evidence {
        if (err == error.OutOfMemory) return error.OutOfMemory;
        if (err == error.Refused) {
            const problem = self.problem.?;
            self.problem = null;
            return switch (problem) {
                .unsupported => |r| .{ .unsupported = r },
                .failed => |r| .{ .failed = r },
            };
        }
        if (err != error.BadReply and err != error.NotPng and err != error.CorruptPng and err != error.UnsupportedPng) {
            self.lost = true;
        }
        return .{ .failed = @errorName(err) };
    }

    fn need(self: *Collector, method: []const u8, reply: session.Reply) !Value {
        switch (reply) {
            .result => |value| return value,
            .failure => |f| {
                const text = try std.fmt.allocPrint(self.arena, "{s}: {s}", .{ method, f.message });
                self.problem = if (f.code == session.method_not_found) .{ .unsupported = text } else .{ .failed = text };
                return error.Refused;
            },
        }
    }

    fn call(self: *Collector, method: []const u8, params: anytype) !Value {
        return self.need(method, try self.s.call(method, params));
    }

    /// Sends one request per item, then collects the replies by request ID.
    fn callAll(self: *Collector, method: []const u8, params: anytype) ![]const Value {
        const ids = try self.arena.alloc(i64, params.len);
        for (ids, params) |*id, p| id.* = try self.s.send(method, p);
        const replies = try self.arena.alloc(session.Reply, params.len);
        for (replies, ids) |*reply, id| reply.* = try self.s.wait(id);
        const values = try self.arena.alloc(Value, params.len);
        for (values, replies) |*value, reply| value.* = try self.need(method, reply);
        return values;
    }

    fn now(self: *Collector) std.Io.Timestamp {
        return .now(self.io, .awake);
    }

    fn since(self: *Collector, start: std.Io.Timestamp) u64 {
        return @intCast(@max(0, start.untilNow(self.io, .awake).toNanoseconds()));
    }

    fn load(self: *Collector, html: []const u8) !void {
        const tree = try self.call("Page.getFrameTree", session.NoParams{});
        const frame_id = session.stringAt(tree, &.{ "frameTree", "frame", "id" }) orelse return error.BadReply;
        _ = try self.call("Page.setDocumentContent", .{ .frameId = frame_id, .html = html });
    }

    fn dom(self: *Collector, root_id: *i64) !Sample {
        const start = self.now();
        const result = try self.call("DOM.getDocument", .{ .depth = -1 });
        const ns = self.since(start);
        const root = session.field(result, "root") orelse return error.BadReply;
        root_id.* = try integer(root, "nodeId");
        var out: std.Io.Writer.Allocating = .init(self.arena);
        try writeNode(&out.writer, root, 0);
        return .{ .evidence = .{ .dom = out.written() }, .ns = ns };
    }

    fn style(self: *Collector) !Sample {
        const Params = struct { expression: []const u8, returnByValue: bool = true };
        const params = try self.arena.alloc(Params, self.page.targets.len);
        for (params, self.page.targets) |*p, target| {
            var js: std.Io.Writer.Allocating = .init(self.arena);
            try js.writer.print("(function(){{var s=getComputedStyle(document.querySelector(\"#{s}\"));return [", .{target.id});
            for (target.properties, 0..) |property, i| {
                try js.writer.print("{s}s.getPropertyValue(\"{s}\")", .{ if (i > 0) "," else "", property });
            }
            try js.writer.writeAll("].join(\"\\n\");})()");
            p.* = .{ .expression = js.written() };
        }
        const start = self.now();
        const results = try self.callAll("Runtime.evaluate", params);
        const ns = self.since(start);

        var rows: std.ArrayList(judge.StyleRow) = .empty;
        for (results, self.page.targets) |result, target| {
            if (session.field(result, "exceptionDetails")) |details| {
                self.problem = .{ .failed = try std.fmt.allocPrint(self.arena, "getComputedStyle(#{s}) threw: {s}", .{
                    target.id, session.stringAt(details, &.{"text"}) orelse "",
                }) };
                return error.Refused;
            }
            const joined = session.stringAt(result, &.{ "result", "value" }) orelse return error.BadReply;
            var values = std.mem.splitScalar(u8, joined, '\n');
            for (target.properties) |property| {
                try rows.append(self.arena, .{
                    .id = target.id,
                    .property = property,
                    .value = values.next() orelse return error.BadReply,
                });
            }
            if (values.next() != null) return error.BadReply;
        }
        return .{ .evidence = .{ .style = rows.items }, .ns = ns };
    }

    fn box(self: *Collector, root: i64) !Sample {
        const targets = self.page.targets;
        const Query = struct { nodeId: i64, selector: []const u8 };
        const queries = try self.arena.alloc(Query, targets.len);
        for (queries, targets) |*q, target| {
            q.* = .{ .nodeId = root, .selector = try std.fmt.allocPrint(self.arena, "#{s}", .{target.id}) };
        }
        const found = try self.callAll("DOM.querySelector", queries);
        const Node = struct { nodeId: i64 };
        const nodes = try self.arena.alloc(Node, targets.len);
        for (nodes, found) |*n, value| {
            n.* = .{ .nodeId = try integer(value, "nodeId") };
            if (n.nodeId == 0) return error.BadReply;
        }

        const start = self.now();
        const models = try self.callAll("DOM.getBoxModel", nodes);
        const ns = self.since(start);

        const rows = try self.arena.alloc(judge.BoxRow, targets.len);
        for (rows, models, targets) |*row, value, target| {
            row.id = target.id;
            const model = session.field(value, "model") orelse return error.BadReply;
            for (&row.quads, judge.quad_names) |*quad, name| {
                const points = session.field(model, name) orelse return error.BadReply;
                if (points != .array or points.array.items.len != 8) return error.BadReply;
                for (quad, points.array.items) |*out, point| out.* = switch (point) {
                    .integer => |i| @floatFromInt(i),
                    .float => |f| f,
                    else => return error.BadReply,
                };
            }
        }
        return .{ .evidence = .{ .box = rows }, .ns = ns };
    }

    fn pixels(self: *Collector) !Sample {
        const start = self.now();
        const result = try self.call("Page.captureScreenshot", .{ .format = "png" });
        const ns = self.since(start);
        const text = session.stringAt(result, &.{"data"}) orelse return error.BadReply;
        const decoder = std.base64.standard.Decoder;
        const bytes = try self.arena.alloc(u8, decoder.calcSizeForSlice(text) catch return error.BadReply);
        decoder.decode(bytes, text) catch return error.BadReply;
        return .{ .evidence = .{ .pixels = try png.decode(self.arena, bytes) }, .ns = ns };
    }
};

fn integer(value: Value, name: []const u8) !i64 {
    const v = session.field(value, name) orelse return error.BadReply;
    return if (v == .integer) v.integer else error.BadReply;
}

/// One line per node, children indented below their parent.
fn writeNode(w: *std.Io.Writer, node: Value, depth: usize) (std.Io.Writer.Error || error{BadReply})!void {
    try w.splatByteAll(' ', depth);
    const kind = try integer(node, "nodeType");
    switch (kind) {
        1 => {
            try w.writeAll(session.stringAt(node, &.{"localName"}) orelse return error.BadReply);
            const attributes = session.field(node, "attributes") orelse return error.BadReply;
            if (attributes != .array or attributes.array.items.len % 2 != 0) return error.BadReply;
            for (attributes.array.items, 0..) |item, i| {
                if (item != .string) return error.BadReply;
                try w.writeByte(if (i % 2 == 0) ' ' else '=');
                try std.json.Stringify.encodeJsonString(item.string, .{}, w);
            }
        },
        3, 8 => {
            try w.writeAll(if (kind == 3) "#text " else "#comment ");
            try std.json.Stringify.encodeJsonString(session.stringAt(node, &.{"nodeValue"}) orelse return error.BadReply, .{}, w);
        },
        9 => try w.writeAll("#document"),
        10 => try w.print("#doctype {s}", .{session.stringAt(node, &.{"nodeName"}) orelse return error.BadReply}),
        else => try w.print("#type-{d}", .{kind}),
    }
    try w.writeByte('\n');
    if (session.field(node, "children")) |children| {
        if (children != .array) return error.BadReply;
        for (children.array.items) |child| try writeNode(w, child, depth + 1);
    }
}
