const std = @import("std");
const live = @import("live_form");
const paint = @import("painted_frame");
const transport = @import("transport");

const Action = struct {
    revision: u64,
    id: u32,
    name: []const u8,
    rect: @FieldType(paint.ActionGeometry, "rect"),
};
const limit = 8;
const Page = struct {
    // The renderer is never allowed to retain a pointer into transport scratch.
    bytes: [16 * 1024]u8 = undefined,
    len: usize = 0,
    port: u16 = 0,

    fn content(self: *const Page) []const u8 {
        return self.bytes[0..self.len];
    }
};

const Session = struct {
    entries: [limit]Page = undefined,
    count: usize = 0,
    cursor: usize = 0,
    revision: u64 = 0,
    action_ids: [@typeInfo(@FieldType(paint.Frame, "actions")).array.len]u32 = undefined,
    action_count: usize = 0,
    engine: live.Engine = .{},
    frame: paint.Frame = .{},

    fn prepare(self: *Session, allocator: std.mem.Allocator, html: []const u8, port: u16, index: usize, count: usize) !std.Io.Writer.Allocating {
        const revision = std.math.add(u64, self.revision, 1) catch return error.RevisionExhausted;
        if (html.len > live.input_cap) return error.InputLimit;
        // These fields are render scratch only; published action IDs are kept
        // separately so a failed render never changes the inspection state.
        self.engine.rev = 0;
        @memcpy(self.engine.staging[0..html.len], html);
        if (self.engine.load(html.len) != .loaded) return error.DocumentRejected;
        try self.frame.capture(&self.engine, .{ .width = 450, .height = 240, .outer = 16, .padding = 8, .gap = 8, .cell_width = 10, .line_height = 18 });

        var svg = std.Io.Writer.Allocating.init(allocator);
        defer svg.deinit();
        try self.frame.writeSvg(&svg.writer);
        var actions: [self.frame.actions.len]Action = undefined;
        for (self.frame.actions[0..self.frame.action_count], 0..) |action, i| {
            const node = self.engine.displayNode(action.id - 1) orelse return error.InvalidProjection;
            if (node.action != action.id) return error.InvalidProjection;
            actions[i] = .{ .revision = revision, .id = action.id, .name = node.text, .rect = action.rect };
        }

        var output = std.Io.Writer.Allocating.init(allocator);
        errdefer output.deinit();
        try emit(&output.writer, .{
            .schema = @as(u8, 1),
            .revision = revision,
            .origin_port = port,
            .history = .{ .index = index, .length = count, .back = index > 0, .forward = index + 1 < count },
            .viewport = .{ .width = self.frame.options.width, .height = self.frame.options.height },
            .actions = actions[0..self.frame.action_count],
            .svg = svg.written(),
        });
        return output;
    }

    fn commit(self: *Session, cursor: usize, count: usize) void {
        self.cursor = cursor;
        self.count = count;
        self.revision += 1;
        self.action_count = self.frame.action_count;
        for (self.frame.actions[0..self.action_count], 0..) |action, i| self.action_ids[i] = action.id;
    }

    fn navigate(self: *Session, init: std.process.Init, port: u16, w: *std.Io.Writer) !void {
        var scratch: transport.Scratch = undefined;
        const html = try transport.fetch(init.io, port, &scratch);
        if (html.len > @typeInfo(@FieldType(Page, "bytes")).array.len) return error.InputLimit;
        const previous_count = if (self.count == 0) 0 else self.cursor + 1;
        const evict = previous_count == limit;
        const index = if (evict) limit - 1 else previous_count;
        var output = try self.prepare(init.gpa, html, port, index, index + 1);
        defer output.deinit();
        if (evict) for (0..limit - 1) |i| {
            self.entries[i] = self.entries[i + 1];
        };
        const entry = &self.entries[index];
        @memcpy(entry.bytes[0..html.len], html);
        entry.len = html.len;
        entry.port = port;
        self.commit(index, index + 1);
        try w.writeAll(output.written());
    }

    fn travel(self: *Session, allocator: std.mem.Allocator, direction: enum { back, forward }, w: *std.Io.Writer) !void {
        const index = switch (direction) {
            .back => if (self.cursor > 0) self.cursor - 1 else return error.NoBackEntry,
            .forward => if (self.cursor + 1 < self.count) self.cursor + 1 else return error.NoForwardEntry,
        };
        const entry = &self.entries[index];
        var output = try self.prepare(allocator, entry.content(), entry.port, index, self.count);
        defer output.deinit();
        self.commit(index, self.count);
        try w.writeAll(output.written());
    }

    fn check(self: *Session, revision: u64, id: u32) !void {
        if (revision == 0 or revision != self.revision) return error.StaleRevision;
        if (std.mem.indexOfScalar(u32, self.action_ids[0..self.action_count], id) == null) return error.UnknownAction;
    }
};

fn emit(w: *std.Io.Writer, value: anytype) !void {
    try std.json.Stringify.value(value, .{}, w);
    try w.writeByte('\n');
}

const CommandArgs = std.mem.TokenIterator(u8, .scalar);
fn parse(comptime T: type, args: *CommandArgs) !T {
    const arg = args.next() orelse return error.MissingArgument;
    for (arg) |byte| if (!std.ascii.isDigit(byte)) return error.InvalidArgument;
    return std.fmt.parseInt(T, arg, 10) catch error.InvalidArgument;
}
fn end(args: *CommandArgs) !void {
    if (args.next() != null) return error.UnexpectedArgument;
}

fn dispatch(session: *Session, init: std.process.Init, w: *std.Io.Writer, line: []const u8) !void {
    var args = std.mem.tokenizeScalar(u8, line, ' ');
    const command = args.next() orelse return;
    if (std.mem.eql(u8, command, "goto")) {
        const port = try parse(u16, &args);
        try end(&args);
        try session.navigate(init, port, w);
    } else if (std.mem.eql(u8, command, "back")) {
        try end(&args);
        try session.travel(init.gpa, .back, w);
    } else if (std.mem.eql(u8, command, "forward")) {
        try end(&args);
        try session.travel(init.gpa, .forward, w);
    } else if (std.mem.eql(u8, command, "check")) {
        const revision = try parse(u64, &args);
        const id = try parse(u32, &args);
        try end(&args);
        try session.check(revision, id);
        try emit(w, .{ .valid = true });
    } else return error.UnknownCommand;
}

fn run(init: std.process.Init) !void {
    const session = try init.gpa.create(Session);
    defer init.gpa.destroy(session);
    session.* = .{};
    var read_buffer: [256]u8 = undefined;
    var reader = std.Io.File.stdin().reader(init.io, &read_buffer);
    var write_buffer: [8192]u8 = undefined;
    var w = std.Io.File.stdout().writer(init.io, &write_buffer);
    while (reader.interface.takeDelimiter('\n') catch |err| switch (err) {
        error.StreamTooLong => return error.CommandTooLong,
        else => return err,
    }) |line| {
        dispatch(session, init, &w.interface, std.mem.trimEnd(u8, line, "\r")) catch |err| {
            if (err == error.WriteFailed) return err;
            try emit(&w.interface, .{ .@"error" = @errorName(err) });
        };
        try w.interface.flush();
    }
}

pub fn main(init: std.process.Init) u8 {
    run(init) catch |err| {
        var buffer: [256]u8 = undefined;
        var stderr = std.Io.File.stderr().writer(init.io, &buffer);
        stderr.interface.print("zig-browser-history: {s}\n", .{@errorName(err)}) catch {};
        stderr.interface.flush() catch {};
        return 1;
    };
    return 0;
}
