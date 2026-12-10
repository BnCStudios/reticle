//! Native CSSOM serialization for identifiers, keyframe offsets and a bounded
//! Selectors Level 4 grammar. This module does not match selectors or mutate DOM.
const std = @import("std");
const native_number = @import("font_length.zig").number;

pub const Fault = error{ Invalid, Unsupported, NoSpace };
const space_bytes = " \t\n\r\x0c";
const max_input: usize = 4096;
const hex = "0123456789abcdef";

fn whitespace(c: u8) bool {
    return std.mem.indexOfScalar(u8, space_bytes, c) != null;
}
fn same(a: []const u8, b: []const u8) bool {
    return std.ascii.eqlIgnoreCase(a, b);
}
fn word(value: []const u8, list: []const u8) ?[]const u8 {
    var it = std.mem.tokenizeScalar(u8, list, ' ');
    while (it.next()) |known| if (same(known, value)) return known;
    return null;
}
fn identCodePoint(c: u21) bool {
    return c >= 128 or std.ascii.isAlphanumeric(@intCast(c)) or c == '-' or c == '_';
}
fn hexEscape(c: u21, index: usize, first: u21) bool {
    return c > 0 and c <= 31 or c == 127 or (c >= '0' and c <= '9' and
        (index == 0 or index == 1 and first == '-'));
}
fn write8(out: []u8, offset: *usize, data: []const u8) Fault!void {
    if (data.len > out.len - offset.*) return error.NoSpace;
    @memcpy(out[offset.*..][0..data.len], data);
    offset.* += data.len;
}
fn write16(out: []u16, offset: *usize, c: u16) Fault!void {
    if (offset.* == out.len) return error.NoSpace;
    out[offset.*] = c;
    offset.* += 1;
}

/// WebIDL callers supply DOMString code units after ToString. Individual
/// surrogates are data, not faults; CSS.escape does not produce USVString.
pub fn escapeIdentifierUtf16(input: []const u16, out: []u16) Fault![]const u16 {
    var i: usize = 0;
    for (input, 0..) |c, index| {
        if (c == 0) {
            try write16(out, &i, 0xfffd);
        } else if (hexEscape(c, index, input[0])) {
            try write16(out, &i, '\\');
            if (c >= 16) try write16(out, &i, hex[c >> 4]);
            try write16(out, &i, hex[c & 15]);
            try write16(out, &i, ' ');
        } else {
            if (!identCodePoint(c) or c == '-' and input.len == 1) try write16(out, &i, '\\');
            try write16(out, &i, c);
        }
    }
    return out[0..i];
}

fn cp8(out: []u8, offset: *usize, cp: u21) Fault!void {
    var data: [4]u8 = undefined;
    const n = std.unicode.utf8Encode(cp, &data) catch return error.Invalid;
    try write8(out, offset, data[0..n]);
}

fn escapedUtf8(input: []const u8, out: []u8, offset: *usize) Fault!void {
    const view = std.unicode.Utf8View.init(input) catch return error.Invalid;
    var it = view.iterator();
    var index: usize = 0;
    var first: u21 = 0;
    while (it.nextCodepoint()) |c| : (index += 1) {
        if (index == 0) first = c;
        if (c == 0) {
            try cp8(out, offset, 0xfffd);
        } else if (hexEscape(c, index, first)) {
            try write8(out, offset, "\\");
            if (c >= 16) try write8(out, offset, &.{hex[c >> 4]});
            try write8(out, offset, &.{ hex[c & 15], ' ' });
        } else {
            if (!identCodePoint(c) or c == '-' and input.len == 1) try write8(out, offset, "\\");
            try cp8(out, offset, c);
        }
    }
}

pub const EscapeArgument = union(enum) {
    dom_string: []const u16,
    null_value,
    undefined_value,
    boolean: bool,
    /// The small binding witness only handles exact integers. A JS engine can
    /// pass the result of its own ECMAScript ToString through dom_string.
    integer: i54,
    missing,
};

pub const EscapeFault = Fault || error{TypeError};
pub fn escapeArgument(argument: EscapeArgument, out: []u16) EscapeFault![]const u16 {
    var short: [32]u8 = undefined;
    const text: []const u8 = switch (argument) {
        .dom_string => |value| return escapeIdentifierUtf16(value, out),
        .null_value => "null",
        .undefined_value => "undefined",
        .boolean => |value| if (value) "true" else "false",
        .missing => return error.TypeError,
        .integer => |value| std.fmt.bufPrint(&short, "{d}", .{value}) catch return error.Unsupported,
    };
    var units: [32]u16 = undefined;
    for (text, units[0..text.len]) |byte, *unit| unit.* = byte;
    return escapeIdentifierUtf16(units[0..text.len], out);
}
pub const escape_arity = 1;

const Input = struct {
    src: []const u8,
    i: usize = 0,
    fn tail(self: Input) []const u8 {
        return self.src[self.i..];
    }
    fn peek(self: Input) u8 {
        return if (self.i == self.src.len) 0 else self.src[self.i];
    }
    fn take(self: *Input, byte: u8) bool {
        if (self.peek() != byte or self.i == self.src.len) return false;
        self.i += 1;
        return true;
    }
    /// CSS comments are removed, not converted to whitespace. Keep the
    /// descendant-combinator distinction in the caller.
    fn skip(self: *Input) Fault!bool {
        var separated = false;
        while (self.i < self.src.len) {
            if (whitespace(self.peek())) {
                separated = true;
                self.i += 1;
            } else if (std.mem.startsWith(u8, self.tail(), "/*")) {
                const len = std.mem.indexOf(u8, self.tail()[2..], "*/") orelse return error.Invalid;
                self.i += len + 4;
            } else break;
        }
        return separated;
    }
    fn sourceCodePoint(self: *Input) Fault!u21 {
        if (self.i == self.src.len) return error.Invalid;
        const bytes = std.unicode.utf8ByteSequenceLength(self.peek()) catch return error.Invalid;
        if (self.tail().len < bytes) return error.Invalid;
        const value = std.unicode.utf8Decode(self.tail()[0..bytes]) catch return error.Invalid;
        self.i += bytes;
        return value;
    }
    fn escape(self: *Input) Fault!u21 {
        if (!self.take('\\') or self.i == self.src.len or word(self.tail()[0..1], "\r \n \x0c") != null) return error.Invalid;
        if (!std.ascii.isHex(self.peek())) {
            const val = try self.sourceCodePoint();
            return if (val == 0) 0xfffd else val;
        }
        const start = self.i;
        while (self.i - start < 6 and std.ascii.isHex(self.peek())) self.i += 1;
        const v = std.fmt.parseInt(u21, self.src[start..self.i], 16) catch 0xfffd;
        if (whitespace(self.peek())) {
            if (self.take('\r')) _ = self.take('\n') else self.i += 1;
        }
        return if (v == 0 or v > 0x10ffff or v >= 0xd800 and v <= 0xdfff) 0xfffd else v;
    }
    fn ident(self: *Input, scratch: []u8) Fault![]const u8 {
        if (!identStart(self.tail())) return error.Invalid;
        var i: usize = 0;
        while (true) {
            const c = self.peek();
            if (c == '\\') {
                try cp8(scratch, &i, try self.escape());
            } else if (identCodePoint(c)) {
                try cp8(scratch, &i, try self.sourceCodePoint());
            } else break;
        }
        if (i == 0) return error.Invalid;
        return scratch[0..i];
    }
    fn literalString(self: *Input, out: []u8, at: *usize) Fault!void {
        const delimiter = self.peek();
        self.i += 1;
        try write8(out, at, "\"");
        while (!self.take(delimiter)) {
            if (self.i == self.src.len or self.peek() == '\r' or self.peek() == '\n' or self.peek() == '\x0c') return error.Invalid;
            const c = if (self.peek() == '\\') try self.escape() else try self.sourceCodePoint();
            if (c == '"' or c == '\\') try write8(out, at, "\\");
            if (c <= 31 or c == 127) {
                if (c == 0) {
                    try cp8(out, at, 0xfffd);
                } else {
                    try write8(out, at, "\\");
                    if (c >= 16) try write8(out, at, &.{hex[c >> 4]});
                    try write8(out, at, &.{ hex[c & 15], ' ' });
                }
            } else try cp8(out, at, c);
        }
        try write8(out, at, "\"");
    }
};

fn identStart(s: []const u8) bool {
    if (s.len == 0) return false;
    const c = s[0];
    if (c == '\\') return s.len > 1 and s[1] != '\n' and s[1] != '\r' and s[1] != '\x0c';
    if (c == '-') return s.len > 1 and (s[1] == '-' or identStart(s[1..]));
    return std.ascii.isAlphabetic(c) or c == '_' or c >= 128;
}

pub const Keyframes = struct {
    pub const max_keys = 32;
    const Offset = struct {
        pct: f64,
        phase: ?[]const u8 = null,
    };
    offsets: [max_keys]Offset = undefined,
    len: usize = 0,

    pub fn parse(raw: []const u8) Fault!Keyframes {
        if (raw.len > max_input) return error.Unsupported;
        var result: Keyframes = .{};
        var pos: Input = .{ .src = raw };
        while (true) {
            _ = try pos.skip();
            if (result.len == max_keys) return error.Unsupported;
            var phase: ?[]const u8 = null;
            var pct: f64 = undefined;
            if (identStart(pos.tail())) {
                var scratch: [32]u8 = undefined;
                const token = try pos.ident(&scratch);
                if (same(token, "from")) {
                    pct = 0;
                } else if (same(token, "to")) {
                    pct = 100;
                } else {
                    phase = word(token, "cover contain entry exit entry-crossing exit-crossing") orelse return error.Invalid;
                    if (!(try pos.skip())) return error.Invalid;
                    pct = try percentage(&pos);
                }
            } else pct = try percentage(&pos);
            result.offsets[result.len] = .{ .pct = pct, .phase = phase };
            result.len += 1;
            _ = try pos.skip();
            if (!pos.take(',')) break;
        }
        if (pos.i != raw.len) return error.Invalid;
        return result;
    }

    pub fn set(self: *Keyframes, raw: []const u8) Fault!void {
        self.* = try parse(raw);
    }

    pub fn serialize(self: Keyframes, out: []u8) Fault![]const u8 {
        var at: usize = 0;
        for (self.offsets[0..self.len], 0..) |key, i| {
            if (i != 0) try write8(out, &at, ", ");
            if (key.phase) |phase| {
                try write8(out, &at, phase);
                try write8(out, &at, " ");
            }
            var tmp: [96]u8 = undefined;
            const value = std.fmt.bufPrint(&tmp, "{d}", .{if (key.pct == 0) @as(f64, 0) else key.pct}) catch return error.Unsupported;
            try write8(out, &at, value);
            try write8(out, &at, "%");
        }
        return out[0..at];
    }
};

fn percentage(p: *Input) Fault!f64 {
    const start = p.i;
    while (p.peek() != '%' and p.i < p.src.len and !whitespace(p.peek()) and p.peek() != ',') p.i += 1;
    if (p.i == p.src.len or p.peek() != '%') return error.Invalid;
    const n = native_number(p.src[start..p.i]) orelse return error.Invalid;
    if (!std.math.isFinite(n) or n < 0 or n > 100) return error.Invalid;
    p.i += 1;
    return n;
}

test "CSS.escape code units retain surrogates and distinguish null and control codes" {
    var out: [32]u16 = undefined;
    const want = [_]u16{ '-', '\\', '3', '0', ' ', 'a', 0xfffd, '\\', '7', 'f', ' ', 0xd834 };
    const source = [_]u16{ '-', '0', 'a', 0, 127, 0xd834 };
    try std.testing.expectEqualSlices(u16, &want, try escapeIdentifierUtf16(&source, &out));
    try std.testing.expectError(error.TypeError, escapeArgument(.missing, &out));
    try std.testing.expectError(error.NoSpace, escapeIdentifierUtf16(&source, out[0..3]));
}

test "keyframe CSSOM parses named ranges and keeps old offsets when a setter fails" {
    var keys = try Keyframes.parse("from, .5%, 1e1%, Entry 25%, TO");
    var out: [128]u8 = undefined;
    const wanted = "0%, 0.5%, 10%, entry 25%, 100%";
    try std.testing.expectEqualStrings(wanted, try keys.serialize(&out));
    try std.testing.expectError(error.Invalid, keys.set("0%, 101%"));
    try std.testing.expectEqualStrings(wanted, try keys.serialize(&out));
}

/// CSSOM selector serialization depends on namespace bindings, not on the
/// element tree. Namespaces are decoded once from the rule's actual scope.
pub const Namespace = struct {
    default_bound: bool = false,
    prefixes: [12][64]u8 = undefined,
    lengths: [12]u8 = undefined,
    count: usize = 0,

    fn known(self: *const Namespace, name: []const u8) bool {
        for (self.prefixes[0..self.count], self.lengths[0..self.count]) |*p, len| {
            if (std.mem.eql(u8, p[0..len], name)) return true;
        }
        return false;
    }

    fn bind(self: *Namespace, name: []const u8) Fault!void {
        if (name.len == 0) {
            self.default_bound = true;
            return;
        }
        if (self.known(name)) return;
        if (self.count == self.prefixes.len or name.len > self.prefixes[0].len) return error.Unsupported;
        @memcpy(self.prefixes[self.count][0..name.len], name);
        self.lengths[self.count] = @intCast(name.len);
        self.count += 1;
    }

    /// Consume a bounded prefix of closed @namespace statements before a
    /// style rule. Namespace URLs are lexical labels; never dereferenced.
    pub fn fromPrelude(source: *[]const u8) Fault!Namespace {
        var ns: Namespace = .{};
        var p: Input = .{ .src = source.* };
        while (true) {
            _ = try p.skip();
            if (!p.take('@')) break;
            var buf: [64]u8 = undefined;
            const kind = try p.ident(&buf);
            if (!same(kind, "namespace") or !(try p.skip())) return error.Unsupported;
            var prefix: [64]u8 = undefined;
            var prefix_len: usize = 0;
            if (identStart(p.tail()) and !startsNamespaceUrl(p.tail())) {
                prefix_len = (try p.ident(&prefix)).len;
                if (!(try p.skip())) return error.Invalid;
            }
            var uri_scratch: [512]u8 = undefined;
            var n: usize = 0;
            if (p.peek() == '"' or p.peek() == '\'') {
                try p.literalString(&uri_scratch, &n);
            } else {
                if (!startsNamespaceUrl(p.tail())) return error.Invalid;
                p.i += 4;
                _ = try p.skip();
                if (p.peek() == '"' or p.peek() == '\'') {
                    try p.literalString(&uri_scratch, &n);
                    _ = try p.skip();
                } else {
                    while (p.i != p.src.len and p.peek() != ')' and !whitespace(p.peek())) {
                        const c = if (p.peek() == '\\') try p.escape() else try p.sourceCodePoint();
                        if (c <= 31 or c == 127 or c == '"' or c == '\'' or c == '(') return error.Invalid;
                        try cp8(&uri_scratch, &n, c);
                    }
                    _ = try p.skip();
                }
                if (!p.take(')')) return error.Invalid;
            }
            _ = try p.skip();
            if (!p.take(';')) return error.Invalid;
            try ns.bind(prefix[0..prefix_len]);
        }
        source.* = p.tail();
        return ns;
    }
};

fn startsNamespaceUrl(s: []const u8) bool {
    return s.len >= 4 and same(s[0..4], "url(");
}

const SelectorParser = struct {
    p: Input,
    ns: *const Namespace,
    out: []u8,
    at: usize = 0,
    compounds: usize = 0,

    fn push(self: *SelectorParser, bytes: []const u8) Fault!void {
        return write8(self.out, &self.at, bytes);
    }

    fn qualified(self: *SelectorParser, is_attribute: bool, can_drop_star: bool) Fault!void {
        var first: [256]u8 = undefined;
        var second: [256]u8 = undefined;
        const before = if (self.p.take('*')) "*" else if (self.p.peek() == '|') "" else try self.p.ident(&first);
        if (self.p.peek() == '|' and !std.mem.startsWith(u8, self.p.tail(), "|=")) {
            self.p.i += 1;
            const after = if (!is_attribute and self.p.take('*')) "*" else try self.p.ident(&second);
            if (std.mem.eql(u8, before, "*")) {
                if (is_attribute or self.ns.default_bound) try self.push("*|");
            } else if (before.len == 0) {
                if (!is_attribute) try self.push("|");
            } else {
                if (!self.ns.known(before)) return error.Invalid;
                try escapedUtf8(before, self.out, &self.at);
                try self.push("|");
            }
            if (std.mem.eql(u8, after, "*")) {
                try self.push("*");
            } else try escapedUtf8(after, self.out, &self.at);
        } else if (std.mem.eql(u8, before, "*")) {
            if (is_attribute) return error.Invalid;
            if (!(can_drop_star and isSubclass(self.p.peek()))) try self.push("*");
        } else {
            if (before.len == 0) return error.Invalid;
            try escapedUtf8(before, self.out, &self.at);
        }
    }

    fn attribute(self: *SelectorParser) Fault!void {
        try self.push("[");
        _ = try self.p.skip();
        try self.qualified(true, false);
        _ = try self.p.skip();
        if (self.p.take(']')) {
            try self.push("]");
            return;
        }
        const op = self.p.peek();
        if (op == '~' or op == '|' or op == '^' or op == '$' or op == '*') {
            self.p.i += 1;
            try self.push(&.{op});
        }
        if (!self.p.take('=')) return error.Invalid;
        try self.push("=");
        _ = try self.p.skip();
        if (self.p.peek() == '\'' or self.p.peek() == '"') {
            try self.p.literalString(self.out, &self.at);
        } else {
            var scratch: [256]u8 = undefined;
            const token = try self.p.ident(&scratch);
            try self.push("\"");
            for (token) |byte| {
                if (byte == '\\' or byte == '"') try self.push("\\");
                if (byte < 32 or byte == 127) return error.Unsupported;
                try self.push(&.{byte});
            }
            try self.push("\"");
        }
        _ = try self.p.skip();
        if (!self.p.take(']')) {
            var scratch: [8]u8 = undefined;
            const flag = word(try self.p.ident(&scratch), "i s") orelse return error.Invalid;
            try self.push(" ");
            try self.push(flag);
            _ = try self.p.skip();
            if (!self.p.take(']')) return error.Invalid;
        }
        try self.push("]");
    }

    fn pseudo(self: *SelectorParser, depth: usize) Fault!void {
        const double = self.p.take(':');
        var scratch: [128]u8 = undefined;
        const name = try self.p.ident(&scratch);
        const legacy = word(name, "before after first-line first-letter");
        const functional = self.p.take('(');
        if (double or legacy != null) {
            const canon = legacy orelse word(name, "marker selection placeholder file-selector-button backdrop cue part slotted details-content target-text spelling-error grammar-error") orelse return error.Invalid;
            if (functional) return error.Unsupported;
            if (word(canon, "part slotted") != null) return error.Invalid;
            try self.push("::");
            try self.push(canon);
            return;
        }
        if (!functional) {
            const canon = word(name, "root scope hover active focus focus-visible focus-within visited link any-link empty first-child last-child only-child first-of-type last-of-type only-of-type checked disabled enabled required optional read-only read-write indeterminate placeholder-shown defined target current default valid invalid fullscreen open modal popover-open user-valid user-invalid in-range out-of-range autofill") orelse return error.Invalid;
            try self.push(":");
            try self.push(canon);
            return;
        }
        const canon = word(name, "nth-child nth-last-child nth-of-type nth-last-of-type lang dir not is where has") orelse return error.Unsupported;
        try self.push(":");
        try self.push(canon);
        try self.push("(");
        if (word(canon, "not is where has") != null) {
            try self.selectors(depth + 1, ')', same(canon, "has"));
        } else if (same(canon, "lang") or same(canon, "dir")) {
            var count: usize = 0;
            while (true) {
                _ = try self.p.skip();
                if (count > 0) try self.push(", ");
                if (self.p.peek() == '"' or self.p.peek() == '\'') {
                    if (same(canon, "dir")) return error.Invalid;
                    try self.p.literalString(self.out, &self.at);
                } else {
                    var arg_scratch: [256]u8 = undefined;
                    const arg = try self.p.ident(&arg_scratch);
                    if (same(canon, "dir")) {
                        try self.push(word(arg, "ltr rtl") orelse return error.Invalid);
                    } else try escapedUtf8(arg, self.out, &self.at);
                }
                _ = try self.p.skip();
                count += 1;
                if (!self.p.take(',')) break;
                if (count == 12 or same(canon, "dir")) return error.Invalid;
            }
        } else {
            const start = self.p.i;
            while (self.p.i < self.p.src.len and self.p.peek() != ')') {
                if (self.p.peek() == '(' or self.p.peek() == '[') return error.Unsupported;
                self.p.i += 1;
            }
            var buf: [72]u8 = undefined;
            try self.push(try anplusb(self.p.src[start..self.p.i], &buf));
        }
        if (!self.p.take(')')) return error.Invalid;
        try self.push(")");
    }

    fn compound(self: *SelectorParser, depth: usize) Fault!void {
        if (self.compounds == 64) return error.Unsupported;
        self.compounds += 1;
        const start = self.at;
        const c = self.p.peek();
        if (c == '*' or c == '|' or identStart(self.p.tail())) try self.qualified(false, true);
        while (true) {
            if (self.p.take('.') or self.p.take('#')) {
                try self.push(self.p.src[self.p.i - 1 .. self.p.i]);
                var token: [256]u8 = undefined;
                try escapedUtf8(try self.p.ident(&token), self.out, &self.at);
            } else if (self.p.take(':')) {
                try self.pseudo(depth);
            } else if (self.p.take('[')) {
                try self.attribute();
            } else break;
        }
        if (self.at == start) return error.Invalid;
    }

    fn selectors(self: *SelectorParser, depth: usize, end: u8, relative: bool) Fault!void {
        if (depth > 8) return error.Unsupported;
        while (true) {
            _ = try self.p.skip();
            if (relative and isExplicitCombinator(self.p.peek())) {
                try self.push(self.p.src[self.p.i .. self.p.i + 1]);
                self.p.i += 1;
                try self.push(" ");
                _ = try self.p.skip();
            }
            try self.compound(depth);
            while (true) {
                const spaced = try self.p.skip();
                var combinator: ?u8 = null;
                if (isExplicitCombinator(self.p.peek())) {
                    combinator = self.p.peek();
                    self.p.i += 1;
                    _ = try self.p.skip();
                } else if (!spaced or self.p.peek() == ',' or self.p.peek() == end or self.p.i == self.p.src.len) {
                    break;
                }
                try self.push(" ");
                if (combinator) |kind| try self.push(&.{ kind, ' ' });
                try self.compound(depth);
            }
            if (!self.p.take(',')) break;
            try self.push(", ");
        }
        if (self.p.peek() != end) return error.Invalid;
    }
};

fn isSubclass(c: u8) bool {
    return c == '.' or c == '#' or c == ':' or c == '[';
}
fn isExplicitCombinator(c: u8) bool {
    return c == '+' or c == '>' or c == '~';
}
fn anplusb(raw: []const u8, out: []u8) Fault![]const u8 {
    const text = std.mem.trim(u8, raw, space_bytes);
    if (same(text, "even")) return "2n";
    if (same(text, "odd")) return "2n+1";
    const n = std.mem.indexOfAny(u8, text, "nN") orelse {
        const b = try signedInt(text);
        return std.fmt.bufPrint(out, "{d}", .{b}) catch error.NoSpace;
    };
    const lhs = text[0..n];
    const rhs = std.mem.trim(u8, text[n + 1 ..], space_bytes);
    const a = if (lhs.len == 0 or std.mem.eql(u8, lhs, "+")) @as(i32, 1) else if (std.mem.eql(u8, lhs, "-")) @as(i32, -1) else try signedInt(lhs);
    var b: i32 = 0;
    if (rhs.len != 0) {
        if (rhs[0] != '+' and rhs[0] != '-') return error.Invalid;
        const digits = std.mem.trimStart(u8, rhs[1..], space_bytes);
        if (digits.len == 0) return error.Invalid;
        for (digits) |byte| if (!std.ascii.isDigit(byte)) return error.Invalid;
        const abs = std.fmt.parseInt(i64, digits, 10) catch return error.Invalid;
        const value = if (rhs[0] == '-') -abs else abs;
        b = std.math.cast(i32, value) orelse return error.Invalid;
    }
    if (a == 0) return std.fmt.bufPrint(out, "{d}", .{b}) catch error.NoSpace;
    var at: usize = 0;
    if (a == -1) {
        try write8(out, &at, "-");
    } else if (a != 1) {
        var buf: [24]u8 = undefined;
        const sliced = std.fmt.bufPrint(&buf, "{d}", .{a}) catch return error.NoSpace;
        try write8(out, &at, sliced);
    }
    try write8(out, &at, "n");
    if (b != 0) {
        var buf: [24]u8 = undefined;
        if (b > 0) try write8(out, &at, "+");
        const sliced = std.fmt.bufPrint(&buf, "{d}", .{b}) catch return error.NoSpace;
        try write8(out, &at, sliced);
    }
    return out[0..at];
}
fn signedInt(value: []const u8) Fault!i32 {
    if (value.len == 0) return error.Invalid;
    const digits = if (value[0] == '-' or value[0] == '+') value[1..] else value;
    if (digits.len == 0) return error.Invalid;
    for (digits) |byte| if (!std.ascii.isDigit(byte)) return error.Invalid;
    return std.fmt.parseInt(i32, value, 10) catch error.Invalid;
}

pub fn serializeSelectorText(raw: []const u8, ns: *const Namespace, out: []u8) Fault![]const u8 {
    if (raw.len > max_input) return error.Unsupported;
    if (!std.unicode.utf8ValidateSlice(raw) or std.mem.indexOfScalar(u8, raw, 0) != null) return error.Unsupported;
    var parser: SelectorParser = .{ .p = .{ .src = raw }, .ns = ns, .out = out };
    try parser.selectors(0, 0, false);
    return out[0..parser.at];
}

pub const SelectorText = struct {
    bytes: [2048]u8 = undefined,
    len: usize = 0,
    pub fn set(self: *SelectorText, source: []const u8, ns: *const Namespace) Fault!void {
        var next: SelectorText = .{};
        next.len = (try serializeSelectorText(source, ns, &next.bytes)).len;
        self.* = next;
    }
    pub fn get(self: *const SelectorText) []const u8 {
        return self.bytes[0..self.len];
    }
};

test "selector text canonicalizes combinators, attribute strings, escapes and An+B" {
    var scope: []const u8 = "@namespace ns\\:odd url(ns); *|div[data-x=sample I] > *.side:nth-child( 1n - 5 ), [ns\\:odd|\\30zonk], :after";
    const ns = try Namespace.fromPrelude(&scope);
    var s: SelectorText = .{};
    try s.set(scope, &ns);
    const expected = "div[data-x=\"sample\" i] > .side:nth-child(n-5), [ns\\:odd|\\30 zonk], ::after";
    try std.testing.expectEqualStrings(expected, s.get());
    try s.set(s.get(), &ns);
    try std.testing.expectEqualStrings(expected, s.get());
    try std.testing.expectError(error.Invalid, s.set("[notbound|name]", &ns));
    try std.testing.expectError(error.Invalid, s.set(".valid, [, #later", &ns));
    try std.testing.expectEqualStrings(expected, s.get());
}

test "default namespace changes the meaning of explicit any namespace for elements only" {
    var scope: []const u8 = "@namespace 'uri'; *|div [*|attribute], |div [|attribute]";
    const ns = try Namespace.fromPrelude(&scope);
    var out: [128]u8 = undefined;
    try std.testing.expectEqualStrings("*|div [*|attribute], |div [attribute]", try serializeSelectorText(scope, &ns, &out));
}

fn lowerWrite(out: []u8, at: *usize, input: []const u8) Fault!void {
    if (input.len > out.len - at.*) return error.NoSpace;
    _ = std.ascii.lowerString(out[at.*..][0..input.len], input);
    at.* += input.len;
}

/// Canonical comparison keys for a bounded media query grammar; evaluation
/// against a viewport is separate. Unknown media types remain valid CSS names.
const MediaQuery = struct {
    bytes: [384]u8 = undefined,
    len: usize = 0,
    fn slice(self: *const MediaQuery) []const u8 {
        return self.bytes[0..self.len];
    }
    fn add(self: *MediaQuery, value: []const u8) Fault!void {
        return write8(&self.bytes, &self.len, value);
    }
    fn word(self: *MediaQuery, value: []const u8) Fault!void {
        return lowerWrite(&self.bytes, &self.len, value);
    }
    fn fallback() MediaQuery {
        var query: MediaQuery = .{};
        query.add("not all") catch unreachable;
        return query;
    }
};

fn mediaQuery(src: []const u8) Fault!MediaQuery {
    return mediaQueryStrict(src) catch |failure| switch (failure) {
        error.Invalid => MediaQuery.fallback(),
        else => failure,
    };
}

fn matchMediaWord(p: *Input, required: []const u8) Fault!bool {
    if (!identStart(p.tail())) return false;
    var name: [128]u8 = undefined;
    const start = p.i;
    if (same(try p.ident(&name), required)) return true;
    p.i = start;
    return false;
}

fn mediaQueryStrict(src: []const u8) Fault!MediaQuery {
    var p: Input = .{ .src = src };
    _ = try p.skip();
    var q: MediaQuery = .{};
    const negative = try matchMediaWord(&p, "not");
    const only = if (negative) false else try matchMediaWord(&p, "only");
    if (negative or only) {
        if (!(try p.skip())) return error.Invalid;
        try q.add(if (negative) "not " else "only ");
    }
    if (p.peek() != '(') {
        var name: [128]u8 = undefined;
        const typ = try p.ident(&name);
        if (word(typ, "all") == null or negative or only) try q.word(typ);
        _ = try p.skip();
        if (p.i == p.src.len) {
            if (q.len == 0) try q.add("all");
            return q;
        }
        if (!(try matchMediaWord(&p, "and")) or !(try p.skip())) return error.Invalid;
        if (q.len > 0) try q.add(" and ");
    } else if (only) return error.Invalid;
    var mode: enum { unset, and_mode, or_mode } = .unset;
    if (negative and p.peek() == '(' and q.len == 4) {
        // A condition under not is a single parenthesized condition.
        mode = .and_mode;
    }
    for (0..12) |_| {
        if (!p.take('(')) return error.Invalid;
        _ = try p.skip();
        const begin = p.i;
        while (p.i < p.src.len and p.peek() != ')') : (p.i += 1) {
            if (p.peek() == '(') return error.Unsupported;
        }
        const feature = std.mem.trim(u8, p.src[begin..p.i], space_bytes);
        if (!p.take(')')) return error.Invalid;
        try mediaFeature(feature, &q);
        _ = try p.skip();
        if (p.i == p.src.len) return q;
        if (negative and q.len >= 5 and q.bytes[4] == '(') return error.Unsupported;
        if (try matchMediaWord(&p, "and")) {
            if (mode == .or_mode) return error.Invalid;
            mode = .and_mode;
            try q.add(" and ");
        } else if (try matchMediaWord(&p, "or")) {
            if (mode == .and_mode or !std.mem.startsWith(u8, q.slice(), "(")) return error.Invalid;
            mode = .or_mode;
            try q.add(" or ");
        } else return error.Invalid;
        if (!(try p.skip()) and p.peek() != '(') return error.Invalid;
    }
    return error.Unsupported;
}

fn mediaFeature(raw: []const u8, q: *MediaQuery) Fault!void {
    var feature: Input = .{ .src = raw };
    var scratch: [128]u8 = undefined;
    const name = try feature.ident(&scratch);
    _ = try feature.skip();
    try q.add("(");
    try q.word(name);
    if (feature.i != raw.len) {
        if (!(feature.take(':'))) return error.Unsupported; // modern range expressions need their own AST
        _ = try feature.skip();
        const value = std.mem.trim(u8, feature.tail(), space_bytes);
        if (value.len == 0) return error.Invalid;
        try q.add(": ");
        if (std.mem.indexOfScalar(u8, value, '/')) |slash| {
            const a = native_number(std.mem.trim(u8, value[0..slash], space_bytes)) orelse return error.Invalid;
            const b = native_number(std.mem.trim(u8, value[slash + 1 ..], space_bytes)) orelse return error.Invalid;
            if (a < 0 or b <= 0) return error.Invalid;
            var number: [96]u8 = undefined;
            const text = std.fmt.bufPrint(&number, "{d} / {d}", .{ a, b }) catch return error.Unsupported;
            try q.add(text);
        } else {
            var pos: usize = value.len;
            while (pos > 0 and std.ascii.isAlphabetic(value[pos - 1])) pos -= 1;
            if (pos != 0) {
                if (native_number(value[0..pos])) |n| {
                    var number: [96]u8 = undefined;
                    try q.add(std.fmt.bufPrint(&number, "{d}", .{if (n == 0) @as(f64, 0) else n}) catch return error.Unsupported);
                    try q.word(value[pos..]);
                } else {
                    return error.Unsupported;
                }
            } else try q.word(value);
        }
    }
    try q.add(")");
}

pub const MediaFault = Fault || error{ TypeError, NotFoundError };
pub const MediaList = struct {
    queries: [16]MediaQuery = undefined,
    len: usize = 0,

    fn parse(raw: []const u8) Fault!MediaList {
        if (raw.len > max_input or !std.unicode.utf8ValidateSlice(raw)) return error.Unsupported;
        var result: MediaList = .{};
        var p: Input = .{ .src = raw };
        _ = try p.skip();
        if (p.i == raw.len) return result;
        var start = p.i;
        var depth: usize = 0;
        while (p.i < raw.len) {
            const byte = p.peek();
            if (byte == '\\') {
                _ = try p.escape();
                continue;
            }
            if (std.mem.startsWith(u8, p.tail(), "/*")) {
                _ = try p.skip();
                continue;
            }
            if (byte == '\'' or byte == '"') return error.Unsupported;
            if (byte == '(') depth += 1 else if (byte == ')' and depth != 0) depth -= 1;
            if (byte == ',' and depth == 0) {
                if (result.len == result.queries.len) return error.Unsupported;
                result.queries[result.len] = try mediaQuery(raw[start..p.i]);
                result.len += 1;
                start = p.i + 1;
            }
            p.i += 1;
        }
        if (result.len == result.queries.len) return error.Unsupported;
        result.queries[result.len] = try mediaQuery(raw[start..]);
        result.len += 1;
        return result;
    }

    pub fn setText(self: *MediaList, raw: ?[]const u8) Fault!void {
        self.* = try parse(raw orelse "");
    }

    pub fn append(self: *MediaList, raw: ?[]const u8) MediaFault!void {
        const text = raw orelse return error.TypeError;
        const q = try parse(text);
        // MediaList appendMedium parses one query, not a query list.
        if (q.len != 1) return;
        const item_q = q.queries[0];
        for (self.queries[0..self.len]) |*candidate| {
            if (std.mem.eql(u8, candidate.slice(), item_q.slice())) return;
        }
        if (self.len == self.queries.len) return error.Unsupported;
        self.queries[self.len] = item_q;
        self.len += 1;
    }

    pub fn remove(self: *MediaList, raw: ?[]const u8) MediaFault!void {
        const text = raw orelse return error.TypeError;
        const q = try parse(text);
        if (q.len != 1) return;
        var out: usize = 0;
        for (self.queries[0..self.len]) |*candidate| {
            if (!std.mem.eql(u8, candidate.slice(), q.queries[0].slice())) {
                self.queries[out] = candidate.*;
                out += 1;
            }
        }
        if (out == self.len) return error.NotFoundError;
        self.len = out;
    }

    pub fn item(self: *const MediaList, index: usize) ?[]const u8 {
        if (index >= self.len) return null;
        return self.queries[index].slice();
    }

    pub fn serialize(self: *const MediaList, out: []u8) Fault![]const u8 {
        var at: usize = 0;
        for (self.queries[0..self.len], 0..) |*q, i| {
            if (i != 0) try write8(out, &at, ", ");
            try write8(out, &at, q.slice());
        }
        return out[0..at];
    }
};

test "MediaList recognizes canonical query identity and rejects a multi-query append atomically" {
    var media: MediaList = .{};
    try media.setText(" Screen AND (min-width:00480PX), print, screen and (min-width:480px), bad$");
    var text: [256]u8 = undefined;
    try std.testing.expectEqualStrings("screen and (min-width: 480px), print, screen and (min-width: 480px), not all", try media.serialize(&text));
    try media.remove("screen and (min-width: 480px)");
    try media.remove("BAD$");
    try std.testing.expectEqualStrings("print", try media.serialize(&text));
    try media.append("screen, speech");
    try media.append("PRINT");
    try media.append("ALL and (orientation: Portrait)");
    try std.testing.expectEqualStrings("print, (orientation: portrait)", try media.serialize(&text));
    try std.testing.expect(media.item(2) == null);
    try std.testing.expectError(error.TypeError, media.append(null));
    try std.testing.expectError(error.NotFoundError, media.remove("screen"));
}

pub fn parseKeyframesName(raw: []const u8, out: []u8) Fault![]const u8 {
    var p: Input = .{ .src = raw };
    _ = try p.skip();
    if (p.peek() == '\'' or p.peek() == '"') {
        const quote = p.peek();
        p.i += 1;
        var n: usize = 0;
        while (!p.take(quote)) {
            if (p.i == p.src.len or p.peek() == '\r' or p.peek() == '\n' or p.peek() == '\x0c') return error.Invalid;
            const ch = if (p.peek() == '\\') try p.escape() else try p.sourceCodePoint();
            try cp8(out, &n, if (ch == 0) 0xfffd else ch);
        }
        _ = try p.skip();
        if (p.i != raw.len) return error.Invalid;
        return out[0..n];
    }
    const name = try p.ident(out);
    _ = try p.skip();
    if (p.i != raw.len or reservedKeyframesName(name)) return error.Invalid;
    return name;
}
fn reservedKeyframesName(name: []const u8) bool {
    return word(name, "none default inherit initial unset revert revert-layer") != null;
}
pub fn serializeKeyframesName(name: []const u8, out: []u8) Fault![]const u8 {
    if (name.len > 256 or !std.unicode.utf8ValidateSlice(name)) return error.Unsupported;
    const view = std.unicode.Utf8View.initUnchecked(name);
    var iter = view.iterator();
    var simple = identStart(name) and !reservedKeyframesName(name);
    while (iter.nextCodepoint()) |cp| if (!identCodePoint(cp)) {
        simple = false;
        break;
    };
    var at: usize = 0;
    if (simple) {
        try escapedUtf8(name, out, &at);
    } else {
        iter = view.iterator();
        try write8(out, &at, "\"");
        while (iter.nextCodepoint()) |c| {
            if (c == '\\' or c == '"') try write8(out, &at, "\\");
            if (c > 0 and c <= 31 or c == 127) {
                try write8(out, &at, "\\");
                if (c >= 16) try write8(out, &at, &.{hex[c >> 4]});
                try write8(out, &at, &.{ hex[c & 15], ' ' });
            } else try cp8(out, &at, if (c == 0) 0xfffd else c);
        }
        try write8(out, &at, "\"");
    }
    return out[0..at];
}
