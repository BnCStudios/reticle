//! Strict RFC 8259 JSON.parse and JSON.stringify with bounded depth, output
//! budgets, UTF-16 surrogate pair decoding, circular-reference detection,
//! optional reviver/replacer, and space indentation.

const std = @import("std");
const value = @import("value.zig");
const vm_mod = @import("vm.zig");

const Value = value.Value;
const Vm = vm_mod.Vm;

fn vmFromOpaque(ptr: *anyopaque) *Vm {
    return @ptrCast(@alignCast(ptr));
}

// ---------------------------------------------------------------------------
// RFC 8259 JSON.parse
// ---------------------------------------------------------------------------

const JsonParser = struct {
    vm: *Vm,
    src: []const u8,
    pos: usize = 0,
    depth: usize = 0,

    fn skipWs(self: *JsonParser) void {
        while (self.pos < self.src.len) : (self.pos += 1) {
            // RFC 8259 section 2: only space (0x20), tab (0x09), LF (0x0A), CR (0x0D).
            switch (self.src[self.pos]) {
                ' ', '\t', '\r', '\n' => {},
                else => break,
            }
        }
    }

    fn parseValue(self: *JsonParser) vm_mod.Error!Value {
        self.skipWs();
        if (self.pos >= self.src.len) return self.vm.throwJsError("SyntaxError", "Unexpected end of JSON input");
        if (self.depth >= self.vm.limits.max_json_depth) {
            return self.vm.throwJsError("RangeError", "JSON nesting depth exceeded");
        }

        return switch (self.src[self.pos]) {
            '{' => self.parseObject(),
            '[' => self.parseArray(),
            '"' => .{ .string = try self.parseString() },
            't' => self.parseLiteral("true", .{ .bool_val = true }),
            'f' => self.parseLiteral("false", .{ .bool_val = false }),
            'n' => self.parseLiteral("null", .null_val),
            '-', '0'...'9' => self.parseNumber(),
            else => self.vm.throwJsError("SyntaxError", "Unexpected token in JSON"),
        };
    }

    fn parseLiteral(self: *JsonParser, lit: []const u8, val: Value) vm_mod.Error!Value {
        if (std.mem.startsWith(u8, self.src[self.pos..], lit)) {
            self.pos += lit.len;
            return val;
        }
        return self.vm.throwJsError("SyntaxError", "Invalid JSON literal");
    }

    /// Strict RFC 8259 section 6 number grammar:
    /// number = [ minus ] int [ frac ] [ exp ]
    /// int    = zero / ( digit1-9 *DIGIT )
    /// frac   = decimal-point 1*DIGIT
    /// exp    = e [ minus / plus ] 1*DIGIT
    fn parseNumber(self: *JsonParser) vm_mod.Error!Value {
        const start = self.pos;
        if (self.pos < self.src.len and self.src[self.pos] == '-') self.pos += 1;

        if (self.pos >= self.src.len) return self.vm.throwJsError("SyntaxError", "Invalid JSON number");
        if (self.src[self.pos] == '0') {
            self.pos += 1;
            // Leading zero cannot be followed directly by another digit.
            if (self.pos < self.src.len and self.src[self.pos] >= '0' and self.src[self.pos] <= '9') {
                return self.vm.throwJsError("SyntaxError", "Leading zero in JSON number");
            }
        } else if (self.src[self.pos] >= '1' and self.src[self.pos] <= '9') {
            self.pos += 1;
            while (self.pos < self.src.len and self.src[self.pos] >= '0' and self.src[self.pos] <= '9') {
                self.pos += 1;
            }
        } else {
            return self.vm.throwJsError("SyntaxError", "Invalid JSON number");
        }

        if (self.pos < self.src.len and self.src[self.pos] == '.') {
            self.pos += 1;
            const frac_start = self.pos;
            while (self.pos < self.src.len and self.src[self.pos] >= '0' and self.src[self.pos] <= '9') {
                self.pos += 1;
            }
            if (self.pos == frac_start) {
                return self.vm.throwJsError("SyntaxError", "Unterminated fractional part in JSON number");
            }
        }

        if (self.pos < self.src.len and (self.src[self.pos] == 'e' or self.src[self.pos] == 'E')) {
            self.pos += 1;
            if (self.pos < self.src.len and (self.src[self.pos] == '+' or self.src[self.pos] == '-')) {
                self.pos += 1;
            }
            const exp_start = self.pos;
            while (self.pos < self.src.len and self.src[self.pos] >= '0' and self.src[self.pos] <= '9') {
                self.pos += 1;
            }
            if (self.pos == exp_start) {
                return self.vm.throwJsError("SyntaxError", "Unterminated exponent in JSON number");
            }
        }

        const n = std.fmt.parseFloat(f64, self.src[start..self.pos]) catch {
            return self.vm.throwJsError("SyntaxError", "Invalid JSON number");
        };
        return .{ .number = n };
    }

    fn parseHex4(self: *JsonParser) vm_mod.Error!u16 {
        if (self.pos + 4 > self.src.len) {
            return self.vm.throwJsError("SyntaxError", "Invalid unicode escape in JSON");
        }
        const v = std.fmt.parseInt(u16, self.src[self.pos .. self.pos + 4], 16) catch {
            return self.vm.throwJsError("SyntaxError", "Invalid unicode escape in JSON");
        };
        self.pos += 4;
        return v;
    }

    fn parseString(self: *JsonParser) vm_mod.Error!*value.JsString {
        if (self.pos >= self.src.len or self.src[self.pos] != '"') {
            return self.vm.throwJsError("SyntaxError", "Expected JSON string");
        }
        self.pos += 1;
        var buf: std.ArrayListUnmanaged(u8) = .empty;
        defer buf.deinit(self.vm.backing);

        while (self.pos < self.src.len) {
            const c = self.src[self.pos];
            self.pos += 1;
            if (c == '"') return try self.vm.heap.newString(buf.items);
            // RFC 8259 section 7: unescaped control characters U+0000..U+001F are forbidden.
            if (c < 0x20) {
                return self.vm.throwJsError("SyntaxError", "Unescaped control character in JSON string");
            }
            if (c == '\\') {
                if (self.pos >= self.src.len) {
                    return self.vm.throwJsError("SyntaxError", "Unterminated escape in JSON string");
                }
                const esc = self.src[self.pos];
                self.pos += 1;
                switch (esc) {
                    '"' => try buf.append(self.vm.backing, '"'),
                    '\\' => try buf.append(self.vm.backing, '\\'),
                    '/' => try buf.append(self.vm.backing, '/'),
                    'b' => try buf.append(self.vm.backing, 0x08),
                    'f' => try buf.append(self.vm.backing, 0x0c),
                    'n' => try buf.append(self.vm.backing, '\n'),
                    'r' => try buf.append(self.vm.backing, '\r'),
                    't' => try buf.append(self.vm.backing, '\t'),
                    'u' => {
                        const unit1 = try self.parseHex4();
                        var cp: u21 = unit1;
                        // Decode UTF-16 surrogate pairs when a high surrogate is followed by a low surrogate.
                        if (unit1 >= 0xD800 and unit1 <= 0xDBFF) {
                            if (self.pos + 6 <= self.src.len and self.src[self.pos] == '\\' and self.src[self.pos + 1] == 'u') {
                                const saved = self.pos;
                                self.pos += 2;
                                const unit2 = self.parseHex4() catch {
                                    self.pos = saved;
                                    return self.vm.throwJsError("SyntaxError", "Invalid unicode escape in JSON");
                                };
                                if (unit2 >= 0xDC00 and unit2 <= 0xDFFF) {
                                    cp = 0x10000 + ((@as(u21, unit1 - 0xD800) << 10) | @as(u21, unit2 - 0xDC00));
                                } else {
                                    self.pos = saved;
                                    cp = 0xFFFD;
                                }
                            } else {
                                cp = 0xFFFD;
                            }
                        } else if (unit1 >= 0xDC00 and unit1 <= 0xDFFF) {
                            cp = 0xFFFD;
                        }
                        var enc: [4]u8 = undefined;
                        const n = std.unicode.utf8Encode(cp, &enc) catch 0;
                        try buf.appendSlice(self.vm.backing, enc[0..n]);
                    },
                    else => return self.vm.throwJsError("SyntaxError", "Invalid escape in JSON string"),
                }
            } else {
                try buf.append(self.vm.backing, c);
            }
            if (buf.items.len > self.vm.limits.max_json_bytes) {
                return self.vm.throwJsError("RangeError", "JSON string exceeds size budget");
            }
        }
        return self.vm.throwJsError("SyntaxError", "Unterminated JSON string");
    }

    fn parseArray(self: *JsonParser) vm_mod.Error!Value {
        self.depth += 1;
        defer self.depth -= 1;
        self.pos += 1; // '['
        const arr = try self.vm.heap.newArray();
        self.skipWs();
        if (self.pos < self.src.len and self.src[self.pos] == ']') {
            self.pos += 1;
            return .{ .array = arr };
        }
        while (true) {
            const val = try self.parseValue();
            try arr.items.append(self.vm.heap.alloc(), val);
            self.skipWs();
            if (self.pos >= self.src.len) return self.vm.throwJsError("SyntaxError", "Unterminated JSON array");
            if (self.src[self.pos] == ']') {
                self.pos += 1;
                return .{ .array = arr };
            }
            if (self.src[self.pos] != ',') return self.vm.throwJsError("SyntaxError", "Expected ',' in JSON array");
            self.pos += 1;
        }
    }

    fn parseObject(self: *JsonParser) vm_mod.Error!Value {
        self.depth += 1;
        defer self.depth -= 1;
        self.pos += 1; // '{'
        const obj = try self.vm.heap.newObject(self.vm.object_proto);
        self.skipWs();
        if (self.pos < self.src.len and self.src[self.pos] == '}') {
            self.pos += 1;
            return .{ .object = obj };
        }
        while (true) {
            self.skipWs();
            const key = try self.parseString();
            self.skipWs();
            if (self.pos >= self.src.len or self.src[self.pos] != ':') {
                return self.vm.throwJsError("SyntaxError", "Expected ':' in JSON object");
            }
            self.pos += 1;
            const val = try self.parseValue();
            try obj.set(self.vm.heap.alloc(), key.bytes, val);
            self.skipWs();
            if (self.pos >= self.src.len) return self.vm.throwJsError("SyntaxError", "Unterminated JSON object");
            if (self.src[self.pos] == '}') {
                self.pos += 1;
                return .{ .object = obj };
            }
            if (self.src[self.pos] != ',') return self.vm.throwJsError("SyntaxError", "Expected ',' in JSON object");
            self.pos += 1;
        }
    }
};

fn internalizeJson(
    vm: *Vm,
    holder: Value,
    name: []const u8,
    reviver: Value,
    depth: usize,
) vm_mod.Error!Value {
    if (depth >= vm.limits.max_json_depth) {
        return vm.throwJsError("RangeError", "JSON reviver nesting depth exceeded");
    }
    const val = try vm.getProperty(holder, .{ .string = try vm.heap.newString(name) });
    switch (val) {
        .array => |arr| {
            var i: usize = 0;
            while (i < arr.items.items.len) : (i += 1) {
                var kbuf: [24]u8 = undefined;
                const kstr = std.fmt.bufPrint(&kbuf, "{d}", .{i}) catch unreachable;
                const new_el = try internalizeJson(vm, val, kstr, reviver, depth + 1);
                arr.items.items[i] = new_el;
            }
        },
        .object => |obj| {
            // Snapshot keys before reviver mutates object.
            const key_count = obj.props.items.len;
            const keys = try vm.backing.alloc([]const u8, key_count);
            defer vm.backing.free(keys);
            for (obj.props.items, 0..) |p, idx| keys[idx] = p.key;

            for (keys) |k| {
                const new_el = try internalizeJson(vm, val, k, reviver, depth + 1);
                if (new_el == .undefined) {
                    _ = obj.delete(k);
                } else {
                    try obj.set(vm.heap.alloc(), k, new_el);
                }
            }
        },
        else => {},
    }
    return try vm.callValue(reviver, holder, &.{
        .{ .string = try vm.heap.newString(name) },
        val,
    });
}

pub fn parse(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len == 0) return vm.throwJsError("SyntaxError", "JSON.parse requires input");
    const s = try vm.valueToString(args[0]);
    if (s.bytes.len > vm.limits.max_json_bytes) {
        return vm.throwJsError("RangeError", "JSON input exceeds size budget");
    }
    var jp = JsonParser{ .vm = vm, .src = s.bytes };
    const val = try jp.parseValue();
    jp.skipWs();
    if (jp.pos != jp.src.len) {
        return vm.throwJsError("SyntaxError", "Unexpected trailing characters in JSON");
    }

    if (args.len >= 2 and (args[1] == .function or args[1] == .native_fn)) {
        const root_holder = try vm.heap.newObject(vm.object_proto);
        try root_holder.set(vm.heap.alloc(), "", val);
        return try internalizeJson(vm, .{ .object = root_holder }, "", args[1], 0);
    }
    return val;
}

// ---------------------------------------------------------------------------
// RFC 8259 JSON.stringify
// ---------------------------------------------------------------------------

const Replacer = union(enum) {
    none,
    func: Value,
    allow_list: [][]const u8,
};

const Stringifier = struct {
    vm: *Vm,
    out: std.ArrayListUnmanaged(u8) = .empty,
    ancestors: std.ArrayListUnmanaged(usize) = .empty,
    replacer: Replacer = .none,
    indent: []const u8 = "",

    fn deinit(self: *Stringifier) void {
        self.out.deinit(self.vm.backing);
        self.ancestors.deinit(self.vm.backing);
    }

    fn checkBudget(self: *Stringifier, extra: usize) vm_mod.Error!void {
        if (self.out.items.len + extra > self.vm.limits.max_json_bytes) {
            return self.vm.throwJsError("RangeError", "JSON.stringify output exceeds size budget");
        }
    }

    fn appendByte(self: *Stringifier, b: u8) vm_mod.Error!void {
        try self.checkBudget(1);
        try self.out.append(self.vm.backing, b);
    }

    fn appendSlice(self: *Stringifier, bytes: []const u8) vm_mod.Error!void {
        try self.checkBudget(bytes.len);
        try self.out.appendSlice(self.vm.backing, bytes);
    }

    fn appendIndent(self: *Stringifier, level: usize) vm_mod.Error!void {
        if (self.indent.len == 0) return;
        try self.appendByte('\n');
        var i: usize = 0;
        while (i < level) : (i += 1) {
            try self.appendSlice(self.indent);
        }
    }

    fn appendJsonString(self: *Stringifier, bytes: []const u8) vm_mod.Error!void {
        try self.appendByte('"');
        for (bytes) |c| {
            switch (c) {
                '"' => try self.appendSlice("\\\""),
                '\\' => try self.appendSlice("\\\\"),
                '\n' => try self.appendSlice("\\n"),
                '\r' => try self.appendSlice("\\r"),
                '\t' => try self.appendSlice("\\t"),
                0x08 => try self.appendSlice("\\b"),
                0x0c => try self.appendSlice("\\f"),
                else => {
                    if (c < 0x20) {
                        var tmp: [6]u8 = undefined;
                        const s = std.fmt.bufPrint(&tmp, "\\u{x:0>4}", .{c}) catch unreachable;
                        try self.appendSlice(s);
                    } else {
                        try self.appendByte(c);
                    }
                },
            }
        }
        try self.appendByte('"');
    }

    fn pushAncestor(self: *Stringifier, ptr_id: usize) vm_mod.Error!void {
        for (self.ancestors.items) |a| {
            if (a == ptr_id) {
                return self.vm.throwJsError("TypeError", "Converting circular structure to JSON");
            }
        }
        try self.ancestors.append(self.vm.backing, ptr_id);
    }

    fn popAncestor(self: *Stringifier) void {
        _ = self.ancestors.pop();
    }

    fn prepareValue(self: *Stringifier, holder: Value, key: []const u8, raw_val: Value) vm_mod.Error!Value {
        var val = raw_val;
        // Invoke toJSON() if present on objects, BigInts, or URLs.
        if (val == .object or val == .bigint) {
            const lookup = if (val == .object) val.object else self.vm.bigint_proto;
            if (lookup.getProp("toJSON")) |p| {
                const to_json = if (p.getter) |g| try self.vm.callValue(g, val, &.{}) else if (p.setter != null) Value.undefined else p.val;
                if (to_json == .function or to_json == .native_fn) {
                    val = try self.vm.callValue(to_json, val, &.{
                        .{ .string = try self.vm.heap.newString(key) },
                    });
                }
            }
        } else if (val == .array) {
            if (val.array.props) |pr| {
                if (pr.getProp("toJSON")) |p| {
                    const to_json = if (p.getter) |g| try self.vm.callValue(g, val, &.{}) else if (p.setter != null) Value.undefined else p.val;
                    if (to_json == .function or to_json == .native_fn) {
                        val = try self.vm.callValue(to_json, val, &.{
                            .{ .string = try self.vm.heap.newString(key) },
                        });
                    }
                }
            }
        } else if (val == .url) {
            const href = try val.url.formatHrefAlloc(self.vm.backing);
            defer self.vm.backing.free(href);
            val = .{ .string = try self.vm.heap.newString(href) };
        }
        if (self.replacer == .func) {
            val = try self.vm.callValue(self.replacer.func, holder, &.{
                .{ .string = try self.vm.heap.newString(key) },
                val,
            });
        }
        if (val == .object) {
            if (val.object.bigint_data) |b| return .{ .bigint = b };
        }
        return val;
    }

    fn isOmitted(val: Value) bool {
        return val == .undefined or val == .function or val == .native_fn;
    }

    fn serializeVal(self: *Stringifier, val: Value, depth: usize) vm_mod.Error!void {
        if (depth >= self.vm.limits.max_json_depth) {
            return self.vm.throwJsError("RangeError", "JSON.stringify maximum nesting depth exceeded");
        }
        switch (val) {
            .null_val => try self.appendSlice("null"),
            .bool_val => |b| try self.appendSlice(if (b) "true" else "false"),
            .number => |n| {
                if (std.math.isNan(n) or std.math.isInf(n)) {
                    try self.appendSlice("null");
                } else {
                    const s = try value.formatNumberAlloc(self.vm.backing, n);
                    defer self.vm.backing.free(s);
                    try self.appendSlice(s);
                }
            },
            .bigint => return self.vm.throwJsError("TypeError", "Do not know how to serialize a BigInt"),
            .string => |s| try self.appendJsonString(s.bytes),
            .array => |arr| {
                try self.pushAncestor(@intFromPtr(arr));
                defer self.popAncestor();

                if (arr.items.items.len == 0) {
                    try self.appendSlice("[]");
                    return;
                }
                try self.appendByte('[');
                for (arr.items.items, 0..) |item, i| {
                    if (i > 0) try self.appendByte(',');
                    try self.appendIndent(depth + 1);
                    var kbuf: [24]u8 = undefined;
                    const kstr = std.fmt.bufPrint(&kbuf, "{d}", .{i}) catch unreachable;
                    const prepared = try self.prepareValue(val, kstr, item);
                    if (isOmitted(prepared)) {
                        try self.appendSlice("null");
                    } else {
                        try self.serializeVal(prepared, depth + 1);
                    }
                }
                try self.appendIndent(depth);
                try self.appendByte(']');
            },
            .object => |obj| {
                try self.pushAncestor(@intFromPtr(obj));
                defer self.popAncestor();

                try self.appendByte('{');
                var first = true;

                switch (self.replacer) {
                    .allow_list => |allowed| {
                        for (allowed) |key| {
                            const prop = obj.getOwnProp(key) orelse continue;
                            const prop_val = if (prop.getter) |g|
                                try self.vm.callValue(g, val, &.{})
                            else if (prop.setter != null)
                                continue
                            else
                                prop.val;
                            const prepared = try self.prepareValue(val, key, prop_val);
                            if (isOmitted(prepared)) continue;
                            if (!first) try self.appendByte(',');
                            first = false;
                            try self.appendIndent(depth + 1);
                            try self.appendJsonString(key);
                            try self.appendSlice(if (self.indent.len > 0) ": " else ":");
                            try self.serializeVal(prepared, depth + 1);
                        }
                    },
                    else => {
                        // Snapshot keys so getters/replacers mutating `obj` cannot invalidate iteration.
                        const key_snap = try self.vm.backing.alloc([]const u8, obj.props.items.len);
                        defer self.vm.backing.free(key_snap);
                        for (obj.props.items, 0..) |p, idx| key_snap[idx] = p.key;

                        for (key_snap) |key| {
                            const prop = obj.getOwnProp(key) orelse continue;
                            const prop_val = if (prop.getter) |g|
                                try self.vm.callValue(g, val, &.{})
                            else if (prop.setter != null)
                                continue
                            else
                                prop.val;
                            const prepared = try self.prepareValue(val, key, prop_val);
                            if (isOmitted(prepared)) continue;
                            if (!first) try self.appendByte(',');
                            first = false;
                            try self.appendIndent(depth + 1);
                            try self.appendJsonString(key);
                            try self.appendSlice(if (self.indent.len > 0) ": " else ":");
                            try self.serializeVal(prepared, depth + 1);
                        }
                    },
                }
                if (!first) try self.appendIndent(depth);
                try self.appendByte('}');
            },
            else => try self.appendSlice("{}"),
        }
    }
};

pub fn stringify(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len == 0) return .undefined;

    var allow_keys: std.ArrayListUnmanaged([]const u8) = .empty;
    defer allow_keys.deinit(vm.backing);

    var replacer: Replacer = .none;
    if (args.len >= 2) {
        const rep = args[1];
        if (rep == .function or rep == .native_fn) {
            replacer = .{ .func = rep };
        } else if (rep == .array) {
            for (rep.array.items.items) |it| {
                if (it == .string or it == .number) {
                    const ks = (try vm.valueToString(it)).bytes;
                    var dup = false;
                    for (allow_keys.items) |existing| {
                        if (std.mem.eql(u8, existing, ks)) {
                            dup = true;
                            break;
                        }
                    }
                    if (!dup) try allow_keys.append(vm.backing, ks);
                }
            }
            replacer = .{ .allow_list = allow_keys.items };
        }
    }

    var indent_buf: [10]u8 = undefined;
    var indent: []const u8 = "";
    if (args.len >= 3) {
        const sp = args[2];
        if (sp == .number) {
            const n = sp.number;
            if (!std.math.isNan(n) and n > 0) {
                const count: usize = if (n >= 10.0) 10 else @intFromFloat(@trunc(n));
                @memset(indent_buf[0..count], ' ');
                indent = indent_buf[0..count];
            }
        } else if (sp == .string) {
            const len = @min(sp.string.bytes.len, 10);
            indent = sp.string.bytes[0..len];
        }
    }

    var st = Stringifier{
        .vm = vm,
        .replacer = replacer,
        .indent = indent,
    };
    defer st.deinit();

    const wrapper = try vm.heap.newObject(vm.object_proto);
    try wrapper.set(vm.heap.alloc(), "", args[0]);
    const root_val = try st.prepareValue(.{ .object = wrapper }, "", args[0]);
    if (Stringifier.isOmitted(root_val)) return .undefined;

    try st.serializeVal(root_val, 0);
    return .{ .string = try vm.heap.newString(st.out.items) };
}
