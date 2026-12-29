//! `Date.parse`: the ISO format of ECMA-262, and the looser forms that Chrome
//! accepts, such as `Jan 5 2020 3:04 pm GMT+2`.

const std = @import("std");
const time_value = @import("time_value.zig");

const nan = std.math.nan(f64);
const Zone = time_value.Zone;

/// The time value that `text` names, or NaN.
pub fn parse(text: []const u8, zone: Zone) f64 {
    var parser: Parser = .{ .scanner = .init(text) };
    return parser.run(zone) catch nan;
}

const Word = enum { month, half_day, zone, separator, other };

const Keyword = struct { word: Word, value: i8 = 0 };

const keywords = std.StaticStringMap(Keyword).initComptime(.{
    .{ "jan", Keyword{ .word = .month, .value = 1 } },
    .{ "feb", Keyword{ .word = .month, .value = 2 } },
    .{ "mar", Keyword{ .word = .month, .value = 3 } },
    .{ "apr", Keyword{ .word = .month, .value = 4 } },
    .{ "may", Keyword{ .word = .month, .value = 5 } },
    .{ "jun", Keyword{ .word = .month, .value = 6 } },
    .{ "jul", Keyword{ .word = .month, .value = 7 } },
    .{ "aug", Keyword{ .word = .month, .value = 8 } },
    .{ "sep", Keyword{ .word = .month, .value = 9 } },
    .{ "oct", Keyword{ .word = .month, .value = 10 } },
    .{ "nov", Keyword{ .word = .month, .value = 11 } },
    .{ "dec", Keyword{ .word = .month, .value = 12 } },
    .{ "am", Keyword{ .word = .half_day, .value = 0 } },
    .{ "pm", Keyword{ .word = .half_day, .value = 12 } },
    .{ "ut", Keyword{ .word = .zone, .value = 0 } },
    .{ "utc", Keyword{ .word = .zone, .value = 0 } },
    .{ "z", Keyword{ .word = .zone, .value = 0 } },
    .{ "gmt", Keyword{ .word = .zone, .value = 0 } },
    .{ "cdt", Keyword{ .word = .zone, .value = -5 } },
    .{ "cst", Keyword{ .word = .zone, .value = -6 } },
    .{ "edt", Keyword{ .word = .zone, .value = -4 } },
    .{ "est", Keyword{ .word = .zone, .value = -5 } },
    .{ "mdt", Keyword{ .word = .zone, .value = -6 } },
    .{ "mst", Keyword{ .word = .zone, .value = -7 } },
    .{ "pdt", Keyword{ .word = .zone, .value = -7 } },
    .{ "pst", Keyword{ .word = .zone, .value = -8 } },
    .{ "t", Keyword{ .word = .separator } },
});

const Token = union(enum) {
    end,
    space,
    unknown,
    /// One of `:`, `-`, `+`, `.` and `)`.
    symbol: u8,
    number: struct { value: i32, len: usize },
    word: struct { keyword: Keyword, len: usize },

    fn isSymbol(self: Token, char: u8) bool {
        return self == .symbol and self.symbol == char;
    }

    fn sign(self: Token) ?i32 {
        if (self.isSymbol('+')) return 1;
        return if (self.isSymbol('-')) -1 else null;
    }

    fn isWord(self: Token, word: Word) bool {
        return self == .word and self.word.keyword.word == word;
    }

    fn isZ(self: Token) bool {
        return self.isWord(.zone) and self.word.len == 1;
    }

    /// The value of a number of exactly `len` digits from `min` to `most`.
    fn fixed(self: Token, len: usize, min: i32, most: i32) ?i32 {
        if (self != .number or self.number.len != len) return null;
        const n = self.number.value;
        return if (n >= min and n <= most) n else null;
    }
};

const Scanner = struct {
    text: []const u8,
    pos: usize = 0,
    peeked: Token = .end,

    fn init(text: []const u8) Scanner {
        var self: Scanner = .{ .text = text };
        self.peeked = self.scan();
        return self;
    }

    fn next(self: *Scanner) Token {
        const token = self.peeked;
        self.peeked = self.scan();
        return token;
    }

    fn skip(self: *Scanner, symbol: u8) bool {
        if (!self.peeked.isSymbol(symbol)) return false;
        _ = self.next();
        return true;
    }

    /// How many bytes a white space character at the current place takes.
    fn spaceLen(self: *const Scanner) usize {
        const rest = self.text[self.pos..];
        if (rest.len == 0) return 0;
        switch (rest[0]) {
            ' ', '\t', '\n', '\r', 0x0b, 0x0c => return 1,
            0xc2, 0xe1, 0xe2, 0xe3, 0xef => {},
            else => return 0,
        }
        for ([_][]const u8{
            "\u{a0}",   "\u{1680}", "\u{2000}", "\u{2001}", "\u{2002}", "\u{2003}", "\u{2004}", "\u{2005}", "\u{2006}", "\u{2007}",
            "\u{2008}", "\u{2009}", "\u{200a}", "\u{2028}", "\u{2029}", "\u{202f}", "\u{205f}", "\u{3000}", "\u{feff}",
        }) |space| {
            if (std.mem.startsWith(u8, rest, space)) return space.len;
        }
        return 0;
    }

    fn scan(self: *Scanner) Token {
        if (self.pos == self.text.len) return .end;
        const start = self.pos;
        const char = self.text[start];
        switch (char) {
            '0'...'9' => return self.scanNumber(),
            ':', '-', '+', '.', ')' => {
                self.pos += 1;
                return .{ .symbol = char };
            },
            '(' => {
                var depth: usize = 0;
                for (self.text[start..]) |c| {
                    self.pos += 1;
                    if (c == '(') depth += 1;
                    if (c == ')') depth -= 1;
                    if (depth == 0) break;
                }
                return .unknown;
            },
            else => {},
        }
        const space = self.spaceLen();
        if (space > 0) {
            self.pos += space;
            return .space;
        }
        if (char < 'A') {
            self.pos += 1;
            return .unknown;
        }
        while (self.pos < self.text.len and self.text[self.pos] >= 'A' and self.spaceLen() == 0) self.pos += 1;
        return .{ .word = .{ .keyword = keyword(self.text[start..self.pos]), .len = self.pos - start } };
    }

    fn scanNumber(self: *Scanner) Token {
        const start = self.pos;
        var value: i32 = 0;
        var significant: usize = 0;
        while (self.pos < self.text.len and std.ascii.isDigit(self.text[self.pos])) : (self.pos += 1) {
            const digit = self.text[self.pos] - '0';
            if (digit == 0 and significant == 0) continue;
            // Digits after the ninth do not count.
            if (significant < 9) value = value * 10 + digit;
            significant += 1;
        }
        return .{ .number = .{ .value = value, .len = self.pos - start } };
    }
};

/// Three letters are enough for a month; other words must be complete.
fn keyword(word: []const u8) Keyword {
    var buf: [3]u8 = undefined;
    const start = std.ascii.lowerString(&buf, word[0..@min(word.len, 3)]);
    const found = keywords.get(start) orelse return .{ .word = .other };
    return if (word.len <= 3 or found.word == .month) found else .{ .word = .other };
}

/// Up to `size` numbers, in the order in which they come.
fn Numbers(comptime size: usize) type {
    return struct {
        items: [size]i32 = undefined,
        len: usize = 0,

        fn add(self: *@This(), n: i32) !void {
            if (self.len == size) return error.InvalidDate;
            self.items[self.len] = n;
            self.len += 1;
        }

        fn fill(self: *@This(), n: i32) void {
            @memset(self.items[self.len..], n);
            self.len = size;
        }
    };
}

const Parser = struct {
    scanner: Scanner,
    day: Numbers(3) = .{},
    named_month: ?i32 = null,
    is_iso: bool = false,
    time: Numbers(4) = .{},
    half_day: ?i32 = null,
    offset: struct { sign: ?i32 = null, hour: ?i32 = null, minute: ?i32 = null } = .{},

    const Failure = error{InvalidDate};

    fn run(self: *Parser, zone: Zone) Failure!f64 {
        const rest = try self.parseIso();
        if (rest != .end) try self.parseLoose(rest);
        return self.result(zone);
    }

    /// Returns the first token that is not part of a date in the ISO format. A time
    /// after such a date must be in that format too.
    fn parseIso(self: *Parser) Failure!Token {
        const scanner = &self.scanner;
        if (scanner.peeked.sign()) |sign| {
            const sign_token = scanner.next();
            if (scanner.peeked.fixed(6, 0, 999999) == null) return sign_token;
            const year = scanner.next().number.value;
            if (sign < 0 and year == 0) return sign_token;
            try self.day.add(sign * year);
        } else {
            const year = scanner.peeked.fixed(4, 0, 9999) orelse return scanner.next();
            _ = scanner.next();
            try self.day.add(year);
        }
        for ([_]i32{ 12, 31 }) |most| {
            if (!scanner.skip('-')) break;
            try self.day.add(scanner.peeked.fixed(2, 1, most) orelse return scanner.next());
            _ = scanner.next();
        }
        if (scanner.peeked.isWord(.separator)) {
            _ = scanner.next();
            try self.parseIsoTime();
        } else if (scanner.peeked != .end) return scanner.next();
        if (self.offset.hour == null and self.time.len == 0) self.setOffset(0);
        self.is_iso = true;
        return .end;
    }

    fn take(self: *Parser, len: usize, most: i32) Failure!i32 {
        const n = self.scanner.peeked.fixed(len, 0, most) orelse return error.InvalidDate;
        _ = self.scanner.next();
        return n;
    }

    fn need(self: *Parser, symbol: u8) Failure!void {
        if (!self.scanner.skip(symbol)) return error.InvalidDate;
    }

    fn parseIsoTime(self: *Parser) Failure!void {
        const scanner = &self.scanner;
        // The end of a day can be written as 24:00.
        const hour = try self.take(2, 24);
        const most: i32 = if (hour == 24) 0 else 59;
        try self.time.add(hour);
        try self.need(':');
        try self.time.add(try self.take(2, most));
        if (scanner.skip(':')) {
            try self.time.add(try self.take(2, most));
            if (scanner.skip('.')) {
                const fraction = scanner.next();
                if (fraction != .number or (hour == 24 and fraction.number.value > 0)) return error.InvalidDate;
                try self.time.add(milliseconds(fraction));
            }
        }
        if (scanner.peeked.isZ()) {
            _ = scanner.next();
            self.setOffset(0);
        } else if (scanner.peeked.sign()) |sign| {
            _ = scanner.next();
            self.offset.sign = sign;
            if (scanner.peeked.fixed(4, 0, 9999)) |both| {
                _ = scanner.next();
                if (both > 2359 or @mod(both, 100) > 59) return error.InvalidDate;
                self.offset.hour = @divTrunc(both, 100);
                self.offset.minute = @mod(both, 100);
            } else {
                self.offset.hour = try self.take(2, 23);
                try self.need(':');
                self.offset.minute = try self.take(2, 59);
            }
        }
        if (scanner.peeked != .end) return error.InvalidDate;
    }

    fn setOffset(self: *Parser, hours: i32) void {
        self.offset = .{ .sign = if (hours < 0) -1 else 1, .hour = @intCast(@abs(hours)), .minute = 0 };
    }

    fn parseLoose(self: *Parser, first: Token) Failure!void {
        const scanner = &self.scanner;
        var has_number = self.day.len > 0;
        var token = first;
        while (token != .end) : (token = scanner.next()) switch (token) {
            .number => {
                has_number = true;
                try self.looseNumber(token);
            },
            .word => |word| switch (word.keyword.word) {
                .month => {
                    self.named_month = word.keyword.value;
                    _ = scanner.skip('-');
                },
                .half_day => if (self.time.len > 0) {
                    self.half_day = word.keyword.value;
                } else try self.otherWord(has_number),
                .zone => if (has_number) self.setOffset(word.keyword.value) else try self.otherWord(has_number),
                .separator, .other => try self.otherWord(has_number),
            },
            .symbol => |symbol| {
                const is_utc = self.offset.hour == 0 and self.offset.minute == 0;
                const sign = token.sign();
                if (sign != null and (is_utc or self.time.len > 0)) {
                    self.offset.sign = sign;
                    has_number = true;
                    try self.looseOffset();
                } else if ((sign != null or symbol == ')') and has_number) return error.InvalidDate;
            },
            .space, .unknown, .end => {},
        };
    }

    /// Words without a meaning can only come before the first number.
    fn otherWord(self: *Parser, has_number: bool) Failure!void {
        if (has_number or self.scanner.peeked == .number) return error.InvalidDate;
    }

    fn looseNumber(self: *Parser, token: Token) Failure!void {
        const scanner = &self.scanner;
        const n = token.number.value;
        if (scanner.skip(':')) {
            if (scanner.skip(':')) {
                if (self.time.len > 0) return error.InvalidDate;
                try self.time.add(n);
                try self.time.add(0);
            } else {
                try self.time.add(n);
                _ = scanner.skip('.');
            }
        } else if (scanner.skip('.') and self.expectsTime(n)) {
            try self.time.add(n);
            const fraction = scanner.next();
            if (fraction != .number) return error.InvalidDate;
            // After three other numbers there is no room for a fraction; it does not count.
            self.time.add(milliseconds(fraction)) catch {};
            self.time.fill(0);
        } else if (self.offset.hour != null and self.offset.minute == null and n < 60) {
            self.offset.minute = n;
        } else if (self.expectsTime(n)) {
            try self.time.add(n);
            self.time.fill(0);
            const after = scanner.peeked;
            if (after != .end and after != .space and !after.isZ() and after.sign() == null) return error.InvalidDate;
        } else {
            try self.day.add(n);
            _ = scanner.skip('-');
        }
    }

    fn expectsTime(self: *const Parser, n: i32) bool {
        return switch (self.time.len) {
            1, 2 => n < 60,
            3 => n < 1000,
            else => false,
        };
    }

    /// What follows the sign: `H`, `HH`, `HMM`, `HHMM`, `HH:MM` or nothing.
    fn looseOffset(self: *Parser) Failure!void {
        var n: i32 = 0;
        var len: usize = 0;
        if (self.scanner.peeked == .number) {
            const token = self.scanner.next();
            n = token.number.value;
            len = token.number.len;
        }
        if (self.scanner.peeked.isSymbol(':')) {
            self.offset.hour = n;
            self.offset.minute = null;
        } else switch (len) {
            1, 2 => {
                self.offset.hour = n;
                self.offset.minute = 0;
            },
            3, 4 => {
                self.offset.hour = @divTrunc(n, 100);
                self.offset.minute = @mod(n, 100);
            },
            else => return error.InvalidDate,
        }
    }

    fn result(self: *Parser, zone: Zone) Failure!f64 {
        if (self.day.len == 0) return error.InvalidDate;
        self.day.fill(1);
        self.time.fill(0);
        const d = self.day.items;
        const year_first = d[0] < 1 or d[0] > 31;
        const ymd: [3]i32 = if (self.is_iso)
            d
        else if (self.named_month) |month|
            if (year_first) .{ d[0], month, d[1] } else .{ d[1], month, d[0] }
        else if (year_first) d else .{ d[2], d[0], d[1] };
        var year, const month, const day = ymd;
        if (!self.is_iso and year >= 0 and year <= 99) year += if (year < 50) 2000 else 1900;
        if (month < 1 or month > 12 or day < 1 or day > 31) return error.InvalidDate;

        const t = &self.time.items;
        if (self.half_day) |half| {
            if (t[0] > 12) return error.InvalidDate;
            t[0] = @mod(t[0], 12) + half;
        }
        const in_day = t[0] < 24 and t[1] < 60 and t[2] < 60 and t[3] < 1000;
        if (!in_day and (t[0] != 24 or t[1] > 0 or t[2] > 0 or t[3] > 0)) return error.InvalidDate;

        const time = time_value.combine(.init(.{
            .year = @floatFromInt(year),
            .month = @floatFromInt(month - 1),
            .day = @floatFromInt(day),
            .hour = @floatFromInt(t[0]),
            .minute = @floatFromInt(t[1]),
            .second = @floatFromInt(t[2]),
            .ms = @floatFromInt(t[3]),
        }));
        const sign = self.offset.sign orelse return time_value.clip(zone.toUtc(time));
        const minutes = @as(i64, self.offset.hour orelse 0) * 60 + (self.offset.minute orelse 0);
        return time_value.clip(time - @as(f64, @floatFromInt(sign * minutes)) * time_value.ms_per_minute);
    }
};

/// The first three digits of a fraction of a second.
fn milliseconds(fraction: Token) i32 {
    const number = fraction.number;
    return switch (number.len) {
        1 => number.value * 100,
        2 => number.value * 10,
        3 => number.value,
        else => @divTrunc(number.value, std.math.powi(i32, 10, @intCast(@min(number.len, 9) - 3)) catch unreachable),
    };
}
