//! Owned metadata from the same certified authored form frame. This does
//! not select a destination, issue requests or grant a generic action ID.
const std = @import("std");
const layout = @import("layout");

pub const Route = struct {
    bytes: [512]u8 = undefined,
    len: usize = 0,

    pub fn get(self: *const Route) []const u8 {
        return self.bytes[0..self.len];
    }
};

pub const Token = struct {
    bytes: [64]u8 = undefined,
    len: usize = 0,

    pub fn get(self: *const Token) []const u8 {
        return self.bytes[0..self.len];
    }
};

pub const Value = struct {
    bytes: [256]u8 = undefined,
    len: usize = 0,

    pub fn get(self: *const Value) []const u8 {
        return self.bytes[0..self.len];
    }
};

fn put(comptime T: type, bytes: []const u8) !T {
    var result: T = .{};
    if (bytes.len > result.bytes.len) return error.UnsupportedOwnedFormSubmitSurface;
    @memcpy(result.bytes[0..bytes.len], bytes);
    result.len = bytes.len;
    return result;
}

pub const Receipt = struct {
    action: Route,
    field_name: Token,
    required: bool,
    submit_name: ?Token,
    submit_value: Value,
    submit_id: Token,
    input_box: layout.Rect,
    submit_box: layout.Rect,

    pub fn from(facts: anytype, input: layout.Rect, submit: layout.Rect) !Receipt {
        return .{
            .action = try put(Route, facts.action),
            .field_name = try put(Token, facts.field_name),
            .required = facts.required,
            .submit_name = if (facts.submit_name) |name| try put(Token, name) else null,
            .submit_value = try put(Value, facts.submit_value),
            .submit_id = try put(Token, facts.submit_id),
            .input_box = input,
            .submit_box = submit,
        };
    }
};

pub fn intersects(a: layout.Rect, b: layout.Rect) bool {
    return a.x < @as(u64, b.x) + b.width and b.x < @as(u64, a.x) + a.width and
        a.y < @as(u64, b.y) + b.height and b.y < @as(u64, a.y) + a.height;
}
