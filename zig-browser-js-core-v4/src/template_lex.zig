//! ECMA-262 §12.9.6. Cursor-local delimiter state for the VM's ordinary lexer.
//! The lexer owns JS expressions, quoted strings and comments. Only bytes in
//! template text reach scan(), so punctuation there cannot affect lookahead.
const std = @import("std");
const Error = error{ DepthLimit, InvalidSyntax };

pub const Segment = struct {
    body: []const u8,
    complete: bool,

    /// Token bytes include the opening backtick or substitution close, and
    /// the final backtick or interpolation opener. Do not rewrite source.
    pub fn fromToken(raw: []const u8) Error!Segment {
        if (raw.len < 2 or (raw[0] != '`' and raw[0] != '}')) return error.InvalidSyntax;
        if (raw[raw.len - 1] == '`') return .{ .body = raw[1 .. raw.len - 1], .complete = true };
        if (raw.len < 3 or !std.mem.endsWith(u8, raw, "${")) return error.InvalidSyntax;
        return .{ .body = raw[1 .. raw.len - 2], .complete = false };
    }
};

/// A one bit opens a substitution. Zero bits count ordinary braces inside
/// it. Outside substitutions no state is needed: normal syntax owns braces.
pub fn Nesting(comptime max_depth: comptime_int) type {
    const Mask = @Int(.unsigned, max_depth);
    return struct {
        markers: Mask = 0,
        const Self = @This();

        fn push(self: *Self, substitution: bool) Error!void {
            if (self.markers > (std.math.maxInt(Mask) >> 1)) return error.DepthLimit;
            self.markers = (self.markers << 1) | @as(Mask, @intFromBool(substitution));
        }

        pub fn openBrace(self: *Self) Error!void {
            if (self.markers != 0) try self.push(false);
        }

        pub fn closesSubstitution(self: *Self) bool {
            const closes = (self.markers & 1) != 0;
            self.markers >>= 1;
            return closes;
        }

        /// pos begins immediately after a backtick or a closing substitution
        /// brace. Escapes are interpreted only when cooking the admitted form.
        pub fn scan(self: *Self, source: []const u8, pos: *usize) Error!void {
            while (pos.* < source.len) {
                const byte = source[pos.*];
                pos.* += 1;
                switch (byte) {
                    '`' => return,
                    '\\' => {
                        if (pos.* == source.len) return error.InvalidSyntax;
                        pos.* += 1;
                    },
                    '$' => if (pos.* < source.len and source[pos.*] == '{') {
                        pos.* += 1;
                        try self.push(true);
                        return;
                    },
                    else => {},
                }
            }
            return error.InvalidSyntax;
        }
    };
}

test "UntaggedTemplate delimiter state travels with independent cursor copies" {
    const source = "`first \\`${{inner: 1}} tail`";
    var nesting: Nesting(32) = .{};
    var pos: usize = 1;
    try nesting.scan(source, &pos);
    const head = try Segment.fromToken(source[0..pos]);
    try std.testing.expect(!head.complete);
    try std.testing.expectEqualStrings("first \\`", head.body);
    var copy = nesting;
    try nesting.openBrace();
    try std.testing.expect(!nesting.closesSubstitution());
    try std.testing.expect(nesting.closesSubstitution());
    try std.testing.expect(copy.closesSubstitution());
    try std.testing.expect(!copy.closesSubstitution());
    try std.testing.expect(!nesting.closesSubstitution());
}
