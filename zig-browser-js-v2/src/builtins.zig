//! Built-in ES2020+ standard library objects, prototypes, and global functions.

const std = @import("std");
const value = @import("value.zig");
const vm_mod = @import("vm.zig");
const regexp = @import("regexp.zig");

const Value = value.Value;
const Vm = vm_mod.Vm;

fn vmFromOpaque(ptr: *anyopaque) *Vm {
    return @ptrCast(@alignCast(ptr));
}

fn addNative(vm: *Vm, obj: *value.JsObject, name: []const u8, func: value.NativeFnPtr) vm_mod.Error!void {
    const nf = try vm.heap.newNativeFn(name, func, null);
    try obj.set(vm.heap.alloc(), name, .{ .native_fn = nf });
}

fn addFnStatic(vm: *Vm, nf: *value.JsNativeFn, name: []const u8, func: value.NativeFnPtr) vm_mod.Error!void {
    if (nf.props == null) nf.props = try vm.heap.newObject(vm.object_proto);
    const child = try vm.heap.newNativeFn(name, func, null);
    try nf.props.?.set(vm.heap.alloc(), name, .{ .native_fn = child });
}

fn addFnStaticVal(vm: *Vm, nf: *value.JsNativeFn, name: []const u8, val: Value) vm_mod.Error!void {
    if (nf.props == null) nf.props = try vm.heap.newObject(vm.object_proto);
    try nf.props.?.set(vm.heap.alloc(), name, val);
}

pub fn install(vm: *Vm) vm_mod.Error!void {
    // Global constants & helpers
    try vm.setGlobal("undefined", .undefined);
    try vm.setGlobal("NaN", .{ .number = std.math.nan(f64) });
    try vm.setGlobal("Infinity", .{ .number = std.math.inf(f64) });
    try vm.defineHostFn("parseInt", null, globalParseInt);
    try vm.defineHostFn("parseFloat", null, globalParseFloat);
    try vm.defineHostFn("isNaN", null, globalIsNaN);
    try vm.defineHostFn("isFinite", null, globalIsFinite);
    try vm.defineHostFn("Boolean", null, globalBoolean);

    // Object.prototype
    try addNative(vm, vm.object_proto, "hasOwnProperty", objectHasOwnProperty);
    try addNative(vm, vm.object_proto, "toString", objectToString);

    // Object constructor + statics
    const object_ctor = try vm.heap.newNativeFn("Object", objectCtor, null);
    try addFnStaticVal(vm, object_ctor, "prototype", .{ .object = vm.object_proto });
    try addFnStatic(vm, object_ctor, "keys", objectKeys);
    try addFnStatic(vm, object_ctor, "values", objectValues);
    try addFnStatic(vm, object_ctor, "entries", objectEntries);
    try addFnStatic(vm, object_ctor, "assign", objectAssign);
    try addFnStatic(vm, object_ctor, "create", objectCreate);
    try vm.setGlobal("Object", .{ .native_fn = object_ctor });

    // Array.prototype (18 methods)
    try addNative(vm, vm.array_proto, "map", arrayMap);
    try addNative(vm, vm.array_proto, "filter", arrayFilter);
    try addNative(vm, vm.array_proto, "reduce", arrayReduce);
    try addNative(vm, vm.array_proto, "forEach", arrayForEach);
    try addNative(vm, vm.array_proto, "find", arrayFind);
    try addNative(vm, vm.array_proto, "some", arraySome);
    try addNative(vm, vm.array_proto, "every", arrayEvery);
    try addNative(vm, vm.array_proto, "slice", arraySlice);
    try addNative(vm, vm.array_proto, "splice", arraySplice);
    try addNative(vm, vm.array_proto, "push", arrayPush);
    try addNative(vm, vm.array_proto, "pop", arrayPop);
    try addNative(vm, vm.array_proto, "shift", arrayShift);
    try addNative(vm, vm.array_proto, "unshift", arrayUnshift);
    try addNative(vm, vm.array_proto, "join", arrayJoin);
    try addNative(vm, vm.array_proto, "includes", arrayIncludes);
    try addNative(vm, vm.array_proto, "indexOf", arrayIndexOf);
    try addNative(vm, vm.array_proto, "concat", arrayConcat);
    try addNative(vm, vm.array_proto, "sort", arraySort);

    // Array constructor + statics
    const array_ctor = try vm.heap.newNativeFn("Array", arrayCtor, null);
    try addFnStaticVal(vm, array_ctor, "prototype", .{ .object = vm.array_proto });
    try addFnStatic(vm, array_ctor, "isArray", arrayIsArray);
    try addFnStatic(vm, array_ctor, "from", arrayFrom);
    try addFnStatic(vm, array_ctor, "of", arrayOf);
    try vm.setGlobal("Array", .{ .native_fn = array_ctor });

    // String.prototype (11 methods)
    try addNative(vm, vm.string_proto, "slice", stringSlice);
    try addNative(vm, vm.string_proto, "split", stringSplit);
    try addNative(vm, vm.string_proto, "trim", stringTrim);
    try addNative(vm, vm.string_proto, "replace", stringReplace);
    try addNative(vm, vm.string_proto, "match", stringMatch);
    try addNative(vm, vm.string_proto, "startsWith", stringStartsWith);
    try addNative(vm, vm.string_proto, "endsWith", stringEndsWith);
    try addNative(vm, vm.string_proto, "includes", stringIncludes);
    try addNative(vm, vm.string_proto, "indexOf", stringIndexOf);
    try addNative(vm, vm.string_proto, "toLowerCase", stringToLowerCase);
    try addNative(vm, vm.string_proto, "toUpperCase", stringToUpperCase);
    try addNative(vm, vm.string_proto, "charAt", stringCharAt);

    // String constructor + statics
    const string_ctor = try vm.heap.newNativeFn("String", stringCtor, null);
    try addFnStaticVal(vm, string_ctor, "prototype", .{ .object = vm.string_proto });
    try addFnStatic(vm, string_ctor, "fromCharCode", stringFromCharCode);
    try vm.setGlobal("String", .{ .native_fn = string_ctor });

    // Number constructor + statics
    const number_ctor = try vm.heap.newNativeFn("Number", numberCtor, null);
    try addFnStatic(vm, number_ctor, "isNaN", numberIsNaN);
    try addFnStatic(vm, number_ctor, "isFinite", numberIsFinite);
    try addFnStatic(vm, number_ctor, "isInteger", numberIsInteger);
    try addFnStatic(vm, number_ctor, "parseInt", globalParseInt);
    try addFnStatic(vm, number_ctor, "parseFloat", globalParseFloat);
    try addFnStaticVal(vm, number_ctor, "MAX_SAFE_INTEGER", .{ .number = 9007199254740991.0 });
    try addFnStaticVal(vm, number_ctor, "MIN_SAFE_INTEGER", .{ .number = -9007199254740991.0 });
    try addFnStaticVal(vm, number_ctor, "NaN", .{ .number = std.math.nan(f64) });
    try addFnStaticVal(vm, number_ctor, "POSITIVE_INFINITY", .{ .number = std.math.inf(f64) });
    try addFnStaticVal(vm, number_ctor, "NEGATIVE_INFINITY", .{ .number = -std.math.inf(f64) });
    try vm.setGlobal("Number", .{ .native_fn = number_ctor });

    // Math object
    const math_obj = try vm.heap.newObject(vm.object_proto);
    try math_obj.set(vm.heap.alloc(), "PI", .{ .number = std.math.pi });
    try math_obj.set(vm.heap.alloc(), "E", .{ .number = std.math.e });
    try math_obj.set(vm.heap.alloc(), "LN2", .{ .number = std.math.ln2 });
    try math_obj.set(vm.heap.alloc(), "SQRT2", .{ .number = std.math.sqrt2 });
    try addNative(vm, math_obj, "abs", mathAbs);
    try addNative(vm, math_obj, "floor", mathFloor);
    try addNative(vm, math_obj, "ceil", mathCeil);
    try addNative(vm, math_obj, "round", mathRound);
    try addNative(vm, math_obj, "trunc", mathTrunc);
    try addNative(vm, math_obj, "min", mathMin);
    try addNative(vm, math_obj, "max", mathMax);
    try addNative(vm, math_obj, "pow", mathPow);
    try addNative(vm, math_obj, "sqrt", mathSqrt);
    try addNative(vm, math_obj, "sin", mathSin);
    try addNative(vm, math_obj, "cos", mathCos);
    try addNative(vm, math_obj, "tan", mathTan);
    try addNative(vm, math_obj, "log", mathLog);
    try addNative(vm, math_obj, "exp", mathExp);
    try addNative(vm, math_obj, "sign", mathSign);
    try vm.setGlobal("Math", .{ .object = math_obj });

    // JSON object
    const json_obj = try vm.heap.newObject(vm.object_proto);
    try addNative(vm, json_obj, "parse", jsonParse);
    try addNative(vm, json_obj, "stringify", jsonStringify);
    try vm.setGlobal("JSON", .{ .object = json_obj });

    // Map
    try addNative(vm, vm.map_proto, "get", mapGet);
    try addNative(vm, vm.map_proto, "set", mapSet);
    try addNative(vm, vm.map_proto, "has", mapHas);
    try addNative(vm, vm.map_proto, "delete", mapDelete);
    try addNative(vm, vm.map_proto, "clear", mapClear);
    try addNative(vm, vm.map_proto, "forEach", mapForEach);
    try addNative(vm, vm.map_proto, "keys", mapKeys);
    try addNative(vm, vm.map_proto, "values", mapValues);
    try addNative(vm, vm.map_proto, "entries", mapEntries);
    const map_ctor = try vm.heap.newNativeFn("Map", mapCtor, null);
    try addFnStaticVal(vm, map_ctor, "prototype", .{ .object = vm.map_proto });
    try vm.setGlobal("Map", .{ .native_fn = map_ctor });

    // Set
    try addNative(vm, vm.set_proto, "add", setAdd);
    try addNative(vm, vm.set_proto, "has", setHas);
    try addNative(vm, vm.set_proto, "delete", setDelete);
    try addNative(vm, vm.set_proto, "clear", setClear);
    try addNative(vm, vm.set_proto, "forEach", setForEach);
    try addNative(vm, vm.set_proto, "values", setValues);
    const set_ctor = try vm.heap.newNativeFn("Set", setCtor, null);
    try addFnStaticVal(vm, set_ctor, "prototype", .{ .object = vm.set_proto });
    try vm.setGlobal("Set", .{ .native_fn = set_ctor });

    // Promise
    try addNative(vm, vm.promise_proto, "then", promiseThen);
    try addNative(vm, vm.promise_proto, "catch", promiseCatch);
    try addNative(vm, vm.promise_proto, "finally", promiseFinally);
    const promise_ctor = try vm.heap.newNativeFn("Promise", promiseCtor, null);
    try addFnStaticVal(vm, promise_ctor, "prototype", .{ .object = vm.promise_proto });
    try addFnStatic(vm, promise_ctor, "resolve", promiseResolve);
    try addFnStatic(vm, promise_ctor, "reject", promiseReject);
    try addFnStatic(vm, promise_ctor, "all", promiseAll);
    try vm.setGlobal("Promise", .{ .native_fn = promise_ctor });

    // RegExp
    try addNative(vm, vm.regexp_proto, "test", regExpTest);
    try addNative(vm, vm.regexp_proto, "exec", regExpExec);
    try addNative(vm, vm.regexp_proto, "toString", regExpToString);
    const regexp_ctor = try vm.heap.newNativeFn("RegExp", regExpCtor, null);
    try addFnStaticVal(vm, regexp_ctor, "prototype", .{ .object = vm.regexp_proto });
    try vm.setGlobal("RegExp", .{ .native_fn = regexp_ctor });

    // Error constructors
    try vm.defineHostFn("Error", null, errorCtor);
    try vm.defineHostFn("TypeError", null, typeErrorCtor);
    try vm.defineHostFn("RangeError", null, rangeErrorCtor);
    try vm.defineHostFn("ReferenceError", null, referenceErrorCtor);
    try vm.defineHostFn("SyntaxError", null, syntaxErrorCtor);

    // console
    const console_obj = try vm.heap.newObject(vm.object_proto);
    try addNative(vm, console_obj, "log", consoleLog);
    try addNative(vm, console_obj, "info", consoleLog);
    try addNative(vm, console_obj, "warn", consoleLog);
    try addNative(vm, console_obj, "error", consoleLog);
    try vm.setGlobal("console", .{ .object = console_obj });
}

// ---------------------------------------------------------------------------
// Globals
// ---------------------------------------------------------------------------

fn globalParseInt(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len == 0) return .{ .number = std.math.nan(f64) };
    const s = try vm.valueToString(args[0]);
    const trimmed = std.mem.trimStart(u8, s.bytes, " \t\n\r\x0c\x0b");
    if (trimmed.len == 0) return .{ .number = std.math.nan(f64) };

    var radix: u8 = 10;
    if (args.len >= 2 and !args[1].isNullish()) {
        const r = args[1].toInt32();
        if (r != 0) {
            if (r < 2 or r > 36) return .{ .number = std.math.nan(f64) };
            radix = @intCast(r);
        }
    }

    var slice = trimmed;
    var neg = false;
    if (slice[0] == '-') {
        neg = true;
        slice = slice[1..];
    } else if (slice[0] == '+') {
        slice = slice[1..];
    }

    if ((args.len < 2 or args[1].isNullish() or args[1].toInt32() == 0 or radix == 16) and
        slice.len >= 2 and slice[0] == '0' and (slice[1] == 'x' or slice[1] == 'X'))
    {
        radix = 16;
        slice = slice[2..];
    }

    var acc: f64 = 0.0;
    var digits: usize = 0;
    for (slice) |ch| {
        const d: u8 = if (ch >= '0' and ch <= '9')
            ch - '0'
        else if (ch >= 'a' and ch <= 'z')
            ch - 'a' + 10
        else if (ch >= 'A' and ch <= 'Z')
            ch - 'A' + 10
        else
            break;
        if (d >= radix) break;
        acc = acc * @as(f64, @floatFromInt(radix)) + @as(f64, @floatFromInt(d));
        digits += 1;
    }
    if (digits == 0) return .{ .number = std.math.nan(f64) };
    return .{ .number = if (neg) -acc else acc };
}

fn globalParseFloat(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len == 0) return .{ .number = std.math.nan(f64) };
    const s = try vm.valueToString(args[0]);
    const trimmed = std.mem.trimStart(u8, s.bytes, " \t\n\r\x0c\x0b");
    if (trimmed.len == 0) return .{ .number = std.math.nan(f64) };

    // Parse longest valid numeric prefix.
    var end: usize = 0;
    if (end < trimmed.len and (trimmed[end] == '+' or trimmed[end] == '-')) end += 1;
    var has_digit = false;
    while (end < trimmed.len and trimmed[end] >= '0' and trimmed[end] <= '9') : (end += 1) has_digit = true;
    if (end < trimmed.len and trimmed[end] == '.') {
        end += 1;
        while (end < trimmed.len and trimmed[end] >= '0' and trimmed[end] <= '9') : (end += 1) has_digit = true;
    }
    if (!has_digit) return .{ .number = std.math.nan(f64) };
    if (end < trimmed.len and (trimmed[end] == 'e' or trimmed[end] == 'E')) {
        const exp_start = end;
        end += 1;
        if (end < trimmed.len and (trimmed[end] == '+' or trimmed[end] == '-')) end += 1;
        var exp_digits: usize = 0;
        while (end < trimmed.len and trimmed[end] >= '0' and trimmed[end] <= '9') : (end += 1) exp_digits += 1;
        if (exp_digits == 0) end = exp_start;
    }
    const parsed = std.fmt.parseFloat(f64, trimmed[0..end]) catch std.math.nan(f64);
    return .{ .number = parsed };
}

fn globalIsNaN(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .{ .bool_val = true };
    return .{ .bool_val = std.math.isNan(args[0].toNumber()) };
}

fn globalIsFinite(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .{ .bool_val = false };
    const n = args[0].toNumber();
    return .{ .bool_val = !std.math.isNan(n) and !std.math.isInf(n) };
}

fn globalBoolean(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .{ .bool_val = false };
    return .{ .bool_val = args[0].isTruthy() };
}

// ---------------------------------------------------------------------------
// Object
// ---------------------------------------------------------------------------

fn objectCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len > 0 and args[0] == .object) return args[0];
    return .{ .object = try vm.heap.newObject(vm.object_proto) };
}

fn objectHasOwnProperty(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len == 0) return .{ .bool_val = false };
    const key = try vm.valueToString(args[0]);
    if (this_val == .object) {
        return .{ .bool_val = this_val.object.getOwn(key.bytes) != null };
    }
    return .{ .bool_val = false };
}

fn objectToString(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    return .{ .string = try vm.valueToString(this_val) };
}

fn objectKeys(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const out = try vm.heap.newArray();
    if (args.len == 0) return .{ .array = out };
    switch (args[0]) {
        .object => |o| {
            for (o.props.items) |p| {
                try out.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(p.key) });
            }
        },
        .array => |a| {
            for (0..a.items.items.len) |i| {
                const s = try std.fmt.allocPrint(vm.backing, "{d}", .{i});
                defer vm.backing.free(s);
                try out.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(s) });
            }
        },
        else => {},
    }
    return .{ .array = out };
}

fn objectValues(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const out = try vm.heap.newArray();
    if (args.len == 0) return .{ .array = out };
    switch (args[0]) {
        .object => |o| {
            for (o.props.items) |p| {
                try out.items.append(vm.heap.alloc(), p.val);
            }
        },
        .array => |a| {
            for (a.items.items) |it| {
                try out.items.append(vm.heap.alloc(), it);
            }
        },
        else => {},
    }
    return .{ .array = out };
}

fn objectEntries(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const out = try vm.heap.newArray();
    if (args.len == 0) return .{ .array = out };
    if (args[0] == .object) {
        for (args[0].object.props.items) |p| {
            const pair = try vm.heap.newArray();
            try pair.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(p.key) });
            try pair.items.append(vm.heap.alloc(), p.val);
            try out.items.append(vm.heap.alloc(), .{ .array = pair });
        }
    }
    return .{ .array = out };
}

fn objectAssign(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len == 0 or args[0] != .object) {
        return vm.throwJsError("TypeError", "Object.assign target must be an object");
    }
    const target = args[0].object;
    for (args[1..]) |src| {
        if (src == .object) {
            for (src.object.props.items) |p| {
                try target.set(vm.heap.alloc(), p.key, p.val);
            }
        }
    }
    return .{ .object = target };
}

fn objectCreate(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const proto: ?*value.JsObject = if (args.len > 0 and args[0] == .object)
        args[0].object
    else if (args.len > 0 and args[0] == .null_val)
        null
    else
        return vm.throwJsError("TypeError", "Object.create prototype must be an object or null");
    return .{ .object = try vm.heap.newObject(proto) };
}

// ---------------------------------------------------------------------------
// Array
// ---------------------------------------------------------------------------

fn arrayCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const arr = try vm.heap.newArray();
    if (args.len == 1 and args[0] == .number) {
        const n = args[0].number;
        if (n < 0 or @trunc(n) != n or std.math.isNan(n) or std.math.isInf(n)) {
            return vm.throwJsError("RangeError", "Invalid array length");
        }
        const len: usize = @intFromFloat(n);
        if (len > vm.limits.heap.max_heap_objects) return error.HeapLimitExceeded;
        for (0..len) |_| try arr.items.append(vm.heap.alloc(), .undefined);
        return .{ .array = arr };
    }
    for (args) |a| try arr.items.append(vm.heap.alloc(), a);
    return .{ .array = arr };
}

fn arrayIsArray(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    return .{ .bool_val = args.len > 0 and args[0] == .array };
}

fn arrayFrom(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const out = try vm.heap.newArray();
    if (args.len == 0) return .{ .array = out };
    switch (args[0]) {
        .array => |a| {
            for (a.items.items) |it| try out.items.append(vm.heap.alloc(), it);
        },
        .set => |s| {
            for (s.items.items) |it| try out.items.append(vm.heap.alloc(), it);
        },
        .string => |s| {
            for (0..s.bytes.len) |i| {
                const ch = try vm.heap.newString(s.bytes[i .. i + 1]);
                try out.items.append(vm.heap.alloc(), .{ .string = ch });
            }
        },
        else => {},
    }
    if (args.len >= 2 and (args[1] == .function or args[1] == .native_fn)) {
        for (out.items.items, 0..) |*it, i| {
            it.* = try vm.callValue(args[1], .undefined, &.{ it.*, .{ .number = @floatFromInt(i) } });
        }
    }
    return .{ .array = out };
}

fn arrayOf(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const out = try vm.heap.newArray();
    for (args) |a| try out.items.append(vm.heap.alloc(), a);
    return .{ .array = out };
}

fn requireArray(vm: *Vm, this_val: Value) vm_mod.Error!*value.JsArray {
    if (this_val != .array) return vm.throwJsError("TypeError", "Expected Array receiver");
    return this_val.array;
}

fn normalizeIndex(val: Value, len: usize) usize {
    const n = val.toNumber();
    if (std.math.isNan(n)) return 0;
    if (n < 0) {
        const offset: f64 = @as(f64, @floatFromInt(len)) + @trunc(n);
        if (offset <= 0) return 0;
        return @intFromFloat(offset);
    }
    const clamped: usize = if (n >= @as(f64, @floatFromInt(len))) len else @intFromFloat(@trunc(n));
    return clamped;
}

fn arrayMap(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const arr = try requireArray(vm, this_val);
    if (args.len == 0) return vm.throwJsError("TypeError", "Array.prototype.map requires a callback");
    const cb = args[0];
    const out = try vm.heap.newArray();
    const len = arr.items.items.len;
    for (0..len) |i| {
        const res = try vm.callValue(cb, .undefined, &.{
            arr.items.items[i],
            .{ .number = @floatFromInt(i) },
            this_val,
        });
        try out.items.append(vm.heap.alloc(), res);
    }
    return .{ .array = out };
}

fn arrayFilter(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const arr = try requireArray(vm, this_val);
    if (args.len == 0) return vm.throwJsError("TypeError", "Array.prototype.filter requires a callback");
    const cb = args[0];
    const out = try vm.heap.newArray();
    const len = arr.items.items.len;
    for (0..len) |i| {
        const item = arr.items.items[i];
        const keep = try vm.callValue(cb, .undefined, &.{
            item,
            .{ .number = @floatFromInt(i) },
            this_val,
        });
        if (keep.isTruthy()) try out.items.append(vm.heap.alloc(), item);
    }
    return .{ .array = out };
}

fn arrayReduce(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const arr = try requireArray(vm, this_val);
    if (args.len == 0) return vm.throwJsError("TypeError", "Array.prototype.reduce requires a callback");
    const cb = args[0];
    const items = arr.items.items;
    var acc: Value = undefined;
    var start: usize = 0;
    if (args.len >= 2) {
        acc = args[1];
    } else {
        if (items.len == 0) return vm.throwJsError("TypeError", "Reduce of empty array with no initial value");
        acc = items[0];
        start = 1;
    }
    var i = start;
    while (i < items.len) : (i += 1) {
        acc = try vm.callValue(cb, .undefined, &.{
            acc,
            items[i],
            .{ .number = @floatFromInt(i) },
            this_val,
        });
    }
    return acc;
}

fn arrayForEach(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const arr = try requireArray(vm, this_val);
    if (args.len == 0) return vm.throwJsError("TypeError", "Array.prototype.forEach requires a callback");
    const cb = args[0];
    const len = arr.items.items.len;
    for (0..len) |i| {
        _ = try vm.callValue(cb, .undefined, &.{
            arr.items.items[i],
            .{ .number = @floatFromInt(i) },
            this_val,
        });
    }
    return .undefined;
}

fn arrayFind(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const arr = try requireArray(vm, this_val);
    if (args.len == 0) return vm.throwJsError("TypeError", "Array.prototype.find requires a callback");
    const cb = args[0];
    for (arr.items.items, 0..) |item, i| {
        const res = try vm.callValue(cb, .undefined, &.{
            item,
            .{ .number = @floatFromInt(i) },
            this_val,
        });
        if (res.isTruthy()) return item;
    }
    return .undefined;
}

fn arraySome(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const arr = try requireArray(vm, this_val);
    if (args.len == 0) return vm.throwJsError("TypeError", "Array.prototype.some requires a callback");
    const cb = args[0];
    for (arr.items.items, 0..) |item, i| {
        const res = try vm.callValue(cb, .undefined, &.{
            item,
            .{ .number = @floatFromInt(i) },
            this_val,
        });
        if (res.isTruthy()) return .{ .bool_val = true };
    }
    return .{ .bool_val = false };
}

fn arrayEvery(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const arr = try requireArray(vm, this_val);
    if (args.len == 0) return vm.throwJsError("TypeError", "Array.prototype.every requires a callback");
    const cb = args[0];
    for (arr.items.items, 0..) |item, i| {
        const res = try vm.callValue(cb, .undefined, &.{
            item,
            .{ .number = @floatFromInt(i) },
            this_val,
        });
        if (!res.isTruthy()) return .{ .bool_val = false };
    }
    return .{ .bool_val = true };
}

fn arraySlice(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const arr = try requireArray(vm, this_val);
    const len = arr.items.items.len;
    const start = if (args.len > 0 and args[0] != .undefined) normalizeIndex(args[0], len) else 0;
    const end = if (args.len > 1 and args[1] != .undefined) normalizeIndex(args[1], len) else len;
    const out = try vm.heap.newArray();
    if (end > start) {
        for (arr.items.items[start..end]) |it| try out.items.append(vm.heap.alloc(), it);
    }
    return .{ .array = out };
}

fn arraySplice(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const arr = try requireArray(vm, this_val);
    const len = arr.items.items.len;
    const removed = try vm.heap.newArray();
    if (args.len == 0) return .{ .array = removed };

    const start = normalizeIndex(args[0], len);
    const max_del = len - start;
    const del_count: usize = if (args.len >= 2) blk: {
        const n = args[1].toNumber();
        if (std.math.isNan(n) or n <= 0) break :blk 0;
        if (n >= @as(f64, @floatFromInt(max_del))) break :blk max_del;
        break :blk @intFromFloat(@trunc(n));
    } else max_del;

    for (0..del_count) |_| {
        const item = arr.items.orderedRemove(start);
        try removed.items.append(vm.heap.alloc(), item);
    }
    if (args.len > 2) {
        for (args[2..], 0..) |ins, offset| {
            try arr.items.insert(vm.heap.alloc(), start + offset, ins);
        }
    }
    return .{ .array = removed };
}

fn arrayPush(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const arr = try requireArray(vm, this_val);
    for (args) |a| try arr.items.append(vm.heap.alloc(), a);
    return .{ .number = @floatFromInt(arr.items.items.len) };
}

fn arrayPop(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const arr = try requireArray(vm, this_val);
    if (arr.items.items.len == 0) return .undefined;
    return arr.items.pop().?;
}

fn arrayShift(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const arr = try requireArray(vm, this_val);
    if (arr.items.items.len == 0) return .undefined;
    return arr.items.orderedRemove(0);
}

fn arrayUnshift(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const arr = try requireArray(vm, this_val);
    for (args, 0..) |a, i| {
        try arr.items.insert(vm.heap.alloc(), i, a);
    }
    return .{ .number = @floatFromInt(arr.items.items.len) };
}

fn arrayJoin(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const arr = try requireArray(vm, this_val);
    const sep: []const u8 = if (args.len > 0 and args[0] != .undefined)
        (try vm.valueToString(args[0])).bytes
    else
        ",";

    var buf: std.ArrayListUnmanaged(u8) = .empty;
    defer buf.deinit(vm.backing);
    for (arr.items.items, 0..) |item, i| {
        if (i > 0) try buf.appendSlice(vm.backing, sep);
        if (!item.isNullish()) {
            const s = try vm.valueToString(item);
            try buf.appendSlice(vm.backing, s.bytes);
        }
    }
    return .{ .string = try vm.heap.newString(buf.items) };
}

fn arrayIncludes(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const arr = try requireArray(vm, this_val);
    const target = if (args.len > 0) args[0] else .undefined;
    const from = if (args.len > 1) normalizeIndex(args[1], arr.items.items.len) else 0;
    for (arr.items.items[from..]) |it| {
        if (it.sameValueZero(target)) return .{ .bool_val = true };
    }
    return .{ .bool_val = false };
}

fn arrayIndexOf(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const arr = try requireArray(vm, this_val);
    const target = if (args.len > 0) args[0] else .undefined;
    const from = if (args.len > 1) normalizeIndex(args[1], arr.items.items.len) else 0;
    var i = from;
    while (i < arr.items.items.len) : (i += 1) {
        if (arr.items.items[i].strictEquals(target)) {
            return .{ .number = @floatFromInt(i) };
        }
    }
    return .{ .number = -1.0 };
}

fn arrayConcat(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const arr = try requireArray(vm, this_val);
    const out = try vm.heap.newArray();
    for (arr.items.items) |it| try out.items.append(vm.heap.alloc(), it);
    for (args) |arg| {
        if (arg == .array) {
            for (arg.array.items.items) |it| try out.items.append(vm.heap.alloc(), it);
        } else {
            try out.items.append(vm.heap.alloc(), arg);
        }
    }
    return .{ .array = out };
}

fn arraySort(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const arr = try requireArray(vm, this_val);
    const cmp_fn: ?Value = if (args.len > 0 and (args[0] == .function or args[0] == .native_fn)) args[0] else null;
    const items = arr.items.items;
    // Insertion sort: deterministic, stable, and allows fallible JS comparator calls.
    var i: usize = 1;
    while (i < items.len) : (i += 1) {
        const key = items[i];
        var j: usize = i;
        while (j > 0) {
            const prev = items[j - 1];
            const gt = if (cmp_fn) |cf| blk: {
                const res = try vm.callValue(cf, .undefined, &.{ prev, key });
                break :blk res.toNumber() > 0.0;
            } else blk: {
                const a_str = try vm.valueToString(prev);
                const b_str = try vm.valueToString(key);
                break :blk std.mem.order(u8, a_str.bytes, b_str.bytes) == .gt;
            };
            if (!gt) break;
            items[j] = prev;
            j -= 1;
        }
        items[j] = key;
    }
    return this_val;
}

// ---------------------------------------------------------------------------
// String
// ---------------------------------------------------------------------------

fn stringCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len == 0) return .{ .string = try vm.heap.newString("") };
    return .{ .string = try vm.valueToString(args[0]) };
}

fn stringFromCharCode(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    var buf: std.ArrayListUnmanaged(u8) = .empty;
    defer buf.deinit(vm.backing);
    for (args) |a| {
        const cp: u21 = @intCast(@as(u16, @truncate(@as(u32, @bitCast(a.toInt32())))));
        var enc: [4]u8 = undefined;
        const n = std.unicode.utf8Encode(cp, &enc) catch 0;
        try buf.appendSlice(vm.backing, enc[0..n]);
    }
    return .{ .string = try vm.heap.newString(buf.items) };
}

fn requireString(vm: *Vm, this_val: Value) vm_mod.Error![]const u8 {
    return (try vm.valueToString(this_val)).bytes;
}

fn stringSlice(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try requireString(vm, this_val);
    const start = if (args.len > 0 and args[0] != .undefined) normalizeIndex(args[0], s.len) else 0;
    const end = if (args.len > 1 and args[1] != .undefined) normalizeIndex(args[1], s.len) else s.len;
    if (end <= start) return .{ .string = try vm.heap.newString("") };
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
        const n = args[1].toNumber();
        if (std.math.isNan(n) or n < 0) break :blk 0;
        if (std.math.isInf(n)) break :blk std.math.maxInt(usize);
        break :blk @intFromFloat(@trunc(n));
    } else std.math.maxInt(usize);

    if (limit == 0) return .{ .array = out };

    if (args[0] == .regexp) {
        const re = args[0].regexp;
        var search_pos: usize = 0;
        var last_end: usize = 0;
        while (search_pos <= s.len and out.items.items.len < limit) {
            const maybe_m = try regexp.exec(vm.backing, &re.compiled, s, search_pos, vm.limits.regexp);
            const m = maybe_m orelse break;

            // Avoid matching empty string at the very start/end in a degenerate loop.
            if (m.start == m.end and m.end == last_end) {
                if (search_pos >= s.len) break;
                search_pos += 1;
                continue;
            }

            try out.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(s[last_end..m.start]) });
            if (out.items.items.len >= limit) return .{ .array = out };

            // Include capture groups per ECMAScript String.prototype.split.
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
        for (0..s.len) |i| {
            if (out.items.items.len >= limit) break;
            try out.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(s[i .. i + 1]) });
        }
        return .{ .array = out };
    }

    var it = std.mem.splitSequence(u8, s, sep);
    while (it.next()) |part| {
        if (out.items.items.len >= limit) break;
        try out.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(part) });
    }
    return .{ .array = out };
}

fn stringTrim(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try requireString(vm, this_val);
    const t = std.mem.trim(u8, s, " \t\n\r\x0c\x0b");
    return .{ .string = try vm.heap.newString(t) };
}

fn appendExpandedReplacement(
    allocator: std.mem.Allocator,
    buf: *std.ArrayListUnmanaged(u8),
    input: []const u8,
    m: regexp.Match,
    repl: []const u8,
) !void {
    var i: usize = 0;
    while (i < repl.len) {
        if (repl[i] == '$' and i + 1 < repl.len) {
            const next = repl[i + 1];
            switch (next) {
                '$' => {
                    try buf.append(allocator, '$');
                    i += 2;
                    continue;
                },
                '&' => {
                    try buf.appendSlice(allocator, input[m.start..m.end]);
                    i += 2;
                    continue;
                },
                '`' => {
                    try buf.appendSlice(allocator, input[0..m.start]);
                    i += 2;
                    continue;
                },
                '\'' => {
                    try buf.appendSlice(allocator, input[m.end..]);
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
                            try buf.appendSlice(allocator, input[sp.start..sp.end]);
                        }
                        i += adv;
                        continue;
                    }
                },
                else => {},
            }
        }
        try buf.append(allocator, repl[i]);
        i += 1;
    }
}

fn stringReplace(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try requireString(vm, this_val);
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
            const maybe_m = try regexp.exec(vm.backing, &re.compiled, s, search_pos, vm.limits.regexp);
            const m = maybe_m orelse break;
            matched_any = true;

            try buf.appendSlice(vm.backing, s[last_end..m.start]);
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
                try buf.appendSlice(vm.backing, cb_str.bytes);
            } else {
                try appendExpandedReplacement(vm.backing, &buf, s, m, repl_str);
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
        try buf.appendSlice(vm.backing, s[last_end..]);
        return .{ .string = try vm.heap.newString(buf.items) };
    }

    const needle = (try vm.valueToString(args[0])).bytes;
    const repl = if (!is_fn) (try vm.valueToString(repl_arg)).bytes else "";

    if (std.mem.indexOf(u8, s, needle)) |idx| {
        var buf: std.ArrayListUnmanaged(u8) = .empty;
        defer buf.deinit(vm.backing);
        try buf.appendSlice(vm.backing, s[0..idx]);
        if (is_fn) {
            const cb_args = [_]Value{
                .{ .string = try vm.heap.newString(needle) },
                .{ .number = @floatFromInt(idx) },
                .{ .string = try vm.heap.newString(s) },
            };
            const cb_res = try vm.callValue(repl_arg, .undefined, &cb_args);
            const cb_str = try vm.valueToString(cb_res);
            try buf.appendSlice(vm.backing, cb_str.bytes);
        } else {
            try buf.appendSlice(vm.backing, repl);
        }
        try buf.appendSlice(vm.backing, s[idx + needle.len ..]);
        return .{ .string = try vm.heap.newString(buf.items) };
    }
    return .{ .string = try vm.heap.newString(s) };
}

fn stringMatch(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try requireString(vm, this_val);
    const re: *value.JsRegExp = if (args.len > 0 and args[0] == .regexp)
        args[0].regexp
    else blk: {
        const pat = if (args.len == 0 or args[0] == .undefined) "" else (try vm.valueToString(args[0])).bytes;
        break :blk vm.heap.newRegExp(pat, "") catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.HeapLimitExceeded => return error.HeapLimitExceeded,
            error.StringLimitExceeded => return error.StringLimitExceeded,
            else => return vm.throwJsError("SyntaxError", "Invalid regular expression"),
        };
    };

    if (!re.compiled.flags.global) {
        const maybe_m = try regexp.exec(vm.backing, &re.compiled, s, 0, vm.limits.regexp);
        const m = maybe_m orelse return .null_val;
        return try buildMatchArray(vm, s, m);
    }

    re.last_index = 0;
    const out = try vm.heap.newArray();
    var search_pos: usize = 0;
    while (search_pos <= s.len) {
        const maybe_m = try regexp.exec(vm.backing, &re.compiled, s, search_pos, vm.limits.regexp);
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

fn stringStartsWith(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try requireString(vm, this_val);
    if (args.len == 0) return .{ .bool_val = false };
    const prefix = (try vm.valueToString(args[0])).bytes;
    const pos = if (args.len > 1) normalizeIndex(args[1], s.len) else 0;
    return .{ .bool_val = std.mem.startsWith(u8, s[pos..], prefix) };
}

fn stringEndsWith(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try requireString(vm, this_val);
    if (args.len == 0) return .{ .bool_val = false };
    const suffix = (try vm.valueToString(args[0])).bytes;
    const end = if (args.len > 1 and args[1] != .undefined) normalizeIndex(args[1], s.len) else s.len;
    return .{ .bool_val = std.mem.endsWith(u8, s[0..end], suffix) };
}

fn stringIncludes(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try requireString(vm, this_val);
    if (args.len == 0) return .{ .bool_val = false };
    const needle = (try vm.valueToString(args[0])).bytes;
    const pos = if (args.len > 1) normalizeIndex(args[1], s.len) else 0;
    return .{ .bool_val = std.mem.indexOf(u8, s[pos..], needle) != null };
}

fn stringIndexOf(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try requireString(vm, this_val);
    if (args.len == 0) return .{ .number = -1.0 };
    const needle = (try vm.valueToString(args[0])).bytes;
    const pos = if (args.len > 1) normalizeIndex(args[1], s.len) else 0;
    if (std.mem.indexOf(u8, s[pos..], needle)) |rel| {
        return .{ .number = @floatFromInt(pos + rel) };
    }
    return .{ .number = -1.0 };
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
    const n = if (args.len > 0) args[0].toNumber() else 0.0;
    if (std.math.isNan(n) or n < 0) return .{ .string = try vm.heap.newString("") };
    const idx: usize = @intFromFloat(@trunc(n));
    if (idx >= s.len) return .{ .string = try vm.heap.newString("") };
    return .{ .string = try vm.heap.newString(s[idx .. idx + 1]) };
}

// ---------------------------------------------------------------------------
// Number & Math
// ---------------------------------------------------------------------------

fn numberCtor(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .{ .number = 0.0 };
    return .{ .number = args[0].toNumber() };
}

fn numberIsNaN(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0 or args[0] != .number) return .{ .bool_val = false };
    return .{ .bool_val = std.math.isNan(args[0].number) };
}

fn numberIsFinite(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0 or args[0] != .number) return .{ .bool_val = false };
    const n = args[0].number;
    return .{ .bool_val = !std.math.isNan(n) and !std.math.isInf(n) };
}

fn numberIsInteger(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0 or args[0] != .number) return .{ .bool_val = false };
    const n = args[0].number;
    return .{ .bool_val = !std.math.isNan(n) and !std.math.isInf(n) and @trunc(n) == n };
}

fn mathAbs(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .{ .number = std.math.nan(f64) };
    return .{ .number = @abs(args[0].toNumber()) };
}

fn mathFloor(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .{ .number = std.math.nan(f64) };
    return .{ .number = @floor(args[0].toNumber()) };
}

fn mathCeil(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .{ .number = std.math.nan(f64) };
    return .{ .number = @ceil(args[0].toNumber()) };
}

fn mathRound(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .{ .number = std.math.nan(f64) };
    const n = args[0].toNumber();
    if (std.math.isNan(n) or std.math.isInf(n)) return .{ .number = n };
    return .{ .number = @floor(n + 0.5) };
}

fn mathTrunc(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .{ .number = std.math.nan(f64) };
    return .{ .number = @trunc(args[0].toNumber()) };
}

fn mathMin(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .{ .number = std.math.inf(f64) };
    var best = std.math.inf(f64);
    for (args) |a| {
        const n = a.toNumber();
        if (std.math.isNan(n)) return .{ .number = std.math.nan(f64) };
        if (n < best) best = n;
    }
    return .{ .number = best };
}

fn mathMax(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .{ .number = -std.math.inf(f64) };
    var best = -std.math.inf(f64);
    for (args) |a| {
        const n = a.toNumber();
        if (std.math.isNan(n)) return .{ .number = std.math.nan(f64) };
        if (n > best) best = n;
    }
    return .{ .number = best };
}

fn mathPow(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len < 2) return .{ .number = std.math.nan(f64) };
    return .{ .number = std.math.pow(f64, args[0].toNumber(), args[1].toNumber()) };
}

fn mathSqrt(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .{ .number = std.math.nan(f64) };
    return .{ .number = @sqrt(args[0].toNumber()) };
}

fn mathSin(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .{ .number = std.math.nan(f64) };
    return .{ .number = @sin(args[0].toNumber()) };
}

fn mathCos(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .{ .number = std.math.nan(f64) };
    return .{ .number = @cos(args[0].toNumber()) };
}

fn mathTan(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .{ .number = std.math.nan(f64) };
    return .{ .number = @tan(args[0].toNumber()) };
}

fn mathLog(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .{ .number = std.math.nan(f64) };
    return .{ .number = @log(args[0].toNumber()) };
}

fn mathExp(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .{ .number = std.math.nan(f64) };
    return .{ .number = @exp(args[0].toNumber()) };
}

fn mathSign(_: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .{ .number = std.math.nan(f64) };
    const n = args[0].toNumber();
    if (std.math.isNan(n) or n == 0.0) return .{ .number = n };
    return .{ .number = if (n > 0.0) 1.0 else -1.0 };
}

// ---------------------------------------------------------------------------
// JSON
// ---------------------------------------------------------------------------

const JsonParser = struct {
    vm: *Vm,
    src: []const u8,
    pos: usize = 0,
    depth: usize = 0,

    const max_depth = 64;

    fn skipWs(self: *JsonParser) void {
        while (self.pos < self.src.len) : (self.pos += 1) {
            switch (self.src[self.pos]) {
                ' ', '\t', '\r', '\n' => {},
                else => break,
            }
        }
    }

    fn parseValue(self: *JsonParser) vm_mod.Error!Value {
        self.skipWs();
        if (self.pos >= self.src.len) return self.vm.throwJsError("SyntaxError", "Unexpected end of JSON input");
        if (self.depth >= max_depth) return self.vm.throwJsError("RangeError", "JSON nesting too deep");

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

    fn parseNumber(self: *JsonParser) vm_mod.Error!Value {
        const start = self.pos;
        if (self.pos < self.src.len and self.src[self.pos] == '-') self.pos += 1;
        while (self.pos < self.src.len and self.src[self.pos] >= '0' and self.src[self.pos] <= '9') self.pos += 1;
        if (self.pos < self.src.len and self.src[self.pos] == '.') {
            self.pos += 1;
            while (self.pos < self.src.len and self.src[self.pos] >= '0' and self.src[self.pos] <= '9') self.pos += 1;
        }
        if (self.pos < self.src.len and (self.src[self.pos] == 'e' or self.src[self.pos] == 'E')) {
            self.pos += 1;
            if (self.pos < self.src.len and (self.src[self.pos] == '+' or self.src[self.pos] == '-')) self.pos += 1;
            while (self.pos < self.src.len and self.src[self.pos] >= '0' and self.src[self.pos] <= '9') self.pos += 1;
        }
        const n = std.fmt.parseFloat(f64, self.src[start..self.pos]) catch {
            return self.vm.throwJsError("SyntaxError", "Invalid JSON number");
        };
        return .{ .number = n };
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
            if (c == '\\') {
                if (self.pos >= self.src.len) return self.vm.throwJsError("SyntaxError", "Unterminated escape in JSON string");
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
                        if (self.pos + 4 > self.src.len) return self.vm.throwJsError("SyntaxError", "Invalid unicode escape in JSON");
                        const cp = std.fmt.parseInt(u21, self.src[self.pos .. self.pos + 4], 16) catch {
                            return self.vm.throwJsError("SyntaxError", "Invalid unicode escape in JSON");
                        };
                        self.pos += 4;
                        var enc: [4]u8 = undefined;
                        const n = std.unicode.utf8Encode(cp, &enc) catch 0;
                        try buf.appendSlice(self.vm.backing, enc[0..n]);
                    },
                    else => return self.vm.throwJsError("SyntaxError", "Invalid escape in JSON string"),
                }
            } else {
                try buf.append(self.vm.backing, c);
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

fn jsonParse(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len == 0) return vm.throwJsError("SyntaxError", "JSON.parse requires input");
    const s = try vm.valueToString(args[0]);
    var jp = JsonParser{ .vm = vm, .src = s.bytes };
    const val = try jp.parseValue();
    jp.skipWs();
    if (jp.pos != jp.src.len) return vm.throwJsError("SyntaxError", "Unexpected trailing characters in JSON");
    return val;
}

fn appendJsonString(alloc: std.mem.Allocator, out: *std.ArrayListUnmanaged(u8), bytes: []const u8) !void {
    try out.append(alloc, '"');
    for (bytes) |c| {
        switch (c) {
            '"' => try out.appendSlice(alloc, "\\\""),
            '\\' => try out.appendSlice(alloc, "\\\\"),
            '\n' => try out.appendSlice(alloc, "\\n"),
            '\r' => try out.appendSlice(alloc, "\\r"),
            '\t' => try out.appendSlice(alloc, "\\t"),
            0x08 => try out.appendSlice(alloc, "\\b"),
            0x0c => try out.appendSlice(alloc, "\\f"),
            else => {
                if (c < 0x20) {
                    var tmp: [6]u8 = undefined;
                    const s = std.fmt.bufPrint(&tmp, "\\u{x:0>4}", .{c}) catch unreachable;
                    try out.appendSlice(alloc, s);
                } else {
                    try out.append(alloc, c);
                }
            },
        }
    }
    try out.append(alloc, '"');
}

fn stringifyVal(vm: *Vm, out: *std.ArrayListUnmanaged(u8), val: Value, depth: usize) vm_mod.Error!void {
    if (depth >= 64) return vm.throwJsError("TypeError", "JSON.stringify maximum nesting depth exceeded");
    switch (val) {
        .null_val => try out.appendSlice(vm.backing, "null"),
        .bool_val => |b| try out.appendSlice(vm.backing, if (b) "true" else "false"),
        .number => |n| {
            if (std.math.isNan(n) or std.math.isInf(n)) {
                try out.appendSlice(vm.backing, "null");
            } else {
                const s = try value.formatNumberAlloc(vm.backing, n);
                defer vm.backing.free(s);
                try out.appendSlice(vm.backing, s);
            }
        },
        .string => |s| try appendJsonString(vm.backing, out, s.bytes),
        .array => |arr| {
            try out.append(vm.backing, '[');
            for (arr.items.items, 0..) |item, i| {
                if (i > 0) try out.append(vm.backing, ',');
                if (item == .undefined or item == .function or item == .native_fn) {
                    try out.appendSlice(vm.backing, "null");
                } else {
                    try stringifyVal(vm, out, item, depth + 1);
                }
            }
            try out.append(vm.backing, ']');
        },
        .object => |obj| {
            try out.append(vm.backing, '{');
            var first = true;
            for (obj.props.items) |p| {
                if (p.val == .undefined or p.val == .function or p.val == .native_fn) continue;
                if (!first) try out.append(vm.backing, ',');
                first = false;
                try appendJsonString(vm.backing, out, p.key);
                try out.append(vm.backing, ':');
                try stringifyVal(vm, out, p.val, depth + 1);
            }
            try out.append(vm.backing, '}');
        },
        else => try out.appendSlice(vm.backing, "{}"),
    }
}

fn jsonStringify(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len == 0 or args[0] == .undefined or args[0] == .function or args[0] == .native_fn) {
        return .undefined;
    }
    var out: std.ArrayListUnmanaged(u8) = .empty;
    defer out.deinit(vm.backing);
    try stringifyVal(vm, &out, args[0], 0);
    return .{ .string = try vm.heap.newString(out.items) };
}

// ---------------------------------------------------------------------------
// Map & Set
// ---------------------------------------------------------------------------

fn mapCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const m = try vm.heap.newMap();
    if (args.len > 0 and args[0] == .array) {
        for (args[0].array.items.items) |entry| {
            if (entry == .array and entry.array.items.items.len >= 2) {
                try m.set(vm.heap.alloc(), entry.array.items.items[0], entry.array.items.items[1]);
            }
        }
    }
    return .{ .map = m };
}

fn mapGet(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .map) return vm.throwJsError("TypeError", "Expected Map receiver");
    const k = if (args.len > 0) args[0] else .undefined;
    return this_val.map.get(k) orelse .undefined;
}

fn mapSet(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .map) return vm.throwJsError("TypeError", "Expected Map receiver");
    const k = if (args.len > 0) args[0] else .undefined;
    const v = if (args.len > 1) args[1] else .undefined;
    try this_val.map.set(vm.heap.alloc(), k, v);
    return this_val;
}

fn mapHas(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .map) return vm.throwJsError("TypeError", "Expected Map receiver");
    const k = if (args.len > 0) args[0] else .undefined;
    return .{ .bool_val = this_val.map.get(k) != null };
}

fn mapDelete(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .map) return vm.throwJsError("TypeError", "Expected Map receiver");
    const k = if (args.len > 0) args[0] else .undefined;
    return .{ .bool_val = this_val.map.delete(k) };
}

fn mapClear(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .map) return vm.throwJsError("TypeError", "Expected Map receiver");
    this_val.map.entries.items.len = 0;
    return .undefined;
}

fn mapForEach(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .map) return vm.throwJsError("TypeError", "Expected Map receiver");
    if (args.len == 0) return vm.throwJsError("TypeError", "Map.prototype.forEach requires a callback");
    for (this_val.map.entries.items) |e| {
        _ = try vm.callValue(args[0], .undefined, &.{ e.val, e.key, this_val });
    }
    return .undefined;
}

fn mapKeys(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .map) return vm.throwJsError("TypeError", "Expected Map receiver");
    const out = try vm.heap.newArray();
    for (this_val.map.entries.items) |e| try out.items.append(vm.heap.alloc(), e.key);
    return .{ .array = out };
}

fn mapValues(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .map) return vm.throwJsError("TypeError", "Expected Map receiver");
    const out = try vm.heap.newArray();
    for (this_val.map.entries.items) |e| try out.items.append(vm.heap.alloc(), e.val);
    return .{ .array = out };
}

fn mapEntries(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .map) return vm.throwJsError("TypeError", "Expected Map receiver");
    const out = try vm.heap.newArray();
    for (this_val.map.entries.items) |e| {
        const pair = try vm.heap.newArray();
        try pair.items.append(vm.heap.alloc(), e.key);
        try pair.items.append(vm.heap.alloc(), e.val);
        try out.items.append(vm.heap.alloc(), .{ .array = pair });
    }
    return .{ .array = out };
}

fn setCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try vm.heap.newSet();
    if (args.len > 0 and args[0] == .array) {
        for (args[0].array.items.items) |it| try s.add(vm.heap.alloc(), it);
    }
    return .{ .set = s };
}

fn setAdd(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .set) return vm.throwJsError("TypeError", "Expected Set receiver");
    const v = if (args.len > 0) args[0] else .undefined;
    try this_val.set.add(vm.heap.alloc(), v);
    return this_val;
}

fn setHas(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .set) return vm.throwJsError("TypeError", "Expected Set receiver");
    const v = if (args.len > 0) args[0] else .undefined;
    return .{ .bool_val = this_val.set.has(v) };
}

fn setDelete(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .set) return vm.throwJsError("TypeError", "Expected Set receiver");
    const v = if (args.len > 0) args[0] else .undefined;
    return .{ .bool_val = this_val.set.delete(v) };
}

fn setClear(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .set) return vm.throwJsError("TypeError", "Expected Set receiver");
    this_val.set.items.items.len = 0;
    return .undefined;
}

fn setForEach(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .set) return vm.throwJsError("TypeError", "Expected Set receiver");
    if (args.len == 0) return vm.throwJsError("TypeError", "Set.prototype.forEach requires a callback");
    for (this_val.set.items.items) |it| {
        _ = try vm.callValue(args[0], .undefined, &.{ it, it, this_val });
    }
    return .undefined;
}

fn setValues(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .set) return vm.throwJsError("TypeError", "Expected Set receiver");
    const out = try vm.heap.newArray();
    for (this_val.set.items.items) |it| try out.items.append(vm.heap.alloc(), it);
    return .{ .array = out };
}

// ---------------------------------------------------------------------------
// Promise
// ---------------------------------------------------------------------------

fn promiseResolveCb(vm_ptr: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const p: *value.JsPromise = @ptrCast(@alignCast(ctx.?));
    const val = if (args.len > 0) args[0] else .undefined;
    try vm.settlePromise(p, true, val);
    return .undefined;
}

fn promiseRejectCb(vm_ptr: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const p: *value.JsPromise = @ptrCast(@alignCast(ctx.?));
    const reason = if (args.len > 0) args[0] else .undefined;
    try vm.settlePromise(p, false, reason);
    return .undefined;
}

fn promiseCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len == 0 or (args[0] != .function and args[0] != .native_fn)) {
        return vm.throwJsError("TypeError", "Promise resolver must be a function");
    }
    const p = try vm.heap.newPromise();
    const resolve_fn = try vm.heap.newNativeFn("resolve", promiseResolveCb, @ptrCast(p));
    const reject_fn = try vm.heap.newNativeFn("reject", promiseRejectCb, @ptrCast(p));
    _ = vm.callValue(args[0], .undefined, &.{
        .{ .native_fn = resolve_fn },
        .{ .native_fn = reject_fn },
    }) catch |err| {
        if (err == error.JsException) {
            const exc = vm.thrown orelse .undefined;
            vm.thrown = null;
            try vm.settlePromise(p, false, exc);
            return .{ .promise = p };
        }
        return err;
    };
    return .{ .promise = p };
}

fn promiseResolve(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const val = if (args.len > 0) args[0] else .undefined;
    if (val == .promise) return val;
    const p = try vm.heap.newPromise();
    try vm.settlePromise(p, true, val);
    return .{ .promise = p };
}

fn promiseReject(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const reason = if (args.len > 0) args[0] else .undefined;
    const p = try vm.heap.newPromise();
    try vm.settlePromise(p, false, reason);
    return .{ .promise = p };
}

fn promiseAll(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const out_p = try vm.heap.newPromise();
    const results = try vm.heap.newArray();
    if (args.len == 0 or args[0] != .array) {
        try vm.settlePromise(out_p, true, .{ .array = results });
        return .{ .promise = out_p };
    }
    const items = args[0].array.items.items;
    for (items) |it| {
        if (it == .promise) {
            if (it.promise.state == .rejected) {
                try vm.settlePromise(out_p, false, it.promise.result);
                return .{ .promise = out_p };
            }
            try results.items.append(vm.heap.alloc(), it.promise.result);
        } else {
            try results.items.append(vm.heap.alloc(), it);
        }
    }
    try vm.settlePromise(out_p, true, .{ .array = results });
    return .{ .promise = out_p };
}

fn attachReaction(vm: *Vm, p: *value.JsPromise, on_ful: Value, on_rej: Value) vm_mod.Error!Value {
    const next_p = try vm.heap.newPromise();
    const reaction = value.PromiseReaction{
        .on_fulfilled = on_ful,
        .on_rejected = on_rej,
        .next_promise = next_p,
    };
    if (p.state == .pending) {
        try p.reactions.append(vm.heap.alloc(), reaction);
    } else {
        try vm.enqueueMicrotask(.{
            .reaction = reaction,
            .fulfilled = p.state == .fulfilled,
            .arg = p.result,
        });
    }
    return .{ .promise = next_p };
}

fn promiseThen(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .promise) return vm.throwJsError("TypeError", "Expected Promise receiver");
    const on_ful = if (args.len > 0) args[0] else .undefined;
    const on_rej = if (args.len > 1) args[1] else .undefined;
    return try attachReaction(vm, this_val.promise, on_ful, on_rej);
}

fn promiseCatch(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .promise) return vm.throwJsError("TypeError", "Expected Promise receiver");
    const on_rej = if (args.len > 0) args[0] else .undefined;
    return try attachReaction(vm, this_val.promise, .undefined, on_rej);
}

fn promiseFinally(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .promise) return vm.throwJsError("TypeError", "Expected Promise receiver");
    const cb = if (args.len > 0) args[0] else .undefined;
    return try attachReaction(vm, this_val.promise, cb, cb);
}

// ---------------------------------------------------------------------------
// Errors & Console
// ---------------------------------------------------------------------------

fn makeError(vm: *Vm, name: []const u8, args: []const Value) vm_mod.Error!Value {
    const msg: []const u8 = if (args.len > 0 and args[0] != .undefined)
        (try vm.valueToString(args[0])).bytes
    else
        "";
    return .{ .err = try vm.heap.newError(name, msg) };
}

fn errorCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    return makeError(vmFromOpaque(vm_ptr), "Error", args);
}

fn typeErrorCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    return makeError(vmFromOpaque(vm_ptr), "TypeError", args);
}

fn rangeErrorCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    return makeError(vmFromOpaque(vm_ptr), "RangeError", args);
}

fn referenceErrorCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    return makeError(vmFromOpaque(vm_ptr), "ReferenceError", args);
}

fn syntaxErrorCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    return makeError(vmFromOpaque(vm_ptr), "SyntaxError", args);
}

fn consoleLog(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    var line: std.ArrayListUnmanaged(u8) = .empty;
    defer line.deinit(vm.backing);
    for (args, 0..) |a, i| {
        if (i > 0) try line.append(vm.backing, ' ');
        const s = try vm.valueToString(a);
        try line.appendSlice(vm.backing, s.bytes);
    }
    try vm.appendConsoleLine(line.items);
    return .undefined;
}

// ---------------------------------------------------------------------------
// RegExp
// ---------------------------------------------------------------------------

fn buildMatchArray(vm: *Vm, input: []const u8, m: regexp.Match) vm_mod.Error!Value {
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
    try props.set(vm.heap.alloc(), "index", .{ .number = @floatFromInt(m.start) });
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

    const re_obj = vm.heap.newRegExp(pattern, flags_str) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.HeapLimitExceeded => return error.HeapLimitExceeded,
        error.StringLimitExceeded => return error.StringLimitExceeded,
        else => return vm.throwJsError("SyntaxError", "Invalid regular expression"),
    };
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

    const maybe_m = try regexp.exec(vm.backing, &re.compiled, input, start_pos, vm.limits.regexp);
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
    if (this_val != .regexp) return vm.throwJsError("TypeError", "RegExp.prototype.toString called on non-RegExp");
    return .{ .string = try vm.valueToString(this_val) };
}
