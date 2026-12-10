//! Local JSON transport for the independent native CSSOM token operations.
const std = @import("std");
const K = @import("cssom_tokens.zig");
const V = @import("cascade.zig");
const D = @import("cssom_declarations.zig");
const Rules = @import("cssom_rule_lists.zig");

const Operation = enum { escape, keyframes, selector, media, declarations, frame_list };
const ArgKind = enum { string, null, undefined, boolean, integer, missing, arity };
const MediaAction = struct { action: enum { set, append, remove }, value: ?[]const u8 = null };
const DeclAction = struct { action: enum { text, rule, set, remove }, property: []const u8 = "", value: ?[]const u8 = null, priority: ?[]const u8 = null };
const RosterAction = struct {
    action: enum { append, remove, rename, style_set, style_text },
    value: []const u8,
    index: ?usize = null,
    property: ?[]const u8 = null,
};
const Request = struct {
    op: Operation,
    text: []const u8 = "",
    before: ?[]const u8 = null,
    property: ?[]const u8 = null,
    value: ?[]const u8 = null,
    string_units: []const u16 = &.{},
    kind: ArgKind = .string,
    integer: i54 = 0,
    boolean: bool = false,
    actions: []const MediaAction = &.{},
    decl_actions: []const DeclAction = &.{},
    serialization: bool = false,
    position_context: ?@import("cssom_values.zig").LengthContext = null,
    index: ?usize = null,
    indexed: bool = false,
    roster: []const RosterAction = &.{},
    hold: ?usize = null,
    frame_index: ?i32 = null,
    find_keys: ?[]const u8 = null,
    frame_query: enum { length, key_text, css_text, parent_rule, parent_sheet, name, style, style_len } = .length,
    sheet_rule: ?usize = null,
    after_property: ?[]const u8 = null,
};
const Outcome = struct {
    status: enum { valid, invalid, unsupported, TypeError, NotFoundError } = .valid,
    text: []const u8 = "",
    css_text: []const u8 = "",
    units: []const u16 = &.{},
    arity: ?u8 = null,
    item: ?[]const u8 = null,
    count: ?usize = null,
    indexed_missing: bool = false,
    priority: []const u8 = "",
    owner: ?u32 = null,
    ordered_after: ?bool = null,
};

pub fn main(init: std.process.Init) u8 {
    run(init) catch return 2;
    return 0;
}
fn run(init: std.process.Init) !void {
    var input_buffer: [1024]u8 = undefined;
    var output_buffer: [1024]u8 = undefined;
    var input = std.Io.File.stdin().reader(init.io, &input_buffer);
    const payload = try input.interface.allocRemaining(init.arena.allocator(), .limited(32768));
    const request = try std.json.parseFromSliceLeaky(Request, init.arena.allocator(), payload, .{ .max_value_len = 4096 });
    var text: [2048]u8 = undefined;
    var css: [4096]u8 = undefined;
    var units: [8192]u16 = undefined;
    const outcome = eval(request, &text, &css, &units) catch |failure| Outcome{ .status = switch (failure) {
        error.Invalid => .invalid,
        error.Unsupported, error.NoSpace => .unsupported,
        error.TypeError => .TypeError,
        error.NotFoundError => .NotFoundError,
    } };
    var output = std.Io.File.stdout().writer(init.io, &output_buffer);
    try std.json.Stringify.value(outcome, .{}, &output.interface);
    try output.interface.writeByte('\n');
    try output.interface.flush();
}

fn eval(r: Request, text: []u8, css: []u8, units: []u16) K.MediaFault!Outcome {
    switch (r.op) {
        .escape => {
            const arg: K.EscapeArgument = switch (r.kind) {
                .string => .{ .dom_string = r.string_units },
                .null => .null_value,
                .undefined => .undefined_value,
                .boolean => .{ .boolean = r.boolean },
                .integer => .{ .integer = r.integer },
                .missing => .missing,
                .arity => return .{ .arity = K.escape_arity },
            };
            return .{ .units = try K.escapeArgument(arg, units) };
        },
        .keyframes => {
            if (r.before) |before| {
                var keys = try K.Keyframes.parse(before);
                keys.set(r.text) catch |failure| {
                    if (failure != error.Invalid) return failure;
                    return .{ .status = .invalid, .text = try keys.serialize(text) };
                };
                return .{ .text = try keys.serialize(text) };
            }
            return .{ .text = try (try K.Keyframes.parse(r.text)).serialize(text) };
        },
        .frame_list => {
            if (r.roster.len > 48) return error.Unsupported;
            var frames = if (r.sheet_rule) |ordinal| blk: {
                const sheet = try Rules.Sheet.parse(r.text);
                break :blk (try sheet.keyframes(ordinal)) orelse return error.Invalid;
            } else try Rules.Frames.parse(r.text, 17, 23);
            const held = if (r.hold) |i| frames.at(i) else null;
            for (r.roster) |action| switch (action.action) {
                .append => try frames.append(action.value),
                .remove => try frames.remove(action.value),
                .rename => try frames.rename(action.value),
                .style_set, .style_text => {
                    const id = frames.at(action.index orelse return error.Invalid) orelse return error.Invalid;
                    const frame = frames.getMutable(id) orelse return error.Invalid;
                    if (action.action == .style_set) try frame.setStyle(action.property orelse return error.Invalid, action.value) else try frame.putForwardsStyle(action.value);
                },
            };
            var out: Outcome = .{ .count = frames.len };
            if (r.frame_query == .name) {
                const name = frames.getName();
                @memcpy(text[0..name.len], name);
                out.text = text[0..name.len];
                return out;
            }
            if (r.frame_query == .length) return out;
            const id = held orelse (if (r.frame_index) |index| if (index < 0) null else frames.at(@intCast(index)) else if (r.find_keys) |keys| try frames.find(keys) else null);
            if (id) |identity| {
                const f = frames.get(identity) orelse return error.Invalid;
                switch (r.frame_query) {
                    .key_text => out.text = try f.keys.serialize(text),
                    .css_text => out.text = try f.cssText(text),
                    .parent_rule => out.owner = f.parent_rule,
                    .parent_sheet => out.owner = f.parent_sheet,
                    .style => out.text = try f.getStyle(r.property orelse return error.Invalid, text),
                    .style_len => {
                        var block: D.Block = .{};
                        try block.setText(f.style_bytes[0..f.style_len]);
                        out.count = block.len;
                        out.text = "object";
                    },
                    else => unreachable,
                }
            } else if (r.frame_query == .css_text and r.frame_index == null and r.find_keys == null and r.hold == null) {
                out.text = try frames.cssText(text);
            } else out.indexed_missing = true;
            return out;
        },
        .declarations => {
            if (r.decl_actions.len > 48) return error.Unsupported;
            var block: D.Block = .{};
            var out: Outcome = .{};
            for (r.decl_actions) |action| {
                switch (action.action) {
                    .text => try block.setText(action.value orelse ""),
                    .rule => {
                        const raw = action.value orelse return error.Invalid;
                        const start = std.mem.indexOfScalar(u8, raw, '{') orelse return error.Invalid;
                        const end = std.mem.lastIndexOfScalar(u8, raw, '}') orelse return error.Invalid;
                        if (end <= start or std.mem.trim(u8, raw[end + 1 ..], " \t\r\n").len != 0) return error.Invalid;
                        var selector_buf: [512]u8 = undefined;
                        _ = try K.serializeSelectorText(raw[0..start], &.{}, &selector_buf);
                        try block.setText(raw[start + 1 .. end]);
                    },
                    .set => try block.set(action.property, action.value orelse "", action.priority orelse ""),
                    .remove => _ = try block.remove(action.property),
                }
            }
            out.count = block.len;
            if (r.index) |index| {
                const name = block.item(index);
                if (name.len > text.len) return error.NoSpace;
                @memcpy(text[0..name.len], name);
                out.item = text[0..name.len];
            } else if (r.property) |name| {
                const val = try block.get(name);
                const serialized = if (r.position_context) |ctx| blk: {
                    if (!std.mem.eql(u8, name, "background-position")) return error.Unsupported;
                    break :blk try block.computeBackgroundPosition(ctx);
                } else val.value;
                if (serialized.len > text.len) return error.NoSpace;
                @memcpy(text[0..serialized.len], serialized.slice());
                out.text = text[0..serialized.len];
                if (val.important and r.position_context == null) out.priority = "important";
                if (r.after_property) |after| {
                    var a: ?usize = null;
                    var b: ?usize = null;
                    for (0..block.len) |i| {
                        if (std.mem.eql(u8, name, block.item(i))) a = i;
                        if (std.mem.eql(u8, after, block.item(i))) b = i;
                    }
                    out.ordered_after = a != null and b != null and a.? > b.?;
                }
            }
            if (r.serialization) out.css_text = try block.serialize(css);
            return out;
        },
        .media => {
            if (r.actions.len > 32) return error.Unsupported;
            var media: K.MediaList = .{};
            var out: Outcome = .{};
            for (r.actions, 0..) |action, i| {
                const status = switch (action.action) {
                    .set => media.setText(action.value),
                    .append => media.append(action.value),
                    .remove => media.remove(action.value),
                };
                status catch |failure| {
                    if (i + 1 != r.actions.len) return failure;
                    out.status = switch (failure) {
                        error.TypeError => .TypeError,
                        error.NotFoundError => .NotFoundError,
                        else => return failure,
                    };
                };
            }
            out.text = try media.serialize(text);
            out.count = media.len;
            if (r.index) |index| {
                if (media.item(index)) |item| {
                    if (item.len > css.len) return error.NoSpace;
                    @memcpy(css[0..item.len], item);
                    out.item = css[0..item.len];
                } else out.indexed_missing = r.indexed;
            }
            return out;
        },
        .selector => {
            var source = r.text;
            const ns = try K.Namespace.fromPrelude(&source);
            var selector: K.SelectorText = .{};
            var accepted = true;
            if (r.before) |before| {
                try selector.set(before, &ns);
                selector.set(source, &ns) catch |e| {
                    if (e != error.Invalid) return e;
                    accepted = false;
                };
            } else try selector.set(source, &ns);
            if (selector.len > text.len) return error.NoSpace;
            @memcpy(text[0..selector.len], selector.get());
            var out: Outcome = .{ .text = text[0..selector.len], .status = if (accepted) .valid else .invalid };
            if (r.property) |p| {
                const canon = switch (V.specifiedValue(p, r.value orelse return error.Invalid)) {
                    .valid => |v| v,
                    .invalid => return error.Invalid,
                    .unsupported => return error.Unsupported,
                };
                out.css_text = std.fmt.bufPrint(css, "{s} {{ {s}: {s}; }}", .{ out.text, p, canon.slice() }) catch return error.NoSpace;
            }
            return out;
        },
    }
}
