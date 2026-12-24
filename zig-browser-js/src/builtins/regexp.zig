const common = @import("common.zig");
const install_fn = @import("install.zig");
const regexp = @import("../regexp.zig");
const value = @import("../value.zig");
const vm_mod = @import("../vm.zig");

const Value = value.Value;
const Vm = vm_mod.Vm;
const vmFromOpaque = common.vmFromOpaque;

pub fn install(vm: *Vm) vm_mod.Error!void {
    // RegExp
    try install_fn.method(vm, vm.regexp_proto, "test", 1, regExpTest);
    try install_fn.method(vm, vm.regexp_proto, "exec", 1, regExpExec);
    try install_fn.method(vm, vm.regexp_proto, "toString", 0, regExpToString);
    try install_fn.species(vm, try install_fn.constructor(vm, "RegExp", 2, regExpCtor, vm.regexp_proto));
}

pub fn buildMatchArray(vm: *Vm, input: []const u8, m: regexp.Match) vm_mod.Error!Value {
    const arr = try vm.heap.newArray();
    var i: usize = 0;
    while (i < m.capture_count) : (i += 1) {
        const sp = m.captures[i];
        if (sp.isMatched()) {
            try arr.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(input[sp.start..sp.end]) });
        } else {
            try arr.items.append(vm.heap.alloc(), .undefined);
        }
    }
    const props = try vm.heap.newObject(vm.object_proto);
    try props.set(vm.heap.alloc(), "index", common.number(value.string.unitCount(input[0..m.start])));
    try props.set(vm.heap.alloc(), "input", .{ .string = try vm.heap.newString(input) });
    arr.props = props;
    return .{ .array = arr };
}

fn regExpCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    var pattern: []const u8 = "";
    var flags_str: []const u8 = "";

    if (args.len > 0 and args[0] == .regexp) {
        const src_re = args[0].regexp;
        pattern = src_re.source;
        if (args.len > 1 and args[1] != .undefined) {
            flags_str = (try vm.valueToString(args[1])).bytes;
        } else {
            flags_str = src_re.flags_str;
        }
    } else {
        if (args.len > 0 and args[0] != .undefined) {
            pattern = (try vm.valueToString(args[0])).bytes;
        }
        if (args.len > 1 and args[1] != .undefined) {
            flags_str = (try vm.valueToString(args[1])).bytes;
        }
    }

    const re_obj = try vm.newRegExp(pattern, flags_str);
    return .{ .regexp = re_obj };
}

fn regExpExec(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .regexp) return vm.throwJsError("TypeError", "RegExp.prototype.exec called on non-RegExp");
    const re = this_val.regexp;
    const input = if (args.len > 0) (try vm.valueToString(args[0])).bytes else "undefined";

    const global = re.compiled.flags.global;
    const start_pos: usize = if (global) re.last_index else 0;
    if (start_pos > input.len) {
        if (global) re.last_index = 0;
        return .null_val;
    }

    const maybe_m = try vm.execRegExp(re, input, start_pos);
    const m = maybe_m orelse {
        if (global) re.last_index = 0;
        return .null_val;
    };

    if (global) {
        re.last_index = m.end;
    }
    return try buildMatchArray(vm, input, m);
}

fn regExpTest(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const res = try regExpExec(vm_ptr, null, this_val, args);
    return .{ .bool_val = res != .null_val };
}

fn regExpToString(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .regexp) return vm.throwJsError("TypeError", "Expected RegExp receiver");
    const text = try this_val.formatAlloc(vm.backing);
    defer vm.backing.free(text);
    return .{ .string = try vm.heap.newString(text) };
}
