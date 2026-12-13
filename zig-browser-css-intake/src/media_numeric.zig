//! Closed CSS math for the screen media evaluator. Dimensions are resolved in
//! the initial medium, not using author styles or font-unit approximations.
const std = @import("std");

pub const Error = error{UnsupportedMedia};
pub const spaces = " \t\r\n\x0c";
pub const Kind = enum { number, length, resolution };
const Value = struct {
    kind: Kind,
    n: f64,

    fn checked(kind: Kind, n: f64) Error!Value {
        if (!std.math.isFinite(n) or @abs(n) > @as(f64, std.math.maxInt(u32))) return error.UnsupportedMedia;
        return .{ .kind = kind, .n = n };
    }
};

fn takeNumber(raw: []const u8) usize {
    if (raw.len == 0) return 0;
    var i: usize = @intFromBool(raw[0] == '+' or raw[0] == '-');
    const start = i;
    while (i < raw.len and std.ascii.isDigit(raw[i])) : (i += 1) {}
    const integral = i > start;
    if (i + 1 < raw.len and raw[i] == '.' and std.ascii.isDigit(raw[i + 1])) {
        i += 2;
        while (i < raw.len and std.ascii.isDigit(raw[i])) : (i += 1) {}
    } else if (!integral) return 0;
    if (i < raw.len and (raw[i] == 'e' or raw[i] == 'E')) {
        var j = i + 1;
        if (j < raw.len and (raw[j] == '+' or raw[j] == '-')) j += 1;
        const start_exp = j;
        while (j < raw.len and std.ascii.isDigit(raw[j])) : (j += 1) {}
        if (j > start_exp) i = j;
    }
    return i;
}

fn isSpace(c: u8) bool {
    return std.mem.indexOfScalar(u8, spaces, c) != null;
}

const Parser = struct {
    raw: []const u8,
    depth: usize = 0,
    position: usize = 0,
    initial_font_px: f64,
    source_viewport: ?f64 = null,

    fn skip(self: *Parser) void {
        while (self.position < self.raw.len and isSpace(self.raw[self.position])) self.position += 1;
    }

    fn peek(self: Parser) u8 {
        return if (self.position < self.raw.len) self.raw[self.position] else 0;
    }

    fn literal(self: *Parser) Error!Value {
        const rest = self.raw[self.position..];
        const len = takeNumber(rest);
        if (len == 0 or len > 64) return error.UnsupportedMedia;
        const scalar = std.fmt.parseFloat(f64, rest[0..len]) catch return error.UnsupportedMedia;
        self.position += len;
        const start = self.position;
        while (std.ascii.isAlphabetic(self.peek())) self.position += 1;
        const unit = self.raw[start..self.position];
        if (unit.len == 0) return Value.checked(.number, scalar);
        if (self.source_viewport) |viewport| {
            if (std.ascii.eqlIgnoreCase(unit, "vw")) return Value.checked(.length, scalar * viewport / 100.0);
        }
        const Unit = struct { suffix: []const u8, kind: Kind, scale: f64 };
        const units = [_]Unit{
            .{ .suffix = "rem", .kind = .length, .scale = self.initial_font_px },
            .{ .suffix = "em", .kind = .length, .scale = self.initial_font_px },
            .{ .suffix = "px", .kind = .length, .scale = 1 },
            .{ .suffix = "cm", .kind = .length, .scale = 96.0 / 2.54 },
            .{ .suffix = "mm", .kind = .length, .scale = 96.0 / 25.4 },
            .{ .suffix = "q", .kind = .length, .scale = 96.0 / 101.6 },
            .{ .suffix = "in", .kind = .length, .scale = 96 },
            .{ .suffix = "pt", .kind = .length, .scale = 96.0 / 72.0 },
            .{ .suffix = "pc", .kind = .length, .scale = 16 },
            .{ .suffix = "dppx", .kind = .resolution, .scale = 1 },
            .{ .suffix = "x", .kind = .resolution, .scale = 1 },
            .{ .suffix = "dpi", .kind = .resolution, .scale = 1.0 / 96.0 },
            .{ .suffix = "dpcm", .kind = .resolution, .scale = 2.54 / 96.0 },
        };
        for (units) |u| if (std.ascii.eqlIgnoreCase(unit, u.suffix)) return Value.checked(u.kind, scalar * u.scale);
        return error.UnsupportedMedia;
    }

    fn factor(self: *Parser, allow_group: bool) Error!Value {
        if (self.depth >= 8) return error.UnsupportedMedia;
        self.skip();
        const rest = self.raw[self.position..];
        const calc = std.ascii.startsWithIgnoreCase(rest, "calc(");
        const sign = std.ascii.startsWithIgnoreCase(rest, "sign(");
        if (self.source_viewport != null) {
            for ([_]MathFunction{ .min, .max, .clamp }) |func| {
                if (std.ascii.startsWithIgnoreCase(rest, func.prefix())) {
                    self.position += func.prefix().len;
                    self.depth += 1;
                    defer self.depth -= 1;
                    return self.comparison(func);
                }
            }
        }
        if (!calc and !sign and (!allow_group or self.peek() != '(')) return self.literal();
        self.position += if (calc or sign) @as(usize, 5) else 1;
        self.depth += 1;
        defer self.depth -= 1;
        const value = try self.sum();
        self.skip();
        if (self.peek() != ')') return error.UnsupportedMedia;
        self.position += 1;
        if (sign) return Value.checked(.number, if (value.n > 0) 1 else if (value.n < 0) -1 else value.n);
        return value;
    }

    const MathFunction = enum {
        min,
        max,
        clamp,
        fn prefix(self: MathFunction) []const u8 {
            return switch (self) {
                .min => "min(",
                .max => "max(",
                .clamp => "clamp(",
            };
        }
    };

    fn comparison(self: *Parser, func: MathFunction) Error!Value {
        var result = try self.sum();
        var terms: usize = 1;
        var preferred: ?f64 = null;
        while (true) {
            self.skip();
            if (self.peek() == ')') {
                if (func == .clamp and terms != 3) return error.UnsupportedMedia;
                self.position += 1;
                return result;
            }
            if (self.peek() != ',' or terms == 8 or (func == .clamp and terms == 3))
                return error.UnsupportedMedia;
            self.position += 1;
            const next = try self.sum();
            if (next.kind != result.kind) return error.UnsupportedMedia;
            switch (func) {
                .min => result.n = @min(result.n, next.n),
                .max => result.n = @max(result.n, next.n),
                .clamp => if (preferred) |mid| {
                    result.n = @max(result.n, @min(mid, next.n));
                } else {
                    preferred = next.n;
                },
            }
            terms += 1;
        }
    }

    fn product(self: *Parser) Error!Value {
        var result = try self.factor(true);
        while (true) {
            const before = self.position;
            self.skip();
            const op = self.peek();
            if (op != '*' and op != '/') {
                // Restore whitespace so sum can validate binary +/- tokens.
                self.position = before;
                return result;
            }
            self.position += 1;
            const other = try self.factor(true);
            if (op == '*') {
                if (result.kind != .number and other.kind != .number) return error.UnsupportedMedia;
                result = try Value.checked(if (result.kind == .number) other.kind else result.kind, result.n * other.n);
            } else {
                if (other.n == 0 or (other.kind != .number and other.kind != result.kind)) return error.UnsupportedMedia;
                result = try Value.checked(if (other.kind == .number) result.kind else .number, result.n / other.n);
            }
        }
    }

    fn sum(self: *Parser) Error!Value {
        var result = try self.product();
        while (true) {
            const before = self.position;
            self.skip();
            const op = self.peek();
            if (op != '+' and op != '-') return result;
            if (self.position == before or self.position + 1 >= self.raw.len or !isSpace(self.raw[self.position + 1]))
                return error.UnsupportedMedia;
            self.position += 1;
            const other = try self.product();
            if (result.kind != other.kind) return error.UnsupportedMedia;
            result = try Value.checked(result.kind, if (op == '+') result.n + other.n else result.n - other.n);
        }
    }
};

pub fn resolve(raw: []const u8, want: Kind, initial_font_px: f64) Error!f64 {
    return resolveContext(raw, want, initial_font_px, null);
}

pub fn resolveSourceSize(raw: []const u8, viewport_width: f64) Error!f64 {
    return resolveContext(raw, .length, 16, viewport_width);
}

fn resolveContext(raw: []const u8, want: Kind, initial_font_px: f64, source_width: ?f64) Error!f64 {
    if (raw.len == 0 or raw.len > 384) return error.UnsupportedMedia;
    var parser: Parser = .{ .raw = raw, .initial_font_px = initial_font_px, .source_viewport = source_width };
    const value = try parser.factor(false);
    parser.skip();
    if (parser.position != raw.len) return error.UnsupportedMedia;
    if (value.kind == want) return value.n;
    // Unadorned zero is allowed in a length feature, but a math function
    // yielding a number is not interchangeable with a typed length.
    if (want == .length and value.kind == .number and value.n == 0 and
        takeNumber(std.mem.trim(u8, raw, spaces)) == std.mem.trim(u8, raw, spaces).len) return 0;
    return error.UnsupportedMedia;
}

test "media math preserves type and requires whitespace on binary signs" {
    const expect = std.testing.expectEqual;
    try expect(0.0, try resolve("calc(1px - 1px)", .length, 16));
    try expect(17.0, try resolve("calc(1rem + 1px)", .length, 16));
    try expect(2.0, try resolve("calc(1px * (1 + sign(17px - 1rem)))", .length, 16));
    try expect(1.0, try resolve("calc(2x - 96dpi)", .resolution, 16));
    try expect(@as(f64, 59.0 / 79.0), try resolve("calc(59/79)", .number, 16));
    for ([_][]const u8{ "calc(1px+1px)", "calc(1px +1px)", "calc(1px + 1)", "calc(1px / 0)", "calc(1px * 1px)", "calc(0)", "0%", "1ch", "NaNpx" }) |raw|
        try std.testing.expectError(error.UnsupportedMedia, resolve(raw, .length, 16));
}
