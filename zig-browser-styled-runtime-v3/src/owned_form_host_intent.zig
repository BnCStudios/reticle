//! Host-neutral, source-bound form intents. No I/O, geometry discovery, or
//! arbitrary selectors. The actor must validate again at the live revision.
const std = @import("std");

pub const Digest = [32]u8;
pub const SurfaceNonce = [16]u8;
pub const ValueLimit = 256;
pub const Role = enum(u8) { field, submitter };
pub const Error = error{ StaleReference, UnknownControl, WrongControlRole, InvalidInput, UnsupportedViewport };

pub const Revision = struct {
    nonce: SurfaceNonce,
    revision: u64,

    pub fn same(a: Revision, b: Revision) bool {
        return a.revision == b.revision and std.mem.eql(u8, &a.nonce, &b.nonce);
    }
};

pub const Reference = struct {
    observed: Revision,
    stable_id: Digest,
    role: Role,
};

pub const Rect = struct {
    x: u32,
    y: u32,
    width: u32,
    height: u32,

    pub fn hit(self: Rect, x: f32, y: f32) bool {
        return self.width > 0 and self.height > 0 and
            x >= @as(f32, @floatFromInt(self.x)) and y >= @as(f32, @floatFromInt(self.y)) and
            x < @as(f32, @floatFromInt(@as(u64, self.x) + self.width)) and
            y < @as(f32, @floatFromInt(@as(u64, self.y) + self.height));
    }
};

pub const Form = struct {
    document: Digest,
    field_id: []const u8,
    submit_id: []const u8,
    field: Rect,
    submitter: Rect,
    value: Text,
    focused: bool,

    /// Stable across value repaints and same-document Back. The per-session
    /// nonce + revision on Reference separately controls whether it is usable.
    fn idFor(self: Form, role: Role) Digest {
        var h = std.crypto.hash.sha2.Sha256.init(.{});
        h.update("browser2dot0/owned-form-control/v1\x00");
        h.update(&self.document);
        const tag = [1]u8{@intFromEnum(role)};
        h.update(&tag);
        h.update(if (role == .field) self.field_id else self.submit_id);
        var digest: Digest = undefined;
        h.final(&digest);
        return digest;
    }
};

pub const Snapshot = struct {
    version: Revision,
    form: ?Form,
    width: u32,
    height: u32,

    pub fn reference(self: Snapshot, role: Role) Error!Reference {
        const form = self.form orelse return error.UnknownControl;
        return .{ .observed = self.version, .stable_id = form.idFor(role), .role = role };
    }

    pub fn hit(self: Snapshot, x: f32, y: f32) Error!?Reference {
        if (!std.math.isFinite(x) or !std.math.isFinite(y) or x < 0 or y < 0 or
            x >= @as(f32, @floatFromInt(self.width)) or y >= @as(f32, @floatFromInt(self.height))) return null;
        const f = self.form orelse return null;
        const is_field = f.field.hit(x, y);
        const is_submitter = f.submitter.hit(x, y);
        if (is_field and is_submitter) return error.InvalidInput;
        return if (is_field) try self.reference(.field) else if (is_submitter) try self.reference(.submitter) else null;
    }

    fn admit(self: Snapshot, ref: Reference, role: Role) Error!Form {
        // This test precedes both role lookup and every session mutation.
        if (!ref.observed.same(self.version)) return error.StaleReference;
        if (ref.role != role) return error.WrongControlRole;
        const f = self.form orelse return error.UnknownControl;
        const current = f.idFor(role);
        if (!std.mem.eql(u8, &ref.stable_id, &current)) return error.UnknownControl;
        return f;
    }
};

/// The actor always receives by-value intent fields; no borrowed host input.
pub const Text = struct {
    bytes: [ValueLimit]u8 = @splat(0),
    len: u16 = 0,

    pub fn from(bytes: []const u8) Error!Text {
        if (bytes.len > ValueLimit or !std.unicode.utf8ValidateSlice(bytes)) return error.InvalidInput;
        for (bytes) |ch| if (ch < 0x20 or ch == 0x7f) return error.InvalidInput;
        var text: Text = .{ .len = @intCast(bytes.len) };
        @memcpy(text.bytes[0..bytes.len], bytes);
        return text;
    }

    pub fn slice(self: *const Text) []const u8 {
        return self.bytes[0..self.len];
    }
};

pub const Intent = union(enum) {
    focus: Reference,
    replace: struct { target: Reference, text: Text },
    submit: Reference,
    back: Revision,
    forward: Revision,
};

/// A prepared operation temporarily borrows the current certified authored ID.
/// It is consumed immediately by the same serialized actor, before reobserve.
pub const Prepared = union(enum) {
    focus: struct { revision: u64, id: []const u8 },
    fill: struct { revision: u64, id: []const u8, value: Text },
    submit: struct { revision: u64, id: []const u8 },
    back: u64,
    forward: u64,
};

pub fn prepare(s: Snapshot, intent: Intent) Error!Prepared {
    return switch (intent) {
        .focus => |ref| blk: {
            const f = try s.admit(ref, .field);
            break :blk .{ .focus = .{ .revision = s.version.revision, .id = f.field_id } };
        },
        .replace => |x| blk: {
            const f = try s.admit(x.target, .field);
            break :blk .{ .fill = .{ .revision = s.version.revision, .id = f.field_id, .value = x.text } };
        },
        .submit => |ref| blk: {
            const f = try s.admit(ref, .submitter);
            break :blk .{ .submit = .{ .revision = s.version.revision, .id = f.submit_id } };
        },
        .back, .forward => |rev| blk: {
            if (!rev.same(s.version)) return error.StaleReference;
            break :blk if (intent == .back) .{ .back = rev.revision } else .{ .forward = rev.revision };
        },
    };
}

pub const Pointer = struct {
    armed: ?Reference = null,

    pub fn down(self: *Pointer, shown: Snapshot, x: f32, y: f32) Error!void {
        self.armed = null;
        self.armed = try shown.hit(x, y);
    }

    pub fn up(self: *Pointer, shown: Snapshot, x: f32, y: f32) Error!?Intent {
        const armed = self.armed;
        self.armed = null;
        const first = armed orelse return null;
        if (!first.observed.same(shown.version)) return error.StaleReference;
        const last = (try shown.hit(x, y)) orelse return null;
        if (first.role != last.role or !std.mem.eql(u8, &first.stable_id, &last.stable_id)) return null;
        return switch (last.role) {
            .field => .{ .focus = last },
            .submitter => .{ .submit = last },
        };
    }
};

test "unchanged stable element across edit but expired presented revision cannot dispatch" {
    var s: Snapshot = .{
        .version = .{ .nonce = @splat(7), .revision = 1 }, .width = 320, .height = 180,
        .form = .{ .document = @splat(3), .field_id = "query", .submit_id = "go",
            .field = .{ .x = 10, .y = 10, .width = 90, .height = 25 },
            .submitter = .{ .x = 105, .y = 10, .width = 50, .height = 25 },
            .value = .{}, .focused = false },
    };
    const was = try s.reference(.submitter);
    var pointer: Pointer = .{};
    try pointer.down(s, 109, 14);
    s.version.revision += 1;
    const now = try s.reference(.submitter);
    try std.testing.expectEqual(was.stable_id, now.stable_id);
    try std.testing.expectError(error.StaleReference, prepare(s, .{ .submit = was }));
    try std.testing.expectError(error.StaleReference, pointer.up(s, 109, 14));
    try std.testing.expectEqualStrings("go", (try prepare(s, .{ .submit = now })).submit.id);
}
