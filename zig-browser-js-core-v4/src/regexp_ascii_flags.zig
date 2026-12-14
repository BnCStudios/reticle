//! Recognize all ECMAScript flag letters before making the separate
//! implementation-scope decision. Duplicate flags and u/v coexistence
//! remain grammar errors regardless of implementation coverage.

pub const Flags = struct {
    has_indices: bool,
    global: bool,
    ignore_case: bool,
    multiline: bool,
    sticky: bool,
};

pub const Error = error{ InvalidFlags, UnsupportedFlags };

const Bit = enum(u3) { d, g, i, m, s, u, v, y };

fn bit(comptime value: Bit) u8 {
    return @as(u8, 1) << @intFromEnum(value);
}

pub fn validate(text: []const u8) Error!void {
    _ = try decode(text);
}

pub fn decode(text: []const u8) Error!Flags {
    var seen: u8 = 0;
    for (text) |letter| {
        const mask = switch (letter) {
            'd' => bit(.d),
            'g' => bit(.g),
            'i' => bit(.i),
            'm' => bit(.m),
            's' => bit(.s),
            'u' => bit(.u),
            'v' => bit(.v),
            'y' => bit(.y),
            else => return error.InvalidFlags,
        };
        if (seen & mask != 0) return error.InvalidFlags;
        seen |= mask;
    }
    if ((seen & (bit(.u) | bit(.v))) == (bit(.u) | bit(.v))) return error.InvalidFlags;
    if (seen & ~(bit(.d) | bit(.g) | bit(.i) | bit(.m) | bit(.y)) != 0) return error.UnsupportedFlags;
    return .{
        .has_indices = seen & bit(.d) != 0,
        .global = seen & bit(.g) != 0,
        .ignore_case = seen & bit(.i) != 0,
        .multiline = seen & bit(.m) != 0,
        .sticky = seen & bit(.y) != 0,
    };
}
