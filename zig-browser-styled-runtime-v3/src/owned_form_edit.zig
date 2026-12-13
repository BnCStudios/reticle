//! One source-bound live form value. A fill is a private repaint over the
//! initial HTML and stylesheet already verified by the caller. This owner
//! never loads a new resource, bundles a submitter action, or dispatches DOM
//! input/change events. The transaction publishes only a complete frame.
const std = @import("std");
const journey = @import("journey_http.zig");
const owned_frame = @import("owned_frame.zig");
const paint = @import("painter");
const layout = @import("layout");

const max_command_bytes = 4096;

const Fill = struct {
    revision: u64,
    id: []const u8,
    value: []const u8,
};

const Command = union(enum) {
    current,
    fill: Fill,
};

const Document = struct {
    path: journey.Path,
    html: []const u8,
    css_route: []const u8,
    css: []const u8,
    options: layout.Options,
    prefs: paint.Preferences,
    fonts: *const paint.TrustedFonts,

    fn render(self: *const Document, a: std.mem.Allocator, value: []const u8) ![]u8 {
        var effective = self.prefs;
        effective.owned_form_value.?.value = value;
        var sheet: owned_frame.Sheet = .{ .document = self.path, .route = self.css_route, .bytes = self.css };
        var snapshot: std.Io.Writer.Allocating = .init(a);
        defer snapshot.deinit();
        var receipt: paint.Certification = .{};
        try paint.snapshotWithTrustedFonts(
            a,
            self.html,
            self.options,
            effective,
            .{ .ctx = &sheet, .load = owned_frame.Sheet.load },
            &receipt,
            self.fonts,
            &snapshot.writer,
        );
        if (!sheet.read) return error.UnlistedOwnedStylesheet;
        if (snapshot.written().len == 0 or snapshot.written().len > journey.max_frame_bytes)
            return error.NavigationFrameLimit;

        // Intake certifies the source-bound input and its inner line bounds
        // during this same render. The outer envelope has no active action
        // IDs: this is only a value revision, not a click or submit lease.
        const Projection = struct {
            viewport: struct { width: u32, height: u32 },
            actions: []std.json.Value,
        };
        const parsed = try std.json.parseFromSlice(Projection, a, snapshot.written(), .{ .ignore_unknown_fields = true });
        defer parsed.deinit();
        if (parsed.value.actions.len != 0 or
            parsed.value.viewport.width != self.options.width or
            parsed.value.viewport.height != self.options.height)
            return error.UnsupportedOwnedFormEditProjection;
        return snapshot.toOwnedSlice();
    }
};

const Revision = struct {
    number: u64,
    value: []u8,
    frame: []u8,

    fn prepare(doc: *const Document, a: std.mem.Allocator, number: u64, value: []const u8) !Revision {
        const owned_value = try a.dupe(u8, value);
        errdefer a.free(owned_value);
        const frame = try doc.render(a, owned_value);
        return .{ .number = number, .value = owned_value, .frame = frame };
    }

    fn deinit(self: Revision, a: std.mem.Allocator) void {
        a.free(self.frame);
        a.free(self.value);
    }

    fn write(self: Revision, w: *std.Io.Writer, doc: *const Document) !void {
        try w.print("{{\"revision\":{d},\"path\":", .{self.number});
        try std.json.Stringify.value(doc.path.slice(), .{}, w);
        try w.writeAll(",\"field_id\":");
        try std.json.Stringify.value(doc.prefs.owned_form_value.?.input_id, .{}, w);
        try w.writeAll(",\"value\":");
        try std.json.Stringify.value(self.value, .{}, w);
        try w.writeAll(",\"frame\":");
        try w.writeAll(self.frame);
        try w.writeAll("}\n");
        try w.flush();
    }
};

/// Emits revision 1 and accepts one JSON object per line:
/// {"command":"current"}
/// {"command":"fill","revision":1,"id":"query","value":"new text"}
pub fn run(
    a: std.mem.Allocator,
    io: std.Io,
    path: journey.Path,
    html: []const u8,
    css_route: []const u8,
    css: []const u8,
    options: layout.Options,
    prefs: paint.Preferences,
    fonts: *const paint.TrustedFonts,
) !void {
    const form = prefs.owned_form_value orelse return error.UnsupportedOwnedFormValueScope;
    if (form.value.len != 0) return error.UnsupportedOwnedFormValueScope;
    const doc: Document = .{
        .path = path,
        .html = html,
        .css_route = css_route,
        .css = css,
        .options = options,
        .prefs = prefs,
        .fonts = fonts,
    };
    var revision = try Revision.prepare(&doc, a, 1, "");
    defer revision.deinit(a);
    var output_buffer: [8192]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(io, &output_buffer);
    const w = &stdout.interface;
    try revision.write(w, &doc);

    var input_buffer: [max_command_bytes + 1]u8 = undefined;
    var stdin = std.Io.File.stdin().reader(io, &input_buffer);
    const r = &stdin.interface;
    while (true) {
        const line = r.takeDelimiter('\n') catch |err| switch (err) {
            error.StreamTooLong => {
                try writeError(w, revision.number, error.OwnedFormEditCommandLimit);
                _ = r.discardDelimiterInclusive('\n') catch |discard_err| switch (discard_err) {
                    error.EndOfStream => return,
                    else => return discard_err,
                };
                continue;
            },
            else => return err,
        } orelse return;
        if (line.len > max_command_bytes) {
            try writeError(w, revision.number, error.OwnedFormEditCommandLimit);
            continue;
        }
        if (applyCommand(a, &doc, &revision, line)) |_| {
            try revision.write(w, &doc);
        } else |err| try writeError(w, revision.number, err);
    }
}

fn applyCommand(a: std.mem.Allocator, doc: *const Document, revision: *Revision, line: []const u8) !void {
    const parsed = std.json.parseFromSlice(std.json.Value, a, line, .{ .parse_numbers = false }) catch |err| switch (err) {
        error.OutOfMemory => return err,
        else => return error.InvalidOwnedFormEditCommand,
    };
    defer parsed.deinit();

    switch (try decode(parsed.value)) {
        .current => return,
        .fill => |fill| {
            if (fill.revision != revision.number) return error.StaleRevision;
            if (!std.mem.eql(u8, fill.id, doc.prefs.owned_form_value.?.input_id)) return error.UnknownOwnedFormEditField;
            const next = std.math.add(u64, revision.number, 1) catch return error.OwnedFormEditRevisionLimit;
            const candidate = try Revision.prepare(doc, a, next, fill.value);
            revision.deinit(a);
            revision.* = candidate;
        },
    }
}

fn decode(value: std.json.Value) error{InvalidOwnedFormEditCommand}!Command {
    const invalid = error.InvalidOwnedFormEditCommand;
    if (value != .object) return invalid;
    const object = value.object;
    const command = object.get("command") orelse return invalid;
    if (command != .string) return invalid;
    if (std.mem.eql(u8, command.string, "current")) {
        if (object.count() != 1) return invalid;
        return .current;
    }
    if (!std.mem.eql(u8, command.string, "fill") or object.count() != 4) return invalid;
    const number = object.get("revision") orelse return invalid;
    const id = object.get("id") orelse return invalid;
    const text = object.get("value") orelse return invalid;
    if (number != .number_string or id != .string or text != .string) return invalid;
    for (number.number_string) |digit| {
        if (digit < '0' or digit > '9') return invalid;
    }
    const revision = std.fmt.parseInt(u64, number.number_string, 10) catch return invalid;
    return .{ .fill = .{ .revision = revision, .id = id.string, .value = text.string } };
}

fn writeError(w: *std.Io.Writer, revision: u64, err: anyerror) !void {
    try std.json.Stringify.value(.{ .@"error" = @errorName(err), .revision = revision }, .{}, w);
    try w.writeByte('\n');
    try w.flush();
}

test "form edit parses a literal whole value and a read-only current" {
    const a = std.testing.allocator;
    const good = try std.json.parseFromSlice(std.json.Value, a, "{\"command\":\"fill\",\"revision\":84,\"id\":\"query\",\"value\":\"a  &amp; café\"}", .{ .parse_numbers = false });
    defer good.deinit();
    const data = (try decode(good.value)).fill;
    try std.testing.expectEqual(@as(u64, 84), data.revision);
    try std.testing.expectEqualStrings("query", data.id);
    try std.testing.expectEqualStrings("a  &amp; café", data.value);

    const current = try std.json.parseFromSlice(std.json.Value, a, "{\"command\":\"current\"}", .{ .parse_numbers = false });
    defer current.deinit();
    try std.testing.expect((try decode(current.value)) == .current);
}

test "form edit rejects fields outside the grammar, coerced revisions and other commands" {
    const a = std.testing.allocator;
    for ([_][]const u8{
        "{\"command\":\"current\",\"value\":null}",
        "{\"command\":\"fill\",\"revision\":\"1\",\"id\":\"query\",\"value\":\"x\"}",
        "{\"command\":\"fill\",\"revision\":1e0,\"id\":\"query\",\"value\":\"x\"}",
        "{\"command\":\"fill\",\"revision\":-1,\"id\":\"query\",\"value\":\"x\"}",
        "{\"command\":\"fill\",\"revision\":18446744073709551616,\"id\":\"query\",\"value\":\"x\"}",
        "{\"command\":\"fill\",\"revision\":1,\"id\":\"query\",\"html\":\"x\"}",
        "{\"command\":\"fill\",\"revision\":1,\"id\":\"query\",\"value\":null}",
        "{\"command\":\"submit\",\"revision\":1,\"id\":\"query\"}",
    }) |line| {
        const parsed = try std.json.parseFromSlice(std.json.Value, a, line, .{ .parse_numbers = false });
        defer parsed.deinit();
        try std.testing.expectError(error.InvalidOwnedFormEditCommand, decode(parsed.value));
    }
}
