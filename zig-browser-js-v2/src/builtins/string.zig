const std = @import("std");
const common = @import("common.zig");
const install_fn = @import("install.zig");
const number_mod = @import("number.zig");
const string_patterns = @import("string_patterns.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Value = value.Value;
const Vm = vm_mod.Vm;
const copy_cost = common.copy_cost;
const vmFromOpaque = common.vmFromOpaque;

pub fn install(vm: *Vm) vm_mod.Error!void {
    // String.prototype
    try install_fn.method(vm, vm.string_proto, "slice", 2, stringSlice);
    try install_fn.method(vm, vm.string_proto, "substring", 2, stringSubstring);
    try install_fn.method(vm, vm.string_proto, "split", 2, stringSplit);
    try install_fn.method(vm, vm.string_proto, "trim", 0, stringTrim);
    try install_fn.method(vm, vm.string_proto, "trimStart", 0, stringTrimStart);
    try install_fn.method(vm, vm.string_proto, "trimEnd", 0, stringTrimEnd);
    try install_fn.method(vm, vm.string_proto, "replace", 2, string_patterns.stringReplace);
    try install_fn.method(vm, vm.string_proto, "replaceAll", 2, string_patterns.stringReplaceAll);
    try install_fn.method(vm, vm.string_proto, "match", 1, string_patterns.stringMatch);
    try install_fn.method(vm, vm.string_proto, "matchAll", 1, string_patterns.stringMatchAll);
    try install_fn.method(vm, vm.string_proto, "search", 1, string_patterns.stringSearch);
    try install_fn.method(vm, vm.string_proto, "startsWith", 1, stringStartsWith);
    try install_fn.method(vm, vm.string_proto, "endsWith", 1, stringEndsWith);
    try install_fn.method(vm, vm.string_proto, "includes", 1, stringIncludes);
    try install_fn.method(vm, vm.string_proto, "indexOf", 1, stringIndexOf);
    try install_fn.method(vm, vm.string_proto, "toLowerCase", 0, stringToLowerCase);
    try install_fn.method(vm, vm.string_proto, "toUpperCase", 0, stringToUpperCase);
    try install_fn.method(vm, vm.string_proto, "charAt", 1, stringCharAt);
    try install_fn.method(vm, vm.string_proto, "at", 1, stringAt);
    try install_fn.method(vm, vm.string_proto, "padStart", 1, stringPadStart);
    try install_fn.method(vm, vm.string_proto, "padEnd", 1, stringPadEnd);
    try install_fn.method(vm, vm.string_proto, "repeat", 1, stringRepeat);

    try install_fn.method(vm, vm.string_proto, "toString", 0, stringValueOf);
    try install_fn.method(vm, vm.string_proto, "valueOf", 0, stringValueOf);
    (try vm.string_proto.ensureRare(vm.heap.alloc())).primitive = .{ .string = try vm.heap.newString("") };

    // String constructor + statics
    const string_ctor = try install_fn.constructor(vm, "String", 1, stringCtor, vm.string_proto);
    try install_fn.method(vm, string_ctor.props.?, "fromCharCode", 1, stringFromCharCode);
}

fn stringCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len == 0) return try number_mod.wrapIfNew(vm, .{ .string = try vm.heap.newString("") });
    if (args[0] == .symbol and !vm.in_construct_call) {
        const formatted = try args[0].symbol.formatAlloc(vm.backing);
        defer vm.backing.free(formatted);
        return .{ .string = try vm.heap.newString(formatted) };
    }
    const in_new = vm.in_construct_call;
    const prim = Value{ .string = try vm.valueToString(args[0]) };
    return if (in_new) try vm.toObject(prim) else prim;
}

/// `String.prototype.toString` and `valueOf`.
fn stringValueOf(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    if (this_val == .string) return this_val;
    if (this_val == .object) if (this_val.object.primitive()) |p| if (p == .string) return p;
    return vmFromOpaque(vm_ptr).throwJsError("TypeError", "Receiver is not a String");
}

fn stringFromCharCode(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    var buf: std.ArrayListUnmanaged(u8) = .empty;
    defer buf.deinit(vm.backing);
    for (args) |a| {
        const cp: u21 = @intCast(@as(u16, @truncate(@as(u32, @bitCast((Value{ .number = try vm.toNumber(a) }).toInt32())))));
        var enc: [4]u8 = undefined;
        const n = std.unicode.utf8Encode(cp, &enc) catch 0;
        try buf.appendSlice(vm.backing, enc[0..n]);
    }
    return .{ .string = try vm.heap.newString(buf.items) };
}

pub fn requireString(vm: *Vm, this_val: Value) vm_mod.Error![]const u8 {
    return (try vm.valueToString(this_val)).bytes;
}

fn stringSlice(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try requireString(vm, this_val);
    const start = try common.relative(vm, common.arg(args, 0), s.len, 0);
    const end = try common.relative(vm, common.arg(args, 1), s.len, s.len);
    if (end <= start) return .{ .string = try vm.heap.newString("") };
    return .{ .string = try vm.heap.newString(s[start..end]) };
}

fn clampSubstringIdx(vm: *Vm, val: Value, len: usize) vm_mod.Error!usize {
    const n = try vm.toIntegerOrInfinity(val);
    if (n <= 0) return 0;
    if (std.math.isInf(n) or n >= @as(f64, @floatFromInt(len))) return len;
    return @intFromFloat(@trunc(n));
}

fn stringSubstring(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try requireString(vm, this_val);
    var start = if (args.len > 0 and args[0] != .undefined) try clampSubstringIdx(vm, args[0], s.len) else 0;
    var end = if (args.len > 1 and args[1] != .undefined) try clampSubstringIdx(vm, args[1], s.len) else s.len;
    if (start > end) {
        const tmp = start;
        start = end;
        end = tmp;
    }
    return .{ .string = try vm.heap.newString(s[start..end]) };
}

fn stringSplit(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try requireString(vm, this_val);
    const out = try vm.heap.newArray();
    if (args.len == 0 or args[0] == .undefined) {
        try out.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(s) });
        return .{ .array = out };
    }
    const limit: usize = if (args.len >= 2 and args[1] != .undefined) blk: {
        const n = try vm.toNumber(args[1]);
        if (std.math.isNan(n) or n < 0) break :blk 0;
        break :blk value.saturatingInt(usize, n);
    } else std.math.maxInt(usize);

    if (limit == 0) return .{ .array = out };

    if (args[0] == .regexp) {
        const re = args[0].regexp;
        var search_pos: usize = 0;
        var last_end: usize = 0;
        while (search_pos <= s.len and out.items.items.len < limit) {
            const maybe_m = try vm.execRegExp(re, s, search_pos);
            const m = maybe_m orelse break;

            if (m.start == m.end and m.end == last_end) {
                if (search_pos >= s.len) break;
                search_pos += 1;
                continue;
            }

            try out.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(s[last_end..m.start]) });
            if (out.items.items.len >= limit) return .{ .array = out };

            var g: usize = 1;
            while (g < m.capture_count and out.items.items.len < limit) : (g += 1) {
                const sp = m.captures[g];
                if (sp.isMatched()) {
                    try out.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(s[sp.start..sp.end]) });
                } else {
                    try out.items.append(vm.heap.alloc(), .undefined);
                }
            }

            last_end = m.end;
            if (m.start == m.end) {
                if (m.end >= s.len) break;
                search_pos = m.end + 1;
            } else {
                search_pos = m.end;
            }
        }
        if (out.items.items.len < limit) {
            try out.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(s[last_end..]) });
        }
        return .{ .array = out };
    }

    const sep = (try vm.valueToString(args[0])).bytes;
    if (sep.len == 0) {
        try vm.chargeElements(copy_cost * @min(s.len, limit));
        for (0..@min(s.len, limit)) |i| {
            try out.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(s[i .. i + 1]) });
        }
        return .{ .array = out };
    }

    var start: usize = 0;
    while (out.items.items.len < limit) {
        const end = try common.indexOf(vm, s, start, sep);
        try vm.chargeElements(copy_cost);
        try out.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(s[start .. end orelse s.len]) });
        start = (end orelse break) + sep.len;
    }
    return .{ .array = out };
}

fn stringTrim(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try requireString(vm, this_val);
    const t = std.mem.trim(u8, s, " \t\n\r\x0c\x0b");
    try vm.chargeText(s.len - t.len);
    return .{ .string = try vm.heap.newString(t) };
}

fn stringTrimStart(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try requireString(vm, this_val);
    const t = std.mem.trimStart(u8, s, " \t\n\r\x0c\x0b");
    try vm.chargeText(s.len - t.len);
    return .{ .string = try vm.heap.newString(t) };
}

fn stringTrimEnd(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try requireString(vm, this_val);
    const t = std.mem.trimEnd(u8, s, " \t\n\r\x0c\x0b");
    try vm.chargeText(s.len - t.len);
    return .{ .string = try vm.heap.newString(t) };
}

/// Append to a string being built, which cannot outgrow the largest one there can be.
pub fn appendText(vm: *Vm, buf: *std.ArrayListUnmanaged(u8), text: []const u8) vm_mod.Error!void {
    if (buf.items.len + text.len > vm.heap.limits.max_string_bytes) return error.StringLimitExceeded;
    try vm.chargeBytes(text.len);
    try buf.appendSlice(vm.backing, text);
}

fn stringStartsWith(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try requireString(vm, this_val);
    if (args.len == 0) return .{ .bool_val = false };
    const prefix = (try vm.valueToString(args[0])).bytes;
    const pos = try common.relative(vm, common.arg(args, 1), s.len, 0);
    try vm.chargeBytes(prefix.len);
    return .{ .bool_val = std.mem.startsWith(u8, s[pos..], prefix) };
}

fn stringEndsWith(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try requireString(vm, this_val);
    if (args.len == 0) return .{ .bool_val = false };
    const suffix = (try vm.valueToString(args[0])).bytes;
    const end = try common.relative(vm, common.arg(args, 1), s.len, s.len);
    try vm.chargeBytes(suffix.len);
    return .{ .bool_val = std.mem.endsWith(u8, s[0..end], suffix) };
}

fn stringIncludes(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try requireString(vm, this_val);
    if (args.len == 0) return .{ .bool_val = false };
    const needle = (try vm.valueToString(args[0])).bytes;
    const pos = try common.relative(vm, common.arg(args, 1), s.len, 0);
    return .{ .bool_val = try common.indexOf(vm, s, pos, needle) != null };
}

fn stringIndexOf(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try requireString(vm, this_val);
    if (args.len == 0) return .{ .number = -1.0 };
    const needle = (try vm.valueToString(args[0])).bytes;
    const pos = try common.relative(vm, common.arg(args, 1), s.len, 0);
    return if (try common.indexOf(vm, s, pos, needle)) |i| common.number(i) else .{ .number = -1.0 };
}

fn stringToLowerCase(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try requireString(vm, this_val);
    const buf = try vm.backing.alloc(u8, s.len);
    defer vm.backing.free(buf);
    for (s, 0..) |c, i| buf[i] = std.ascii.toLower(c);
    return .{ .string = try vm.heap.newString(buf) };
}

fn stringToUpperCase(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try requireString(vm, this_val);
    const buf = try vm.backing.alloc(u8, s.len);
    defer vm.backing.free(buf);
    for (s, 0..) |c, i| buf[i] = std.ascii.toUpper(c);
    return .{ .string = try vm.heap.newString(buf) };
}

fn stringCharAt(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try requireString(vm, this_val);
    const n = if (args.len > 0) try vm.toNumber(args[0]) else 0.0;
    if (std.math.isNan(n) or n < 0) return .{ .string = try vm.heap.newString("") };
    const idx = value.saturatingInt(usize, n);
    if (idx >= s.len) return .{ .string = try vm.heap.newString("") };
    return .{ .string = try vm.heap.newString(s[idx .. idx + 1]) };
}

fn stringAt(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try requireString(vm, this_val);
    const idx_val = if (args.len > 0) args[0] else Value{ .number = 0.0 };
    const idx = try common.elementIndex(vm, idx_val, s.len) orelse return .undefined;
    return .{ .string = try vm.heap.newString(s[idx .. idx + 1]) };
}

fn stringPadImpl(vm: *Vm, s: []const u8, args: []const Value, pad_start: bool) vm_mod.Error!Value {
    if (args.len == 0) return .{ .string = try vm.heap.newString(s) };
    const n = try vm.toNumber(args[0]);
    if (std.math.isNan(n) or n <= @as(f64, @floatFromInt(s.len))) {
        return .{ .string = try vm.heap.newString(s) };
    }
    if (std.math.isInf(n)) return error.StringLimitExceeded;
    const target_len = value.saturatingInt(usize, n);
    if (vm.heap.string_bytes +| target_len > vm.heap.limits.max_string_bytes) {
        return error.StringLimitExceeded;
    }

    const pad_str: []const u8 = if (args.len >= 2 and args[1] != .undefined)
        (try vm.valueToString(args[1])).bytes
    else
        " ";
    if (pad_str.len == 0) return .{ .string = try vm.heap.newString(s) };

    const pad_needed = target_len - s.len;
    const buf = try vm.backing.alloc(u8, target_len);
    defer vm.backing.free(buf);

    if (pad_start) {
        var i: usize = 0;
        while (i < pad_needed) : (i += 1) {
            buf[i] = pad_str[i % pad_str.len];
        }
        @memcpy(buf[pad_needed..], s);
    } else {
        @memcpy(buf[0..s.len], s);
        var i: usize = 0;
        while (i < pad_needed) : (i += 1) {
            buf[s.len + i] = pad_str[i % pad_str.len];
        }
    }
    return .{ .string = try vm.heap.newString(buf) };
}

fn stringPadStart(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try requireString(vm, this_val);
    return try stringPadImpl(vm, s, args, true);
}

fn stringPadEnd(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try requireString(vm, this_val);
    return try stringPadImpl(vm, s, args, false);
}

fn stringRepeat(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try requireString(vm, this_val);
    const n = if (args.len > 0) try vm.toNumber(args[0]) else 0.0;
    if (std.math.isNan(n) or n == 0.0) return .{ .string = try vm.heap.newString("") };
    if (n < 0 or std.math.isInf(n)) return vm.throwJsError("RangeError", "Invalid count value for String.prototype.repeat");
    const count = value.saturatingInt(usize, n);
    if (count == 0 or s.len == 0) return .{ .string = try vm.heap.newString("") };
    const total = std.math.mul(usize, s.len, count) catch return error.StringLimitExceeded;
    if (vm.heap.string_bytes +| total > vm.heap.limits.max_string_bytes) return error.StringLimitExceeded;

    const buf = try vm.backing.alloc(u8, total);
    defer vm.backing.free(buf);
    var offset: usize = 0;
    for (0..count) |_| {
        @memcpy(buf[offset .. offset + s.len], s);
        offset += s.len;
    }
    return .{ .string = try vm.heap.newString(buf) };
}
