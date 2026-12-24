//! Built-in ES2020+ standard library objects, prototypes, and global functions.

const std = @import("std");
const value = @import("value.zig");
const vm_mod = @import("vm.zig");
const install_fn = @import("install.zig");
const objects = vm_mod.objects;
const bigint = @import("bigint.zig");
const numbers = @import("numbers.zig");
const regexp = @import("regexp.zig");
const json = @import("json.zig");
const url = @import("url.zig");
const arrays = @import("arrays.zig");
const common = @import("common.zig");
const binary = @import("binary.zig");
const typed_arrays = @import("typed_arrays.zig");
const es6_builtins = @import("es6_builtins.zig");
const es2024_builtins = @import("es2024_builtins.zig");

const Value = value.Value;
const Vm = vm_mod.Vm;

fn vmFromOpaque(ptr: *anyopaque) *Vm {
    return @ptrCast(@alignCast(ptr));
}

/// What appending a value to a new list costs, in elements.
const copy_cost = 4;
/// What adding an entry to a collection costs apart from the search, in elements.
const insert_cost = 8;

pub fn install(vm: *Vm) vm_mod.Error!void {
    // Global constants & helpers
    const constants = [_]struct { []const u8, Value }{
        .{ "undefined", .undefined },
        .{ "NaN", .{ .number = std.math.nan(f64) } },
        .{ "Infinity", .{ .number = std.math.inf(f64) } },
    };
    for (constants) |c| {
        try vm.global_env.define(vm.heap.alloc(), c[0], c[1], true);
        vm.global_env.findOwn(c[0]).?.is_silent = true;
    }
    try install_fn.globalFunction(vm, "parseInt", 2, globalParseInt);
    try install_fn.globalFunction(vm, "parseFloat", 1, globalParseFloat);
    try install_fn.globalFunction(vm, "isNaN", 1, globalIsNaN);
    try install_fn.globalFunction(vm, "isFinite", 1, globalIsFinite);

    // Object.prototype
    try install_fn.method(vm, vm.object_proto, "hasOwnProperty", 1, objectHasOwnProperty);
    try install_fn.method(vm, vm.object_proto, "isPrototypeOf", 1, objectIsPrototypeOf);
    try install_fn.method(vm, vm.object_proto, "propertyIsEnumerable", 1, objectPropertyIsEnumerable);
    try install_fn.method(vm, vm.object_proto, "toString", 0, objectToString);
    try install_fn.method(vm, vm.object_proto, "toLocaleString", 0, objectToLocaleString);
    try install_fn.method(vm, vm.object_proto, "valueOf", 0, objectValueOf);

    // Function constructor and prototype
    _ = try install_fn.constructor(vm, "Function", 1, functionCtor, vm.function_proto);
    try install_fn.method(vm, vm.function_proto, "bind", 1, functionBind);
    try install_fn.method(vm, vm.function_proto, "toString", 0, functionToString);
    _ = try vm.function_proto.defineProperty(vm.heap.alloc(), "name", .readOnly(.{ .string = try vm.heap.newString("") }));
    _ = try vm.function_proto.defineProperty(vm.heap.alloc(), "length", .readOnly(.{ .number = 0 }));
    try install_fn.method(vm, vm.function_proto, "call", 1, functionCall);
    try install_fn.method(vm, vm.function_proto, "apply", 2, functionApply);

    // Object constructor + statics
    const object_ctor = try install_fn.constructor(vm, "Object", 1, objectCtor, vm.object_proto);
    try install_fn.method(vm, object_ctor.props.?, "keys", 1, objectKeys);
    try install_fn.method(vm, object_ctor.props.?, "values", 1, objectValues);
    try install_fn.method(vm, object_ctor.props.?, "entries", 1, objectEntries);
    try install_fn.method(vm, object_ctor.props.?, "fromEntries", 1, objectFromEntries);
    try install_fn.method(vm, object_ctor.props.?, "assign", 2, objectAssign);
    try install_fn.method(vm, object_ctor.props.?, "create", 2, objectCreate);
    try install_fn.method(vm, object_ctor.props.?, "hasOwn", 2, objectHasOwn);
    try install_fn.method(vm, object_ctor.props.?, "is", 2, objectIs);
    try install_fn.method(vm, object_ctor.props.?, "getOwnPropertySymbols", 1, objectGetOwnPropertySymbols);

    try arrays.install(vm);

    // String.prototype
    try install_fn.method(vm, vm.string_proto, "slice", 2, stringSlice);
    try install_fn.method(vm, vm.string_proto, "substring", 2, stringSubstring);
    try install_fn.method(vm, vm.string_proto, "split", 2, stringSplit);
    try install_fn.method(vm, vm.string_proto, "trim", 0, stringTrim);
    try install_fn.method(vm, vm.string_proto, "trimStart", 0, stringTrimStart);
    try install_fn.method(vm, vm.string_proto, "trimEnd", 0, stringTrimEnd);
    try install_fn.method(vm, vm.string_proto, "replace", 2, stringReplace);
    try install_fn.method(vm, vm.string_proto, "replaceAll", 2, stringReplaceAll);
    try install_fn.method(vm, vm.string_proto, "match", 1, stringMatch);
    try install_fn.method(vm, vm.string_proto, "matchAll", 1, stringMatchAll);
    try install_fn.method(vm, vm.string_proto, "search", 1, stringSearch);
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

    try numbers.install(vm);

    // JSON object (strict RFC 8259)
    const json_obj = try vm.heap.newObject(vm.object_proto);
    try install_fn.method(vm, json_obj, "parse", 2, json.parse);
    try install_fn.method(vm, json_obj, "stringify", 3, json.stringify);
    try vm.setGlobal("JSON", .{ .object = json_obj });

    // Map
    try install_fn.method(vm, vm.map_proto, "get", 1, mapGet);
    try install_fn.method(vm, vm.map_proto, "set", 2, mapSet);
    try install_fn.method(vm, vm.map_proto, "has", 1, mapHas);
    try install_fn.method(vm, vm.map_proto, "delete", 1, mapDelete);
    try install_fn.method(vm, vm.map_proto, "clear", 0, mapClear);
    try install_fn.method(vm, vm.map_proto, "forEach", 1, mapForEach);
    try install_fn.method(vm, vm.map_proto, "keys", 0, mapKeys);
    try install_fn.method(vm, vm.map_proto, "values", 0, mapValues);
    try install_fn.method(vm, vm.map_proto, "entries", 0, mapEntries);
    try install_fn.species(vm, try install_fn.constructor(vm, "Map", 0, mapCtor, vm.map_proto));

    // Set
    try install_fn.method(vm, vm.set_proto, "add", 1, setAdd);
    try install_fn.method(vm, vm.set_proto, "has", 1, setHas);
    try install_fn.method(vm, vm.set_proto, "delete", 1, setDelete);
    try install_fn.method(vm, vm.set_proto, "clear", 0, setClear);
    try install_fn.method(vm, vm.set_proto, "forEach", 1, setForEach);
    try install_fn.method(vm, vm.set_proto, "keys", 0, setValues);
    try install_fn.method(vm, vm.set_proto, "values", 0, setValues);
    try install_fn.method(vm, vm.set_proto, "entries", 0, setEntries);
    try install_fn.species(vm, try install_fn.constructor(vm, "Set", 0, setCtor, vm.set_proto));

    // Promise
    try install_fn.method(vm, vm.promise_proto, "then", 2, promiseThen);
    try install_fn.method(vm, vm.promise_proto, "catch", 1, promiseCatch);
    try install_fn.method(vm, vm.promise_proto, "finally", 1, promiseFinally);
    const promise_ctor = try install_fn.constructor(vm, "Promise", 1, promiseCtor, vm.promise_proto);
    try install_fn.species(vm, promise_ctor);
    try install_fn.method(vm, promise_ctor.props.?, "resolve", 1, promiseResolve);
    try install_fn.method(vm, promise_ctor.props.?, "reject", 1, promiseReject);
    try install_fn.method(vm, promise_ctor.props.?, "all", 1, promiseAll);
    try install_fn.method(vm, promise_ctor.props.?, "allSettled", 1, promiseAllSettled);
    try install_fn.method(vm, promise_ctor.props.?, "race", 1, promiseRace);
    try install_fn.method(vm, promise_ctor.props.?, "any", 1, promiseAny);

    // RegExp
    try install_fn.method(vm, vm.regexp_proto, "test", 1, regExpTest);
    try install_fn.method(vm, vm.regexp_proto, "exec", 1, regExpExec);
    try install_fn.method(vm, vm.regexp_proto, "toString", 0, regExpToString);
    try install_fn.species(vm, try install_fn.constructor(vm, "RegExp", 2, regExpCtor, vm.regexp_proto));

    // URLSearchParams
    try install_fn.method(vm, vm.url_search_params_proto, "get", 1, uspGet);
    try install_fn.method(vm, vm.url_search_params_proto, "getAll", 1, uspGetAll);
    try install_fn.method(vm, vm.url_search_params_proto, "has", 1, uspHas);
    try install_fn.method(vm, vm.url_search_params_proto, "set", 2, uspSet);
    try install_fn.method(vm, vm.url_search_params_proto, "append", 2, uspAppend);
    try install_fn.method(vm, vm.url_search_params_proto, "delete", 1, uspDelete);
    try install_fn.method(vm, vm.url_search_params_proto, "sort", 1, uspSort);
    try install_fn.method(vm, vm.url_search_params_proto, "keys", 0, uspKeys);
    try install_fn.method(vm, vm.url_search_params_proto, "values", 0, uspValues);
    try install_fn.method(vm, vm.url_search_params_proto, "entries", 0, uspEntries);
    try install_fn.method(vm, vm.url_search_params_proto, "forEach", 1, uspForEach);
    try install_fn.method(vm, vm.url_search_params_proto, "toString", 0, uspToString);
    _ = try install_fn.constructor(vm, "URLSearchParams", 0, uspCtor, vm.url_search_params_proto);

    // URL
    try install_fn.method(vm, vm.url_proto, "toString", 0, urlToString);
    try install_fn.method(vm, vm.url_proto, "toJSON", 0, urlToString);
    _ = try install_fn.constructor(vm, "URL", 1, urlCtor, vm.url_proto);

    // Date (deterministic virtual-clock hook)
    const date_obj = try vm.heap.newObject(vm.object_proto);
    try install_fn.method(vm, date_obj, "now", 0, dateNow);
    try vm.setGlobal("Date", .{ .object = date_obj });

    // Error constructors (with prototype chain for instanceof)
    try install_fn.method(vm, vm.error_proto, "toString", 0, errorToString);
    _ = try install_fn.constructor(vm, "Error", 1, errorCtor, vm.error_proto);

    _ = try install_fn.constructor(vm, "TypeError", 1, typeErrorCtor, vm.type_error_proto);

    _ = try install_fn.constructor(vm, "RangeError", 1, rangeErrorCtor, vm.range_error_proto);

    _ = try install_fn.constructor(vm, "ReferenceError", 1, referenceErrorCtor, vm.reference_error_proto);

    _ = try install_fn.constructor(vm, "SyntaxError", 1, syntaxErrorCtor, vm.syntax_error_proto);

    _ = try install_fn.constructor(vm, "EvalError", 1, evalErrorCtor, vm.eval_error_proto);
    _ = try install_fn.constructor(vm, "URIError", 1, uriErrorCtor, vm.uri_error_proto);
    _ = try install_fn.constructor(vm, "AggregateError", 2, aggregateErrorCtor, vm.aggregate_error_proto);

    const error_classes = [_]struct { []const u8, *value.JsObject }{
        .{ "Error", vm.error_proto },
        .{ "TypeError", vm.type_error_proto },
        .{ "RangeError", vm.range_error_proto },
        .{ "ReferenceError", vm.reference_error_proto },
        .{ "SyntaxError", vm.syntax_error_proto },
        .{ "EvalError", vm.eval_error_proto },
        .{ "URIError", vm.uri_error_proto },
        .{ "AggregateError", vm.aggregate_error_proto },
    };
    const error_ctor = vm.getGlobal("Error").?.native_fn;
    for (error_classes) |class| {
        const name, const proto = class;
        try proto.defineHidden(vm.heap.alloc(), "name", .{ .string = try vm.heap.newString(name) });
        try proto.defineHidden(vm.heap.alloc(), "message", .{ .string = try vm.heap.newString("") });
        // The specific constructors inherit from `Error`.
        const ctor = vm.getGlobal(name).?.native_fn;
        if (ctor != error_ctor) ctor.props.?.proto = error_ctor.props;
    }

    // console
    const console_obj = try vm.heap.newObject(vm.object_proto);
    try install_fn.method(vm, console_obj, "log", 0, consoleLog);
    try install_fn.method(vm, console_obj, "info", 0, consoleLog);
    try install_fn.method(vm, console_obj, "warn", 0, consoleLog);
    try install_fn.method(vm, console_obj, "error", 0, consoleLog);
    try vm.setGlobal("console", .{ .object = console_obj });

    // Symbol.prototype & Symbol constructor
    try install_fn.method(vm, vm.symbol_proto, "toString", 0, symbolToString);
    try install_fn.method(vm, vm.symbol_proto, "valueOf", 0, symbolValueOf);
    const symbol_ctor = try install_fn.constructor(vm, "Symbol", 0, symbolCtor, vm.symbol_proto);
    try install_fn.method(vm, symbol_ctor.props.?, "for", 1, symbolFor);
    try install_fn.method(vm, symbol_ctor.props.?, "keyFor", 1, symbolKeyFor);
    try install_fn.constant(vm, symbol_ctor.props.?, "iterator", .{ .symbol = vm.sym_iterator });
    try install_fn.constant(vm, symbol_ctor.props.?, "asyncIterator", .{ .symbol = vm.sym_async_iterator });
    try install_fn.constant(vm, symbol_ctor.props.?, "toStringTag", .{ .symbol = vm.sym_to_string_tag });
    try install_fn.constant(vm, symbol_ctor.props.?, "toPrimitive", .{ .symbol = vm.sym_to_primitive });
    try install_fn.constant(vm, symbol_ctor.props.?, "hasInstance", .{ .symbol = vm.sym_has_instance });
    const has_instance = try vm.heap.newBuiltin("[Symbol.hasInstance]", functionHasInstance, null, 1);
    _ = try vm.function_proto.defineSymbolProperty(vm.heap.alloc(), vm.sym_has_instance, .constant(.{ .native_fn = has_instance }));
    try install_fn.constant(vm, symbol_ctor.props.?, "species", .{ .symbol = vm.sym_species });
    try install_fn.constant(vm, symbol_ctor.props.?, "isConcatSpreadable", .{ .symbol = vm.sym_is_concat_spreadable });

    // Default [Symbol.iterator] methods on built-in iterables
    const iter_nf = try vm.heap.newBuiltin("[Symbol.iterator]", defaultSymbolIterator, null, 0);
    _ = try vm.string_proto.defineSymbolProperty(vm.heap.alloc(), vm.sym_iterator, .hidden(.{ .native_fn = iter_nf }));
    _ = try vm.map_proto.defineSymbolProperty(vm.heap.alloc(), vm.sym_iterator, .hidden(.{ .native_fn = iter_nf }));
    _ = try vm.set_proto.defineSymbolProperty(vm.heap.alloc(), vm.sym_iterator, .hidden(.{ .native_fn = iter_nf }));
    _ = try vm.url_search_params_proto.defineSymbolProperty(vm.heap.alloc(), vm.sym_iterator, .hidden(.{ .native_fn = iter_nf }));

    // Binary data & text coding (ArrayBuffer, DataView, TypedArrays, TextEncoder/TextDecoder)
    try binary.install(vm);
    try typed_arrays.install(vm);
    try vm.installArrayIterator();
    try es6_builtins.install(vm, object_ctor);
    try es2024_builtins.install(vm);
}

// ---------------------------------------------------------------------------
// Globals
// ---------------------------------------------------------------------------

fn globalParseInt(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len == 0) return .{ .number = std.math.nan(f64) };
    const s = try vm.valueToString(args[0]);
    const trimmed = bigint.trimWhitespace(s.bytes);
    try vm.chargeText(s.bytes.len - trimmed.len);
    if (trimmed.len == 0) return .{ .number = std.math.nan(f64) };

    var radix: u8 = 10;
    var radix_is_default = true;
    if (args.len >= 2) {
        const r = (Value{ .number = try vm.toNumber(args[1]) }).toInt32();
        if (r != 0) {
            if (r < 2 or r > 36) return .{ .number = std.math.nan(f64) };
            radix = @intCast(r);
            radix_is_default = false;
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

    if ((radix_is_default or radix == 16) and
        slice.len >= 2 and slice[0] == '0' and (slice[1] == 'x' or slice[1] == 'X'))
    {
        radix = 16;
        slice = slice[2..];
    }

    var digits: usize = 0;
    while (digits < slice.len) : (digits += 1) _ = std.fmt.charToDigit(slice[digits], radix) catch break;
    if (digits == 0) return .{ .number = std.math.nan(f64) };
    try vm.chargeText(digits);
    // Decimal digits are read exactly, not accumulated.
    const n = if (radix == 10) numbers.parse(slice[0..digits]) else numbers.parseDigits(slice[0..digits], radix).?;
    return .{ .number = if (neg) -n else n };
}

fn globalParseFloat(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len == 0) return .{ .number = std.math.nan(f64) };
    const s = try vm.valueToString(args[0]);
    const trimmed = bigint.trimWhitespace(s.bytes);
    try vm.chargeText(s.bytes.len - trimmed.len);
    if (trimmed.len == 0) return .{ .number = std.math.nan(f64) };

    var end: usize = 0;
    if (end < trimmed.len and (trimmed[end] == '+' or trimmed[end] == '-')) end += 1;
    var has_digit = false;
    while (end < trimmed.len and trimmed[end] >= '0' and trimmed[end] <= '9') : (end += 1) has_digit = true;
    if (end < trimmed.len and trimmed[end] == '.') {
        end += 1;
        while (end < trimmed.len and trimmed[end] >= '0' and trimmed[end] <= '9') : (end += 1) has_digit = true;
    }
    if (std.mem.startsWith(u8, std.mem.trimStart(u8, trimmed[0..@min(trimmed.len, 1)], "+-"), "I") or
        (trimmed.len > 1 and trimmed[1] == 'I'))
    {
        const unsigned = std.mem.trimStart(u8, trimmed, "+-");
        if (std.mem.startsWith(u8, unsigned, "Infinity") and trimmed.len - unsigned.len <= 1) {
            return .{ .number = if (trimmed[0] == '-') -std.math.inf(f64) else std.math.inf(f64) };
        }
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
    try vm.chargeText(end);
    const parsed = std.fmt.parseFloat(f64, trimmed[0..end]) catch std.math.nan(f64);
    return .{ .number = parsed };
}

fn globalIsNaN(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .{ .bool_val = true };
    return .{ .bool_val = std.math.isNan(try vmFromOpaque(vm_ptr).toNumber(args[0])) };
}

fn globalIsFinite(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    if (args.len == 0) return .{ .bool_val = false };
    return .{ .bool_val = std.math.isFinite(try vmFromOpaque(vm_ptr).toNumber(args[0])) };
}

// ---------------------------------------------------------------------------
// Object
// ---------------------------------------------------------------------------

fn objectCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len > 0 and !args[0].isNullish()) return try vm.toObject(args[0]);
    return .{ .object = try vm.heap.newObject(vm.object_proto) };
}

fn hasOwn(vm: *Vm, target: Value, key: Value) vm_mod.Error!bool {
    if (key == .symbol) {
        return if (objects.props(target)) |pr| try vm.findOwnSymbol(pr, key.symbol) != null else false;
    }
    return try objects.ownProperty(vm, target, (try vm.valueToString(key)).bytes) != null;
}

fn requireObjectCoercible(vm: *Vm, val: Value) vm_mod.Error!void {
    if (val.isNullish()) return vm.throwJsError("TypeError", "Cannot convert undefined or null to object");
}

fn objectHasOwnProperty(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    try requireObjectCoercible(vm, this_val);
    return .{ .bool_val = try hasOwn(vm, this_val, if (args.len > 0) args[0] else .undefined) };
}

fn objectHasOwn(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const target = if (args.len > 0) args[0] else .undefined;
    try requireObjectCoercible(vm, target);
    return .{ .bool_val = try hasOwn(vm, target, if (args.len > 1) args[1] else .undefined) };
}

fn objectPropertyIsEnumerable(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    try requireObjectCoercible(vm, this_val);
    const key = if (args.len > 0) args[0] else .undefined;
    if (key == .symbol) {
        const pr = objects.props(this_val) orelse return .{ .bool_val = false };
        const p = try vm.findOwnSymbol(pr, key.symbol) orelse return .{ .bool_val = false };
        return .{ .bool_val = p.enumerable };
    }
    const p = try objects.ownProperty(vm, this_val, (try vm.valueToString(key)).bytes) orelse return .{ .bool_val = false };
    return .{ .bool_val = p.enumerable };
}

fn objectIsPrototypeOf(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len == 0 or !args[0].isObjectLike()) return .{ .bool_val = false };
    try requireObjectCoercible(vm, this_val);
    const target = objects.props(this_val) orelse return .{ .bool_val = false };
    var cur = objects.protoOf(vm, args[0]);
    while (cur) |p| : (cur = p.proto) {
        try vm.chargeElements(1);
        if (p == target) return .{ .bool_val = true };
    }
    return .{ .bool_val = false };
}

fn objectValueOf(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    return try vmFromOpaque(vm_ptr).toObject(this_val);
}

fn objectToLocaleString(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const to_string = try vm.getNamed(this_val, "toString");
    return try vm.callValue(to_string, this_val, &.{});
}

fn objectIs(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const a = if (args.len > 0) args[0] else .undefined;
    const b = if (args.len > 1) args[1] else .undefined;
    if (a == .number and b == .number and a.number == 0 and b.number == 0) {
        return .{ .bool_val = std.math.signbit(a.number) == std.math.signbit(b.number) };
    }
    if (a == .number) return .{ .bool_val = a.sameValueZero(b) };
    return .{ .bool_val = try vmFromOpaque(vm_ptr).strictEqualsCharged(a, b) };
}

fn objectToString(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    switch (this_val) {
        .undefined => return .{ .string = try vm.heap.newString("[object Undefined]") },
        .null_val => return .{ .string = try vm.heap.newString("[object Null]") },
        else => {},
    }
    const tag_val = try vm.getSymbolProperty(this_val, vm.sym_to_string_tag);
    if (tag_val == .string) {
        const formatted = try std.fmt.allocPrint(vm.backing, "[object {s}]", .{tag_val.string.bytes});
        defer vm.backing.free(formatted);
        return .{ .string = try vm.heap.newString(formatted) };
    }
    const default_tag: []const u8 = switch (this_val) {
        .undefined => "Undefined",
        .null_val => "Null",
        .bool_val => "Boolean",
        .number => "Number",
        .string => "String",
        .symbol => "Symbol",
        .array => "Array",
        .function, .native_fn => "Function",
        .map => "Map",
        .set => "Set",
        .promise => "Promise",
        .regexp => "RegExp",
        .err => "Error",
        .url => "URL",
        .url_search_params => "URLSearchParams",
        .array_buffer, .data_view, .typed_array => "Object",
        .text_encoder => "TextEncoder",
        .text_decoder => "TextDecoder",
        .weak_map => "WeakMap",
        .weak_set => "WeakSet",
        .proxy => "Object",
        .generator => "Generator",
        .async_generator => "AsyncGenerator",
        .bigint => "BigInt",
        .object => |o| if (o.primitive()) |p| switch (p) {
            .bool_val => "Boolean",
            .number => "Number",
            .string => "String",
            else => "Object",
        } else if (o.is_arguments) "Arguments" else "Object",
    };
    const formatted = try std.fmt.allocPrint(vm.backing, "[object {s}]", .{default_tag});
    defer vm.backing.free(formatted);
    return .{ .string = try vm.heap.newString(formatted) };
}

fn objectGetOwnPropertySymbols(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const target = if (args.len > 0) args[0] else .undefined;
    try requireObjectCoercible(vm, target);
    const out = try vm.heap.newArray();
    if (objects.props(target)) |pr| {
        try vm.chargeElements(copy_cost * pr.symbol_props.items.len);
        for (pr.symbol_props.items) |p| try out.items.append(vm.heap.alloc(), .{ .symbol = p.sym });
    }
    return .{ .array = out };
}

fn objectKeys(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const target = if (args.len > 0) args[0] else .undefined;
    try requireObjectCoercible(vm, target);
    const out = try vm.heap.newArray();
    try objects.enumerableKeys(vm, target, out);
    return .{ .array = out };
}

fn objectValues(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const out = try vm.heap.newArray();
    if (args.len == 0) return .{ .array = out };
    switch (args[0]) {
        .object => |o| {
            var props = try vm_mod.OwnProps.init(vm, o);
            defer props.deinit();
            while (try props.next()) |p| {
                if (p.sym != null) break;
                try out.items.append(vm.heap.alloc(), try props.read(p));
            }
        },
        .array => |a| {
            try vm.chargeElements(copy_cost * a.items.items.len);
            for (a.items.items) |it| {
                try out.items.append(vm.heap.alloc(), it);
            }
        },
        .proxy => {
            const keys = try vm.ownKeys(args[0]);
            for (keys.items.items) |k| {
                if (k == .string) {
                    const v = try vm.getProperty(args[0], k);
                    try out.items.append(vm.heap.alloc(), v);
                }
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
    switch (args[0]) {
        .object => |o| {
            var props = try vm_mod.OwnProps.init(vm, o);
            defer props.deinit();
            while (try props.next()) |p| {
                if (p.sym != null) break;
                const v = try props.read(p);
                const pair = try vm.heap.newArray();
                try pair.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(p.key) });
                try pair.items.append(vm.heap.alloc(), v);
                try out.items.append(vm.heap.alloc(), .{ .array = pair });
            }
        },
        .array => |a| {
            var buf: [32]u8 = undefined;
            for (a.items.items, 0..) |it, i| {
                const k = std.fmt.bufPrint(&buf, "{d}", .{i}) catch unreachable;
                const pair = try vm.heap.newArray();
                try pair.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(k) });
                try pair.items.append(vm.heap.alloc(), it);
                try out.items.append(vm.heap.alloc(), .{ .array = pair });
            }
        },
        .proxy => {
            const keys = try vm.ownKeys(args[0]);
            for (keys.items.items) |k| {
                if (k == .string) {
                    const v = try vm.getProperty(args[0], k);
                    const pair = try vm.heap.newArray();
                    try pair.items.append(vm.heap.alloc(), k);
                    try pair.items.append(vm.heap.alloc(), v);
                    try out.items.append(vm.heap.alloc(), .{ .array = pair });
                }
            }
        },
        else => {},
    }
    return .{ .array = out };
}

fn objectFromEntries(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len == 0 or args[0].isNullish()) {
        return vm.throwJsError("TypeError", "Object.fromEntries requires an iterable");
    }
    const obj = try vm.heap.newObject(vm.object_proto);
    switch (args[0]) {
        .array => |arr| {
            // Converting a key can call script that changes `arr`.
            var i: usize = 0;
            while (arr.at(i)) |entry| : (i += 1) try setFromEntry(vm, obj, entry);
        },
        .map => |m| {
            var i: usize = 0;
            while (i < m.entries.items.len) : (i += 1) {
                const e = m.entries.items[i];
                const ks = try vm.valueToString(e.key);
                try vm.storeProp(obj, ks.bytes, e.val);
            }
        },
        .url_search_params => |p| {
            for (p.entries.items) |e| {
                try vm.storeProp(obj, e.key, .{ .string = try vm.heap.newString(e.val) });
            }
        },
        else => {
            const collected = try vm.collectIterable(args[0]);
            for (collected.items.items) |entry| try setFromEntry(vm, obj, entry);
        },
    }
    return .{ .object = obj };
}

fn entryPart(vm: *Vm, entry: *const value.JsObject, name: []const u8) vm_mod.Error!Value {
    return if (try vm.find(entry, name)) |p| p.val else .undefined;
}

fn setFromEntry(vm: *Vm, obj: *value.JsObject, entry: Value) vm_mod.Error!void {
    const k_val: Value, const v_val: Value = switch (entry) {
        .array => |a| .{ a.at(0) orelse .undefined, a.at(1) orelse .undefined },
        .object => |o| .{ try entryPart(vm, o, "0"), try entryPart(vm, o, "1") },
        else => return vm.throwJsError("TypeError", "Iterator value is not an entry object"),
    };
    const ks = try vm.valueToString(k_val);
    try vm.storeProp(obj, ks.bytes, v_val);
}

fn objectAssign(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len == 0 or args[0] != .object) {
        return vm.throwJsError("TypeError", "Object.assign target must be an object");
    }
    const target = args[0].object;
    for (args[1..]) |src| {
        if (src == .object) {
            try vm.copyOwnProps(target, src.object);
        }
    }
    return .{ .object = target };
}

fn objectCreate(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const proto_arg = if (args.len > 0) args[0] else .undefined;
    const proto: ?*value.JsObject = if (proto_arg == .null_val)
        null
    else
        try objects.ensureProps(vm, proto_arg) orelse return vm.throwJsError("TypeError", "Object.create prototype must be an object or null");
    const obj = try vm.heap.newObject(proto);
    const res = Value{ .object = obj };
    if (args.len > 1 and args[1] != .undefined) {
        try es6_builtins.definePropertiesOnTarget(vm, res, args[1]);
    }
    return res;
}

// ---------------------------------------------------------------------------
// Array
// ---------------------------------------------------------------------------

pub fn arrayJoin(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .array) return try arrays.joinOther(vm, try vm.toObject(this_val), if (args.len > 0) args[0] else .undefined);
    const arr = this_val.array;
    const sep: []const u8 = if (args.len > 0 and args[0] != .undefined)
        (try vm.valueToString(args[0])).bytes
    else
        ",";

    var buf: std.ArrayListUnmanaged(u8) = .empty;
    defer buf.deinit(vm.backing);
    try vm.joinArray(&buf, arr, sep);
    return .{ .string = try vm.heap.newString(buf.items) };
}

pub fn arrayToString(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val.isNullish()) return vm.throwJsError("TypeError", "Cannot convert undefined or null to object");
    if (!this_val.isObjectLike()) return try objectToString(vm_ptr, null, this_val, &.{});
    const join = try vm.getNamed(this_val, "join");
    if (join.isCallable()) return try vm.callValue(join, this_val, &.{});
    return try objectToString(vm_ptr, null, this_val, &.{});
}

// ---------------------------------------------------------------------------
// String
// ---------------------------------------------------------------------------

fn stringCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len == 0) return try numbers.wrapIfNew(vm, .{ .string = try vm.heap.newString("") });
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

fn requireString(vm: *Vm, this_val: Value) vm_mod.Error![]const u8 {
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
fn appendText(vm: *Vm, buf: *std.ArrayListUnmanaged(u8), text: []const u8) vm_mod.Error!void {
    if (buf.items.len + text.len > vm.heap.limits.max_string_bytes) return error.StringLimitExceeded;
    try vm.chargeBytes(text.len);
    try buf.appendSlice(vm.backing, text);
}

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
                    try appendText(vm, buf, "$");
                    i += 2;
                    continue;
                },
                '&' => {
                    try appendText(vm, buf, input[m.start..m.end]);
                    i += 2;
                    continue;
                },
                '`' => {
                    try appendText(vm, buf, input[0..m.start]);
                    i += 2;
                    continue;
                },
                '\'' => {
                    try appendText(vm, buf, input[m.end..]);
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
                            try appendText(vm, buf, input[sp.start..sp.end]);
                        }
                        i += adv;
                        continue;
                    }
                },
                else => {},
            }
        }
        try appendText(vm, buf, repl[i..][0..1]);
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
            const maybe_m = try vm.execRegExp(re, s, search_pos);
            const m = maybe_m orelse break;
            matched_any = true;

            try appendText(vm, &buf, s[last_end..m.start]);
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
                try appendText(vm, &buf, cb_str.bytes);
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
        try appendText(vm, &buf, s[last_end..]);
        return .{ .string = try vm.heap.newString(buf.items) };
    }

    const needle = (try vm.valueToString(args[0])).bytes;
    const repl = if (!is_fn) (try vm.valueToString(repl_arg)).bytes else "";

    if (try common.indexOf(vm, s, 0, needle)) |idx| {
        var buf: std.ArrayListUnmanaged(u8) = .empty;
        defer buf.deinit(vm.backing);
        try appendText(vm, &buf, s[0..idx]);
        if (is_fn) {
            const cb_args = [_]Value{
                .{ .string = try vm.heap.newString(needle) },
                .{ .number = @floatFromInt(idx) },
                .{ .string = try vm.heap.newString(s) },
            };
            const cb_res = try vm.callValue(repl_arg, .undefined, &cb_args);
            const cb_str = try vm.valueToString(cb_res);
            try appendText(vm, &buf, cb_str.bytes);
        } else {
            try appendText(vm, &buf, repl);
        }
        try appendText(vm, &buf, s[idx + needle.len ..]);
        return .{ .string = try vm.heap.newString(buf.items) };
    }
    return .{ .string = try vm.heap.newString(s) };
}

fn stringReplaceAll(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try requireString(vm, this_val);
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
                try appendText(vm, &buf, cb_str.bytes);
            } else {
                try appendText(vm, &buf, repl);
            }
            if (pos < s.len) try appendText(vm, &buf, s[pos..][0..1]);
        }
        return .{ .string = try vm.heap.newString(buf.items) };
    }

    var pos: usize = 0;
    while (pos <= s.len) {
        if (try common.indexOf(vm, s, pos, needle)) |idx| {
            try appendText(vm, &buf, s[pos..idx]);
            if (is_fn) {
                const cb_args = [_]Value{
                    .{ .string = try vm.heap.newString(needle) },
                    .{ .number = @floatFromInt(idx) },
                    .{ .string = try vm.heap.newString(s) },
                };
                const cb_res = try vm.callValue(repl_arg, .undefined, &cb_args);
                const cb_str = try vm.valueToString(cb_res);
                try appendText(vm, &buf, cb_str.bytes);
            } else {
                try appendText(vm, &buf, repl);
            }
            pos = idx + needle.len;
        } else {
            try appendText(vm, &buf, s[pos..]);
            break;
        }
    }
    return .{ .string = try vm.heap.newString(buf.items) };
}

fn stringMatch(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try requireString(vm, this_val);
    const re: *value.JsRegExp = if (args.len > 0 and args[0] == .regexp)
        args[0].regexp
    else blk: {
        const pat = if (args.len == 0 or args[0] == .undefined) "" else (try vm.valueToString(args[0])).bytes;
        break :blk try vm.newRegExp(pat, "");
    };

    if (!re.compiled.flags.global) {
        const maybe_m = try vm.execRegExp(re, s, 0);
        const m = maybe_m orelse return .null_val;
        return try buildMatchArray(vm, s, m);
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

fn stringSearch(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try requireString(vm, this_val);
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
    const match_arr = try buildMatchArray(vm, s, m);
    const res = try vm.heap.newObject(vm.object_proto);
    try res.set(vm.heap.alloc(), "value", match_arr);
    try res.set(vm.heap.alloc(), "done", .{ .bool_val = false });
    return .{ .object = res };
}

fn matchAllReturnThis(_: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    return this_val;
}

fn stringMatchAll(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const s = try requireString(vm, this_val);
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

// ---------------------------------------------------------------------------
// Map & Set
// ---------------------------------------------------------------------------

fn mapSetEntryBounded(vm: *Vm, m: *value.JsMap, k: Value, v: Value) vm_mod.Error!void {
    try vm.chargeElements(insert_cost);
    try vm.chargeValueSearch(m.entries.items.len, k);
    m.setBounded(vm.heap.alloc(), k, v, vm.limits.max_collection_entries) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.CollectionLimitExceeded => {
            return vm.throwJsError("RangeError", "Map maximum size exceeded");
        },
    };
}

fn setAddItemBounded(vm: *Vm, s: *value.JsSet, v: Value) vm_mod.Error!void {
    try vm.chargeElements(insert_cost);
    try vm.chargeValueSearch(s.items.items.len, v);
    s.addBounded(vm.heap.alloc(), v, vm.limits.max_collection_entries) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        error.CollectionLimitExceeded => {
            return vm.throwJsError("RangeError", "Set maximum size exceeded");
        },
    };
}

fn insertMapEntryValue(vm: *Vm, m: *value.JsMap, entry: Value) vm_mod.Error!void {
    switch (entry) {
        .array => |a| {
            const k = if (a.items.items.len > 0) a.items.items[0] else .undefined;
            const v = if (a.items.items.len > 1) a.items.items[1] else .undefined;
            try mapSetEntryBounded(vm, m, k, v);
        },
        .object => |o| {
            try mapSetEntryBounded(vm, m, try entryPart(vm, o, "0"), try entryPart(vm, o, "1"));
        },
        else => {
            return vm.throwJsError("TypeError", "Iterator value is not an entry object");
        },
    }
}

fn mapCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const m = try vm.heap.newMap();
    if (args.len == 0 or args[0].isNullish()) return .{ .map = m };
    switch (args[0]) {
        .array => |arr| {
            for (arr.items.items) |entry| {
                try insertMapEntryValue(vm, m, entry);
            }
        },
        .map => |other| {
            for (other.entries.items) |e| {
                try mapSetEntryBounded(vm, m, e.key, e.val);
            }
        },
        .set => |s| {
            for (s.items.items) |entry| {
                try insertMapEntryValue(vm, m, entry);
            }
        },
        .url_search_params => |p| {
            for (p.entries.items) |e| {
                const ks = Value{ .string = try vm.heap.newString(e.key) };
                const vs = Value{ .string = try vm.heap.newString(e.val) };
                try mapSetEntryBounded(vm, m, ks, vs);
            }
        },
        else => {
            const collected = try vm.collectIterable(args[0]);
            for (collected.items.items) |entry| {
                try insertMapEntryValue(vm, m, entry);
            }
        },
    }
    return .{ .map = m };
}

fn mapGet(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .map) return vm.throwJsError("TypeError", "Expected Map receiver");
    const k = if (args.len > 0) args[0] else .undefined;
    try vm.chargeValueSearch(this_val.map.entries.items.len, k);
    return this_val.map.get(k) orelse .undefined;
}

fn mapSet(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .map) return vm.throwJsError("TypeError", "Expected Map receiver");
    const k = if (args.len > 0) args[0] else .undefined;
    const v = if (args.len > 1) args[1] else .undefined;
    try mapSetEntryBounded(vm, this_val.map, k, v);
    return this_val;
}

fn mapHas(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .map) return vm.throwJsError("TypeError", "Expected Map receiver");
    const k = if (args.len > 0) args[0] else .undefined;
    try vm.chargeValueSearch(this_val.map.entries.items.len, k);
    return .{ .bool_val = this_val.map.get(k) != null };
}

fn mapDelete(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .map) return vm.throwJsError("TypeError", "Expected Map receiver");
    const k = if (args.len > 0) args[0] else .undefined;
    try vm.chargeValueSearch(this_val.map.entries.items.len, k);
    try vm.chargeBytes(this_val.map.entries.items.len * @sizeOf(value.MapEntry));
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
    if (args.len == 0 or (args[0] != .function and args[0] != .native_fn)) {
        return vm.throwJsError("TypeError", "Map.prototype.forEach requires a callback");
    }
    const this_arg = if (args.len > 1) args[1] else .undefined;
    var i: usize = 0;
    while (i < this_val.map.entries.items.len) : (i += 1) {
        const e = this_val.map.entries.items[i];
        _ = try vm.callValue(args[0], this_arg, &.{ e.val, e.key, this_val });
    }
    return .undefined;
}

fn mapKeys(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .map) return vm.throwJsError("TypeError", "Expected Map receiver");
    const out = try vm.heap.newArray();
    try vm.chargeElements(copy_cost * this_val.map.entries.items.len);
    for (this_val.map.entries.items) |e| try out.items.append(vm.heap.alloc(), e.key);
    return .{ .array = out };
}

fn mapValues(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .map) return vm.throwJsError("TypeError", "Expected Map receiver");
    const out = try vm.heap.newArray();
    try vm.chargeElements(copy_cost * this_val.map.entries.items.len);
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
    if (args.len == 0 or args[0].isNullish()) return .{ .set = s };
    switch (args[0]) {
        .array => |arr| {
            for (arr.items.items) |it| try setAddItemBounded(vm, s, it);
        },
        .set => |other| {
            for (other.items.items) |it| try setAddItemBounded(vm, s, it);
        },
        .map => |m| {
            for (m.entries.items) |e| {
                const pair = try vm.heap.newArray();
                try pair.items.append(vm.heap.alloc(), e.key);
                try pair.items.append(vm.heap.alloc(), e.val);
                try setAddItemBounded(vm, s, .{ .array = pair });
            }
        },
        .string => |str| {
            for (0..str.bytes.len) |i| {
                const ch = try vm.heap.newString(str.bytes[i .. i + 1]);
                try setAddItemBounded(vm, s, .{ .string = ch });
            }
        },
        .url_search_params => |p| {
            for (p.entries.items) |e| {
                const pair = try vm.heap.newArray();
                try pair.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(e.key) });
                try pair.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(e.val) });
                try setAddItemBounded(vm, s, .{ .array = pair });
            }
        },
        else => {
            const collected = try vm.collectIterable(args[0]);
            for (collected.items.items) |it| try setAddItemBounded(vm, s, it);
        },
    }
    return .{ .set = s };
}

fn setAdd(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .set) return vm.throwJsError("TypeError", "Expected Set receiver");
    const v = if (args.len > 0) args[0] else .undefined;
    try setAddItemBounded(vm, this_val.set, v);
    return this_val;
}

fn setHas(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .set) return vm.throwJsError("TypeError", "Expected Set receiver");
    const v = if (args.len > 0) args[0] else .undefined;
    try vm.chargeValueSearch(this_val.set.items.items.len, v);
    return .{ .bool_val = this_val.set.has(v) };
}

fn setDelete(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .set) return vm.throwJsError("TypeError", "Expected Set receiver");
    const v = if (args.len > 0) args[0] else .undefined;
    try vm.chargeValueSearch(this_val.set.items.items.len, v);
    try vm.chargeBytes(this_val.set.items.items.len * @sizeOf(Value));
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
    if (args.len == 0 or (args[0] != .function and args[0] != .native_fn)) {
        return vm.throwJsError("TypeError", "Set.prototype.forEach requires a callback");
    }
    const this_arg = if (args.len > 1) args[1] else .undefined;
    var i: usize = 0;
    while (i < this_val.set.items.items.len) : (i += 1) {
        const it = this_val.set.items.items[i];
        _ = try vm.callValue(args[0], this_arg, &.{ it, it, this_val });
    }
    return .undefined;
}

fn setValues(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .set) return vm.throwJsError("TypeError", "Expected Set receiver");
    const out = try vm.heap.newArray();
    try vm.chargeElements(copy_cost * this_val.set.items.items.len);
    for (this_val.set.items.items) |it| try out.items.append(vm.heap.alloc(), it);
    return .{ .array = out };
}

fn setEntries(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .set) return vm.throwJsError("TypeError", "Expected Set receiver");
    const out = try vm.heap.newArray();
    for (this_val.set.items.items) |it| {
        const pair = try vm.heap.newArray();
        try pair.items.append(vm.heap.alloc(), it);
        try pair.items.append(vm.heap.alloc(), it);
        try out.items.append(vm.heap.alloc(), .{ .array = pair });
    }
    return .{ .array = out };
}

// ---------------------------------------------------------------------------
// Promise
// ---------------------------------------------------------------------------

fn promiseResolveCb(vm_ptr: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const p: *value.JsPromise = @ptrCast(@alignCast(ctx.?));
    const val = if (args.len > 0) args[0] else .undefined;
    try vm.resolvePromise(p, val);
    return .undefined;
}

fn promiseRejectCb(vm_ptr: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const p: *value.JsPromise = @ptrCast(@alignCast(ctx.?));
    if (p.state != .pending or p.resolving) return .undefined;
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
    const resolve_fn = try vm.heap.newBuiltin("", promiseResolveCb, @ptrCast(p), 1);
    const reject_fn = try vm.heap.newBuiltin("", promiseRejectCb, @ptrCast(p), 1);
    _ = vm.callValue(args[0], .undefined, &.{
        .{ .native_fn = resolve_fn },
        .{ .native_fn = reject_fn },
    }) catch |err| {
        if (err == error.JsException) {
            const exc = vm.thrown orelse .undefined;
            vm.thrown = null;
            if (p.state == .pending and !p.resolving) {
                try vm.settlePromise(p, false, exc);
            }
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

fn collectIterableToArray(vm: *Vm, val: Value) vm_mod.Error!?*value.JsArray {
    return vm.collectIterable(val) catch |err| switch (err) {
        error.JsException => {
            vm.thrown = null;
            return null;
        },
        else => return err,
    };
}

const PromiseAllState = struct {
    out_p: *value.JsPromise,
    results: *value.JsArray,
    remaining: usize,
    settled: bool = false,
};

const PromiseAllSlot = struct {
    state: *PromiseAllState,
    index: usize,
};

fn promiseAllFulfillCb(vm_ptr: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const slot: *PromiseAllSlot = @ptrCast(@alignCast(ctx.?));
    const st = slot.state;
    if (st.settled) return .undefined;
    st.results.items.items[slot.index] = if (args.len > 0) args[0] else .undefined;
    st.remaining -= 1;
    if (st.remaining == 0) {
        st.settled = true;
        try vm.settlePromise(st.out_p, true, .{ .array = st.results });
    }
    return .undefined;
}

fn promiseAllRejectCb(vm_ptr: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const st: *PromiseAllState = @ptrCast(@alignCast(ctx.?));
    if (st.settled) return .undefined;
    st.settled = true;
    const reason = if (args.len > 0) args[0] else .undefined;
    try vm.settlePromise(st.out_p, false, reason);
    return .undefined;
}

fn promiseAll(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const out_p = try vm.heap.newPromise();
    const iterable = if (args.len > 0) args[0] else .undefined;
    const collected = (try collectIterableToArray(vm, iterable)) orelse {
        const err_obj = try vm.heap.newError("TypeError", "Promise.all argument is not iterable");
        try vm.settlePromise(out_p, false, .{ .err = err_obj });
        return .{ .promise = out_p };
    };
    const items = collected.items.items;
    const results = try vm.heap.newArray();
    if (items.len == 0) {
        try vm.settlePromise(out_p, true, .{ .array = results });
        return .{ .promise = out_p };
    }
    try results.items.appendNTimes(vm.heap.alloc(), .undefined, items.len);

    const st = try vm.heap.alloc().create(PromiseAllState);
    st.* = .{
        .out_p = out_p,
        .results = results,
        .remaining = items.len,
        .settled = false,
    };
    const on_rej = try vm.heap.newBuiltin("", promiseAllRejectCb, @ptrCast(st), 1);

    for (items, 0..) |it, idx| {
        const slot = try vm.heap.alloc().create(PromiseAllSlot);
        slot.* = .{ .state = st, .index = idx };
        const on_ful = try vm.heap.newBuiltin("", promiseAllFulfillCb, @ptrCast(slot), 1);
        const p = if (it == .promise) it.promise else blk: {
            const wrapped = try vm.heap.newPromise();
            try vm.settlePromise(wrapped, true, it);
            break :blk wrapped;
        };
        _ = try attachReaction(vm, p, .{ .native_fn = on_ful }, .{ .native_fn = on_rej });
    }
    return .{ .promise = out_p };
}

fn promiseAnyFulfillCb(vm_ptr: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const st: *PromiseAllState = @ptrCast(@alignCast(ctx.?));
    if (st.settled) return .undefined;
    st.settled = true;
    const val = if (args.len > 0) args[0] else .undefined;
    try vm.settlePromise(st.out_p, true, val);
    return .undefined;
}

fn promiseAnyRejectCb(vm_ptr: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const slot: *PromiseAllSlot = @ptrCast(@alignCast(ctx.?));
    const st = slot.state;
    if (st.settled) return .undefined;
    st.results.items.items[slot.index] = if (args.len > 0) args[0] else .undefined;
    st.remaining -= 1;
    if (st.remaining == 0) {
        st.settled = true;
        const agg = try vm.heap.newAggregateError(st.results, "All promises were rejected");
        try vm.settlePromise(st.out_p, false, .{ .err = agg });
    }
    return .undefined;
}

fn promiseAny(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const out_p = try vm.heap.newPromise();
    const iterable = if (args.len > 0) args[0] else .undefined;
    const collected = (try collectIterableToArray(vm, iterable)) orelse {
        const err_obj = try vm.heap.newError("TypeError", "Promise.any argument is not iterable");
        try vm.settlePromise(out_p, false, .{ .err = err_obj });
        return .{ .promise = out_p };
    };
    const items = collected.items.items;
    if (items.len > vm.limits.max_collection_entries) {
        const err_obj = try vm.heap.newError("RangeError", "Promise.any iterable exceeds collection limit");
        try vm.settlePromise(out_p, false, .{ .err = err_obj });
        return .{ .promise = out_p };
    }
    const errors_arr = try vm.heap.newArray();
    if (items.len == 0) {
        const agg = try vm.heap.newAggregateError(errors_arr, "All promises were rejected");
        try vm.settlePromise(out_p, false, .{ .err = agg });
        return .{ .promise = out_p };
    }
    try errors_arr.items.appendNTimes(vm.heap.alloc(), .undefined, items.len);

    const st = try vm.heap.alloc().create(PromiseAllState);
    st.* = .{
        .out_p = out_p,
        .results = errors_arr,
        .remaining = items.len,
        .settled = false,
    };
    const on_ful = try vm.heap.newBuiltin("", promiseAnyFulfillCb, @ptrCast(st), 1);

    for (items, 0..) |it, idx| {
        const slot = try vm.heap.alloc().create(PromiseAllSlot);
        slot.* = .{ .state = st, .index = idx };
        const on_rej = try vm.heap.newBuiltin("", promiseAnyRejectCb, @ptrCast(slot), 1);
        const p = if (it == .promise) it.promise else blk: {
            const wrapped = try vm.heap.newPromise();
            try vm.settlePromise(wrapped, true, it);
            break :blk wrapped;
        };
        _ = try attachReaction(vm, p, .{ .native_fn = on_ful }, .{ .native_fn = on_rej });
    }
    return .{ .promise = out_p };
}

fn promiseAllSettledFulfillCb(vm_ptr: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const slot: *PromiseAllSlot = @ptrCast(@alignCast(ctx.?));
    const st = slot.state;
    const entry = try vm.heap.newObject(vm.object_proto);
    try entry.set(vm.heap.alloc(), "status", .{ .string = try vm.heap.newString("fulfilled") });
    try entry.set(vm.heap.alloc(), "value", if (args.len > 0) args[0] else .undefined);
    st.results.items.items[slot.index] = .{ .object = entry };
    st.remaining -= 1;
    if (st.remaining == 0) {
        try vm.settlePromise(st.out_p, true, .{ .array = st.results });
    }
    return .undefined;
}

fn promiseAllSettledRejectCb(vm_ptr: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const slot: *PromiseAllSlot = @ptrCast(@alignCast(ctx.?));
    const st = slot.state;
    const entry = try vm.heap.newObject(vm.object_proto);
    try entry.set(vm.heap.alloc(), "status", .{ .string = try vm.heap.newString("rejected") });
    try entry.set(vm.heap.alloc(), "reason", if (args.len > 0) args[0] else .undefined);
    st.results.items.items[slot.index] = .{ .object = entry };
    st.remaining -= 1;
    if (st.remaining == 0) {
        try vm.settlePromise(st.out_p, true, .{ .array = st.results });
    }
    return .undefined;
}

fn promiseAllSettled(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const out_p = try vm.heap.newPromise();
    const iterable = if (args.len > 0) args[0] else .undefined;
    const collected = (try collectIterableToArray(vm, iterable)) orelse {
        const err_obj = try vm.heap.newError("TypeError", "Promise.allSettled argument is not iterable");
        try vm.settlePromise(out_p, false, .{ .err = err_obj });
        return .{ .promise = out_p };
    };
    const items = collected.items.items;
    const results = try vm.heap.newArray();
    if (items.len == 0) {
        try vm.settlePromise(out_p, true, .{ .array = results });
        return .{ .promise = out_p };
    }
    try results.items.appendNTimes(vm.heap.alloc(), .undefined, items.len);

    const st = try vm.heap.alloc().create(PromiseAllState);
    st.* = .{
        .out_p = out_p,
        .results = results,
        .remaining = items.len,
        .settled = false,
    };

    for (items, 0..) |it, idx| {
        const slot = try vm.heap.alloc().create(PromiseAllSlot);
        slot.* = .{ .state = st, .index = idx };
        const on_ful = try vm.heap.newBuiltin("", promiseAllSettledFulfillCb, @ptrCast(slot), 1);
        const on_rej = try vm.heap.newBuiltin("", promiseAllSettledRejectCb, @ptrCast(slot), 1);
        const p = if (it == .promise) it.promise else blk: {
            const wrapped = try vm.heap.newPromise();
            try vm.settlePromise(wrapped, true, it);
            break :blk wrapped;
        };
        _ = try attachReaction(vm, p, .{ .native_fn = on_ful }, .{ .native_fn = on_rej });
    }
    return .{ .promise = out_p };
}

fn promiseRace(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const out_p = try vm.heap.newPromise();
    const iterable = if (args.len > 0) args[0] else .undefined;
    const collected = (try collectIterableToArray(vm, iterable)) orelse {
        const err_obj = try vm.heap.newError("TypeError", "Promise.race argument is not iterable");
        try vm.settlePromise(out_p, false, .{ .err = err_obj });
        return .{ .promise = out_p };
    };
    const items = collected.items.items;
    if (items.len == 0) return .{ .promise = out_p };

    const on_ful = try vm.heap.newBuiltin("", promiseResolveCb, @ptrCast(out_p), 1);
    const on_rej = try vm.heap.newBuiltin("", promiseRejectCb, @ptrCast(out_p), 1);
    for (items) |it| {
        const p = if (it == .promise) it.promise else blk: {
            const wrapped = try vm.heap.newPromise();
            try vm.settlePromise(wrapped, true, it);
            break :blk wrapped;
        };
        _ = try attachReaction(vm, p, .{ .native_fn = on_ful }, .{ .native_fn = on_rej });
    }
    return .{ .promise = out_p };
}

fn attachReactionKind(
    vm: *Vm,
    p: *value.JsPromise,
    kind: value.PromiseReactionKind,
    on_ful: Value,
    on_rej: Value,
) vm_mod.Error!Value {
    p.handled = true;
    const next_p = try vm.heap.newPromise();
    const reaction = value.PromiseReaction{
        .kind = kind,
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

fn attachReaction(vm: *Vm, p: *value.JsPromise, on_ful: Value, on_rej: Value) vm_mod.Error!Value {
    return try attachReactionKind(vm, p, .then, on_ful, on_rej);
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
    return try attachReactionKind(vm, this_val.promise, .finally, cb, .undefined);
}

// ---------------------------------------------------------------------------
// Errors & Console
// ---------------------------------------------------------------------------

fn installErrorCause(vm: *Vm, err_obj: *value.JsError, opts: Value) vm_mod.Error!void {
    if (!opts.isObjectLike()) return;
    const cause_key = Value{ .string = try vm.heap.newString("cause") };
    if (try vm.hasProperty(opts, cause_key)) {
        err_obj.cause = try vm.getProperty(opts, cause_key);
    }
}

fn makeError(vm: *Vm, name: []const u8, args: []const Value) vm_mod.Error!Value {
    const msg: []const u8 = if (args.len > 0 and args[0] != .undefined)
        (try vm.valueToString(args[0])).bytes
    else
        "";
    const err_obj = try vm.heap.newError(name, msg);
    if (args.len > 1) {
        try installErrorCause(vm, err_obj, args[1]);
    }
    return .{ .err = err_obj };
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

fn evalErrorCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    return makeError(vmFromOpaque(vm_ptr), "EvalError", args);
}

fn uriErrorCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    return makeError(vmFromOpaque(vm_ptr), "URIError", args);
}

fn aggregateErrorCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const iterable = if (args.len > 0) args[0] else .undefined;
    const errors_arr = (try collectIterableToArray(vm, iterable)) orelse {
        return vm.throwJsError("TypeError", "AggregateError errors argument is not iterable");
    };
    if (errors_arr.items.items.len > vm.limits.max_collection_entries) {
        return vm.throwJsError("RangeError", "AggregateError errors exceeds collection limit");
    }
    const msg: []const u8 = if (args.len > 1 and args[1] != .undefined)
        (try vm.valueToString(args[1])).bytes
    else
        "";
    const err_obj = try vm.heap.newAggregateError(errors_arr, msg);
    if (args.len > 2) {
        try installErrorCause(vm, err_obj, args[2]);
    }
    return .{ .err = err_obj };
}

fn errorToString(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (!this_val.isObjectLike()) return vm.throwJsError("TypeError", "Error.prototype.toString requires an object");
    const name_val = try vm.getNamed(this_val, "name");
    const name = if (name_val == .undefined) "Error" else (try vm.valueToString(name_val)).bytes;
    const message_val = try vm.getNamed(this_val, "message");
    const message = if (message_val == .undefined) "" else (try vm.valueToString(message_val)).bytes;
    const sep = if (name.len > 0 and message.len > 0) ": " else "";
    const text = try std.mem.concat(vm.backing, u8, &.{ name, sep, message });
    defer vm.backing.free(text);
    return .{ .string = try vm.heap.newString(text) };
}

fn consoleLog(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    var line: std.ArrayListUnmanaged(u8) = .empty;
    defer line.deinit(vm.backing);
    for (args, 0..) |a, i| {
        const s = try vm.valueToString(a);
        if (i > 0) try line.append(vm.backing, ' ');
        // A line that takes all the room is not logged.
        const part = s.bytes[0..@min(s.bytes.len, vm.limits.max_console_bytes -| line.items.len)];
        try vm.chargeScan(part.len);
        try line.appendSlice(vm.backing, part);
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

// ---------------------------------------------------------------------------
// URL & URLSearchParams
// ---------------------------------------------------------------------------

fn appendParamChecked(vm: *Vm, p: *value.JsUrlSearchParams, key: []const u8, val: []const u8) vm_mod.Error!void {
    if (p.entries.items.len >= url.MAX_PARAMS) {
        return vm.throwJsError("RangeError", "URLSearchParams parameter limit exceeded");
    }
    try vm.chargeElements(insert_cost);
    try vm.chargeScan(key.len +| val.len);
    try p.entries.append(vm.heap.alloc(), .{
        .key = try vm.heap.alloc().dupe(u8, key),
        .val = try vm.heap.alloc().dupe(u8, val),
    });
}

fn uspCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const p = try vm.heap.newUrlSearchParams();
    if (args.len == 0 or args[0] == .undefined) return .{ .url_search_params = p };

    switch (args[0]) {
        .url_search_params => |src| {
            for (src.entries.items) |e| {
                try appendParamChecked(vm, p, e.key, e.val);
            }
        },
        .array => |arr| {
            // Converting an entry can call script that changes the arrays.
            var i: usize = 0;
            while (arr.at(i)) |pair| : (i += 1) {
                if (pair != .array or pair.array.items.items.len != 2) {
                    return vm.throwJsError("TypeError", "URLSearchParams sequence entry must be a [key, value] pair");
                }
                const k_val, const v_val = pair.array.items.items[0..2].*;
                const k = (try vm.valueToString(k_val)).bytes;
                const v = (try vm.valueToString(v_val)).bytes;
                try appendParamChecked(vm, p, k, v);
            }
        },
        .object => |obj| {
            var props = try vm_mod.OwnProps.init(vm, obj);
            defer props.deinit();
            while (try props.next()) |prop| {
                if (prop.sym != null) break;
                const v = (try vm.valueToString(prop.val)).bytes;
                try appendParamChecked(vm, p, prop.key, v);
            }
        },
        else => {
            const raw = (try vm.valueToString(args[0])).bytes;
            try vm.chargeElements(@min(raw.len, url.MAX_QUERY_BYTES));
            const parsed = url.parseQuery(vm.backing, raw) catch |err| switch (err) {
                error.OutOfMemory => return error.OutOfMemory,
                else => return vm.throwJsError("RangeError", "Invalid or oversized URLSearchParams input"),
            };
            defer url.freeParams(vm.backing, parsed);
            for (parsed) |entry| {
                try appendParamChecked(vm, p, entry.key, entry.val);
            }
        },
    }
    return .{ .url_search_params = p };
}

fn requireUsp(vm: *Vm, this_val: Value) vm_mod.Error!*value.JsUrlSearchParams {
    if (this_val != .url_search_params) return vm.throwJsError("TypeError", "Expected URLSearchParams receiver");
    return this_val.url_search_params;
}

fn uspGet(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const p = try requireUsp(vm, this_val);
    if (args.len == 0) return .null_val;
    const key = (try vm.valueToString(args[0])).bytes;
    try vm.chargeSearch(p.entries.items.len, key.len);
    for (p.entries.items) |e| {
        if (std.mem.eql(u8, e.key, key)) {
            return .{ .string = try vm.heap.newString(e.val) };
        }
    }
    return .null_val;
}

fn uspGetAll(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const p = try requireUsp(vm, this_val);
    const out = try vm.heap.newArray();
    if (args.len == 0) return .{ .array = out };
    const key = (try vm.valueToString(args[0])).bytes;
    try vm.chargeSearch(p.entries.items.len, key.len);
    for (p.entries.items) |e| {
        if (std.mem.eql(u8, e.key, key)) {
            try out.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(e.val) });
        }
    }
    return .{ .array = out };
}

fn uspHas(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const p = try requireUsp(vm, this_val);
    if (args.len == 0) return .{ .bool_val = false };
    const key = (try vm.valueToString(args[0])).bytes;
    const has_val_filter = args.len >= 2 and args[1] != .undefined;
    const val_filter = if (has_val_filter) (try vm.valueToString(args[1])).bytes else "";
    try vm.chargeSearch(p.entries.items.len, key.len + val_filter.len);
    for (p.entries.items) |e| {
        if (std.mem.eql(u8, e.key, key)) {
            if (!has_val_filter or std.mem.eql(u8, e.val, val_filter)) {
                return .{ .bool_val = true };
            }
        }
    }
    return .{ .bool_val = false };
}

fn uspAppend(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const p = try requireUsp(vm, this_val);
    if (args.len < 2) return vm.throwJsError("TypeError", "URLSearchParams.prototype.append requires 2 arguments");
    const k = (try vm.valueToString(args[0])).bytes;
    const v = (try vm.valueToString(args[1])).bytes;
    try appendParamChecked(vm, p, k, v);
    return .undefined;
}

fn uspSet(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const p = try requireUsp(vm, this_val);
    if (args.len < 2) return vm.throwJsError("TypeError", "URLSearchParams.prototype.set requires 2 arguments");
    const k = (try vm.valueToString(args[0])).bytes;
    const v = (try vm.valueToString(args[1])).bytes;
    try vm.chargeSearch(p.entries.items.len, k.len);
    try vm.chargeScan(v.len);
    const owned_v = try vm.heap.alloc().dupe(u8, v);

    var found = false;
    var i: usize = 0;
    while (i < p.entries.items.len) {
        if (std.mem.eql(u8, p.entries.items[i].key, k)) {
            if (!found) {
                p.entries.items[i].val = owned_v;
                found = true;
                i += 1;
            } else {
                _ = p.entries.orderedRemove(i);
            }
        } else {
            i += 1;
        }
    }
    if (!found) {
        try appendParamChecked(vm, p, k, v);
    }
    return .undefined;
}

fn uspDelete(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const p = try requireUsp(vm, this_val);
    if (args.len == 0) return .undefined;
    const k = (try vm.valueToString(args[0])).bytes;
    const has_val_filter = args.len >= 2 and args[1] != .undefined;
    const val_filter = if (has_val_filter) (try vm.valueToString(args[1])).bytes else "";
    try vm.chargeSearch(p.entries.items.len, k.len + val_filter.len);
    var i: usize = 0;
    while (i < p.entries.items.len) {
        if (std.mem.eql(u8, p.entries.items[i].key, k) and
            (!has_val_filter or std.mem.eql(u8, p.entries.items[i].val, val_filter)))
        {
            _ = p.entries.orderedRemove(i);
        } else {
            i += 1;
        }
    }
    return .undefined;
}

fn uspSort(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const p = try requireUsp(vm, this_val);
    const Entry = value.SearchParamEntry;
    // Sort a copy: a budget that runs out on the way leaves the entries as they were.
    const sorted = try vm.backing.dupe(Entry, p.entries.items);
    defer vm.backing.free(sorted);
    const scratch = try vm.backing.alloc(Entry, sorted.len);
    defer vm.backing.free(scratch);
    try common.mergeSort(Entry, sorted, scratch, struct {
        vm: *Vm,

        pub fn outOfOrder(self: @This(), a: Entry, b: Entry) vm_mod.Error!bool {
            try self.vm.chargeElements(4);
            return try self.vm.orderText(a.key, b.key) == .gt;
        }
    }{ .vm = vm });
    @memcpy(p.entries.items, sorted);
    return .undefined;
}

fn uspKeys(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const p = try requireUsp(vm, this_val);
    const out = try vm.heap.newArray();
    for (p.entries.items) |e| {
        try out.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(e.key) });
    }
    return .{ .array = out };
}

fn uspValues(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const p = try requireUsp(vm, this_val);
    const out = try vm.heap.newArray();
    for (p.entries.items) |e| {
        try out.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(e.val) });
    }
    return .{ .array = out };
}

fn uspEntries(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const p = try requireUsp(vm, this_val);
    const out = try vm.heap.newArray();
    for (p.entries.items) |e| {
        const pair = try vm.heap.newArray();
        try pair.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(e.key) });
        try pair.items.append(vm.heap.alloc(), .{ .string = try vm.heap.newString(e.val) });
        try out.items.append(vm.heap.alloc(), .{ .array = pair });
    }
    return .{ .array = out };
}

fn uspForEach(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const p = try requireUsp(vm, this_val);
    if (args.len == 0) return vm.throwJsError("TypeError", "URLSearchParams.prototype.forEach requires a callback");
    var i: usize = 0;
    while (i < p.entries.items.len) : (i += 1) {
        const e = p.entries.items[i];
        _ = try vm.callValue(args[0], .undefined, &.{
            .{ .string = try vm.heap.newString(e.val) },
            .{ .string = try vm.heap.newString(e.key) },
            this_val,
        });
    }
    return .undefined;
}

fn uspToString(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const p = try requireUsp(vm, this_val);
    const formatted = try p.formatAlloc(vm.backing);
    defer vm.backing.free(formatted);
    return .{ .string = try vm.heap.newString(formatted) };
}

fn chargeUrl(vm: *Vm, text: []const u8) vm_mod.Error!void {
    try vm.chargeScan(text.len);
    try vm.chargeElements(@min(text.len, url.MAX_URL_BYTES));
}

fn urlCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len == 0) return vm.throwJsError("TypeError", "URL constructor requires at least 1 argument");
    const input = (try vm.valueToString(args[0])).bytes;

    var base_parsed: ?url.ParsedUrl = null;
    defer if (base_parsed) |*bp| bp.deinit(vm.backing);

    if (args.len >= 2 and args[1] != .undefined) {
        const base_str = (try vm.valueToString(args[1])).bytes;
        try chargeUrl(vm, base_str);
        base_parsed = url.parseUrl(vm.backing, base_str, null) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return vm.throwJsError("TypeError", "Invalid base URL"),
        };
    }

    try chargeUrl(vm, input);
    var parsed = url.parseUrl(vm.backing, input, if (base_parsed) |*bp| bp else null) catch |err| switch (err) {
        error.OutOfMemory => return error.OutOfMemory,
        else => return vm.throwJsError("TypeError", "Invalid URL"),
    };
    defer parsed.deinit(vm.backing);

    const params = try vm.heap.newUrlSearchParams();
    if (parsed.search.len > 0) {
        try vm.chargeElements(parsed.search.len);
        const qp = url.parseQuery(vm.backing, parsed.search) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            else => return vm.throwJsError("RangeError", "URL query exceeds budget"),
        };
        defer url.freeParams(vm.backing, qp);
        for (qp) |entry| {
            try appendParamChecked(vm, params, entry.key, entry.val);
        }
    }

    const u = try vm.heap.newUrl(&parsed, params);
    return .{ .url = u };
}

fn urlToString(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .url) return vm.throwJsError("TypeError", "Expected URL receiver");
    const href = try this_val.url.formatHrefAlloc(vm.backing);
    defer vm.backing.free(href);
    return .{ .string = try vm.heap.newString(href) };
}

// ---------------------------------------------------------------------------
// Date (deterministic virtual-clock hook)
// ---------------------------------------------------------------------------

fn dateNow(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    return .{ .number = @floatFromInt(vm.virtual_now_ms) };
}

// ---------------------------------------------------------------------------
// Symbol & Default Iterators
// ---------------------------------------------------------------------------

fn symbolCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const desc: ?[]const u8 = if (args.len > 0 and args[0] != .undefined)
        (try vm.valueToString(args[0])).bytes
    else
        null;
    return .{ .symbol = try vm.heap.newSymbol(desc) };
}

fn symbolFor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const key_val = if (args.len > 0) args[0] else .undefined;
    const key = (try vm.valueToString(key_val)).bytes;
    try vm.chargeSearch(vm.symbol_registry.items.len, key.len);
    for (vm.symbol_registry.items) |entry| {
        if (std.mem.eql(u8, entry.key, key)) {
            return .{ .symbol = entry.sym };
        }
    }
    const sym = try vm.heap.newSymbol(key);
    const key_copy = try vm.heap.alloc().dupe(u8, key);
    try vm.symbol_registry.append(vm.backing, .{ .key = key_copy, .sym = sym });
    return .{ .symbol = sym };
}

fn symbolKeyFor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (args.len == 0 or args[0] != .symbol) {
        return vm.throwJsError("TypeError", "Symbol.keyFor requires a symbol");
    }
    const target = args[0].symbol;
    try vm.chargeSearch(vm.symbol_registry.items.len, 0);
    for (vm.symbol_registry.items) |entry| {
        if (entry.sym.id == target.id) {
            return .{ .string = try vm.heap.newString(entry.key) };
        }
    }
    return .undefined;
}

fn symbolToString(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .symbol) {
        return vm.throwJsError("TypeError", "Symbol.prototype.toString requires a symbol");
    }
    const formatted = try this_val.symbol.formatAlloc(vm.backing);
    defer vm.backing.free(formatted);
    return .{ .string = try vm.heap.newString(formatted) };
}

fn symbolValueOf(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val != .symbol) {
        return vm.throwJsError("TypeError", "Symbol.prototype.valueOf requires a symbol");
    }
    return this_val;
}

fn defaultSymbolIterator(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (this_val == .object) return try vm.makeArrayIterator(try listFromArrayLike(vm, this_val));
    const arr = try vm.collectIterable(this_val);
    return try vm.makeArrayIterator(arr);
}

/// ECMA-262 `CreateListFromArrayLike`, as a new array.
pub fn listFromArrayLike(vm: *Vm, val: Value) vm_mod.Error!*value.JsArray {
    const out = try vm.heap.newArray();
    if (val == .array and val.array.isDense()) {
        vm.noteElements(val.array.items.items.len);
        try out.items.appendSlice(vm.heap.alloc(), val.array.items.items);
        return out;
    }
    const n = try vm.toIntegerOrInfinity(try vm.getNamed(val, "length"));
    if (n > @as(f64, @floatFromInt(vm.limits.max_collection_entries))) return error.HeapLimitExceeded;
    for (0..value.saturatingInt(usize, n)) |i| {
        if (vm.instruction_count >= vm.limits.max_instructions) return error.InstructionLimitExceeded;
        vm.instruction_count += 1;
        try out.items.append(vm.heap.alloc(), try vm.getProperty(val, .{ .number = @floatFromInt(i) }));
    }
    return out;
}

/// `Function("...")` compiles text into code. Pages have no other way to do that
/// here: there is no `eval`, and no policy setting that could allow it.
fn functionCtor(vm_ptr: *anyopaque, _: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
    return vmFromOpaque(vm_ptr).throwJsError("EvalError", "Code generation from strings is not allowed");
}

fn functionToString(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (!this_val.isCallable()) return vm.throwJsError("TypeError", "Function.prototype.toString requires a function");
    if (this_val == .function) {
        const source = vm.chunks.items[this_val.function.chunk_index].source;
        if (source.len > 0) return .{ .string = try vm.heap.newString(source) };
    }
    const name = switch (this_val) {
        .function => |f| f.name,
        .native_fn => |nf| nf.name,
        else => "",
    };
    const text = try std.fmt.allocPrint(vm.backing, "function {s}() {{ [native code] }}", .{name});
    defer vm.backing.free(text);
    return .{ .string = try vm.heap.newString(text) };
}

const BoundFunction = struct {
    target: Value,
    this_val: Value,
    args: []const Value,
};

fn functionBind(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    if (!this_val.isCallable()) return vm.throwJsError("TypeError", "Function.prototype.bind requires a function");
    const alloc = vm.heap.alloc();
    const bound = try alloc.create(BoundFunction);
    bound.* = .{
        .target = this_val,
        .this_val = if (args.len > 0) args[0] else .undefined,
        .args = if (args.len > 1) try alloc.dupe(Value, args[1..]) else &.{},
    };
    const length = (try vm.getNamed(this_val, "length"));
    const name = try vm.getNamed(this_val, "name");
    const full_name = try std.mem.concat(vm.backing, u8, &.{ "bound ", if (name == .string) name.string.bytes else "" });
    defer vm.backing.free(full_name);
    const nf = try vm.heap.newBuiltin(full_name, callBound, @ptrCast(bound), 0);
    if (length == .number) nf.length = value.saturatingInt(u8, length.number - @as(f64, @floatFromInt(bound.args.len)));
    nf.is_constructor = this_val.isConstructor();
    return .{ .native_fn = nf };
}

/// What a function made by `bind` calls.
pub fn boundTarget(func: Value) ?Value {
    if (func != .native_fn or func.native_fn.func != &callBound) return null;
    const bound: *const BoundFunction = @ptrCast(@alignCast(func.native_fn.ctx.?));
    return bound.target;
}

pub fn functionHasInstance(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    return .{ .bool_val = try vmFromOpaque(vm_ptr).ordinaryHasInstance(this_val, if (args.len > 0) args[0] else .undefined) };
}

fn callBound(vm_ptr: *anyopaque, ctx: ?*anyopaque, _: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const bound: *const BoundFunction = @ptrCast(@alignCast(ctx.?));
    const all_args = try std.mem.concat(vm.backing, Value, &.{ bound.args, args });
    defer vm.backing.free(all_args);
    try vm.chargeElements(all_args.len);
    if (vm.in_construct_call) return try vm.constructValue(bound.target, all_args);
    return try vm.callValue(bound.target, bound.this_val, all_args);
}

fn functionCall(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const recv = if (args.len > 0) args[0] else .undefined;
    const call_args = if (args.len > 1) args[1..] else &[_]Value{};
    return try vm.callValue(this_val, recv, call_args);
}

fn functionApply(vm_ptr: *anyopaque, _: ?*anyopaque, this_val: Value, args: []const Value) anyerror!Value {
    const vm = vmFromOpaque(vm_ptr);
    const recv = if (args.len > 0) args[0] else .undefined;
    if (args.len <= 1 or args[1].isNullish()) {
        return try vm.callValue(this_val, recv, &.{});
    }
    if (!args[1].isObjectLike()) return vm.throwJsError("TypeError", "CreateListFromArrayLike called on non-object");
    // The callee can change an array while it still reads its arguments.
    const list = try listFromArrayLike(vm, args[1]);
    return try vm.callValue(this_val, recv, list.items.items);
}
