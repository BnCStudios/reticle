const std = @import("std");
const heap = @import("object_heap.zig");
const bigint_core = @import("bigint.zig");
const string_units = @import("string_units.zig");
const number_decimal = @import("number_decimal.zig");
const unicode_case = @import("unicode_case.zig");
pub const bigint_decimal_capacity = bigint_core.decimal_capacity;

pub const max_source = 8192;
pub const max_tokens = 2048;
pub const default_steps = max_tokens * 4;
pub const max_depth = 32;
pub const max_call_depth = 20;
pub const max_bindings = 64;
pub const max_declarations = 256;
pub const max_name = 48;
pub const max_string = 1024;
pub const max_args = 8;
pub const max_functions = 48;
pub const max_callables = 80;
pub const max_captures = 256;
pub const max_cells = 128;
pub const max_try_statements = 48;

pub const Error = error{
    SourceLimit,
    TryLimit,
    CallableLimit,
    ExpiredCallable,
    ScriptThrow,
    WorkLimit,
    TokenLimit,
    DepthLimit,
    BindingLimit,
    NameLimit,
    StringLimit,
    ArgumentLimit,
    InvalidSyntax,
    UnsupportedSyntax,
    MissingBinding,
    DuplicateBinding,
    ImmutableBinding,
    InvalidOperands,
    InvalidString,
    HostRejected,
} || bigint_core.Error || heap.Error;

pub const String = struct {
    buf: [max_string]u8 = undefined,
    len: usize = 0,

    pub fn slice(self: *const String) []const u8 {
        return self.buf[0..self.len];
    }
    /// Raw UTF-8 construction is an external boundary, not JS decoding.
    pub fn init(s: []const u8) Error!String {
        if (!std.unicode.utf8ValidateSlice(s)) return error.InvalidString;
        return fromCanonical(s);
    }
    /// Explicit ordinary UTF-8 projection; never emit isolated surrogates.
    pub fn utf8(self: *const String) Error![]const u8 {
        const raw = self.slice();
        if (!std.unicode.utf8ValidateSlice(raw)) return error.InvalidString;
        return raw;
    }
    fn fromCanonical(s: []const u8) Error!String {
        var out: String = .{};
        try out.append(s);
        return out;
    }
    fn append(self: *String, s: []const u8) Error!void {
        if (self.len > self.buf.len) return error.StringLimit;
        if (string_units.joinedBoundary(self.slice(), s)) |pair| {
            // Six bytes become four. Validate capacity before mutating.
            const needed = s.len - 2;
            if (needed > self.buf.len - self.len) return error.StringLimit;
            @memcpy(self.buf[self.len - 3 ..][0..4], pair.slice());
            @memcpy(self.buf[self.len + 1 ..][0 .. s.len - 3], s[3..]);
            self.len += needed;
            return;
        }
        if (s.len > self.buf.len - self.len) return error.StringLimit;
        @memcpy(self.buf[self.len..][0..s.len], s);
        self.len += s.len;
    }
};

pub const CallableRef = struct {
    index: u16,
    epoch: u64,

    const native_error_base: u16 = 0x8000;
    const object_native_base: u16 = 0x9000;
    const array_native_base: u16 = 0xa000;

    fn method(comptime T: type, item: T, base: u16) CallableRef {
        return .{ .index = base + @as(u16, @backingInt(item)), .epoch = 0 };
    }
    fn methodAs(self: CallableRef, comptime T: type, base: u16) ?T {
        if (self.epoch != 0 or self.index < base) return null;
        return std.enums.fromInt(T, self.index - base);
    }

    fn errorConstructor(class: heap.ErrorClass) CallableRef {
        return .{ .index = native_error_base + @as(u16, @backingInt(class)), .epoch = 0 };
    }

    fn errorClass(self: CallableRef) ?heap.ErrorClass {
        if (self.epoch != 0 or self.index < native_error_base) return null;
        return std.enums.fromInt(heap.ErrorClass, self.index - native_error_base);
    }
};

pub const Value = union(enum) {
    undefined,
    null,
    boolean: bool,
    number: f64,
    string: String,
    bigint: bigint_core.Ref,
    object: heap.Ref,
    callable: CallableRef,

    pub fn truthy(self: Value) bool {
        return switch (self) {
            .undefined, .null => false,
            .boolean => |b| b,
            .number => |n| n != 0 and !std.math.isNan(n),
            .string => |s| s.len != 0,
            .bigint => |v| v.len != 0,
            .object, .callable => true,
        };
    }
    fn equal(a: Value, b: Value) bool {
        if (std.meta.activeTag(a) != std.meta.activeTag(b)) return false;
        return switch (a) {
            .undefined, .null => true,
            .boolean => |v| v == b.boolean,
            .number => |v| v == b.number,
            .string => |s| std.mem.eql(u8, s.slice(), b.string.slice()),
            .bigint => unreachable,
            .object => |r| r.identity(b.object),
            .callable => |r| r.index == b.callable.index and r.epoch == b.callable.epoch,
        };
    }
};

/// Host callbacks must stage their own effects. State only commits its own bindings.
pub const Host = struct {
    ctx: *anyopaque,
    // Only the isolated standards runner may install its specified fixture constructor.
    test262_errors: bool = false,
    // Only an exact propertyHelper fixture admission enables this ordinary-data subset.
    test262_property_helper: bool = false,
    // Synchronous native assertions may inspect internal JS code units.
    // Ordinary callbacks must receive only well-formed UTF-8 strings.
    inspect_js_code_units: bool = false,
    // Test-profile-only narrow assertion callback. JS heap IDs never leave the VM.
    fixture_heap_verdict: ?*const fn (*anyopaque, bool) bool = null,
    call: ?*const fn (*anyopaque, []const u8, []const Value) ?Value = null,
    // An opt-in synchronous inspection seam. Never retain views or return a
    // VM-owned BigInt from the host callback.
    call_with_view: ?*const fn (*anyopaque, []const u8, []const Value, View) ?Value = null,
};

pub const View = struct {
    store: *const bigint_core.Store,

    pub fn same(self: View, a: Value, b: Value) Error!bool {
        if (a == .bigint and b == .bigint)
            return (try self.store.get(a.bigint)).order(try self.store.get(b.bigint)) == .eq;
        return sameValue(a, b);
    }
};

const Binding = struct {
    name: [max_name]u8 = undefined,
    len: usize,
    value: Value,
    immutable: bool,
    initialized: bool = false,
    script_var: bool = false,
    cell: ?u16 = null,
};

/// Declared by the engine, not inferred from an error name. A null failure
/// phase means an input/work budget rejection (or successful evaluation).
pub const FailurePhase = enum { parse, setup, runtime };

pub const State = struct {
    items: [max_bindings]Binding = undefined,
    len: usize = 0,
    bigints: bigint_core.Store = .{},
    objects: heap.Store(Value) = .{},
    callable_epoch: u64 = 0,
    object_prototype: ?heap.Ref = null,
    array_prototype: ?heap.Ref = null,

    pub fn formatBigInt(self: *const State, value: Value, output: []u8) Error![]const u8 {
        if (value != .bigint) return error.BigIntTypeError;
        var fuel: usize = default_steps;
        return bigint_core.format(try self.bigints.get(value.bigint), output, &fuel);
    }

    const Remap = struct { old: bigint_core.Ref, new: bigint_core.Ref };

    fn moveValue(old: *const bigint_core.Store, new: *bigint_core.Store, remaps: *[max_bindings + heap.max_properties + 1]Remap, used: *usize, value: *Value) Error!void {
        if (value.* != .bigint) return;
        const old_ref = value.bigint;
        for (remaps[0..used.*]) |map| {
            if (map.old.epoch == old_ref.epoch and map.old.start == old_ref.start and map.old.len == old_ref.len) {
                var ref = map.new;
                ref.positive = old_ref.positive;
                value.* = .{ .bigint = ref };
                return;
            }
        }
        const new_ref = try new.put(try old.get(old_ref));
        remaps[used.*] = .{ .old = old_ref, .new = new_ref };
        used.* += 1;
        value.* = .{ .bigint = new_ref };
    }

    fn compact(self: *State, result: *Value) Error!void {
        if (!self.bigints.present) return;
        if (self.bigints.epoch == std.math.maxInt(u64)) return error.BigIntLimit;
        // Only live roots and the returned value cross the transaction.
        var new: bigint_core.Store = .{ .epoch = self.bigints.epoch + 1 };
        var remaps: [max_bindings + heap.max_properties + 1]Remap = undefined;
        var used: usize = 0;
        for (self.items[0..self.len]) |*binding| try moveValue(&self.bigints, &new, &remaps, &used, &binding.value);
        var index: usize = 0;
        while (self.objects.valueAt(index)) |value| : (index += 1)
            try moveValue(&self.bigints, &new, &remaps, &used, value);
        try moveValue(&self.bigints, &new, &remaps, &used, result);
        self.bigints = new;
    }

    fn find(self: *const State, name: []const u8) ?usize {
        return self.findRange(name, 0, self.len);
    }
    fn findRange(self: *const State, name: []const u8, bottom: usize, top: usize) ?usize {
        var i = top;
        while (i > bottom) {
            i -= 1;
            const b = &self.items[i];
            if (std.mem.eql(u8, b.name[0..b.len], name)) return i;
        }
        return null;
    }
    pub fn get(self: *const State, name: []const u8) ?Value {
        return if (self.find(name)) |i| self.items[i].value else null;
    }
    fn predeclare(self: *State, name: []const u8, immutable: bool) Error!void {
        if (self.len == max_bindings) return error.BindingLimit;
        var b: Binding = .{ .len = name.len, .value = .undefined, .immutable = immutable };
        @memcpy(b.name[0..name.len], name);
        self.items[self.len] = b;
        self.len += 1;
    }
    pub fn run(self: *State, source: []const u8, host: ?Host) Error!Value {
        return self.runBudget(source, host, default_steps);
    }

    /// Fuel counts executing statements, prefix evaluations and binary operators.
    /// Separate byte, token and nesting caps bound syntax preflight, including skipped code.
    pub fn runBudget(self: *State, source: []const u8, host: ?Host, steps: usize) Error!Value {
        var phase: ?FailurePhase = null;
        return self.runBudgetWithPhase(source, host, steps, &phase);
    }

    pub fn runBudgetWithPhase(self: *State, source: []const u8, host: ?Host, steps: usize, phase: *?FailurePhase) Error!Value {
        phase.* = null;
        if (steps > default_steps) return error.WorkLimit;
        if (source.len > max_source) return error.SourceLimit;
        if (!std.unicode.utf8ValidateSlice(source)) return error.InvalidString;
        // Syntax preflight never touches host state, even for an error after an active call.
        phase.* = .parse;
        const strict = try strictDirective(source);
        var scratch = self.*;
        var declarations: Declarations = .{};
        var validate = Parser{ .tokens = .{ .source = source, .strict = strict }, .state = &scratch, .host = null, .declarations = &declarations, .validating = true };
        try validate.start();
        _ = try validate.program(false);
        try declarations.validateVarScopes();
        try declarations.validateFunctionBindings(&scratch);
        phase.* = .setup;
        try declarations.predeclareScriptVars(&scratch);
        try declarations.predeclare(0, &scratch);
        var execute = Parser{ .tokens = .{ .source = source, .strict = strict }, .state = &scratch, .host = host, .declarations = &declarations, .budget = steps };
        execute.global_limit = scratch.len;
        if (scratch.callable_epoch == std.math.maxInt(u64)) return error.CallableLimit;
        scratch.callable_epoch += 1;
        phase.* = .runtime;
        try execute.start();
        var result = try execute.program(true);
        execute.disconnectCells(0);
        try scratch.compact(&result);
        self.* = scratch;
        phase.* = null;
        return result;
    }
};

const Kind = enum {
    eof,
    name,
    num,
    radix_num,
    bigint_literal,
    legacy_octal,
    reserved,
    debugger,
    text,
    true,
    false,
    null,
    undefined,
    let,
    @"const",
    @"var",
    @"if",
    @"else",
    @"while",
    do,
    @"for",
    @"break",
    @"continue",
    @"switch",
    function,
    @"return",
    throw,
    @"try",
    @"catch",
    finally,
    case,
    default,
    plus,
    minus,
    inc,
    dec,
    mul,
    div,
    rem,
    power,
    bit_and,
    bit_or,
    bit_xor,
    bit_not,
    shl,
    shr,
    ushr,
    bang,
    typeof,
    instanceof,
    delete,
    new,
    arrow,
    this,
    void,
    assign,
    add_assign,
    sub_assign,
    mul_assign,
    div_assign,
    rem_assign,
    pow_assign,
    bit_and_assign,
    bit_or_assign,
    xor_assign,
    shl_assign,
    shr_assign,
    ushr_assign,
    and_assign,
    or_assign,
    nullish_assign,
    eq,
    neq,
    loose_eq,
    loose_neq,
    less,
    greater,
    le,
    ge,
    and_and,
    or_or,
    nullish,
    lparen,
    rparen,
    lbracket,
    rbracket,
    in,
    lbrace,
    rbrace,
    semicolon,
    comma,
    dot,
    question,
    colon,
};

const Token = struct { kind: Kind, bytes: []const u8, newline_before: bool };

fn unicodeLineTerminator(bytes: []const u8) bool {
    return bytes.len >= 3 and bytes[0] == 0xe2 and bytes[1] == 0x80 and
        (bytes[2] == 0xa8 or bytes[2] == 0xa9);
}
const Lexer = struct {
    source: []const u8,
    pos: usize = 0,
    count: usize = 0,
    strict: bool = false,

    fn peek(self: *const Lexer, offset: usize) ?u8 {
        return if (self.pos + offset < self.source.len) self.source[self.pos + offset] else null;
    }
    fn eat(self: *Lexer, c: u8) bool {
        if (self.peek(0) != c) return false;
        self.pos += 1;
        return true;
    }
    fn digits(self: *Lexer, preceded_by_digit: bool) Error!void {
        var previous_digit = preceded_by_digit;
        while (self.peek(0)) |c| {
            if (std.ascii.isDigit(c)) {
                previous_digit = true;
            } else if (c == '_') {
                if (!previous_digit or !std.ascii.isDigit(self.peek(1) orelse return error.InvalidSyntax))
                    return error.InvalidSyntax;
                previous_digit = false;
            } else break;
            self.pos += 1;
        }
    }

    fn radixDigits(self: *Lexer, radix: u8) Error!bool {
        var previous_digit = false;
        var saw_digit = false;
        while (self.peek(0)) |c| {
            if (c == '_') {
                if (!previous_digit or self.peek(1) == null or digitForRadix(self.peek(1).?, radix) == null)
                    return error.InvalidSyntax;
                previous_digit = false;
            } else if (digitForRadix(c, radix) != null) {
                previous_digit = true;
                saw_digit = true;
            } else break;
            self.pos += 1;
        }
        if (!saw_digit) return error.InvalidSyntax;
        const bigint_suffix = self.eat('n');
        if (self.peek(0)) |remaining| if (nameContinue(remaining) or remaining == '\\') return error.InvalidSyntax;
        return bigint_suffix;
    }

    fn numberExponent(self: *Lexer) Error!void {
        if (!self.eat('e') and !self.eat('E')) return;
        _ = self.eat('+') or self.eat('-');
        const start = self.pos;
        try self.digits(false);
        if (self.pos == start) return error.InvalidSyntax;
    }

    fn next(self: *Lexer) Error!Token {
        var newline = false;
        while (self.peek(0)) |c| {
            const width = spaceWidth(self.source[self.pos..]);
            if (width != 0) {
                newline = newline or c == '\n' or c == '\r' or unicodeLineTerminator(self.source[self.pos..]);
                self.pos += width;
            } else if (c == '/' and self.peek(1) == '/') {
                self.pos += 2;
                while (self.peek(0)) |n| : (self.pos += 1) {
                    if (n == '\n' or n == '\r' or unicodeLineTerminator(self.source[self.pos..])) break;
                }
            } else if (c == '/' and self.peek(1) == '*') {
                self.pos += 2;
                const end = std.mem.indexOfPos(u8, self.source, self.pos, "*/") orelse return error.InvalidSyntax;
                newline = newline or containsLineTerminator(self.source[self.pos..end]);
                self.pos = end + 2;
            } else break;
        }
        const start = self.pos;
        const ch = self.peek(0) orelse return .{ .kind = .eof, .bytes = "", .newline_before = newline };
        if (self.count == max_tokens) return error.TokenLimit;
        self.count += 1;
        self.pos += 1;
        const kind: Kind = switch (ch) {
            '(', ')', '[', ']', '{', '}', ';', ',', '?', ':', '+', '-', '*', '/', '%', '<', '>', '=', '!', '&', '|', '^', '~' => blk: {
                break :blk switch (ch) {
                    '(' => .lparen,
                    ')' => .rparen,
                    '[' => .lbracket,
                    ']' => .rbracket,
                    '{' => .lbrace,
                    '}' => .rbrace,
                    ';' => .semicolon,
                    ',' => .comma,
                    '?' => if (self.eat('?')) (if (self.eat('=')) .nullish_assign else .nullish) else .question,
                    ':' => .colon,
                    '+' => if (self.eat('+')) .inc else if (self.eat('=')) .add_assign else .plus,
                    '-' => if (self.eat('-')) .dec else if (self.eat('=')) .sub_assign else .minus,
                    '*' => if (self.eat('*')) (if (self.eat('=')) .pow_assign else .power) else if (self.eat('=')) .mul_assign else .mul,
                    '/' => if (self.eat('=')) .div_assign else .div,
                    '%' => if (self.eat('=')) .rem_assign else .rem,
                    '<' => if (self.eat('<')) (if (self.eat('=')) .shl_assign else .shl) else if (self.eat('=')) .le else .less,
                    '>' => if (self.eat('>')) greater: {
                        const shift: Kind = if (self.eat('>')) .ushr else .shr;
                        if (self.eat('=')) break :greater if (shift == .ushr) .ushr_assign else .shr_assign;
                        break :greater shift;
                    } else if (self.eat('=')) .ge else .greater,
                    '=' => if (self.eat('=')) (if (self.eat('=')) .eq else .loose_eq) else if (self.eat('>')) .arrow else .assign,
                    '!' => if (self.eat('=')) (if (self.eat('=')) .neq else .loose_neq) else .bang,
                    '&' => if (self.eat('&')) (if (self.eat('=')) .and_assign else .and_and) else if (self.eat('=')) .bit_and_assign else .bit_and,
                    '|' => if (self.eat('|')) (if (self.eat('=')) .or_assign else .or_or) else if (self.eat('=')) .bit_or_assign else .bit_or,
                    '^' => if (self.eat('=')) .xor_assign else .bit_xor,
                    '~' => .bit_not,
                    else => unreachable,
                };
            },
            '.' => blk: {
                const next_byte = self.peek(0) orelse break :blk .dot;
                if (!std.ascii.isDigit(next_byte)) break :blk .dot;
                try self.digits(false);
                try self.numberExponent();
                break :blk .num;
            },
            '\'', '"' => blk: {
                while (self.peek(0)) |c| {
                    self.pos += 1;
                    if (c == ch) break :blk .text;
                    if (c == '\n' or c == '\r') return error.InvalidString;
                    if (c == '\\') {
                        const escaped = self.peek(0) orelse return error.InvalidString;
                        if (unicodeLineTerminator(self.source[self.pos..])) {
                            self.pos += 3;
                            continue;
                        }
                        self.pos += 1;
                        if (escaped == '\r') _ = self.eat('\n');
                    }
                } else return error.InvalidString;
            },
            '0'...'9' => blk: {
                if (ch == '0') {
                    if (self.peek(0)) |prefix_byte| {
                        if (radixBits(prefix_byte)) |bits| {
                            self.pos += 1;
                            const bigint_suffix = try self.radixDigits(@as(u8, 1) << bits);
                            break :blk if (bigint_suffix) .bigint_literal else .radix_num;
                        }
                    }
                }
                if (ch == '0' and self.peek(0) == '_') return error.InvalidSyntax;
                if (ch == '0' and std.ascii.isDigit(self.peek(0) orelse 0)) {
                    if (self.strict) return error.InvalidSyntax;
                    var octal = true;
                    while (self.peek(0)) |c| {
                        if (!std.ascii.isDigit(c)) break;
                        if (c >= '8') octal = false;
                        self.pos += 1;
                    }
                    if (self.peek(0) == '_' or self.peek(0) == 'n') return error.InvalidSyntax;
                    if (octal) {
                        if (self.peek(0)) |suffix| {
                            if (nameContinue(suffix) or suffix == '\\') return error.InvalidSyntax;
                        }
                        break :blk .legacy_octal;
                    }
                } else {
                    try self.digits(true);
                    if (self.eat('n')) {
                        if (self.peek(0)) |remaining| if (nameContinue(remaining) or remaining == '\\') return error.InvalidSyntax;
                        break :blk .bigint_literal;
                    }
                }
                if (self.eat('.')) try self.digits(false);
                try self.numberExponent();
                break :blk .num;
            },
            'a'...'z', 'A'...'Z', '_', '$' => blk: {
                while (self.peek(0)) |c| : (self.pos += 1) if (!nameContinue(c)) break;
                const bytes = self.source[start..self.pos];
                if (std.mem.eql(u8, bytes, "debugger")) break :blk .debugger;
                for ([_]struct { []const u8, Kind }{
                    .{ "true", .true },     .{ "false", .false },           .{ "null", .null },            .{ "undefined", .undefined },
                    .{ "let", .let },       .{ "const", .@"const" },        .{ "if", .@"if" },             .{ "else", .@"else" },
                    .{ "typeof", .typeof }, .{ "void", .void },             .{ "delete", .delete },        .{ "new", .new },
                    .{ "this", .this },     .{ "var", .@"var" },            .{ "while", .@"while" },       .{ "do", .do },
                    .{ "for", .@"for" },    .{ "break", .@"break" },        .{ "continue", .@"continue" }, .{ "switch", .@"switch" },
                    .{ "case", .case },     .{ "default", .default },       .{ "function", .function },    .{ "return", .@"return" },
                    .{ "throw", .throw },   .{ "try", .@"try" },            .{ "catch", .@"catch" },       .{ "finally", .finally },
                    .{ "in", .in },         .{ "instanceof", .instanceof },
                }) |rule| if (std.mem.eql(u8, bytes, rule[0])) break :blk rule[1];
                for ([_][]const u8{
                    "break",  "case",   "catch",   "class", "continue", "default", "delete",     "do",
                    "enum",   "export", "extends", "for",   "function", "import",  "instanceof", "new",
                    "return", "super",  "switch",  "this",  "try",      "while",   "with",
                }) |word| if (std.mem.eql(u8, bytes, word)) break :blk .reserved;
                if (std.mem.eql(u8, bytes, "await") or std.mem.eql(u8, bytes, "yield")) return error.UnsupportedSyntax;
                if (bytes.len > max_name) return error.NameLimit;
                break :blk .name;
            },
            else => return error.UnsupportedSyntax,
        };
        return .{ .kind = kind, .bytes = self.source[start..self.pos], .newline_before = newline };
    }
};

fn containsLineTerminator(bytes: []const u8) bool {
    return std.mem.indexOfAny(u8, bytes, "\r\n") != null or
        std.mem.indexOf(u8, bytes, "\u{2028}") != null or
        std.mem.indexOf(u8, bytes, "\u{2029}") != null;
}

/// Script directive prologue, limited to grammar admitted by this VM.
fn strictDirective(source: []const u8) Error!bool {
    var scan: Lexer = .{ .source = source };
    var current = try scan.next();
    while (current.kind == .text) {
        const after = try scan.next();
        const standalone = after.kind == .semicolon or after.kind == .eof or after.kind == .rbrace or
            (after.newline_before and Parser.precedence(after.kind) == 0 and after.kind != .question and
                after.kind != .dot and after.kind != .lparen);
        if (!standalone) return false;
        if (std.mem.eql(u8, current.bytes, "'use strict'") or
            std.mem.eql(u8, current.bytes, "\"use strict\"")) return true;
        current = if (after.kind == .semicolon) try scan.next() else after;
    }
    return false;
}

fn radixBits(prefix_byte: u8) ?u3 {
    return switch (prefix_byte) {
        'b', 'B' => 1,
        'o', 'O' => 3,
        'x', 'X' => 4,
        else => null,
    };
}

fn digitForRadix(c: u8, radix: u8) ?u8 {
    return std.fmt.charToDigit(c, radix) catch null;
}

// A Number integer literal denotes the mathematical integer rounded once to
// binary64. Using f64 multiply/add for each digit would double-round past 53
// significant bits. Keep the significand plus guard and sticky bits instead.
fn parseRadix(bytes: []const u8) f64 {
    return parseIntegerRadix(bytes[2..], radixBits(bytes[1]).?);
}

fn parseIntegerRadix(bytes: []const u8, bits: u3) f64 {
    const radix = @as(u8, 1) << bits;
    var count: usize = 0;
    var mantissa: u64 = 0;
    var guard = false;
    var sticky = false;
    for (bytes) |c| {
        if (c == '_') continue;
        const digit = digitForRadix(c, radix).?;
        var shift = bits;
        while (shift > 0) {
            shift -= 1;
            const bit = (digit >> shift) & 1;
            if (count == 0 and bit == 0) continue;
            count += 1;
            if (count <= 53) {
                mantissa = mantissa * 2 + bit;
            } else if (count == 54) {
                guard = bit != 0;
            } else if (bit != 0) {
                sticky = true;
            }
        }
    }
    if (count <= 53) return @floatFromInt(mantissa);
    var exponent = count - 1;
    if (guard and (sticky or mantissa & 1 != 0)) {
        mantissa += 1;
        if (mantissa == @as(u64, 1) << 53) {
            exponent += 1;
            mantissa >>= 1;
        }
    }
    if (exponent > 1023) return std.math.inf(f64);
    return @bitCast((@as(u64, @intCast(exponent + 1023)) << 52) | (mantissa & ((@as(u64, 1) << 52) - 1)));
}

fn nameContinue(c: u8) bool {
    return std.ascii.isAlphanumeric(c) or c == '_' or c == '$';
}

fn hexEscape(bytes: []const u8, start: usize, count: usize) Error!u21 {
    if (start > bytes.len or count > bytes.len - start) return error.InvalidString;
    var cp: u21 = 0;
    for (bytes[start..][0..count]) |c| {
        const n = std.fmt.charToDigit(c, 16) catch return error.InvalidString;
        cp = cp * 16 + n;
    }
    return cp;
}

fn decode(raw: []const u8, strict: bool) Error!String {
    const bytes = raw[1 .. raw.len - 1];
    var out: String = .{};
    var i: usize = 0;
    while (i < bytes.len) : (i += 1) {
        var c = bytes[i];
        if (c == '\\') {
            i += 1;
            if (i >= bytes.len) return error.InvalidString;
            const kind = bytes[i];
            if (unicodeLineTerminator(bytes[i..])) {
                i += 2;
                continue;
            }
            if (kind == '\n') continue;
            if (kind == '\r') {
                if (i + 1 < bytes.len and bytes[i + 1] == '\n') i += 1;
                continue;
            }
            if (kind == 'x' or kind == 'u') {
                if (kind == 'u' and i + 1 < bytes.len and bytes[i + 1] == '{') {
                    i += 2;
                    var scalar: u32 = 0;
                    const first = i;
                    while (i < bytes.len and bytes[i] != '}') : (i += 1) {
                        const digit = std.fmt.charToDigit(bytes[i], 16) catch return error.InvalidSyntax;
                        scalar = scalar * 16 + digit;
                        if (scalar > 0x10ffff) return error.InvalidSyntax;
                    }
                    if (i == first or i == bytes.len) return error.InvalidSyntax;
                    const code = string_units.encode(@intCast(scalar)) catch return error.InvalidString;
                    try out.append(code.slice());
                    continue;
                }
                const digits: usize = if (kind == 'x') 2 else 4;
                const cp = hexEscape(bytes, i + 1, digits) catch return error.InvalidSyntax;
                i += digits;
                const code = string_units.encode(cp) catch return error.InvalidString;
                try out.append(code.slice());
                continue;
            }
            if (std.ascii.isDigit(kind)) {
                const following_digit = i + 1 < bytes.len and std.ascii.isDigit(bytes[i + 1]);
                if (kind == '0' and !following_digit) {
                    try out.append(&.{0});
                    continue;
                }
                if (strict) return error.InvalidSyntax;
                var legacy: u8 = kind;
                if (kind <= '7') {
                    legacy -= '0';
                    var remaining: usize = if (kind <= '3') 2 else 1;
                    while (remaining > 0 and i + 1 < bytes.len and bytes[i + 1] >= '0' and bytes[i + 1] <= '7') : (remaining -= 1) {
                        i += 1;
                        legacy = legacy * 8 + (bytes[i] - '0');
                    }
                }
                var utf8: [4]u8 = undefined;
                const length = std.unicode.utf8Encode(legacy, &utf8) catch unreachable;
                try out.append(utf8[0..length]);
                continue;
            }
            c = switch (kind) {
                'n' => '\n',
                'r' => '\r',
                't' => '\t',
                'b' => 8,
                'f' => 12,
                'v' => 11,
                '\\', '\'', '"' => kind,
                // Identity escapes preserve the remaining UTF-8 source bytes
                // on subsequent loop iterations.
                else => kind,
            };
        }
        try out.append(&.{c});
    }
    return out;
}

const Cursor = struct { lexer: Lexer, token: Token };

const Declarations = struct {
    const Entry = struct { scope: usize, function_scope: usize, name: []const u8, immutable: bool, script_var: bool };
    const Parameter = struct { name: []const u8, initializer: ?Cursor = null };
    const Function = struct {
        name: []const u8,
        offset: usize,
        declaration: bool,
        owner: usize,
        has_default: bool = false,
        arrow: bool = false,
        concise: bool = false,
        params: [max_args]Parameter = undefined,
        param_count: usize = 0,
        formal_length: usize = 0,
        strict: bool = false,
        scope: usize,
        body: Cursor,
        after: Cursor = undefined,
    };
    const Handler = struct { block: Cursor, binding: ?[]const u8 };
    const TryStatement = struct {
        offset: usize,
        body: Cursor,
        handler: ?Handler = null,
        finalizer: ?Cursor = null,
        after: Cursor = undefined,
    };
    tries: [max_try_statements]TryStatement = undefined,
    try_count: usize = 0,
    entries: [max_declarations]Entry = undefined,
    functions: [max_functions]Function = undefined,
    function_count: usize = 0,
    // Scope IDs are source byte offsets, capped before parsing.
    parents: [max_source + 1]u16 = undefined,
    len: usize = 0,

    fn record(self: *Declarations, scope: usize, function_scope: usize, name: []const u8, immutable: bool, script_var: bool) Error!void {
        for (self.entries[0..self.len]) |e| {
            if (e.scope == scope and std.mem.eql(u8, e.name, name)) {
                if (e.script_var and script_var) return;
                return error.DuplicateBinding;
            }
        }
        if (self.len == self.entries.len) return error.BindingLimit;
        self.entries[self.len] = .{ .scope = scope, .function_scope = function_scope, .name = name, .immutable = immutable, .script_var = script_var };
        self.len += 1;
    }

    fn validateVarScopes(self: *const Declarations) Error!void {
        for (self.entries[0..self.len]) |variable| {
            if (!variable.script_var) continue;
            for (self.entries[0..self.len]) |lexical| {
                if (lexical.script_var or lexical.function_scope != variable.function_scope or !std.mem.eql(u8, lexical.name, variable.name)) continue;
                if (lexical.scope == 0) return error.DuplicateBinding;
                var scope = variable.scope;
                while (scope != 0) : (scope = self.parents[scope]) {
                    if (scope == lexical.scope) return error.DuplicateBinding;
                }
            }
        }
    }

    fn findFunction(self: *const Declarations, name: []const u8) ?*const Function {
        for (self.functions[0..self.function_count]) |*func| {
            if (func.declaration and func.owner == 0 and std.mem.eql(u8, func.name, name)) return func;
        }
        return null;
    }

    fn templateAt(self: *const Declarations, offset: usize) ?*const Function {
        for (self.functions[0..self.function_count]) |*func| if (func.offset == offset) return func;
        return null;
    }

    fn validateFunctionBindings(self: *const Declarations, state: *const State) Error!void {
        for (self.functions[0..self.function_count]) |func| {
            if (func.declaration and func.owner == 0 and state.find(func.name) != null) return error.UnsupportedSyntax;
            for (self.entries[0..self.len]) |item| {
                if (func.declaration and func.owner == 0 and item.function_scope == 0 and (item.scope == 0 or item.script_var) and std.mem.eql(u8, func.name, item.name)) {
                    return if (item.script_var) error.UnsupportedSyntax else error.DuplicateBinding;
                }
                if (func.declaration and func.owner != 0 and item.scope == func.owner and
                    !item.script_var and std.mem.eql(u8, item.name, func.name)) return error.DuplicateBinding;
                if (item.scope == func.scope and !item.script_var) {
                    for (func.params[0..func.param_count]) |param| {
                        if (std.mem.eql(u8, item.name, param.name)) return error.DuplicateBinding;
                    }
                }
            }
        }
    }

    fn predeclareFunctionVars(self: *const Declarations, state: *State, owner: usize, bottom: usize) Error!void {
        for (self.entries[0..self.len]) |item| {
            if (!item.script_var or item.function_scope != owner) continue;
            if (state.findRange(item.name, bottom, state.len) != null) continue;
            try state.predeclare(item.name, false);
            state.items[state.len - 1].initialized = true;
            state.items[state.len - 1].script_var = true;
        }
    }

    fn predeclareScriptVars(self: *const Declarations, state: *State) Error!void {
        for (self.entries[0..self.len]) |e| {
            if (!e.script_var or e.function_scope != 0) continue;
            if (state.find(e.name)) |i| {
                if (!state.items[i].script_var) return error.DuplicateBinding;
                continue;
            }
            try state.predeclare(e.name, false);
            state.items[state.len - 1].initialized = true;
            state.items[state.len - 1].script_var = true;
        }
    }

    fn predeclare(self: *const Declarations, scope: usize, state: *State) Error!void {
        for (self.entries[0..self.len]) |e| {
            if (e.scope != scope or e.script_var) continue;
            try state.predeclare(e.name, e.immutable);
        }
    }
};

const Parser = struct {
    tokens: Lexer,
    state: *State,
    host: ?Host,
    tok: Token = undefined,
    depth: usize = 0,
    declarations: *Declarations,
    validating: bool = false,
    scope: usize = 0,
    budget: usize = 0,
    loop_depth: usize = 0,
    break_depth: usize = 0,
    loop_flow: LoopFlow = .normal,
    function_scope: usize = 0,
    global_limit: usize = 0,
    locals_bottom: usize = 0,
    return_value: Value = .undefined,
    thrown: Value = .undefined,
    cells: [max_cells]Cell = undefined,
    cell_count: u16 = 0,
    capture_storage: [max_captures]Capture = undefined,
    capture_count: u16 = 0,
    callables: [max_callables]Closure = undefined,
    callable_count: u16 = 0,
    call_depth: usize = 0,
    top_callables: [max_functions]?CallableRef = @splat(null),
    this_value: ?Value = null,
    this_needs_box: bool = false,
    arguments_view: ?ArgumentsView = null,

    const ArgumentsView = struct {
        actual: []const Value,
        function: *const Declarations.Function,
        parameters: [max_args]usize,
    };
    const Cell = struct { value: Value, initialized: bool };
    const Capture = struct { name: [max_name]u8, len: usize, immutable: bool, script_var: bool, cell: u16 };
    const Closure = struct { function: *const Declarations.Function, begin: u16, end: u16, lexical_this: ?Value };

    const LoopFlow = enum { normal, breaking, continuing, returning };
    const Mark = Cursor;

    fn mark(self: *const Parser) Mark {
        return .{ .lexer = self.tokens, .token = self.tok };
    }

    fn rewind(self: *Parser, checkpoint: Mark) void {
        self.tokens = checkpoint.lexer;
        self.tok = checkpoint.token;
    }

    fn findBinding(self: *const Parser, name: []const u8) ?usize {
        if (self.function_scope == 0) return self.state.find(name);
        return self.state.findRange(name, self.locals_bottom, self.state.len) orelse
            self.state.findRange(name, 0, self.global_limit);
    }

    fn bindingCell(self: *const Parser, i: usize) Cell {
        const binding = &self.state.items[i];
        return if (binding.cell) |cell| self.cells[cell] else .{ .value = binding.value, .initialized = binding.initialized };
    }

    fn setBinding(self: *Parser, i: usize, value: Value) void {
        const binding = &self.state.items[i];
        if (binding.cell) |cell| {
            self.cells[cell] = .{ .value = value, .initialized = true };
        } else {
            binding.value = value;
            binding.initialized = true;
        }
    }

    fn disconnectCells(self: *Parser, bottom: usize) void {
        for (self.state.items[bottom..self.state.len]) |*binding| {
            if (binding.cell) |cell| {
                binding.value = self.cells[cell].value;
                binding.initialized = self.cells[cell].initialized;
                binding.cell = null;
            }
        }
    }

    fn lift(self: *Parser, i: usize) Error!u16 {
        const binding = &self.state.items[i];
        if (binding.cell) |cell| return cell;
        if (self.cell_count == max_cells) return error.CallableLimit;
        const index = self.cell_count;
        self.cells[index] = .{ .value = binding.value, .initialized = binding.initialized };
        self.cell_count += 1;
        binding.cell = index;
        return index;
    }

    fn closure(self: *Parser, func: *const Declarations.Function, top: bool) Error!CallableRef {
        const template_index = (@intFromPtr(func) - @intFromPtr(&self.declarations.functions)) / @sizeOf(Declarations.Function);
        if (top) {
            if (self.top_callables[template_index]) |resident| return resident;
        }
        if (self.callable_count == max_callables) return error.CallableLimit;
        const first = self.capture_count;
        if (!top) {
            const floor = if (self.function_scope == 0) self.global_limit else self.locals_bottom;
            for (floor..self.state.len) |i| {
                if (self.capture_count == max_captures) return error.CallableLimit;
                const cell = try self.lift(i);
                const binding = &self.state.items[i];
                self.capture_storage[self.capture_count] = .{
                    .name = binding.name,
                    .len = binding.len,
                    .immutable = binding.immutable,
                    .script_var = binding.script_var,
                    .cell = cell,
                };
                self.capture_count += 1;
            }
        }
        const index = self.callable_count;
        const lexical_this = if (func.arrow) try self.materializeThis() else null;
        self.callables[index] = .{ .function = func, .begin = first, .end = self.capture_count, .lexical_this = lexical_this };
        self.callable_count += 1;
        const ref: CallableRef = .{ .index = index, .epoch = self.state.callable_epoch };
        if (top) self.top_callables[template_index] = ref;
        return ref;
    }

    fn materializeThis(self: *Parser) Error!?Value {
        if (self.this_needs_box) {
            // A sloppy call boxes a primitive anew per invocation. Defer
            // allocation when this is never read, preserving callback capacity.
            const primitive = self.this_value.?;
            const ref = try self.state.objects.createBox(primitive);
            self.this_value = .{ .object = ref };
            self.this_needs_box = false;
        }
        return self.this_value;
    }

    fn getClosure(self: *const Parser, ref: CallableRef) Error!Closure {
        if (ref.epoch != self.state.callable_epoch or ref.index >= self.callable_count) return error.ExpiredCallable;
        return self.callables[ref.index];
    }

    fn charge(self: *Parser, active: bool) Error!void {
        if (!active) return;
        if (self.budget == 0) return error.WorkLimit;
        self.budget -= 1;
    }

    fn start(self: *Parser) Error!void {
        self.tok = try self.tokens.next();
    }
    fn advance(self: *Parser) Error!Token {
        const old = self.tok;
        self.tok = try self.tokens.next();
        return old;
    }
    fn eat(self: *Parser, k: Kind) Error!bool {
        if (self.tok.kind != k) return false;
        _ = try self.advance();
        return true;
    }
    fn need(self: *Parser, k: Kind) Error!Token {
        if (self.tok.kind != k) return error.InvalidSyntax;
        return self.advance();
    }
    fn enter(self: *Parser) Error!void {
        if (self.depth == max_depth) return error.DepthLimit;
        self.depth += 1;
    }
    fn program(self: *Parser, active: bool) Error!Value {
        var result: Value = .undefined;
        while (self.tok.kind != .eof) result = try self.statement(active);
        return result;
    }
    fn statement(self: *Parser, active: bool) Error!Value {
        try self.charge(active);
        try self.enter();
        defer self.depth -= 1;
        switch (self.tok.kind) {
            .debugger => {
                _ = try self.advance();
                try self.terminator();
                return .undefined; // No attached debugger in this VM.
            },
            .semicolon => {
                _ = try self.advance();
                return .undefined;
            },
            .lbrace => return self.blockStatement(active, null),
            .@"if" => {
                _ = try self.advance();
                _ = try self.need(.lparen);
                const decision = try self.expression(1, active);
                _ = try self.need(.rparen);
                const selected = active and decision.truthy();
                const yes = try self.singleStatement(selected);
                if (try self.eat(.@"else")) {
                    const no = try self.singleStatement(active and !selected);
                    return if (selected) yes else no;
                }
                return yes;
            },
            .@"for", .@"while", .do => return self.loopStatement(active),
            .@"switch" => return self.switchStatement(active),
            .@"try" => return self.tryStatement(active),
            .throw => {
                _ = try self.advance();
                if (self.tok.newline_before) return error.InvalidSyntax;
                const value = try self.expression(1, active);
                try self.terminator();
                if (active) {
                    self.thrown = value;
                    return error.ScriptThrow;
                }
                return .undefined;
            },
            .@"catch", .finally => return error.InvalidSyntax,
            .function => return self.functionDeclaration(),
            .@"return" => {
                _ = try self.advance();
                if (self.function_scope == 0) return error.InvalidSyntax;
                const value: Value = if (self.tok.newline_before or self.tok.kind == .semicolon or self.tok.kind == .rbrace or self.tok.kind == .eof)
                    .undefined
                else
                    try self.expression(1, active);
                try self.terminator();
                if (active) {
                    self.return_value = value;
                    self.loop_flow = .returning;
                }
                return .undefined;
            },
            .@"break", .@"continue" => {
                const control = (try self.advance()).kind;
                if ((if (control == .@"break") self.break_depth else self.loop_depth) == 0) return error.InvalidSyntax;
                if (self.tok.kind == .name and !self.tok.newline_before) return error.UnsupportedSyntax;
                try self.terminator();
                if (active) self.loop_flow = if (control == .@"break") .breaking else .continuing;
                return .undefined;
            },
            .@"var", .let, .@"const" => {
                try self.declare(active);
                try self.terminator();
                return .undefined;
            },
            else => {},
        }
        const result = try self.expression(1, active);
        try self.terminator();
        return result;
    }

    fn blockStatement(self: *Parser, active: bool, restore_strict: ?bool) Error!Value {
        const opening = try self.advance();
        const old_scope = self.scope;
        const len = self.state.len;
        self.scope = (@intFromPtr(opening.bytes.ptr) - @intFromPtr(self.tokens.source.ptr)) + 1;
        if (self.validating) self.declarations.parents[self.scope] = @intCast(old_scope);
        defer {
            self.state.len = len;
            self.scope = old_scope;
        }
        if (active) try self.declarations.predeclare(self.scope, self.state);
        var result: Value = .undefined;
        while (self.tok.kind != .rbrace and self.tok.kind != .eof) {
            const running = active and self.loop_flow == .normal;
            const value = try self.statement(running);
            if (running and self.loop_flow == .normal) result = value;
        }
        if (restore_strict) |mode| self.tokens.strict = mode;
        _ = try self.need(.rbrace);
        return result;
    }

    fn tokenOffset(self: *const Parser) usize {
        return @intFromPtr(self.tok.bytes.ptr) - @intFromPtr(self.tokens.source.ptr);
    }

    fn requireBlock(self: *Parser) Error!Cursor {
        if (self.tok.kind != .lbrace) return error.InvalidSyntax;
        return self.mark();
    }

    const Completion = struct {
        value: Value = .undefined,
        flow: LoopFlow = .normal,
        returned: Value = .undefined,
        thrown: ?Value = null,
    };

    fn executeTryPart(self: *Parser, cursor: Cursor) Error!Completion {
        self.rewind(cursor);
        self.loop_flow = .normal;
        self.return_value = .undefined;
        const value = self.statement(true) catch |err| switch (err) {
            error.ScriptThrow => return .{ .thrown = self.thrown },
            else => return err,
        };
        return .{ .value = value, .flow = self.loop_flow, .returned = self.return_value };
    }

    fn executeCatch(self: *Parser, handler: Declarations.Handler, thrown: Value) Error!Completion {
        const len = self.state.len;
        defer self.state.len = len;
        if (handler.binding) |name| {
            try self.state.predeclare(name, false);
            self.state.items[len].value = thrown;
            self.state.items[len].initialized = true;
        }
        return self.executeTryPart(handler.block);
    }

    fn tryStatement(self: *Parser, active: bool) Error!Value {
        const offset = self.tokenOffset();
        if (self.validating) {
            if (self.declarations.try_count == max_try_statements) return error.TryLimit;
            const entry = self.declarations.try_count;
            self.declarations.try_count += 1;
            _ = try self.advance();
            var item: Declarations.TryStatement = .{ .offset = offset, .body = try self.requireBlock() };
            _ = try self.statement(false);
            if (try self.eat(.@"catch")) {
                var binding: ?[]const u8 = null;
                if (try self.eat(.lparen)) {
                    if (self.tok.kind == .lbrace) return error.UnsupportedSyntax;
                    const name = (try self.need(.name)).bytes;
                    if (self.tokens.strict and strictFunctionNameForbidden(name)) return error.InvalidSyntax;
                    binding = name;
                    _ = try self.need(.rparen);
                }
                const block = try self.requireBlock();
                const scope = self.tokenOffset() + 1;
                item.handler = .{ .block = block, .binding = binding };
                const initial = self.declarations.len;
                _ = try self.statement(false);
                if (binding) |name| {
                    for (self.declarations.entries[initial..self.declarations.len]) |declaration| {
                        if (declaration.scope == scope and !declaration.script_var and std.mem.eql(u8, declaration.name, name))
                            return error.DuplicateBinding;
                    }
                }
            }
            if (try self.eat(.finally)) {
                item.finalizer = try self.requireBlock();
                _ = try self.statement(false);
            }
            if (item.handler == null and item.finalizer == null) return error.InvalidSyntax;
            item.after = self.mark();
            self.declarations.tries[entry] = item;
            return .undefined;
        }

        // A throw can interrupt a block midway through an expression. Its
        // preflight cursors locate the continuation without re-running code.
        const plan = for (self.declarations.tries[0..self.declarations.try_count]) |*item| {
            if (item.offset == offset) break item;
        } else unreachable;
        defer self.rewind(plan.after);
        if (!active) return .undefined;
        var pending = try self.executeTryPart(plan.body);
        if (pending.thrown) |value| {
            if (plan.handler) |handler| pending = try self.executeCatch(handler, value);
        }
        if (plan.finalizer) |finalizer| {
            const completion = try self.executeTryPart(finalizer);
            if (completion.thrown != null or completion.flow != .normal) pending = completion;
        }
        if (pending.thrown) |value| {
            self.thrown = value;
            return error.ScriptThrow;
        }
        self.return_value = pending.returned;
        self.loop_flow = pending.flow;
        return pending.value;
    }

    fn functionBody(self: *Parser, active: bool, restore_strict: bool) Error!Value {
        try self.charge(active);
        try self.enter();
        defer self.depth -= 1;
        return self.blockStatement(active, restore_strict);
    }

    fn singleStatement(self: *Parser, active: bool) Error!Value {
        if (self.tok.kind == .let or self.tok.kind == .@"const") return error.InvalidSyntax;
        if (self.tok.kind == .function) return error.UnsupportedSyntax;
        return self.statement(active);
    }

    fn declare(self: *Parser, active: bool) Error!void {
        switch (self.tok.kind) {
            .@"var" => {
                _ = try self.advance();
                while (true) {
                    const name = (try self.need(.name)).bytes;
                    if (self.validating) {
                        if (self.function_scope == 0) {
                            if (self.findBinding(name)) |i| {
                                if (!self.state.items[i].script_var) return error.DuplicateBinding;
                            }
                        }
                        try self.declarations.record(self.scope, self.function_scope, name, false, true);
                    }
                    if (try self.eat(.assign)) {
                        const value = try self.expression(1, active);
                        if (active) {
                            const index = self.findBinding(name) orelse unreachable;
                            std.debug.assert(self.bindingCell(index).initialized);
                            self.setBinding(index, value);
                        }
                    }
                    if (!try self.eat(.comma)) break;
                }
                return;
            },
            .let, .@"const" => {
                const immutable = (try self.advance()).kind == .@"const";
                while (true) {
                    const name = (try self.need(.name)).bytes;
                    if (self.validating) {
                        if (self.scope == 0 and self.findBinding(name) != null) return error.DuplicateBinding;
                        try self.declarations.record(self.scope, self.function_scope, name, immutable, false);
                    }
                    const initialized = try self.eat(.assign);
                    if (!initialized and immutable) return error.InvalidSyntax;
                    const value = if (initialized) try self.expression(1, active) else .undefined;
                    if (active) self.setBinding(self.findBinding(name) orelse unreachable, value);
                    if (!try self.eat(.comma)) break;
                }
                return;
            },
            else => unreachable,
        }
    }

    fn cycleCondition(self: *Parser, active: bool, empty: bool) Error!bool {
        if (empty and self.tok.kind == .semicolon) return active;
        const value = try self.expression(1, active);
        return active and value.truthy();
    }

    fn loopStatement(self: *Parser, active: bool) Error!Value {
        const opening = try self.advance();
        self.loop_depth += 1;
        self.break_depth += 1;
        defer {
            self.loop_depth -= 1;
            self.break_depth -= 1;
        }
        var result: Value = .undefined;
        switch (opening.kind) {
            .@"while" => {
                _ = try self.need(.lparen);
                const before_condition = self.mark();
                while (true) {
                    const run_body = try self.cycleCondition(active, false);
                    _ = try self.need(.rparen);
                    const body = try self.singleStatement(run_body);
                    if (!run_body) return result;
                    result = body;
                    const flow = self.loop_flow;
                    if (flow == .returning) return result;
                    self.loop_flow = .normal;
                    if (flow == .breaking) return result;
                    self.rewind(before_condition);
                }
            },
            .do => {
                const before_body = self.mark();
                while (true) {
                    const body = try self.singleStatement(active);
                    const returning = active and self.loop_flow == .returning;
                    const break_loop = active and (self.loop_flow == .breaking or returning);
                    if (active) {
                        result = body;
                        if (!returning) self.loop_flow = .normal;
                    }
                    _ = try self.need(.@"while");
                    _ = try self.need(.lparen);
                    const again = try self.cycleCondition(active and !break_loop, false);
                    _ = try self.need(.rparen);
                    _ = try self.eat(.semicolon); // This statement allows insertion after the closing parenthesis.
                    if (!again) return result;
                    self.rewind(before_body);
                }
            },
            .@"for" => {
                _ = try self.need(.lparen);
                const outer = self.scope;
                const binding_count = self.state.len;
                const lexical = self.tok.kind == .let or self.tok.kind == .@"const";
                if (lexical) {
                    self.scope = (@intFromPtr(opening.bytes.ptr) - @intFromPtr(self.tokens.source.ptr)) + 1;
                    if (self.validating) self.declarations.parents[self.scope] = @intCast(outer);
                    if (active) try self.declarations.predeclare(self.scope, self.state);
                }
                defer if (lexical) {
                    self.scope = outer;
                    self.state.len = binding_count;
                };
                if (lexical or self.tok.kind == .@"var") {
                    try self.declare(active);
                } else if (self.tok.kind != .semicolon) {
                    _ = try self.expression(1, active);
                }
                _ = try self.need(.semicolon);
                const before_condition = self.mark();
                var run_body = try self.cycleCondition(active, true);
                _ = try self.need(.semicolon);
                const before_update = self.mark();
                if (self.tok.kind != .rparen) _ = try self.expression(1, false);
                _ = try self.need(.rparen);
                const before_body = self.mark();
                while (true) {
                    const body = try self.singleStatement(run_body);
                    if (!run_body) return result;
                    result = body;
                    const flow = self.loop_flow;
                    if (flow == .returning) return result;
                    self.loop_flow = .normal;
                    if (flow == .breaking) return result;
                    // Even an empty-body, empty-condition loop consumes fuel.
                    if (lexical) self.disconnectCells(binding_count);
                    self.rewind(before_update);
                    if (self.tok.kind != .rparen) _ = try self.expression(1, true);
                    self.rewind(before_condition);
                    run_body = try self.cycleCondition(true, true);
                    self.rewind(before_body);
                }
            },
            else => unreachable,
        }
    }

    fn strictFunctionNameForbidden(name: []const u8) bool {
        return std.mem.eql(u8, name, "eval") or std.mem.eql(u8, name, "arguments");
    }

    fn functionDeclaration(self: *Parser) Error!Value {
        if (self.scope != self.function_scope) return error.UnsupportedSyntax; // No block-level declaration profile.
        const offset = self.tokenOffset();
        _ = try self.need(.function);
        const name = (try self.need(.name)).bytes;
        if (self.tokens.strict and strictFunctionNameForbidden(name)) return error.InvalidSyntax;
        if (self.validating) {
            for (self.declarations.functions[0..self.declarations.function_count]) |func| {
                if (func.declaration and func.owner == self.function_scope and std.mem.eql(u8, func.name, name))
                    return error.UnsupportedSyntax;
            }
        }
        return self.functionSyntax(offset, name, true, false, false, false);
    }

    fn functionExpression(self: *Parser, token: Token, active: bool) Error!Value {
        const offset = @intFromPtr(token.bytes.ptr) - @intFromPtr(self.tokens.source.ptr);
        const name = if (self.tok.kind == .name) (try self.advance()).bytes else "";
        return self.functionSyntax(offset, name, false, false, false, active);
    }

    fn functionSyntax(self: *Parser, offset: usize, name: []const u8, declaration: bool, arrow: bool, bare: bool, active: bool) Error!Value {
        if (!self.validating) {
            const func = self.declarations.templateAt(offset) orelse return error.InvalidSyntax;
            self.rewind(func.after);
            return if (active) .{ .callable = try self.closure(func, false) } else .undefined;
        }
        if (self.declarations.function_count == max_functions) return error.CallableLimit;
        const template_index = self.declarations.function_count;
        self.declarations.function_count += 1;
        // Queries from recursive syntax validation only see initialized entries.
        self.declarations.functions[template_index] = .{ .name = name, .offset = offset, .declaration = declaration, .owner = self.function_scope, .scope = 0, .body = undefined };
        if (!bare) _ = try self.need(.lparen);
        var func: Declarations.Function = .{ .name = name, .offset = offset, .declaration = declaration, .owner = self.function_scope, .arrow = arrow, .scope = 0, .body = undefined };
        var has_default = false;
        var duplicate = false;
        if (bare) {
            const param = (try self.need(.name)).bytes;
            func.params[0] = .{ .name = param };
            func.param_count = 1;
            func.formal_length = 1;
        } else if (self.tok.kind != .rparen) {
            while (true) {
                if (func.param_count == max_args) return error.ArgumentLimit;
                const param = (try self.need(.name)).bytes;
                if (self.tokens.strict and strictFunctionNameForbidden(param)) return error.InvalidSyntax;
                for (func.params[0..func.param_count]) |prior| {
                    if (std.mem.eql(u8, param, prior.name)) duplicate = true;
                }
                var initializer: ?Cursor = null;
                if (try self.eat(.assign)) {
                    has_default = true;
                    initializer = self.mark();
                    _ = try self.expression(1, false);
                }
                if (!has_default) func.formal_length += 1;
                func.params[func.param_count] = .{ .name = param, .initializer = initializer };
                func.param_count += 1;
                if (!try self.eat(.comma)) break;
                if (self.tok.kind == .rparen) break;
            }
        }
        if (!bare) _ = try self.need(.rparen);
        if (arrow) {
            if (self.tok.newline_before) return error.InvalidSyntax;
            _ = try self.need(.arrow);
        }
        if (!arrow and self.tok.kind != .lbrace) return error.InvalidSyntax;
        func.body = self.mark();
        func.concise = self.tok.kind != .lbrace;
        func.scope = self.tokenOffset() + 1;
        const outer_strict = self.tokens.strict;
        const own_strict = if (func.concise) false else try strictDirective(self.tokens.source[func.scope..]);
        func.strict = outer_strict or own_strict;
        func.has_default = has_default;
        if (has_default and own_strict) return error.InvalidSyntax;
        if (duplicate and (func.strict or has_default or arrow)) return error.InvalidSyntax;
        if (func.strict) {
            if (strictFunctionNameForbidden(name)) return error.InvalidSyntax;
            for (func.params[0..func.param_count]) |param| {
                if (strictFunctionNameForbidden(param.name)) return error.InvalidSyntax;
            }
        }
        const prior_scope = self.function_scope;
        const prior_loop = self.loop_depth;
        const prior_break = self.break_depth;
        self.function_scope = func.scope;
        self.loop_depth = 0;
        self.break_depth = 0;
        defer {
            self.function_scope = prior_scope;
            self.loop_depth = prior_loop;
            self.break_depth = prior_break;
        }
        self.tokens.strict = func.strict;
        if (func.concise) {
            _ = try self.expression(1, false);
            self.tokens.strict = outer_strict;
        } else _ = try self.functionBody(false, outer_strict);
        func.after = self.mark();
        self.declarations.functions[template_index] = func;
        return .undefined;
    }

    fn callFunction(self: *Parser, ref: CallableRef, args: []const Value, receiver: Value) Error!Value {
        if (ref.errorClass()) |class| {
            try self.charge(true);
            return self.makeError(class, args);
        }
        if (ref.methodAs(ObjectIntrinsic, CallableRef.object_native_base)) |native| {
            try self.charge(true);
            return self.objectIntrinsic(native, receiver, args);
        }
        if (ref.methodAs(ArrayMember, CallableRef.array_native_base)) |native| {
            try self.charge(true);
            return self.arrayMember(try self.arrayReceiver(receiver), native, args);
        }
        const captured = try self.getClosure(ref);
        const func = captured.function;
        try self.charge(true);
        if (self.call_depth >= max_call_depth) return error.DepthLimit;
        self.call_depth += 1;
        const old_depth = self.depth;
        self.depth = 0;
        defer {
            self.call_depth -= 1;
            self.depth = old_depth;
        }
        const source_location = self.mark();
        const old_len = self.state.len;
        const old_locals = self.locals_bottom;
        const old_scope = self.scope;
        const old_func_scope = self.function_scope;
        const old_break = self.break_depth;
        const old_loop = self.loop_depth;
        const old_flow = self.loop_flow;
        const old_return = self.return_value;
        const old_this = self.this_value;
        const old_this_needs_box = self.this_needs_box;
        const old_arguments = self.arguments_view;
        defer {
            self.rewind(source_location);
            self.state.len = old_len;
            self.locals_bottom = old_locals;
            self.scope = old_scope;
            self.function_scope = old_func_scope;
            self.break_depth = old_break;
            self.loop_depth = old_loop;
            self.loop_flow = old_flow;
            self.return_value = old_return;
            self.this_value = old_this;
            self.this_needs_box = old_this_needs_box;
            self.arguments_view = old_arguments;
        }
        self.locals_bottom = old_len;
        self.scope = 0;
        self.function_scope = func.scope;
        self.break_depth = 0;
        self.loop_depth = 0;
        self.loop_flow = .normal;
        self.return_value = .undefined;
        self.this_needs_box = !func.arrow and !func.strict and switch (receiver) {
            .boolean, .number, .string => true,
            else => false,
        };
        self.this_value = if (func.arrow)
            captured.lexical_this
        else if (func.strict or receiver == .object or receiver == .callable or self.this_needs_box)
            receiver
        else
            null;
        for (self.capture_storage[captured.begin..captured.end]) |alias| {
            if (self.state.len == max_bindings) return error.BindingLimit;
            self.state.items[self.state.len] = .{
                .name = alias.name,
                .len = alias.len,
                .value = .undefined,
                .immutable = alias.immutable,
                .script_var = alias.script_var,
                .cell = alias.cell,
            };
            self.state.len += 1;
        }
        if (!func.declaration and func.name.len != 0) {
            try self.state.predeclare(func.name, true);
            self.setBinding(self.state.len - 1, .{ .callable = ref });
        }
        const params_bottom = self.state.len;
        // All parameters exist but are uninitialized while defaults are
        // evaluated left-to-right. Function-body locals do not exist yet.
        var parameter_bindings: [max_args]usize = undefined;
        for (func.params[0..func.param_count], 0..) |param, i| {
            if (self.state.findRange(param.name, params_bottom, self.state.len)) |prior| {
                // Repeated names are allowed only in simple sloppy lists.
                parameter_bindings[i] = prior;
            } else {
                try self.state.predeclare(param.name, false);
                parameter_bindings[i] = self.state.len - 1;
            }
        }
        self.arguments_view = if (func.arrow) null else .{ .actual = args, .function = func, .parameters = parameter_bindings };
        for (func.params[0..func.param_count], 0..) |param, i| {
            var value: Value = if (i < args.len) args[i] else .undefined;
            if (value == .undefined) {
                if (param.initializer) |initializer| {
                    self.rewind(initializer);
                    value = try self.expression(1, true);
                }
            }
            self.setBinding(parameter_bindings[i], value);
        }
        try self.declarations.predeclareFunctionVars(self.state, func.scope, params_bottom);
        // Bind all bodies first so sibling declarations capture the same cells
        // for forward and mutually recursive references.
        for (self.declarations.functions[0..self.declarations.function_count]) |*nested| {
            if (!nested.declaration or nested.owner != func.scope) continue;
            if (self.state.findRange(nested.name, params_bottom, self.state.len) == null) {
                try self.state.predeclare(nested.name, false);
                self.setBinding(self.state.len - 1, .undefined);
            }
        }
        for (self.declarations.functions[0..self.declarations.function_count]) |*nested| {
            if (!nested.declaration or nested.owner != func.scope) continue;
            const slot = self.state.findRange(nested.name, params_bottom, self.state.len).?;
            const callable = try self.closure(nested, false);
            self.setBinding(slot, .{ .callable = callable });
        }
        self.rewind(func.body);
        self.tokens.strict = func.strict;
        if (func.concise) return self.expression(1, true);
        _ = try self.functionBody(true, func.body.lexer.strict);
        return self.return_value;
    }

    fn caseBoundary(kind: Kind) bool {
        return kind == .case or kind == .default or kind == .rbrace or kind == .eof;
    }

    fn switchStatement(self: *Parser, active: bool) Error!Value {
        _ = try self.need(.@"switch");
        _ = try self.need(.lparen);
        const discriminant = try self.expression(1, active);
        _ = try self.need(.rparen);
        const opening = try self.need(.lbrace);

        self.break_depth += 1;
        const outer = self.scope;
        const old_len = self.state.len;
        self.scope = (@intFromPtr(opening.bytes.ptr) - @intFromPtr(self.tokens.source.ptr)) + 1;
        if (self.validating) self.declarations.parents[self.scope] = @intCast(outer);
        defer {
            self.state.len = old_len;
            self.scope = outer;
            self.break_depth -= 1;
        }
        // The discriminant is evaluated in the outer environment. The
        // selectors and all bodies share the newly instantiated case block.
        if (active) try self.declarations.predeclare(self.scope, self.state);

        var match: ?Mark = null;
        var fallback: ?Mark = null;
        // Find the first matching case before executing any statements.
        // Selectors after a default are still tested if there was no prior
        // match. Selectors after a match have no runtime effects.
        while (self.tok.kind != .rbrace) {
            const clause = (try self.advance()).kind;
            switch (clause) {
                .case => {
                    const evaluate = active and match == null;
                    try self.charge(evaluate);
                    const term = try self.expression(1, evaluate);
                    _ = try self.need(.colon);
                    if (evaluate and (try self.bin(.eq, discriminant, term)).boolean) match = self.mark();
                },
                .default => {
                    if (fallback != null) return error.InvalidSyntax;
                    _ = try self.need(.colon);
                    fallback = self.mark();
                },
                else => return error.InvalidSyntax,
            }
            while (!caseBoundary(self.tok.kind)) _ = try self.statement(false);
        }
        _ = try self.need(.rbrace);
        if (!active) return .undefined;
        self.rewind(match orelse fallback orelse return .undefined);
        var result: Value = .undefined;
        while (self.tok.kind != .rbrace) {
            if (try self.eat(.case)) {
                _ = try self.expression(1, false);
                _ = try self.need(.colon);
            } else if (try self.eat(.default)) {
                _ = try self.need(.colon);
            } else {
                const running = self.loop_flow == .normal;
                const value = try self.statement(running);
                if (running and self.loop_flow == .normal) result = value;
            }
        }
        _ = try self.need(.rbrace);
        if (self.loop_flow == .breaking) self.loop_flow = .normal;
        return result;
    }

    fn terminator(self: *Parser) Error!void {
        if (try self.eat(.semicolon)) return;
        if (self.tok.kind == .eof or self.tok.kind == .rbrace or self.tok.newline_before) return;
        return error.InvalidSyntax;
    }
    fn precedence(k: Kind) u8 {
        return switch (k) {
            .or_or, .nullish => 1,
            .and_and => 2,
            .bit_or => 3,
            .bit_xor => 4,
            .bit_and => 5,
            .eq, .neq, .loose_eq, .loose_neq => 6,
            .less, .greater, .le, .ge, .in, .instanceof => 7,
            .shl, .shr, .ushr => 8,
            .plus, .minus => 9,
            .mul, .div, .rem => 10,
            .power => 11,
            else => 0,
        };
    }
    const AssignTarget = struct { groups: usize, kind: Kind, members: usize };

    fn assignmentTarget(self: *const Parser) Error!?AssignTarget {
        var lexer = self.tokens;
        var token = self.tok;
        var groups: usize = 0;
        while (token.kind == .lparen) : (groups += 1) {
            if (groups >= max_depth) return error.DepthLimit;
            token = try lexer.next();
        }
        if (token.kind != .name) return null;
        token = try lexer.next();
        const members = try scanMembers(&lexer, &token);
        for (0..groups) |_| {
            if (token.kind != .rparen) return null;
            token = try lexer.next();
        }
        if (token.kind != .assign and token.kind != .and_assign and token.kind != .or_assign and
            token.kind != .nullish_assign and compoundOperation(token.kind) == null) return null;
        return .{ .groups = groups, .kind = token.kind, .members = members };
    }

    fn scanMembers(lexer: *Lexer, token: *Token) Error!usize {
        var members: usize = 0;
        while (token.kind == .dot or token.kind == .lbracket) {
            members += 1;
            if (members > max_depth) return error.DepthLimit;
            if (token.kind == .dot) {
                token.* = try lexer.next();
                if (!identifierName(token.*)) return error.InvalidSyntax;
                token.* = try lexer.next();
            } else {
                var nesting: usize = 1;
                while (nesting != 0) {
                    token.* = try lexer.next();
                    switch (token.kind) {
                        .lbracket => {
                            nesting += 1;
                            if (nesting > max_depth) return error.DepthLimit;
                        },
                        .rbracket => nesting -= 1,
                        .eof => return error.InvalidSyntax,
                        else => {},
                    }
                }
                token.* = try lexer.next();
            }
        }
        return members;
    }

    fn compoundOperation(kind: Kind) ?Kind {
        return switch (kind) {
            .add_assign => .plus,
            .sub_assign => .minus,
            .mul_assign => .mul,
            .div_assign => .div,
            .rem_assign => .rem,
            .pow_assign => .power,
            .bit_and_assign => .bit_and,
            .bit_or_assign => .bit_or,
            .xor_assign => .bit_xor,
            .shl_assign => .shl,
            .shr_assign => .shr,
            .ushr_assign => .ushr,
            else => null,
        };
    }

    fn assignment(self: *Parser, target: AssignTarget, active: bool) Error!Value {
        if (target.groups + self.depth > max_depth) return error.DepthLimit;
        self.depth += target.groups;
        defer self.depth -= target.groups;
        if (target.kind != .assign) try self.charge(active);
        for (0..target.groups) |_| _ = try self.need(.lparen);
        const name = (try self.need(.name)).bytes;
        if (target.members == 0 and self.tokens.strict and strictFunctionNameForbidden(name)) return error.InvalidSyntax;
        const binding_idx = if (active) self.findBinding(name) else null;
        var property: ?Property = null;
        if (target.members != 0) {
            const base = if (active) try self.bindingValue(binding_idx) else .undefined;
            property = try self.memberReference(base, target.members, active);
        }
        for (0..target.groups) |_| _ = try self.need(.rparen);
        _ = try self.need(target.kind);
        if (active and binding_idx == null and self.declarations.findFunction(name) != null)
            return error.UnsupportedSyntax;
        // Compound/logical forms perform GetValue before evaluating the RHS.
        const left = if (active and target.kind != .assign) blk: {
            if (property) |p| break :blk try self.propertyGet(p);
            break :blk try self.bindingValue(binding_idx);
        } else .undefined;
        const exec_rhs = active and switch (target.kind) {
            .and_assign => left.truthy(),
            .or_assign => !left.truthy(),
            .nullish_assign => left == .null or left == .undefined,
            else => true,
        };
        const right = try self.expression(1, exec_rhs);
        if (!active) return .undefined;
        if (!exec_rhs) return left;
        const value = if (compoundOperation(target.kind)) |op| try self.bin(op, left, right) else right;
        if (property) |p| {
            try self.propertySet(p, value);
        } else {
            const i = binding_idx orelse return error.MissingBinding;
            if (!self.bindingCell(i).initialized) return error.MissingBinding;
            if (self.state.items[i].immutable) return error.ImmutableBinding;
            self.setBinding(i, value);
        }
        return value;
    }

    fn arrowHead(self: *const Parser) Error!?bool {
        var look = self.tokens;
        if (self.tok.kind == .name) {
            const after = try look.next();
            return if (after.kind == .arrow) true else null;
        }
        if (self.tok.kind != .lparen) return null;
        var nest: usize = 1;
        while (nest > 0) {
            switch ((try look.next()).kind) {
                .lparen => {
                    nest += 1;
                    if (nest > max_depth) return error.DepthLimit;
                },
                .rparen => nest -= 1,
                .eof => return null,
                else => {},
            }
        }
        return if ((try look.next()).kind == .arrow) false else null;
    }

    const MixedShortCircuit = enum { none, logical, nullish };

    fn expression(self: *Parser, min: u8, active: bool) Error!Value {
        var short_circuit: MixedShortCircuit = .none;
        return self.expressionChain(min, active, &short_circuit);
    }

    fn expressionChain(self: *Parser, min: u8, active: bool, short_circuit: *MixedShortCircuit) Error!Value {
        try self.enter();
        defer self.depth -= 1;
        if (min == 1) {
            if (try self.arrowHead()) |bare| return self.functionSyntax(self.tokenOffset(), "", false, true, bare, active);
            if (try self.assignmentTarget()) |target| return self.assignment(target, active);
        }
        // An unparenthesized unary expression cannot be the immediate
        // left operand of exponentiation. Parentheses start their own parse.
        const unary_lhs = switch (self.tok.kind) {
            .plus, .minus, .bang, .bit_not, .typeof, .void, .delete => true,
            else => false,
        };
        var result = try self.prefix(active);
        if (unary_lhs and self.tok.kind == .power) return error.InvalidSyntax;
        while (precedence(self.tok.kind) >= min) {
            try self.charge(active);
            const op = (try self.advance()).kind;
            if (op == .instanceof) {
                result = try self.intrinsicInstanceOf(result, active);
                continue;
            }
            const current: MixedShortCircuit = switch (op) {
                .and_and, .or_or => .logical,
                .nullish => .nullish,
                else => .none,
            };
            if (current != .none) {
                if (short_circuit.* != .none and short_circuit.* != current) return error.InvalidSyntax;
                short_circuit.* = current;
            }
            const eval_right = active and switch (op) {
                .and_and => result.truthy(),
                .or_or => !result.truthy(),
                .nullish => result == .null or result == .undefined,
                else => true,
            };
            const right = try self.expressionChain(precedence(op) + @as(u8, if (op == .power) 0 else 1), eval_right, short_circuit);
            if (!active) continue;
            if (current != .none) {
                if (eval_right) result = right;
            } else result = try self.bin(op, result, right);
        }
        if (min == 1 and try self.eat(.question)) {
            const selected = active and result.truthy();
            const yes = try self.expression(1, selected);
            _ = try self.need(.colon);
            const no = try self.expression(1, active and !selected);
            return if (selected) yes else no;
        }
        return result;
    }

    // The special typeof rule applies to an unresolvable Reference, not to any
    // error thrown while evaluating its operand. Grouping preserves a Reference.
    // A read of an existing uninitialized binding still fails in reference().
    const SpecialTypeof = struct { depth: usize, is_function: bool };

    fn typeofUnresolvedDepth(self: *Parser, active: bool) Error!?SpecialTypeof {
        if (!active) return null;
        var tokens = self.tokens;
        var tok = self.tok;
        var groups: usize = 0;
        while (tok.kind == .lparen) : (groups += 1) tok = try tokens.next();
        if (tok.kind != .name or self.findBinding(tok.bytes) != null or numberConstant(tok.bytes) != null) return null;
        const root = tok.bytes;
        var is_function = self.declarations.findFunction(tok.bytes) != null;
        if (std.meta.stringToEnum(heap.ErrorClass, tok.bytes)) |class|
            is_function = is_function or class != .Test262Error or self.hasTest262Errors();
        if (self.function_scope != 0 and std.mem.eql(u8, tok.bytes, "arguments"))
            return error.UnsupportedSyntax;
        tok = try tokens.next();
        if (boxedConstructor(root) != null and !is_function) {
            is_function = true;
            if (tok.kind == .dot) {
                const part = try tokens.next();
                const root_string = std.mem.eql(u8, root, "String");
                if (std.mem.eql(u8, part.bytes, "prototype")) {
                    tok = try tokens.next();
                    if (tok.kind != .dot) return null;
                    const method = try tokens.next();
                    if (std.meta.stringToEnum(BoxMethod, method.bytes) == null) {
                        if (root_string) {
                            const intrinsic = std.meta.stringToEnum(StringMember, method.bytes) orelse return null;
                            if (intrinsic == .length) return null;
                        } else if (!std.mem.eql(u8, root, "Number") or
                            std.meta.stringToEnum(number_decimal.Mode, method.bytes) == null) return null;
                    }
                } else if (!root_string or !(std.mem.eql(u8, part.bytes, "fromCharCode") or
                    std.mem.eql(u8, part.bytes, "fromCodePoint"))) return null;
                tok = try tokens.next();
            }
        }
        if ((std.mem.eql(u8, root, "Object") or std.mem.eql(u8, root, "Array")) and !is_function) {
            is_function = true;
            if (tok.kind == .dot) {
                tok = try tokens.next();
                if (!std.mem.eql(u8, root, "Array") or
                    (!std.mem.eql(u8, tok.bytes, "isArray") and !std.mem.eql(u8, tok.bytes, "of") and !std.mem.eql(u8, tok.bytes, "from"))) return null;
                tok = try tokens.next();
            }
        }
        if (tok.kind == .lparen or tok.kind == .dot or tok.kind == .lbracket or ((tok.kind == .inc or tok.kind == .dec) and !tok.newline_before)) return null;
        for (0..groups) |_| {
            if (tok.kind != .rparen) return null;
            tok = try tokens.next();
        }
        // Once a group has a member access it is no longer the bare
        // unresolvable Reference to which the typeof exception applies.
        if (tok.kind == .dot or tok.kind == .lbracket) return null;
        return .{ .depth = groups + 1, .is_function = is_function };
    }

    fn prefix(self: *Parser, active: bool) Error!Value {
        try self.charge(active);
        try self.enter();
        defer self.depth -= 1;
        const tok = try self.advance();
        return switch (tok.kind) {
            .null => .null,
            .undefined => .undefined,
            .true => self.valuePostfix(.{ .boolean = true }, active),
            .false => self.valuePostfix(.{ .boolean = false }, active),
            .radix_num => self.valuePostfix(.{ .number = parseRadix(tok.bytes) }, active),
            .bigint_literal => if (active) .{ .bigint = try self.literalBigInt(tok.bytes) } else .undefined,
            .legacy_octal => .{ .number = parseIntegerRadix(tok.bytes, 3) },
            .reserved => error.UnsupportedSyntax,
            .num => self.valuePostfix(.{ .number = std.fmt.parseFloat(f64, tok.bytes) catch return error.InvalidSyntax }, active),
            .function => self.valuePostfix(try self.functionExpression(tok, active), active),
            .this => if (active) self.valuePostfix((try self.materializeThis()) orelse return error.UnsupportedSyntax, true) else self.valuePostfix(.undefined, false),
            .new => self.valuePostfix(try self.constructor(active), active),
            .lbracket => self.valuePostfix(try self.arrayLiteral(active), active),
            .lbrace => self.valuePostfix(try self.objectLiteral(active), active),
            .text => self.valuePostfix(.{ .string = try decode(tok.bytes, self.tokens.strict) }, active),
            .name => blk: {
                if ((self.tok.kind == .inc or self.tok.kind == .dec) and !self.tok.newline_before) {
                    const op = (try self.advance()).kind;
                    break :blk self.update(tok.bytes, op, false, active);
                }
                break :blk self.reference(tok.bytes, active);
            },
            .inc, .dec => blk: {
                var groups: usize = 0;
                while (try self.eat(.lparen)) {
                    groups += 1;
                    if (groups + self.depth > max_depth) return error.DepthLimit;
                }
                const operand = try self.need(.name);
                if (self.tok.kind == .dot or self.tok.kind == .lparen) return error.UnsupportedSyntax;
                for (0..groups) |_| _ = try self.need(.rparen);
                if (self.tok.kind == .dot or self.tok.kind == .lparen) return error.UnsupportedSyntax;
                break :blk self.update(operand.bytes, tok.kind, true, active);
            },
            .lparen => blk: {
                const result = try self.expression(1, active);
                _ = try self.need(.rparen);
                break :blk self.valuePostfix(result, active);
            },
            .typeof => blk: {
                const unresolvable = try self.typeofUnresolvedDepth(active);
                // Read only inert identifier/group tokens on this path. Charge
                // normal fuel too, so undefined names do not bypass evaluation limits.
                if (unresolvable) |special| {
                    for (0..special.depth) |_| try self.charge(active);
                    _ = try self.prefix(false);
                    break :blk .{ .string = try String.init(if (special.is_function) "function" else "undefined") };
                }
                const v = try self.prefix(active);
                if (!active) break :blk .undefined;
                break :blk .{ .string = try String.init(switch (v) {
                    .undefined => "undefined",
                    .null => "object",
                    .boolean => "boolean",
                    .number => "number",
                    .string => "string",
                    .bigint => "bigint",
                    .object => "object",
                    .callable => "function",
                }) };
            },
            .delete => self.deletePrefix(active),
            .void => blk: {
                _ = try self.prefix(active);
                break :blk .undefined;
            },
            .bang, .bit_not, .minus, .plus => blk: {
                const v = try self.prefix(active);
                if (!active) break :blk .undefined;
                if (tok.kind == .bang) break :blk .{ .boolean = !v.truthy() };
                if (v == .bigint) {
                    const ref = v.bigint;
                    const store = &self.state.bigints;
                    break :blk switch (tok.kind) {
                        .plus => error.BigIntTypeError,
                        .minus => .{ .bigint = try store.flip(ref) },
                        .bit_not => .{ .bigint = try bigint_core.apply(store, .complement, try store.get(ref), bigint_core.one, &self.budget) },
                        else => unreachable,
                    };
                }
                if (v == .callable) return error.UnsupportedSyntax;
                const primitive = if (v == .object) try self.boxedCoercion(v, .number) else v;
                const n = toNumber(primitive);
                break :blk .{ .number = switch (tok.kind) {
                    .minus => -n,
                    .bit_not => @floatFromInt(~toInt32(n)),
                    else => n,
                } };
            },
            else => error.InvalidSyntax,
        };
    }
    fn deletePrefix(self: *Parser, active: bool) Error!Value {
        var look = self.tokens;
        var token = self.tok;
        var groups: usize = 0;
        while (token.kind == .lparen) : (groups += 1) {
            if (groups >= max_depth) return error.DepthLimit;
            token = try look.next();
        }
        if (token.kind == .name) {
            token = try look.next();
            const members = try scanMembers(&look, &token);
            var closed: usize = 0;
            while (closed < groups and token.kind == .rparen) : (closed += 1) token = try look.next();
            if (closed == groups and token.kind != .lparen and token.kind != .lbracket and token.kind != .dot and
                ((token.kind != .inc and token.kind != .dec) or token.newline_before))
            {
                if (groups + self.depth > max_depth) return error.DepthLimit;
                self.depth += groups;
                defer self.depth -= groups;
                for (0..groups) |_| _ = try self.need(.lparen);
                const name = (try self.need(.name)).bytes;
                if (members == 0 and self.tokens.strict) return error.InvalidSyntax;
                const base = if (active and members != 0) try self.bindingValue(self.findBinding(name)) else .undefined;
                const property = try self.memberReference(base, members, active);
                for (0..groups) |_| _ = try self.need(.rparen);
                if (!active) return .undefined;
                if (property) |p| {
                    const string_fixed = try self.boxedStringOwn(p.object, p.key);
                    const removed = if (string_fixed) false else try self.state.objects.delete(p.object, p.key);
                    if (!removed and self.tokens.strict) {
                        if (p.key.isLength() and (try self.state.objects.kind(p.object)) == .array)
                            return error.InvalidOperands; // preserve the older direct CLI contract
                        return self.raiseNative(.TypeError);
                    }
                    return .{ .boolean = removed };
                }
                if (numberConstant(name) != null) return .{ .boolean = false };
                return .{ .boolean = self.findBinding(name) == null and self.declarations.findFunction(name) == null };
            }
        }
        // Other references need a general Reference Record. Do not evaluate a
        // member read and then claim deletion succeeded by deleting a value.
        return error.UnsupportedSyntax;
    }

    fn update(self: *Parser, name: []const u8, op: Kind, prefix_form: bool, active: bool) Error!Value {
        if (self.tokens.strict and strictFunctionNameForbidden(name)) return error.InvalidSyntax;
        if (!active) return .undefined;
        const i = self.findBinding(name) orelse return error.MissingBinding;
        const before_value = try self.bindingValue(i);
        if (self.state.items[i].immutable) return error.ImmutableBinding;
        if (before_value == .bigint) {
            const store = &self.state.bigints;
            const result = try bigint_core.apply(store, if (op == .inc) .add else .sub, try store.get(before_value.bigint), bigint_core.one, &self.budget);
            const value: Value = .{ .bigint = result };
            self.setBinding(i, value);
            return if (prefix_form) value else before_value;
        }
        if (before_value == .callable) return error.UnsupportedSyntax;
        const numeric_source = if (before_value == .object) try self.boxedCoercion(before_value, .number) else before_value;
        const before = toNumber(numeric_source);
        const after = if (op == .inc) before + 1 else before - 1;
        self.setBinding(i, .{ .number = after });
        return .{ .number = if (prefix_form) after else before };
    }

    fn literalBigInt(self: *Parser, bytes: []const u8) Error!bigint_core.Ref {
        const digits = bytes[0 .. bytes.len - 1];
        if (digits.len >= 2 and digits[0] == '0') {
            if (radixBits(digits[1])) |bits|
                return bigint_core.parse(&self.state.bigints, @as(u8, 1) << bits, digits[2..], false, &self.budget);
        }
        return bigint_core.parse(&self.state.bigints, 10, digits, false, &self.budget);
    }

    fn stringBigInt(self: *Parser, input: []const u8) Error!?bigint_core.Ref {
        var digits = trimNumber(input);
        if (digits.len == 0) return try bigint_core.parse(&self.state.bigints, 10, "0", false, &self.budget);
        const signed = digits[0] == '-' or digits[0] == '+';
        const negative = digits[0] == '-';
        if (signed) digits = digits[1..];
        var base: u8 = 10;
        if (!signed and digits.len >= 2 and digits[0] == '0') {
            if (radixBits(digits[1])) |bits| {
                base = @as(u8, 1) << bits;
                digits = digits[2..];
            }
        }
        if (digits.len == 0) return null;
        for (digits) |c| if (digitForRadix(c, base) == null) return null;
        return try bigint_core.parse(&self.state.bigints, base, digits, negative, &self.budget);
    }

    const BoxConstructor = enum { Number, Boolean, String, Object };
    const BoxMethod = enum { valueOf, toString };
    const CoercionHint = enum { number, string };

    fn boxedConstructor(name: []const u8) ?BoxConstructor {
        return std.meta.stringToEnum(BoxConstructor, name);
    }

    fn intrinsicInstanceOf(self: *Parser, candidate: Value, active: bool) Error!Value {
        // Limited to the named intrinsics consumed by this parser. No claim
        // about user functions, prototype reassignment, Symbol.hasInstance,
        // or a general first-class callable object on the right.
        const known = try self.need(.name);
        const constructor_kind = boxedConstructor(known.bytes);
        const error_class = std.meta.stringToEnum(heap.ErrorClass, known.bytes);
        const array = std.mem.eql(u8, known.bytes, "Array");
        if (constructor_kind == null and error_class == null and !array) return error.UnsupportedSyntax;
        if (self.tok.kind == .dot or self.tok.kind == .lbracket or self.tok.kind == .lparen or
            self.tok.kind == .inc or self.tok.kind == .dec or precedence(self.tok.kind) > precedence(.instanceof))
            return error.UnsupportedSyntax;
        if (!active) return .undefined;
        if (self.findBinding(known.bytes) != null or self.declarations.findFunction(known.bytes) != null)
            return error.UnsupportedSyntax;
        if (error_class) |class| {
            if (class == .Test262Error and !self.hasTest262Errors()) return error.MissingBinding;
            if (candidate != .object) return .{ .boolean = false };
            const brand = try self.state.objects.errorClass(candidate.object) orelse return .{ .boolean = false };
            return .{ .boolean = brand == class or (class == .Error and brand != .Test262Error) };
        }
        if (array) {
            if (candidate != .object) return .{ .boolean = false };
            const root: Value = .{ .object = try self.prototypeRoot(.array) };
            return self.objectIntrinsic(.isPrototypeOf, root, &.{candidate});
        }
        const builtin_kind = constructor_kind orelse unreachable;
        if (candidate == .callable) return .{ .boolean = builtin_kind == .Object };
        if (candidate != .object) return .{ .boolean = false };
        if (builtin_kind == .Object) {
            if (self.state.object_prototype) |root|
                return self.objectIntrinsic(.isPrototypeOf, .{ .object = root }, &.{candidate});
            return .{ .boolean = (try self.actualPrototypeRoots(candidate.object)).object };
        }
        const primitive = try self.state.objects.boxedPrimitive(candidate.object) orelse return .{ .boolean = false };
        return .{ .boolean = boxReceiverMatches(builtin_kind, primitive) };
    }

    fn boxReceiverMatches(kind: BoxConstructor, value: Value) bool {
        return switch (kind) {
            .Number => value == .number,
            .Boolean => value == .boolean,
            .String => value == .string,
            .Object => value == .object,
        };
    }

    fn raiseNativeException(self: *Parser, class: heap.ErrorClass) Error {
        self.thrown = self.makeError(class, &.{}) catch |err| return err;
        return error.ScriptThrow;
    }

    fn raiseNative(self: *Parser, class: heap.ErrorClass) Error!Value {
        self.thrown = try self.makeError(class, &.{});
        return error.ScriptThrow;
    }

    fn boxedCoercion(self: *Parser, object: Value, hint: CoercionHint) Error!Value {
        const primitive = try self.state.objects.boxedPrimitive(object.object) orelse return error.UnsupportedSyntax;
        // OrdinaryToPrimitive first method for the two admitted hints is
        // native on unshadowed wrappers. Arbitrary own method overrides or
        // symbol hooks are not admitted as though they were native.
        const name = if (hint == .number) "valueOf" else "toString";
        if (try self.state.objects.get(object.object, try heap.Key.fromAscii(name)) != null)
            return error.UnsupportedSyntax;
        return if (hint == .number) primitive else .{ .string = try toString(primitive) };
    }

    fn convertedNumber(self: *Parser, value: Value) Error!f64 {
        const primitive = if (value == .object) try self.boxedCoercion(value, .number) else value;
        return if (primitive == .bigint)
            (try self.state.bigints.get(primitive.bigint)).toFloat(f64, .nearest_even)[0]
        else
            toNumber(primitive);
    }

    fn makeBox(self: *Parser, kind: BoxConstructor, args: []const Value) Error!Value {
        const first: Value = if (args.len == 0) .undefined else args[0];
        const primitive: Value = switch (kind) {
            .Number => .{ .number = if (args.len == 0) 0 else try self.convertedNumber(first) },
            .Boolean => .{ .boolean = first.truthy() },
            .String => .{ .string = if (args.len == 0) .{} else try self.jsString(first) },
            .Object => switch (first) {
                .undefined, .null => return .{ .object = try self.state.objects.create(.ordinary) },
                .object, .callable => return first,
                .number, .string, .boolean => first,
                .bigint => return error.UnsupportedSyntax,
            },
        };
        return .{ .object = try self.state.objects.createBox(primitive) };
    }

    fn boxedStringOwn(self: *Parser, ref: heap.Ref, key: heap.Key) Error!bool {
        const boxed = try self.state.objects.boxedPrimitive(ref) orelse return false;
        if (boxed != .string) return false;
        return switch (key) {
            .index => |index| index < (string_units.length(boxed.string.slice()) catch return error.InvalidString),
            .name => key.isLength(),
        };
    }

    fn primitiveBoxMethod(self: *Parser, constructor_kind: BoxConstructor, receiver: Value, method: BoxMethod, args: []const Value) Error!Value {
        const primitive = if (receiver == .object)
            (try self.state.objects.boxedPrimitive(receiver.object)) orelse return self.raiseNative(.TypeError)
        else
            receiver;
        if (!boxReceiverMatches(constructor_kind, primitive)) return self.raiseNative(.TypeError);
        if (method == .valueOf) return primitive;
        if (primitive != .number or args.len == 0 or args[0] == .undefined)
            return .{ .string = try toString(primitive) };
        if (args[0] == .bigint) return self.raiseNative(.TypeError);
        const raw_radix = try self.convertedNumber(args[0]);
        const radix = if (std.math.isNan(raw_radix)) 0 else @trunc(raw_radix);
        if (radix < 2 or radix > 36 or !std.math.isFinite(radix)) return self.raiseNative(.RangeError);
        return .{ .string = try finiteNumberRadix(primitive.number, @intFromFloat(radix)) };
    }

    /// ToPrimitive with number hint for the existing ordinary data-property
    /// heap. Own callable conversions use the real receiver and can throw.
    /// Prototype mutation and Symbols remain outside the heap's scope.
    fn decimalDigitsPrimitive(self: *Parser, value: Value) Error!Value {
        if (value != .object) return value;
        const ref = value.object;
        const objects = &self.state.objects;
        const boxed = try objects.boxedPrimitive(ref);
        const methods = [_][]const u8{ "valueOf", "toString" };
        for (methods, 0..) |name, index| {
            if (try objects.get(ref, try heap.Key.fromAscii(name))) |own| {
                if (own != .callable) continue;
                const converted = try self.callFunction(own.callable, &.{}, value);
                if (converted != .object and converted != .callable) return converted;
                continue;
            }
            if (index == 0) {
                if (boxed) |primitive| return primitive;
                continue;
            }
            if (boxed) |primitive| return .{ .string = try toString(primitive) };
            if (try objects.kind(ref) == .array) return self.arrayMember(ref, .toString, &.{});
            if (try objects.errorClass(ref) != null) return error.UnsupportedSyntax;
            return .{ .string = try String.init("[object Object]") };
        }
        return self.raiseNative(.TypeError);
    }

    fn numberDecimalMethod(self: *Parser, receiver: Value, method: number_decimal.Mode, args: []const Value) Error!Value {
        const primitive = if (receiver == .object)
            (try self.state.objects.boxedPrimitive(receiver.object)) orelse return self.raiseNative(.TypeError)
        else
            receiver;
        if (primitive != .number) return self.raiseNative(.TypeError);
        const x = primitive.number;
        const first: Value = if (args.len == 0) .undefined else args[0];
        if (method == .toPrecision and first == .undefined) return .{ .string = try toString(primitive) };
        const digits = try self.decimalDigitsPrimitive(first);
        if (digits == .bigint) return self.raiseNative(.TypeError);
        if (digits == .callable) return error.UnsupportedSyntax;
        const raw = toNumber(digits);
        const integer = if (std.math.isNan(raw)) 0 else @trunc(raw);
        if (method != .toFixed and !std.math.isFinite(x)) return .{ .string = try toString(primitive) };
        const minimum: f64 = if (method == .toPrecision) 1 else 0;
        if (integer < minimum or integer > 100) return self.raiseNative(.RangeError);
        if (!std.math.isFinite(x) or (method == .toFixed and @abs(x) >= 1e21))
            return .{ .string = try toString(primitive) };
        const precision: ?u8 = if (method == .toExponential and first == .undefined) null else @intFromFloat(integer);
        var rendered: String = .{};
        const written = number_decimal.format(&rendered.buf, x, method, precision) catch return error.StringLimit;
        rendered.len = @intCast(written.len);
        return .{ .string = rendered };
    }

    fn constructor(self: *Parser, active: bool) Error!Value {
        if (self.tok.kind != .name) return error.UnsupportedSyntax;
        const name = (try self.advance()).bytes;
        const is_array = std.mem.eql(u8, name, "Array");
        const class = std.meta.stringToEnum(heap.ErrorClass, name);
        const box_kind = boxedConstructor(name);
        if (class == null and box_kind == null and !is_array) return error.UnsupportedSyntax;
        if (self.tok.kind == .dot or self.tok.kind == .lbracket) return error.UnsupportedSyntax;
        if (active) {
            if (self.findBinding(name) != null or self.declarations.findFunction(name) != null)
                return error.UnsupportedSyntax;
            if (class == .Test262Error and !self.hasTest262Errors()) return error.MissingBinding;
        }
        var storage: [max_args]Value = undefined;
        const args = if (try self.eat(.lparen)) try self.callArgs(&storage, active) else &[_]Value{};
        if (!active) return .undefined;
        if (is_array) return self.makeArray(args, true);
        if (box_kind) |kind| return self.makeBox(kind, args);
        return self.makeError(class.?, args);
    }

    fn hasTest262Errors(self: *const Parser) bool {
        return if (self.host) |host| host.test262_errors else false;
    }

    fn makeError(self: *Parser, class: heap.ErrorClass, args: []const Value) Error!Value {
        if (class == .Test262Error and !self.hasTest262Errors()) return error.MissingBinding;
        const msg: Value = if (args.len == 0) .undefined else args[0];
        const objects = &self.state.objects;
        const ref = try objects.createError(class);
        const message_key = try heap.Key.fromAscii("message");
        if (class == .Test262Error) {
            try objects.put(ref, message_key, if (msg.truthy()) msg else .{ .string = .{} });
        } else {
            if (msg != .undefined) try objects.put(ref, message_key, .{ .string = try self.jsString(msg) });
            if (args.len > 1 and args[1] == .object) {
                const key = try heap.Key.fromAscii("cause");
                if (try objects.get(args[1].object, key)) |cause| try objects.put(ref, key, cause);
            }
        }
        return .{ .object = ref };
    }

    fn errorString(self: *Parser, ref: heap.Ref, class: heap.ErrorClass) Error!String {
        // No unbounded implicit recursive coercion: nested object values and
        // own data shadowing of native coercion methods are outside this lane.
        const objects = &self.state.objects;
        if (try objects.get(ref, try heap.Key.fromAscii("toString")) != null or
            try objects.get(ref, try heap.Key.fromAscii("valueOf")) != null) return error.UnsupportedSyntax;
        const message = try objects.get(ref, try heap.Key.fromAscii("message")) orelse .undefined;
        if (message == .object) return error.UnsupportedSyntax;
        if (class == .Test262Error) {
            var out = try String.init("Test262Error: ");
            const value = try self.jsString(message);
            try out.append(value.slice());
            return out;
        }
        const name: Value = try objects.get(ref, try heap.Key.fromAscii("name")) orelse .{ .string = try String.init(@tagName(class)) };
        if (name == .object) return error.UnsupportedSyntax;
        var out = if (name == .undefined) try String.init("Error") else try self.jsString(name);
        if (message == .undefined) return out;
        const text = try self.jsString(message);
        if (out.len == 0) return text;
        if (text.len == 0) return out;
        try out.append(": ");
        try out.append(text.slice());
        return out;
    }

    fn jsString(self: *Parser, value: Value) Error!String {
        if (value == .object) {
            if (try self.state.objects.boxedPrimitive(value.object) != null)
                return (try self.boxedCoercion(value, .string)).string;
            const class = try self.state.objects.errorClass(value.object) orelse return error.UnsupportedSyntax;
            return self.errorString(value.object, class);
        }
        if (value != .bigint) return toString(value);
        var buf: [bigint_decimal_capacity]u8 = undefined;
        const bytes = try self.state.bigints.get(value.bigint);
        return String.init(try bigint_core.format(bytes, &buf, &self.budget));
    }

    fn stringFailure(self: *Parser, class: heap.ErrorClass) Error {
        self.thrown = self.makeError(class, &.{}) catch |err| return err;
        return error.ScriptThrow;
    }

    fn constructStringUnits(self: *Parser, args: []const Value, code_points: bool) Error!Value {
        var result: String = .{};
        for (args) |arg| {
            try self.charge(true);
            if (arg == .callable) return error.UnsupportedSyntax;
            const primitive = if (arg == .object) try self.boxedCoercion(arg, .number) else arg;
            if (primitive == .bigint) return self.stringFailure(.TypeError);
            const n = toNumber(primitive);
            const cp: u21 = if (code_points) conversion: {
                if (!std.math.isFinite(n) or n < 0 or n > 0x10ffff or @trunc(n) != n)
                    return self.stringFailure(.RangeError);
                break :conversion @intFromFloat(n);
            } else @as(u16, @truncate(@as(u32, @bitCast(toInt32(n)))));
            const bytes = string_units.encode(cp) catch return error.InvalidString;
            try result.append(bytes.slice());
        }
        return .{ .string = result };
    }

    fn fixtureArraySame(self: *Parser, a: Value, b: Value) Error!bool {
        if (a != .object or b != .object) return error.UnsupportedSyntax;
        const heap_view = &self.state.objects;
        if (try heap_view.kind(a.object) != .array or try heap_view.kind(b.object) != .array)
            return error.UnsupportedSyntax;
        const len = try heap_view.length(a.object);
        if (len != try heap_view.length(b.object)) return false;
        const view: View = .{ .store = &self.state.bigints };
        for (0..len) |i| {
            try self.charge(true);
            const key: heap.Key = .{ .index = @intCast(i) };
            const left = try heap_view.get(a.object, key) orelse .undefined;
            const right = try heap_view.get(b.object, key) orelse .undefined;
            if (!try view.same(left, right)) return false;
        }
        return true;
    }

    fn fixtureAssertThrows(self: *Parser, args: []const Value) Error!Value {
        const host = self.host orelse return error.HostRejected;
        const verdict = host.fixture_heap_verdict orelse return error.HostRejected;
        if (args.len < 2 or args.len > 3 or args[0] != .callable or args[1] != .callable)
            return error.HostRejected;
        const expected = args[0].callable.errorClass() orelse return error.HostRejected;
        const pending = self.thrown;
        defer self.thrown = pending;
        // Execute the real function; only a branded language throw counts.
        // A resource refusal or generic host failure must propagate as itself.
        const pass = pass: {
            _ = self.callFunction(args[1].callable, &.{}, .undefined) catch |err| switch (err) {
                error.ScriptThrow => break :pass self.thrown == .object and
                    try self.state.objects.errorClass(self.thrown.object) == expected and
                    try self.state.objects.prototype(self.thrown.object) == .standard,
                else => return err,
            };
            break :pass false;
        };
        return if (verdict(host.ctx, pass)) .undefined else error.HostRejected;
    }

    fn builtin(self: *Parser, path: []const u8, args: []const Value) Error!?Value {
        if (std.mem.eql(u8, path, "String.fromCharCode")) return try self.constructStringUnits(args, false);
        if (std.mem.eql(u8, path, "String.fromCodePoint")) return try self.constructStringUnits(args, true);
        if (std.mem.eql(u8, path, "assert.throws")) return try self.fixtureAssertThrows(args);
        const first: Value = if (args.len > 0) args[0] else .undefined;
        const second: Value = if (args.len > 1) args[1] else .undefined;
        const compare_fixture = std.mem.eql(u8, path, "compareArray");
        const assert_fixture = std.mem.eql(u8, path, "assert.compareArray");
        const is_same = std.mem.eql(u8, path, "assert.sameValue");
        const not_same = std.mem.eql(u8, path, "assert.notSameValue");
        if ((is_same or not_same) and (first == .object or second == .object or first == .callable or second == .callable)) {
            const host = self.host orelse return error.HostRejected;
            const verdict = host.fixture_heap_verdict orelse return error.HostRejected;
            if (args.len < 2 or args.len > 3) return error.HostRejected;
            if (args.len == 3 and args[2] != .string and args[2] != .undefined) return error.UnsupportedSyntax;
            const equal = try (View{ .store = &self.state.bigints }).same(first, second);
            if (!verdict(host.ctx, equal == is_same)) return error.HostRejected;
            return .undefined;
        }
        if (compare_fixture or assert_fixture) {
            const host = self.host orelse return error.HostRejected;
            const verdict = host.fixture_heap_verdict orelse return error.HostRejected;
            if (args.len < 2 or args.len > (if (assert_fixture) @as(usize, 3) else 2)) return error.HostRejected;
            if (args.len == 3 and args[2] != .string and args[2] != .undefined) return error.UnsupportedSyntax;
            const equal = try self.fixtureArraySame(first, second);
            if (compare_fixture) return .{ .boolean = equal };
            if (!verdict(host.ctx, equal)) return error.HostRejected;
            return .undefined;
        }
        const store = &self.state.bigints;
        if (std.mem.eql(u8, path, "Object")) return try self.makeBox(.Object, args);
        if (std.mem.eql(u8, path, "Number")) return .{ .number = if (args.len == 0) 0 else try self.convertedNumber(first) };
        if (std.mem.eql(u8, path, "String")) return .{ .string = if (args.len == 0) .{} else try self.jsString(first) };
        if (std.mem.lastIndexOfScalar(u8, path, '.')) |dot| {
            const receiver_path = path[0..dot];
            const member = path[dot + 1 ..];
            if (std.meta.stringToEnum(number_decimal.Mode, member)) |method| {
                if (std.mem.eql(u8, receiver_path, "Number.prototype"))
                    return try self.numberDecimalMethod(.{ .number = 0 }, method, args);
                if (numberConstant(receiver_path)) |constant|
                    return try self.numberDecimalMethod(constant, method, args);
            }
            const number_method_prefix = "Number.prototype.";
            if (std.mem.startsWith(u8, receiver_path, number_method_prefix)) {
                if (std.meta.stringToEnum(number_decimal.Mode, receiver_path[number_method_prefix.len..])) |method| {
                    if (std.mem.eql(u8, member, "call"))
                        return try self.numberDecimalMethod(first, method, args[@min(args.len, 1)..]);
                    if (std.mem.eql(u8, member, "hasOwnProperty")) {
                        const key = try self.propertyKey(first);
                        return .{ .boolean = key == .name and (key.isLength() or std.mem.eql(u8, key.name.slice(), "name")) };
                    }
                }
            }
        }
        if (std.mem.endsWith(u8, path, ".call")) {
            const sep = std.mem.indexOf(u8, path, ".prototype.") orelse path.len;
            if (sep < path.len -| (".prototype.".len + ".call".len)) {
                const method = path[sep + ".prototype.".len .. path.len - ".call".len];
                if (boxedConstructor(path[0..sep])) |kind| {
                    if (kind != .Object) {
                        if (std.meta.stringToEnum(BoxMethod, method)) |intrinsic|
                            return try self.primitiveBoxMethod(kind, first, intrinsic, args[1..]);
                    } else if (std.mem.eql(u8, method, "valueOf")) {
                        if (first == .undefined or first == .null or args.len == 0) return try self.raiseNative(.TypeError);
                        return try self.makeBox(.Object, args[0..1]);
                    }
                }
            }
        }
        if (std.mem.eql(u8, path, "Array")) return try self.makeArray(args, true);
        if (std.mem.eql(u8, path, "Array.of")) return try self.makeArray(args, false);
        if (std.mem.eql(u8, path, "Array.from")) return try self.arrayFrom(first, second, if (args.len > 2) args[2] else .undefined);
        if (std.mem.startsWith(u8, path, "String.prototype.") and std.mem.endsWith(u8, path, ".call")) {
            const method = std.meta.stringToEnum(StringMember, path["String.prototype.".len .. path.len - ".call".len]) orelse
                return error.UnsupportedSyntax;
            if (method == .length) return error.UnsupportedSyntax;
            if (first == .undefined or first == .null) return try self.raiseNative(.TypeError);
            const string = try self.jsString(first);
            return try self.stringMethod(string, method, args[1..]);
        }
        if (std.mem.startsWith(u8, path, "Array.prototype.") and std.mem.endsWith(u8, path, ".call")) {
            const method = std.meta.stringToEnum(ArrayMember, path["Array.prototype.".len .. path.len - ".call".len]) orelse
                return error.UnsupportedSyntax;
            return try self.arrayMember(try self.arrayReceiver(first), method, args[1..]);
        }
        if (std.meta.stringToEnum(heap.ErrorClass, path)) |class| return try self.makeError(class, args);
        if (std.mem.eql(u8, path, "Array.isArray"))
            return .{ .boolean = first == .object and try self.state.objects.kind(first.object) == .array };
        if (self.host) |host| if (host.test262_property_helper) {
            if (std.mem.eql(u8, path, "verifyProperty")) return try self.fixtureVerifyProperty(args, host);
            if (std.meta.stringToEnum(DescriptorCheck, path)) |kind| return try self.fixtureDescriptorCheck(kind, args, host);
        };
        if (std.mem.eql(u8, path, "Object.getOwnPropertyDescriptor")) return try self.getOwnPropertyDescriptor(first, second);
        if (std.mem.eql(u8, path, "Object.values")) return try self.objectValues(first, false);
        if (std.mem.eql(u8, path, "Object.entries")) return try self.objectValues(first, true);
        if (std.mem.eql(u8, path, "Object.create")) {
            if (first != .object and first != .null) return try self.raiseNative(.TypeError);
            const ref = try self.state.objects.create(.ordinary);
            try self.state.objects.setPrototype(ref, if (first == .object) .{ .object = first.object } else .none);
            const result: Value = .{ .object = ref };
            return if (second == .undefined) result else try self.defineProperties(result, second);
        }
        if (std.mem.eql(u8, path, "Object.getPrototypeOf")) {
            if (first == .undefined or first == .null) return try self.raiseNative(.TypeError);
            if (first != .object) return error.UnsupportedSyntax;
            return try self.currentPrototype(first.object);
        }
        if (std.mem.eql(u8, path, "Object.setPrototypeOf")) return try self.objectSetPrototype(first, second);
        if (std.mem.eql(u8, path, "Object.defineProperty"))
            return try self.defineProperty(first, second, if (args.len > 2) args[2] else .undefined);
        if (std.mem.eql(u8, path, "Object.defineProperties")) return try self.defineProperties(first, second);
        if (std.mem.eql(u8, path, "Object.getOwnPropertyNames")) return try self.objectOwnKeys(first, false);
        if (std.mem.eql(u8, path, "Object.keys")) return try self.objectOwnKeys(first, true);
        if (std.mem.startsWith(u8, path, "Object.")) {
            if (std.meta.stringToEnum(IntegrityOperation, path["Object.".len..])) |operation|
                return try self.objectIntegrity(first, operation);
        }
        if (std.mem.eql(u8, path, "Object.prototype.propertyIsEnumerable.call") or
            std.mem.eql(u8, path, "Object.prototype.hasOwnProperty.call"))
            return try self.ownDescriptorPredicate(first, second, std.mem.endsWith(u8, path, "propertyIsEnumerable.call"));
        if (std.mem.eql(u8, path, "Object.hasOwn")) {
            if (first != .object) return error.UnsupportedSyntax;
            return .{ .boolean = try self.propertyHas(.{ .object = first.object, .key = try self.propertyKey(second) }, true) };
        }
        if (std.mem.eql(u8, path, "Boolean")) return .{ .boolean = first.truthy() };
        if (std.mem.eql(u8, path, "Object.is")) return .{ .boolean = try (View{ .store = store }).same(first, second) };
        const op_kind = std.meta.stringToEnum(Builtin, path);
        if (op_kind) |op| switch (op) {
            .@"Number.isNaN", .@"Number.isFinite", .@"Number.isInteger", .@"Number.isSafeInteger" => if (first == .object) return .{ .boolean = false },
            else => {},
        };
        if (op_kind) |op| {
            if (std.mem.startsWith(u8, path, "Math.") or op == .isNaN or op == .isFinite or
                op == .parseInt or op == .parseFloat or op == .@"Number.parseInt" or op == .@"Number.parseFloat")
            {
                var coerced: [max_args]Value = undefined;
                const wanted: usize = switch (op) {
                    .@"Math.min", .@"Math.max", .@"Math.hypot" => args.len,
                    .@"Math.pow", .@"Math.imul", .parseInt, .@"Number.parseInt" => @min(2, args.len),
                    else => @min(1, args.len),
                };
                var changed = false;
                for (args[0..wanted], 0..) |value, i| {
                    const string_hint = i == 0 and (op == .parseInt or op == .parseFloat or
                        op == .@"Number.parseInt" or op == .@"Number.parseFloat");
                    coerced[i] = if (value == .object) try self.boxedCoercion(value, if (string_hint) .string else .number) else value;
                    changed = changed or value == .object;
                }
                if (changed) return self.builtin(path, coerced[0..wanted]);
            }
        }
        if (op_kind != null or std.mem.eql(u8, path, "BigInt") or
            std.mem.eql(u8, path, "BigInt.asIntN") or std.mem.eql(u8, path, "BigInt.asUintN"))
        {
            for (args) |arg| if (arg == .object or arg == .callable) return error.UnsupportedSyntax;
        }
        const signed_width = std.mem.eql(u8, path, "BigInt.asIntN");
        if (signed_width or std.mem.eql(u8, path, "BigInt.asUintN")) {
            if (first == .bigint) return error.BigIntTypeError;
            const n = toNumber(first);
            const i = if (std.math.isNan(n)) 0 else @trunc(n);
            if (!std.math.isFinite(i) or i < 0 or i > 9007199254740991) return error.BigIntRangeError;
            const width: u64 = @intFromFloat(i);
            const ref = switch (second) {
                .bigint => |v| v,
                .boolean => |v| try bigint_core.fromNumber(store, if (v) 1 else 0),
                .string => |v| (try self.stringBigInt(v.slice())) orelse return error.InvalidBigInt,
                else => return error.BigIntTypeError,
            };
            return .{ .bigint = try bigint_core.wrap(store, try store.get(ref), width, signed_width, &self.budget) };
        }
        if (std.mem.eql(u8, path, "BigInt")) {
            return switch (first) {
                .bigint => first,
                .number => |v| .{ .bigint = try bigint_core.fromNumber(store, v) },
                .boolean => |v| .{ .bigint = try bigint_core.fromNumber(store, if (v) 1 else 0) },
                .string => |v| .{ .bigint = (try self.stringBigInt(v.slice())) orelse return error.InvalidBigInt },
                else => error.BigIntTypeError,
            };
        }
        const op = std.meta.stringToEnum(Builtin, path) orelse return null;
        if (first != .bigint and second != .bigint and op != .@"Math.min" and op != .@"Math.max" and op != .@"Math.hypot")
            return invokeBuiltin(path, args);
        switch (op) {
            .Number => if (first == .bigint) return .{ .number = (try store.get(first.bigint)).toFloat(f64, .nearest_even)[0] },
            .String => if (first == .bigint) return .{ .string = try self.jsString(first) },
            .Boolean => return .{ .boolean = first.truthy() },
            .@"Object.is" => return .{ .boolean = try (View{ .store = store }).same(first, second) },
            .parseInt, .@"Number.parseInt" => {
                if (second == .bigint) return error.BigIntTypeError;
                const text = try self.jsString(first);
                return .{ .number = parseInteger(text.slice(), toInt32(toNumber(second))) };
            },
            .parseFloat, .@"Number.parseFloat" => {
                const text = try self.jsString(first);
                const input = trimStart(text.slice());
                return .{ .number = floatFromText(input[0..decimalPrefix(input)]) };
            },
            .@"Number.isNaN", .@"Number.isFinite", .@"Number.isInteger", .@"Number.isSafeInteger" => {
                if (first == .bigint) return .{ .boolean = false };
            },
            .@"Math.min", .@"Math.max", .@"Math.hypot" => {
                for (args) |value| if (value == .bigint) return error.BigIntTypeError;
            },
            .@"Math.pow", .@"Math.imul" => if (first == .bigint or second == .bigint) return error.BigIntTypeError,
            else => if (first == .bigint) return error.BigIntTypeError,
        }
        // Non-variadic builtins ignore extraneous arguments.
        return invokeBuiltin(path, args);
    }

    fn compareBigOther(self: *Parser, a: bigint_core.Ref, other: Value) Error!?std.math.Order {
        const store = &self.state.bigints;
        if (other == .string) {
            const ref = (try self.stringBigInt(other.string.slice())) orelse return null;
            return (try store.get(a)).order(try store.get(ref));
        }
        return bigint_core.compareNumber(try store.get(a), toNumber(other));
    }

    fn bin(self: *Parser, op: Kind, a: Value, b: Value) Error!Value {
        if (op == .in) {
            if (b != .object) return error.InvalidOperands;
            return .{ .boolean = try self.propertyHas(.{ .object = b.object, .key = try self.propertyKey(a) }, false) };
        }
        if (a == .callable or b == .callable) {
            const equal = Value.equal(a, b);
            return switch (op) {
                .eq => .{ .boolean = equal },
                .neq => .{ .boolean = !equal },
                .loose_eq, .loose_neq => if ((a == .callable and (b == .callable or b == .object or b == .null or b == .undefined)) or
                    (b == .callable and (a == .object or a == .null or a == .undefined)))
                    .{ .boolean = if (op == .loose_eq) equal else !equal }
                else
                    error.UnsupportedSyntax,
                else => error.UnsupportedSyntax,
            };
        }
        if (a == .object or b == .object) {
            const no_coercion = op == .eq or op == .neq or ((op == .loose_eq or op == .loose_neq) and
                ((a == .object and b == .object) or a == .null or a == .undefined or b == .null or b == .undefined));
            if (!no_coercion) {
                const a_boxed = a == .object and (try self.state.objects.boxedPrimitive(a.object)) != null;
                const b_boxed = b == .object and (try self.state.objects.boxedPrimitive(b.object)) != null;
                if (a_boxed or b_boxed) {
                    const left = if (a_boxed) try self.boxedCoercion(a, .number) else a;
                    const right = if (b_boxed) try self.boxedCoercion(b, .number) else b;
                    return self.bin(op, left, right);
                }
            }
            const equal = Value.equal(a, b);
            return switch (op) {
                .eq => .{ .boolean = equal },
                .neq => .{ .boolean = !equal },
                .plus => if (a == .string or b == .string) blk: {
                    var text = try self.jsString(a);
                    const term = try self.jsString(b);
                    try text.append(term.slice());
                    break :blk .{ .string = text };
                } else error.UnsupportedSyntax,
                .loose_eq, .loose_neq => if ((a == .object and b == .object) or
                    a == .null or a == .undefined or b == .null or b == .undefined)
                    .{ .boolean = if (op == .loose_eq) equal else !equal }
                else
                    error.UnsupportedSyntax,
                else => error.UnsupportedSyntax,
            };
        }
        if (a != .bigint and b != .bigint) return binary(op, a, b);
        const store = &self.state.bigints;
        switch (op) {
            .eq, .neq => {
                const eq = try (View{ .store = store }).same(a, b);
                return .{ .boolean = if (op == .eq) eq else !eq };
            },
            .loose_eq, .loose_neq => {
                const eq = if (a == .bigint and b == .bigint)
                    try (View{ .store = store }).same(a, b)
                else blk: {
                    const other = if (a == .bigint) b else a;
                    if (other == .undefined or other == .null) break :blk false;
                    break :blk (try self.compareBigOther(if (a == .bigint) a.bigint else b.bigint, other)) == .eq;
                };
                return .{ .boolean = if (op == .loose_eq) eq else !eq };
            },
            .less, .greater, .le, .ge => {
                const order = if (a == .bigint and b == .bigint)
                    (try store.get(a.bigint)).order(try store.get(b.bigint))
                else if (a == .bigint)
                    (try self.compareBigOther(a.bigint, b)) orelse return .{ .boolean = false }
                else
                    ((try self.compareBigOther(b.bigint, a)) orelse return .{ .boolean = false }).invert();
                return .{ .boolean = switch (op) {
                    .less => order == .lt,
                    .greater => order == .gt,
                    .le => order != .gt,
                    .ge => order != .lt,
                    else => unreachable,
                } };
            },
            .plus => if (a == .string or b == .string) {
                var left = try self.jsString(a);
                const right = try self.jsString(b);
                try left.append(right.slice());
                return .{ .string = left };
            },
            else => {},
        }
        if (a != .bigint or b != .bigint or op == .ushr) return error.BigIntTypeError;
        const kind: bigint_core.Operator = switch (op) {
            .plus => .add,
            .minus => .sub,
            .mul => .mul,
            .div => .div,
            .rem => .rem,
            .power => .power,
            .bit_and => .bit_and,
            .bit_or => .bit_or,
            .bit_xor => .bit_xor,
            .shl => .shl,
            .shr => .shr,
            else => return error.UnsupportedSyntax,
        };
        return .{ .bigint = try bigint_core.apply(store, kind, try store.get(a.bigint), try store.get(b.bigint), &self.budget) };
    }

    const Property = struct { object: heap.Ref, key: heap.Key };

    fn identifierName(tok: Token) bool {
        if (tok.bytes.len == 0 or std.ascii.isDigit(tok.bytes[0])) return false;
        for (tok.bytes) |c| if (!nameContinue(c)) return false;
        return true;
    }

    fn bindingValue(self: *const Parser, maybe_index: ?usize) Error!Value {
        const cell = self.bindingCell(maybe_index orelse return error.MissingBinding);
        if (!cell.initialized) return error.MissingBinding;
        return cell.value;
    }

    fn propertyKey(self: *Parser, value: Value) Error!heap.Key {
        if (value == .callable) return error.UnsupportedSyntax;
        const text = if (value == .object) (try self.boxedCoercion(value, .string)).string else try self.jsString(value);
        return heap.Key.fromJsString(text.slice());
    }

    fn nextPropertyKey(self: *Parser, active: bool) Error!heap.Key {
        if (try self.eat(.dot)) {
            const name = try self.advance();
            if (!identifierName(name)) return error.InvalidSyntax;
            return heap.Key.fromAscii(name.bytes);
        }
        _ = try self.need(.lbracket);
        const key = try self.expression(1, active);
        _ = try self.need(.rbracket);
        if (!active) return .{ .index = 0 };
        return self.propertyKey(key);
    }

    const ObjectIntrinsic = enum { Object, Array, hasOwnProperty, propertyIsEnumerable, isPrototypeOf };
    const PrototypeRoots = struct { object: bool = false, array: bool = false };

    fn objectIntrinsic(self: *Parser, op: ObjectIntrinsic, receiver: Value, args: []const Value) Error!Value {
        const first: Value = if (args.len > 0) args[0] else .undefined;
        return switch (op) {
            .Object => self.makeBox(.Object, args),
            .Array => self.makeArray(args, true),
            .hasOwnProperty, .propertyIsEnumerable => blk: {
                const ref = try self.arrayReceiver(receiver);
                const key = try self.propertyKey(first);
                if (op == .hasOwnProperty) break :blk .{ .boolean = try self.propertyHas(.{ .object = ref, .key = key }, true) };
                const data = try self.state.objects.descriptor(ref, key);
                const enumerable = if (data) |d| d.attributes.enumerable else key == .index and try self.boxedStringOwn(ref, key);
                break :blk .{ .boolean = enumerable };
            },
            .isPrototypeOf => blk: {
                if (first != .object) break :blk .{ .boolean = false };
                const ref = try self.arrayReceiver(receiver);
                var current = first.object;
                for (0..heap.max_objects + 1) |_| {
                    try self.charge(true);
                    current = (try self.nextPrototype(current)) orelse break :blk .{ .boolean = false };
                    if (current.identity(ref)) break :blk .{ .boolean = true };
                }
                return error.DepthLimit;
            },
        };
    }

    fn intrinsicObject(op: ObjectIntrinsic) Value {
        return .{ .callable = CallableRef.method(ObjectIntrinsic, op, CallableRef.object_native_base) };
    }

    fn intrinsicArray(op: ArrayMember) Value {
        return .{ .callable = CallableRef.method(ArrayMember, op, CallableRef.array_native_base) };
    }

    fn prototypeRoot(self: *Parser, kind: heap.Kind) Error!heap.Ref {
        if (kind == .array) {
            if (self.state.array_prototype) |ref| return ref;
            const parent = try self.prototypeRoot(.ordinary);
            const ref = try self.state.objects.create(.array);
            try self.state.objects.setPrototype(ref, .{ .object = parent });
            try self.state.objects.seedIntrinsic(ref, try heap.Key.fromAscii("constructor"), intrinsicObject(.Array));
            inline for (@typeInfo(ArrayMember).@"enum".field_names) |member| {
                try self.state.objects.seedIntrinsic(ref, try heap.Key.fromAscii(member), intrinsicArray(@field(ArrayMember, member)));
            }
            self.state.array_prototype = ref;
            return ref;
        }
        if (self.state.object_prototype) |ref| return ref;
        const ref = try self.state.objects.create(.ordinary);
        try self.state.objects.setPrototype(ref, .none);
        try self.state.objects.seedIntrinsic(ref, try heap.Key.fromAscii("constructor"), intrinsicObject(.Object));
        try self.state.objects.seedIntrinsic(ref, try heap.Key.fromAscii("hasOwnProperty"), intrinsicObject(.hasOwnProperty));
        try self.state.objects.seedIntrinsic(ref, try heap.Key.fromAscii("propertyIsEnumerable"), intrinsicObject(.propertyIsEnumerable));
        try self.state.objects.seedIntrinsic(ref, try heap.Key.fromAscii("isPrototypeOf"), intrinsicObject(.isPrototypeOf));
        self.state.object_prototype = ref;
        return ref;
    }

    fn nextPrototype(self: *Parser, ref: heap.Ref) Error!?heap.Ref {
        const edge = try self.state.objects.prototype(ref);
        return switch (edge) {
            .none => null,
            .object => edge.object,
            .standard => if (try self.state.objects.kind(ref) == .array)
                self.state.array_prototype orelse self.state.object_prototype
            else
                self.state.object_prototype,
        };
    }

    fn currentPrototype(self: *Parser, ref: heap.Ref) Error!Value {
        const edge = try self.state.objects.prototype(ref);
        return switch (edge) {
            .none => .null,
            .object => .{ .object = edge.object },
            .standard => blk: {
                // Error and boxed prototype identities are separate intrinsics.
                if ((try self.state.objects.errorClass(ref)) != null or (try self.state.objects.boxedPrimitive(ref)) != null)
                    return error.UnsupportedSyntax;
                break :blk .{ .object = try self.prototypeRoot(try self.state.objects.kind(ref)) };
            },
        };
    }

    fn objectSetPrototype(self: *Parser, target: Value, proto: Value) Error!Value {
        if ((target == .undefined or target == .null) or (proto != .object and proto != .null))
            return self.raiseNative(.TypeError);
        if (target != .object) {
            if (target == .callable) return error.UnsupportedSyntax;
            return target;
        }
        const current = try self.currentPrototype(target.object);
        if (Value.equal(current, proto)) return target;
        if (self.state.object_prototype != null and target.object.identity(self.state.object_prototype.?))
            return self.raiseNative(.TypeError);
        if (!try self.state.objects.extensible(target.object)) return self.raiseNative(.TypeError);
        if (proto == .object) {
            var next: ?heap.Ref = proto.object;
            for (0..heap.max_objects + 1) |_| {
                const candidate = next orelse break;
                try self.charge(true);
                if (candidate.identity(target.object)) return self.raiseNative(.TypeError);
                next = try self.nextPrototype(candidate);
            } else return error.DepthLimit;
        }
        try self.state.objects.setPrototype(target.object, if (proto == .object) .{ .object = proto.object } else .none);
        return target;
    }

    fn actualPrototypeRoots(self: *Parser, ref: heap.Ref) Error!PrototypeRoots {
        var current = ref;
        var saw_array = false;
        var saw_object = false;
        for (0..heap.max_objects + 1) |_| {
            if (self.state.array_prototype) |root| if (current.identity(root)) {
                saw_array = true;
            };
            if (self.state.object_prototype) |root| if (current.identity(root)) {
                saw_object = true;
            };
            const edge = try self.state.objects.prototype(current);
            if (edge == .standard) {
                if (try self.state.objects.kind(current) == .array and self.state.array_prototype == null) saw_array = true;
                if (self.state.object_prototype == null and
                    (self.state.array_prototype == null or try self.state.objects.kind(current) != .array)) saw_object = true;
            }
            current = (try self.nextPrototype(current)) orelse return .{ .object = saw_object, .array = saw_array };
        }
        return error.DepthLimit;
    }

    const LocatedProperty = struct { owner: heap.Ref, value: Value };

    fn locateProperty(self: *Parser, property: Property, own: bool) Error!?LocatedProperty {
        var current = property.object;
        for (0..heap.max_objects + 1) |_| {
            const p: Property = .{ .object = current, .key = property.key };
            if (try self.boxedStringOwn(current, p.key)) {
                const value = (try self.state.objects.boxedPrimitive(current)).?.string;
                if (p.key.isLength()) return .{ .owner = current, .value = .{ .number = @floatFromInt(string_units.length(value.slice()) catch return error.InvalidString) } };
                const unit = (string_units.charAt(value.slice(), p.key.index) catch return error.InvalidString).?;
                return .{ .owner = current, .value = .{ .string = try String.fromCanonical(unit.slice()) } };
            }
            if (p.key.isLength() and try self.state.objects.kind(current) == .array)
                return .{ .owner = current, .value = .{ .number = @floatFromInt(try self.state.objects.length(current)) } };
            if (try self.state.objects.get(current, p.key)) |present| return .{ .owner = current, .value = present };
            if (own) return null;
            current = (try self.nextPrototype(current)) orelse return null;
            try self.charge(true);
        }
        return error.DepthLimit;
    }

    fn standardMember(self: *Parser, p: Property) Error!?Value {
        if (p.key != .name) return null;
        const name = p.key.name.slice();
        const roots = try self.actualPrototypeRoots(p.object);
        if (roots.array and self.state.array_prototype == null) {
            if (std.meta.stringToEnum(ArrayMember, name)) |method| return intrinsicArray(method);
            if (std.mem.eql(u8, name, "constructor")) return intrinsicObject(.Array);
        }
        if (roots.object and self.state.object_prototype == null) {
            if (std.mem.eql(u8, name, "hasOwnProperty")) return intrinsicObject(.hasOwnProperty);
            if (std.mem.eql(u8, name, "propertyIsEnumerable")) return intrinsicObject(.propertyIsEnumerable);
            if (std.mem.eql(u8, name, "isPrototypeOf")) return intrinsicObject(.isPrototypeOf);
            if (std.mem.eql(u8, name, "constructor")) return intrinsicObject(.Object);
        }
        return null;
    }

    fn propertyInherits(self: *Parser, p: Property) Error!bool {
        if (p.key != .name) return false;
        const key = p.key.name.slice();
        const roots = try self.actualPrototypeRoots(p.object);
        if (try self.state.objects.errorClass(p.object)) |class| {
            if (class != .Test262Error and (std.mem.eql(u8, key, "name") or std.mem.eql(u8, key, "message"))) return true;
        }
        if (roots.object) for ([_][]const u8{
            "__proto__",        "constructor",      "toString",             "toLocaleString",   "valueOf",
            "hasOwnProperty",   "isPrototypeOf",    "propertyIsEnumerable", "__defineGetter__", "__defineSetter__",
            "__lookupGetter__", "__lookupSetter__",
        }) |name| {
            if (std.mem.eql(u8, key, name)) return true;
        };
        if (!roots.array) return false;
        for ([_][]const u8{
            "at",        "concat",   "copyWithin",    "entries", "every",   "fill",    "filter",     "find",
            "findIndex", "findLast", "findLastIndex", "flat",    "flatMap", "forEach", "includes",   "indexOf",
            "join",      "keys",     "lastIndexOf",   "map",     "pop",     "push",    "reduce",     "reduceRight",
            "reverse",   "shift",    "slice",         "some",    "sort",    "splice",  "toReversed", "toSorted",
            "toSpliced", "unshift",  "values",        "with",
        }) |name| if (std.mem.eql(u8, key, name)) return true;
        return false;
    }

    fn propertyGet(self: *Parser, p: Property) Error!Value {
        if (try self.locateProperty(p, false)) |present| return present.value;
        if (try self.standardMember(p)) |standard| return standard;
        if (p.key == .name) if (try self.state.objects.errorClass(p.object)) |class| {
            if (class != .Test262Error) {
                const name = p.key.name.slice();
                if (std.mem.eql(u8, name, "name")) return .{ .string = try String.init(@tagName(class)) };
                if (std.mem.eql(u8, name, "message")) return .{ .string = .{} };
                if (std.mem.eql(u8, name, "stack")) return error.UnsupportedSyntax;
            }
        };
        if (try self.propertyInherits(p)) return error.UnsupportedSyntax;
        return .undefined;
    }

    fn propertyHas(self: *Parser, p: Property, own: bool) Error!bool {
        if (try self.locateProperty(p, own) != null) return true;
        return !own and (try self.standardMember(p) != null or try self.propertyInherits(p));
    }

    fn propertySet(self: *Parser, p: Property, value: Value) Error!void {
        if (try self.boxedStringOwn(p.object, p.key)) {
            if (self.tokens.strict) _ = try self.raiseNative(.TypeError);
            return;
        }
        if (p.key.isLength() and try self.state.objects.kind(p.object) == .array) {
            if (value == .bigint or value == .object or value == .callable) return error.UnsupportedSyntax;
            const n = toNumber(value);
            if (!std.math.isFinite(n) or n < 0 or n > 4294967295 or @trunc(n) != n) return error.InvalidOperands;
            self.state.objects.setLength(p.object, @intFromFloat(n)) catch |err| switch (err) {
                error.PropertyNotWritable => if (self.tokens.strict) return self.raiseNativeException(.TypeError),
                else => return err,
            };
            return;
        }
        const existing = try self.locateProperty(p, false);
        if (existing) |found| {
            if (!found.owner.identity(p.object)) {
                const inherited = try self.ownDescriptor(found.owner, p.key);
                if ((inherited != null and !inherited.?.attributes.writable) or try self.boxedStringOwn(found.owner, p.key)) {
                    if (self.tokens.strict) return self.raiseNativeException(.TypeError);
                    return;
                }
            }
        } else if (p.key == .name and std.mem.eql(u8, p.key.name.slice(), "__proto__") and
            (try self.actualPrototypeRoots(p.object)).object) return error.UnsupportedSyntax;
        self.putOwn(p.object, p.key, value) catch |err| switch (err) {
            error.PropertyNotWritable, error.ObjectNotExtensible => if (self.tokens.strict) return self.raiseNativeException(.TypeError),
            else => return err,
        };
    }

    fn ordinaryDescriptorTarget(self: *Parser, target: Value) Error!heap.Ref {
        if (target == .callable) return error.UnsupportedSyntax;
        if (target != .object) return self.raiseNativeException(.TypeError);
        if (try self.state.objects.boxedPrimitive(target.object)) |primitive| {
            if (primitive == .string) return error.UnsupportedSyntax;
        }
        // Other existing object and array slots have the bounded ordinary
        // data model plus the explicit ArraySetLength path below.
        return target.object;
    }

    fn ownDescriptor(self: *Parser, owner: heap.Ref, key: heap.Key) Error!?heap.Store(Value).Descriptor {
        const objects = &self.state.objects;
        if (key.isLength() and (try objects.kind(owner)) == .array)
            return .{
                .value = .{ .number = @floatFromInt(try objects.length(owner)) },
                .attributes = .{ .writable = try objects.lengthWritable(owner) },
            };
        return objects.descriptor(owner, key);
    }

    fn ownDescriptorPredicate(self: *Parser, target: Value, property: Value, enumerable: bool) Error!Value {
        // This lane does not box primitives or model exotic array length here.
        if (target != .object and target != .undefined and target != .null) return error.UnsupportedSyntax;
        const owner = try self.ordinaryDescriptorTarget(target);
        const desc = try self.ownDescriptor(owner, try self.propertyKey(property));
        return .{ .boolean = if (desc) |value| !enumerable or value.attributes.enumerable else false };
    }

    fn getOwnPropertyDescriptor(self: *Parser, target: Value, property: Value) Error!Value {
        // ToObject for supported primitive categories remains a separate lane:
        // string wrappers have own indices and length descriptors.
        if (target != .object and target != .undefined and target != .null) return error.UnsupportedSyntax;
        const owner = try self.ordinaryDescriptorTarget(target);
        const objects = &self.state.objects;
        const desc = try self.ownDescriptor(owner, try self.propertyKey(property)) orelse return .undefined;
        const result = try objects.create(.ordinary);
        try self.putOwn(result, try heap.Key.fromAscii("value"), desc.value);
        try self.putOwn(result, try heap.Key.fromAscii("writable"), .{ .boolean = desc.attributes.writable });
        try self.putOwn(result, try heap.Key.fromAscii("enumerable"), .{ .boolean = desc.attributes.enumerable });
        try self.putOwn(result, try heap.Key.fromAscii("configurable"), .{ .boolean = desc.attributes.configurable });
        return .{ .object = result };
    }

    const PropertyPatch = heap.Store(Value).DescriptorPatch;

    fn ownDescriptorPatch(self: *Parser, attributes: Value) Error!PropertyPatch {
        if (attributes == .callable) return error.UnsupportedSyntax;
        if (attributes != .object) return self.raiseNativeException(.TypeError);
        const descriptor_ref = attributes.object;
        const enumerable = try self.descriptorField(descriptor_ref, "enumerable");
        const configurable = try self.descriptorField(descriptor_ref, "configurable");
        const value = try self.descriptorField(descriptor_ref, "value");
        const writable = try self.descriptorField(descriptor_ref, "writable");
        const getter = try self.descriptorField(descriptor_ref, "get");
        const setter = try self.descriptorField(descriptor_ref, "set");
        if (getter != null or setter != null) {
            if (getter) |candidate| if (candidate != .undefined and candidate != .callable) return self.raiseNativeException(.TypeError);
            if (setter) |candidate| if (candidate != .undefined and candidate != .callable) return self.raiseNativeException(.TypeError);
            if (value != null or writable != null) return self.raiseNativeException(.TypeError);
            return error.UnsupportedSyntax; // Accessor installation/invocation is a separate lane.
        }
        return .{
            .value = value,
            .writable = if (writable) |flag| flag.truthy() else null,
            .enumerable = if (enumerable) |flag| flag.truthy() else null,
            .configurable = if (configurable) |flag| flag.truthy() else null,
        };
    }

    fn descriptorField(self: *Parser, source: heap.Ref, key: []const u8) Error!?Value {
        const property: Property = .{ .object = source, .key = try heap.Key.fromAscii(key) };
        if (try self.locateProperty(property, false)) |present| return present.value;
        return self.standardMember(property);
    }

    fn applyOwnDescriptor(self: *Parser, owner: heap.Ref, key: heap.Key, patch: PropertyPatch) Error!void {
        const objects = &self.state.objects;
        if (key.isLength() and (try objects.kind(owner)) == .array) {
            const new: ?u32 = if (patch.value) |v| blk: {
                if (v == .bigint) return self.raiseNativeException(.TypeError);
                if (v == .object or v == .callable) return error.UnsupportedSyntax;
                const n = toNumber(v);
                if (!std.math.isFinite(n) or n < 0 or n > 4294967295 or @trunc(n) != n)
                    return self.raiseNativeException(.RangeError);
                break :blk @intFromFloat(n);
            } else null;
            if (patch.configurable == true or patch.enumerable == true) return self.raiseNativeException(.TypeError);
            objects.defineLength(owner, new, patch.writable) catch |err| switch (err) {
                error.IncompatibleDescriptor => return self.raiseNativeException(.TypeError),
                else => return err,
            };
            return;
        }
        const old = try objects.descriptor(owner, key);
        const same = if (old) |d|
            if (patch.value) |v| try (View{ .store = &self.state.bigints }).same(d.value, v) else false
        else
            false;
        objects.defineOwnData(owner, key, patch, .undefined, same) catch |err| switch (err) {
            error.IncompatibleDescriptor, error.ObjectNotExtensible => return self.raiseNativeException(.TypeError),
            else => return err,
        };
    }

    fn defineProperty(self: *Parser, target: Value, property: Value, attributes: Value) Error!Value {
        const owner = try self.ordinaryDescriptorTarget(target);
        const key = try self.propertyKey(property);
        try self.applyOwnDescriptor(owner, key, try self.ownDescriptorPatch(attributes));
        return target;
    }

    fn defineProperties(self: *Parser, target: Value, properties: Value) Error!Value {
        const owner = try self.ordinaryDescriptorTarget(target);
        if (properties == .undefined or properties == .null) return self.raiseNativeException(.TypeError);
        // Non-string primitives box to objects with no enumerable own keys.
        if (properties != .object) {
            if (properties == .callable or (properties == .string and properties.string.len != 0)) return error.UnsupportedSyntax;
            return target;
        }
        if (try self.state.objects.boxedPrimitive(properties.object)) |boxed| {
            if (boxed == .string) return error.UnsupportedSyntax;
        }
        var keys: [heap.max_own_keys]heap.Key = undefined;
        const enumerable = try self.state.objects.ownKeys(properties.object, true, &keys);
        var patches: [heap.max_properties]PropertyPatch = undefined;
        // Finish conversion of every enumerable descriptor before performing
        // any mutation. A failing application thereafter keeps earlier JS
        // writes when caught, with the ordinary VM transaction boundary intact.
        for (enumerable, 0..) |key, i| {
            try self.charge(true);
            const val = (try self.state.objects.get(properties.object, key)) orelse unreachable;
            patches[i] = try self.ownDescriptorPatch(val);
        }
        for (enumerable, 0..) |key, i| {
            try self.charge(true);
            try self.applyOwnDescriptor(owner, key, patches[i]);
        }
        return target;
    }

    fn objectOwnKeys(self: *Parser, value: Value, enumerable: bool) Error!Value {
        if (value == .undefined or value == .null) return self.raiseNativeException(.TypeError);
        if (value != .object) {
            if (value == .callable or value == .string) return error.UnsupportedSyntax;
            return self.makeArray(&.{}, false);
        }
        const source = try self.ordinaryDescriptorTarget(value);
        var keys: [heap.max_own_keys]heap.Key = undefined;
        const selected = try self.state.objects.ownKeys(source, enumerable, &keys);
        const target = try self.state.objects.create(.array);
        for (selected, 0..) |key, i| {
            const name = switch (key) {
                .name => |n| try String.fromCanonical(n.slice()),
                .index => |index| blk: {
                    var scratch: [10]u8 = undefined;
                    break :blk try String.init(std.fmt.bufPrint(&scratch, "{d}", .{index}) catch unreachable);
                },
            };
            try self.state.objects.put(target, .{ .index = @intCast(i) }, .{ .string = name });
        }
        return .{ .object = target };
    }

    fn keyString(key: heap.Key) Error!String {
        return switch (key) {
            .name => |name| String.fromCanonical(name.slice()),
            .index => |index| blk: {
                var bytes: [10]u8 = undefined;
                break :blk String.init(std.fmt.bufPrint(&bytes, "{d}", .{index}) catch unreachable);
            },
        };
    }

    fn objectValuesPush(self: *Parser, output: heap.Ref, key: heap.Key, value: Value, index: u32, entries: bool) Error!void {
        try self.charge(true);
        const element = if (entries) try self.makeArray(&.{ .{ .string = try keyString(key) }, value }, false) else value;
        try self.state.objects.put(output, .{ .index = index }, element);
    }

    fn objectValues(self: *Parser, input: Value, entries: bool) Error!Value {
        if (input == .undefined or input == .null) return self.raiseNative(.TypeError);
        if (input == .callable) return error.UnsupportedSyntax;
        const output = try self.state.objects.create(.array);
        if (input != .object and input != .string) return .{ .object = output };
        const source = if (input == .object) input.object else try self.state.objects.createBox(input);
        const string = try self.state.objects.boxedPrimitive(source);
        var index: u32 = 0;
        if (string != null and string.? == .string) {
            const length = string_units.length(string.?.string.slice()) catch return error.InvalidString;
            for (0..length) |position| {
                const key: heap.Key = .{ .index = @intCast(position) };
                const item = (try self.locateProperty(.{ .object = source, .key = key }, true)).?;
                try self.objectValuesPush(output, key, item.value, index, entries);
                index += 1;
            }
        }
        var scratch: [heap.max_properties + 1]heap.Key = undefined;
        for (try self.state.objects.ownKeys(source, true, &scratch)) |key| {
            const property: Property = .{ .object = source, .key = key };
            if (!try self.propertyHas(property, true)) continue;
            const own = (try self.locateProperty(property, true)).?;
            try self.objectValuesPush(output, key, own.value, index, entries);
            index += 1;
        }
        return .{ .object = output };
    }

    const IntegrityOperation = enum { preventExtensions, isExtensible, seal, freeze, isSealed, isFrozen };

    fn objectIntegrity(self: *Parser, value: Value, operation: IntegrityOperation) Error!Value {
        if (value != .object) {
            if (value == .callable) return error.UnsupportedSyntax;
            return switch (operation) {
                .preventExtensions, .seal, .freeze => value,
                .isExtensible => .{ .boolean = false },
                .isSealed, .isFrozen => .{ .boolean = true },
            };
        }
        const owner = try self.ordinaryDescriptorTarget(value);
        const objects = &self.state.objects;
        switch (operation) {
            .preventExtensions => try objects.preventExtensions(owner),
            .seal, .freeze => try objects.setIntegrity(owner, operation == .freeze),
            .isExtensible => return .{ .boolean = try objects.extensible(owner) },
            .isSealed, .isFrozen => return .{ .boolean = try objects.hasIntegrity(owner, operation == .isFrozen) },
        }
        return value;
    }

    fn fixtureVerifyProperty(self: *Parser, args: []const Value, host: Host) Error!Value {
        const verdict = host.fixture_heap_verdict orelse return error.HostRejected;
        if (!verdict(host.ctx, args.len >= 3)) return error.HostRejected;
        if (args.len > 4 or args[1] != .string) return error.UnsupportedSyntax;
        const owner = try self.ordinaryDescriptorTarget(args[0]);
        const key = try self.propertyKey(args[1]);
        const objects = &self.state.objects;
        const before = try self.ownDescriptor(owner, key);
        if (args[2] == .undefined) {
            if (!verdict(host.ctx, before == null)) return error.HostRejected;
            return .{ .boolean = true };
        }
        if (!verdict(host.ctx, before != null)) return error.HostRejected;
        if (!verdict(host.ctx, args[2] != .null)) return error.HostRejected;
        if (!verdict(host.ctx, args[2] == .object)) return error.HostRejected;
        const original = before orelse unreachable;
        const expected = try self.ordinaryDescriptorTarget(args[2]);
        var slots: [heap.max_own_keys]heap.Key = undefined;
        const expected_keys = try objects.ownKeys(expected, false, &slots);
        for (expected_keys) |field| {
            if (field == .name and (std.mem.eql(u8, field.name.slice(), "get") or std.mem.eql(u8, field.name.slice(), "set")))
                return error.UnsupportedSyntax;
            const valid = field == .name and std.meta.stringToEnum(enum { value, writable, enumerable, configurable }, field.name.slice()) != null;
            if (!verdict(host.ctx, valid)) return error.HostRejected;
        }
        var restore = false;
        if (args.len == 4 and args[3] != .undefined and args[3] != .null) {
            const options = try self.ordinaryDescriptorTarget(args[3]);
            var options_keys: [heap.max_own_keys]heap.Key = undefined;
            for (try objects.ownKeys(options, false, &options_keys)) |setting| {
                if (setting != .name) return error.UnsupportedSyntax;
                if (std.mem.eql(u8, setting.name.slice(), "restore")) {
                    const flag = (try objects.get(options, setting)).?;
                    restore = flag.truthy();
                } else if (!std.mem.eql(u8, setting.name.slice(), "label")) return error.UnsupportedSyntax;
            }
        }
        const view = View{ .store = &self.state.bigints };
        var good = true;
        if (try objects.get(expected, try heap.Key.fromAscii("value"))) |value| {
            const observed = try self.propertyGet(.{ .object = owner, .key = key });
            if (!try view.same(value, original.value) or !try view.same(value, observed)) good = false;
        }
        if (try objects.get(expected, try heap.Key.fromAscii("enumerable"))) |flag| if (flag != .undefined) {
            if (flag != .boolean or flag.boolean != original.attributes.enumerable) {
                good = false;
            } else {
                var actual_keys: [heap.max_own_keys]heap.Key = undefined;
                var found = false;
                for (try objects.ownKeys(owner, true, &actual_keys)) |entry| if (entry.equal(key)) {
                    found = true;
                    break;
                };
                if (found != flag.boolean) good = false;
            }
        };
        if (try objects.get(expected, try heap.Key.fromAscii("writable"))) |flag| if (flag != .undefined) {
            if (flag != .boolean or flag.boolean != original.attributes.writable) {
                good = false;
            } else {
                const wrote = try self.fixtureProbeWrite(owner, key, key, original.value, null);
                if (wrote != flag.boolean) good = false;
            }
        };
        if (try objects.get(expected, try heap.Key.fromAscii("configurable"))) |flag| if (flag != .undefined) {
            if (flag != .boolean or flag.boolean != original.attributes.configurable) {
                good = false;
            } else {
                _ = try objects.delete(owner, key);
                if ((!try objects.has(owner, key)) != flag.boolean) good = false;
            }
        };
        if (!good and !verdict(host.ctx, false)) return error.HostRejected;
        if (restore) try self.applyOwnDescriptor(owner, key, .{
            .value = original.value,
            .writable = original.attributes.writable,
            .enumerable = original.attributes.enumerable,
            .configurable = original.attributes.configurable,
        });
        return .{ .boolean = true };
    }

    const DescriptorCheck = enum { verifyEqualTo, verifyWritable, verifyNotWritable, verifyEnumerable, verifyNotEnumerable, verifyConfigurable, verifyNotConfigurable };

    fn fixtureProbeWrite(self: *Parser, owner: heap.Ref, key: heap.Key, observed_at: heap.Key, old: ?Value, specified: ?Value) Error!bool {
        const objects = &self.state.objects;
        const array_length = key.isLength() and (try objects.kind(owner)) == .array;
        const prior = old orelse .undefined;
        const trial: Value = specified orelse switch (prior) {
            .number => |x| .{ .number = if (x <= 0 or array_length) (if (x == -std.math.inf(f64)) 0 else x + 1) else if (x < std.math.inf(f64)) x - 1 else 0 },
            .bigint => |ref| blk: {
                const a = try self.state.bigints.get(ref);
                const kind: bigint_core.Operator = if (!a.positive or a.limbs.len == 0 or
                    (a.limbs.len == 1 and a.limbs[0] == 0)) .add else .sub;
                break :blk .{ .bigint = try bigint_core.apply(&self.state.bigints, kind, a, bigint_core.one, &self.budget) };
            },
            else => .{ .string = try String.init(if (prior == .string and std.mem.eql(u8, prior.string.slice(), "unlikelyValue"))
                "unlikelyValue2"
            else
                "unlikelyValue") },
        };
        if (array_length) {
            if (trial != .number or !std.math.isFinite(trial.number) or trial.number < 0 or
                trial.number > 4294967295 or @trunc(trial.number) != trial.number) return error.UnsupportedSyntax;
            objects.setLength(owner, @intFromFloat(trial.number)) catch |err| switch (err) {
                error.PropertyNotWritable => {},
                else => return err,
            };
        } else objects.put(owner, key, trial) catch |err| switch (err) {
            error.PropertyNotWritable, error.ObjectNotExtensible => {},
            else => return err,
        };
        const view = View{ .store = &self.state.bigints };
        const wrote = try view.same(try self.propertyGet(.{ .object = owner, .key = observed_at }), trial);
        if (wrote) {
            if (array_length) {
                objects.setLength(owner, @intFromFloat(prior.number)) catch |err| switch (err) {
                    error.PropertyNotWritable => {},
                    else => return err,
                };
            } else if (old != null) {
                objects.put(owner, key, prior) catch |err| switch (err) {
                    error.PropertyNotWritable, error.ObjectNotExtensible => {},
                    else => return err,
                };
            } else _ = try objects.delete(owner, key);
        }
        return wrote;
    }

    fn fixtureDescriptorCheck(self: *Parser, kind: DescriptorCheck, args: []const Value, host: Host) Error!Value {
        const verdict = host.fixture_heap_verdict orelse return error.HostRejected;
        if (args.len < 2 or args[1] != .string or args.len > 4) return error.UnsupportedSyntax;
        const owner = try self.ordinaryDescriptorTarget(args[0]);
        const key = try self.propertyKey(args[1]);
        if (kind == .verifyEqualTo) {
            if (args.len != 3) return error.UnsupportedSyntax;
            const view = View{ .store = &self.state.bigints };
            if (!try view.same(try self.propertyGet(.{ .object = owner, .key = key }), args[2]))
                return self.raiseNativeException(.Test262Error);
            return .undefined;
        }
        const descriptor = try self.ownDescriptor(owner, key);
        const objects = &self.state.objects;
        switch (kind) {
            .verifyEqualTo => unreachable,
            .verifyWritable, .verifyNotWritable => {
                const desired = kind == .verifyWritable;
                const elsewhere = args.len > 2 and args[2].truthy();
                if (!elsewhere) {
                    const current = descriptor orelse return self.raiseNativeException(.TypeError);
                    if (!verdict(host.ctx, current.attributes.writable == desired)) return error.HostRejected;
                }
                const probe = if (elsewhere) try self.propertyKey(args[2]) else key;
                const old = if (descriptor) |d| d.value else null;
                const outcome = try self.fixtureProbeWrite(owner, key, probe, old, if (args.len > 3) args[3] else null);
                if (outcome != desired) return self.raiseNativeException(.Test262Error);
            },
            .verifyEnumerable, .verifyNotEnumerable => {
                const desired = kind == .verifyEnumerable;
                const current = descriptor orelse return self.raiseNativeException(.TypeError);
                if (!verdict(host.ctx, current.attributes.enumerable == desired)) return error.HostRejected;
                var keys: [heap.max_own_keys]heap.Key = undefined;
                var found = false;
                for (try objects.ownKeys(owner, true, &keys)) |entry| if (entry.equal(key)) {
                    found = true;
                    break;
                };
                if (found != desired) return self.raiseNativeException(.Test262Error);
            },
            .verifyConfigurable, .verifyNotConfigurable => {
                const desired = kind == .verifyConfigurable;
                const current = descriptor orelse return self.raiseNativeException(.TypeError);
                if (!verdict(host.ctx, current.attributes.configurable == desired)) return error.HostRejected;
                _ = try objects.delete(owner, key);
                if ((!try objects.has(owner, key)) != desired) return self.raiseNativeException(.Test262Error);
            },
        }
        return .undefined;
    }

    fn putOwn(self: *Parser, target: heap.Ref, key: heap.Key, value: Value) Error!void {
        try self.state.objects.put(target, key, value);
    }

    fn memberReference(self: *Parser, base: Value, count: usize, active: bool) Error!?Property {
        var receiver = base;
        for (0..count) |i| {
            try self.charge(active);
            const key = try self.nextPropertyKey(active);
            if (!active) continue;
            if (receiver != .object) return error.UnsupportedSyntax;
            const property: Property = .{ .object = receiver.object, .key = key };
            if (i + 1 == count) return property;
            receiver = try self.propertyGet(property);
        }
        return null;
    }

    fn arrayLiteral(self: *Parser, active: bool) Error!Value {
        const ref = if (active) try self.state.objects.create(.array) else undefined;
        var length: u32 = 0;
        while (self.tok.kind != .rbracket) {
            try self.charge(active);
            if (try self.eat(.comma)) {
                length += 1; // Elision grows length but creates no property.
                continue;
            }
            const value = try self.expression(1, active);
            if (active) try self.putOwn(ref, .{ .index = length }, value);
            length += 1;
            if (!try self.eat(.comma)) break;
        }
        _ = try self.need(.rbracket);
        if (!active) return .undefined;
        try self.state.objects.setLength(ref, length);
        return .{ .object = ref };
    }

    fn objectLiteral(self: *Parser, active: bool) Error!Value {
        const ref = if (active) try self.state.objects.create(.ordinary) else undefined;
        while (self.tok.kind != .rbrace) {
            try self.charge(active);
            const computed = try self.eat(.lbracket);
            const token = self.tok;
            const key: heap.Key = if (computed) blk: {
                const value = try self.expression(1, active);
                _ = try self.need(.rbracket);
                break :blk if (active) try self.propertyKey(value) else .{ .index = 0 };
            } else blk: {
                _ = try self.advance();
                const text = switch (token.kind) {
                    .text => try decode(token.bytes, self.tokens.strict),
                    .num => try toString(.{ .number = std.fmt.parseFloat(f64, token.bytes) catch return error.InvalidSyntax }),
                    .radix_num => try toString(.{ .number = parseRadix(token.bytes) }),
                    .legacy_octal => try toString(.{ .number = parseIntegerRadix(token.bytes, 3) }),
                    else => if (identifierName(token)) try String.init(token.bytes) else return error.UnsupportedSyntax,
                };
                break :blk try heap.Key.fromJsString(text.slice());
            };
            const value = if (try self.eat(.colon)) blk: {
                if (!computed and key == .name and std.mem.eql(u8, key.name.slice(), "__proto__"))
                    return error.UnsupportedSyntax;
                break :blk try self.expression(1, active);
            } else if (!computed and token.kind == .name and (self.tok.kind == .comma or self.tok.kind == .rbrace))
                if (active) try self.bindingValue(self.findBinding(token.bytes)) else .undefined
            else
                return error.UnsupportedSyntax;
            if (active) try self.putOwn(ref, key, value);
            if (!try self.eat(.comma)) break;
        }
        _ = try self.need(.rbrace);
        return if (active) .{ .object = ref } else .undefined;
    }

    fn arrayReceiver(self: *Parser, value: Value) Error!heap.Ref {
        return switch (value) {
            .undefined, .null => self.raiseNativeException(.TypeError),
            .object => value.object,
            .boolean, .number, .string => self.state.objects.createBox(value),
            else => error.UnsupportedSyntax,
        };
    }

    fn appendFrom(self: *Parser, target: heap.Ref, mapper: Value, this_arg: Value, index: u32, input: Value) Error!void {
        try self.charge(true);
        const arguments = [_]Value{ input, .{ .number = @floatFromInt(index) } };
        const value = if (mapper == .callable) try self.callFunction(mapper.callable, &arguments, this_arg) else input;
        try self.state.objects.put(target, .{ .index = index }, value);
    }

    fn arrayFrom(self: *Parser, source: Value, mapper: Value, this_arg: Value) Error!Value {
        if (mapper != .undefined and mapper != .callable) return self.raiseNative(.TypeError);
        if (source == .undefined or source == .null) return self.raiseNative(.TypeError);
        if (source == .callable) return error.UnsupportedSyntax;
        const boxed = if (source == .object) try self.state.objects.boxedPrimitive(source.object) else null;
        const string_source: ?String = if (source == .string) source.string else if (boxed != null and boxed.? == .string and try self.state.objects.prototype(source.object) == .standard)
            boxed.?.string
        else
            null;
        const output = try self.state.objects.create(.array);
        if (string_source) |text| {
            const view = std.unicode.Wtf8View.init(text.slice()) catch return error.InvalidString;
            var sequence = view.iterator();
            var index: u32 = 0;
            // Default string iteration uses Unicode code points; array-like
            // string indexed properties elsewhere remain UTF-16 code units.
            while (sequence.nextCodepointSlice()) |unit| : (index += 1) {
                try self.appendFrom(output, mapper, this_arg, index, .{ .string = try String.fromCanonical(unit) });
            }
        } else if (source == .object) {
            const iterator = (try self.state.objects.kind(source.object)) == .array and (try self.actualPrototypeRoots(source.object)).array;
            const raw_length = try self.propertyGet(.{ .object = source.object, .key = try heap.Key.fromAscii("length") });
            const length = @max(0, try arrayInteger(raw_length));
            if (length > 4294967295) return self.raiseNative(.RangeError);
            const snapshot: u32 = @intFromFloat(length);
            var index: u32 = 0;
            while (index < (if (iterator) try self.state.objects.length(source.object) else snapshot)) : (index += 1) {
                const element = (try self.arrayElement(source.object, index)) orelse .undefined;
                try self.appendFrom(output, mapper, this_arg, index, element);
            }
        }
        return .{ .object = output };
    }

    fn makeArray(self: *Parser, args: []const Value, numeric_length: bool) Error!Value {
        const ref = try self.state.objects.create(.array);
        if (numeric_length and args.len == 1 and args[0] == .number) {
            const length = args[0].number;
            if (!std.math.isFinite(length) or length < 0 or length > 4294967295 or @trunc(length) != length)
                return error.InvalidArrayLength;
            try self.state.objects.setLength(ref, @intFromFloat(length));
        } else {
            for (args, 0..) |arg, i| try self.state.objects.put(ref, .{ .index = @intCast(i) }, arg);
        }
        return .{ .object = ref };
    }

    const ArrayMember = enum {
        at,
        indexOf,
        lastIndexOf,
        includes,
        slice,
        concat,
        join,
        toString,
        push,
        pop,
        shift,
        unshift,
        reverse,
        fill,
        copyWithin,
        map,
        filter,
        reduce,
        reduceRight,
        every,
        some,
        forEach,
        find,
        findIndex,
        findLast,
        findLastIndex,
        splice,
        toSpliced,
        toReversed,
        with,
        sort,
        toSorted,
        flat,
        flatMap,
    };

    fn arrayInteger(value: Value) Error!f64 {
        if (value == .object or value == .callable) return error.UnsupportedSyntax;
        if (value == .bigint) return error.BigIntTypeError;
        const n = toNumber(value);
        return if (std.math.isNan(n)) 0 else @trunc(n);
    }

    fn arrayClamp(value: Value, length: u32) Error!u32 {
        const n = try arrayInteger(value);
        const end: f64 = @floatFromInt(length);
        return @intFromFloat(if (n < 0) @max(end + n, 0) else @min(n, end));
    }

    fn putElement(self: *Parser, owner: heap.Ref, index: u32, value: ?Value) Error!void {
        if (value) |item| {
            try self.state.objects.put(owner, .{ .index = index }, item);
        } else {
            _ = try self.state.objects.delete(owner, .{ .index = index });
        }
    }

    fn arrayElement(self: *Parser, receiver: heap.Ref, index: u32) Error!?Value {
        const property: Property = .{ .object = receiver, .key = .{ .index = index } };
        if (try self.locateProperty(property, false)) |present| return present.value;
        return null;
    }

    fn appendArrayRange(self: *Parser, result: heap.Ref, source: heap.Ref, begin: u32, end: u32, offset: u32) Error!u32 {
        if (end < begin) return offset;
        const final = std.math.add(u32, offset, end - begin) catch return error.InvalidArrayLength;
        var i = begin;
        while (i < end) : (i += 1) {
            try self.charge(true);
            if (try self.arrayElement(source, i)) |value|
                try self.state.objects.put(result, .{ .index = (i - begin) + offset }, value);
        }
        try self.state.objects.setLength(result, final);
        return final;
    }

    fn plainIndexedPrototype(self: *Parser, ref: heap.Ref) Error!bool {
        var parent = try self.nextPrototype(ref);
        for (0..heap.max_objects + 1) |_| {
            const current = parent orelse return true;
            var scratch: [heap.max_properties + 1]heap.Key = undefined;
            for (try self.state.objects.ownKeys(current, false, &scratch)) |key| {
                if (key == .index) {
                    const item = try self.ownDescriptor(current, key);
                    if (item != null and !item.?.attributes.writable) return false;
                }
            }
            parent = try self.nextPrototype(current);
            try self.charge(true);
        }
        return error.DepthLimit;
    }

    fn arrayMember(self: *Parser, receiver: heap.Ref, method: ArrayMember, args: []const Value) Error!Value {
        const objects = &self.state.objects;
        const is_array = try objects.kind(receiver) == .array;
        if (is_array) switch (method) {
            .push, .pop, .shift, .unshift, .reverse, .fill, .copyWithin, .sort, .splice => if (!try objects.plainArrayMutation(receiver) or !try self.plainIndexedPrototype(receiver)) return error.UnsupportedSyntax,
            else => {},
        };
        const length = if (is_array)
            try objects.length(receiver)
        else blk: {
            switch (method) {
                .at, .indexOf, .lastIndexOf, .includes, .slice, .join, .map, .filter, .reduce, .reduceRight, .every, .some, .forEach, .find, .findIndex, .findLast, .findLastIndex, .toSpliced, .toReversed, .with, .toSorted, .flat, .flatMap => {},
                else => return error.UnsupportedSyntax,
            }
            const raw_length = try self.propertyGet(.{ .object = receiver, .key = try heap.Key.fromAscii("length") });
            const n = @max(try arrayInteger(raw_length), 0);
            if (n > 4294967295) return error.UnsupportedSyntax;
            break :blk @as(u32, @intFromFloat(n));
        };
        if ((method == .slice or method == .concat or method == .map or method == .filter or
            method == .splice or method == .flat or method == .flatMap) and is_array and
            try objects.get(receiver, try heap.Key.fromAscii("constructor")) != null)
            return error.UnsupportedSyntax; // Custom ArraySpeciesCreate is not in scope.
        const end: f64 = @floatFromInt(length);
        const first: Value = if (args.len > 0) args[0] else .undefined;
        const second: Value = if (args.len > 1) args[1] else .undefined;
        switch (method) {
            .splice, .toSpliced => return self.arraySplice(receiver, method == .toSpliced, length, args),
            .toReversed, .with => return self.arrayDenseCopy(receiver, method, length, first, second),
            .sort, .toSorted => return self.arraySort(receiver, method == .toSorted, length, first),
            .flat, .flatMap => return self.arrayFlat(receiver, method, length, first, second),
            .map, .filter, .reduce, .reduceRight, .every, .some, .forEach, .find, .findIndex, .findLast, .findLastIndex => return self.arrayCallbacks(receiver, method, length, args),
            .at => {
                const n = try arrayInteger(first);
                const index = if (n < 0) end + n else n;
                if (index < 0 or index >= end) return .undefined;
                return try self.arrayElement(receiver, @intFromFloat(index)) orelse .undefined;
            },
            .indexOf, .includes, .lastIndexOf => {
                const not_found: Value = if (method == .includes) .{ .boolean = false } else .{ .number = -1 };
                if (length == 0) return not_found;
                const backward = method == .lastIndexOf;
                const n: f64 = if (backward and args.len < 2) end - 1 else try arrayInteger(second);
                const initial = if (n < 0) end + n else n;
                if ((backward and initial < 0) or (!backward and initial >= end)) return not_found;
                var index: u32 = @intFromFloat(@min(@max(initial, 0), end - 1));
                while (index < length) {
                    try self.charge(true);
                    const value = try self.arrayElement(receiver, index);
                    if (value != null or method == .includes) {
                        const element: Value = value orelse .undefined;
                        const equal = if (method == .includes and element == .number and first == .number and
                            std.math.isNan(element.number) and std.math.isNan(first.number))
                            true
                        else
                            (try self.bin(.eq, element, first)).boolean;
                        if (equal) return if (method == .includes) .{ .boolean = true } else .{ .number = @floatFromInt(index) };
                    }
                    if (backward) {
                        if (index == 0) break;
                        index -= 1;
                    } else index += 1;
                }
                return not_found;
            },
            .slice => {
                const begin = try arrayClamp(first, length);
                const finish = if (second == .undefined) length else try arrayClamp(second, length);
                const result = try objects.create(.array);
                _ = try self.appendArrayRange(result, receiver, begin, finish, 0);
                return .{ .object = result };
            },
            .concat => {
                const result = try objects.create(.array);
                var added = try self.appendArrayRange(result, receiver, 0, length, 0);
                for (args) |item| {
                    if (item == .object and try objects.kind(item.object) == .array) {
                        added = try self.appendArrayRange(result, item.object, 0, try objects.length(item.object), added);
                    } else {
                        if (added == std.math.maxInt(u32)) return error.InvalidArrayLength;
                        try objects.put(result, .{ .index = added }, item);
                        added += 1;
                    }
                }
                return .{ .object = result };
            },
            .join, .toString => {
                if (method == .toString and try objects.get(receiver, try heap.Key.fromAscii("join")) != null)
                    return error.UnsupportedSyntax;
                const separator = if (method == .toString or first == .undefined) try String.init(",") else try self.jsString(first);
                var output: String = .{};
                var i: u32 = 0;
                while (i < length) : (i += 1) {
                    try self.charge(true);
                    if (i != 0) try output.append(separator.slice());
                    const element = (try self.arrayElement(receiver, i)) orelse continue;
                    if (element == .undefined or element == .null) continue;
                    const text = try self.jsString(element);
                    try output.append(text.slice());
                }
                return .{ .string = output };
            },
            .push, .unshift => {
                const extra: u32 = @intCast(args.len);
                const new_length = std.math.add(u32, length, extra) catch return error.InvalidArrayLength;
                if (method == .unshift and extra != 0) {
                    var i = length;
                    while (i != 0) {
                        i -= 1;
                        try self.charge(true);
                        try self.putElement(receiver, i + extra, try self.arrayElement(receiver, i));
                    }
                }
                const from = if (method == .push) length else 0;
                for (args, 0..) |item, i| try objects.put(receiver, .{ .index = from + @as(u32, @intCast(i)) }, item);
                try objects.setLength(receiver, new_length);
                return .{ .number = @floatFromInt(new_length) };
            },
            .pop, .shift => {
                if (length == 0) return .undefined;
                const value = (try self.arrayElement(receiver, if (method == .pop) length - 1 else 0)) orelse .undefined;
                if (method == .shift) {
                    var i: u32 = 1;
                    while (i < length) : (i += 1) {
                        try self.charge(true);
                        try self.putElement(receiver, i - 1, try self.arrayElement(receiver, i));
                    }
                }
                try objects.setLength(receiver, length - 1);
                return value;
            },
            .reverse => {
                for (0..length / 2) |pair| {
                    try self.charge(true);
                    const i: u32 = @intCast(pair);
                    const j = length - i - 1;
                    const a = try self.arrayElement(receiver, i);
                    const b = try self.arrayElement(receiver, j);
                    if (a == null and b != null) {
                        try self.putElement(receiver, j, null);
                        try self.putElement(receiver, i, b);
                    } else {
                        try self.putElement(receiver, i, b);
                        try self.putElement(receiver, j, a);
                    }
                }
                return .{ .object = receiver };
            },
            .fill => {
                const third: Value = if (args.len > 2) args[2] else .undefined;
                const begin = try arrayClamp(second, length);
                const finish = if (third == .undefined) length else try arrayClamp(third, length);
                var i = begin;
                while (i < finish) : (i += 1) {
                    try self.charge(true);
                    try objects.put(receiver, .{ .index = i }, first);
                }
                return .{ .object = receiver };
            },
            .copyWithin => {
                const target = try arrayClamp(first, length);
                const begin = try arrayClamp(second, length);
                const third: Value = if (args.len > 2) args[2] else .undefined;
                const finish = if (third == .undefined) length else try arrayClamp(third, length);
                const count = @min(finish -| begin, length - target);
                const backward = begin < target and target - begin < count;
                for (0..count) |i| {
                    try self.charge(true);
                    const offset: u32 = if (backward) count - @as(u32, @intCast(i)) - 1 else @intCast(i);
                    try self.putElement(receiver, target + offset, try self.arrayElement(receiver, begin + offset));
                }
                return .{ .object = receiver };
            },
        }
    }

    fn arraySplice(self: *Parser, receiver: heap.Ref, copy: bool, length: u32, args: []const Value) Error!Value {
        const first: Value = if (args.len > 0) args[0] else .undefined;
        const begin = try arrayClamp(first, length);
        const available = length - begin;
        const deleting: u32 = switch (args.len) {
            0 => 0,
            1 => available,
            else => @intFromFloat(@min(@max(try arrayInteger(args[1]), 0), @as(f64, @floatFromInt(available)))),
        };
        const items = if (args.len > 2) args[2..] else &[_]Value{};
        const insert: u32 = @intCast(items.len);
        const new_len = std.math.add(u32, length - deleting, insert) catch return self.raiseNative(.RangeError);
        const objects = &self.state.objects;
        const result = try objects.create(.array);
        if (copy) {
            for (0..new_len) |n| {
                try self.charge(true);
                const i: u32 = @intCast(n);
                const value: Value = if (i < begin)
                    (try self.arrayElement(receiver, i)) orelse .undefined
                else if (i < begin + insert)
                    items[i - begin]
                else
                    (try self.arrayElement(receiver, i - insert + deleting)) orelse .undefined;
                try objects.put(result, .{ .index = i }, value);
            }
        } else {
            _ = try self.appendArrayRange(result, receiver, begin, begin + deleting, 0);
            const remaining = length - begin - deleting;
            if (insert != deleting) {
                for (0..remaining) |seq| {
                    try self.charge(true);
                    const step: u32 = @intCast(seq);
                    const offset = if (insert > deleting) remaining - step - 1 else step;
                    try self.putElement(receiver, begin + insert + offset, try self.arrayElement(receiver, begin + deleting + offset));
                }
            }
            for (items, 0..) |value, n| try self.putElement(receiver, begin + @as(u32, @intCast(n)), value);
            try objects.setLength(receiver, new_len);
        }
        return .{ .object = result };
    }

    fn arrayDenseCopy(self: *Parser, receiver: heap.Ref, method: ArrayMember, length: u32, first: Value, second: Value) Error!Value {
        const index: ?u32 = if (method == .with) blk: {
            const relative = try arrayInteger(first);
            const end: f64 = @floatFromInt(length);
            const real = if (relative < 0) end + relative else relative;
            if (real < 0 or real >= end) return self.raiseNative(.RangeError);
            break :blk @intFromFloat(real);
        } else null;
        const result = try self.state.objects.create(.array);
        for (0..length) |n| {
            try self.charge(true);
            const i: u32 = @intCast(n);
            const from = if (method == .toReversed) length - i - 1 else i;
            const value = if (index == i) second else (try self.arrayElement(receiver, from)) orelse .undefined;
            try self.state.objects.put(result, .{ .index = i }, value);
        }
        return .{ .object = result };
    }

    fn arraySortLess(self: *Parser, a: Value, b: Value, comparator: Value) Error!bool {
        try self.charge(true);
        if (a == .undefined and b == .undefined) return false;
        if (a == .undefined or b == .undefined) return b == .undefined;
        if (comparator == .callable) {
            const args = [_]Value{ a, b };
            const decision = try self.callFunction(comparator.callable, &args, .undefined);
            if (decision == .bigint or decision == .callable) {
                _ = try self.raiseNative(.TypeError);
                unreachable;
            }
            return try self.convertedNumber(decision) < 0;
        }
        return (try stringOrder(try self.jsString(a), try self.jsString(b))) == .lt;
    }

    fn arraySort(self: *Parser, receiver: heap.Ref, copy: bool, length: u32, comparator: Value) Error!Value {
        if (comparator != .undefined and comparator != .callable) return self.raiseNative(.TypeError);
        // Precollect before running a comparator; a comparator is allowed to
        // mutate the receiver. Reordering does not read a changed element.
        const max_sort_values = 64;
        var values: [max_sort_values]Value = undefined;
        var present: usize = 0;
        for (0..length) |n| {
            try self.charge(true);
            const value = try self.arrayElement(receiver, @intCast(n));
            if (value != null or copy) {
                if (present == values.len) return error.PropertyLimit;
                values[present] = value orelse .undefined;
                present += 1;
            }
        }
        // Stable bounded insertion sort avoids delegated or opaque comparison.
        for (values[0..present], 0..) |value, i| {
            var j = i;
            while (j > 0 and try self.arraySortLess(value, values[j - 1], comparator)) : (j -= 1)
                values[j] = values[j - 1];
            values[j] = value;
        }
        const result = if (copy) try self.state.objects.create(.array) else receiver;
        for (values[0..present], 0..) |value, i| try self.putElement(result, @intCast(i), value);
        if (!copy) {
            for (present..length) |i| {
                try self.charge(true);
                try self.putElement(result, @intCast(i), null);
            }
        }
        return .{ .object = result };
    }

    fn flattenItem(self: *Parser, result: heap.Ref, value: Value, count: *u32, nesting: usize, depth: f64) Error!void {
        try self.charge(true);
        if (depth > 0 and value == .object and try self.state.objects.kind(value.object) == .array) {
            if (nesting >= max_depth) return error.DepthLimit;
            const length = try self.state.objects.length(value.object);
            for (0..length) |i| {
                try self.charge(true);
                if (try self.arrayElement(value.object, @intCast(i))) |inner| {
                    try self.flattenItem(result, inner, count, nesting + 1, depth - 1);
                }
            }
        } else {
            try self.putElement(result, count.*, value);
            count.* += 1;
        }
    }

    fn arrayFlat(self: *Parser, receiver: heap.Ref, method: ArrayMember, length: u32, first: Value, second: Value) Error!Value {
        if (method == .flatMap and first != .callable) return self.raiseNative(.TypeError);
        const depth = if (method == .flatMap or first == .undefined) 1 else @max(0, try arrayInteger(first));
        const result = try self.state.objects.create(.array);
        var count: u32 = 0;
        for (0..length) |i| {
            try self.charge(true);
            const element = (try self.arrayElement(receiver, @intCast(i))) orelse continue;
            const args = [_]Value{ element, .{ .number = @floatFromInt(i) }, .{ .object = receiver } };
            const value = if (method == .flatMap) try self.callFunction(first.callable, &args, second) else element;
            try self.flattenItem(result, value, &count, 0, depth);
        }
        return .{ .object = result };
    }

    fn arrayCallbacks(self: *Parser, receiver: heap.Ref, method: ArrayMember, length: u32, args: []const Value) Error!Value {
        if (args.len == 0 or args[0] != .callable) return self.raiseNative(.TypeError);
        const ref = args[0].callable;
        if (ref.epoch != 0) _ = try self.getClosure(ref);
        const reducing = method == .reduce or method == .reduceRight;
        const backward = method == .reduceRight or method == .findLast or method == .findLastIndex;
        const visits_holes = method == .find or method == .findIndex or method == .findLast or method == .findLastIndex;
        const second: Value = if (args.len > 1) args[1] else .undefined;
        var accumulated: ?Value = if (reducing and args.len > 1) second else null;
        const objects = &self.state.objects;
        const result = if (method == .map or method == .filter) try objects.create(.array) else null;
        if (method == .map) try objects.setLength(result.?, length);
        var written: u32 = 0;
        for (0..length) |step| {
            try self.charge(true);
            const offset: u32 = @intCast(step);
            const i = if (backward) length - offset - 1 else offset;
            const present = try self.arrayElement(receiver, i);
            if (!visits_holes and present == null) continue;
            const value: Value = present orelse .undefined;
            const index: Value = .{ .number = @floatFromInt(i) };
            const source: Value = .{ .object = receiver };
            if (reducing) {
                if (accumulated) |accumulator| {
                    const arguments = [_]Value{ accumulator, value, index, source };
                    accumulated = try self.callFunction(ref, &arguments, .undefined);
                } else accumulated = value;
                continue;
            }
            const arguments = [_]Value{ value, index, source };
            const returned = try self.callFunction(ref, &arguments, second);
            switch (method) {
                .map => try objects.put(result.?, .{ .index = i }, returned),
                .filter => if (returned.truthy()) {
                    try objects.put(result.?, .{ .index = written }, value);
                    written += 1;
                },
                .every => if (!returned.truthy()) return .{ .boolean = false },
                .some => if (returned.truthy()) return .{ .boolean = true },
                .find, .findLast => if (returned.truthy()) return value,
                .findIndex, .findLastIndex => if (returned.truthy()) return index,
                .forEach => {},
                else => unreachable,
            }
        }
        return switch (method) {
            .map, .filter => .{ .object = result.? },
            .every => .{ .boolean = true },
            .some => .{ .boolean = false },
            .find, .findLast, .forEach => .undefined,
            .findIndex, .findLastIndex => .{ .number = -1 },
            .reduce, .reduceRight => if (accumulated) |value| value else self.raiseNative(.TypeError),
            else => unreachable,
        };
    }

    fn applyArguments(self: *Parser, list: Value, storage: *[max_args]Value) Error![]const Value {
        if (list == .undefined or list == .null) return storage[0..0];
        if (list != .object) return self.raiseNativeException(.TypeError);
        const size = try self.propertyGet(.{ .object = list.object, .key = try heap.Key.fromAscii("length") });
        const n = @max(0, try arrayInteger(size));
        if (n > storage.len) return error.ArgumentLimit;
        const count: usize = @intFromFloat(n);
        for (storage[0..count], 0..) |*arg, index|
            arg.* = (try self.arrayElement(list.object, @intCast(index))) orelse .undefined;
        return storage[0..count];
    }

    fn arrayMethodLength(method: ArrayMember) f64 {
        return switch (method) {
            .pop, .shift, .reverse, .toString, .toReversed, .flat => 0,
            .slice, .copyWithin, .splice, .toSpliced, .with => 2,
            else => 1,
        };
    }

    fn valuePostfix(self: *Parser, base: Value, active: bool) Error!Value {
        var receiver = base;
        while (self.tok.kind == .dot or self.tok.kind == .lbracket or self.tok.kind == .lparen) {
            if (try self.eat(.lparen)) {
                var arguments: [max_args]Value = undefined;
                const args = try self.callArgs(&arguments, active);
                if (active) {
                    if (receiver != .callable) return error.InvalidOperands;
                    const ref = receiver.callable;
                    receiver = try self.callFunction(ref, args, .undefined);
                }
                continue;
            }
            if (self.tok.kind == .dot and (!active or receiver == .string)) {
                const location = self.mark();
                _ = try self.advance();
                if (std.meta.stringToEnum(StringMember, self.tok.bytes)) |method| {
                    _ = try self.advance();
                    if (method == .length or self.tok.kind == .lparen) {
                        receiver = try self.stringMember(receiver, method, active);
                        continue;
                    }
                }
                self.rewind(location);
            }
            try self.charge(active);
            const key = try self.nextPropertyKey(active);
            if (self.tok.kind == .lparen) {
                if (active and key == .name) primitive: {
                    const unboxed = if (receiver == .object)
                        (try self.state.objects.boxedPrimitive(receiver.object)) orelse break :primitive
                    else
                        receiver;
                    const kind: BoxConstructor = switch (unboxed) {
                        .number => .Number,
                        .boolean => .Boolean,
                        .string => .String,
                        else => break :primitive,
                    };
                    const method_name = key.name.slice();
                    if (kind == .Number) {
                        if (std.meta.stringToEnum(number_decimal.Mode, method_name)) |method| {
                            if (receiver == .object and try self.state.objects.get(receiver.object, key) != null)
                                return error.UnsupportedSyntax;
                            _ = try self.advance();
                            var primitive_args: [max_args]Value = undefined;
                            const args = try self.callArgs(&primitive_args, true);
                            receiver = try self.numberDecimalMethod(receiver, method, args);
                            continue;
                        }
                    }
                    if (std.meta.stringToEnum(BoxMethod, method_name)) |method| {
                        if (receiver == .object and try self.state.objects.get(receiver.object, key) != null)
                            return error.UnsupportedSyntax;
                        _ = try self.advance();
                        var primitive_args: [max_args]Value = undefined;
                        const args = try self.callArgs(&primitive_args, true);
                        receiver = try self.primitiveBoxMethod(kind, receiver, method, args);
                        continue;
                    }
                    if (receiver == .object and kind == .String) {
                        if (std.meta.stringToEnum(StringMember, method_name)) |method| {
                            if (method == .length or try self.state.objects.get(receiver.object, key) != null)
                                return error.UnsupportedSyntax;
                            const converted = try self.boxedCoercion(receiver, .string);
                            receiver = try self.stringMember(converted, method, true);
                            continue;
                        }
                    }
                }
                if (active and receiver == .object and key == .name and
                    std.mem.eql(u8, key.name.slice(), "toString"))
                {
                    if (try self.state.objects.errorClass(receiver.object)) |class| {
                        if (try self.state.objects.get(receiver.object, key) != null) return error.UnsupportedSyntax;
                        _ = try self.advance();
                        var arguments: [max_args]Value = undefined;
                        _ = try self.callArgs(&arguments, true);
                        const converted = try self.errorString(receiver.object, class);
                        receiver = .{ .string = converted };
                        continue;
                    }
                }
                if (active and receiver == .object) {
                    const ref = receiver.object;
                    const located = try self.locateProperty(.{ .object = ref, .key = key }, false);
                    const member: ?Value = if (located) |present| present.value else try self.standardMember(.{ .object = ref, .key = key });
                    if (member) |value| {
                        if (value != .callable) return error.UnsupportedSyntax;
                        _ = try self.advance();
                        var arguments: [max_args]Value = undefined;
                        const args = try self.callArgs(&arguments, true);
                        receiver = try self.callFunction(value.callable, args, .{ .object = ref });
                        continue;
                    }
                }
                if (active and receiver == .callable and key == .name and
                    (std.mem.eql(u8, key.name.slice(), "call") or std.mem.eql(u8, key.name.slice(), "apply")))
                {
                    const ref = receiver.callable;
                    _ = try self.advance();
                    var arguments: [max_args]Value = undefined;
                    const args = try self.callArgs(&arguments, true);
                    const this_arg: Value = if (args.len > 0) args[0] else .undefined;
                    if (std.mem.eql(u8, key.name.slice(), "apply")) {
                        var storage: [max_args]Value = undefined;
                        const list = try self.applyArguments(if (args.len > 1) args[1] else .undefined, &storage);
                        receiver = try self.callFunction(ref, list, this_arg);
                    } else receiver = try self.callFunction(ref, if (args.len > 0) args[1..] else args, this_arg);
                    continue;
                }
                if (active) return if (receiver == .object or receiver == .string) error.UnsupportedSyntax else error.InvalidOperands;
                _ = try self.advance();
                var arguments: [max_args]Value = undefined;
                _ = try self.callArgs(&arguments, false);
            } else if (active) {
                if (receiver == .object) {
                    const ref = receiver.object;
                    receiver = try self.propertyGet(.{ .object = ref, .key = key });
                } else if (receiver == .callable and key == .name) {
                    if (receiver.callable.errorClass()) |class| {
                        if (key.isLength()) {
                            receiver = .{ .number = 1 };
                        } else if (std.mem.eql(u8, key.name.slice(), "name")) {
                            receiver = .{ .string = try String.init(@tagName(class)) };
                        } else return error.UnsupportedSyntax;
                        continue;
                    }
                    if (receiver.callable.methodAs(ObjectIntrinsic, CallableRef.object_native_base)) |native| {
                        if (key.isLength()) {
                            receiver = .{ .number = 1 };
                        } else if (std.mem.eql(u8, key.name.slice(), "name")) {
                            receiver = .{ .string = try String.init(@tagName(native)) };
                        } else if (std.mem.eql(u8, key.name.slice(), "prototype") and (native == .Object or native == .Array)) {
                            receiver = .{ .object = try self.prototypeRoot(if (native == .Object) .ordinary else .array) };
                        } else return error.UnsupportedSyntax;
                        continue;
                    }
                    if (receiver.callable.methodAs(ArrayMember, CallableRef.array_native_base)) |native| {
                        if (key.isLength()) {
                            receiver = .{ .number = arrayMethodLength(native) };
                        } else if (std.mem.eql(u8, key.name.slice(), "name")) {
                            receiver = .{ .string = try String.init(@tagName(native)) };
                        } else return error.UnsupportedSyntax;
                        continue;
                    }
                    const func = (try self.getClosure(receiver.callable)).function;
                    if (key.isLength()) {
                        receiver = .{ .number = @floatFromInt(func.formal_length) };
                    } else if (std.mem.eql(u8, key.name.slice(), "name")) {
                        receiver = .{ .string = try String.init(func.name) };
                    } else return error.UnsupportedSyntax;
                } else if (receiver == .string and key == .index) {
                    const unit = string_units.charAt(receiver.string.slice(), key.index) catch return error.InvalidString;
                    receiver = if (unit) |u| .{ .string = try String.fromCanonical(u.slice()) } else .undefined;
                } else if (receiver == .string and key.isLength()) {
                    const len = string_units.length(receiver.string.slice()) catch return error.InvalidString;
                    receiver = .{ .number = @floatFromInt(len) };
                } else return error.InvalidOperands;
            }
        }
        return if (active) receiver else .undefined;
    }

    fn callArgs(self: *Parser, args: *[max_args]Value, active: bool) Error![]const Value {
        var count: usize = 0;
        if (self.tok.kind != .rparen) {
            while (true) {
                if (count == args.len) return error.ArgumentLimit;
                args[count] = try self.expression(1, active);
                count += 1;
                if (!try self.eat(.comma)) break;
            }
        }
        _ = try self.need(.rparen);
        return args[0..count];
    }

    fn stringMember(self: *Parser, base: Value, member: StringMember, active: bool) Error!Value {
        try self.charge(active);
        var arg_buf: [max_args]Value = undefined;
        const args = if (member == .length)
            &[_]Value{}
        else blk: {
            _ = try self.need(.lparen);
            break :blk try self.callArgs(&arg_buf, active);
        };
        if (!active) return .undefined;
        if (base != .string) return error.InvalidOperands;
        return self.stringMethod(base.string, member, args);
    }

    fn stringMethod(self: *Parser, text: String, member: StringMember, args: []const Value) Error!Value {
        const base: Value = .{ .string = text };
        const raw = text.slice();
        if (member == .toString or member == .valueOf) return base;
        const first: Value = if (args.len > 0) args[0] else .undefined;
        switch (member) {
            .toLowerCase, .toUpperCase => {
                if (raw.len > self.budget) return error.WorkLimit;
                self.budget -= raw.len;
                var output: String = .{};
                output.len = unicode_case.convert(raw, &output.buf, if (member == .toLowerCase) .lower else .upper) catch |failure| switch (failure) {
                    error.InvalidEncoding => return error.InvalidString,
                    error.Bounds => return error.StringLimit,
                };
                return .{ .string = output };
            },
            .isWellFormed => return .{ .boolean = std.unicode.utf8ValidateSlice(raw) },
            .toWellFormed => {
                if (std.unicode.utf8ValidateSlice(raw)) return base;
                var result = base.string;
                std.unicode.wtf8ToUtf8Lossy(result.buf[0..result.len], raw) catch return error.InvalidString;
                return .{ .string = result };
            },
            .padStart, .padEnd => {
                if (first == .bigint) return self.stringFailure(.TypeError);
                if (first == .object) return error.UnsupportedSyntax;
                const n = toNumber(first);
                const units = string_units.length(raw) catch return error.InvalidString;
                const goal = if (std.math.isNan(n) or n < 0) 0 else @trunc(n);
                if (goal <= @as(f64, @floatFromInt(units))) return base;
                const fill: Value = if (args.len > 1) args[1] else .undefined;
                const pad = if (fill == .undefined) try String.init(" ") else try self.jsString(fill);
                if (pad.len == 0) return base;
                if (goal > max_string) return error.StringLimit;
                const count = @as(usize, @intFromFloat(goal)) - units;
                var original: [max_string]u16 = undefined;
                const pad_count = std.unicode.wtf8ToWtf16Le(&original, pad.slice()) catch return error.InvalidString;
                var expanded: [max_string]u16 = undefined;
                for (expanded[0..count], 0..) |*slot, i| {
                    try self.charge(true);
                    slot.* = original[i % pad_count];
                }
                var encoded: String = .{};
                encoded.len = string_units.fromUtf16Le(&encoded.buf, expanded[0..count]) catch |err| switch (err) {
                    error.OutputLimit => return error.StringLimit,
                    error.InvalidUtf8 => return error.InvalidString,
                };
                if (member == .padStart) {
                    try encoded.append(raw);
                    return .{ .string = encoded };
                }
                var result = base.string;
                try result.append(encoded.slice());
                return .{ .string = result };
            },
            .at, .charAt, .charCodeAt, .codePointAt => {
                const units = string_units.length(raw) catch return error.InvalidString;
                const i = (try stringIndex(first, units, member == .at)) orelse
                    return switch (member) {
                        .charAt => .{ .string = .{} },
                        .charCodeAt => .{ .number = std.math.nan(f64) },
                        else => .undefined,
                    };
                return switch (member) {
                    .at, .charAt => blk: {
                        const unit = (string_units.charAt(raw, i) catch return error.InvalidString) orelse unreachable;
                        break :blk .{ .string = try String.fromCanonical(unit.slice()) };
                    },
                    .charCodeAt => .{ .number = @floatFromInt((string_units.unitAt(raw, i) catch return error.InvalidString) orelse unreachable) },
                    .codePointAt => .{ .number = @floatFromInt((string_units.pointAt(raw, i) catch return error.InvalidString) orelse unreachable) },
                    else => unreachable,
                };
            },
            .concat => {
                var joined = base.string;
                for (args) |arg| {
                    try self.charge(true);
                    const append = try self.jsString(arg);
                    try joined.append(append.slice());
                }
                return .{ .string = joined };
            },
            .repeat => {
                if (first == .bigint) return error.BigIntTypeError;
                if (first == .object or first == .callable) return error.UnsupportedSyntax;
                const n = toNumber(first);
                const count = if (std.math.isNan(n)) 0 else @trunc(n);
                // The primitive profile does not expose an implicit RangeError
                // value for invalid counts; keep that boundary distinct from
                // the finite local storage limit.
                if (count < 0 or !std.math.isFinite(count)) return error.InvalidOperands;
                if (raw.len == 0 or count == 0) return .{ .string = .{} };
                if (count > @as(f64, @floatFromInt(max_string / raw.len))) return error.StringLimit;
                var result: String = .{};
                for (0..@as(usize, @intFromFloat(count))) |_| {
                    try self.charge(true);
                    try result.append(raw);
                }
                return .{ .string = result };
            },
            else => {},
        }
        if (member == .trim or member == .trimStart or member == .trimEnd or member == .trimLeft or member == .trimRight) {
            const clean = switch (member) {
                .trim => trimNumber(raw),
                .trimStart, .trimLeft => trimStart(raw),
                .trimEnd, .trimRight => trimEnd(raw),
                else => unreachable,
            };
            return .{ .string = try String.fromCanonical(clean) };
        }
        var hay_storage: [max_string]u16 = undefined;
        const hay_len = std.unicode.wtf8ToWtf16Le(&hay_storage, raw) catch return error.InvalidString;
        const hay = hay_storage[0..hay_len];
        if (member == .length) return .{ .number = @floatFromInt(hay.len) };
        const second: Value = if (args.len > 1) args[1] else .undefined;
        if (member == .split) return self.splitString(hay, first, second);
        if (member == .replace or member == .replaceAll) return self.replaceString(hay, first, second, member == .replaceAll);
        if (member == .substr) {
            const begin = try stringPosition(first, hay.len, true, false);
            const count = if (second == .undefined) hay.len - begin else try stringPosition(second, hay.len - begin, false, false);
            return .{ .string = try fromUnits(hay[begin..][0..count]) };
        }
        if (member == .slice or member == .substring) {
            const is_slice = member == .slice;
            var begin = try stringPosition(first, hay.len, is_slice, false);
            var end = if (second == .undefined) hay.len else try stringPosition(second, hay.len, is_slice, false);
            if (end < begin) {
                if (is_slice) end = begin else std.mem.swap(usize, &begin, &end);
            }
            var result: String = .{};
            result.len = string_units.fromUtf16Le(&result.buf, hay[begin..end]) catch |err| switch (err) {
                error.OutputLimit => return error.StringLimit,
                error.InvalidUtf8 => return error.InvalidString,
            };
            return .{ .string = result };
        }
        const term = try self.jsString(first);
        var needle_storage: [max_string]u16 = undefined;
        const needle_len = std.unicode.wtf8ToWtf16Le(&needle_storage, term.slice()) catch return error.InvalidString;
        const needle = needle_storage[0..needle_len];
        const pos = if (member == .endsWith and second == .undefined)
            hay.len
        else
            try stringPosition(second, hay.len, false, member == .lastIndexOf);
        if (member == .startsWith or member == .endsWith) {
            if (member == .endsWith and needle.len > pos) return .{ .boolean = false };
            const offset = if (member == .startsWith) pos else pos - needle.len;
            return .{ .boolean = try self.stringMatches(hay, needle, offset) };
        }
        var index: ?usize = null;
        if (needle.len <= hay.len) {
            const last = hay.len - needle.len;
            if (member == .lastIndexOf) {
                var i = @min(pos, last);
                while (true) : (i -= 1) {
                    if (try self.stringMatches(hay, needle, i)) {
                        index = i;
                        break;
                    }
                    if (i == 0) break;
                }
            } else if (pos <= last) {
                for (pos..last + 1) |i| {
                    if (try self.stringMatches(hay, needle, i)) {
                        index = i;
                        break;
                    }
                }
            }
        }
        if (member == .includes) return .{ .boolean = index != null };
        return .{ .number = if (index) |i| @floatFromInt(i) else -1 };
    }

    fn fromUnits(units: []const u16) Error!String {
        var result: String = .{};
        result.len = string_units.fromUtf16Le(&result.buf, units) catch |err| switch (err) {
            error.OutputLimit => return error.StringLimit,
            error.InvalidUtf8 => return error.InvalidString,
        };
        return result;
    }

    fn appendUnits(out: *String, units: []const u16) Error!void {
        const tail = try fromUnits(units);
        try out.append(tail.slice());
    }

    fn splitString(self: *Parser, text: []const u16, separator: Value, limit_arg: Value) Error!Value {
        const limit: u32 = if (limit_arg == .undefined) std.math.maxInt(u32) else limit: {
            const primitive = if (limit_arg == .object) try self.boxedCoercion(limit_arg, .number) else limit_arg;
            if (primitive == .callable) return error.UnsupportedSyntax;
            if (primitive == .bigint) return try self.raiseNative(.TypeError);
            break :limit @bitCast(toInt32(toNumber(primitive)));
        };
        const sep = try self.jsString(separator);
        const result = try self.state.objects.create(.array);
        if (limit == 0) return .{ .object = result };
        if (separator == .undefined) {
            try self.state.objects.put(result, .{ .index = 0 }, .{ .string = try fromUnits(text) });
            return .{ .object = result };
        }
        var sep_buf: [max_string]u16 = undefined;
        const sep_len = std.unicode.wtf8ToWtf16Le(&sep_buf, sep.slice()) catch return error.InvalidString;
        const delim = sep_buf[0..sep_len];
        if (delim.len == 0) {
            for (0..@min(limit, text.len)) |i| {
                try self.charge(true);
                try self.state.objects.put(result, .{ .index = @intCast(i) }, .{ .string = try fromUnits(text[i..][0..1]) });
            }
            return .{ .object = result };
        }
        var cursor: usize = 0;
        var segment: usize = 0;
        var count: u32 = 0;
        while (cursor < text.len and delim.len <= text.len - cursor) {
            try self.charge(true);
            if (try self.stringMatches(text, delim, cursor)) {
                try self.state.objects.put(result, .{ .index = count }, .{ .string = try fromUnits(text[segment..cursor]) });
                count += 1;
                if (count == limit) return .{ .object = result };
                cursor += delim.len;
                segment = cursor;
            } else cursor += 1;
        }
        try self.state.objects.put(result, .{ .index = count }, .{ .string = try fromUnits(text[segment..]) });
        return .{ .object = result };
    }

    fn appendSubstitution(self: *Parser, out: *String, text: []const u16, offset: usize, size: usize, substitution: []const u16) Error!void {
        var begin: usize = 0;
        var cursor: usize = 0;
        while (cursor + 1 < substitution.len) {
            try self.charge(true);
            if (std.mem.littleToNative(u16, substitution[cursor]) != '$') {
                cursor += 1;
                continue;
            }
            const insert: []const u16 = switch (std.mem.littleToNative(u16, substitution[cursor + 1])) {
                '$' => substitution[cursor..][0..1],
                '&' => text[offset..][0..size],
                '`' => text[0..offset],
                0x27 => text[offset + size ..],
                else => {
                    cursor += 1;
                    continue;
                },
            };
            try appendUnits(out, substitution[begin..cursor]);
            try appendUnits(out, insert);
            cursor += 2;
            begin = cursor;
        }
        try appendUnits(out, substitution[begin..]);
    }

    fn replaceString(self: *Parser, text: []const u16, search: Value, replace: Value, all: bool) Error!Value {
        const target = try self.jsString(search);
        var needle_buf: [max_string]u16 = undefined;
        const n = std.unicode.wtf8ToWtf16Le(&needle_buf, target.slice()) catch return error.InvalidString;
        const needle = needle_buf[0..n];
        var replacement_buf: [max_string]u16 = undefined;
        const replacement_len = if (replace == .callable) 0 else str: {
            const replacement = try self.jsString(replace);
            break :str std.unicode.wtf8ToWtf16Le(&replacement_buf, replacement.slice()) catch return error.InvalidString;
        };
        var out: String = .{};
        var cursor: usize = 0;
        var emitted: usize = 0;
        while (cursor <= text.len and n <= text.len - cursor) {
            try self.charge(true);
            if (!try self.stringMatches(text, needle, cursor)) {
                cursor += 1;
                continue;
            }
            try appendUnits(&out, text[emitted..cursor]);
            if (replace == .callable) {
                const args = [_]Value{
                    .{ .string = target },
                    .{ .number = @floatFromInt(cursor) },
                    .{ .string = try fromUnits(text) },
                };
                const value = try self.callFunction(replace.callable, &args, .undefined);
                const replacement = try self.jsString(value);
                try out.append(replacement.slice());
            } else try self.appendSubstitution(&out, text, cursor, n, replacement_buf[0..replacement_len]);
            emitted = cursor + n;
            if (!all) break;
            cursor += @max(n, 1);
        }
        try appendUnits(&out, text[emitted..]);
        return .{ .string = out };
    }

    fn stringMatches(self: *Parser, hay: []const u16, needle: []const u16, at: usize) Error!bool {
        if (needle.len > hay.len - at) return false;
        for (hay[at..][0..needle.len], needle) |a, b| {
            try self.charge(true);
            if (a != b) return false;
        }
        return true;
    }

    fn argumentsProperty(self: *Parser) Error!Value {
        const view = self.arguments_view orelse return error.UnsupportedSyntax;
        if (self.tok.kind != .dot and self.tok.kind != .lbracket) return error.UnsupportedSyntax;
        const key = try self.nextPropertyKey(true);
        if (key.isLength()) return self.valuePostfix(.{ .number = @floatFromInt(view.actual.len) }, true);
        if (key != .index) return error.UnsupportedSyntax;
        const index = key.index;
        if (index >= view.actual.len) return self.valuePostfix(.undefined, true);
        const func = view.function;
        if (!func.strict and !func.has_default and index < func.param_count) {
            const name = func.params[index].name;
            const duplicate_later = for (func.params[index + 1 .. func.param_count]) |param| {
                if (std.mem.eql(u8, name, param.name)) break true;
            } else false;
            if (!duplicate_later)
                return self.valuePostfix(try self.bindingValue(view.parameters[index]), true);
        }
        return self.valuePostfix(view.actual[index], true);
    }

    fn stringMetadata(path: []const u8) Error!?Value {
        if (!std.mem.startsWith(u8, path, "String.")) return null;
        const tail = path["String.".len..];
        if (std.mem.eql(u8, tail, "length")) return .{ .number = 1 };
        if (std.mem.eql(u8, tail, "name")) return .{ .string = try String.init("String") };
        const prefix_name = "prototype.";
        const is_prototype = std.mem.startsWith(u8, tail, prefix_name);
        const method_path = if (is_prototype) tail[prefix_name.len..] else tail;
        const dot = std.mem.indexOfScalar(u8, method_path, '.') orelse return null;
        const method_name = method_path[0..dot];
        const member = method_path[dot + 1 ..];
        if (!is_prototype) {
            if (!(std.mem.eql(u8, method_name, "fromCharCode") or std.mem.eql(u8, method_name, "fromCodePoint"))) return null;
            if (std.mem.eql(u8, member, "name")) return .{ .string = try String.init(method_name) };
            if (std.mem.eql(u8, member, "length")) return .{ .number = 1 };
            return null;
        }
        const method = std.meta.stringToEnum(StringMember, method_name) orelse return null;
        if (method == .length) return null;
        if (std.mem.eql(u8, member, "name")) {
            const real = switch (method) {
                .trimLeft => "trimStart",
                .trimRight => "trimEnd",
                else => method_name,
            };
            return .{ .string = try String.init(real) };
        }
        if (!std.mem.eql(u8, member, "length")) return null;
        return .{ .number = switch (method) {
            .trim, .trimStart, .trimEnd, .trimLeft, .trimRight, .isWellFormed, .toWellFormed, .valueOf, .toString, .toUpperCase, .toLowerCase => 0,
            .substr, .substring, .slice, .split, .replace, .replaceAll => 2,
            else => 1,
        } };
    }

    fn builtinMetadata(path: []const u8) Error!?Value {
        if (try stringMetadata(path)) |info| return info;
        if (std.mem.eql(u8, path, "Array.length") or std.mem.eql(u8, path, "Array.isArray.length"))
            return .{ .number = 1 };
        if (std.mem.eql(u8, path, "Array.of.length")) return .{ .number = 0 };
        if (std.mem.eql(u8, path, "Array.from.length")) return .{ .number = 1 };
        if (std.mem.eql(u8, path, "Array.from.name")) return .{ .string = try String.init("from") };
        const numeric_prefix = "Number.prototype.";
        if (std.mem.startsWith(u8, path, numeric_prefix)) {
            const tail = path[numeric_prefix.len..];
            const dot = std.mem.indexOfScalar(u8, tail, '.') orelse return null;
            const name = std.meta.stringToEnum(number_decimal.Mode, tail[0..dot]) orelse return null;
            const member = tail[dot + 1 ..];
            if (std.mem.eql(u8, member, "name")) return .{ .string = try String.init(@tagName(name)) };
            if (std.mem.eql(u8, member, "length")) return .{ .number = 1 };
            return null;
        }
        const prefix_name = "Array.prototype.";
        if (!std.mem.startsWith(u8, path, prefix_name)) return null;
        const tail = path[prefix_name.len..];
        const dot = std.mem.indexOfScalar(u8, tail, '.') orelse return null;
        const method = std.meta.stringToEnum(ArrayMember, tail[0..dot]) orelse return null;
        const member = tail[dot + 1 ..];
        if (std.mem.eql(u8, member, "name")) return .{ .string = try String.init(@tagName(method)) };
        if (!std.mem.eql(u8, member, "length")) return null;
        return .{ .number = switch (method) {
            .pop, .shift, .reverse, .toString, .toReversed, .flat => 0,
            .slice, .copyWithin, .splice, .toSpliced, .with => 2,
            else => 1,
        } };
    }

    fn reference(self: *Parser, initial: []const u8, active: bool) Error!Value {
        if (active and self.function_scope != 0 and std.mem.eql(u8, initial, "arguments") and self.findBinding(initial) == null)
            return self.argumentsProperty();
        if (active) {
            if (self.findBinding(initial)) |i| return self.valuePostfix(try self.bindingValue(i), true);
            if (self.declarations.findFunction(initial)) |func| {
                const ref = try self.closure(func, true);
                return self.valuePostfix(.{ .callable = ref }, true);
            }
            const ctor: ?ObjectIntrinsic = if (std.mem.eql(u8, initial, "Object")) .Object else if (std.mem.eql(u8, initial, "Array")) .Array else null;
            if (ctor) |native| {
                var look = self.tokens;
                const optional_member = if (self.tok.kind == .dot) (try look.next()).bytes else "";
                if (self.tok.kind != .dot or std.mem.eql(u8, optional_member, "prototype") or
                    std.mem.eql(u8, optional_member, "length") or std.mem.eql(u8, optional_member, "name") or
                    std.mem.eql(u8, optional_member, "call") or std.mem.eql(u8, optional_member, "apply"))
                    return self.valuePostfix(intrinsicObject(native), true);
            }
            if (std.meta.stringToEnum(heap.ErrorClass, initial)) |class| {
                if (class == .Test262Error and !self.hasTest262Errors()) return error.MissingBinding;
                return self.valuePostfix(.{ .callable = CallableRef.errorConstructor(class) }, true);
            }
            if (self.tok.kind == .lbracket) return error.MissingBinding;
        }
        var path_buf: [max_name]u8 = undefined;
        @memcpy(path_buf[0..initial.len], initial);
        var len = initial.len;
        while (try self.eat(.dot)) {
            const part = self.tok;
            if (part.bytes.len == 0 or std.ascii.isDigit(part.bytes[0])) return error.InvalidSyntax;
            for (part.bytes) |c| if (!nameContinue(c)) return error.InvalidSyntax;
            const suffix = (try self.advance()).bytes;
            if (suffix.len + 1 > path_buf.len - len) return error.NameLimit;
            path_buf[len] = '.';
            @memcpy(path_buf[len + 1 ..][0..suffix.len], suffix);
            len += suffix.len + 1;
        }
        if (!try self.eat(.lparen)) {
            if (!active) return self.valuePostfix(.undefined, false);
            const path = path_buf[0..len];
            if (try builtinMetadata(path)) |value| return self.valuePostfix(value, true);
            if (len != initial.len and numberConstant(path) == null) return error.UnsupportedSyntax;
            return numberConstant(path) orelse error.MissingBinding;
        }
        if (active and len == initial.len and std.mem.eql(u8, initial, "Test262Error") and
            self.findBinding(initial) == null and self.declarations.findFunction(initial) == null and
            !self.hasTest262Errors()) return error.MissingBinding;
        if (active and self.findBinding(initial) == null and self.declarations.findFunction(initial) == null and
            (std.mem.eql(u8, path_buf[0..len], "compareArray") or std.mem.eql(u8, path_buf[0..len], "assert.compareArray") or
                std.mem.eql(u8, path_buf[0..len], "assert.throws")))
        {
            const host = self.host orelse return error.HostRejected;
            if (host.fixture_heap_verdict == null) return error.HostRejected;
        }
        var args: [max_args]Value = undefined;
        const values = try self.callArgs(&args, active);
        if (!active) return self.valuePostfix(.undefined, false);
        const path = path_buf[0..len];
        if (try self.builtin(path, values)) |result| return self.valuePostfix(result, active);
        const host = self.host orelse return error.HostRejected;
        for (values) |value| {
            if (value == .object or value == .callable) return error.HostRejected;
            if (value == .string and !std.unicode.utf8ValidateSlice(value.string.slice()) and
                !(host.inspect_js_code_units and host.call_with_view != null)) return error.HostRejected;
        }
        const result = if (host.call_with_view) |call|
            call(host.ctx, path, values, .{ .store = &self.state.bigints }) orelse return error.HostRejected
        else blk: {
            for (values) |value| if (value == .bigint) return error.HostRejected;
            const call = host.call orelse return error.HostRejected;
            break :blk call(host.ctx, path, values) orelse return error.HostRejected;
        };
        if (result == .bigint or result == .object or result == .callable) return error.HostRejected;
        if (result == .string and (result.string.len > max_string or !std.unicode.utf8ValidateSlice(result.string.slice()))) return error.InvalidString;
        return self.valuePostfix(result, active);
    }
};

const StringMember = enum {
    length,
    includes,
    startsWith,
    endsWith,
    indexOf,
    lastIndexOf,
    slice,
    substring,
    trim,
    trimStart,
    trimEnd,
    trimLeft,
    trimRight,
    toString,
    valueOf,
    at,
    charAt,
    charCodeAt,
    codePointAt,
    concat,
    repeat,
    isWellFormed,
    toWellFormed,
    padStart,
    padEnd,
    substr,
    split,
    replace,
    replaceAll,
    toLowerCase,
    toUpperCase,
};

fn stringIndex(value: Value, len: usize, relative: bool) Error!?usize {
    if (value == .bigint) return error.BigIntTypeError;
    if (value == .object or value == .callable) return error.UnsupportedSyntax;
    const n = toNumber(value);
    const integer = if (std.math.isNan(n)) 0 else @trunc(n);
    const end: f64 = @floatFromInt(len);
    const offset = if (relative and integer < 0) end + integer else integer;
    if (offset < 0 or offset >= end) return null;
    return @intFromFloat(offset);
}

fn stringPosition(value: Value, len: usize, relative: bool, nan_at_end: bool) Error!usize {
    if (value == .bigint) return error.BigIntTypeError;
    if (value == .object or value == .callable) return error.UnsupportedSyntax;
    const n = toNumber(value);
    if (std.math.isNan(n)) return if (nan_at_end) len else 0;
    const end: f64 = @floatFromInt(len);
    const integer = @trunc(n);
    const offset = if (relative and integer < 0) end + integer else integer;
    if (offset <= 0) return 0;
    if (offset >= end) return len;
    return @intFromFloat(offset);
}

// Bounded ECMAScript primitive conversions. No object coercion or arbitrary
// properties are consulted: this VM only represents primitive values.
fn spaceWidth(bytes: []const u8) usize {
    if (bytes.len == 0) return 0;
    switch (bytes[0]) {
        0x09...0x0d, ' ' => return 1,
        0xc2 => if (bytes.len >= 2 and bytes[1] == 0xa0) return 2,
        0xe1 => if (bytes.len >= 3 and bytes[1] == 0x9a and bytes[2] == 0x80) return 3,
        0xe2 => if (bytes.len >= 3 and ((bytes[1] == 0x80 and
            (bytes[2] >= 0x80 and bytes[2] <= 0x8a or bytes[2] == 0xa8 or bytes[2] == 0xa9 or bytes[2] == 0xaf)) or
            (bytes[1] == 0x81 and bytes[2] == 0x9f))) return 3,
        0xe3 => if (bytes.len >= 3 and bytes[1] == 0x80 and bytes[2] == 0x80) return 3,
        0xef => if (bytes.len >= 3 and bytes[1] == 0xbb and bytes[2] == 0xbf) return 3,
        else => {},
    }
    return 0;
}

fn trimStart(bytes: []const u8) []const u8 {
    var left: usize = 0;
    while (left < bytes.len) {
        const n = spaceWidth(bytes[left..]);
        if (n == 0) break;
        left += n;
    }
    return bytes[left..];
}

fn trimNumber(bytes: []const u8) []const u8 {
    return trimEnd(trimStart(bytes));
}

fn trimEnd(left: []const u8) []const u8 {
    var end = left.len;
    while (end > 0) {
        var start = end - 1;
        while (start > 0 and left[start] & 0xc0 == 0x80) start -= 1;
        if (spaceWidth(left[start..end]) != end - start) break;
        end = start;
    }
    return left[0..end];
}

fn leadingDigits(bytes: []const u8, from: usize) usize {
    var i = from;
    while (i < bytes.len and std.ascii.isDigit(bytes[i])) : (i += 1) {}
    return i;
}

fn decimalPrefix(bytes: []const u8) usize {
    var i: usize = if (bytes.len > 0 and (bytes[0] == '-' or bytes[0] == '+')) 1 else 0;
    if (std.mem.startsWith(u8, bytes[i..], "Infinity")) return i + "Infinity".len;
    const whole = leadingDigits(bytes, i);
    var has_digit = whole != i;
    i = whole;
    if (i < bytes.len and bytes[i] == '.') {
        i += 1;
        const fraction = leadingDigits(bytes, i);
        has_digit = has_digit or fraction != i;
        i = fraction;
    }
    if (!has_digit) return 0;
    if (i < bytes.len and (bytes[i] == 'e' or bytes[i] == 'E')) {
        var j = i + 1;
        if (j < bytes.len and (bytes[j] == '+' or bytes[j] == '-')) j += 1;
        const exponent = leadingDigits(bytes, j);
        if (exponent != j) i = exponent;
    }
    return i;
}

fn floatFromText(bytes: []const u8) f64 {
    return std.fmt.parseFloat(f64, bytes) catch std.math.nan(f64);
}

fn numberFromString(raw: []const u8) f64 {
    const bytes = trimNumber(raw);
    if (bytes.len == 0) return 0;
    if (bytes.len > 2 and bytes[0] == '0') {
        if (radixBits(bytes[1])) |bits| {
            const radix = @as(u8, 1) << bits;
            for (bytes[2..]) |c| if (digitForRadix(c, radix) == null) return std.math.nan(f64);
            return parseRadix(bytes);
        }
    }
    if (decimalPrefix(bytes) != bytes.len) return std.math.nan(f64);
    return floatFromText(bytes);
}

fn toNumber(value: Value) f64 {
    return switch (value) {
        .undefined => std.math.nan(f64),
        .null => 0,
        .boolean => |v| if (v) 1 else 0,
        .number => |v| v,
        .string => |s| numberFromString(s.slice()),
        .bigint, .object, .callable => unreachable,
    };
}

fn toString(value: Value) Error!String {
    switch (value) {
        .string => |s| return s,
        .undefined => return String.init("undefined"),
        .null => return String.init("null"),
        .bigint => return error.BigIntTypeError,
        .object, .callable => return error.UnsupportedSyntax,
        .boolean => |v| return String.init(if (v) "true" else "false"),
        .number => |n| {
            if (std.math.isNan(n)) return String.init("NaN");
            if (std.math.isInf(n)) return String.init(if (n < 0) "-Infinity" else "Infinity");
            if (n == 0) return String.init("0");
            var buf: [max_string]u8 = undefined;
            if (@abs(n) >= 1e-6 and @abs(n) < 1e21)
                return String.init(std.fmt.bufPrint(&buf, "{d}", .{n}) catch return error.StringLimit);
            const sci = std.fmt.bufPrint(&buf, "{e}", .{n}) catch return error.StringLimit;
            const exp = std.mem.indexOfScalar(u8, sci, 'e') orelse return error.InvalidOperands;
            if (sci[exp + 1] == '-' or sci[exp + 1] == '+') return String.init(sci);
            var normalized = try String.init(sci[0 .. exp + 1]);
            try normalized.append("+");
            try normalized.append(sci[exp + 1 ..]);
            return normalized;
        },
    }
}

fn finiteNumberRadix(n: f64, radix: u8) Error!String {
    if (radix == 10 or !std.math.isFinite(n) or n == 0) return toString(.{ .number = n });
    // This bounded writer proves nondecimal integer formatting only.
    if (@trunc(n) != n or @abs(n) > 9007199254740991) return error.UnsupportedSyntax;
    var word: u64 = @intFromFloat(@abs(n));
    const digits = "0123456789abcdefghijklmnopqrstuvwxyz";
    var buf: [64]u8 = undefined;
    var start = buf.len;
    while (word != 0) {
        start -= 1;
        buf[start] = digits[word % radix];
        word /= radix;
    }
    if (n < 0) {
        start -= 1;
        buf[start] = '-';
    }
    return String.init(buf[start..]);
}

fn toInt32(value: f64) i32 {
    if (!std.math.isFinite(value) or value == 0) return 0;
    const residue = @mod(@trunc(value), 4294967296.0);
    const bits: u32 = @intFromFloat(residue);
    return @bitCast(bits);
}

fn parseInteger(input: []const u8, default_radix: i32) f64 {
    const raw = trimStart(input);
    var i: usize = 0;
    var negative = false;
    if (raw.len > 0 and (raw[0] == '-' or raw[0] == '+')) {
        negative = raw[0] == '-';
        i += 1;
    }
    var radix: u8 = 10;
    if (default_radix != 0) {
        if (default_radix < 2 or default_radix > 36) return std.math.nan(f64);
        radix = @intCast(default_radix);
    }
    if ((default_radix == 0 or radix == 16) and raw.len - i >= 2 and raw[i] == '0' and
        (raw[i + 1] == 'x' or raw[i + 1] == 'X'))
    {
        radix = 16;
        i += 2;
    }
    const first = i;
    // Parse into bounded, little-endian limbs and round just once. A
    // per-digit float accumulator loses low bits before its final round.
    const max_limbs = (max_string * 6 + 63) / 64;
    var words: [max_limbs]u64 = @splat(0);
    var used: usize = 1;
    while (i < raw.len) : (i += 1) {
        var carry: u64 = digitForRadix(raw[i], radix) orelse break;
        for (words[0..used]) |*word| {
            const product: u128 = @as(u128, word.*) * radix + carry;
            word.* = @truncate(product);
            carry = @truncate(product >> 64);
        }
        if (carry != 0) {
            if (used == words.len) return if (negative) -std.math.inf(f64) else std.math.inf(f64);
            words[used] = carry;
            used += 1;
        }
    }
    if (i == first) return std.math.nan(f64);
    const rounded = integerAsNumber(words[0..used]);
    return if (negative) -rounded else rounded;
}

fn integerAsNumber(words: []const u64) f64 {
    const bits = (words.len - 1) * 64 + 64 - @clz(words[words.len - 1]);
    if (bits <= 53) return @floatFromInt(words[0]);
    var exponent = bits - 1;
    if (exponent > 1023) return std.math.inf(f64);
    const low = bits - 53;
    const word = low / 64;
    const offset: u6 = @intCast(low % 64);
    var mantissa = words[word] >> offset;
    if (offset != 0 and word + 1 < words.len) {
        mantissa |= words[word + 1] << @as(u6, @intCast(64 - @as(u7, offset)));
    }
    const guard_position = low - 1;
    const guard_word = guard_position / 64;
    const guard = @as(u64, 1) << @as(u6, @intCast(guard_position % 64));
    var sticky = words[guard_word] & (guard - 1) != 0;
    for (words[0..guard_word]) |w| sticky = sticky or w != 0;
    if ((words[guard_word] & guard) != 0 and (sticky or mantissa & 1 != 0)) {
        mantissa += 1;
        if (mantissa == @as(u64, 1) << 53) {
            exponent += 1;
            mantissa >>= 1;
        }
    }
    if (exponent > 1023) return std.math.inf(f64);
    return @bitCast((@as(u64, @intCast(exponent + 1023)) << 52) | (mantissa & ((@as(u64, 1) << 52) - 1)));
}

fn numberConstant(name: []const u8) ?Value {
    const Constant = struct { []const u8, f64 };
    for ([_]Constant{
        .{ "NaN", std.math.nan(f64) },                       .{ "Infinity", std.math.inf(f64) },
        .{ "Number.NaN", std.math.nan(f64) },                .{ "Number.POSITIVE_INFINITY", std.math.inf(f64) },
        .{ "Number.NEGATIVE_INFINITY", -std.math.inf(f64) }, .{ "Number.EPSILON", std.math.floatEps(f64) },
        .{ "Number.MAX_VALUE", std.math.floatMax(f64) },     .{ "Number.MIN_VALUE", std.math.floatTrueMin(f64) },
        .{ "Number.MAX_SAFE_INTEGER", 9007199254740991 },    .{ "Number.MIN_SAFE_INTEGER", -9007199254740991 },
    }) |entry| if (std.mem.eql(u8, name, entry[0])) return .{ .number = entry[1] };
    return null;
}

fn numberPow(x: f64, y: f64) f64 {
    if (std.math.isNan(y) or (@abs(x) == 1 and std.math.isInf(y))) return std.math.nan(f64);
    return std.math.pow(f64, x, y);
}

fn sameValue(a: Value, b: Value) bool {
    if (a == .number and b == .number)
        return (std.math.isNan(a.number) and std.math.isNan(b.number)) or
            @as(u64, @bitCast(a.number)) == @as(u64, @bitCast(b.number));
    return Value.equal(a, b);
}

const Builtin = enum {
    Number,
    Boolean,
    String,
    parseInt,
    parseFloat,
    isNaN,
    isFinite,
    @"Number.parseInt",
    @"Number.parseFloat",
    @"Number.isNaN",
    @"Number.isFinite",
    @"Number.isInteger",
    @"Number.isSafeInteger",
    @"Object.is",
    @"Math.abs",
    @"Math.ceil",
    @"Math.floor",
    @"Math.trunc",
    @"Math.round",
    @"Math.sign",
    @"Math.fround",
    @"Math.min",
    @"Math.max",
    @"Math.pow",
    @"Math.sqrt",
    @"Math.cbrt",
    @"Math.clz32",
    @"Math.imul",
    @"Math.f16round",
    @"Math.hypot",
    @"Math.exp",
    @"Math.expm1",
    @"Math.log",
    @"Math.log1p",
    @"Math.log2",
    @"Math.log10",
};

/// Scale before squaring so finite large or subnormal operands do not cause
/// a spurious overflow or underflow. All arguments have passed ToNumber's
/// exceptional-type check before this routine; Infinity outranks NaN.
fn numberHypot(args: []const Value) f64 {
    var scale: f64 = 0;
    var nan = false;
    for (args) |arg| {
        const x = @abs(toNumber(arg));
        if (std.math.isInf(x)) return x;
        if (std.math.isNan(x)) nan = true else scale = @max(scale, x);
    }
    if (nan) return std.math.nan(f64);
    if (scale == 0) return 0;
    var sum: f64 = 0;
    var correction: f64 = 0;
    for (args) |arg| {
        const t = toNumber(arg) / scale;
        const term = t * t - correction;
        const next = sum + term;
        correction = (next - sum) - term;
        sum = next;
    }
    return @sqrt(sum) * scale;
}

fn invokeBuiltin(path: []const u8, args: []const Value) Error!?Value {
    const op = std.meta.stringToEnum(Builtin, path) orelse return null;
    const first: Value = if (args.len > 0) args[0] else .undefined;
    const second: Value = if (args.len > 1) args[1] else .undefined;
    switch (op) {
        .Number => return .{ .number = if (args.len == 0) 0 else toNumber(first) },
        .Boolean => return .{ .boolean = first.truthy() },
        .String => return .{ .string = if (args.len == 0) try String.init("") else try toString(first) },
        .parseInt, .@"Number.parseInt" => {
            const s = try toString(first);
            return .{ .number = parseInteger(s.slice(), toInt32(toNumber(second))) };
        },
        .parseFloat, .@"Number.parseFloat" => {
            const s = try toString(first);
            const input = trimStart(s.slice());
            return .{ .number = floatFromText(input[0..decimalPrefix(input)]) };
        },
        .isNaN => return .{ .boolean = std.math.isNan(toNumber(first)) },
        .isFinite => return .{ .boolean = std.math.isFinite(toNumber(first)) },
        .@"Number.isNaN" => return .{ .boolean = first == .number and std.math.isNan(first.number) },
        .@"Number.isFinite" => return .{ .boolean = first == .number and std.math.isFinite(first.number) },
        .@"Number.isInteger", .@"Number.isSafeInteger" => return .{ .boolean = first == .number and std.math.isFinite(first.number) and @trunc(first.number) == first.number and
            (op == .@"Number.isInteger" or @abs(first.number) <= 9007199254740991) },
        .@"Object.is" => return .{ .boolean = sameValue(first, second) },
        .@"Math.min", .@"Math.max" => {
            const min = op == .@"Math.min";
            var result: f64 = if (min) std.math.inf(f64) else -std.math.inf(f64);
            for (args) |arg| {
                const n = toNumber(arg);
                if (std.math.isNan(n)) return .{ .number = n };
                if ((if (min) n < result else n > result) or
                    (n == 0 and result == 0 and std.math.signbit(n) == min)) result = n;
            }
            return .{ .number = result };
        },
        .@"Math.hypot" => return .{ .number = numberHypot(args) },
        else => {},
    }
    const n = toNumber(first);
    return .{ .number = switch (op) {
        .@"Math.abs" => @abs(n),
        .@"Math.ceil" => @ceil(n),
        .@"Math.floor" => @floor(n),
        .@"Math.trunc" => @trunc(n),
        .@"Math.round" => if (!std.math.isFinite(n) or n == 0) n else blk: {
            const lo = @floor(n);
            const y = if (n - lo < 0.5) lo else lo + 1;
            break :blk if (y == 0) std.math.copysign(@as(f64, 0), n) else y;
        },
        .@"Math.sign" => if (n == 0 or std.math.isNan(n)) n else if (n < 0) -1 else 1,
        .@"Math.fround" => @as(f32, @floatCast(n)),
        .@"Math.pow" => numberPow(n, toNumber(second)),
        .@"Math.sqrt" => @sqrt(n),
        .@"Math.cbrt" => std.math.cbrt(n),
        .@"Math.clz32" => @floatFromInt(@clz(@as(u32, @bitCast(toInt32(n))))),
        .@"Math.imul" => @floatFromInt(toInt32(n) *% toInt32(toNumber(second))),
        .@"Math.f16round" => @as(f16, @floatCast(n)),
        .@"Math.exp" => @exp(n),
        .@"Math.expm1" => std.math.expm1(n),
        .@"Math.log" => @log(n),
        .@"Math.log1p" => std.math.log1p(n),
        .@"Math.log2" => @log2(n),
        .@"Math.log10" => @log10(n),
        else => unreachable,
    } };
}

// ECMA-262 Abstract Equality stops at the represented primitive types.
fn looseEqual(a: Value, b: Value) bool {
    if (std.meta.activeTag(a) == std.meta.activeTag(b)) return Value.equal(a, b);
    if (a == .null or a == .undefined or b == .null or b == .undefined)
        return (a == .null or a == .undefined) and (b == .null or b == .undefined);
    return toNumber(a) == toNumber(b);
}

fn stringOrder(a: String, b: String) Error!std.math.Order {
    // UTF-8 byte order differs from JS UTF-16 code-unit order around
    // supplementary code points. Each UTF-16 unit fits the bounded buffer.
    var left: [max_string]u16 = undefined;
    var right: [max_string]u16 = undefined;
    const len_left = std.unicode.wtf8ToWtf16Le(&left, a.slice()) catch return error.InvalidString;
    const len_right = std.unicode.wtf8ToWtf16Le(&right, b.slice()) catch return error.InvalidString;
    for (left[0..@min(len_left, len_right)], right[0..@min(len_left, len_right)]) |x, y| {
        const cmp = std.math.order(std.mem.littleToNative(u16, x), std.mem.littleToNative(u16, y));
        if (cmp != .eq) return cmp;
    }
    return std.math.order(len_left, len_right);
}

fn binary(op: Kind, a: Value, b: Value) Error!Value {
    switch (op) {
        .eq => return .{ .boolean = Value.equal(a, b) },
        .neq => return .{ .boolean = !Value.equal(a, b) },
        .loose_eq => return .{ .boolean = looseEqual(a, b) },
        .loose_neq => return .{ .boolean = !looseEqual(a, b) },
        .plus => if (a == .string or b == .string) {
            var left = try toString(a);
            const right = try toString(b);
            try left.append(right.slice());
            return .{ .string = left };
        },
        .less, .greater, .le, .ge => if (a == .string and b == .string) {
            const order = try stringOrder(a.string, b.string);
            return .{ .boolean = switch (op) {
                .less => order == .lt,
                .greater => order == .gt,
                .le => order != .gt,
                .ge => order != .lt,
                else => unreachable,
            } };
        },
        else => {},
    }
    const x = toNumber(a);
    const y = toNumber(b);
    return switch (op) {
        .plus => .{ .number = x + y },
        .minus => .{ .number = x - y },
        .mul => .{ .number = x * y },
        .div => .{ .number = x / y },
        .rem => .{ .number = if (y == 0 or std.math.isInf(x) or std.math.isNan(x) or std.math.isNan(y)) std.math.nan(f64) else if (std.math.isInf(y)) x else @rem(x, y) },
        .power => .{ .number = numberPow(x, y) },
        .bit_and => .{ .number = @floatFromInt(toInt32(x) & toInt32(y)) },
        .bit_or => .{ .number = @floatFromInt(toInt32(x) | toInt32(y)) },
        .bit_xor => .{ .number = @floatFromInt(toInt32(x) ^ toInt32(y)) },
        .shl, .shr, .ushr => .{ .number = blk: {
            const lhs = toInt32(x);
            const shift: u5 = @truncate(@as(u32, @bitCast(toInt32(y))));
            break :blk switch (op) {
                .shl => @floatFromInt(lhs << shift),
                .shr => @floatFromInt(lhs >> shift),
                .ushr => @floatFromInt(@as(u32, @bitCast(lhs)) >> shift),
                else => unreachable,
            };
        } },
        .less => .{ .boolean = x < y },
        .greater => .{ .boolean = x > y },
        .le => .{ .boolean = x <= y },
        .ge => .{ .boolean = x >= y },
        else => error.UnsupportedSyntax,
    };
}

test "failed scripts cannot move a committed binding and successful retry is clean" {
    var state: State = .{};
    try std.testing.expectEqual(@as(f64, 5), (try state.run("let seen = 5; seen", null)).number);
    try std.testing.expectError(error.MissingBinding, state.run("seen = 91; unknown", null));
    try std.testing.expectEqual(@as(f64, 5), state.get("seen").?.number);
    try std.testing.expectError(error.InvalidSyntax, state.run("let candidate = 3; if (true) {", null));
    try std.testing.expectEqual(@as(?Value, null), state.get("candidate"));
    try std.testing.expectEqual(@as(f64, 7), (try state.run("seen = seen + 2; seen", null)).number);
}

test "inner declarations are scoped and never modify same-name outer bindings" {
    var state: State = .{};
    const result = try state.run("let a = 3; { const a = 7; let b = a; } a", null);
    try std.testing.expectEqual(@as(f64, 3), result.number);
    try std.testing.expect(state.get("b") == null);
    try std.testing.expectError(error.DuplicateBinding, state.run("{let x; const x = 1;}", null));
    try std.testing.expectError(error.MissingBinding, state.run("{let a = a;}", null));
    try std.testing.expectError(error.MissingBinding, state.run("{a; let a = 4;}", null));
    try std.testing.expectError(error.MissingBinding, state.run("{a = 2; let a = 4;}", null));
    try std.testing.expectEqual(@as(f64, 3), state.get("a").?.number);
}

const TestSink = struct {
    calls: usize = 0,
    fn callback(ctx: *anyopaque, name: []const u8, args: []const Value) ?Value {
        const self: *TestSink = @ptrCast(@alignCast(ctx));
        if (!std.mem.eql(u8, name, "fixture.join") or args.len != 2 or args[0] != .string or args[1] != .boolean)
            return null;
        self.calls += 1;
        return if (args[1].boolean) args[0] else .null;
    }
};

test "dotted typed host calls, syntax preflight and short circuit never invoke skipped effects" {
    var state: State = .{};
    var sink: TestSink = .{};
    const host: Host = .{ .ctx = &sink, .call = TestSink.callback };
    try std.testing.expectError(error.InvalidSyntax, state.run("fixture.join('open',true); if (true) {", host));
    try std.testing.expectEqual(@as(usize, 0), sink.calls);
    try std.testing.expectError(error.DuplicateBinding, state.run("fixture.join('open', true); {let n; let n;}", host));
    try std.testing.expectEqual(@as(usize, 0), sink.calls);
    const result = try state.run("false && fixture.join('skip',true); if (false) { fixture.join('skip',true); } else { fixture.join('open',true); }", host);
    try std.testing.expectEqualStrings("open", result.string.slice());
    try std.testing.expectEqual(@as(usize, 1), sink.calls);
    try std.testing.expectError(error.HostRejected, state.run("fixture.missing('open',true);", host));
    try std.testing.expectError(error.HostRejected, state.run("fixture.join('open',1);", host));
    try std.testing.expectError(error.InvalidOperands, state.run("{let fixture = null; fixture.join('open',true);}", host));
    try std.testing.expectError(error.MissingBinding, state.run("{fixture.join('open',true); let fixture;}", host));
    try std.testing.expectEqual(@as(usize, 1), sink.calls);
}

test "explicit execution fuel fails without committing earlier assignments" {
    var state: State = .{};
    _ = try state.run("let x = 1", null);
    try std.testing.expectError(error.WorkLimit, state.runBudget("x = 2; x + 3", null, 3));
    try std.testing.expectEqual(@as(f64, 1), state.get("x").?.number);
    const retry = try state.runBudget("x = 2; x + 3", null, 6);
    try std.testing.expectEqual(@as(f64, 5), retry.number);
    const skipped = try state.runBudget("false && (9 + 8 + 7)", null, 3);
    try std.testing.expect(!skipped.boolean);
}

test "leading-dot decimals share exponent rules without accepting a standalone dot" {
    var state: State = .{};
    try std.testing.expectEqual(@as(f64, 7.25), (try state.run("7. + .25", null)).number);
    try std.testing.expectEqual(@as(f64, 25.0), (try state.run(".25e+2", null)).number);
    try std.testing.expectError(error.InvalidSyntax, state.run(".", null));
    try std.testing.expectError(error.InvalidSyntax, state.run(".25e-", null));
}

test "escaped line terminators consume LF CRLF and CR without inserting bytes" {
    var state: State = .{};
    for ([_][]const u8{ "'ab\\\ncd'", "'ab\\\r\ncd'", "'ab\\\rcd'" }) |source| {
        const value = try state.run(source, null);
        try std.testing.expectEqualStrings("abcd", value.string.slice());
    }
    try std.testing.expectError(error.InvalidString, state.run("'ab\ncd'", null));
    try std.testing.expectError(error.InvalidString, state.run("'ab\rcd'", null));
}

test "Unicode line continuation elides raw U+2028 and U+2029 but preserves unescaped literals" {
    var state: State = .{};
    for ([_][]const u8{
        "'ab" ++ "\\" ++ "\u{2028}" ++ "cd'",
        "\"ab" ++ "\\" ++ "\u{2029}" ++ "cd\"",
    }) |source| {
        const value = try state.run(source, null);
        try std.testing.expectEqualStrings("abcd", value.string.slice());
    }
    const literal = try state.run("'a\u{2028}b\u{2029}c'", null);
    try std.testing.expectEqualStrings("a\u{2028}b\u{2029}c", literal.string.slice());
}

test "decimal separators are only allowed between digits within each component" {
    var state: State = .{};
    try std.testing.expectEqual(@as(f64, 1000), (try state.run("1_000", null)).number);
    try std.testing.expectEqual(@as(f64, 1250), (try state.run("1_2.5_0e+0_2", null)).number);
    try std.testing.expectEqual(@as(f64, 250), (try state.run(".2_5e+0_3", null)).number);
    try std.testing.expectEqual(@as(f64, 0.1), (try state.run("0.1_0", null)).number);
    for ([_][]const u8{ "1_", "1__0", "1_.2", "1._2", "1.2_", "1e_2", "1e+_2", "1e2_", "1e2__3" }) |source| {
        try std.testing.expectError(error.InvalidSyntax, state.run(source, null));
    }
    try std.testing.expectError(error.InvalidSyntax, state.run("0_1", null));
}

test "typeof distinguishes unresolvable reference from TDZ and compound evaluation" {
    var state: State = .{};
    const result = try state.run("typeof ((neverDeclared));", null);
    try std.testing.expectEqualStrings("undefined", result.string.slice());
    try std.testing.expectError(error.MissingBinding, state.run("typeof hidden; let hidden = 0;", null));
    try std.testing.expectError(error.MissingBinding, state.run("typeof (neverDeclared + 1);", null));
    const else_typed = try state.run("let truth = true; typeof truth;", null);
    try std.testing.expectEqualStrings("boolean", else_typed.string.slice());
}

test "void yields undefined but still evaluates the operand" {
    var state: State = .{};
    try std.testing.expectEqual(Value.undefined, try state.run("void (2 * 3);", null));
    try std.testing.expectError(error.MissingBinding, state.run("void missing;", null));
}

test "radix integers round ties to even and preserve separator boundaries" {
    var state: State = .{};
    try std.testing.expectEqual(@as(f64, 15 + 15 + 15), (try state.run("0B11_11 + 0o1_7 + 0X0_f;", null)).number);
    try std.testing.expectEqual(@as(f64, 9007199254740992), (try state.run("0x20000000000001;", null)).number);
    try std.testing.expectEqual(@as(f64, 9007199254740996), (try state.run("0x20000000000003;", null)).number);
    try std.testing.expectEqual(@as(f64, 18014398509481984), (try state.run("0x3fffffffffffff;", null)).number);
    for ([_][]const u8{ "0b_10;", "0b102;", "0o9;", "0x;", "0x3__4;", "0x3_g;", "0x1_n;", "0x1na;", "1.0n;", "08n;" }) |source|
        try std.testing.expectError(error.InvalidSyntax, state.run(source, null));
}

test "primitive numeric intrinsics distinguish signed zero and reject invalid strings" {
    var state: State = .{};
    try std.testing.expect((try state.run(
        \\Object.is(Math.round(-0.5), -0) && Object.is(Math.min(0,-0), -0) &&
        \\Object.is(Math.max(-0,0), 0) && Object.is(Math.fround(-0),-0) &&
        \\Object.is(Math.pow(1, Infinity), NaN) && Object.is(Math.trunc(NaN), NaN)
    , null)).boolean);
    try std.testing.expect((try state.run(
        \\Number('\uFEFF\u00A0 0xFF\u2029') === 255 &&
        \\Number('0b101') === 5 && Number('0o10') === 8 &&
        \\Number.isNaN(Number('+0xFF')) && Number.isNaN(Number('1_2')) &&
        \\Number.isNaN(Number('\u180E')) && !Number.isFinite('2') && isFinite('2')
    , null)).boolean);
}

test "parseFloat and parseInt consume only a valid prefix; lexical bindings shadow intrinsics" {
    var state: State = .{};
    try std.testing.expect((try state.run(
        \\parseFloat('  -.5e+2junk') === -50 &&
        \\parseFloat('4e-?') === 4 && parseFloat('3_2') === 3 &&
        \\parseInt('  -0x1f!', 0) === -31 && parseInt('F!', 16) === 15 &&
        \\parseInt('1o',25) === 49 && Object.is(parseInt('-0'), -0) &&
        \\Number.isNaN(parseInt('101', 1)) && Object.is(Number.MIN_VALUE, 5e-324) &&
        \\String(1e21) === '1e+21' && String(1e-7) === '1e-7'
    , null)).boolean);
    try std.testing.expectError(error.InvalidOperands, state.run("let Math = 3; Math.round(1)", null));
    try std.testing.expectError(error.MissingBinding, state.run("typeof NaN; let NaN = 3;", null));
    try std.testing.expectEqualStrings("number", (try state.run("typeof Infinity", null)).string.slice());
}

test "primitive operators follow JavaScript coercion, UTF-16 ordering and power grammar" {
    var state: State = .{};
    try std.testing.expect((try state.run(
        \\+true === 1 && Object.is(-null, -0) && +' 0x12 ' === 18 &&
        \\null == undefined && !(null == 0) && '1' == true && !('true' == true) &&
        \\3 + '1' === '31' && 5 - true === 4 && 2 * '6' === 12 && '8' / 2 === 4 &&
        \\'\uD83D\uDE00' < '\uE000' && '\uE000' > '\uD83D\uDE00' &&
        \\(6 & 3) === 2 && (2 ^ 6) === 4 && (1 | 2) === 3 && ~'1' === -2 &&
        \\(1 << 33) === 2 && (-1 >>> 0) === 4294967295 && (-8 >> true) === -4 &&
        \\2 ** 3 ** 2 === 512 && (2 ** -2) === 0.25 && (-2) ** 2 === 4
    , null)).boolean);
    try std.testing.expectError(error.InvalidSyntax, state.run("-2 ** 2", null));
    try std.testing.expectError(error.InvalidSyntax, state.run("false && -2 ** 2", null));
    try std.testing.expect((try state.run("let update_value = '2'; ++update_value === 3 && update_value-- === 3 && update_value === 2", null)).boolean);
    try std.testing.expectError(error.ImmutableBinding, state.run("const fixed_update = 1; fixed_update++;", null));
    try std.testing.expectError(error.MissingBinding, state.run("typeof absent_update++", null));
    try std.testing.expectError(error.InvalidSyntax, state.run("update_value /*\n*/ ++", null));
}

test "script var is hoisted out of inactive blocks and retains lexical early errors" {
    var state: State = .{};
    try std.testing.expect((try state.run(
        \\let initial = hidden; if(false) {var hidden = 9;}
        \\{var exposed = 3, second = exposed + 4;} var exposed;
        \\let result = 0; {let exposed = 99; result = exposed;}
        \\typeof initial === 'undefined' && hidden === undefined && exposed === 3 && second === 7 && result === 99
    , null)).boolean);
    try std.testing.expectEqual(@as(f64, 8), (try state.run("var exposed = 8; exposed", null)).number);
    try std.testing.expectError(error.DuplicateBinding, state.run("{let conflict; {var conflict;}}", null));
    try std.testing.expectError(error.DuplicateBinding, state.run("{var collision;} const collision = 1;", null));
    try std.testing.expectError(error.MissingBinding, state.run("var rollback = 9; missing", null));
    try std.testing.expect(state.get("rollback") == null);
}

test "token trivia separates restricted postfix update and supports grouped prefix references" {
    var state: State = .{};
    try std.testing.expect((try state.run(
        "var x=1\u{2028}++\u{00a0}((x)); x /*\u{2029}*/ --x; // end\u{2028}x === 1;",
        null,
    )).boolean);
    try std.testing.expect((try state.run("x\n+ 2 === 3;", null)).boolean);
    try std.testing.expectError(error.InvalidSyntax, state.run("x\n++\n++\nx", null));
    try std.testing.expectError(error.InvalidSyntax, state.run("++(x + 1)", null));
}

test "legacy numeric and escape grammar is bounded by directive prologue strictness" {
    var state: State = .{};
    try std.testing.expect((try state.run(
        \\00077 === 63 && 09.5 === 9.5 && 08e1 === 80 &&
        \\"\377" === "\u00ff" && "\400" === " 0" && "\08" === "\x008" && "\9" === "9"
    , null)).boolean);
    try std.testing.expect((try state.run(
        \\"use\x20strict"; 077 === 63
    , null)).boolean);
    try std.testing.expect((try state.run(
        \\"use strict"; "\0" === "\x00"
    , null)).boolean);
    for ([_][]const u8{ "'use strict'; 077", "'directive'\n'use strict'\n08", "'use strict'; '\\8'", "'use strict'; '\\08'", "00_0", "09_9", "01.2", "'\\x0G'", "'\\u12'" }) |source| {
        try std.testing.expectError(error.InvalidSyntax, state.run(source, null));
    }
    try std.testing.expect((try state.run("debugger; true", null)).boolean);
    try std.testing.expectError(error.InvalidSyntax, state.run("var debugger = 1;", null));
    try std.testing.expect((try state.run(
        \\"use strict"; "\u{1f600}" === "\ud83d\ude00" && "\q" === "q"
    , null)).boolean);
    try std.testing.expectError(error.InvalidSyntax, state.run("'\\u{110000}'", null));
    try std.testing.expectError(error.InvalidSyntax, state.run("const case = 1;", null));
    try std.testing.expectError(error.UnsupportedSyntax, state.run("with (value) {}", null));
}

test "engine diagnostic establishes actual failure phase rather than error-name inference" {
    var state: State = .{};
    var phase: ?FailurePhase = null;
    try std.testing.expectError(error.InvalidSyntax, state.runBudgetWithPhase("'use strict'; 077", null, default_steps, &phase));
    try std.testing.expectEqual(FailurePhase.parse, phase.?);
    try std.testing.expectError(error.MissingBinding, state.runBudgetWithPhase("missing", null, default_steps, &phase));
    try std.testing.expectEqual(FailurePhase.runtime, phase.?);
    _ = try state.runBudgetWithPhase("077", null, default_steps, &phase);
    try std.testing.expect(phase == null);
}

test "arbitrary precision values have exact signed semantics" {
    var state: State = .{};
    var decimal: [bigint_decimal_capacity]u8 = undefined;
    const large = try state.run("0x1_0000_0000_0000_0000_0000_0000_0000_0000n * -3n", null);
    try std.testing.expectEqualStrings("-1020847100762815390390123822295304634368", try state.formatBigInt(large, &decimal));
    try std.testing.expect((try state.run(
        "let n=123456789012345678901234567890n; -7n / 3n === -2n && -7n % 3n === -1n && " ++
            "-7n >> 1n === -4n && -7n << -1n === -4n && ~0n === -1n && " ++
            "9007199254740993n > 9007199254740992 && 1n < 1.1 && -1n > -1.1 && " ++
            "123n == ' 123 ' && 1n != null && Object.is(0n, -0n) && BigInt('0x1f') === 31n && " ++
            "'ABC' + 17n === 'ABC17' && ++n === 123456789012345678901234567891n",
        null,
    )).boolean);
    try std.testing.expectError(error.BigIntRangeError, state.run("2n ** (-1n)", null));
    try std.testing.expectError(error.BigIntRangeError, state.run("2n / 0n", null));
    try std.testing.expectError(error.BigIntTypeError, state.run("2n + 2", null));
    try std.testing.expectError(error.BigIntTypeError, state.run("1n >>> 2n", null));
    try std.testing.expectError(error.BigIntTypeError, state.run("Math.abs(1n)", null));
    try std.testing.expectError(error.BigIntTypeError, state.run("+1n", null));
}

test "transactions preserve BigInts on exhaustion and discard dead storage on commit" {
    var state: State = .{};
    var decimal: [bigint_decimal_capacity]u8 = undefined;
    const old = try state.run("let saved=12345678901234567890n; saved", null);
    const before_epoch = state.bigints.epoch;
    const before_limbs = state.bigints.len;
    const opening = "saved=77n;";
    const statement = "1n<<1023n;";
    var script: [opening.len + 130 * statement.len]u8 = undefined;
    @memcpy(script[0..opening.len], opening);
    for (0..130) |i| @memcpy(script[opening.len + i * statement.len ..][0..statement.len], statement);
    try std.testing.expectError(error.BigIntLimit, state.run(&script, null));
    try std.testing.expectEqual(before_epoch, state.bigints.epoch);
    try std.testing.expectEqual(before_limbs, state.bigints.len);
    try std.testing.expectEqualStrings("12345678901234567890", try state.formatBigInt(old, &decimal));
    try std.testing.expectEqual(before_epoch, state.bigints.epoch);
    const end = 80 * statement.len;
    for (0..80) |i| @memcpy(script[i * statement.len ..][0..statement.len], statement);
    @memcpy(script[end..][0..5], "saved");
    const current = try state.run(script[0 .. end + 5], null);
    try std.testing.expectEqualStrings("12345678901234567890", try state.formatBigInt(current, &decimal));
    try std.testing.expectEqual(before_limbs, state.bigints.len);
    try std.testing.expectError(error.StaleBigInt, state.formatBigInt(old, &decimal));
    try std.testing.expectError(error.BigIntLimit, state.run("1n << 4096n", null));
    const boundary = try state.run("1n << 4095n", null);
    try std.testing.expectEqual(@as(usize, 1233), (try state.formatBigInt(boundary, &decimal)).len);
}

test "ordinary host callbacks cannot receive transaction BigInts" {
    const Stub = struct {
        fn call(_: *anyopaque, _: []const u8, _: []const Value) ?Value {
            @panic("VM-owned BigInt crossed the ordinary host boundary");
        }
    };
    var unused: u8 = 0;
    var state: State = .{};
    try std.testing.expectError(error.HostRejected, state.run("fixture.record(123n)", .{ .ctx = &unused, .call = Stub.call }));
}

test "width wrapping uses finite ToIndex and primitive ToBigInt semantics" {
    var state: State = .{};
    try std.testing.expect((try state.run(
        "BigInt.asIntN(8, 255n) === -1n && BigInt.asUintN(8, -2n) === 254n && " ++
            "BigInt.asIntN(8, -129n) === 127n && BigInt.asIntN(8, -128n) === -128n && " ++
            "BigInt.asUintN(0, 99n) === 0n && BigInt.asUintN(8.9, '257') === 1n && " ++
            "BigInt.asIntN(5000, -7n) === -7n && BigInt.asUintN(5000, 7n) === 7n",
        null,
    )).boolean);
    try std.testing.expectError(error.BigIntRangeError, state.run("BigInt.asUintN(-1, 0n)", null));
    try std.testing.expectError(error.BigIntTypeError, state.run("BigInt.asIntN(8, 3)", null));
    try std.testing.expectError(error.BigIntLimit, state.run("BigInt.asUintN(5000, -7n)", null));
}

test "bounded math builtins cover signed results and exceptional conversions" {
    var state: State = .{};
    const samples = [_]struct { input: []const u8, expected: f64 }{
        .{ .input = "Math.clz32(4294967297)", .expected = 31 },
        .{ .input = "Math.imul(65535, 65535)", .expected = -131071 },
        .{ .input = "Math.sqrt(-0)", .expected = -0.0 },
        .{ .input = "Math.cbrt(-0)", .expected = -0.0 },
        .{ .input = "Math.f16round(1.00048828125)", .expected = 1 },
        .{ .input = "Math.f16round(-0.000000001)", .expected = -0.0 },
        .{ .input = "Math.hypot(3, 4)", .expected = 5 },
        .{ .input = "Math.hypot(5e-324, 5e-324)", .expected = 5e-324 },
        .{ .input = "Math.hypot(NaN, Infinity)", .expected = std.math.inf(f64) },
        .{ .input = "Math.hypot(-0, -0)", .expected = 0.0 },
    };
    for (samples) |sample| {
        const found = try state.run(sample.input, null);
        try std.testing.expect(sameValue(found, .{ .number = sample.expected }));
    }
    try std.testing.expectError(error.BigIntTypeError, state.run("Math.imul(3, 2n)", null));
    try std.testing.expectError(error.BigIntTypeError, state.run("Math.hypot(Infinity, 3, 2n)", null));
    try std.testing.expect(std.math.isFinite((try state.run("Math.hypot(1e308, 1e308)", null)).number));
}

test "native exp and log variants preserve domain and tiny deltas" {
    var state: State = .{};
    const samples = [_]struct { input: []const u8, expected: f64 }{
        .{ .input = "Math.exp(-Infinity)", .expected = 0 },
        .{ .input = "Math.log(-0)", .expected = -std.math.inf(f64) },
        .{ .input = "Math.expm1(-0)", .expected = -0.0 },
        .{ .input = "Math.log1p(-0)", .expected = -0.0 },
        .{ .input = "Math.expm1(1e-30)", .expected = 1e-30 },
        .{ .input = "Math.log1p(-1e-30)", .expected = -1e-30 },
        .{ .input = "Math.log1p(-2)", .expected = std.math.nan(f64) },
        .{ .input = "Math.log2(0.125)", .expected = -3 },
        .{ .input = "Math.log10('1000')", .expected = 3 },
    };
    for (samples) |sample| {
        const found = try state.run(sample.input, null);
        try std.testing.expect(sameValue(found, .{ .number = sample.expected }));
    }
    try std.testing.expectError(error.BigIntTypeError, state.run("Math.log2(2n)", null));
}

test "primitive string methods use UTF-16 offsets and distinguish relative and clamped indexes" {
    var state: State = .{};
    const found = try state.run("const sample = '😍ababa'; sample.lastIndexOf('ba', NaN) === 5 && sample.indexOf('a') === 2 && sample.length === 7", null);
    try std.testing.expect(found == .boolean and found.boolean);
}

test "string member dispatch targets only represented primitives and preserves the transaction" {
    var state: State = .{};
    _ = try state.run("let saved = 'prior';", null);
    try std.testing.expectError(error.InvalidString, state.run("saved = 'changed'; '\xed\xa0\x80';", null));
    try std.testing.expectEqualStrings("prior", state.get("saved").?.string.slice());
    const output = try state.run("String('  😍ab  ').trim().slice(0,-1) + ('abc'.substring(2,1))", null);
    try std.testing.expectEqualStrings("😍ab", output.string.slice());
    try std.testing.expectError(error.UnsupportedSyntax, state.run("'a'.constructor()", null));
    try std.testing.expectError(error.MissingBinding, state.run("typeof ((unresolvable)).length", null));
    try std.testing.expectError(error.BigIntTypeError, state.run("'abc'.indexOf('b', 1n)", null));
}

test "large failed scan is fuel-budgeted and rolls back earlier assignments" {
    var state: State = .{};
    _ = try state.run("let saved = 4;", null);
    const long_text: [200]u8 = @splat('a');
    const term = @as([52]u8, @splat('a')) ++ "b";
    try std.testing.expectError(error.WorkLimit, state.runBudget("saved = 5; '" ++ long_text ++ "'.includes('" ++ term ++ "');", null, 96));
    try std.testing.expectEqual(4, state.get("saved").?.number);
}

test "primitive assignment is right associative, snapshots compound left values and respects grouping" {
    var state: State = .{};
    const output = try state.run("let a=2; let b=3; a += (a = b *= 4); (a) **= 2; a+b;", null);
    try std.testing.expectEqual(208, output.number);
    const result = try state.run("let x=5n; x <<= 3n; x ^= 4n; x -= 2n; String(x);", null);
    try std.testing.expectEqualStrings("42", result.string.slice());
}

test "logical assignments skip effects and writes to immutable short-circuited bindings" {
    var state: State = .{};
    const result = try state.run("const a=0; const b=1; const c=false; a &&= missing(); b ||= missing(); c ??= missing();", null);
    try std.testing.expect(result == .boolean and !result.boolean);
    _ = try state.run("let published=5;", null);
    try std.testing.expectError(error.ImmutableBinding, state.run("published=9; a ||= (published=10);", null));
    try std.testing.expectEqual(5, state.get("published").?.number);
    try std.testing.expectError(error.InvalidSyntax, state.run("published=9; a &&= (1 + );", null));
    try std.testing.expectEqual(5, state.get("published").?.number);
}

test "compound reads unresolved or TDZ left binding before right host effects" {
    var state: State = .{};
    try std.testing.expectError(error.MissingBinding, state.run("missing += hook.read();", null));
    try std.testing.expectError(error.MissingBinding, state.run("x &&= hook.read(); let x;", null));
    try std.testing.expectError(error.InvalidSyntax, state.run("'str'.length += 1;", null));
}

test "logical assignment dispatches selected host exactly once; inactive and parse-invalid paths are inert" {
    var state: State = .{};
    var sink: TestSink = .{};
    const host: Host = .{ .ctx = &sink, .call = TestSink.callback };
    const result = try state.run("let a = true; let b = false; a ||= fixture.join('wrong',true); b &&= fixture.join('wrong',true); b ||= fixture.join('right',true);", host);
    try std.testing.expectEqualStrings("right", result.string.slice());
    try std.testing.expectEqual(1, sink.calls);
    try std.testing.expectError(error.InvalidSyntax, state.run("a &&= fixture.join('unpublished',true); b ||= (1 + );", host));
    try std.testing.expectEqual(1, sink.calls);
    try std.testing.expectError(error.MissingBinding, state.run("not_declared += fixture.join('wrong',true);", host));
    try std.testing.expectEqual(1, sink.calls);
}

test "nullish binary grammar rejects both mixed chain directions before any host evaluation" {
    var state: State = .{};
    var sink: TestSink = .{};
    const host: Host = .{ .ctx = &sink, .call = TestSink.callback };
    for ([_][]const u8{ "0 && 0 ?? true", "0 || 0 ?? true", "0 ?? 0 && true", "0 ?? 0 || true" }) |source| {
        var phase: ?FailurePhase = null;
        var text = try String.init("fixture.join('never',true); ");
        try text.append(source);
        try std.testing.expectError(error.InvalidSyntax, state.runBudgetWithPhase(text.slice(), host, default_steps, &phase));
        try std.testing.expectEqual(FailurePhase.parse, phase.?);
        try std.testing.expectEqual(0, sink.calls);
    }
    try std.testing.expectEqual(0, (try state.run("false && (null ?? 3) ? 99 : (0 ?? fixture.join('never',true))", host)).number);
    try std.testing.expectEqual(42, (try state.run("(undefined ?? null ?? 42) || 0", host)).number);
    try std.testing.expectEqual(6, (try state.run("null ?? (0 || 6)", host)).number);
    try std.testing.expectEqual(0, sink.calls);
}

test "classic loops preserve head binding scope and distinguish break from continue updates" {
    var state: State = .{};
    const result = try state.run(
        "let i=99; let ticks=0; let acc=0; for (let i=0;i<6;i+=(++ticks>0?1:0)) {if (i===2) continue; if(i===4) break; acc+=i;} acc*100 + ticks*10 + (i===99?1:0);",
        null,
    );
    try std.testing.expectEqual(441, result.number);
}

test "while and do-while honor condition order and consume abrupt controls only in inner loop" {
    var state: State = .{};
    const result = try state.run(
        "let a=0; let b=0; do {a++; if(a===1) continue; while(true){b++;break;} if(a===3) break;} while(a<9); a*10+b;",
        null,
    );
    try std.testing.expectEqual(32, result.number);
}

test "loop exhaustion refuses to commit prior state and parse-invalid inactive branches stay inert" {
    var state: State = .{};
    _ = try state.run("let saved=8;", null);
    try std.testing.expectError(error.WorkLimit, state.runBudget("saved=9; for (;;);", null, 40));
    try std.testing.expectEqual(8, state.get("saved").?.number);
    try std.testing.expectError(error.InvalidSyntax, state.run("while(false) { (1+); }", null));
    try std.testing.expectError(error.InvalidSyntax, state.run("break;", null));
    try std.testing.expectError(error.InvalidSyntax, state.run("{continue;}", null));
    try std.testing.expectError(error.UnsupportedSyntax, state.run("for(;;) break outer;", null));
}

test "switch searches past default and falls through without reevaluating selectors" {
    var state: State = .{};
    var sink: TestSink = .{};
    const host: Host = .{ .ctx = &sink, .call = TestSink.callback };
    const result = try state.run("let a=0; switch ('first') { default: a=99; case fixture.join('first',true): a+=1; case fixture.join('not-called',true): a+=2; } a;", host);
    try std.testing.expectEqual(3, result.number);
    try std.testing.expectEqual(1, sink.calls);
    const fallback = try state.run("let trace=''; switch ('none') {case (trace += 'a'): break; default: trace+='b'; case (trace += 'c'): trace += 'd';} trace;", null);
    try std.testing.expectEqualStrings("acbd", fallback.string.slice());
}

test "switch strict matching distinguishes Number and BigInt, matches signed zero, and misses NaN" {
    var state: State = .{};
    const result = try state.run("let n=0; switch (2n) {case 2: n=99;break; case 2n: n+=2;break;} switch(-0){case 0: n+=3;break;} switch(NaN){case NaN: n=99;break; default:n+=7;} n;", null);
    try std.testing.expectEqual(12, result.number);
}

test "switch consumes break but preserves continuation for its enclosing loop" {
    var state: State = .{};
    const result = try state.run("let n=0; for(let i=0;i<4;i++){switch(i){case 0: continue; case 2: break; default:n+=10;} n++;} n;", null);
    try std.testing.expectEqual(23, result.number);
    try std.testing.expectError(error.InvalidSyntax, state.run("switch(0){default:continue;}", null));
}

test "switch scope begins after discriminant and spans selectors and fallthrough bodies" {
    var state: State = .{};
    const result = try state.run("let x=1;let seen=0;switch(x){case 1:let x=4;case 2:seen=x;break;} seen*10+x;", null);
    try std.testing.expectEqual(41, result.number);
    try std.testing.expectError(error.MissingBinding, state.run("switch(x){case x:let x=9;}", null));
    try std.testing.expectError(error.DuplicateBinding, state.run("switch(0){case 1:let y; default:const y=2;}", null));
    try std.testing.expectError(error.InvalidSyntax, state.run("switch(0){default:; default:;}", null));
}

test "hoisted functions use a fresh lexical frame and do not inherit caller locals" {
    var state: State = .{};
    const value = try state.run("let outer=2; let answer=caller(7); function caller(outer){return add(3)+outer;} function add(n){var local=n+outer;return local;} answer;", null);
    try std.testing.expectEqual(12, value.number);
    try std.testing.expect(state.get("local") == null);
    try std.testing.expect(state.get("caller") == null);
    try std.testing.expectError(error.HostRejected, state.run("caller(1)", null));
}

test "defaults are sequential with TDZ and body locals begin after the parameter phase" {
    var state: State = .{};
    const result = try state.run("let outer=8; function f(a=outer,b=a+2,){var outer=99;return b;} f();", null);
    try std.testing.expectEqual(10, result.number);
    try std.testing.expectError(error.MissingBinding, state.run("function later(a=b,b=3){return a;} later();", null));
    try std.testing.expectError(error.MissingBinding, state.run("function self(a=a){return a;} self();", null));
    try std.testing.expectError(error.DuplicateBinding, state.run("function conflicted(a){let a;} conflicted(1);", null));
}

test "return leaves nested loop and switch before any subsequent host callback" {
    var state: State = .{};
    var sink: TestSink = .{};
    const host: Host = .{ .ctx = &sink, .call = TestSink.callback };
    const result = try state.run("function f(x){do {switch(x){case 1:return 12;}}while(fixture.join('never',true)); fixture.join('never',true); } f(1);", host);
    try std.testing.expectEqual(12, result.number);
    try std.testing.expectEqual(0, sink.calls);
    const no_result = try state.run("function bare(){return\nfixture.join('never',true);} bare();", host);
    try std.testing.expect(no_result == .undefined);
    try std.testing.expectEqual(0, sink.calls);
}

test "recursion is bounded by the actual lexical call frame and rolls back mutations" {
    var state: State = .{};
    _ = try state.run("let count=0;", null);
    const value = try state.run("function factorial(a){if(a<2)return 1; return a*factorial(a-1);} factorial(3);", null);
    try std.testing.expectEqual(6, value.number);
    try std.testing.expectError(error.DepthLimit, state.run("function spin(){count++;return spin();} spin();", null));
    try std.testing.expectEqual(0, state.get("count").?.number);
    const status = try state.run("function kind(a,b=5){return a+b;} typeof ((kind)) === 'function' && kind.length === 1 && kind(2) === 7;", null);
    try std.testing.expect(status == .boolean and status.boolean);
}

test "strict directives are scoped to the function body and reject non-simple lists" {
    var state: State = .{};
    const result = try state.run("function strict(){'use strict';return 1;} 077 + strict();", null);
    try std.testing.expectEqual(64, result.number);
    try std.testing.expectError(error.InvalidSyntax, state.run("function strict(){'use strict';return 077;}", null));
    try std.testing.expectError(error.InvalidSyntax, state.run("function strict(a=7){'use strict'}", null));
    try std.testing.expectError(error.InvalidSyntax, state.run("function strict(a,a){'use strict'}", null));
    const duplicate = try state.run("function choose(a,a){return a;} choose(1,2);", null);
    try std.testing.expectEqual(2, duplicate.number);
}

test "try uses lexical catch and propagates primitive throw across call frames" {
    var vm: State = .{};
    const value = try vm.run(
        "let outside=8; function f(){throw 'result';} " ++
            "try{outside=1+f();}catch(outside){if(outside==='result') outside='shadow';} outside;",
        null,
    );
    try std.testing.expectEqual(@as(f64, 8), value.number);
}

test "finally preserves pending completion unless it completes abruptly" {
    var vm: State = .{};
    const value = try vm.run(
        "let side=0;function r(){try{return 4;}finally{side+=1;}} " ++
            "function t(){try{return 0;}finally{throw 2;}} " ++
            "let total=r();try{t();}catch(e){total+=e;}total+side;",
        null,
    );
    try std.testing.expectEqual(@as(f64, 7), value.number);
    try std.testing.expectEqual(@as(f64, 9), (try vm.run(
        "function override(){try{throw 2;}finally{return 9;}} override();",
        null,
    )).number);
}

test "try controls unwind loops and retain nested caught throw payloads" {
    var vm: State = .{};
    const value = try vm.run(
        "let n=0;for(let i=0;i<4;i++){try{continue;}finally{n++;if(i===1)break;}} " ++
            "try{try{throw 7;}finally{try{throw 3;}catch(x){n+=x;}}}catch(x){n+=x;}n;",
        null,
    );
    try std.testing.expectEqual(@as(f64, 12), value.number);
}

test "uncaught throw rolls back; budgets and host rejection are never catchable" {
    var vm: State = .{};
    _ = try vm.run("let x=4;", null);
    try std.testing.expectError(error.ScriptThrow, vm.run("try{x=5;throw 1n;}finally{x=8;}", null));
    try std.testing.expectEqual(@as(f64, 4), vm.get("x").?.number);
    try std.testing.expectError(error.WorkLimit, vm.runBudget("try{while(true){}}catch{x=9;}finally{x=9;}", null, 50));
    try std.testing.expectError(error.HostRejected, vm.run("try{absentHost();}catch{x=9;}", null));
    try std.testing.expectEqual(@as(f64, 4), vm.get("x").?.number);
}

test "throw restricted production and catch lexical early errors precede any effects" {
    var vm: State = .{};
    try std.testing.expectError(error.InvalidSyntax, vm.run("throw /*\n*/ 1;", null));
    try std.testing.expectError(error.InvalidSyntax, vm.run("try{}", null));
    try std.testing.expectError(error.DuplicateBinding, vm.run("try{}catch(a){let a=1;}", null));
    try std.testing.expectEqual(@as(f64, 3), (try vm.run(
        "var x=3;try{throw 4;}catch(x){var x=5;} x;",
        null,
    )).number);
}

test "array holes and explicit undefined differ across large sparse indexes and lengths" {
    var vm: State = .{};
    const x = try vm.run(
        "const a=[,undefined,]; a[4294967294]=8;a[4294967295]=9; " ++
            "a.length===4294967295 && !(0 in a) && (1 in a) && a[1]===undefined && a[4294967294]===8 && a[4294967295]===9;",
        null,
    );
    try std.testing.expect(x.boolean);
    const shrunk = try vm.run("a.length=1; a.length===1 && !(1 in a) && a[4294967295]===9;", null);
    try std.testing.expect(shrunk.boolean);
}

test "ordinary object own properties alias with reference identity, computed keys, and shallow writes" {
    var vm: State = .{};
    const x = try vm.run(
        "const key='named';const int=3;const a={[key]:{int}, '01':1, 1:2, constructor:7};" ++
            "const alias=a; alias.named.int+=5; a.one ??=9; " ++
            "Object.is(a,alias) && a !== {} && a.named.int===8 && a['01']===1 && a[1]===2 && a.one===9 && a.constructor===7;",
        null,
    );
    try std.testing.expect(x.boolean);
}

test "property writes capture receiver and key before the right side and roll back on failure" {
    var vm: State = .{};
    _ = try vm.run("let a={v:1};let alias=a;let i=0;", null);
    const x = try vm.run(
        "a[i=i+1] = (a={replacement:true}).replacement; alias[1]===true && a[1]===undefined && i===1;",
        null,
    );
    try std.testing.expect(x.boolean);
    try std.testing.expectError(error.ScriptThrow, vm.run("alias.v=5;alias.l=[2,4];throw 9;", null));
    try std.testing.expect((try vm.run("alias.v===1 && !Object.hasOwn(alias,'l');", null)).boolean);
}

test "heap BigInt properties survive transaction compaction and preserve aliasing" {
    var vm: State = .{};
    _ = try vm.run("const a={b:18446744073709551617n};a.self=a;", null);
    _ = try vm.run("a.b+=2n;", null);
    try std.testing.expect((try vm.run("a.self===a && a.b===18446744073709551619n;", null)).boolean);
}

test "heap limits are explicit and no object capability reaches either host callback" {
    const Protected = struct {
        fn call(ctx: *anyopaque, _: []const u8, values: []const Value, _: View) ?Value {
            const count: *usize = @ptrCast(@alignCast(ctx));
            count.* += 1;
            if (values.len != 0) return values[0];
            return .{ .object = .{ .slot = 0, .epoch = 1 } };
        }
    };
    var count: usize = 0;
    const host: Host = .{ .ctx = &count, .call_with_view = Protected.call };
    var vm: State = .{};
    try std.testing.expectError(error.HostRejected, vm.run("host.send([]);", host));
    try std.testing.expectEqual(@as(usize, 0), count);
    try std.testing.expectError(error.HostRejected, vm.run("host.receive();", host));
    try std.testing.expectEqual(@as(usize, 1), count);
    try std.testing.expectError(error.ObjectLimit, vm.run("for(let i=0; i<25; i++) {let tmp=[];}", null));
    try std.testing.expectEqual(@as(u16, 0), vm.objects.object_count);
    try std.testing.expectError(error.PropertyLimit, vm.run("const a=[];for(let i=0;i<129;i++) {a[i]=i;}", null));
    try std.testing.expectEqual(@as(u16, 0), vm.objects.property_count);
}

test "blocked object coercions, method dispatch and magic proto writes cannot become host effects" {
    var vm: State = .{};
    try std.testing.expectError(error.UnsupportedSyntax, vm.run("let a={__proto__:null};", null));
    try std.testing.expectError(error.UnsupportedSyntax, vm.run("let a={};a.__proto__=null;", null));
    try std.testing.expectError(error.UnsupportedSyntax, vm.run("let a=[];Number(a);", null));
    try std.testing.expectError(error.UnsupportedSyntax, vm.run("let a=[];a.toLocaleString();", null));
    const x = try vm.run("let a={['__proto__']:123};a.__proto__===123 && Object.hasOwn(a,'__proto__');", null);
    try std.testing.expect(x.boolean);
}

test "delete preserves array length and refuses nonconfigurable length in strict mode" {
    var vm: State = .{};
    const x = try vm.run(
        "const a=[1,2]; const o={x:undefined}; (delete a[0]) && !(0 in a) && a.length===2 " ++
            "&& !delete a.length && !!Object.hasOwn(o,'x') && delete o.x && !Object.hasOwn(o,'x');",
        null,
    );
    try std.testing.expect(x.boolean);
    try std.testing.expectError(error.InvalidOperands, vm.run("'use strict';delete a.length;", null));
    try std.testing.expectError(error.InvalidSyntax, vm.run("'use strict';delete (a);", null));
}

test "ordinary Error constructor brands and throws an actual record" {
    var vm: State = .{};
    const value = try vm.run(
        "const sentinel={code:7}; let ok=false; " ++
            "try{throw new TypeError('denied',{cause:sentinel});}" ++
            "catch(e){ok=e.name==='TypeError' && e.message==='denied' && e.cause===sentinel && e.toString()==='TypeError: denied';}" ++
            "ok && (new Error()).message==='' && !Object.hasOwn(Error(),'message') && String(new RangeError(2))==='RangeError: 2';",
        null,
    );
    try std.testing.expect(value.boolean);
}

test "legacy Test262Error is confined to isolation and an entered throw cannot pass" {
    var state: State = .{};
    var ctx: u8 = 0;
    const harness: Host = .{ .ctx = &ctx, .test262_errors = true };
    try std.testing.expectError(error.MissingBinding, state.run("new Test262Error('test only');", null));
    try std.testing.expect((try state.run("if(false) throw new Test262Error('unreached'); true;", harness)).boolean);
    try std.testing.expectError(error.ScriptThrow, state.run("if(true) throw new Test262Error('did not pass');", harness));
    try std.testing.expect((try state.run(
        "let good=false;try{throw new Test262Error('denied');}" ++
            "catch(e){good=e.name===undefined && e.message==='denied' && e.toString()==='Test262Error: denied';} good;",
        harness,
    )).boolean);
}

test "array lookup covers tagged equality, holes, NaN and explicit optional positions" {
    var vm: State = .{};
    const result = try vm.run(
        "const z={};const a=[,undefined,NaN,z,1,1]; " ++
            "a.at(-1)===1 && a.at(-7)===undefined && a.indexOf(undefined)===1 && " ++
            "a.indexOf(NaN)===-1 && a.includes(NaN) && Array(1).includes(undefined) && " ++
            "a.lastIndexOf(1)===5 && a.lastIndexOf(1,undefined)===-1 && a.indexOf(z)===3;",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "array methods construct and copy sparse results without flattening records or mutating input" {
    var vm: State = .{};
    const result = try vm.run(
        "const a=new Array(3); const o={v:1}; a[1]=o; " ++
            "const b=a.slice(-2).concat(Array.of(9),o); " ++
            "b.length===4 && b[0]===o && !(1 in b) && b[2]===9 && b[3]===o && a.length===3 && !(0 in a);",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "array mutations preserve aliases, hole shape and overlap order" {
    var vm: State = .{};
    const result = try vm.run(
        "const a=[1,,3]; const b=a; a.unshift(8); a.push(9); " ++
            "let valid=(a.shift()===8 && a.pop()===9 && a.reverse()===b && !(1 in b)); " ++
            "a.copyWithin(1,0,2); a.fill(7,2); " ++
            "valid && a.join(':')==='3:3:7' && a.toString()==='3,3,7';",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "borrowed array lookups support own-data array-like records without crossing the host seam" {
    var vm: State = .{};
    const value = try vm.run(
        "const object={length:3,1:undefined,2:5}; " ++
            "typeof Array.prototype.at==='function' && typeof Array==='function' && " ++
            "Array.prototype.indexOf.call(object,undefined)===1 && " ++
            "Array.prototype.at.call(object,-1)===5 && Array.prototype.join.call(object,':')==='::5';",
        null,
    );
    try std.testing.expect(value.boolean);
}

test "failed greedy mutation and unsupported dispatch are transactional" {
    var vm: State = .{};
    _ = try vm.run("const a=[1,2,3];", null);
    try std.testing.expectError(error.ScriptThrow, vm.run("a.shift(); a.fill(8); throw 9;", null));
    try std.testing.expectEqualStrings("1,2,3", (try vm.run("a.join();", null)).string.slice());
    try std.testing.expectError(error.WorkLimit, vm.runBudget("a.length=10000; a.reverse();", null, 100));
    try std.testing.expectEqual(@as(f64, 3), (try vm.run("a.length;", null)).number);
    try std.testing.expectError(error.UnsupportedSyntax, vm.run("a.push=1; a.push(5);", null));
}

test "disabled fixture global cannot evaluate an argument in the real host" {
    const Callback = struct {
        fn run(ctx: *anyopaque, _: []const u8, _: []const Value) ?Value {
            const count: *usize = @ptrCast(@alignCast(ctx));
            count.* += 1;
            return .undefined;
        }
    };
    var vm: State = .{};
    var count: usize = 0;
    const host: Host = .{ .ctx = &count, .call = Callback.run };
    try std.testing.expectError(error.MissingBinding, vm.run("new Test262Error(host.write());", host));
    try std.testing.expectError(error.MissingBinding, vm.run("Test262Error(host.write());", host));
    try std.testing.expectEqual(@as(usize, 0), count);
}

test "first-class closure identity and shared lexical cells survive return and shadow caller locals" {
    var vm: State = .{};
    const result = try vm.run(
        "function counter(seed){let n=seed;return {inc:()=>++n,read:function(){return n;}};} " ++
            "function run(n,f){return f();} const a=counter(1), b=counter(10);" ++
            "const alias=a.inc;alias===a.inc && a.inc!==b.inc && run(99,alias)===2 && a.read()===2 && b.read()===10 && a.inc()===3;",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "callables from prior transactions cannot access recycled source or local callback capabilities" {
    const Callback = struct {
        fn run(_: *anyopaque, _: []const u8, _: []const Value) ?Value {
            return .undefined;
        }
    };
    var vm: State = .{};
    var ctx: u8 = 0;
    const host: Host = .{ .ctx = &ctx, .call = Callback.run };
    try std.testing.expectError(error.HostRejected, vm.run("host.write(()=>7);", host));
    _ = try vm.run("const saved=[()=>1];", null);
    try std.testing.expectError(error.ExpiredCallable, vm.run("saved[0]();", null));
}

test "function expressions recurse by internal name and strict this is caller-selected" {
    var vm: State = .{};
    const result = try vm.run(
        "const f=function inside(n){return n<2?1:n*inside(n-1);}; " ++
            "const user={n:3, run:function(){'use strict';return (()=>this.n)();}};" ++
            "f(4)===24 && typeof inside==='undefined' && user.run()===3 && " ++
            "(function(){'use strict';return this;})()===undefined;",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "let loop callback captures get a different cell per iteration" {
    var vm: State = .{};
    const result = try vm.run(
        "let out=[]; for(let i=0;i<3;i++)out.push(()=>i);out[0]()===0 && out[1]()===1 && out[2]()===2;",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "array callbacks snapshot length and observe mutations with correct hole treatment" {
    var vm: State = .{};
    const result = try vm.run(
        "const from=[1,,3,4]; const thisArg={delta:2}; const out=from.map(function(x,i,a){ " ++
            "if(i===0){a[1]=8;delete a[2];a.push(9);} return this.delta+x;},thisArg); " ++
            "out.length===4 && out[0]===3 && out[1]===10 && !(2 in out) && out[3]===6 && from[4]===9 && " ++
            "from.findIndex(x=>x===undefined)===2 && from.findLastIndex(x=>x<9)===3;",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "array early exits, reducers and callback throw behavior stay internal to the VM" {
    var vm: State = .{};
    const result = try vm.run(
        "const a=[1,2,,3];let visits=0;const f=a.filter(x=>x>1);const skip=a.some(x=>{visits++;return x===2;}); " ++
            "const sum=a.reduce((acc,v,i,self)=>acc+v+i+self.length,0); let thrown=false;" ++
            "try{a.forEach(x=>{if(x===2)throw 7;});}catch(e){thrown=e===7;}" ++
            "f.length===2 && f[0]===2 && f[1]===3 && skip && visits===2 && sum===22 && " ++
            "a.reduceRight((acc,v)=>acc-v)===0 && a.every(x=>x>0) && thrown;",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "canonical UTF-16 preserves isolated halves, joins pairs and never leaks to ordinary host" {
    var state: State = .{};
    const result = try state.run("var h = '\\uD83D'; var l = '\\u{DC1D}'; " ++
        "(h+l)==='🐝' && '\\uD83D\\uDC1D'==='🐝' && h.length===1 && " ++
        "'🐝'.charAt(0)===h && '🐝'[1]===l && '🐝'.at(-1)===l && " ++
        "'🐝'.slice(0,1)===h && '🐝'.substring(1,2)===l && '🐝'.indexOf(l)===1 && " ++
        "'🐝'.concat(h,l)==='🐝🐝' && h.codePointAt(0)===55357 && " ++
        "'🐝'.codePointAt(0)===128029 && '🐝'.codePointAt(1)===56349 && 'あ'<h;", null);
    try std.testing.expect(result == .boolean and result.boolean);
    const isolated = try state.run("h", null);
    try std.testing.expectError(error.InvalidString, isolated.string.utf8());
    try std.testing.expectError(error.InvalidString, String.init("\xed\xa0\x80"));
    const Guard = struct {
        fn receive(ctx: *anyopaque, _: []const u8, _: []const Value) ?Value {
            const seen: *bool = @ptrCast(@alignCast(ctx));
            seen.* = true;
            return .undefined;
        }
    };
    var seen = false;
    try std.testing.expectError(error.HostRejected, state.run("externalSink(h);", .{ .ctx = &seen, .call = Guard.receive }));
    try std.testing.expect(!seen);
    _ = try state.run("externalSink(h + l);", .{ .ctx = &seen, .call = Guard.receive });
    try std.testing.expect(seen);
}

test "String static construction and well-formed projection operate on real code units" {
    var state: State = .{};
    const flags = try state.run(
        \\String.fromCharCode(65537, -65535, NaN) === '\u0001\u0001\u0000' &&
        \\String.fromCharCode(55357, 56349) === '🐝' &&
        \\String.fromCodePoint(128029) === '🐝' &&
        \\!String.fromCodePoint(0xD800).isWellFormed() &&
        \\String.fromCharCode(0xD800).toWellFormed() === '�' &&
        \\('🐝' + '\uD800').toWellFormed() === '🐝�';
    , null);
    try std.testing.expect(flags == .boolean and flags.boolean);
    const caught = try state.run(
        \\var ok = 0;
        \\try { String.fromCodePoint(3.5); } catch (err) { if (err instanceof RangeError) ok += 1; }
        \\try { String.fromCharCode(2n); } catch (err) { if (err instanceof TypeError) ok += 1; }
        \\ok === 2;
    , null);
    try std.testing.expect(caught == .boolean and caught.boolean);
}

test "String padding truncates and joins surrogate units without altering empty fills" {
    var state: State = .{};
    const result = try state.run(
        \\'é'.padStart(4, '🐝') === '🐝\uD83Dé' &&
        \\'\uD83D'.padEnd(2, '\uDC1D') === '🐝' &&
        \\'a'.padEnd(4) === 'a   ' && 'a'.padStart(Infinity, '') === 'a' &&
        \\'abc'.padEnd(-1) === 'abc';
    , null);
    try std.testing.expect(result == .boolean and result.boolean);
}

test "fixture array comparisons see holes and SameValue but expose no heap object" {
    const callback = struct {
        fn verdict(ctx: *anyopaque, passed: bool) bool {
            const counter: *usize = @ptrCast(@alignCast(ctx));
            counter.* += 1;
            return passed;
        }
    }.verdict;
    var state: State = .{};
    var n: usize = 0;
    const host: Host = .{ .ctx = &n, .fixture_heap_verdict = callback };
    try std.testing.expectError(error.HostRejected, state.run("assert.compareArray([], []);", null));
    const value = try state.run(
        "var datum={kind:3}; assert.compareArray([,NaN,1n,datum],[undefined,NaN,1n,datum]); assert.sameValue(datum,datum); assert.notSameValue(datum,{}); " ++
            "compareArray([0],[-0])===false && compareArray([],[])===true;",
        host,
    );
    try std.testing.expect(value == .boolean and value.boolean and n == 3);
    try std.testing.expectError(error.HostRejected, state.run("assert.compareArray([0],[-0]);", host));
    try std.testing.expectEqual(@as(usize, 4), n);
}
test "function-body declarations hoist with lexical captures and sibling recursion" {
    var vm: State = .{};
    const result = try vm.run(
        "function outer(x){return one(4);function one(n){return n===0?x:two(n-1);}function two(n){return one(n-1);}}outer(7);",
        null,
    );
    try std.testing.expectEqual(@as(f64, 7), result.number);
}

test "direct arguments reads match mapped sloppy parameters and strict unmapped arguments" {
    var vm: State = .{};
    const result = try vm.run(
        "function sloppy(n){n=9;return arguments.length===2 && arguments[0]===9 && arguments[1]===3;}" ++
            "function strict(n){'use strict';n=9;return arguments[0]===2;} " ++
            "sloppy(2,3) && strict(2) && Array.prototype.map.length===1 && Array.prototype.filter.name==='filter';",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "sloppy array callback treats callable thisArg as the supplied object identity" {
    var vm: State = .{};
    const result = try vm.run(
        "const receiver=function(){};[1].some(function(){return this===receiver;},receiver);",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "combined wrapper, String built-in and callable identities use genuine semantics" {
    var state: State = .{};
    const v = try state.run(
        "const f=x=>x+1, n=new Number(65); const error=new TypeError('x');" ++
            "Object(f)===f && (f instanceof Object) && error instanceof Error && !(error instanceof RangeError) && " ++
            "String.fromCharCode(n)==='A' && [n].map(x=>f(+x))[0]===66;",
        null,
    );
    try std.testing.expect(v.boolean);
}

test "sloppy observable primitive this is a fresh native wrapper per invocation" {
    var vm: State = .{};
    const value = try vm.run(
        "const wrappers=[1,2].map(function(){const lexical=()=>this;return lexical();},false);" ++
            "wrappers[0]!==wrappers[1] && wrappers[0].valueOf()===false && " ++
            "[1].every(function(){return this.valueOf()===101 && typeof this==='object';},101) && " ++
            "[1].every(function(){return this.valueOf()==='abc' && this.length===3;},'abc') && " ++
            "[1].some(function(){'use strict';return this===false;},false);",
        null,
    );
    try std.testing.expect(value.boolean);
}

test "an unused sloppy thisArg does not exhaust object storage" {
    var vm: State = .{};
    const value = try vm.run(
        "const inputs=[];for(let n=0;n<48;n++)inputs.push(n);" ++
            "inputs.reduce((sum,v)=>sum+v,0)===1128 && inputs.every(function(v){return v>=0;},true);",
        null,
    );
    try std.testing.expect(value.boolean);
}

test "array copy-by-change densifies holes but splice preserves them" {
    var vm: State = .{};
    const result = try vm.run(
        "const a=[,1,,3];const b=a.toReversed();const c=a.toSpliced(1,1,8,9);" ++
            "const d=a.with(-1,7);const removed=a.splice(0,2,5);" ++
            "(0 in b) && (3 in b) && b[0]===3 && b[3]===undefined && " ++
            "c.length===5 && (0 in c) && c[1]===8 && c[2]===9 && c[4]===3 && " ++
            "d[3]===7 && (0 in d) && removed.length===2 && !(0 in removed) && removed[1]===1 && a[0]===5 && !(1 in a) && a[2]===3;",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "sort is stable, notices neither newly gathered values nor holes during comparisons" {
    var vm: State = .{};
    const result = try vm.run(
        "const first={n:1,i:'a'}, second={n:1,i:'b'};const a=[second,,first,{n:0}];" ++
            "const sorted=a.toSorted((x,y)=>x.n-y.n);const inplace=a.sort((x,y)=>x.n-y.n);" ++
            "const lexical=[2,10,1].sort();sorted[1]===second && sorted[2]===first && " ++
            "(3 in sorted) && sorted[3]===undefined && !(3 in a) && a===inplace && lexical.join() === '1,10,2';",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "flat handles actual nested arrays, and flatMap flattens exactly one level" {
    var vm: State = .{};
    const result = try vm.run(
        "const flat=[1,,[2,,[3]]].flat(2);const mapped=[1,,2].flatMap(x=>[[x],x]);" ++
            "flat.join()==='1,2,3' && mapped.length===4 && Array.isArray(mapped[0]) && mapped[2][0]===2 && mapped[3]===2;",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "borrowed array iteration reads virtual String code units, not code points" {
    var vm: State = .{};
    const result = try vm.run(
        "const chars=Array.prototype.map.call('A😀',c=>c.charCodeAt(0));" ++
            "chars.length===3 && chars[0]===65 && chars[1]===55357 && chars[2]===56832 && " ++
            "Array.prototype.filter.call(new String('ab'),x=>x==='b').join()==='b';",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "isolated assert.throws tests actual exact brands and does not turn fuel refusal into a pass" {
    const Verdict = struct {
        fn callback(ctx: *anyopaque, pass: bool) bool {
            const calls: *usize = @ptrCast(@alignCast(ctx));
            calls.* += 1;
            return pass;
        }
    };
    var vm: State = .{};
    var calls: usize = 0;
    const profile: Host = .{ .ctx = &calls, .fixture_heap_verdict = Verdict.callback };
    _ = try vm.run("assert.throws(TypeError,()=>[1].map(7));assert.throws(TypeError,()=>Array.prototype.reduce.call(null,()=>1));", profile);
    try std.testing.expectEqual(@as(usize, 2), calls);
    try std.testing.expectError(error.HostRejected, vm.run("assert.throws(Error,()=>{throw new TypeError();});", profile));
    try std.testing.expectEqual(@as(usize, 3), calls);
    try std.testing.expectError(error.WorkLimit, vm.runBudget("assert.throws(Error,()=>{while(true){}});", profile, 50));
    try std.testing.expectEqual(@as(usize, 3), calls);
    try std.testing.expectError(error.HostRejected, vm.run("assert.throws(TypeError,()=>{throw new TypeError();});", null));
    const value = try vm.run("const A=TypeError; const e=A('bad'); typeof A==='function' && A.name==='TypeError' && e.name==='TypeError';", null);
    try std.testing.expect(value.boolean);
}

test "own data descriptor defaults, partial updates, copy independence and own-only observation" {
    var vm: State = .{};
    const result = try vm.run(
        "let o={base:1};const original=Object.getOwnPropertyDescriptor(o,'base');" ++
            "const result=Object.defineProperty(o,'new',{});" ++
            "Object.defineProperty(o,'base',{value:2});" ++
            "const a=Object.getOwnPropertyDescriptor(o,'new');" ++
            "const b=Object.getOwnPropertyDescriptor(o,'base');" ++
            "original.value=100;" ++
            "result===o && a.value===undefined && !a.writable && !a.enumerable && !a.configurable " ++
            "&& o.base===2 && b.value===2 && b.writable && b.enumerable && b.configurable " ++
            "&& Object.getOwnPropertyDescriptor(o,'toString')===undefined && !Object.hasOwn(a,'get') " ++
            "&& Object.prototype.propertyIsEnumerable.call(o,'base') && !Object.prototype.propertyIsEnumerable.call(o,'new');",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "ordinary nonwritable writes and nonconfigurable deletes differ in strict/sloppy mode" {
    var vm: State = .{};
    const result = try vm.run(
        "let o={};Object.defineProperty(o,'x',{value:4});" ++
            "const assignment=(o.x=9);const removed=delete o.x;" ++
            "function strictSet(){'use strict';o.x=13;}" ++
            "function strictDelete(){'use strict';delete o.x;}" ++
            "let s=false;let d=false;try{strictSet();}catch(e){s=e.name==='TypeError';}" ++
            "try{strictDelete();}catch(e){d=e.name==='TypeError';}" ++
            "assignment===9 && !removed && s && d && o.x===4;",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "descriptor transition boundaries use ECMAScript SameValue without mutation on failure" {
    var vm: State = .{};
    const result = try vm.run(
        "let o={};Object.defineProperty(o,'n',{value:NaN});Object.defineProperty(o,'n',{value:NaN});" ++
            "Object.defineProperty(o,'z',{value:-0,writable:true});Object.defineProperty(o,'z',{value:-0,writable:false});" ++
            "let failed=0;try{Object.defineProperty(o,'z',{value:0});}catch(e){if(e.name==='TypeError')failed+=1;}" ++
            "try{Object.defineProperty(o,'z',{writable:true});}catch(e){if(e.name==='TypeError')failed+=1;}" ++
            "try{Object.defineProperty(o,'z',{enumerable:true});}catch(e){if(e.name==='TypeError')failed+=1;}" ++
            "try{Object.defineProperty(o,'z',{configurable:true});}catch(e){if(e.name==='TypeError')failed+=1;}" ++
            "Object.defineProperty(o,'p',{value:4,configurable:'yes'});Object.defineProperty(o,'p',{enumerable:true});" ++
            "const p=Object.getOwnPropertyDescriptor(o,'p');const z=Object.getOwnPropertyDescriptor(o,'z');" ++
            "failed===4 && Object.is(z.value,-0) && !z.writable && !z.enumerable && !z.configurable " ++
            "&& p.value===4 && !p.writable && p.enumerable && p.configurable && delete o.p && !Object.hasOwn(o,'p');",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "descriptor scope refuses accessors and array exotics with transactional rollback" {
    var vm: State = .{};
    _ = try vm.run("let ordinary={x:1};let a=[1];", null);
    try std.testing.expectError(error.UnsupportedSyntax, vm.run("ordinary.x=2;Object.defineProperty(ordinary,'x',{get:undefined});", null));
    try std.testing.expectError(error.ScriptThrow, vm.run("Object.defineProperty(a,'length',{configurable:true});", null));
    try std.testing.expect((try vm.run("ordinary.x===1 && a.length===1;", null)).boolean);
}

test "ordinary prototype chains preserve inherited data, native identity, and owner attributes" {
    var vm: State = .{};
    const result = try vm.run(
        "const proto={x:1};Object.defineProperty(proto,'readonly',{value:2}); " ++
            "const obj=Object.create(proto); obj.readonly=9; obj.x=3; " ++
            "proto.isPrototypeOf(obj) && Object.getPrototypeOf(obj)===proto && Object.getPrototypeOf(proto)===Object.prototype && " ++
            "obj.readonly===2 && !Object.hasOwn(obj,'readonly') && ('readonly' in obj) && obj.hasOwnProperty('x') && " ++
            "obj.propertyIsEnumerable('x') && !obj.propertyIsEnumerable('readonly') && Object.getPrototypeOf(Object.prototype)===null;",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "prototype mutation rejects cycles, non-extensible changes, and Object prototype changes" {
    var vm: State = .{};
    const result = try vm.run(
        "const a={},b={};Object.setPrototypeOf(a,b);let count=0;" ++
            "try{Object.setPrototypeOf(b,a);}catch(e){if(e.name==='TypeError')count++;}" ++
            "Object.preventExtensions(a);Object.setPrototypeOf(a,b);" ++
            "try{Object.setPrototypeOf(a,null);}catch(e){if(e.name==='TypeError')count++;}" ++
            "try{Object.setPrototypeOf(Object.prototype,{});}catch(e){if(e.name==='TypeError')count++;}" ++
            "const naked=Object.create(null);naked.__proto__=4;" ++
            "count===3 && Object.getPrototypeOf(a)===b && Object.getPrototypeOf(naked)===null && " ++
            "naked.__proto__===4 && !('toString' in naked);",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "array methods are genuine native callable identities that can be borrowed or stored" {
    var vm: State = .{};
    const result = try vm.run(
        "const proto=Array.prototype, data=Object.create({1:7});data.length=3;" ++
            "data.findIndex=proto.findIndex;const f=proto.indexOf;const ar=[1];" ++
            "Object.getPrototypeOf(ar)===proto && Array.isArray(proto) && ar.indexOf===f && " ++
            "data.findIndex(v=>v===7)===1 && f.call(data,7)===1 && f.apply(data,[7])===1 && " ++
            "proto.indexOf.name==='indexOf' && !proto.propertyIsEnumerable('indexOf');",
        null,
    );
    try std.testing.expect(result.boolean);
}

test "Object.create descriptors find inherited fields and new properties keep their specified attributes" {
    var vm: State = .{};
    const value = try vm.run(
        "const data=Object.create({value:7,writable:true});" ++
            "const o=Object.create(null,{x:data});o.x=9;" ++
            "o.x===9 && !Object.getOwnPropertyDescriptor(o,'x').enumerable && Object.getPrototypeOf(o)===null;",
        null,
    );
    try std.testing.expect(value.boolean);
}

test "Array.from distinguishes iterator code points from indexed UTF16 and snapshots only array-likes" {
    var vm: State = .{};
    const value = try vm.run(
        "const str=Array.from('X😀', (v,i)=>v+i);const object=Object.create({1:5});object.length=2;" ++
            "const arr=[1,2];const out=Array.from(arr,(v,i)=>{if(i===0)arr.push(3);return v*2;});" ++
            "const like=Array.from(object,function(v,i){object.length=0;return i===0?this.delta:v;},{delta:7});" ++
            "str.length===2 && str[1]==='😀1' && out.join()==='2,4,6' && like.join()==='7,5' && " ++
            "Array.from(Array(2)).hasOwnProperty(0);",
        null,
    );
    try std.testing.expect(value.boolean);
}

test "Object values and entries enumerate own keys in integer and insertion order" {
    var vm: State = .{};
    const value = try vm.run(
        "const o=Object.create({hiddenFromOwn:1});o.b=2;o[10]=3;o[1]=4;o.a=5; " ++
            "Object.defineProperty(o,'nonenum',{value:7});const values=Object.values(o), entries=Object.entries(o);" ++
            "values.join()==='4,3,2,5' && entries[0][0]==='1' && entries[2][0]==='b' && entries[3][1]===5 && " ++
            "Object.values('aβ').join()==='a,β' && Object.entries([,9])[0][0]==='1';",
        null,
    );
    try std.testing.expect(value.boolean);
}

test "intrinsic instanceof checks actual prototypes rather than Array brand" {
    var vm: State = .{};
    const value = try vm.run(
        "const actual=[];const imitation=Object.create(Array.prototype);const naked=Object.create(null);" ++
            "actual instanceof Array && imitation instanceof Array && !Array.isArray(imitation) && " ++
            "!(Array.prototype instanceof Array) && !(naked instanceof Object) && (Array.prototype instanceof Object);",
        null,
    );
    try std.testing.expect(value.boolean);
}

test "literal split uses UTF-16 units, explicit limits and real own-array holes" {
    var state: State = .{};
    const actual = try state.run(
        \\const cells = '🐝'.split('');
        \\const stripes = 'a--b--'.split('--');
        \\const borrowed = String.prototype.split.call(1232, '2', 2);
        \\cells.length===2 && cells[0]==='\uD83D' && cells[1]==='\uDC1D' &&
        \\stripes.length===3 && stripes[0]==='a' && stripes[1]==='b' && stripes[2]==='' &&
        \\borrowed.length===2 && borrowed[0]==='1' && borrowed[1]==='3' &&
        \\''.split('').length===0 && ''.split('x').length===1 &&
        \\'x'.split(undefined,0).length===0;
    , null);
    try std.testing.expect(actual == .boolean and actual.boolean);
}

test "literal replacements use UTF-16 positions, exact substitutions and VM callback values" {
    var state: State = .{};
    const actual = try state.run(
        \\let trace='';
        \\const got = '🐝aa'.replaceAll('a', (part,pos,text) => { trace+=pos; return part+text.length; });
        \\got==='🐝a4a4' && trace==='23' && 'foo'.replace('o','[$`][$&][$\'][$$]')==="f[f][o][o][$]o" &&
        \\'ab'.replaceAll('','-')==='-a-b-' && 'ab'.replaceAll('a','$1$0$<v>')==='$1$0$<v>b' &&
        \\'🐝🐝'.replaceAll('\uDC1D','x')==='\uD83Dx\uD83Dx';
    , null);
    try std.testing.expect(actual == .boolean and actual.boolean);
}

test "default case conversion is culture independent and respects full Unicode mappings" {
    var state: State = .{};
    const result = try state.run(
        \\'ΟΣ ΣΑ AΣ́! İ'.toLowerCase()==='ος σα aς́! i̇' &&
        \\String.prototype.toUpperCase.call('Straße ﬃ 𐐨')==='STRASSE FFI 𐐀' &&
        \\'Ω🐝ab'.substr(-3,2)==='\uDC1Da';
    , null);
    try std.testing.expect(result == .boolean and result.boolean);
}

test "String method metadata carries alias names and specified arities" {
    var state: State = .{};
    const result = try state.run("String.length===1 && typeof String.fromCharCode==='function' && typeof String.prototype.split==='function' && " ++
        "String.prototype.split.length===2 && String.prototype.trimLeft.name==='trimStart' && " ++
        "String.prototype.trimEnd.length===0 && String.prototype.substr.name==='substr' && String.fromCodePoint.length===1;", null);
    try std.testing.expect(result == .boolean and result.boolean);
}

test "Number decimal formatting coerces live own methods before nonfinite selection" {
    var vm: State = .{};
    const v = try vm.run(
        \\let count=0;
        \\let arg={n:2,valueOf:function(){count+=1;return this.n;}};
        \\let fallback={valueOf:function(){return this;},toString:function(){return "1";}};
        \\let abrupt={valueOf:function(){throw new Error("digits");}};
        \\let failed=false;
        \\try{NaN.toExponential(abrupt);}catch(e){failed=e.message==="digits";}
        \\NaN.toPrecision(arg)==="NaN" && count===1 && failed &&
        \\new Number(1.25).toFixed(fallback)==="1.3" && (123.456).toPrecision([2])==="1.2e+2";
    , null);
    try std.testing.expect(v == .boolean and v.boolean);
}
