//! Budgeted stack-based ES2020+ bytecode VM.
//!
//! Enforces fail-closed budgets (`max_instructions`, `max_call_depth`,
//! `max_heap_objects`, `max_string_bytes`, `max_microtasks`), supports
//! lexical closures, prototype chains, `try`/`catch`/`finally` unwinding,
//! `Promise` microtask queue draining, `console.log` capture, and host bindings.

const std = @import("std");
const lexer = @import("lexer.zig");
const parser = @import("parser.zig");
const compiler = @import("compiler.zig");
const value = @import("value.zig");
const builtins = @import("builtins.zig");
const regexp = @import("regexp.zig");
const url = @import("url.zig");
const bigint = @import("bigint.zig");
const es2024_builtins = @import("es2024_builtins.zig");

pub const Value = value.Value;

pub const Limits = struct {
    max_instructions: usize = 500_000,
    max_call_depth: usize = 64,
    max_stack_size: usize = 4096,
    max_microtasks: usize = 1024,
    max_microtask_depth: usize = 64,
    max_collection_entries: usize = 16_384,
    max_unhandled_rejections: usize = 256,
    max_console_bytes: usize = 256 * 1024,
    max_json_depth: usize = 64,
    max_json_bytes: usize = 2 * 1024 * 1024,
    initial_now_ms: i64 = 0,
    heap: value.HeapLimits = .{},
    parser: parser.Limits = .{},
    regexp: regexp.ExecLimits = .{},
};

pub const Error = parser.Error || compiler.Error || value.HeapError || error{
    InstructionLimitExceeded,
    CallDepthExceeded,
    StackOverflow,
    StackUnderflow,
    MicrotaskLimitExceeded,
    RegExpBudgetExceeded,
    JsException,
};

const TryHandler = struct {
    catch_ip: u32,
    stack_height: usize,
    env: *value.Env,
};

pub const Microtask = struct {
    reaction: value.PromiseReaction,
    fulfilled: bool,
    arg: Value,
    depth: usize = 0,
};

pub const SymbolRegistryEntry = struct {
    key: []const u8,
    sym: *value.JsSymbol,
};

const AsyncResumeMode = enum {
    start,
    resume_ok,
    resume_err,
};

pub const PrimitiveHint = enum { default, number, string };

/// Arrays currently being stringified, innermost first.
const ArrayStringFrame = struct {
    arr: *const value.JsArray,
    depth: usize,
    parent: ?*const ArrayStringFrame,
};

const max_array_string_depth = 256;

const ArrayIterState = struct {
    arr: *value.JsArray,
    index: usize = 0,
};

pub const Vm = struct {
    backing: std.mem.Allocator,
    limits: Limits,
    heap: value.Heap,
    global_env: *value.Env,
    chunks: std.ArrayListUnmanaged(compiler.Chunk) = .empty,
    /// Keeps compiled unit arenas alive for the lifetime of the VM so closures stay valid.
    units: std.ArrayListUnmanaged(compiler.CompiledUnit) = .empty,
    stack: std.ArrayListUnmanaged(Value) = .empty,
    microtasks: std.ArrayListUnmanaged(Microtask) = .empty,
    symbol_registry: std.ArrayListUnmanaged(SymbolRegistryEntry) = .empty,
    rejected_promises: std.ArrayListUnmanaged(*value.JsPromise) = .empty,
    unhandled_rejections: std.ArrayListUnmanaged(Value) = .empty,
    draining_microtasks: bool = false,
    current_microtask_depth: usize = 0,
    console_buf: std.ArrayListUnmanaged(u8) = .empty,
    instruction_count: usize = 0,
    call_depth: usize = 0,
    virtual_now_ms: i64 = 0,
    thrown: ?Value = null,
    in_construct_call: bool = false,
    array_string_frame: ?*const ArrayStringFrame = null,
    array_proto: *value.JsObject,
    string_proto: *value.JsObject,
    map_proto: *value.JsObject,
    set_proto: *value.JsObject,
    weak_map_proto: *value.JsObject,
    weak_set_proto: *value.JsObject,
    generator_proto: *value.JsObject,
    async_generator_proto: *value.JsObject,
    bigint_proto: *value.JsObject,
    promise_proto: *value.JsObject,
    regexp_proto: *value.JsObject,
    url_proto: *value.JsObject,
    url_search_params_proto: *value.JsObject,
    object_proto: *value.JsObject,
    function_proto: *value.JsObject,
    symbol_proto: *value.JsObject,
    array_buffer_proto: *value.JsObject,
    data_view_proto: *value.JsObject,
    typed_array_proto: *value.JsObject,
    uint8_array_proto: *value.JsObject,
    uint8_clamped_array_proto: *value.JsObject,
    int32_array_proto: *value.JsObject,
    float32_array_proto: *value.JsObject,
    float64_array_proto: *value.JsObject,
    text_encoder_proto: *value.JsObject,
    text_decoder_proto: *value.JsObject,
    error_proto: *value.JsObject,
    type_error_proto: *value.JsObject,
    range_error_proto: *value.JsObject,
    reference_error_proto: *value.JsObject,
    syntax_error_proto: *value.JsObject,
    aggregate_error_proto: *value.JsObject,
    sym_iterator: *value.JsSymbol,
    sym_async_iterator: *value.JsSymbol,
    sym_to_string_tag: *value.JsSymbol,
    sym_to_primitive: *value.JsSymbol,

    pub fn init(backing: std.mem.Allocator, limits: Limits) Error!Vm {
        var heap = value.Heap.init(backing, limits.heap);
        var heap_moved = false;
        errdefer if (!heap_moved) heap.deinit();

        const global_env = try heap.newEnv(null);
        const object_proto = try heap.newObject(null);
        const function_proto = try heap.newObject(object_proto);
        const array_proto = try heap.newObject(object_proto);
        const string_proto = try heap.newObject(object_proto);
        const map_proto = try heap.newObject(object_proto);
        const set_proto = try heap.newObject(object_proto);
        const weak_map_proto = try heap.newObject(object_proto);
        const weak_set_proto = try heap.newObject(object_proto);
        const generator_proto = try heap.newObject(object_proto);
        const async_generator_proto = try heap.newObject(object_proto);
        const bigint_proto = try heap.newObject(object_proto);
        const promise_proto = try heap.newObject(object_proto);
        const regexp_proto = try heap.newObject(object_proto);
        const url_proto = try heap.newObject(object_proto);
        const url_search_params_proto = try heap.newObject(object_proto);
        const symbol_proto = try heap.newObject(object_proto);
        const array_buffer_proto = try heap.newObject(object_proto);
        const data_view_proto = try heap.newObject(object_proto);
        const typed_array_proto = try heap.newObject(object_proto);
        const uint8_array_proto = try heap.newObject(typed_array_proto);
        const uint8_clamped_array_proto = try heap.newObject(typed_array_proto);
        const int32_array_proto = try heap.newObject(typed_array_proto);
        const float32_array_proto = try heap.newObject(typed_array_proto);
        const float64_array_proto = try heap.newObject(typed_array_proto);
        const text_encoder_proto = try heap.newObject(object_proto);
        const text_decoder_proto = try heap.newObject(object_proto);
        const error_proto = try heap.newObject(object_proto);
        const type_error_proto = try heap.newObject(error_proto);
        const range_error_proto = try heap.newObject(error_proto);
        const reference_error_proto = try heap.newObject(error_proto);
        const syntax_error_proto = try heap.newObject(error_proto);
        const aggregate_error_proto = try heap.newObject(error_proto);
        const sym_iterator = try heap.newSymbol("Symbol.iterator");
        const sym_async_iterator = try heap.newSymbol("Symbol.asyncIterator");
        const sym_to_string_tag = try heap.newSymbol("Symbol.toStringTag");
        const sym_to_primitive = try heap.newSymbol("Symbol.toPrimitive");

        var vm = Vm{
            .backing = backing,
            .limits = limits,
            .heap = heap,
            .global_env = global_env,
            .virtual_now_ms = limits.initial_now_ms,
            .array_proto = array_proto,
            .string_proto = string_proto,
            .map_proto = map_proto,
            .set_proto = set_proto,
            .weak_map_proto = weak_map_proto,
            .weak_set_proto = weak_set_proto,
            .generator_proto = generator_proto,
            .async_generator_proto = async_generator_proto,
            .bigint_proto = bigint_proto,
            .promise_proto = promise_proto,
            .regexp_proto = regexp_proto,
            .url_proto = url_proto,
            .url_search_params_proto = url_search_params_proto,
            .object_proto = object_proto,
            .function_proto = function_proto,
            .symbol_proto = symbol_proto,
            .array_buffer_proto = array_buffer_proto,
            .data_view_proto = data_view_proto,
            .typed_array_proto = typed_array_proto,
            .uint8_array_proto = uint8_array_proto,
            .uint8_clamped_array_proto = uint8_clamped_array_proto,
            .int32_array_proto = int32_array_proto,
            .float32_array_proto = float32_array_proto,
            .float64_array_proto = float64_array_proto,
            .text_encoder_proto = text_encoder_proto,
            .text_decoder_proto = text_decoder_proto,
            .error_proto = error_proto,
            .type_error_proto = type_error_proto,
            .range_error_proto = range_error_proto,
            .reference_error_proto = reference_error_proto,
            .syntax_error_proto = syntax_error_proto,
            .aggregate_error_proto = aggregate_error_proto,
            .sym_iterator = sym_iterator,
            .sym_async_iterator = sym_async_iterator,
            .sym_to_string_tag = sym_to_string_tag,
            .sym_to_primitive = sym_to_primitive,
        };
        heap_moved = true;
        errdefer vm.deinit();

        try builtins.install(&vm);
        return vm;
    }

    pub fn deinit(self: *Vm) void {
        self.console_buf.deinit(self.backing);
        self.unhandled_rejections.deinit(self.backing);
        self.rejected_promises.deinit(self.backing);
        self.symbol_registry.deinit(self.backing);
        self.microtasks.deinit(self.backing);
        self.stack.deinit(self.backing);
        self.chunks.deinit(self.backing);
        for (self.units.items) |*u| u.deinit();
        self.units.deinit(self.backing);
        self.heap.deinit();
        self.* = undefined;
    }

    pub fn resetInstructionCount(self: *Vm) void {
        self.instruction_count = 0;
    }

    pub fn setNowMs(self: *Vm, ms: i64) void {
        self.virtual_now_ms = ms;
    }

    pub fn advanceNowMs(self: *Vm, delta_ms: i64) void {
        self.virtual_now_ms +|= delta_ms;
    }

    pub fn nowMs(self: *const Vm) i64 {
        return self.virtual_now_ms;
    }

    pub fn consoleOutput(self: *const Vm) []const u8 {
        return self.console_buf.items;
    }

    pub fn appendConsoleLine(self: *Vm, line: []const u8) Error!void {
        if (self.console_buf.items.len + line.len + 1 > self.limits.max_console_bytes) return;
        if (self.console_buf.items.len > 0) {
            try self.console_buf.append(self.backing, '\n');
        }
        try self.console_buf.appendSlice(self.backing, line);
    }

    pub fn setGlobal(self: *Vm, name: []const u8, val: Value) Error!void {
        try self.global_env.define(self.heap.alloc(), name, val, false);
    }

    pub fn getGlobal(self: *const Vm, name: []const u8) ?Value {
        return self.global_env.get(name);
    }

    pub fn defineHostFn(
        self: *Vm,
        name: []const u8,
        ctx: ?*anyopaque,
        func: value.NativeFnPtr,
    ) Error!void {
        const nf = try self.heap.newNativeFn(name, func, ctx);
        try self.setGlobal(name, .{ .native_fn = nf });
    }

    pub fn throwJsError(self: *Vm, name: []const u8, message: []const u8) Error {
        const e = self.heap.newError(name, message) catch |err| return err;
        self.thrown = .{ .err = e };
        return error.JsException;
    }

    pub fn eval(self: *Vm, source: []const u8) Error!Value {
        var prog = try parser.parse(self.backing, source, self.limits.parser);
        defer prog.deinit();

        var unit = try compiler.compile(self.backing, &prog);
        var unit_owned = false;
        errdefer if (!unit_owned) unit.deinit();

        const base_chunk: u32 = @intCast(self.chunks.items.len);
        // Relocate chunk indices inside FuncProto constants.
        for (unit.chunks) |*ch| {
            for (ch.consts) |*c| {
                if (c.* == .func_proto) {
                    c.func_proto.chunk_index += base_chunk;
                }
            }
            try self.chunks.append(self.backing, ch.*);
        }
        try self.units.append(self.backing, unit);
        unit_owned = true;

        self.thrown = null;
        return try self.runChunk(base_chunk, self.global_env, .undefined, null);
    }

    fn push(self: *Vm, val: Value) Error!void {
        if (self.stack.items.len >= self.limits.max_stack_size) return error.StackOverflow;
        try self.stack.append(self.backing, val);
    }

    fn pop(self: *Vm) Error!Value {
        if (self.stack.items.len == 0) return error.StackUnderflow;
        return self.stack.pop().?;
    }

    fn peek(self: *const Vm) Error!Value {
        if (self.stack.items.len == 0) return error.StackUnderflow;
        return self.stack.items[self.stack.items.len - 1];
    }

    pub fn typedArrayProtoForKind(self: *const Vm, kind: value.TypedArrayKind) *value.JsObject {
        return switch (kind) {
            .uint8 => self.uint8_array_proto,
            .uint8_clamped => self.uint8_clamped_array_proto,
            .int32 => self.int32_array_proto,
            .float32 => self.float32_array_proto,
            .float64 => self.float64_array_proto,
        };
    }

    pub fn valueToString(self: *Vm, val: Value) Error!*value.JsString {
        if (val == .string) return val.string;
        if (val == .symbol) return self.throwJsError("TypeError", "Cannot convert a Symbol value to a string");
        if (val == .array) {
            var out: std.ArrayListUnmanaged(u8) = .empty;
            defer out.deinit(self.backing);
            try self.joinArray(&out, val.array, ",");
            return try self.heap.newString(out.items);
        }
        try self.chargeBigIntFormat(val);
        const formatted = try val.formatAlloc(self.backing);
        defer self.backing.free(formatted);
        return try self.heap.newString(formatted);
    }

    /// Append the elements of `arr` to `out`, each converted with `ToString`. An
    /// array nested inside itself contributes nothing, also when the inner join
    /// is started by an element's own conversion method.
    pub fn joinArray(
        self: *Vm,
        out: *std.ArrayListUnmanaged(u8),
        arr: *const value.JsArray,
        sep: []const u8,
    ) Error!void {
        const parent = self.array_string_frame;
        const depth = if (parent) |p| p.depth + 1 else 0;
        if (depth >= max_array_string_depth) {
            return self.throwJsError("RangeError", "Array nesting is too deep to convert to a string");
        }
        var cur = parent;
        while (cur) |f| : (cur = f.parent) {
            if (f.arr == arr) return;
        }
        const frame = ArrayStringFrame{ .arr = arr, .depth = depth, .parent = parent };
        self.array_string_frame = &frame;
        defer self.array_string_frame = parent;

        // Conversion methods can resize `arr`: the length is read once, up front,
        // and elements removed since then read as undefined.
        const len = arr.items.items.len;
        for (0..len) |i| {
            if (i > 0) try out.appendSlice(self.backing, sep);
            if (out.items.len > self.heap.limits.max_string_bytes) return error.StringLimitExceeded;
            const item = if (i < arr.items.items.len) arr.items.items[i] else .undefined;
            if (item.isNullish()) continue;
            if (item == .array and self.hasDefaultArrayToString(item.array)) {
                try self.joinArray(out, item.array, ",");
                continue;
            }
            const prim = try self.toPrimitive(item, .string);
            if (prim == .symbol) return self.throwJsError("TypeError", "Cannot convert a Symbol value to a string");
            try self.chargeBigIntFormat(prim);
            const part = try prim.formatAlloc(self.backing);
            defer self.backing.free(part);
            try out.appendSlice(self.backing, part);
        }
    }

    /// Whether `ToString` of `arr` is the built-in comma join, with no user override.
    fn hasDefaultArrayToString(self: *const Vm, arr: *const value.JsArray) bool {
        if (arr.props) |pr| {
            if (pr.getOwnProp("toString") != null or pr.getOwnProp("join") != null) return false;
            if (pr.getSymbolProp(self.sym_to_primitive) != null) return false;
        }
        if (self.array_proto.getSymbolProp(self.sym_to_primitive) != null) return false;
        const to_string = self.array_proto.get("toString") orelse return false;
        const join = self.array_proto.get("join") orelse return false;
        return to_string == .native_fn and to_string.native_fn.func == &builtins.arrayToString and
            join == .native_fn and join.native_fn.func == &builtins.arrayJoin;
    }

    /// Charge size-dependent BigInt work against the instruction budget. Call
    /// before doing the work, so an over-budget operation never runs.
    pub fn chargeBigInt(self: *Vm, units: usize) Error!void {
        if (units > self.limits.max_instructions -| self.instruction_count) {
            self.instruction_count = @max(self.instruction_count, self.limits.max_instructions);
            return error.InstructionLimitExceeded;
        }
        self.instruction_count += units;
    }

    fn chargeBigIntFormat(self: *Vm, val: Value) Error!void {
        const bi = bigIntData(val) orelse return;
        try self.chargeBigInt(bigint.toStringCost(bi, 10));
    }

    /// The BigInt held by a primitive or by a wrapper object (`Object(1n)`).
    pub fn bigIntData(val: Value) ?*value.JsBigInt {
        return switch (val) {
            .bigint => |b| b,
            .object => |o| o.bigint_data,
            else => null,
        };
    }

    /// ECMA-262 `ToPrimitive`.
    pub fn toPrimitive(self: *Vm, val: Value, hint: PrimitiveHint) Error!Value {
        if (!val.isObjectLike()) return val;
        const exotic = try self.getProperty(val, .{ .symbol = self.sym_to_primitive });
        if (!exotic.isNullish()) {
            if (!exotic.isCallable()) {
                return self.throwJsError("TypeError", "Symbol.toPrimitive is not a function");
            }
            const hint_arg = Value{ .string = try self.heap.newString(@tagName(hint)) };
            const res = try self.callValue(exotic, val, &.{hint_arg});
            if (!res.isObjectLike()) return res;
            return self.throwJsError("TypeError", "Cannot convert object to primitive value");
        }
        const order: [2][]const u8 = if (hint == .string)
            .{ "toString", "valueOf" }
        else
            .{ "valueOf", "toString" };
        for (order) |name| {
            const method = try self.getProperty(val, .{ .string = try self.heap.newString(name) });
            if (!method.isCallable()) continue;
            const res = try self.callValue(method, val, &.{});
            if (!res.isObjectLike()) return res;
        }
        return self.throwJsError("TypeError", "Cannot convert object to primitive value");
    }

    fn arrayIterNext(vm_opaque: *anyopaque, ctx: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
        const vm: *Vm = @ptrCast(@alignCast(vm_opaque));
        const st: *ArrayIterState = @ptrCast(@alignCast(ctx.?));
        const res = try vm.heap.newObject(vm.object_proto);
        if (st.index >= st.arr.items.items.len) {
            try res.set(vm.heap.alloc(), "value", .undefined);
            try res.set(vm.heap.alloc(), "done", .{ .bool_val = true });
        } else {
            const v = st.arr.items.items[st.index];
            st.index += 1;
            try res.set(vm.heap.alloc(), "value", v);
            try res.set(vm.heap.alloc(), "done", .{ .bool_val = false });
        }
        return .{ .object = res };
    }

    fn returnThis(_: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
        return this_val;
    }

    pub fn makeArrayIterator(self: *Vm, arr: *value.JsArray) Error!Value {
        const st = try self.heap.alloc().create(ArrayIterState);
        st.* = .{ .arr = arr, .index = 0 };
        const iter_obj = try self.heap.newObject(self.object_proto);
        const next_fn = try self.heap.newNativeFn("next", arrayIterNext, st);
        try iter_obj.set(self.heap.alloc(), "next", .{ .native_fn = next_fn });
        const self_iter = try self.heap.newNativeFn("[Symbol.iterator]", returnThis, null);
        try iter_obj.setSymbol(self.heap.alloc(), self.sym_iterator, .{ .native_fn = self_iter });
        return .{ .object = iter_obj };
    }

    fn hasUserIteratorOverride(self: *Vm, val: Value) Error!?Value {
        const iter_prop = try self.getProperty(val, .{ .symbol = self.sym_iterator });
        switch (val) {
            .object, .generator, .proxy => {
                if (iter_prop.isCallable()) return iter_prop;
                return null;
            },
            else => {
                if (iter_prop == .function) return iter_prop;
                return null;
            },
        }
    }

    pub fn getIterator(self: *Vm, iterable: Value) Error!Value {
        if (iterable.isNullish()) {
            return self.throwJsError("TypeError", "Value is not iterable");
        }
        const iter_fn = try self.getProperty(iterable, .{ .symbol = self.sym_iterator });
        if (!iter_fn.isCallable()) {
            return self.throwJsError("TypeError", "Value is not iterable");
        }
        const iter_obj = try self.callValue(iter_fn, iterable, &.{});
        if (!iter_obj.isObjectLike()) {
            return self.throwJsError("TypeError", "Iterator result is not an object");
        }
        return iter_obj;
    }

    pub fn getAsyncIterator(self: *Vm, iterable: Value) Error!Value {
        if (iterable.isNullish()) {
            return self.throwJsError("TypeError", "Value is not async iterable");
        }
        const async_fn = try self.getProperty(iterable, .{ .symbol = self.sym_async_iterator });
        if (!async_fn.isNullish()) {
            if (!async_fn.isCallable()) {
                return self.throwJsError("TypeError", "Symbol.asyncIterator is not a function");
            }
            const iter_obj = try self.callValue(async_fn, iterable, &.{});
            if (!iter_obj.isObjectLike()) {
                return self.throwJsError("TypeError", "Async iterator result is not an object");
            }
            return iter_obj;
        }
        return try self.getIterator(iterable);
    }

    fn makeIterResult(self: *Vm, val: Value, done: bool) Error!Value {
        const obj = try self.heap.newObject(self.object_proto);
        try obj.set(self.heap.alloc(), "value", val);
        try obj.set(self.heap.alloc(), "done", .{ .bool_val = done });
        return .{ .object = obj };
    }

    pub fn collectIterable(self: *Vm, iterable: Value) Error!*value.JsArray {
        if (iterable.isNullish()) {
            return self.throwJsError("TypeError", "Value is not iterable");
        }
        if (try self.hasUserIteratorOverride(iterable)) |iter_fn| {
            const iter_obj = try self.callValue(iter_fn, iterable, &.{});
            if (iter_obj.isNullish()) {
                return self.throwJsError("TypeError", "Iterator result is not an object");
            }
            const next_fn = try self.getProperty(iter_obj, .{ .string = try self.heap.newString("next") });
            if (next_fn != .function and next_fn != .native_fn) {
                return self.throwJsError("TypeError", "Iterator next is not a function");
            }
            const out = try self.heap.newArray();
            const done_key = Value{ .string = try self.heap.newString("done") };
            const val_key = Value{ .string = try self.heap.newString("value") };
            while (true) {
                if (self.instruction_count >= self.limits.max_instructions) return error.InstructionLimitExceeded;
                self.instruction_count += 1;
                if (out.items.items.len >= self.limits.max_collection_entries) {
                    return error.HeapLimitExceeded;
                }
                const step = try self.callValue(next_fn, iter_obj, &.{});
                if (!step.isObjectLike()) {
                    return self.throwJsError("TypeError", "Iterator result is not an object");
                }
                const done_v = try self.getProperty(step, done_key);
                if (done_v.isTruthy()) break;
                const elem_v = try self.getProperty(step, val_key);
                try out.items.append(self.heap.alloc(), elem_v);
            }
            return out;
        }

        const arr = try self.heap.newArray();
        switch (iterable) {
            .array => |a| {
                for (a.items.items) |it| {
                    if (self.instruction_count >= self.limits.max_instructions) return error.InstructionLimitExceeded;
                    self.instruction_count += 1;
                    try arr.items.append(self.heap.alloc(), it);
                }
            },
            .typed_array => |ta| {
                for (0..ta.length) |i| {
                    if (self.instruction_count >= self.limits.max_instructions) return error.InstructionLimitExceeded;
                    self.instruction_count += 1;
                    try arr.items.append(self.heap.alloc(), .{ .number = ta.getElem(i) });
                }
            },
            .set => |s| {
                for (s.items.items) |it| {
                    if (self.instruction_count >= self.limits.max_instructions) return error.InstructionLimitExceeded;
                    self.instruction_count += 1;
                    try arr.items.append(self.heap.alloc(), it);
                }
            },
            .map => |m| {
                for (m.entries.items) |e| {
                    if (self.instruction_count >= self.limits.max_instructions) return error.InstructionLimitExceeded;
                    self.instruction_count += 1;
                    const pair = try self.heap.newArray();
                    try pair.items.append(self.heap.alloc(), e.key);
                    try pair.items.append(self.heap.alloc(), e.val);
                    try arr.items.append(self.heap.alloc(), .{ .array = pair });
                }
            },
            .url_search_params => |p| {
                for (p.entries.items) |e| {
                    if (self.instruction_count >= self.limits.max_instructions) return error.InstructionLimitExceeded;
                    self.instruction_count += 1;
                    const pair = try self.heap.newArray();
                    try pair.items.append(self.heap.alloc(), .{ .string = try self.heap.newString(e.key) });
                    try pair.items.append(self.heap.alloc(), .{ .string = try self.heap.newString(e.val) });
                    try arr.items.append(self.heap.alloc(), .{ .array = pair });
                }
            },
            .string => |s| {
                var i: usize = 0;
                while (i < s.bytes.len) {
                    if (self.instruction_count >= self.limits.max_instructions) return error.InstructionLimitExceeded;
                    self.instruction_count += 1;
                    const seq_len: usize = std.unicode.utf8ByteSequenceLength(s.bytes[i]) catch 1;
                    const step_len: usize = @min(seq_len, s.bytes.len - i);
                    const ch = try self.heap.newString(s.bytes[i .. i + step_len]);
                    try arr.items.append(self.heap.alloc(), .{ .string = ch });
                    i += step_len;
                }
            },
            else => return self.throwJsError("TypeError", "Value is not iterable"),
        }
        return arr;
    }

    fn errorProtoForName(self: *const Vm, name: []const u8) *value.JsObject {
        if (std.mem.eql(u8, name, "TypeError")) return self.type_error_proto;
        if (std.mem.eql(u8, name, "RangeError")) return self.range_error_proto;
        if (std.mem.eql(u8, name, "ReferenceError")) return self.reference_error_proto;
        if (std.mem.eql(u8, name, "SyntaxError")) return self.syntax_error_proto;
        if (std.mem.eql(u8, name, "AggregateError")) return self.aggregate_error_proto;
        return self.error_proto;
    }

    fn protoChainContains(start: ?*value.JsObject, target: *value.JsObject) bool {
        var cur = start;
        var depth: usize = 0;
        while (cur) |p| : (depth += 1) {
            if (depth >= 64) break;
            if (p == target) return true;
            cur = p.proto;
        }
        return false;
    }

    fn resolveSuperProp(self: *Vm, current_fn: ?*value.JsFunction, this_val: Value, name: []const u8) Error!Value {
        const cf = current_fn orelse return .undefined;
        const sc = cf.super_ctor orelse return .undefined;
        const lookup_obj: ?*value.JsObject = if (cf.is_static_method) switch (sc) {
            .function => |sf| sf.props,
            .native_fn => |snf| snf.props,
            else => null,
        } else switch (sc) {
            .function => |sf| sf.prototype,
            .native_fn => |snf| blk: {
                if (snf.props) |pr| {
                    if (pr.get("prototype")) |pv| {
                        if (pv == .object) break :blk pv.object;
                    }
                }
                break :blk null;
            },
            else => null,
        };
        if (lookup_obj) |lo| {
            if (lo.getProp(name)) |p| {
                if (p.getter) |g| return try self.callValue(g, this_val, &.{});
                if (p.setter != null) return .undefined;
                return p.val;
            }
        }
        return .undefined;
    }

    fn invokeSuperCtor(self: *Vm, current_fn: ?*value.JsFunction, this_val: Value, args: []const Value) Error!Value {
        if (current_fn) |cf| {
            if (cf.super_ctor) |sc| {
                const res = try self.callValue(sc, this_val, args);
                if (sc == .native_fn and res == .err and this_val == .object) {
                    try this_val.object.set(self.heap.alloc(), "name", .{ .string = try self.heap.newString(res.err.name) });
                    try this_val.object.set(self.heap.alloc(), "message", .{ .string = try self.heap.newString(res.err.message) });
                    if (res.err.errors) |errs| {
                        try this_val.object.set(self.heap.alloc(), "errors", .{ .array = errs });
                    }
                    return this_val;
                }
                return res;
            }
        }
        return self.throwJsError("TypeError", "super() called outside derived class");
    }

    pub fn getSymbolProperty(self: *Vm, obj: Value, sym: *value.JsSymbol) Error!Value {
        switch (obj) {
            .undefined, .null_val => return self.throwJsError("TypeError", "Cannot read properties of null or undefined"),
            .object => |o| {
                if (o.getSymbolProp(sym)) |p| {
                    if (p.getter) |g| return try self.callValue(g, obj, &.{});
                    if (p.setter != null) return .undefined;
                    return p.val;
                }
                return .undefined;
            },
            .array => |arr| {
                if (arr.props) |pr| {
                    if (pr.getSymbolProp(sym)) |p| {
                        if (p.getter) |g| return try self.callValue(g, obj, &.{});
                        return p.val;
                    }
                }
                if (self.array_proto.getSymbolProp(sym)) |p| {
                    if (p.getter) |g| return try self.callValue(g, obj, &.{});
                    return p.val;
                }
                return .undefined;
            },
            .string => {
                if (self.string_proto.getSymbol(sym)) |v| return v;
                return .undefined;
            },
            .symbol => {
                if (self.symbol_proto.getSymbol(sym)) |v| return v;
                return .undefined;
            },
            .map => {
                if (self.map_proto.getSymbol(sym)) |v| return v;
                return .undefined;
            },
            .set => {
                if (self.set_proto.getSymbol(sym)) |v| return v;
                return .undefined;
            },
            .promise => {
                if (self.promise_proto.getSymbol(sym)) |v| return v;
                return .undefined;
            },
            .regexp => {
                if (self.regexp_proto.getSymbol(sym)) |v| return v;
                return .undefined;
            },
            .url => {
                if (self.url_proto.getSymbol(sym)) |v| return v;
                return .undefined;
            },
            .url_search_params => {
                if (self.url_search_params_proto.getSymbol(sym)) |v| return v;
                return .undefined;
            },
            .array_buffer => {
                if (self.array_buffer_proto.getSymbol(sym)) |v| return v;
                return .undefined;
            },
            .data_view => {
                if (self.data_view_proto.getSymbol(sym)) |v| return v;
                return .undefined;
            },
            .typed_array => |ta| {
                if (self.typedArrayProtoForKind(ta.kind).getSymbol(sym)) |v| return v;
                return .undefined;
            },
            .text_encoder => {
                if (self.text_encoder_proto.getSymbol(sym)) |v| return v;
                return .undefined;
            },
            .text_decoder => {
                if (self.text_decoder_proto.getSymbol(sym)) |v| return v;
                return .undefined;
            },
            .weak_map => {
                if (self.weak_map_proto.getSymbol(sym)) |v| return v;
                return .undefined;
            },
            .weak_set => {
                if (self.weak_set_proto.getSymbol(sym)) |v| return v;
                return .undefined;
            },
            .generator => {
                if (self.generator_proto.getSymbol(sym)) |v| return v;
                return .undefined;
            },
            .async_generator => {
                if (self.async_generator_proto.getSymbol(sym)) |v| return v;
                return .undefined;
            },
            .bigint => {
                if (self.bigint_proto.getSymbol(sym)) |v| return v;
                return .undefined;
            },
            .proxy => |pr| {
                return try self.proxyGet(pr, .{ .symbol = sym }, obj);
            },
            .function => |f| {
                if (f.props) |pr| {
                    if (pr.getSymbolProp(sym)) |p| {
                        if (p.getter) |g| return try self.callValue(g, obj, &.{});
                        return p.val;
                    }
                }
                return .undefined;
            },
            .native_fn => |nf| {
                if (nf.props) |pr| {
                    if (pr.getSymbol(sym)) |v| return v;
                }
                return .undefined;
            },
            .err => |e| {
                if (self.errorProtoForName(e.name).getSymbol(sym)) |v| return v;
                return .undefined;
            },
            .number, .bool_val => {
                if (self.object_proto.getSymbol(sym)) |v| return v;
                return .undefined;
            },
        }
    }

    pub fn getProperty(self: *Vm, obj: Value, key_val: Value) Error!Value {
        return try self.getPropertyWithReceiver(obj, key_val, obj);
    }

    pub fn getPropertyWithReceiver(self: *Vm, obj: Value, key_val: Value, receiver: Value) Error!Value {
        if (obj == .proxy) {
            return try self.proxyGet(obj.proxy, key_val, receiver);
        }
        if (key_val == .symbol) return try self.getSymbolProperty(obj, key_val.symbol);
        const key_str = try self.valueToString(key_val);
        const key = key_str.bytes;

        switch (obj) {
            .undefined, .null_val => return self.throwJsError("TypeError", "Cannot read properties of null or undefined"),
            .proxy => unreachable,
            .object => |o| {
                if (o.getProp(key)) |p| {
                    if (p.getter) |g| return try self.callValue(g, receiver, &.{});
                    if (p.setter != null) return .undefined;
                    return p.val;
                }
                return .undefined;
            },
            .array => |arr| {
                if (std.mem.eql(u8, key, "length")) {
                    return .{ .number = @floatFromInt(arr.items.items.len) };
                }
                if (std.fmt.parseInt(usize, key, 10)) |idx| {
                    if (idx < arr.items.items.len) return arr.items.items[idx];
                    return .undefined;
                } else |_| {}
                if (arr.props) |pr| {
                    if (pr.getOwn(key)) |v| return v;
                }
                if (self.array_proto.get(key)) |v| return v;
                return .undefined;
            },
            .string => |s| {
                if (std.mem.eql(u8, key, "length")) {
                    return .{ .number = @floatFromInt(s.bytes.len) };
                }
                if (std.fmt.parseInt(usize, key, 10)) |idx| {
                    if (idx < s.bytes.len) {
                        const ch = try self.heap.newString(s.bytes[idx .. idx + 1]);
                        return .{ .string = ch };
                    }
                    return .undefined;
                } else |_| {}
                if (self.string_proto.get(key)) |v| return v;
                return .undefined;
            },
            .map => |m| {
                if (std.mem.eql(u8, key, "size")) {
                    return .{ .number = @floatFromInt(m.entries.items.len) };
                }
                if (self.map_proto.get(key)) |v| return v;
                return .undefined;
            },
            .set => |s| {
                if (std.mem.eql(u8, key, "size")) {
                    return .{ .number = @floatFromInt(s.items.items.len) };
                }
                if (self.set_proto.get(key)) |v| return v;
                return .undefined;
            },
            .promise => {
                if (self.promise_proto.get(key)) |v| return v;
                return .undefined;
            },
            .regexp => |r| {
                if (std.mem.eql(u8, key, "source")) return .{ .string = try self.heap.newString(r.source) };
                if (std.mem.eql(u8, key, "flags")) return .{ .string = try self.heap.newString(r.flags_str) };
                if (std.mem.eql(u8, key, "lastIndex")) return .{ .number = @floatFromInt(r.last_index) };
                if (std.mem.eql(u8, key, "global")) return .{ .bool_val = r.compiled.flags.global };
                if (std.mem.eql(u8, key, "ignoreCase")) return .{ .bool_val = r.compiled.flags.ignore_case };
                if (std.mem.eql(u8, key, "multiline")) return .{ .bool_val = r.compiled.flags.multiline };
                if (std.mem.eql(u8, key, "dotAll")) return .{ .bool_val = r.compiled.flags.dot_all };
                if (std.mem.eql(u8, key, "unicode")) return .{ .bool_val = r.compiled.flags.unicode };
                if (self.regexp_proto.get(key)) |v| return v;
                return .undefined;
            },
            .url => |u| {
                if (std.mem.eql(u8, key, "protocol")) {
                    const p = try std.fmt.allocPrint(self.backing, "{s}:", .{u.scheme});
                    defer self.backing.free(p);
                    return .{ .string = try self.heap.newString(p) };
                }
                if (std.mem.eql(u8, key, "username")) return .{ .string = try self.heap.newString(u.username) };
                if (std.mem.eql(u8, key, "password")) return .{ .string = try self.heap.newString(u.password) };
                if (std.mem.eql(u8, key, "hostname")) return .{ .string = try self.heap.newString(u.hostname) };
                if (std.mem.eql(u8, key, "port")) return .{ .string = try self.heap.newString(u.port) };
                if (std.mem.eql(u8, key, "host")) {
                    const h = try u.formatHostAlloc(self.backing);
                    defer self.backing.free(h);
                    return .{ .string = try self.heap.newString(h) };
                }
                if (std.mem.eql(u8, key, "origin")) {
                    const o = try u.formatOriginAlloc(self.backing);
                    defer self.backing.free(o);
                    return .{ .string = try self.heap.newString(o) };
                }
                if (std.mem.eql(u8, key, "pathname")) return .{ .string = try self.heap.newString(u.pathname) };
                if (std.mem.eql(u8, key, "search")) {
                    const s = try u.formatSearchAlloc(self.backing);
                    defer self.backing.free(s);
                    return .{ .string = try self.heap.newString(s) };
                }
                if (std.mem.eql(u8, key, "hash")) {
                    if (u.hash.len == 0) return .{ .string = try self.heap.newString("") };
                    const h = try std.fmt.allocPrint(self.backing, "#{s}", .{u.hash});
                    defer self.backing.free(h);
                    return .{ .string = try self.heap.newString(h) };
                }
                if (std.mem.eql(u8, key, "href")) {
                    const href = try u.formatHrefAlloc(self.backing);
                    defer self.backing.free(href);
                    return .{ .string = try self.heap.newString(href) };
                }
                if (std.mem.eql(u8, key, "searchParams")) {
                    return .{ .url_search_params = u.search_params };
                }
                if (self.url_proto.get(key)) |v| return v;
                return .undefined;
            },
            .url_search_params => |p| {
                if (std.mem.eql(u8, key, "size")) {
                    return .{ .number = @floatFromInt(p.entries.items.len) };
                }
                if (self.url_search_params_proto.get(key)) |v| return v;
                return .undefined;
            },
            .err => |e| {
                if (std.mem.eql(u8, key, "name")) return .{ .string = try self.heap.newString(e.name) };
                if (std.mem.eql(u8, key, "message")) return .{ .string = try self.heap.newString(e.message) };
                if (std.mem.eql(u8, key, "cause")) return e.cause orelse .undefined;
                if (std.mem.eql(u8, key, "errors")) {
                    if (e.errors) |arr| return .{ .array = arr };
                    return .undefined;
                }
                if (self.errorProtoForName(e.name).getProp(key)) |p| {
                    if (p.getter) |g| return try self.callValue(g, obj, &.{});
                    if (p.setter != null) return .undefined;
                    return p.val;
                }
                return .undefined;
            },
            .function => |f| {
                if (std.mem.eql(u8, key, "prototype")) {
                    if (f.prototype) |p| return .{ .object = p };
                    return .undefined;
                }
                if (std.mem.eql(u8, key, "name")) return .{ .string = try self.heap.newString(f.name) };
                if (std.mem.eql(u8, key, "length")) return .{ .number = @floatFromInt(f.param_count) };
                if (f.props) |pr| {
                    if (pr.getProp(key)) |p| {
                        if (p.getter) |g| return try self.callValue(g, obj, &.{});
                        if (p.setter != null) return .undefined;
                        return p.val;
                    }
                }
                if (self.function_proto.get(key)) |v| return v;
                return .undefined;
            },
            .native_fn => |nf| {
                if (std.mem.eql(u8, key, "name")) return .{ .string = try self.heap.newString(nf.name) };
                if (nf.props) |pr| {
                    if (pr.get(key)) |v| return v;
                }
                if (self.function_proto.get(key)) |v| return v;
                return .undefined;
            },
            .symbol => |sym| {
                if (std.mem.eql(u8, key, "description")) {
                    if (sym.description) |d| return .{ .string = try self.heap.newString(d) };
                    return .undefined;
                }
                if (self.symbol_proto.get(key)) |v| return v;
                return .undefined;
            },
            .array_buffer => |ab| {
                if (std.mem.eql(u8, key, "byteLength")) return .{ .number = @floatFromInt(ab.bytes.len) };
                if (self.array_buffer_proto.get(key)) |v| return v;
                return .undefined;
            },
            .data_view => |dv| {
                if (std.mem.eql(u8, key, "buffer")) return .{ .array_buffer = dv.buffer };
                if (std.mem.eql(u8, key, "byteOffset")) return .{ .number = @floatFromInt(dv.byte_offset) };
                if (std.mem.eql(u8, key, "byteLength")) return .{ .number = @floatFromInt(dv.byte_length) };
                if (self.data_view_proto.get(key)) |v| return v;
                return .undefined;
            },
            .typed_array => |ta| {
                if (std.mem.eql(u8, key, "buffer")) return .{ .array_buffer = ta.buffer };
                if (std.mem.eql(u8, key, "byteOffset")) return .{ .number = @floatFromInt(ta.byte_offset) };
                if (std.mem.eql(u8, key, "byteLength")) return .{ .number = @floatFromInt(ta.byteLength()) };
                if (std.mem.eql(u8, key, "length")) return .{ .number = @floatFromInt(ta.length) };
                if (std.mem.eql(u8, key, "BYTES_PER_ELEMENT")) return .{ .number = @floatFromInt(ta.kind.bytesPerElement()) };
                if (std.fmt.parseInt(usize, key, 10)) |idx| {
                    if (idx < ta.length) return .{ .number = ta.getElem(idx) };
                    return .undefined;
                } else |_| {}
                if (self.typedArrayProtoForKind(ta.kind).get(key)) |v| return v;
                return .undefined;
            },
            .text_encoder => |te| {
                if (std.mem.eql(u8, key, "encoding")) return .{ .string = try self.heap.newString(te.encoding) };
                if (self.text_encoder_proto.get(key)) |v| return v;
                return .undefined;
            },
            .text_decoder => |td| {
                if (std.mem.eql(u8, key, "encoding")) return .{ .string = try self.heap.newString(td.encoding) };
                if (std.mem.eql(u8, key, "fatal")) return .{ .bool_val = td.fatal };
                if (std.mem.eql(u8, key, "ignoreBOM")) return .{ .bool_val = td.ignore_bom };
                if (self.text_decoder_proto.get(key)) |v| return v;
                return .undefined;
            },
            .weak_map => {
                if (self.weak_map_proto.get(key)) |v| return v;
                return .undefined;
            },
            .weak_set => {
                if (self.weak_set_proto.get(key)) |v| return v;
                return .undefined;
            },
            .generator => {
                if (self.generator_proto.get(key)) |v| return v;
                return .undefined;
            },
            .async_generator => {
                if (self.async_generator_proto.get(key)) |v| return v;
                return .undefined;
            },
            .bigint => {
                if (self.bigint_proto.get(key)) |v| return v;
                return .undefined;
            },
            .number, .bool_val => {
                if (self.object_proto.get(key)) |v| return v;
                return .undefined;
            },
        }
    }

    fn setSymbolPropertyChecked(self: *Vm, obj: Value, sym: *value.JsSymbol, val: Value, receiver: Value) Error!bool {
        switch (obj) {
            .proxy => |pr| return try self.proxySet(pr, .{ .symbol = sym }, val, receiver),
            .object => |o| {
                if (o.getSymbolProp(sym)) |p| {
                    if (p.setter) |setter_fn| {
                        _ = try self.callValue(setter_fn, receiver, &.{val});
                        return true;
                    }
                    if (p.getter != null) return false;
                }
                return try o.setSymbolChecked(self.heap.alloc(), sym, val);
            },
            .array => |arr| {
                if (arr.frozen) return false;
                if (arr.props == null) arr.props = try self.heap.newObject(self.object_proto);
                return try arr.props.?.setSymbolChecked(self.heap.alloc(), sym, val);
            },
            .function => |f| {
                if (f.props) |pr| {
                    if (pr.getSymbolProp(sym)) |p| {
                        if (p.setter) |setter_fn| {
                            _ = try self.callValue(setter_fn, receiver, &.{val});
                            return true;
                        }
                        if (p.getter != null) return false;
                    }
                }
                if (f.props == null) f.props = try self.heap.newObject(self.object_proto);
                return try f.props.?.setSymbolChecked(self.heap.alloc(), sym, val);
            },
            .native_fn => |nf| {
                if (nf.props == null) nf.props = try self.heap.newObject(self.object_proto);
                return try nf.props.?.setSymbolChecked(self.heap.alloc(), sym, val);
            },
            else => return self.throwJsError("TypeError", "Cannot set property on non-object"),
        }
    }

    fn setSymbolProperty(self: *Vm, obj: Value, sym: *value.JsSymbol, val: Value) Error!void {
        _ = try self.setSymbolPropertyChecked(obj, sym, val, obj);
    }

    pub fn setProperty(self: *Vm, obj: Value, key_val: Value, val: Value) Error!void {
        _ = try self.setPropertyChecked(obj, key_val, val, obj);
    }

    pub fn setPropertyChecked(self: *Vm, obj: Value, key_val: Value, val: Value, receiver: Value) Error!bool {
        if (obj == .proxy) {
            return try self.proxySet(obj.proxy, key_val, val, receiver);
        }
        if (key_val == .symbol) return try self.setSymbolPropertyChecked(obj, key_val.symbol, val, receiver);
        const key_str = try self.valueToString(key_val);
        const key = key_str.bytes;

        switch (obj) {
            .proxy => unreachable,
            .object => |o| {
                if (o.getProp(key)) |p| {
                    if (p.setter) |setter_fn| {
                        _ = try self.callValue(setter_fn, receiver, &.{val});
                        return true;
                    }
                    if (p.getter != null) return false;
                    if (!p.writable) return false;
                }
                return try o.setChecked(self.heap.alloc(), key, val);
            },
            .array => |arr| {
                if (arr.frozen) return false;
                if (std.mem.eql(u8, key, "length")) {
                    const n = val.toNumber();
                    if (!std.math.isNan(n) and n >= 0) {
                        const new_len: usize = @intFromFloat(@trunc(n));
                        if (new_len < arr.items.items.len) {
                            if (arr.sealed) return false;
                            arr.items.items.len = new_len;
                        }
                    }
                    return true;
                }
                if (std.fmt.parseInt(usize, key, 10)) |idx| {
                    if (idx >= self.limits.heap.max_heap_objects) return error.HeapLimitExceeded;
                    if (idx >= arr.items.items.len and (!arr.extensible or arr.sealed)) return false;
                    while (arr.items.items.len <= idx) {
                        try arr.items.append(self.heap.alloc(), .undefined);
                    }
                    arr.items.items[idx] = val;
                    return true;
                } else |_| {}
                if (!arr.extensible or arr.sealed) {
                    if (arr.props == null or arr.props.?.getOwnProp(key) == null) return false;
                }
                if (arr.props == null) arr.props = try self.heap.newObject(self.object_proto);
                return try arr.props.?.setChecked(self.heap.alloc(), key, val);
            },
            .regexp => |r| {
                if (std.mem.eql(u8, key, "lastIndex")) {
                    const n = val.toNumber();
                    if (std.math.isNan(n) or n < 0) {
                        r.last_index = 0;
                    } else if (std.math.isInf(n)) {
                        r.last_index = std.math.maxInt(usize);
                    } else {
                        r.last_index = @intFromFloat(@trunc(n));
                    }
                    return true;
                }
                return false;
            },
            .url => |u| {
                const s = (try self.valueToString(val)).bytes;
                if (std.mem.eql(u8, key, "pathname")) {
                    const norm = url.normalizePath(self.backing, s) catch return false;
                    defer self.backing.free(norm);
                    u.pathname = try self.heap.alloc().dupe(u8, norm);
                    return true;
                } else if (std.mem.eql(u8, key, "hash")) {
                    const stripped = if (s.len > 0 and s[0] == '#') s[1..] else s;
                    u.hash = try self.heap.alloc().dupe(u8, stripped);
                    return true;
                } else if (std.mem.eql(u8, key, "search")) {
                    const parsed = url.parseQuery(self.backing, s) catch return false;
                    defer url.freeParams(self.backing, parsed);
                    u.search_params.entries.items.len = 0;
                    for (parsed) |p| {
                        try u.search_params.entries.append(self.heap.alloc(), .{
                            .key = try self.heap.alloc().dupe(u8, p.key),
                            .val = try self.heap.alloc().dupe(u8, p.val),
                        });
                    }
                    return true;
                }
                return false;
            },
            .function => |f| {
                if (std.mem.eql(u8, key, "prototype") and val == .object) {
                    f.prototype = val.object;
                    return true;
                }
                if (f.props) |pr| {
                    if (pr.getProp(key)) |p| {
                        if (p.setter) |setter_fn| {
                            _ = try self.callValue(setter_fn, receiver, &.{val});
                            return true;
                        }
                        if (p.getter != null) return false;
                    }
                }
                if (f.props == null) f.props = try self.heap.newObject(self.object_proto);
                return try f.props.?.setChecked(self.heap.alloc(), key, val);
            },
            .typed_array => |ta| {
                if (std.fmt.parseInt(usize, key, 10)) |idx| {
                    if (idx < ta.length) {
                        ta.setElem(idx, val);
                        return true;
                    }
                    return false;
                } else |_| {}
                return false;
            },
            .native_fn => |nf| {
                if (nf.props == null) nf.props = try self.heap.newObject(self.object_proto);
                return try nf.props.?.setChecked(self.heap.alloc(), key, val);
            },
            else => return self.throwJsError("TypeError", "Cannot set property on non-object"),
        }
    }

    pub fn hasProperty(self: *Vm, obj: Value, key_val: Value) Error!bool {
        if (obj == .proxy) return try self.proxyHas(obj.proxy, key_val);
        if (key_val == .symbol) {
            return switch (obj) {
                .object => |o| o.getSymbolProp(key_val.symbol) != null,
                .function => |f| if (f.props) |pr| pr.getSymbolProp(key_val.symbol) != null else false,
                .native_fn => |nf| if (nf.props) |pr| pr.getSymbolProp(key_val.symbol) != null else false,
                else => false,
            };
        }
        const key_str = try self.valueToString(key_val);
        const key = key_str.bytes;
        return switch (obj) {
            .object => |o| o.getProp(key) != null,
            .array => |arr| blk: {
                if (std.mem.eql(u8, key, "length")) break :blk true;
                if (std.fmt.parseInt(usize, key, 10)) |idx| {
                    break :blk idx < arr.items.items.len;
                } else |_| {}
                if (arr.props) |pr| {
                    if (pr.getProp(key) != null) break :blk true;
                }
                break :blk self.array_proto.getProp(key) != null;
            },
            .typed_array => |ta| blk: {
                if (std.fmt.parseInt(usize, key, 10)) |idx| {
                    break :blk idx < ta.length;
                } else |_| break :blk false;
            },
            .function => |f| blk: {
                if (std.mem.eql(u8, key, "name") or std.mem.eql(u8, key, "length") or (std.mem.eql(u8, key, "prototype") and f.prototype != null)) break :blk true;
                if (f.props) |pr| {
                    if (pr.getProp(key) != null) break :blk true;
                }
                break :blk self.function_proto.getProp(key) != null;
            },
            .native_fn => |nf| blk: {
                if (std.mem.eql(u8, key, "name")) break :blk true;
                if (nf.props) |pr| {
                    if (pr.getProp(key) != null) break :blk true;
                }
                break :blk self.function_proto.getProp(key) != null;
            },
            .err => |e| blk: {
                if (std.mem.eql(u8, key, "name") or std.mem.eql(u8, key, "message")) break :blk true;
                if (std.mem.eql(u8, key, "cause")) break :blk e.cause != null;
                if (std.mem.eql(u8, key, "errors")) break :blk e.errors != null;
                break :blk self.errorProtoForName(e.name).getProp(key) != null;
            },
            else => false,
        };
    }

    pub fn deleteProperty(self: *Vm, obj: Value, key_val: Value) Error!bool {
        if (obj == .proxy) return try self.proxyDeleteProperty(obj.proxy, key_val);
        if (key_val == .symbol) {
            return switch (obj) {
                .object => |o| o.deleteSymbol(key_val.symbol),
                .function => |f| if (f.props) |pr| pr.deleteSymbol(key_val.symbol) else true,
                .native_fn => |nf| if (nf.props) |pr| pr.deleteSymbol(key_val.symbol) else true,
                else => true,
            };
        }
        const key_str = try self.valueToString(key_val);
        const key = key_str.bytes;
        return switch (obj) {
            .object => |o| o.delete(key),
            .array => |arr| blk: {
                if (arr.frozen or arr.sealed) break :blk false;
                if (std.fmt.parseInt(usize, key, 10)) |idx| {
                    if (idx < arr.items.items.len) {
                        arr.items.items[idx] = .undefined;
                    }
                    break :blk true;
                } else |_| {}
                if (arr.props) |pr| break :blk pr.delete(key);
                break :blk true;
            },
            .function => |f| if (f.props) |pr| pr.delete(key) else true,
            .native_fn => |nf| if (nf.props) |pr| pr.delete(key) else true,
            else => true,
        };
    }

    pub fn ownKeys(self: *Vm, obj: Value) Error!*value.JsArray {
        if (obj == .proxy) return try self.proxyOwnKeys(obj.proxy);
        const out = try self.heap.newArray();
        switch (obj) {
            .object => |o| {
                for (o.props.items) |p| {
                    try out.items.append(self.heap.alloc(), .{ .string = try self.heap.newString(p.key) });
                }
                for (o.symbol_props.items) |sp| {
                    try out.items.append(self.heap.alloc(), .{ .symbol = sp.sym });
                }
            },
            .array => |a| {
                var buf: [32]u8 = undefined;
                for (0..a.items.items.len) |i| {
                    const ks = std.fmt.bufPrint(&buf, "{d}", .{i}) catch unreachable;
                    try out.items.append(self.heap.alloc(), .{ .string = try self.heap.newString(ks) });
                }
                try out.items.append(self.heap.alloc(), .{ .string = try self.heap.newString("length") });
                if (a.props) |pr| {
                    for (pr.props.items) |p| {
                        try out.items.append(self.heap.alloc(), .{ .string = try self.heap.newString(p.key) });
                    }
                    for (pr.symbol_props.items) |sp| {
                        try out.items.append(self.heap.alloc(), .{ .symbol = sp.sym });
                    }
                }
            },
            .function => |f| {
                if (f.props) |pr| {
                    for (pr.props.items) |p| {
                        try out.items.append(self.heap.alloc(), .{ .string = try self.heap.newString(p.key) });
                    }
                    for (pr.symbol_props.items) |sp| {
                        try out.items.append(self.heap.alloc(), .{ .symbol = sp.sym });
                    }
                }
            },
            .native_fn => |nf| {
                if (nf.props) |pr| {
                    for (pr.props.items) |p| {
                        try out.items.append(self.heap.alloc(), .{ .string = try self.heap.newString(p.key) });
                    }
                    for (pr.symbol_props.items) |sp| {
                        try out.items.append(self.heap.alloc(), .{ .symbol = sp.sym });
                    }
                }
            },
            else => {},
        }
        return out;
    }

    fn proxyGetTrap(self: *Vm, pr: *value.JsProxy, trap_name: []const u8) Error!?Value {
        const handler = pr.handler orelse {
            return self.throwJsError("TypeError", "Cannot perform operation on a proxy that has been revoked");
        };
        const trap_key = Value{ .string = try self.heap.newString(trap_name) };
        const trap = try self.getProperty(handler, trap_key);
        if (trap.isNullish()) return null;
        if (!trap.isCallable()) {
            return self.throwJsError("TypeError", "Proxy trap is not a function");
        }
        return trap;
    }

    fn proxyGet(self: *Vm, pr: *value.JsProxy, key_val: Value, receiver: Value) Error!Value {
        if (self.call_depth >= self.limits.max_call_depth) return error.CallDepthExceeded;
        self.call_depth += 1;
        defer self.call_depth -= 1;

        const trap = try self.proxyGetTrap(pr, "get");
        if (trap) |t| {
            const prop_arg: Value = if (key_val == .symbol) key_val else .{ .string = try self.valueToString(key_val) };
            return try self.callValue(t, pr.handler.?, &.{ pr.target, prop_arg, receiver });
        }
        return try self.getPropertyWithReceiver(pr.target, key_val, receiver);
    }

    fn proxySet(self: *Vm, pr: *value.JsProxy, key_val: Value, val: Value, receiver: Value) Error!bool {
        if (self.call_depth >= self.limits.max_call_depth) return error.CallDepthExceeded;
        self.call_depth += 1;
        defer self.call_depth -= 1;

        const trap = try self.proxyGetTrap(pr, "set");
        if (trap) |t| {
            const prop_arg: Value = if (key_val == .symbol) key_val else .{ .string = try self.valueToString(key_val) };
            const res = try self.callValue(t, pr.handler.?, &.{ pr.target, prop_arg, val, receiver });
            return res.isTruthy();
        }
        return try self.setPropertyChecked(pr.target, key_val, val, receiver);
    }

    fn proxyHas(self: *Vm, pr: *value.JsProxy, key_val: Value) Error!bool {
        if (self.call_depth >= self.limits.max_call_depth) return error.CallDepthExceeded;
        self.call_depth += 1;
        defer self.call_depth -= 1;

        const trap = try self.proxyGetTrap(pr, "has");
        if (trap) |t| {
            const prop_arg: Value = if (key_val == .symbol) key_val else .{ .string = try self.valueToString(key_val) };
            const res = try self.callValue(t, pr.handler.?, &.{ pr.target, prop_arg });
            return res.isTruthy();
        }
        return try self.hasProperty(pr.target, key_val);
    }

    fn proxyDeleteProperty(self: *Vm, pr: *value.JsProxy, key_val: Value) Error!bool {
        if (self.call_depth >= self.limits.max_call_depth) return error.CallDepthExceeded;
        self.call_depth += 1;
        defer self.call_depth -= 1;

        const trap = try self.proxyGetTrap(pr, "deleteProperty");
        if (trap) |t| {
            const prop_arg: Value = if (key_val == .symbol) key_val else .{ .string = try self.valueToString(key_val) };
            const res = try self.callValue(t, pr.handler.?, &.{ pr.target, prop_arg });
            return res.isTruthy();
        }
        return try self.deleteProperty(pr.target, key_val);
    }

    fn proxyOwnKeys(self: *Vm, pr: *value.JsProxy) Error!*value.JsArray {
        if (self.call_depth >= self.limits.max_call_depth) return error.CallDepthExceeded;
        self.call_depth += 1;
        defer self.call_depth -= 1;

        const trap = try self.proxyGetTrap(pr, "ownKeys");
        if (trap) |t| {
            const res = try self.callValue(t, pr.handler.?, &.{pr.target});
            if (!res.isObjectLike()) {
                return self.throwJsError("TypeError", "Proxy ownKeys trap must return an object");
            }
            const out = try self.heap.newArray();
            if (res == .array) {
                for (res.array.items.items) |k| {
                    if (k != .string and k != .symbol) {
                        return self.throwJsError("TypeError", "Proxy ownKeys trap must return strings or symbols");
                    }
                    try out.items.append(self.heap.alloc(), k);
                }
            } else {
                const len_val = try self.getProperty(res, .{ .string = try self.heap.newString("length") });
                const n = len_val.toNumber();
                const len: usize = if (std.math.isNan(n) or n <= 0) 0 else @intFromFloat(@min(@trunc(n), 10_000.0));
                var buf: [32]u8 = undefined;
                for (0..len) |i| {
                    const idx_s = std.fmt.bufPrint(&buf, "{d}", .{i}) catch unreachable;
                    const k = try self.getProperty(res, .{ .string = try self.heap.newString(idx_s) });
                    if (k != .string and k != .symbol) {
                        return self.throwJsError("TypeError", "Proxy ownKeys trap must return strings or symbols");
                    }
                    try out.items.append(self.heap.alloc(), k);
                }
            }
            return out;
        }
        return try self.ownKeys(pr.target);
    }

    pub fn callValue(self: *Vm, callee: Value, this_val: Value, args: []const Value) Error!Value {
        if (self.call_depth >= self.limits.max_call_depth) return error.CallDepthExceeded;
        self.call_depth += 1;
        defer self.call_depth -= 1;

        switch (callee) {
            .function => |f| {
                const call_env = try self.heap.newEnv(f.env);
                const args_arr = try self.heap.newArray();
                for (args) |a| try args_arr.items.append(self.heap.alloc(), a);
                try call_env.define(self.heap.alloc(), "__args", .{ .array = args_arr }, true);
                const bound_this = if (f.is_arrow) (f.env.get("__this") orelse this_val) else this_val;
                try call_env.define(self.heap.alloc(), "__this", bound_this, true);
                if (f.is_async and f.is_generator) {
                    const gen = try self.heap.newAsyncGenerator(.{
                        .state = .suspended_start,
                        .chunk_index = f.chunk_index,
                        .ip = 0,
                        .env = call_env,
                        .this_val = bound_this,
                        .current_fn = f,
                    });
                    return .{ .async_generator = gen };
                }
                if (f.is_generator) {
                    const gen = try self.heap.newGenerator(.{
                        .state = .suspended_start,
                        .chunk_index = f.chunk_index,
                        .ip = 0,
                        .env = call_env,
                        .this_val = bound_this,
                        .current_fn = f,
                    });
                    return .{ .generator = gen };
                }
                if (f.is_async) {
                    const result_promise = try self.heap.newPromise();
                    const frame = try self.heap.newAsyncFrame(.{
                        .chunk_index = f.chunk_index,
                        .ip = 0,
                        .env = call_env,
                        .this_val = bound_this,
                        .current_fn = f,
                        .result_promise = result_promise,
                    });
                    try self.stepAsyncFrame(frame, .start, .undefined);
                    return .{ .promise = result_promise };
                }
                return try self.runChunk(f.chunk_index, call_env, bound_this, f);
            },
            .native_fn => |nf| {
                // A plain call made while a native constructor is running is not `new`.
                const prev_construct = self.in_construct_call;
                self.in_construct_call = false;
                defer self.in_construct_call = prev_construct;
                return nf.func(@ptrCast(self), nf.ctx, this_val, args) catch |err| {
                    return mapNativeError(err);
                };
            },
            .proxy => |pr| {
                const trap = try self.proxyGetTrap(pr, "apply");
                if (!pr.target.isCallable()) {
                    return self.throwJsError("TypeError", "Proxy target is not a function");
                }
                if (trap) |t| {
                    const args_arr = try self.heap.newArray();
                    for (args) |a| try args_arr.items.append(self.heap.alloc(), a);
                    return try self.callValue(t, pr.handler.?, &.{ pr.target, this_val, .{ .array = args_arr } });
                }
                return try self.callValue(pr.target, this_val, args);
            },
            else => return self.throwJsError("TypeError", "Value is not a function"),
        }
    }

    pub fn constructValue(self: *Vm, callee: Value, args: []const Value) Error!Value {
        return try self.constructValueWithNewTarget(callee, args, callee);
    }

    pub fn constructValueWithNewTarget(self: *Vm, callee: Value, args: []const Value, new_target: Value) Error!Value {
        if (self.call_depth >= self.limits.max_call_depth) return error.CallDepthExceeded;

        switch (callee) {
            .function => |f| {
                const nt_proto: ?*value.JsObject = switch (new_target) {
                    .function => |ntf| ntf.prototype,
                    .native_fn => |ntnf| blk: {
                        if (ntnf.props) |pr| {
                            if (pr.get("prototype")) |pv| {
                                if (pv == .object) break :blk pv.object;
                            }
                        }
                        break :blk null;
                    },
                    else => null,
                };
                const proto = nt_proto orelse f.prototype orelse self.object_proto;
                const instance = try self.heap.newObject(proto);
                const res = try self.callValue(callee, .{ .object = instance }, args);
                return if (res.isObjectLike()) res else .{ .object = instance };
            },
            .native_fn => |nf| {
                if (std.mem.eql(u8, nf.name, "Symbol")) {
                    return self.throwJsError("TypeError", "Symbol is not a constructor");
                }
                self.call_depth += 1;
                defer self.call_depth -= 1;
                const prev_construct = self.in_construct_call;
                self.in_construct_call = true;
                defer self.in_construct_call = prev_construct;
                return nf.func(@ptrCast(self), nf.ctx, .undefined, args) catch |err| {
                    return mapNativeError(err);
                };
            },
            .proxy => |pr| {
                self.call_depth += 1;
                defer self.call_depth -= 1;
                const trap = try self.proxyGetTrap(pr, "construct");
                if (!pr.target.isCallable()) {
                    return self.throwJsError("TypeError", "Proxy target is not a constructor");
                }
                if (trap) |t| {
                    const args_arr = try self.heap.newArray();
                    for (args) |a| try args_arr.items.append(self.heap.alloc(), a);
                    const res = try self.callValue(t, pr.handler.?, &.{ pr.target, .{ .array = args_arr }, new_target });
                    if (!res.isObjectLike()) {
                        return self.throwJsError("TypeError", "Proxy construct trap must return an object");
                    }
                    return res;
                }
                return try self.constructValueWithNewTarget(pr.target, args, new_target);
            },
            else => return self.throwJsError("TypeError", "Value is not a constructor"),
        }
    }

    fn mapNativeError(err: anyerror) Error {
        return switch (err) {
            error.OutOfMemory => error.OutOfMemory,
            error.HeapLimitExceeded => error.HeapLimitExceeded,
            error.StringLimitExceeded => error.StringLimitExceeded,
            error.ArrayBufferLimitExceeded => error.ArrayBufferLimitExceeded,
            error.InstructionLimitExceeded => error.InstructionLimitExceeded,
            error.CallDepthExceeded => error.CallDepthExceeded,
            error.StackOverflow => error.StackOverflow,
            error.StackUnderflow => error.StackUnderflow,
            error.MicrotaskLimitExceeded => error.MicrotaskLimitExceeded,
            error.RegExpBudgetExceeded => error.RegExpBudgetExceeded,
            error.JsException => error.JsException,
            else => error.JsException,
        };
    }

    pub fn unhandledRejections(self: *const Vm) []const Value {
        return self.unhandled_rejections.items;
    }

    pub fn clearUnhandledRejections(self: *Vm) void {
        self.unhandled_rejections.items.len = 0;
    }

    pub fn resolvePromise(self: *Vm, p: *value.JsPromise, val: Value) Error!void {
        if (p.state != .pending or p.resolving) return;
        if (val == .promise) {
            const rp = val.promise;
            if (rp == p) {
                const err_obj = try self.heap.newError("TypeError", "Chaining cycle detected for promise");
                try self.settlePromise(p, false, .{ .err = err_obj });
                return;
            }
            p.resolving = true;
            rp.handled = true;
            const reaction = value.PromiseReaction{
                .kind = .then,
                .on_fulfilled = .undefined,
                .on_rejected = .undefined,
                .next_promise = p,
            };
            if (rp.state == .pending) {
                try rp.reactions.append(self.heap.alloc(), reaction);
            } else {
                try self.enqueueMicrotask(.{
                    .reaction = reaction,
                    .fulfilled = rp.state == .fulfilled,
                    .arg = rp.result,
                });
            }
            return;
        }
        try self.settlePromise(p, true, val);
    }

    pub fn settlePromise(self: *Vm, p: *value.JsPromise, fulfilled: bool, val: Value) Error!void {
        if (p.state != .pending) return;
        p.state = if (fulfilled) .fulfilled else .rejected;
        p.result = val;
        if (!fulfilled and !p.handled and p.reactions.items.len == 0) {
            if (self.rejected_promises.items.len < self.limits.max_unhandled_rejections) {
                try self.rejected_promises.append(self.backing, p);
            }
        }
        for (p.reactions.items) |reaction| {
            try self.enqueueMicrotask(.{
                .reaction = reaction,
                .fulfilled = fulfilled,
                .arg = val,
            });
        }
        p.reactions.items.len = 0;
    }

    pub fn enqueueMicrotask(self: *Vm, task: Microtask) Error!void {
        if (self.microtasks.items.len >= self.limits.max_microtasks) {
            return error.MicrotaskLimitExceeded;
        }
        var queued = task;
        queued.depth = if (self.draining_microtasks) self.current_microtask_depth + 1 else 0;
        if (queued.depth > self.limits.max_microtask_depth) {
            return error.MicrotaskLimitExceeded;
        }
        try self.microtasks.append(self.backing, queued);
    }

    pub fn drainMicrotasks(self: *Vm) Error!void {
        const prev_draining = self.draining_microtasks;
        const prev_depth = self.current_microtask_depth;
        self.draining_microtasks = true;
        defer {
            self.draining_microtasks = prev_draining;
            self.current_microtask_depth = prev_depth;
            self.microtasks.items.len = 0;
        }

        var idx: usize = 0;
        var executed: usize = 0;
        while (idx < self.microtasks.items.len) : (idx += 1) {
            if (executed >= self.limits.max_microtasks) return error.MicrotaskLimitExceeded;
            executed += 1;
            const task = self.microtasks.items[idx];
            if (task.depth > self.limits.max_microtask_depth) return error.MicrotaskLimitExceeded;
            self.current_microtask_depth = task.depth;

            const next_p = task.reaction.next_promise;
            switch (task.reaction.kind) {
                .async_resume => {
                    const frame = task.reaction.async_frame.?;
                    const mode: AsyncResumeMode = if (task.fulfilled) .resume_ok else .resume_err;
                    try self.stepAsyncFrame(frame, mode, task.arg);
                },
                .async_gen_resume => {
                    const ag = task.reaction.async_gen.?;
                    try self.resumeAsyncGenFromAwait(ag, task.fulfilled, task.arg);
                },
                .pass_through => {
                    if (task.fulfilled) {
                        try self.settlePromise(next_p, task.reaction.pass_fulfilled, task.reaction.pass_arg);
                    } else {
                        try self.settlePromise(next_p, false, task.arg);
                    }
                },
                .finally => {
                    const cb = task.reaction.on_fulfilled;
                    if (cb == .function or cb == .native_fn) {
                        const res = self.callValue(cb, .undefined, &.{}) catch |err| {
                            if (err == error.JsException) {
                                const exc = self.thrown orelse .undefined;
                                self.thrown = null;
                                try self.settlePromise(next_p, false, exc);
                                continue;
                            }
                            return err;
                        };
                        if (res == .promise) {
                            const rp = res.promise;
                            if (rp == next_p) {
                                const err_obj = try self.heap.newError("TypeError", "Chaining cycle detected for promise");
                                try self.settlePromise(next_p, false, .{ .err = err_obj });
                                continue;
                            }
                            rp.handled = true;
                            const pt = value.PromiseReaction{
                                .kind = .pass_through,
                                .on_fulfilled = .undefined,
                                .on_rejected = .undefined,
                                .next_promise = next_p,
                                .pass_fulfilled = task.fulfilled,
                                .pass_arg = task.arg,
                            };
                            if (rp.state == .pending) {
                                try rp.reactions.append(self.heap.alloc(), pt);
                            } else {
                                try self.enqueueMicrotask(.{
                                    .reaction = pt,
                                    .fulfilled = rp.state == .fulfilled,
                                    .arg = rp.result,
                                });
                            }
                        } else {
                            try self.settlePromise(next_p, task.fulfilled, task.arg);
                        }
                    } else {
                        try self.settlePromise(next_p, task.fulfilled, task.arg);
                    }
                },
                .then => {
                    const handler = if (task.fulfilled) task.reaction.on_fulfilled else task.reaction.on_rejected;
                    if (handler == .function or handler == .native_fn) {
                        const res = self.callValue(handler, .undefined, &.{task.arg}) catch |err| {
                            if (err == error.JsException) {
                                const exc = self.thrown orelse .undefined;
                                self.thrown = null;
                                try self.settlePromise(next_p, false, exc);
                                continue;
                            }
                            return err;
                        };
                        if (res == .promise) {
                            const rp = res.promise;
                            if (rp == next_p) {
                                const err_obj = try self.heap.newError("TypeError", "Chaining cycle detected for promise");
                                try self.settlePromise(next_p, false, .{ .err = err_obj });
                                continue;
                            }
                            rp.handled = true;
                            if (rp.state == .pending) {
                                try rp.reactions.append(self.heap.alloc(), .{
                                    .kind = .then,
                                    .on_fulfilled = .undefined,
                                    .on_rejected = .undefined,
                                    .next_promise = next_p,
                                });
                            } else {
                                try self.settlePromise(next_p, rp.state == .fulfilled, rp.result);
                            }
                        } else {
                            try self.settlePromise(next_p, true, res);
                        }
                    } else {
                        try self.settlePromise(next_p, task.fulfilled, task.arg);
                    }
                },
            }
        }

        // Record any rejected promises that remained unhandled after draining.
        for (self.rejected_promises.items) |rp| {
            if (!rp.handled and self.unhandled_rejections.items.len < self.limits.max_unhandled_rejections) {
                try self.unhandled_rejections.append(self.backing, rp.result);
            }
        }
        self.rejected_promises.items.len = 0;
    }

    fn runChunk(
        self: *Vm,
        chunk_idx: u32,
        start_env: *value.Env,
        this_val: Value,
        current_fn: ?*value.JsFunction,
    ) Error!Value {
        const chunk = self.chunks.items[chunk_idx];
        var env = start_env;
        var ip: usize = 0;
        var try_stack: std.ArrayListUnmanaged(TryHandler) = .empty;
        defer try_stack.deinit(self.backing);
        const base_stack = self.stack.items.len;

        while (ip < chunk.code.len) {
            if (self.instruction_count >= self.limits.max_instructions) {
                self.stack.items.len = base_stack;
                return error.InstructionLimitExceeded;
            }
            self.instruction_count += 1;

            const inst = chunk.code[ip];
            ip += 1;

            const step_res = self.execInstruction(
                chunk,
                inst,
                &ip,
                &env,
                this_val,
                current_fn,
                &try_stack,
            );
            if (step_res) |ret_opt| {
                if (ret_opt) |ret_val| {
                    self.stack.items.len = base_stack;
                    return ret_val;
                }
            } else |err| {
                if (err == error.JsException and try_stack.items.len > 0) {
                    const handler = try_stack.pop().?;
                    self.stack.items.len = handler.stack_height;
                    env = handler.env;
                    ip = handler.catch_ip;
                    continue;
                }
                self.stack.items.len = base_stack;
                return err;
            }
        }

        self.stack.items.len = base_stack;
        return .undefined;
    }

    pub const GeneratorResumeMode = enum {
        next,
        return_val,
        throw_err,
    };

    pub fn stepGenerator(
        self: *Vm,
        gen: *value.JsGenerator,
        mode_in: GeneratorResumeMode,
        arg_in: Value,
    ) Error!Value {
        if (gen.state == .executing) {
            return self.throwJsError("TypeError", "Generator is already running");
        }
        if (gen.state == .completed) {
            return switch (mode_in) {
                .next => try self.makeIterResult(.undefined, true),
                .return_val => try self.makeIterResult(arg_in, true),
                .throw_err => {
                    self.thrown = arg_in;
                    return error.JsException;
                },
            };
        }
        if (gen.state == .suspended_start) {
            switch (mode_in) {
                .next => {},
                .return_val => {
                    gen.state = .completed;
                    return try self.makeIterResult(arg_in, true);
                },
                .throw_err => {
                    gen.state = .completed;
                    self.thrown = arg_in;
                    return error.JsException;
                },
            }
        }

        const was_start = gen.state == .suspended_start;
        gen.state = .executing;
        var finished_cleanly = false;
        defer {
            if (!finished_cleanly and gen.state == .executing) {
                gen.state = .completed;
                gen.delegated_iter = null;
            }
        }

        var mode = mode_in;
        var arg = arg_in;

        // If currently delegated via `yield*`, forward to the inner iterator first.
        if (gen.delegated_iter) |inner_iter| {
            const done_key = Value{ .string = try self.heap.newString("done") };
            const val_key = Value{ .string = try self.heap.newString("value") };
            switch (mode) {
                .next => {
                    const next_fn = try self.getProperty(inner_iter, .{ .string = try self.heap.newString("next") });
                    if (!next_fn.isCallable()) {
                        return self.throwJsError("TypeError", "Delegated iterator next is not a function");
                    }
                    if (self.callValue(next_fn, inner_iter, &.{arg})) |step| {
                        if (!step.isObjectLike()) {
                            return self.throwJsError("TypeError", "Iterator result is not an object");
                        }
                        const done_v = try self.getProperty(step, done_key);
                        const val_v = try self.getProperty(step, val_key);
                        if (!done_v.isTruthy()) {
                            gen.state = .suspended_yield;
                            finished_cleanly = true;
                            return try self.makeIterResult(val_v, false);
                        }
                        gen.delegated_iter = null;
                        mode = .next;
                        arg = val_v;
                    } else |err| {
                        if (err == error.JsException) {
                            gen.delegated_iter = null;
                            mode = .throw_err;
                            arg = self.thrown orelse .undefined;
                            self.thrown = null;
                        } else {
                            return err;
                        }
                    }
                },
                .return_val => {
                    const ret_fn = try self.getProperty(inner_iter, .{ .string = try self.heap.newString("return") });
                    if (ret_fn.isNullish()) {
                        gen.delegated_iter = null;
                        gen.state = .completed;
                        finished_cleanly = true;
                        return try self.makeIterResult(arg, true);
                    }
                    if (!ret_fn.isCallable()) {
                        return self.throwJsError("TypeError", "Delegated iterator return is not a function");
                    }
                    const step = try self.callValue(ret_fn, inner_iter, &.{arg});
                    if (!step.isObjectLike()) {
                        return self.throwJsError("TypeError", "Iterator result is not an object");
                    }
                    const done_v = try self.getProperty(step, done_key);
                    const val_v = try self.getProperty(step, val_key);
                    if (!done_v.isTruthy()) {
                        gen.state = .suspended_yield;
                        finished_cleanly = true;
                        return try self.makeIterResult(val_v, false);
                    }
                    gen.delegated_iter = null;
                    gen.state = .completed;
                    finished_cleanly = true;
                    return try self.makeIterResult(val_v, true);
                },
                .throw_err => {
                    const throw_fn = try self.getProperty(inner_iter, .{ .string = try self.heap.newString("throw") });
                    if (throw_fn.isNullish()) {
                        const ret_fn = try self.getProperty(inner_iter, .{ .string = try self.heap.newString("return") });
                        if (ret_fn.isCallable()) {
                            _ = try self.callValue(ret_fn, inner_iter, &.{});
                        }
                        gen.delegated_iter = null;
                        const te = try self.heap.newError("TypeError", "Delegated iterator does not provide a 'throw' method");
                        mode = .throw_err;
                        arg = .{ .err = te };
                    } else if (!throw_fn.isCallable()) {
                        return self.throwJsError("TypeError", "Delegated iterator throw is not a function");
                    } else {
                        if (self.callValue(throw_fn, inner_iter, &.{arg})) |step| {
                            if (!step.isObjectLike()) {
                                return self.throwJsError("TypeError", "Iterator result is not an object");
                            }
                            const done_v = try self.getProperty(step, done_key);
                            const val_v = try self.getProperty(step, val_key);
                            if (!done_v.isTruthy()) {
                                gen.state = .suspended_yield;
                                finished_cleanly = true;
                                return try self.makeIterResult(val_v, false);
                            }
                            gen.delegated_iter = null;
                            mode = .next;
                            arg = val_v;
                        } else |err| {
                            if (err == error.JsException) {
                                gen.delegated_iter = null;
                                mode = .throw_err;
                                arg = self.thrown orelse .undefined;
                                self.thrown = null;
                            } else {
                                return err;
                            }
                        }
                    }
                },
            }
        }

        const chunk = self.chunks.items[gen.chunk_index];
        var env = gen.env;
        var ip: usize = gen.ip;
        var try_stack: std.ArrayListUnmanaged(TryHandler) = .empty;
        defer try_stack.deinit(self.backing);
        const base_stack = self.stack.items.len;

        // Restore saved operand stack and try handlers.
        for (gen.saved_stack.items) |v| {
            try self.push(v);
        }
        gen.saved_stack.items.len = 0;

        for (gen.saved_try_stack.items) |sh| {
            try try_stack.append(self.backing, .{
                .catch_ip = sh.catch_ip,
                .stack_height = base_stack + sh.rel_stack_height,
                .env = sh.env,
            });
        }
        gen.saved_try_stack.items.len = 0;

        if (!was_start) {
            switch (mode) {
                .next => try self.push(arg),
                .return_val => {
                    self.stack.items.len = base_stack;
                    gen.state = .completed;
                    finished_cleanly = true;
                    return try self.makeIterResult(arg, true);
                },
                .throw_err => {
                    if (try_stack.items.len > 0) {
                        self.thrown = arg;
                        const handler = try_stack.pop().?;
                        self.stack.items.len = handler.stack_height;
                        env = handler.env;
                        ip = handler.catch_ip;
                    } else {
                        self.stack.items.len = base_stack;
                        gen.state = .completed;
                        self.thrown = arg;
                        return error.JsException;
                    }
                },
            }
        }

        while (ip < chunk.code.len) {
            if (self.instruction_count >= self.limits.max_instructions) {
                self.stack.items.len = base_stack;
                return error.InstructionLimitExceeded;
            }
            self.instruction_count += 1;

            const inst = chunk.code[ip];
            ip += 1;

            if (inst.op == .yield_op) {
                const yielded = try self.pop();
                gen.ip = ip;
                gen.env = env;
                for (self.stack.items[base_stack..]) |v| {
                    try gen.saved_stack.append(self.heap.alloc(), v);
                }
                for (try_stack.items) |h| {
                    try gen.saved_try_stack.append(self.heap.alloc(), .{
                        .catch_ip = h.catch_ip,
                        .rel_stack_height = h.stack_height - base_stack,
                        .env = h.env,
                    });
                }
                self.stack.items.len = base_stack;
                gen.state = .suspended_yield;
                finished_cleanly = true;
                return try self.makeIterResult(yielded, false);
            }

            if (inst.op == .yield_star_op) {
                const iterable = try self.pop();
                const iter_res = self.getIterator(iterable);
                if (iter_res) |inner_iter| {
                    const next_fn = try self.getProperty(inner_iter, .{ .string = try self.heap.newString("next") });
                    if (!next_fn.isCallable()) {
                        self.stack.items.len = base_stack;
                        return self.throwJsError("TypeError", "Delegated iterator next is not a function");
                    }
                    if (self.callValue(next_fn, inner_iter, &.{})) |step| {
                        if (!step.isObjectLike()) {
                            self.stack.items.len = base_stack;
                            return self.throwJsError("TypeError", "Iterator result is not an object");
                        }
                        const done_v = try self.getProperty(step, .{ .string = try self.heap.newString("done") });
                        const val_v = try self.getProperty(step, .{ .string = try self.heap.newString("value") });
                        if (done_v.isTruthy()) {
                            try self.push(val_v);
                            continue;
                        }
                        gen.delegated_iter = inner_iter;
                        gen.ip = ip;
                        gen.env = env;
                        for (self.stack.items[base_stack..]) |v| {
                            try gen.saved_stack.append(self.heap.alloc(), v);
                        }
                        for (try_stack.items) |h| {
                            try gen.saved_try_stack.append(self.heap.alloc(), .{
                                .catch_ip = h.catch_ip,
                                .rel_stack_height = h.stack_height - base_stack,
                                .env = h.env,
                            });
                        }
                        self.stack.items.len = base_stack;
                        gen.state = .suspended_yield;
                        finished_cleanly = true;
                        return try self.makeIterResult(val_v, false);
                    } else |err| {
                        if (err == error.JsException and try_stack.items.len > 0) {
                            const handler = try_stack.pop().?;
                            self.stack.items.len = handler.stack_height;
                            env = handler.env;
                            ip = handler.catch_ip;
                            continue;
                        }
                        self.stack.items.len = base_stack;
                        return err;
                    }
                } else |err| {
                    if (err == error.JsException and try_stack.items.len > 0) {
                        const handler = try_stack.pop().?;
                        self.stack.items.len = handler.stack_height;
                        env = handler.env;
                        ip = handler.catch_ip;
                        continue;
                    }
                    self.stack.items.len = base_stack;
                    return err;
                }
            }

            const step_res = self.execInstruction(
                chunk,
                inst,
                &ip,
                &env,
                gen.this_val,
                gen.current_fn,
                &try_stack,
            );
            if (step_res) |maybe_ret| {
                if (maybe_ret) |ret_val| {
                    self.stack.items.len = base_stack;
                    gen.state = .completed;
                    finished_cleanly = true;
                    return try self.makeIterResult(ret_val, true);
                }
            } else |err| {
                if (err == error.JsException and try_stack.items.len > 0) {
                    const handler = try_stack.pop().?;
                    self.stack.items.len = handler.stack_height;
                    env = handler.env;
                    ip = handler.catch_ip;
                    continue;
                }
                self.stack.items.len = base_stack;
                return err;
            }
        }

        self.stack.items.len = base_stack;
        gen.state = .completed;
        finished_cleanly = true;
        return try self.makeIterResult(.undefined, true);
    }

    fn stepAsyncFrame(
        self: *Vm,
        frame: *value.AsyncFrame,
        mode: AsyncResumeMode,
        resume_val: Value,
    ) Error!void {
        const chunk = self.chunks.items[frame.chunk_index];
        var env = frame.env;
        var ip: usize = frame.ip;
        var try_stack: std.ArrayListUnmanaged(TryHandler) = .empty;
        defer try_stack.deinit(self.backing);
        const base_stack = self.stack.items.len;

        // Restore saved operand stack and try handlers.
        for (frame.saved_stack.items) |v| {
            try self.push(v);
        }
        frame.saved_stack.items.len = 0;

        for (frame.saved_try_stack.items) |sh| {
            try try_stack.append(self.backing, .{
                .catch_ip = sh.catch_ip,
                .stack_height = base_stack + sh.rel_stack_height,
                .env = sh.env,
            });
        }
        frame.saved_try_stack.items.len = 0;

        switch (mode) {
            .start => {},
            .resume_ok => try self.push(resume_val),
            .resume_err => {
                if (try_stack.items.len > 0) {
                    self.thrown = resume_val;
                    const handler = try_stack.pop().?;
                    self.stack.items.len = handler.stack_height;
                    env = handler.env;
                    ip = handler.catch_ip;
                } else {
                    self.stack.items.len = base_stack;
                    try self.settlePromise(frame.result_promise, false, resume_val);
                    return;
                }
            },
        }

        while (ip < chunk.code.len) {
            if (self.instruction_count >= self.limits.max_instructions) {
                self.stack.items.len = base_stack;
                return error.InstructionLimitExceeded;
            }
            self.instruction_count += 1;

            const inst = chunk.code[ip];
            ip += 1;

            if (inst.op == .await_op) {
                const awaited = try self.pop();
                // Snapshot frame state for resumption.
                frame.ip = ip;
                frame.env = env;
                for (self.stack.items[base_stack..]) |v| {
                    try frame.saved_stack.append(self.heap.alloc(), v);
                }
                for (try_stack.items) |h| {
                    try frame.saved_try_stack.append(self.heap.alloc(), .{
                        .catch_ip = h.catch_ip,
                        .rel_stack_height = h.stack_height - base_stack,
                        .env = h.env,
                    });
                }
                self.stack.items.len = base_stack;

                const reaction = value.PromiseReaction{
                    .kind = .async_resume,
                    .on_fulfilled = .undefined,
                    .on_rejected = .undefined,
                    .next_promise = frame.result_promise,
                    .async_frame = frame,
                };
                if (awaited == .promise) {
                    const ap = awaited.promise;
                    ap.handled = true;
                    if (ap.state == .pending) {
                        try ap.reactions.append(self.heap.alloc(), reaction);
                    } else {
                        try self.enqueueMicrotask(.{
                            .reaction = reaction,
                            .fulfilled = ap.state == .fulfilled,
                            .arg = ap.result,
                        });
                    }
                } else {
                    try self.enqueueMicrotask(.{
                        .reaction = reaction,
                        .fulfilled = true,
                        .arg = awaited,
                    });
                }
                return;
            }

            const step_res = self.execInstruction(
                chunk,
                inst,
                &ip,
                &env,
                frame.this_val,
                frame.current_fn,
                &try_stack,
            );
            if (step_res) |ret_opt| {
                if (ret_opt) |ret_val| {
                    self.stack.items.len = base_stack;
                    try self.resolvePromise(frame.result_promise, ret_val);
                    return;
                }
            } else |err| {
                if (err == error.JsException) {
                    if (try_stack.items.len > 0) {
                        const handler = try_stack.pop().?;
                        self.stack.items.len = handler.stack_height;
                        env = handler.env;
                        ip = handler.catch_ip;
                        continue;
                    }
                    const exc = self.thrown orelse .undefined;
                    self.thrown = null;
                    self.stack.items.len = base_stack;
                    try self.settlePromise(frame.result_promise, false, exc);
                    return;
                }
                self.stack.items.len = base_stack;
                return err;
            }
        }

        self.stack.items.len = base_stack;
        try self.resolvePromise(frame.result_promise, .undefined);
    }

    pub fn enqueueAsyncGenRequest(
        self: *Vm,
        gen: *value.JsAsyncGenerator,
        kind: value.AsyncGenRequestKind,
        arg: Value,
    ) Error!Value {
        if (gen.queue.items.len >= self.limits.max_microtasks) {
            return error.MicrotaskLimitExceeded;
        }
        const p = try self.heap.newPromise();
        try gen.queue.append(self.heap.alloc(), .{
            .kind = kind,
            .arg = arg,
            .promise = p,
        });
        if (gen.state != .executing and gen.await_phase == .none and gen.queue.items.len == 1) {
            try self.drainAsyncGenQueue(gen);
        }
        return .{ .promise = p };
    }

    fn completeAsyncGenRequest(self: *Vm, gen: *value.JsAsyncGenerator, fulfilled: bool, val: Value) Error!void {
        if (gen.queue.items.len == 0) return;
        const req = gen.queue.orderedRemove(0);
        try self.settlePromise(req.promise, fulfilled, val);
    }

    fn awaitIntoAsyncGen(
        self: *Vm,
        gen: *value.JsAsyncGenerator,
        phase: value.AsyncGenAwaitPhase,
        awaited: Value,
    ) Error!void {
        gen.await_phase = phase;
        const target_p = if (gen.queue.items.len > 0) gen.queue.items[0].promise else try self.heap.newPromise();
        const reaction = value.PromiseReaction{
            .kind = .async_gen_resume,
            .on_fulfilled = .undefined,
            .on_rejected = .undefined,
            .next_promise = target_p,
            .async_gen = gen,
        };
        if (awaited == .promise) {
            const ap = awaited.promise;
            ap.handled = true;
            if (ap.state == .pending) {
                try ap.reactions.append(self.heap.alloc(), reaction);
            } else {
                try self.enqueueMicrotask(.{
                    .reaction = reaction,
                    .fulfilled = ap.state == .fulfilled,
                    .arg = ap.result,
                });
            }
        } else {
            try self.enqueueMicrotask(.{
                .reaction = reaction,
                .fulfilled = true,
                .arg = awaited,
            });
        }
    }

    fn drainAsyncGenQueue(self: *Vm, gen: *value.JsAsyncGenerator) Error!void {
        while (gen.queue.items.len > 0 and gen.state != .executing and gen.await_phase == .none) {
            const req = gen.queue.items[0];
            if (gen.state == .completed) {
                switch (req.kind) {
                    .next => {
                        const res_obj = try self.makeIterResult(.undefined, true);
                        try self.completeAsyncGenRequest(gen, true, res_obj);
                    },
                    .return_val => {
                        try self.awaitIntoAsyncGen(gen, .return_await, req.arg);
                        return;
                    },
                    .throw_err => {
                        try self.completeAsyncGenRequest(gen, false, req.arg);
                    },
                }
                continue;
            }
            if (gen.state == .suspended_start) {
                switch (req.kind) {
                    .next => {
                        try self.stepAsyncGenerator(gen, .start, .undefined);
                    },
                    .return_val => {
                        gen.state = .completed;
                        try self.awaitIntoAsyncGen(gen, .return_await, req.arg);
                        return;
                    },
                    .throw_err => {
                        gen.state = .completed;
                        try self.completeAsyncGenRequest(gen, false, req.arg);
                    },
                }
                continue;
            }
            // suspended_yield
            if (gen.delegated_iter) |inner_iter| {
                switch (req.kind) {
                    .next => {
                        const next_fn = self.getProperty(inner_iter, .{ .string = try self.heap.newString("next") }) catch |err| {
                            if (err == error.JsException) {
                                const exc = self.thrown orelse .undefined;
                                self.thrown = null;
                                gen.delegated_iter = null;
                                try self.stepAsyncGenerator(gen, .resume_err, exc);
                                continue;
                            }
                            return err;
                        };
                        if (!next_fn.isCallable()) {
                            gen.delegated_iter = null;
                            const te = try self.heap.newError("TypeError", "Delegated iterator next is not a function");
                            try self.stepAsyncGenerator(gen, .resume_err, .{ .err = te });
                            continue;
                        }
                        const step = self.callValue(next_fn, inner_iter, &.{req.arg}) catch |err| {
                            if (err == error.JsException) {
                                const exc = self.thrown orelse .undefined;
                                self.thrown = null;
                                gen.delegated_iter = null;
                                try self.stepAsyncGenerator(gen, .resume_err, exc);
                                continue;
                            }
                            return err;
                        };
                        try self.awaitIntoAsyncGen(gen, .yield_star_next, step);
                        return;
                    },
                    .return_val => {
                        const ret_fn = self.getProperty(inner_iter, .{ .string = try self.heap.newString("return") }) catch |err| {
                            if (err == error.JsException) {
                                const exc = self.thrown orelse .undefined;
                                self.thrown = null;
                                gen.delegated_iter = null;
                                try self.stepAsyncGenerator(gen, .resume_err, exc);
                                continue;
                            }
                            return err;
                        };
                        if (ret_fn.isNullish()) {
                            gen.delegated_iter = null;
                            gen.state = .completed;
                            try self.awaitIntoAsyncGen(gen, .return_await, req.arg);
                            return;
                        }
                        if (!ret_fn.isCallable()) {
                            gen.delegated_iter = null;
                            const te = try self.heap.newError("TypeError", "Delegated iterator return is not a function");
                            try self.stepAsyncGenerator(gen, .resume_err, .{ .err = te });
                            continue;
                        }
                        const step = self.callValue(ret_fn, inner_iter, &.{req.arg}) catch |err| {
                            if (err == error.JsException) {
                                const exc = self.thrown orelse .undefined;
                                self.thrown = null;
                                gen.delegated_iter = null;
                                try self.stepAsyncGenerator(gen, .resume_err, exc);
                                continue;
                            }
                            return err;
                        };
                        try self.awaitIntoAsyncGen(gen, .yield_star_return, step);
                        return;
                    },
                    .throw_err => {
                        const thr_fn = self.getProperty(inner_iter, .{ .string = try self.heap.newString("throw") }) catch |err| {
                            if (err == error.JsException) {
                                const exc = self.thrown orelse .undefined;
                                self.thrown = null;
                                gen.delegated_iter = null;
                                try self.stepAsyncGenerator(gen, .resume_err, exc);
                                continue;
                            }
                            return err;
                        };
                        if (thr_fn.isNullish()) {
                            gen.delegated_iter = null;
                            const te = try self.heap.newError("TypeError", "Delegated iterator has no throw method");
                            try self.stepAsyncGenerator(gen, .resume_err, .{ .err = te });
                            continue;
                        }
                        if (!thr_fn.isCallable()) {
                            gen.delegated_iter = null;
                            const te = try self.heap.newError("TypeError", "Delegated iterator throw is not a function");
                            try self.stepAsyncGenerator(gen, .resume_err, .{ .err = te });
                            continue;
                        }
                        const step = self.callValue(thr_fn, inner_iter, &.{req.arg}) catch |err| {
                            if (err == error.JsException) {
                                const exc = self.thrown orelse .undefined;
                                self.thrown = null;
                                gen.delegated_iter = null;
                                try self.stepAsyncGenerator(gen, .resume_err, exc);
                                continue;
                            }
                            return err;
                        };
                        try self.awaitIntoAsyncGen(gen, .yield_star_throw, step);
                        return;
                    },
                }
            }
            switch (req.kind) {
                .next => try self.stepAsyncGenerator(gen, .resume_ok, req.arg),
                .return_val => {
                    gen.state = .completed;
                    try self.awaitIntoAsyncGen(gen, .return_await, req.arg);
                    return;
                },
                .throw_err => try self.stepAsyncGenerator(gen, .resume_err, req.arg),
            }
        }
    }

    fn resumeAsyncGenFromAwait(
        self: *Vm,
        gen: *value.JsAsyncGenerator,
        fulfilled: bool,
        arg: Value,
    ) Error!void {
        const phase = gen.await_phase;
        gen.await_phase = .none;
        switch (phase) {
            .none => {},
            .expr_await => {
                const mode: AsyncResumeMode = if (fulfilled) .resume_ok else .resume_err;
                try self.stepAsyncGenerator(gen, mode, arg);
            },
            .yield_await => {
                if (fulfilled) {
                    gen.state = .suspended_yield;
                    const res_obj = try self.makeIterResult(arg, false);
                    try self.completeAsyncGenRequest(gen, true, res_obj);
                } else {
                    try self.stepAsyncGenerator(gen, .resume_err, arg);
                }
            },
            .return_await => {
                gen.state = .completed;
                gen.delegated_iter = null;
                if (fulfilled) {
                    const res_obj = try self.makeIterResult(arg, true);
                    try self.completeAsyncGenRequest(gen, true, res_obj);
                } else {
                    try self.completeAsyncGenRequest(gen, false, arg);
                }
            },
            .yield_star_next, .yield_star_return, .yield_star_throw => {
                if (!fulfilled) {
                    gen.delegated_iter = null;
                    try self.stepAsyncGenerator(gen, .resume_err, arg);
                } else if (!arg.isObjectLike()) {
                    gen.delegated_iter = null;
                    const te = try self.heap.newError("TypeError", "Iterator result is not an object");
                    try self.stepAsyncGenerator(gen, .resume_err, .{ .err = te });
                } else {
                    const done_v = self.getProperty(arg, .{ .string = try self.heap.newString("done") }) catch |err| {
                        if (err == error.JsException) {
                            const exc = self.thrown orelse .undefined;
                            self.thrown = null;
                            gen.delegated_iter = null;
                            try self.stepAsyncGenerator(gen, .resume_err, exc);
                            try self.drainAsyncGenQueue(gen);
                            return;
                        }
                        return err;
                    };
                    const val_v = self.getProperty(arg, .{ .string = try self.heap.newString("value") }) catch |err| {
                        if (err == error.JsException) {
                            const exc = self.thrown orelse .undefined;
                            self.thrown = null;
                            gen.delegated_iter = null;
                            try self.stepAsyncGenerator(gen, .resume_err, exc);
                            try self.drainAsyncGenQueue(gen);
                            return;
                        }
                        return err;
                    };
                    if (done_v.isTruthy()) {
                        gen.delegated_iter = null;
                        if (phase == .yield_star_return) {
                            gen.state = .completed;
                            try self.awaitIntoAsyncGen(gen, .return_await, val_v);
                            return;
                        }
                        try self.stepAsyncGenerator(gen, .resume_ok, val_v);
                    } else {
                        try self.awaitIntoAsyncGen(gen, .yield_await, val_v);
                        return;
                    }
                }
            },
        }
        try self.drainAsyncGenQueue(gen);
    }

    fn stepAsyncGenerator(
        self: *Vm,
        gen: *value.JsAsyncGenerator,
        mode: AsyncResumeMode,
        resume_val: Value,
    ) Error!void {
        const chunk = self.chunks.items[gen.chunk_index];
        var env = gen.env;
        var ip: usize = gen.ip;
        var try_stack: std.ArrayListUnmanaged(TryHandler) = .empty;
        defer try_stack.deinit(self.backing);
        const base_stack = self.stack.items.len;

        gen.state = .executing;
        var suspended_or_completed = false;
        defer if (!suspended_or_completed) {
            gen.state = .completed;
            gen.delegated_iter = null;
        };

        for (gen.saved_stack.items) |v| {
            try self.push(v);
        }
        gen.saved_stack.items.len = 0;

        for (gen.saved_try_stack.items) |sh| {
            try try_stack.append(self.backing, .{
                .catch_ip = sh.catch_ip,
                .stack_height = base_stack + sh.rel_stack_height,
                .env = sh.env,
            });
        }
        gen.saved_try_stack.items.len = 0;

        switch (mode) {
            .start => {},
            .resume_ok => try self.push(resume_val),
            .resume_err => {
                if (try_stack.items.len > 0) {
                    self.thrown = resume_val;
                    const handler = try_stack.pop().?;
                    self.stack.items.len = handler.stack_height;
                    env = handler.env;
                    ip = handler.catch_ip;
                } else {
                    self.stack.items.len = base_stack;
                    gen.state = .completed;
                    suspended_or_completed = true;
                    try self.completeAsyncGenRequest(gen, false, resume_val);
                    return;
                }
            },
        }

        while (ip < chunk.code.len) {
            if (self.instruction_count >= self.limits.max_instructions) {
                self.stack.items.len = base_stack;
                return error.InstructionLimitExceeded;
            }
            self.instruction_count += 1;

            const inst = chunk.code[ip];
            ip += 1;

            if (inst.op == .await_op or inst.op == .yield_op) {
                const operand_val = try self.pop();
                gen.ip = ip;
                gen.env = env;
                for (self.stack.items[base_stack..]) |v| {
                    try gen.saved_stack.append(self.heap.alloc(), v);
                }
                for (try_stack.items) |h| {
                    try gen.saved_try_stack.append(self.heap.alloc(), .{
                        .catch_ip = h.catch_ip,
                        .rel_stack_height = h.stack_height - base_stack,
                        .env = h.env,
                    });
                }
                self.stack.items.len = base_stack;
                gen.state = .suspended_yield;
                suspended_or_completed = true;
                const phase: value.AsyncGenAwaitPhase = if (inst.op == .await_op) .expr_await else .yield_await;
                try self.awaitIntoAsyncGen(gen, phase, operand_val);
                return;
            }

            if (inst.op == .yield_star_op) {
                const iterable = try self.pop();
                const inner_iter = self.getAsyncIterator(iterable) catch |err| {
                    if (err == error.JsException and try_stack.items.len > 0) {
                        const handler = try_stack.pop().?;
                        self.stack.items.len = handler.stack_height;
                        env = handler.env;
                        ip = handler.catch_ip;
                        continue;
                    }
                    if (err == error.JsException) {
                        const exc = self.thrown orelse .undefined;
                        self.thrown = null;
                        self.stack.items.len = base_stack;
                        gen.state = .completed;
                        suspended_or_completed = true;
                        try self.completeAsyncGenRequest(gen, false, exc);
                        return;
                    }
                    self.stack.items.len = base_stack;
                    return err;
                };
                const next_fn = self.getProperty(inner_iter, .{ .string = try self.heap.newString("next") }) catch |err| {
                    if (err == error.JsException and try_stack.items.len > 0) {
                        const handler = try_stack.pop().?;
                        self.stack.items.len = handler.stack_height;
                        env = handler.env;
                        ip = handler.catch_ip;
                        continue;
                    }
                    if (err == error.JsException) {
                        const exc = self.thrown orelse .undefined;
                        self.thrown = null;
                        self.stack.items.len = base_stack;
                        gen.state = .completed;
                        suspended_or_completed = true;
                        try self.completeAsyncGenRequest(gen, false, exc);
                        return;
                    }
                    self.stack.items.len = base_stack;
                    return err;
                };
                if (!next_fn.isCallable()) {
                    const te = try self.heap.newError("TypeError", "Delegated iterator next is not a function");
                    if (try_stack.items.len > 0) {
                        self.thrown = .{ .err = te };
                        const handler = try_stack.pop().?;
                        self.stack.items.len = handler.stack_height;
                        env = handler.env;
                        ip = handler.catch_ip;
                        continue;
                    }
                    self.stack.items.len = base_stack;
                    gen.state = .completed;
                    suspended_or_completed = true;
                    try self.completeAsyncGenRequest(gen, false, .{ .err = te });
                    return;
                }
                const step = self.callValue(next_fn, inner_iter, &.{}) catch |err| {
                    if (err == error.JsException and try_stack.items.len > 0) {
                        const handler = try_stack.pop().?;
                        self.stack.items.len = handler.stack_height;
                        env = handler.env;
                        ip = handler.catch_ip;
                        continue;
                    }
                    if (err == error.JsException) {
                        const exc = self.thrown orelse .undefined;
                        self.thrown = null;
                        self.stack.items.len = base_stack;
                        gen.state = .completed;
                        suspended_or_completed = true;
                        try self.completeAsyncGenRequest(gen, false, exc);
                        return;
                    }
                    self.stack.items.len = base_stack;
                    return err;
                };
                gen.delegated_iter = inner_iter;
                gen.ip = ip;
                gen.env = env;
                for (self.stack.items[base_stack..]) |v| {
                    try gen.saved_stack.append(self.heap.alloc(), v);
                }
                for (try_stack.items) |h| {
                    try gen.saved_try_stack.append(self.heap.alloc(), .{
                        .catch_ip = h.catch_ip,
                        .rel_stack_height = h.stack_height - base_stack,
                        .env = h.env,
                    });
                }
                self.stack.items.len = base_stack;
                gen.state = .suspended_yield;
                suspended_or_completed = true;
                try self.awaitIntoAsyncGen(gen, .yield_star_next, step);
                return;
            }

            const step_res = self.execInstruction(
                chunk,
                inst,
                &ip,
                &env,
                gen.this_val,
                gen.current_fn,
                &try_stack,
            );
            if (step_res) |ret_opt| {
                if (ret_opt) |ret_val| {
                    self.stack.items.len = base_stack;
                    gen.state = .completed;
                    suspended_or_completed = true;
                    try self.awaitIntoAsyncGen(gen, .return_await, ret_val);
                    return;
                }
            } else |err| {
                if (err == error.JsException) {
                    if (try_stack.items.len > 0) {
                        const handler = try_stack.pop().?;
                        self.stack.items.len = handler.stack_height;
                        env = handler.env;
                        ip = handler.catch_ip;
                        continue;
                    }
                    const exc = self.thrown orelse .undefined;
                    self.thrown = null;
                    self.stack.items.len = base_stack;
                    gen.state = .completed;
                    suspended_or_completed = true;
                    try self.completeAsyncGenRequest(gen, false, exc);
                    return;
                }
                self.stack.items.len = base_stack;
                return err;
            }
        }

        self.stack.items.len = base_stack;
        gen.state = .completed;
        suspended_or_completed = true;
        const done_res = try self.makeIterResult(.undefined, true);
        try self.completeAsyncGenRequest(gen, true, done_res);
    }

    /// Apply `ToPrimitive` to both operands of an operator that involves a BigInt
    /// or a BigInt wrapper object. Operators on other types are left alone.
    fn coerceBigIntOperands(self: *Vm, a: *Value, b: *Value, hint: PrimitiveHint) Error!void {
        if (bigIntData(a.*) == null and bigIntData(b.*) == null) return;
        a.* = try self.toPrimitive(a.*, hint);
        b.* = try self.toPrimitive(b.*, hint);
    }

    fn popUnaryOperand(self: *Vm) Error!Value {
        const a = try self.pop();
        return if (bigIntData(a) != null) try self.toPrimitive(a, .number) else a;
    }

    fn bigIntBinary(self: *Vm, op: compiler.OpCode, a_val: Value, b_val: Value) Error!Value {
        if (a_val != .bigint or b_val != .bigint) {
            return self.throwJsError("TypeError", "Cannot mix BigInt and other types, use explicit conversions");
        }
        const a = a_val.bigint;
        const b = b_val.bigint;
        const max_limbs = self.heap.limits.max_bigint_limbs;
        try self.chargeBigInt(switch (op) {
            .mul => bigint.mulCost(a, b),
            .div, .mod => bigint.divRemCost(a, b),
            .pow => bigint.powCost(a, b, max_limbs),
            .shl, .shr => bigint.shiftCost(a, b, max_limbs),
            else => bigint.linearCost(a.limbs.len, b.limbs.len),
        });
        try self.heap.countObj();
        const alloc = self.heap.alloc();
        const res = switch (op) {
            .add => bigint.add(alloc, self.backing, a, b, max_limbs),
            .sub => bigint.sub(alloc, self.backing, a, b, max_limbs),
            .mul => bigint.mul(alloc, self.backing, a, b, max_limbs),
            .div => if (bigint.divRem(alloc, self.backing, a, b, max_limbs)) |dr| dr.quot else |e| e,
            .mod => if (bigint.divRem(alloc, self.backing, a, b, max_limbs)) |dr| dr.rem else |e| e,
            .pow => bigint.pow(alloc, self.backing, a, b, max_limbs),
            .bit_and => bigint.bitBinary(alloc, self.backing, a, b, .bit_and, max_limbs),
            .bit_or => bigint.bitBinary(alloc, self.backing, a, b, .bit_or, max_limbs),
            .bit_xor => bigint.bitBinary(alloc, self.backing, a, b, .bit_xor, max_limbs),
            .shl => bigint.shl(alloc, self.backing, a, b, max_limbs),
            .shr => bigint.shr(alloc, self.backing, a, b, max_limbs),
            else => unreachable,
        } catch |e| return es2024_builtins.mapBigIntError(self, e);
        return .{ .bigint = res };
    }

    fn bigIntUnary(self: *Vm, op: compiler.OpCode, a: *const value.JsBigInt) Error!Value {
        const max_limbs = self.heap.limits.max_bigint_limbs;
        try self.chargeBigInt(bigint.linearCost(a.limbs.len, 0));
        try self.heap.countObj();
        const alloc = self.heap.alloc();
        const res = switch (op) {
            .neg => bigint.neg(alloc, a, max_limbs),
            .inc => bigint.add(alloc, self.backing, a, &bigint.one, max_limbs),
            .dec => bigint.sub(alloc, self.backing, a, &bigint.one, max_limbs),
            .bit_not => bigint.bitNot(alloc, self.backing, a, max_limbs),
            else => unreachable,
        } catch |e| return es2024_builtins.mapBigIntError(self, e);
        return .{ .bigint = res };
    }

    fn strictEqualsCharged(self: *Vm, a: Value, b: Value) Error!bool {
        if (a == .bigint and b == .bigint) {
            try self.chargeBigInt(bigint.linearCost(a.bigint.limbs.len, b.bigint.limbs.len));
        }
        return a.strictEquals(b);
    }

    fn looseEqualsCharged(self: *Vm, a_in: Value, b_in: Value) Error!bool {
        var a = a_in;
        var b = b_in;
        // Two objects compare by identity, and null/undefined never coerce.
        if (a.isObjectLike() != b.isObjectLike() and !a.isNullish() and !b.isNullish()) {
            try self.coerceBigIntOperands(&a, &b, .default);
        }
        if (a == .bigint) {
            if (b.isNullish() or b == .symbol or b.isObjectLike()) return false;
            return (try self.compareBigInt(a.bigint, b)) == .eq;
        }
        if (b == .bigint) return try self.looseEqualsCharged(b, a);
        return a.looseEquals(b);
    }

    /// Order of `a` relative to the primitive `b`, or null when `b` is not
    /// comparable (NaN, or a string that is not a BigInt).
    fn compareBigInt(self: *Vm, a: *const value.JsBigInt, b: Value) Error!?std.math.Order {
        const max_limbs = self.heap.limits.max_bigint_limbs;
        switch (b) {
            .bigint => |bb| {
                try self.chargeBigInt(bigint.linearCost(a.limbs.len, bb.limbs.len));
                return bigint.cmp(a, bb);
            },
            .string => |s| {
                try self.chargeBigInt(bigint.parseCost(s.bytes.len, max_limbs));
                const parsed = bigint.parseString(self.backing, self.backing, s.bytes, max_limbs) catch |e| switch (e) {
                    error.InvalidSyntax => return null,
                    // A valid integer larger in magnitude than any BigInt here.
                    error.BigIntLimitExceeded => {
                        return if (bigint.trimWhitespace(s.bytes)[0] == '-') .gt else .lt;
                    },
                    else => return es2024_builtins.mapBigIntError(self, e),
                };
                defer {
                    self.backing.free(parsed.limbs);
                    self.backing.destroy(parsed);
                }
                return bigint.cmp(a, parsed);
            },
            .symbol => return self.throwJsError("TypeError", "Cannot convert a Symbol value to a number"),
            else => {
                try self.chargeBigInt(bigint.linearCost(a.limbs.len, 0));
                return bigint.cmpWithF64(self.backing, a, b.toNumber()) catch |e| {
                    return es2024_builtins.mapBigIntError(self, e);
                };
            },
        }
    }

    fn compareBigIntRelational(self: *Vm, a: Value, b: Value) Error!?std.math.Order {
        if (a == .bigint) return try self.compareBigInt(a.bigint, b);
        const rev = try self.compareBigInt(b.bigint, a);
        return if (rev) |o| o.invert() else null;
    }

    fn execInstruction(
        self: *Vm,
        chunk: compiler.Chunk,
        inst: compiler.Instruction,
        ip: *usize,
        env: **value.Env,
        this_val: Value,
        current_fn: ?*value.JsFunction,
        try_stack: *std.ArrayListUnmanaged(TryHandler),
    ) Error!?Value {
        switch (inst.op) {
            .push_const => {
                switch (chunk.consts[inst.operand]) {
                    .number => |n| try self.push(.{ .number = n }),
                    .bigint => |raw| {
                        try self.chargeBigInt(bigint.parseCost(raw.len, self.heap.limits.max_bigint_limbs));
                        try self.heap.countObj();
                        const bi = bigint.parseLiteral(self.heap.alloc(), self.backing, raw, self.heap.limits.max_bigint_limbs) catch |e| {
                            return es2024_builtins.mapBigIntError(self, e);
                        };
                        try self.push(.{ .bigint = bi });
                    },
                    .string => |s| try self.push(.{ .string = try self.heap.newString(s) }),
                    .regex => return self.throwJsError("TypeError", "Unexpected regex constant"),
                    .func_proto => return self.throwJsError("TypeError", "Unexpected func_proto constant"),
                }
            },
            .push_undef => try self.push(.undefined),
            .push_null => try self.push(.null_val),
            .push_true => try self.push(.{ .bool_val = true }),
            .push_false => try self.push(.{ .bool_val = false }),
            .push_this => try self.push(this_val),
            .pop => _ = try self.pop(),
            .dup => try self.push(try self.peek()),
            .swap => {
                const a = try self.pop();
                const b = try self.pop();
                try self.push(a);
                try self.push(b);
            },
            .dup2 => {
                const b = try self.pop();
                const a = try self.pop();
                try self.push(a);
                try self.push(b);
                try self.push(a);
                try self.push(b);
            },
            .nip2 => {
                const c = try self.pop();
                _ = try self.pop();
                _ = try self.pop();
                try self.push(c);
            },
            .push_env => {
                env.* = try self.heap.newEnv(env.*);
            },
            .pop_env => {
                if (env.*.parent) |p| env.* = p;
            },
            .define_let, .define_const, .define_var => {
                const name = chunk.consts[inst.operand].string;
                const val = try self.pop();
                try env.*.define(self.heap.alloc(), name, val, inst.op == .define_const);
            },
            .get_var => {
                const name = chunk.consts[inst.operand].string;
                if (env.*.get(name)) |v| {
                    try self.push(v);
                } else {
                    return self.throwJsError("ReferenceError", "Variable is not defined");
                }
            },
            .set_var => {
                const name = chunk.consts[inst.operand].string;
                const val = try self.peek();
                switch (env.*.set(name, val)) {
                    .ok => {},
                    .is_const_err => return self.throwJsError("TypeError", "Assignment to constant variable"),
                    .not_found => try self.global_env.define(self.heap.alloc(), name, val, false),
                }
            },
            .make_array => {
                const arr = try self.heap.newArray();
                try self.push(.{ .array = arr });
            },
            .array_push => {
                const val = try self.pop();
                const arr_val = try self.peek();
                try arr_val.array.items.append(self.heap.alloc(), val);
            },
            .array_spread => {
                const iter_val = try self.pop();
                const arr_val = try self.peek();
                const collected = try self.collectIterable(iter_val);
                for (collected.items.items) |it| {
                    try arr_val.array.items.append(self.heap.alloc(), it);
                }
            },
            .array_slice_from => {
                const src = try self.pop();
                const out = try self.heap.newArray();
                if (src == .array) {
                    const start: usize = inst.operand;
                    if (start < src.array.items.items.len) {
                        for (src.array.items.items[start..]) |it| {
                            try out.items.append(self.heap.alloc(), it);
                        }
                    }
                }
                try self.push(.{ .array = out });
            },
            .make_object => {
                const obj = try self.heap.newObject(self.object_proto);
                try self.push(.{ .object = obj });
            },
            .make_regex => {
                const rx = chunk.consts[inst.operand].regex;
                const re_obj = self.heap.newRegExp(rx.pattern, rx.flags) catch |err| switch (err) {
                    error.OutOfMemory => return error.OutOfMemory,
                    error.HeapLimitExceeded => return error.HeapLimitExceeded,
                    error.StringLimitExceeded => return error.StringLimitExceeded,
                    else => return self.throwJsError("SyntaxError", "Invalid regular expression"),
                };
                try self.push(.{ .regexp = re_obj });
            },
            .object_set => {
                const val = try self.pop();
                const key = try self.pop();
                const obj = try self.peek();
                try self.setProperty(obj, key, val);
            },
            .object_spread => {
                const src = try self.pop();
                const dst = try self.peek();
                if (dst == .object) {
                    if (src == .object) {
                        for (src.object.props.items) |p| {
                            if (!p.enumerable) continue;
                            const v = if (p.getter) |g| try self.callValue(g, src, &.{}) else p.val;
                            try dst.object.set(self.heap.alloc(), p.key, v);
                        }
                        for (src.object.symbol_props.items) |sp| {
                            if (!sp.enumerable) continue;
                            const v = if (sp.getter) |g| try self.callValue(g, src, &.{}) else sp.val;
                            try dst.object.setSymbol(self.heap.alloc(), sp.sym, v);
                        }
                    } else if (src == .proxy) {
                        const keys = try self.ownKeys(src);
                        for (keys.items.items) |k| {
                            const v = try self.getProperty(src, k);
                            try self.setProperty(dst, k, v);
                        }
                    }
                }
            },
            .require_object => {
                const v = try self.peek();
                if (v.isNullish()) {
                    return self.throwJsError("TypeError", "Cannot destructure property of null or undefined");
                }
            },
            .object_rest => {
                const excl_val = try self.pop();
                const src = try self.pop();
                if (src.isNullish()) {
                    return self.throwJsError("TypeError", "Cannot destructure property of null or undefined");
                }
                const out = try self.heap.newObject(self.object_proto);
                const excl_items: []const Value = if (excl_val == .array) excl_val.array.items.items else &.{};
                if (src == .object) {
                    for (src.object.props.items) |p| {
                        if (!p.enumerable) continue;
                        var excluded = false;
                        for (excl_items) |ek| {
                            if (ek == .symbol) continue;
                            const ks = try self.valueToString(ek);
                            if (std.mem.eql(u8, ks.bytes, p.key)) {
                                excluded = true;
                                break;
                            }
                        }
                        if (!excluded) {
                            const v = if (p.getter) |g| try self.callValue(g, src, &.{}) else p.val;
                            try out.set(self.heap.alloc(), p.key, v);
                        }
                    }
                    for (src.object.symbol_props.items) |sp| {
                        if (!sp.enumerable) continue;
                        var excluded = false;
                        for (excl_items) |ek| {
                            if (ek == .symbol and ek.symbol.id == sp.sym.id) {
                                excluded = true;
                                break;
                            }
                        }
                        if (!excluded) {
                            const v = if (sp.getter) |g| try self.callValue(g, src, &.{}) else sp.val;
                            try out.setSymbol(self.heap.alloc(), sp.sym, v);
                        }
                    }
                }
                try self.push(.{ .object = out });
            },
            .get_prop => {
                const key = try self.pop();
                const obj = try self.pop();
                try self.push(try self.getProperty(obj, key));
            },
            .set_prop => {
                const val = try self.pop();
                const key = try self.pop();
                const obj = try self.pop();
                try self.setProperty(obj, key, val);
                try self.push(val);
            },
            .delete_prop => {
                const key_val = try self.pop();
                const obj = try self.pop();
                const deleted = try self.deleteProperty(obj, key_val);
                try self.push(.{ .bool_val = deleted });
            },
            .make_closure => {
                const fp = chunk.consts[inst.operand].func_proto;
                const proto = if (!fp.is_arrow and !fp.is_async) try self.heap.newObject(self.object_proto) else null;
                const func = try self.heap.newFunction(.{
                    .name = fp.name,
                    .chunk_index = fp.chunk_index,
                    .param_count = fp.param_count,
                    .has_rest = fp.has_rest,
                    .is_arrow = fp.is_arrow,
                    .is_async = fp.is_async,
                    .is_generator = fp.is_generator,
                    .env = env.*,
                    .prototype = proto,
                });
                try self.push(.{ .function = func });
            },
            .make_class => {
                const ctor_val = try self.pop();
                const ctor = ctor_val.function;
                if (ctor.prototype == null) {
                    ctor.prototype = try self.heap.newObject(self.object_proto);
                }
                if (inst.operand == 1) {
                    const super_val = try self.pop();
                    if (super_val != .function and super_val != .native_fn and super_val != .null_val) {
                        return self.throwJsError("TypeError", "Class extends value is not a constructor or null");
                    }
                    ctor.super_ctor = super_val;
                    if (super_val == .function) {
                        ctor.prototype.?.proto = super_val.function.prototype orelse self.object_proto;
                        if (super_val.function.props == null) {
                            super_val.function.props = try self.heap.newObject(self.object_proto);
                        }
                        ctor.props = try self.heap.newObject(super_val.function.props);
                    } else if (super_val == .native_fn) {
                        if (super_val.native_fn.props) |sp| {
                            if (sp.get("prototype")) |pv| {
                                if (pv == .object) ctor.prototype.?.proto = pv.object;
                            }
                            ctor.props = try self.heap.newObject(sp);
                        }
                    } else if (super_val == .null_val) {
                        ctor.prototype.?.proto = null;
                    }
                }
                try self.push(ctor_val);
            },
            .set_method, .set_static_method, .set_getter, .set_setter, .set_static_getter, .set_static_setter => {
                const name = chunk.consts[inst.operand].string;
                const fn_val = try self.pop();
                const ctor_val = try self.peek();
                const is_static = (inst.op == .set_static_method or inst.op == .set_static_getter or inst.op == .set_static_setter);
                if (ctor_val == .function) {
                    if (fn_val == .function) {
                        fn_val.function.super_ctor = ctor_val.function.super_ctor;
                        fn_val.function.is_static_method = is_static;
                    }
                    const target_obj: *value.JsObject = if (!is_static)
                        ctor_val.function.prototype.?
                    else blk: {
                        if (ctor_val.function.props == null) {
                            ctor_val.function.props = try self.heap.newObject(self.object_proto);
                        }
                        break :blk ctor_val.function.props.?;
                    };
                    switch (inst.op) {
                        .set_method, .set_static_method => try target_obj.set(self.heap.alloc(), name, fn_val),
                        .set_getter, .set_static_getter => try target_obj.setGetter(self.heap.alloc(), name, fn_val),
                        .set_setter, .set_static_setter => try target_obj.setSetter(self.heap.alloc(), name, fn_val),
                        else => unreachable,
                    }
                }
            },
            .set_computed_method, .set_computed_static_method, .set_computed_getter, .set_computed_setter, .set_computed_static_getter, .set_computed_static_setter => {
                const fn_val = try self.pop();
                const key_val = try self.pop();
                const ctor_val = try self.peek();
                const is_static = (inst.op == .set_computed_static_method or inst.op == .set_computed_static_getter or inst.op == .set_computed_static_setter);
                if (ctor_val == .function) {
                    if (fn_val == .function) {
                        fn_val.function.super_ctor = ctor_val.function.super_ctor;
                        fn_val.function.is_static_method = is_static;
                    }
                    const target_obj: *value.JsObject = if (!is_static)
                        ctor_val.function.prototype.?
                    else blk: {
                        if (ctor_val.function.props == null) {
                            ctor_val.function.props = try self.heap.newObject(self.object_proto);
                        }
                        break :blk ctor_val.function.props.?;
                    };
                    if (key_val == .symbol) {
                        switch (inst.op) {
                            .set_computed_method, .set_computed_static_method => try target_obj.setSymbol(self.heap.alloc(), key_val.symbol, fn_val),
                            .set_computed_getter, .set_computed_static_getter => try target_obj.setSymbolGetter(self.heap.alloc(), key_val.symbol, fn_val),
                            .set_computed_setter, .set_computed_static_setter => try target_obj.setSymbolSetter(self.heap.alloc(), key_val.symbol, fn_val),
                            else => unreachable,
                        }
                    } else {
                        const ks = try self.valueToString(key_val);
                        switch (inst.op) {
                            .set_computed_method, .set_computed_static_method => try target_obj.set(self.heap.alloc(), ks.bytes, fn_val),
                            .set_computed_getter, .set_computed_static_getter => try target_obj.setGetter(self.heap.alloc(), ks.bytes, fn_val),
                            .set_computed_setter, .set_computed_static_setter => try target_obj.setSetter(self.heap.alloc(), ks.bytes, fn_val),
                            else => unreachable,
                        }
                    }
                }
            },
            .await_op => {
                // Handled directly in stepAsyncFrame; outside async functions, await is invalid.
                return self.throwJsError("SyntaxError", "await is only valid in async functions");
            },
            .yield_op, .yield_star_op => {
                return self.throwJsError("SyntaxError", "yield is only valid in generator functions");
            },
            .call, .call_new => {
                const argc: usize = inst.operand;
                if (self.stack.items.len < argc + 1) return error.StackUnderflow;
                const args_start = self.stack.items.len - argc;
                const args = try self.backing.dupe(Value, self.stack.items[args_start..]);
                defer self.backing.free(args);
                self.stack.items.len = args_start;
                const callee = try self.pop();
                const res = if (inst.op == .call_new)
                    try self.constructValue(callee, args)
                else
                    try self.callValue(callee, .undefined, args);
                try self.push(res);
            },
            .call_method => {
                const argc: usize = inst.operand;
                if (self.stack.items.len < argc + 2) return error.StackUnderflow;
                const args_start = self.stack.items.len - argc;
                const args = try self.backing.dupe(Value, self.stack.items[args_start..]);
                defer self.backing.free(args);
                self.stack.items.len = args_start;
                const callee = try self.pop();
                const receiver = try self.pop();
                const res = try self.callValue(callee, receiver, args);
                try self.push(res);
            },
            .call_spread => {
                const args_arr = try self.pop();
                const callee = try self.pop();
                const receiver = try self.pop();
                const slice = if (args_arr == .array) args_arr.array.items.items else &[_]Value{};
                const args = try self.backing.dupe(Value, slice);
                defer self.backing.free(args);
                const res = if (inst.operand == 1)
                    try self.constructValue(callee, args)
                else
                    try self.callValue(callee, receiver, args);
                try self.push(res);
            },
            .call_super => {
                const argc: usize = inst.operand;
                if (self.stack.items.len < argc) return error.StackUnderflow;
                const args_start = self.stack.items.len - argc;
                const args = try self.backing.dupe(Value, self.stack.items[args_start..]);
                defer self.backing.free(args);
                self.stack.items.len = args_start;
                const res = try self.invokeSuperCtor(current_fn, this_val, args);
                try self.push(res);
            },
            .call_super_spread => {
                const args_arr = try self.pop();
                const slice = if (args_arr == .array) args_arr.array.items.items else &[_]Value{};
                const args = try self.backing.dupe(Value, slice);
                defer self.backing.free(args);
                const res = try self.invokeSuperCtor(current_fn, this_val, args);
                try self.push(res);
            },
            .get_super_prop => {
                const name = chunk.consts[inst.operand].string;
                const val = try self.resolveSuperProp(current_fn, this_val, name);
                try self.push(val);
            },
            .get_super_prop_dyn => {
                const key_val = try self.pop();
                const key_str = try self.valueToString(key_val);
                const val = try self.resolveSuperProp(current_fn, this_val, key_str.bytes);
                try self.push(val);
            },
            .ret => {
                return try self.pop();
            },
            .add => {
                var b = try self.pop();
                var a = try self.pop();
                try self.coerceBigIntOperands(&a, &b, .default);
                if (a == .string or b == .string) {
                    const sa = try self.valueToString(a);
                    const sb = try self.valueToString(b);
                    const total = sa.bytes.len + sb.bytes.len;
                    if (self.heap.string_bytes + total > self.heap.limits.max_string_bytes) {
                        return error.StringLimitExceeded;
                    }
                    const buf = try self.backing.alloc(u8, total);
                    defer self.backing.free(buf);
                    @memcpy(buf[0..sa.bytes.len], sa.bytes);
                    @memcpy(buf[sa.bytes.len..], sb.bytes);
                    try self.push(.{ .string = try self.heap.newString(buf) });
                } else if (a == .bigint or b == .bigint) {
                    try self.push(try self.bigIntBinary(.add, a, b));
                } else {
                    try self.push(.{ .number = a.toNumber() + b.toNumber() });
                }
            },
            .sub => {
                var b = try self.pop();
                var a = try self.pop();
                try self.coerceBigIntOperands(&a, &b, .number);
                if (a == .bigint or b == .bigint) {
                    try self.push(try self.bigIntBinary(.sub, a, b));
                } else {
                    try self.push(.{ .number = a.toNumber() - b.toNumber() });
                }
            },
            .mul => {
                var b = try self.pop();
                var a = try self.pop();
                try self.coerceBigIntOperands(&a, &b, .number);
                if (a == .bigint or b == .bigint) {
                    try self.push(try self.bigIntBinary(.mul, a, b));
                } else {
                    try self.push(.{ .number = a.toNumber() * b.toNumber() });
                }
            },
            .div => {
                var b = try self.pop();
                var a = try self.pop();
                try self.coerceBigIntOperands(&a, &b, .number);
                if (a == .bigint or b == .bigint) {
                    try self.push(try self.bigIntBinary(.div, a, b));
                } else {
                    try self.push(.{ .number = a.toNumber() / b.toNumber() });
                }
            },
            .mod => {
                var b = try self.pop();
                var a = try self.pop();
                try self.coerceBigIntOperands(&a, &b, .number);
                if (a == .bigint or b == .bigint) {
                    try self.push(try self.bigIntBinary(.mod, a, b));
                } else {
                    try self.push(.{ .number = @rem(a.toNumber(), b.toNumber()) });
                }
            },
            .pow => {
                var b = try self.pop();
                var a = try self.pop();
                try self.coerceBigIntOperands(&a, &b, .number);
                if (a == .bigint or b == .bigint) {
                    try self.push(try self.bigIntBinary(.pow, a, b));
                } else {
                    try self.push(.{ .number = std.math.pow(f64, a.toNumber(), b.toNumber()) });
                }
            },
            .neg => {
                const a = try self.popUnaryOperand();
                if (a == .bigint) {
                    try self.push(try self.bigIntUnary(.neg, a.bigint));
                } else {
                    try self.push(.{ .number = -a.toNumber() });
                }
            },
            .pos => {
                const a = try self.popUnaryOperand();
                if (a == .bigint) {
                    return self.throwJsError("TypeError", "Cannot convert a BigInt value to a number");
                }
                try self.push(.{ .number = a.toNumber() });
            },
            .to_numeric => {
                const a = try self.popUnaryOperand();
                try self.push(if (a == .bigint) a else .{ .number = a.toNumber() });
            },
            .inc => {
                const a = try self.popUnaryOperand();
                if (a == .bigint) {
                    try self.push(try self.bigIntUnary(.inc, a.bigint));
                } else {
                    try self.push(.{ .number = a.toNumber() + 1.0 });
                }
            },
            .dec => {
                const a = try self.popUnaryOperand();
                if (a == .bigint) {
                    try self.push(try self.bigIntUnary(.dec, a.bigint));
                } else {
                    try self.push(.{ .number = a.toNumber() - 1.0 });
                }
            },
            .bit_not => {
                const a = try self.popUnaryOperand();
                if (a == .bigint) {
                    try self.push(try self.bigIntUnary(.bit_not, a.bigint));
                } else {
                    try self.push(.{ .number = @floatFromInt(~a.toInt32()) });
                }
            },
            .log_not => {
                const a = try self.pop();
                try self.push(.{ .bool_val = !a.isTruthy() });
            },
            .typeof_op => {
                if (inst.operand > 0) {
                    const name = chunk.consts[inst.operand - 1].string;
                    const v = env.*.get(name) orelse .undefined;
                    try self.push(.{ .string = try self.heap.newString(v.typeOf()) });
                } else {
                    const a = try self.pop();
                    try self.push(.{ .string = try self.heap.newString(a.typeOf()) });
                }
            },
            .eq => {
                const b = try self.pop();
                const a = try self.pop();
                try self.push(.{ .bool_val = try self.looseEqualsCharged(a, b) });
            },
            .neq => {
                const b = try self.pop();
                const a = try self.pop();
                try self.push(.{ .bool_val = !(try self.looseEqualsCharged(a, b)) });
            },
            .strict_eq => {
                const b = try self.pop();
                const a = try self.pop();
                try self.push(.{ .bool_val = try self.strictEqualsCharged(a, b) });
            },
            .strict_neq => {
                const b = try self.pop();
                const a = try self.pop();
                try self.push(.{ .bool_val = !(try self.strictEqualsCharged(a, b)) });
            },
            .lt, .lte, .gt, .gte => {
                var b = try self.pop();
                var a = try self.pop();
                try self.coerceBigIntOperands(&a, &b, .number);
                const res = if (a == .bigint or b == .bigint) blk: {
                    const ord_opt = try self.compareBigIntRelational(a, b);
                    if (ord_opt) |ord| {
                        break :blk switch (inst.op) {
                            .lt => ord == .lt,
                            .lte => ord != .gt,
                            .gt => ord == .gt,
                            .gte => ord != .lt,
                            else => unreachable,
                        };
                    }
                    break :blk false;
                } else if (a == .string and b == .string) blk: {
                    const ord = std.mem.order(u8, a.string.bytes, b.string.bytes);
                    break :blk switch (inst.op) {
                        .lt => ord == .lt,
                        .lte => ord != .gt,
                        .gt => ord == .gt,
                        .gte => ord != .lt,
                        else => unreachable,
                    };
                } else blk: {
                    const na = a.toNumber();
                    const nb = b.toNumber();
                    break :blk switch (inst.op) {
                        .lt => na < nb,
                        .lte => na <= nb,
                        .gt => na > nb,
                        .gte => na >= nb,
                        else => unreachable,
                    };
                };
                try self.push(.{ .bool_val = res });
            },
            .bit_and => {
                var b = try self.pop();
                var a = try self.pop();
                try self.coerceBigIntOperands(&a, &b, .number);
                if (a == .bigint or b == .bigint) {
                    try self.push(try self.bigIntBinary(.bit_and, a, b));
                } else {
                    try self.push(.{ .number = @floatFromInt(a.toInt32() & b.toInt32()) });
                }
            },
            .bit_or => {
                var b = try self.pop();
                var a = try self.pop();
                try self.coerceBigIntOperands(&a, &b, .number);
                if (a == .bigint or b == .bigint) {
                    try self.push(try self.bigIntBinary(.bit_or, a, b));
                } else {
                    try self.push(.{ .number = @floatFromInt(a.toInt32() | b.toInt32()) });
                }
            },
            .bit_xor => {
                var b = try self.pop();
                var a = try self.pop();
                try self.coerceBigIntOperands(&a, &b, .number);
                if (a == .bigint or b == .bigint) {
                    try self.push(try self.bigIntBinary(.bit_xor, a, b));
                } else {
                    try self.push(.{ .number = @floatFromInt(a.toInt32() ^ b.toInt32()) });
                }
            },
            .shl => {
                var b = try self.pop();
                var a = try self.pop();
                try self.coerceBigIntOperands(&a, &b, .number);
                if (a == .bigint or b == .bigint) {
                    try self.push(try self.bigIntBinary(.shl, a, b));
                } else {
                    const shift: u5 = @truncate(@as(u32, @bitCast(b.toInt32())));
                    try self.push(.{ .number = @floatFromInt(a.toInt32() << shift) });
                }
            },
            .shr => {
                var b = try self.pop();
                var a = try self.pop();
                try self.coerceBigIntOperands(&a, &b, .number);
                if (a == .bigint or b == .bigint) {
                    try self.push(try self.bigIntBinary(.shr, a, b));
                } else {
                    const shift: u5 = @truncate(@as(u32, @bitCast(b.toInt32())));
                    try self.push(.{ .number = @floatFromInt(a.toInt32() >> shift) });
                }
            },
            .ushr => {
                var b = try self.pop();
                var a = try self.pop();
                try self.coerceBigIntOperands(&a, &b, .number);
                if (a == .bigint or b == .bigint) {
                    return self.throwJsError("TypeError", "BigInts have no unsigned right shift, use >> instead");
                }
                const ua: u32 = @bitCast(a.toInt32());
                const shift: u5 = @truncate(@as(u32, @bitCast(b.toInt32())));
                try self.push(.{ .number = @floatFromInt(ua >> shift) });
            },
            .in_op => {
                const obj = try self.pop();
                const key_val = try self.pop();
                if (!obj.isObjectLike()) {
                    return self.throwJsError("TypeError", "Cannot use 'in' operator to search for property in non-object");
                }
                const found = try self.hasProperty(obj, key_val);
                try self.push(.{ .bool_val = found });
            },
            .instanceof_op => {
                const ctor = try self.pop();
                const obj = try self.pop();
                if (ctor != .function and ctor != .native_fn) {
                    return self.throwJsError("TypeError", "Right-hand side of 'instanceof' is not callable");
                }
                const target_proto: ?*value.JsObject = switch (ctor) {
                    .function => |f| f.prototype,
                    .native_fn => |nf| blk: {
                        if (nf.props) |pr| {
                            if (pr.get("prototype")) |pv| {
                                if (pv == .object) break :blk pv.object;
                            }
                        }
                        break :blk null;
                    },
                    else => null,
                };
                var matches = false;
                if (target_proto) |tp| {
                    const start_proto: ?*value.JsObject = switch (obj) {
                        .object => |o| o.proto,
                        .regexp => self.regexp_proto,
                        .url => self.url_proto,
                        .url_search_params => self.url_search_params_proto,
                        .array => self.array_proto,
                        .map => self.map_proto,
                        .set => self.set_proto,
                        .weak_map => self.weak_map_proto,
                        .weak_set => self.weak_set_proto,
                        .generator => self.generator_proto,
                        .async_generator => self.async_generator_proto,
                        .promise => self.promise_proto,
                        .array_buffer => self.array_buffer_proto,
                        .data_view => self.data_view_proto,
                        .typed_array => |ta| self.typedArrayProtoForKind(ta.kind),
                        .text_encoder => self.text_encoder_proto,
                        .text_decoder => self.text_decoder_proto,
                        .err => |e| self.errorProtoForName(e.name),
                        else => null,
                    };
                    matches = protoChainContains(start_proto, tp);
                }
                try self.push(.{ .bool_val = matches });
            },
            .to_string => {
                const v = try self.pop();
                try self.push(.{ .string = try self.valueToString(v) });
            },
            .jump => {
                ip.* = inst.operand;
            },
            .jump_if_false => {
                const v = try self.pop();
                if (!v.isTruthy()) ip.* = inst.operand;
            },
            .jump_if_true => {
                const v = try self.pop();
                if (v.isTruthy()) ip.* = inst.operand;
            },
            .jump_if_nullish => {
                const v = try self.pop();
                if (v.isNullish()) ip.* = inst.operand;
            },
            .jump_if_not_nullish => {
                const v = try self.pop();
                if (!v.isNullish()) ip.* = inst.operand;
            },
            .jump_if_not_undef => {
                const v = try self.pop();
                if (v != .undefined) ip.* = inst.operand;
            },
            .iter_collect => {
                const iterable = try self.pop();
                if (iterable == .array and (try self.hasUserIteratorOverride(iterable)) == null) {
                    try self.push(iterable);
                } else {
                    const arr = try self.collectIterable(iterable);
                    try self.push(.{ .array = arr });
                }
            },
            .iter_values => {
                const iterable = try self.pop();
                const arr = try self.collectIterable(iterable);
                try self.push(.{ .array = arr });
                try self.push(.{ .number = 0 });
            },
            .iter_keys => {
                const obj = try self.pop();
                const arr = try self.heap.newArray();
                switch (obj) {
                    .object => |o| {
                        var cur: ?*value.JsObject = o;
                        var depth: usize = 0;
                        while (cur) |co| : (depth += 1) {
                            if (depth >= 64 or co == self.object_proto) break;
                            for (co.props.items) |p| {
                                if (!p.enumerable) continue;
                                var dup = false;
                                for (arr.items.items) |existing| {
                                    if (existing == .string and std.mem.eql(u8, existing.string.bytes, p.key)) {
                                        dup = true;
                                        break;
                                    }
                                }
                                if (!dup) {
                                    try arr.items.append(self.heap.alloc(), .{ .string = try self.heap.newString(p.key) });
                                }
                            }
                            cur = co.proto;
                        }
                    },
                    .proxy => {
                        const keys = try self.ownKeys(obj);
                        for (keys.items.items) |k| {
                            if (k == .string) {
                                try arr.items.append(self.heap.alloc(), k);
                            }
                        }
                    },
                    .array => |a| {
                        for (0..a.items.items.len) |i| {
                            const s = try std.fmt.allocPrint(self.backing, "{d}", .{i});
                            defer self.backing.free(s);
                            try arr.items.append(self.heap.alloc(), .{ .string = try self.heap.newString(s) });
                        }
                    },
                    else => {},
                }
                try self.push(.{ .array = arr });
                try self.push(.{ .number = 0 });
            },
            .iter_next => {
                const idx_val = try self.pop();
                const arr_val = try self.peek();
                const idx: usize = @intFromFloat(idx_val.number);
                if (idx >= arr_val.array.items.items.len) {
                    try self.push(idx_val);
                    ip.* = inst.operand;
                } else {
                    const elem = arr_val.array.items.items[idx];
                    try self.push(.{ .number = @floatFromInt(idx + 1) });
                    try self.push(elem);
                }
            },
            .iter_async_init => {
                const iterable = try self.pop();
                const iter_obj = try self.getAsyncIterator(iterable);
                try self.push(iter_obj);
            },
            .iter_async_next => {
                const iter_obj = try self.peek();
                const next_fn = try self.getProperty(iter_obj, .{ .string = try self.heap.newString("next") });
                if (!next_fn.isCallable()) {
                    return self.throwJsError("TypeError", "Async iterator next is not a function");
                }
                const step_res = try self.callValue(next_fn, iter_obj, &.{});
                try self.push(step_res);
            },
            .iter_async_check => {
                const step_obj = try self.pop();
                if (!step_obj.isObjectLike()) {
                    return self.throwJsError("TypeError", "Iterator result is not an object");
                }
                const done_v = try self.getProperty(step_obj, .{ .string = try self.heap.newString("done") });
                if (done_v.isTruthy()) {
                    ip.* = inst.operand;
                } else {
                    const val_v = try self.getProperty(step_obj, .{ .string = try self.heap.newString("value") });
                    try self.push(val_v);
                }
            },
            .push_try => {
                try try_stack.append(self.backing, .{
                    .catch_ip = inst.operand,
                    .stack_height = self.stack.items.len,
                    .env = env.*,
                });
            },
            .pop_try => {
                if (try_stack.items.len > 0) _ = try_stack.pop();
            },
            .throw_op => {
                const val = try self.pop();
                self.thrown = val;
                return error.JsException;
            },
            .get_caught => {
                const exc = self.thrown orelse .undefined;
                self.thrown = null;
                try self.push(exc);
            },
        }
        return null;
    }
};
