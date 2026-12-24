const std = @import("std");
const common = @import("common.zig");
const regexp = @import("../regexp.zig");
const regexp_builtins = @import("regexp.zig");
const string = @import("string.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Value = value.Value;
const Vm = vm_mod.Vm;
const copy_cost = common.copy_cost;
const vmFromOpaque = common.vmFromOpaque;

fn appendExpandedReplacement(
    vm: *Vm,
    buf: *std.ArrayListUnmanaged(u8),
    input: []const u8,
    m: regexp.Match,
    repl: []const u8,
) vm_mod.Error!void {
    try vm.chargeText(repl.len);
    var i: usize = 0;
    while (i < repl.len) {
        if (repl[i] == '$' and i + 1 < repl.len) {
            const next = repl[i + 1];
            switch (next) {
                '$' => {
                    try string.appendText(vm, buf, "$");
                    i += 2;
                    continue;
                },
                '&' => {
                    try string.appendText(vm, buf, input[m.start..m.end]);
                    i += 2;
                    continue;
                },
                '`' => {
                    try string.appendText(vm, buf, input[0..m.start]);
                    i += 2;
                    continue;
                },
                '\'' => {
                    try string.appendText(vm, buf, input[m.end..]);
                    i += 2;
                    continue;
                },
                '1'...'9' => {
                    var idx: usize = next - '0';
                    var adv: usize = 2;
                    if (i + 2 < repl.len and repl[i + 2] >= '0' and repl[i + 2] <= '9') {
                        const two = idx * 10 + (repl[i + 2] - '0');
                        if (two < m.capture_count) {
                            idx = two;
                            adv = 3;
                        }
                    }
                    if (idx < m.capture_count) {
                        const sp = m.captures[idx];
                        if (sp.isMatched()) {
                            try string.appendText(vm, buf, input[sp.start..sp.end]);
                        }
                        i += adv;
                        continue;
                    }
                },
                else => {},
            }
        }
        try string.appendText(vm, buf, repl[i..][0..1]);
        i += 1;
    }
}

pub fn stringReplace(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try string.requireString(vm, this_val);
    if (args.len == 0) return .{ .string = try vm.heap.newString(s) };

    const repl_arg = if (args.len >= 2) args[1] else Value.undefined;
    const is_fn = repl_arg == .function or repl_arg == .native_fn;

    if (args[0] == .regexp) {
        const re = args[0].regexp;
        const global = re.compiled.flags.global;
        if (global) re.last_index = 0;

        const repl_str = if (!is_fn) (try vm.valueToString(repl_arg)).bytes else "";

        var buf: std.ArrayListUnmanaged(u8) = .empty;
        defer buf.deinit(vm.backing);

        var search_pos: usize = 0;
        var last_end: usize = 0;
        var matched_any = false;

        while (search_pos <= s.len) {
            const maybe_m = try vm.execRegExp(re, s, search_pos);
            const m = maybe_m orelse break;
            matched_any = true;

            try string.appendText(vm, &buf, s[last_end..m.start]);
            if (is_fn) {
                var cb_args: std.ArrayListUnmanaged(Value) = .empty;
                defer cb_args.deinit(vm.backing);
                try cb_args.append(vm.backing, .{ .string = try vm.heap.newString(s[m.start..m.end]) });
                var g: usize = 1;
                while (g < m.capture_count) : (g += 1) {
                    const sp = m.captures[g];
                    if (sp.isMatched()) {
                        try cb_args.append(vm.backing, .{ .string = try vm.heap.newString(s[sp.start..sp.end]) });
                    } else {
                        try cb_args.append(vm.backing, .undefined);
                    }
                }
                try cb_args.append(vm.backing, .{ .number = @floatFromInt(m.start) });
                try cb_args.append(vm.backing, .{ .string = try vm.heap.newString(s) });
                const cb_res = try vm.callValue(repl_arg, .undefined, cb_args.items);
                const cb_str = try vm.valueToString(cb_res);
                try string.appendText(vm, &buf, cb_str.bytes);
            } else {
                try appendExpandedReplacement(vm, &buf, s, m, repl_str);
            }

            last_end = m.end;
            if (!global) break;
            if (m.start == m.end) {
                if (m.end >= s.len) break;
                search_pos = m.end + 1;
            } else {
                search_pos = m.end;
            }
        }

        if (!matched_any) return .{ .string = try vm.heap.newString(s) };
        try string.appendText(vm, &buf, s[last_end..]);
        return .{ .string = try vm.heap.newString(buf.items) };
    }

    const needle = (try vm.valueToString(args[0])).bytes;
    const repl = if (!is_fn) (try vm.valueToString(repl_arg)).bytes else "";

    if (try common.indexOf(vm, s, 0, needle)) |idx| {
        var buf: std.ArrayListUnmanaged(u8) = .empty;
        defer buf.deinit(vm.backing);
        try string.appendText(vm, &buf, s[0..idx]);
        if (is_fn) {
            const cb_args = [_]Value{
                .{ .string = try vm.heap.newString(needle) },
                .{ .number = @floatFromInt(idx) },
                .{ .string = try vm.heap.newString(s) },
            };
            const cb_res = try vm.callValue(repl_arg, .undefined, &cb_args);
            const cb_str = try vm.valueToString(cb_res);
            try string.appendText(vm, &buf, cb_str.bytes);
        } else {
            try string.appendText(vm, &buf, repl);
        }
        try string.appendText(vm, &buf, s[idx + needle.len ..]);
        return .{ .string = try vm.heap.newString(buf.items) };
    }
    return .{ .string = try vm.heap.newString(s) };
}

pub fn stringReplaceAll(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try string.requireString(vm, this_val);
    if (args.len == 0) return .{ .string = try vm.heap.newString(s) };

    if (args[0] == .regexp) {
        if (!args[0].regexp.compiled.flags.global) {
            return vm.throwJsError("TypeError", "String.prototype.replaceAll called with a non-global RegExp");
        }
        return try stringReplace(vm_ptr, null, this_val, args);
    }

    const repl_arg = if (args.len >= 2) args[1] else Value.undefined;
    const is_fn = repl_arg == .function or repl_arg == .native_fn;
    const needle = (try vm.valueToString(args[0])).bytes;
    const repl = if (!is_fn) (try vm.valueToString(repl_arg)).bytes else "";

    var buf: std.ArrayListUnmanaged(u8) = .empty;
    defer buf.deinit(vm.backing);

    if (needle.len == 0) {
        try vm.chargeElements(copy_cost * s.len);
        var pos: usize = 0;
        while (pos <= s.len) : (pos += 1) {
            if (is_fn) {
                const cb_args = [_]Value{
                    .{ .string = try vm.heap.newString("") },
                    .{ .number = @floatFromInt(pos) },
                    .{ .string = try vm.heap.newString(s) },
                };
                const cb_res = try vm.callValue(repl_arg, .undefined, &cb_args);
                const cb_str = try vm.valueToString(cb_res);
                try string.appendText(vm, &buf, cb_str.bytes);
            } else {
                try string.appendText(vm, &buf, repl);
            }
            if (pos < s.len) try string.appendText(vm, &buf, s[pos..][0..1]);
        }
        return .{ .string = try vm.heap.newString(buf.items) };
    }

    var pos: usize = 0;
    while (pos <= s.len) {
        if (try common.indexOf(vm, s, pos, needle)) |idx| {
            try string.appendText(vm, &buf, s[pos..idx]);
            if (is_fn) {
                const cb_args = [_]Value{
                    .{ .string = try vm.heap.newString(needle) },
                    .{ .number = @floatFromInt(idx) },
                    .{ .string = try vm.heap.newString(s) },
                };
                const cb_res = try vm.callValue(repl_arg, .undefined, &cb_args);
                const cb_str = try vm.valueToString(cb_res);
                try string.appendText(vm, &buf, cb_str.bytes);
            } else {
                try string.appendText(vm, &buf, repl);
            }
            pos = idx + needle.len;
        } else {
            try string.appendText(vm, &buf, s[pos..]);
            break;
        }
    }
    return .{ .string = try vm.heap.newString(buf.items) };
}

pub fn stringMatch(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try string.requireString(vm, this_val);
    const re: *value.JsRegExp = if (args.len > 0 and args[0] == .regexp)
        args[0].regexp
    else blk: {
        const pat = if (args.len == 0 or args[0] == .undefined) "" else (try vm.valueToString(args[0])).bytes;
        break :blk try vm.newRegExp(pat, "");
    };

    if (!re.compiled.flags.global) {
        const maybe_m = try vm.execRegExp(re, s, 0);
        const m = maybe_m orelse return .null_val;
        return try regexp_builtins.buildMatchArray(vm, s, m);
    }

    re.last_index = 0;
    const out = try vm.heap.newArray();
    var search_pos: usize = 0;
    while (search_pos <= s.len) {
        const maybe_m = try vm.execRegExp(re, s, search_pos);
        const m = maybe_m orelse break;
        try out.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(s[m.start..m.end]) });
        if (m.start == m.end) {
            if (m.end >= s.len) break;
            search_pos = m.end + 1;
        } else {
            search_pos = m.end;
        }
    }
    if (out.items.items.len == 0) return .null_val;
    return .{ .array = out };
}

pub fn stringSearch(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try string.requireString(vm, this_val);
    const re: *value.JsRegExp = if (args.len > 0 and args[0] == .regexp)
        args[0].regexp
    else blk: {
        const pat = if (args.len == 0 or args[0] == .undefined) "" else (try vm.valueToString(args[0])).bytes;
        break :blk try vm.newRegExp(pat, "");
    };
    const maybe_m = try vm.execRegExp(re, s, 0);
    if (maybe_m) |m| return .{ .number = @floatFromInt(m.start) };
    return .{ .number = -1.0 };
}

fn matchAllNext(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .object) return vm.throwJsError("TypeError", "Invalid matchAll iterator");
    const state = this_val.object;
    const done_val = if (try vm.findOwn(state, "__done")) |p| p.val else Value{ .bool_val = true };
    if (done_val.isTruthy()) {
        const res = try vm.heap.newObject(vm.object_proto);
        try res.set(vm.heap.alloc(), "value", .undefined);
        try res.set(vm.heap.alloc(), "done", .{ .bool_val = true });
        return .{ .object = res };
    }
    const str_val = if (try vm.findOwn(state, "__str")) |p| p.val else return vm.throwJsError("TypeError", "Invalid matchAll iterator");
    const re_val = if (try vm.findOwn(state, "__re")) |p| p.val else return vm.throwJsError("TypeError", "Invalid matchAll iterator");
    // The state is ordinary properties, which script can overwrite.
    if (str_val != .string or re_val != .regexp) return vm.throwJsError("TypeError", "Invalid matchAll iterator");
    const s = str_val.string.bytes;
    const re = re_val.regexp;

    const start_pos = re.last_index;
    if (start_pos > s.len) {
        try vm.storeProp(state, "__done", .{ .bool_val = true });
        const res = try vm.heap.newObject(vm.object_proto);
        try res.set(vm.heap.alloc(), "value", .undefined);
        try res.set(vm.heap.alloc(), "done", .{ .bool_val = true });
        return .{ .object = res };
    }
    const maybe_m = try vm.execRegExp(re, s, start_pos);
    const m = maybe_m orelse {
        try vm.storeProp(state, "__done", .{ .bool_val = true });
        const res = try vm.heap.newObject(vm.object_proto);
        try res.set(vm.heap.alloc(), "value", .undefined);
        try res.set(vm.heap.alloc(), "done", .{ .bool_val = true });
        return .{ .object = res };
    };
    if (m.start == m.end) {
        if (m.end >= s.len) {
            re.last_index = s.len + 1;
        } else if (re.compiled.flags.unicode) {
            const seq = std.unicode.utf8ByteSequenceLength(s[m.end]) catch 1;
            const step = if (m.end + seq <= s.len) seq else 1;
            re.last_index = m.end + step;
        } else {
            re.last_index = m.end + 1;
        }
    } else {
        re.last_index = m.end;
    }
    const match_arr = try regexp_builtins.buildMatchArray(vm, s, m);
    const res = try vm.heap.newObject(vm.object_proto);
    try res.set(vm.heap.alloc(), "value", match_arr);
    try res.set(vm.heap.alloc(), "done", .{ .bool_val = false });
    return .{ .object = res };
}

fn matchAllReturnThis(_: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    return this_val;
}

pub fn stringMatchAll(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try string.requireString(vm, this_val);
    var cloned: *value.JsRegExp = undefined;
    if (args.len > 0 and args[0] == .regexp) {
        const orig = args[0].regexp;
        if (!orig.compiled.flags.global) {
            return vm.throwJsError("TypeError", "String.prototype.matchAll called with a non-global RegExp");
        }
        cloned = try vm.newRegExp(orig.source, orig.flags_str);
        cloned.last_index = orig.last_index;
    } else {
        const pat = if (args.len == 0 or args[0] == .undefined) "" else (try vm.valueToString(args[0])).bytes;
        cloned = try vm.newRegExp(pat, "g");
    }
    const iter = try vm.heap.newObject(vm.object_proto);
    try iter.set(vm.heap.alloc(), "__str", .{ .string = try vm.heap.newString(s) });
    try iter.set(vm.heap.alloc(), "__re", .{ .regexp = cloned });
    try iter.set(vm.heap.alloc(), "__done", .{ .bool_val = false });
    const next_fn = try vm.heap.newBuiltin("next", matchAllNext, null, 0);
    try iter.set(vm.heap.alloc(), "next", .{ .native_fn = next_fn });
    const self_iter = try vm.heap.newBuiltin("[Symbol.iterator]", matchAllReturnThis, null, 0);
    try iter.setSymbol(vm.heap.alloc(), vm.sym_iterator, .{ .native_fn = self_iter });
    return .{ .object = iter };
}
