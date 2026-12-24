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
const arrays = @import("arrays.zig");
pub const builtins = @import("builtins.zig");
const regexp = @import("regexp.zig");
const typed_arrays = @import("typed_arrays.zig");
const url = @import("url.zig");
const bigint = @import("bigint.zig");
const classes = @import("classes.zig");
const numbers = @import("numbers.zig");
const install_fn = @import("install.zig");
const es2024_builtins = @import("es2024_builtins.zig");
pub const objects = @import("objects.zig");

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
    is_finally: bool,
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
    arr: *value.JsArray,
    depth: usize,
    parent: ?*const ArrayStringFrame,
};

const max_array_string_depth = 256;
/// The variables of a call and the arguments it got.
const CallFrame = struct { env: *value.Env, args: *value.JsArray };

const elements_per_instruction = 128;
/// How much of the fastest loops costs as much as an element.
const bytes_per_element = 128;
const scanned_per_element = 16;
/// How many keys, or pieces of a long key, are compared for the price of an element.
const compared_per_element = 4;
const key_piece = 64;
/// A search that looks at less than this costs no more than an instruction does.
const free_comparisons = 64;
/// What turning an element into text costs, in elements.
pub const text_cost = 32;
/// What listing or copying a property costs, in elements.
pub const property_cost = 16;
/// What calling a native function costs, in elements.
const native_call_cost = 16;

/// Walks the enumerable own properties of an object, string keys first. The keys
/// are listed once and each property is looked up when it is reached, so script
/// that runs in between may add, change or delete properties.
pub const OwnProps = struct {
    vm: *Vm,
    obj: *value.JsObject,
    keys: []const []const u8,
    syms: []const *value.JsSymbol,
    index: usize = 0,

    pub const Entry = struct {
        key: []const u8 = "",
        sym: ?*value.JsSymbol = null,
        val: Value,
        getter: ?Value,
    };

    pub fn init(vm: *Vm, obj: *value.JsObject) Error!OwnProps {
        const keys = try objects.orderedKeys(vm, obj);
        errdefer vm.backing.free(keys);
        const syms = try vm.backing.alloc(*value.JsSymbol, obj.symbol_props.items.len);
        for (obj.symbol_props.items, syms) |p, *sym| sym.* = p.sym;
        return .{ .vm = vm, .obj = obj, .keys = keys, .syms = syms };
    }

    pub fn deinit(self: *OwnProps) void {
        self.vm.backing.free(self.keys);
        self.vm.backing.free(self.syms);
    }

    pub fn next(self: *OwnProps) Error!?Entry {
        while (self.index < self.keys.len + self.syms.len) {
            const i = self.index;
            self.index += 1;
            if (i < self.keys.len) {
                const p = try self.vm.findOwnNear(self.obj, i, self.keys[i]) orelse continue;
                if (p.enumerable) return .{ .key = p.key, .val = p.val, .getter = p.getter };
            } else {
                const p = try self.vm.findOwnSymbol(self.obj, self.syms[i - self.keys.len]) orelse continue;
                if (p.enumerable) return .{ .sym = p.sym, .val = p.val, .getter = p.getter };
            }
        }
        return null;
    }

    pub fn read(self: *OwnProps, entry: Entry) Error!Value {
        const getter = entry.getter orelse return entry.val;
        return try self.vm.callValue(getter, .{ .object = self.obj }, &.{});
    }
};

pub const Vm = struct {
    backing: std.mem.Allocator,
    limits: Limits,
    heap: value.Heap,
    global_env: *value.Env,
    has_long_scope: bool = false,
    /// How much `limits.max_instructions` is raised for a change that has begun.
    raised_by: usize = 0,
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
    /// Elements that native loops visited, not yet turned into instructions.
    element_debt: usize = 0,
    call_depth: usize = 0,
    /// What finished calls leave for the next ones, at most one per level of calls.
    spare_frames: std.ArrayListUnmanaged(CallFrame) = .empty,
    virtual_now_ms: i64 = 0,
    thrown: ?Value = null,
    in_construct_call: bool = false,
    /// `thrown` holds this while a generator leaves because of `return()`: its
    /// `finally` blocks run, its `catch` blocks do not.
    return_marker: *value.JsSymbol,
    /// `%ThrowTypeError%`
    throw_type_error: *value.JsNativeFn,
    /// The arrays passed to template tags, by the constant they come from.
    template_cache: std.AutoHashMapUnmanaged(*const compiler.ConstVal, *value.JsArray) = .empty,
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
    boolean_proto: *value.JsObject,
    number_proto: *value.JsObject,
    array_buffer_proto: *value.JsObject,
    data_view_proto: *value.JsObject,
    typed_array_proto: *value.JsObject,
    array_ctor: *value.JsNativeFn = undefined,
    array_buffer_ctor: *value.JsNativeFn = undefined,
    typed_array_protos: std.EnumArray(value.TypedArrayKind, *value.JsObject),
    typed_array_ctors: std.EnumArray(value.TypedArrayKind, *value.JsNativeFn) = undefined,
    array_iterator_proto: *value.JsObject,
    text_encoder_proto: *value.JsObject,
    text_decoder_proto: *value.JsObject,
    error_proto: *value.JsObject,
    type_error_proto: *value.JsObject,
    range_error_proto: *value.JsObject,
    reference_error_proto: *value.JsObject,
    syntax_error_proto: *value.JsObject,
    eval_error_proto: *value.JsObject,
    uri_error_proto: *value.JsObject,
    aggregate_error_proto: *value.JsObject,
    sym_iterator: *value.JsSymbol,
    sym_async_iterator: *value.JsSymbol,
    sym_to_string_tag: *value.JsSymbol,
    sym_to_primitive: *value.JsSymbol,
    sym_species: *value.JsSymbol,
    sym_has_instance: *value.JsSymbol,
    sym_is_concat_spreadable: *value.JsSymbol,

    pub fn init(backing: std.mem.Allocator, limits: Limits) Error!Vm {
        var heap = try value.Heap.init(backing, limits.heap);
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
        const boolean_proto = try heap.newObject(object_proto);
        const number_proto = try heap.newObject(object_proto);
        const array_buffer_proto = try heap.newObject(object_proto);
        const data_view_proto = try heap.newObject(object_proto);
        const typed_array_proto = try heap.newObject(object_proto);
        var typed_array_protos: std.EnumArray(value.TypedArrayKind, *value.JsObject) = undefined;
        for (&typed_array_protos.values) |*proto| proto.* = try heap.newObject(typed_array_proto);
        const array_iterator_proto = try heap.newObject(try heap.newObject(object_proto));
        const text_encoder_proto = try heap.newObject(object_proto);
        const text_decoder_proto = try heap.newObject(object_proto);
        const error_proto = try heap.newObject(object_proto);
        const type_error_proto = try heap.newObject(error_proto);
        const range_error_proto = try heap.newObject(error_proto);
        const reference_error_proto = try heap.newObject(error_proto);
        const syntax_error_proto = try heap.newObject(error_proto);
        const eval_error_proto = try heap.newObject(error_proto);
        const uri_error_proto = try heap.newObject(error_proto);
        const aggregate_error_proto = try heap.newObject(error_proto);
        const sym_iterator = try heap.newSymbol("Symbol.iterator");
        const sym_async_iterator = try heap.newSymbol("Symbol.asyncIterator");
        const sym_to_string_tag = try heap.newSymbol("Symbol.toStringTag");
        const sym_to_primitive = try heap.newSymbol("Symbol.toPrimitive");
        const sym_species = try heap.newSymbol("Symbol.species");
        const sym_has_instance = try heap.newSymbol("Symbol.hasInstance");
        const sym_is_concat_spreadable = try heap.newSymbol("Symbol.isConcatSpreadable");
        const return_marker = try heap.newSymbol(null);
        const throw_type_error = try heap.newBuiltin("", throwRestricted, null, 0);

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
            .boolean_proto = boolean_proto,
            .number_proto = number_proto,
            .array_buffer_proto = array_buffer_proto,
            .data_view_proto = data_view_proto,
            .typed_array_proto = typed_array_proto,
            .typed_array_protos = typed_array_protos,
            .array_iterator_proto = array_iterator_proto,
            .text_encoder_proto = text_encoder_proto,
            .text_decoder_proto = text_decoder_proto,
            .error_proto = error_proto,
            .type_error_proto = type_error_proto,
            .range_error_proto = range_error_proto,
            .reference_error_proto = reference_error_proto,
            .syntax_error_proto = syntax_error_proto,
            .eval_error_proto = eval_error_proto,
            .uri_error_proto = uri_error_proto,
            .aggregate_error_proto = aggregate_error_proto,
            .sym_iterator = sym_iterator,
            .sym_async_iterator = sym_async_iterator,
            .sym_to_string_tag = sym_to_string_tag,
            .sym_to_primitive = sym_to_primitive,
            .sym_species = sym_species,
            .sym_has_instance = sym_has_instance,
            .sym_is_concat_spreadable = sym_is_concat_spreadable,
            .return_marker = return_marker,
            .throw_type_error = throw_type_error,
        };
        heap_moved = true;
        errdefer vm.deinit();

        try builtins.install(&vm);
        return vm;
    }

    pub fn deinit(self: *Vm) void {
        self.template_cache.deinit(self.backing);
        self.console_buf.deinit(self.backing);
        self.unhandled_rejections.deinit(self.backing);
        self.rejected_promises.deinit(self.backing);
        self.symbol_registry.deinit(self.backing);
        self.microtasks.deinit(self.backing);
        self.stack.deinit(self.backing);
        self.spare_frames.deinit(self.backing);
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
        try self.global_env.defineDeletable(self.heap.alloc(), name, val);
        self.noteScope(self.global_env, name);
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

    fn declareLets(self: *Vm, env: *value.Env, names: []const []const u8) Error!void {
        try self.chargeSearch(names.len *| (env.bindings.items.len + names.len / 2), 0);
        for (names) |name| {
            try env.declareUninit(self.heap.alloc(), name);
            self.noteScope(env, name);
        }
    }

    fn throwUninit(self: *Vm) Error {
        return self.throwJsError("ReferenceError", "Cannot access variable before initialization");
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

    pub fn valueToString(self: *Vm, val: Value) Error!*value.JsString {
        if (val == .string) return val.string;
        if (val == .symbol) return self.throwJsError("TypeError", "Cannot convert a Symbol value to a string");
        if (val == .array and try self.hasDefaultArrayToString(val.array)) {
            var out: std.ArrayListUnmanaged(u8) = .empty;
            defer out.deinit(self.backing);
            try self.joinArray(&out, val.array, ",");
            return try self.heap.newString(out.items);
        }
        const prim = try self.toPrimitive(val, .string);
        if (prim == .string) return prim.string;
        if (prim == .symbol) return self.throwJsError("TypeError", "Cannot convert a Symbol value to a string");
        try self.chargeBigIntFormat(prim);
        const formatted = try prim.formatAlloc(self.backing);
        defer self.backing.free(formatted);
        return try self.heap.newString(formatted);
    }

    /// Append the elements of `arr` to `out`, each converted with `ToString`. An
    /// array nested inside itself contributes nothing, also when the inner join
    /// is started by an element's own conversion method.
    pub fn joinArray(
        self: *Vm,
        out: *std.ArrayListUnmanaged(u8),
        arr: *value.JsArray,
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
        try self.chargeElements(text_cost *| (len + 1));
        for (0..len) |i| {
            if (i > 0) try out.appendSlice(self.backing, sep);
            if (out.items.len > self.heap.limits.max_string_bytes) return error.StringLimitExceeded;
            const item = try self.elementAt(arr, i);
            if (item.isNullish()) continue;
            if (item == .array and try self.hasDefaultArrayToString(item.array)) {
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

    /// `arr[i]`, also if that is missing or an accessor.
    pub fn elementAt(self: *Vm, arr: *value.JsArray, i: usize) Error!Value {
        if (arr.at(i)) |item| return item;
        if (try self.isBareHole(arr, i)) return .undefined;
        return try self.getProperty(.{ .array = arr }, .{ .number = @floatFromInt(i) });
    }

    /// Whether element `i` is missing and no prototype has one either.
    pub fn isBareHole(self: *Vm, arr: *value.JsArray, i: usize) Error!bool {
        if (i < arr.items.items.len and !arr.isHole(i)) return false;
        const proto = objects.protoOf(self, .{ .array = arr }) orelse return true;
        const found = proto.findIndex(i);
        self.noteElements(found.searched);
        try self.chargeSearch(found.compared, 0);
        return !found.exists;
    }

    /// Whether `ToString` of `arr` is the built-in comma join, with no user override.
    fn hasDefaultArrayToString(self: *Vm, arr: *const value.JsArray) Error!bool {
        if (arr.props) |pr| {
            if (try self.findOwn(pr, "toString") != null or try self.findOwn(pr, "join") != null) return false;
            if (try self.findSymbol(pr, self.sym_to_primitive) != null) return false;
        }
        if (try self.findSymbol(self.array_proto, self.sym_to_primitive) != null) return false;
        const to_string = (try self.find(self.array_proto, "toString") orelse return false).val;
        const join = (try self.find(self.array_proto, "join") orelse return false).val;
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

    /// Count what a native loop did against the instruction budget. An element
    /// costs far less than an instruction. A loop that calls no script and is
    /// bounded by itself can leave the check to what runs next.
    pub fn noteElements(self: *Vm, count: usize) void {
        const total = self.element_debt +| count;
        self.instruction_count +|= total / elements_per_instruction;
        self.element_debt = total % elements_per_instruction;
    }

    /// Charge a plain copy or fill of memory, which runs no script on the way.
    pub fn chargeBytes(self: *Vm, count: usize) Error!void {
        try self.chargeElements(count / bytes_per_element);
    }

    /// Charge a search or another tight loop over `count` elements.
    pub fn chargeScan(self: *Vm, count: usize) Error!void {
        try self.chargeElements(count / scanned_per_element);
    }

    /// Charge the conversion of `count` bytes of text to a number, or work like it.
    pub fn chargeText(self: *Vm, count: usize) Error!void {
        try self.chargeElements(count / 4);
    }

    /// Charge the comparison of a key of `key_len` bytes with `count` others.
    pub inline fn chargeSearch(self: *Vm, count: usize, key_len: usize) Error!void {
        const compared = count *| (1 + key_len / key_piece);
        if (compared >= free_comparisons) try self.chargeElements(compared / compared_per_element);
    }

    /// Charge the comparison of `val` with `count` other values.
    pub fn chargeValueSearch(self: *Vm, count: usize, val: Value) Error!void {
        try self.chargeSearch(count, comparedBytes(val));
    }

    /// How many bytes comparing `val` with another value can take.
    pub fn comparedBytes(val: Value) usize {
        return switch (val) {
            .string => |s| s.bytes.len,
            .bigint => |b| b.limbs.len * @sizeOf(u64),
            else => 0,
        };
    }

    // Searches of an object that are charged for the keys they look at.

    pub inline fn find(self: *Vm, obj: *const value.JsObject, key: []const u8) Error!?value.Property {
        var compared: usize = 0;
        const found = obj.search(key, &compared);
        try self.chargeSearch(compared, key.len);
        return found;
    }

    pub inline fn findOwn(self: *Vm, obj: *const value.JsObject, key: []const u8) Error!?value.Property {
        var compared: usize = 0;
        const found = obj.searchOwn(key, &compared);
        try self.chargeSearch(compared, key.len);
        return found;
    }

    /// `findOwn` for a key that was at `index` when it was listed.
    pub fn findOwnNear(self: *Vm, obj: *const value.JsObject, index: usize, key: []const u8) Error!?value.Property {
        var compared: usize = 0;
        const found = obj.searchOwnNear(index, key, &compared);
        try self.chargeSearch(compared, key.len);
        return found;
    }

    pub fn findSymbol(self: *Vm, obj: *const value.JsObject, sym: *const value.JsSymbol) Error!?value.SymbolProperty {
        var compared: usize = 0;
        const found = obj.searchSymbol(sym, &compared);
        try self.chargeSearch(compared, 0);
        return found;
    }

    pub fn findOwnSymbol(self: *Vm, obj: *const value.JsObject, sym: *const value.JsSymbol) Error!?value.SymbolProperty {
        var compared: usize = 0;
        const found = obj.searchOwnSymbol(sym, &compared);
        try self.chargeSearch(compared, 0);
        return found;
    }

    inline fn findVar(self: *Vm, env: *value.Env, name: []const u8) Error!?*value.Binding {
        try self.chargeVarSearch(env, name);
        return env.find(name);
    }

    /// Charge a search for a variable. Nearly every instruction makes one, so
    /// they are only counted once a scope or a name is long.
    inline fn chargeVarSearch(self: *Vm, env: *const value.Env, name: []const u8) Error!void {
        if (self.has_long_scope) {
            @branchHint(.unlikely);
            try self.chargeLongScope(env, name);
        }
    }

    noinline fn chargeLongScope(self: *Vm, env: *const value.Env, name: []const u8) Error!void {
        try self.chargeSearch(env.searchLength(name), name.len);
    }

    /// To be called when `env` has got the new name `name`.
    fn noteScope(self: *Vm, env: *const value.Env, name: []const u8) void {
        const long: usize = if (env == self.global_env) 512 else 32;
        if (env.bindings.items.len > long or name.len > key_piece) self.has_long_scope = true;
    }

    /// Set a property of an object that native code fills.
    pub fn storeProp(self: *Vm, obj: *value.JsObject, key: []const u8, val: Value) Error!void {
        try self.chargeElements(property_cost);
        try self.chargeSearch(obj.props.items.len, key.len);
        try obj.set(self.heap.alloc(), key, val);
    }

    /// `Heap.newRegExp`, charged for the size of the pattern and of its code.
    pub fn newRegExp(self: *Vm, pattern: []const u8, flags: []const u8) Error!*value.JsRegExp {
        try self.chargeElements(4 * @as(usize, @min(pattern.len, regexp.MAX_PATTERN_BYTES)));
        const re = self.heap.newRegExp(pattern, flags) catch |err| switch (err) {
            error.OutOfMemory => return error.OutOfMemory,
            error.HeapLimitExceeded => return error.HeapLimitExceeded,
            error.StringLimitExceeded => return error.StringLimitExceeded,
            else => {
                if (err == error.PatternTooComplex) try self.chargeElements(regexp.MAX_OPCODES);
                return self.throwJsError("SyntaxError", "Invalid regular expression");
            },
        };
        try self.chargeElements(re.compiled.ops.len);
        return re;
    }

    /// `regexp.exec`, charged for the steps it takes.
    pub fn execRegExp(self: *Vm, re: *const value.JsRegExp, input: []const u8, from: usize) Error!?regexp.Match {
        var steps: usize = 0;
        const match = regexp.execCounted(self.backing, &re.compiled, input, from, self.limits.regexp, &steps);
        try self.chargeElements(steps);
        return try match;
    }

    pub fn chargeElements(self: *Vm, count: usize) Error!void {
        if (count == 0) return;
        self.noteElements(count);
        if (self.instruction_count > self.limits.max_instructions) return error.InstructionLimitExceeded;
    }

    /// Begin native work whose steps together move the elements of an object. None
    /// may be lost when the budget runs out, as script can go on using the object
    /// once it is renewed. So the budget is raised by `cost` until `finish`; the
    /// instruction after that stops. Accessors and traps that the work calls do not
    /// get what it is raised by: when they use up the budget, the work stops
    /// halfway, as when they throw.
    pub fn begin(self: *Vm, cost: usize) Error!void {
        std.debug.assert(self.raised_by == 0);
        const budget = self.limits.max_instructions;
        if (self.instruction_count > budget) return error.InstructionLimitExceeded;
        self.limits.max_instructions +|= cost;
        self.raised_by = self.limits.max_instructions - budget;
    }

    pub fn finish(self: *Vm) void {
        self.limits.max_instructions -= self.raised_by;
        self.raised_by = 0;
    }

    /// `callValue` from work that has begun.
    noinline fn callWithin(self: *Vm, callee: Value, this_val: Value, args: []const Value) Error!Value {
        const raised_by = self.raised_by;
        self.finish();
        defer {
            // A host function can have changed the budget.
            const budget = self.limits.max_instructions;
            self.limits.max_instructions +|= raised_by;
            self.raised_by = self.limits.max_instructions - budget;
        }
        return try self.callValue(callee, this_val, args);
    }

    fn chargeBigIntFormat(self: *Vm, val: Value) Error!void {
        const bi = bigIntData(val) orelse return;
        try self.chargeBigInt(bigint.toStringCost(bi, 10));
    }

    /// The BigInt held by a primitive or by a wrapper object (`Object(1n)`).
    pub fn bigIntData(val: Value) ?*value.JsBigInt {
        return switch (val) {
            .bigint => |b| b,
            .object => |o| if (o.primitive()) |p| bigIntData(p) else null,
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

    fn arrayIterNext(vm_opaque: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
        const vm: *Vm = @ptrCast(@alignCast(vm_opaque));
        const st = (if (this_val == .object) this_val.object.arrayIter() else null) orelse
            return vm.throwJsError("TypeError", "Receiver is not an Array Iterator");
        const len = switch (st.source) {
            .array => |a| a.items.items.len,
            .typed_array => |ta| if (st.done) 0 else (try typed_arrays.validate(vm, .{ .typed_array = ta })).len(),
            else => if (st.done) 0 else try arrays.lengthOf(vm, st.source),
        };
        if (st.done or st.index >= len) {
            st.done = true;
            return try vm.makeIterResult(.undefined, true);
        }
        const key = Value{ .number = @floatFromInt(st.index) };
        st.index += 1;
        const elem: Value = if (st.what == .keys) .undefined else switch (st.source) {
            .array => |a| try vm.elementAt(a, st.index - 1),
            else => try vm.getProperty(st.source, key),
        };
        return try vm.makeIterResult(switch (st.what) {
            .keys => key,
            .values => elem,
            .entries => try vm.makePair(key, elem),
        }, false);
    }

    pub fn returnThis(_: *anyopaque, _: ?*anyopaque, this_val: Value, _: []const Value) anyerror!Value {
        return this_val;
    }

    fn makePair(self: *Vm, a: Value, b: Value) Error!Value {
        const pair = try self.heap.newArray();
        try pair.items.appendSlice(self.heap.alloc(), &.{ a, b });
        return .{ .array = pair };
    }

    pub fn makeArrayIterator(self: *Vm, arr: *value.JsArray) Error!Value {
        return try self.makeIndexIterator(.{ .array = arr }, .values);
    }

    /// An Array Iterator over any object with a length.
    pub fn makeIndexIterator(self: *Vm, source: Value, what: value.ArrayIterState.What) Error!Value {
        const st = try self.heap.alloc().create(value.ArrayIterState);
        st.* = .{ .source = source, .what = what };
        const iter_obj = try self.heap.newObject(self.array_iterator_proto);
        (try iter_obj.ensureRare(self.heap.alloc())).array_iter = st;
        return .{ .object = iter_obj };
    }

    pub fn installArrayIterator(self: *Vm) Error!void {
        const proto = self.array_iterator_proto;
        try install_fn.method(self, proto, "next", 0, arrayIterNext);
        try install_fn.toStringTag(self, proto, "Array Iterator");
        try install_fn.symbolMethod(self, proto.proto.?, self.sym_iterator, "[Symbol.iterator]", returnThis);
    }

    /// Whether `method`, the `@@iterator` of `val`, has to be called. Native code
    /// steps through the built-in collections by itself.
    fn isUserIterator(val: Value, method: Value) bool {
        return switch (val) {
            .object, .generator, .proxy => method.isCallable(),
            else => method == .function,
        };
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

    /// An iterator that native code steps. `deinit` must be called.
    pub const Iteration = struct {
        vm: *Vm,
        slot: usize,

        pub fn next(self: *const Iteration) Error!?Value {
            try self.vm.chargeBigInt(1);
            return try self.vm.stepIterator(self.slot);
        }

        /// Close the iterator because of `err`; returns the error to go on with.
        pub fn fail(self: *const Iteration, err: Error) Error {
            if (err != error.JsException) return err;
            const thrown = self.vm.thrown;
            self.vm.closeIterator(self.slot) catch |e| if (e != error.JsException) return e;
            self.vm.thrown = thrown;
            return err;
        }

        pub fn deinit(self: *const Iteration) void {
            self.vm.stack.items.len = self.slot - 1;
        }
    };

    /// Iterate over `iterable` with `method`, which the caller read from it.
    pub fn iterateWith(self: *Vm, iterable: Value, method: Value) Error!Iteration {
        const base = self.stack.items.len;
        errdefer self.stack.items.len = base;
        try self.pushIterator(iterable, method);
        return .{ .vm = self, .slot = base + 1 };
    }

    /// Copy the enumerable own properties of `src` into `dst`.
    pub fn copyOwnProps(self: *Vm, dst: *value.JsObject, src: *value.JsObject) Error!void {
        var props = try OwnProps.init(self, src);
        defer props.deinit();
        while (try props.next()) |p| {
            const v = try props.read(p);
            if (p.sym) |sym| {
                try self.chargeSearch(dst.symbol_props.items.len, 0);
                try dst.setSymbol(self.heap.alloc(), sym, v);
            } else {
                try self.storeProp(dst, p.key, v);
            }
        }
    }

    /// `copyOwnProps` for the other kinds of objects, without the keys in `excluded`.
    fn copyOther(self: *Vm, dst: *value.JsObject, src: Value, excluded: []const Value) Error!void {
        const keys = try self.heap.newArray();
        try objects.enumerableKeys(self, src, keys);
        next_key: for (keys.items.items) |key| {
            try self.chargeValueSearch(excluded.len, key);
            for (excluded) |ex| if (ex.strictEquals(key)) continue :next_key;
            try self.defineData(.{ .object = dst }, key, try self.getProperty(src, key));
        }
        const pr = objects.props(src) orelse return;
        const symbols = try self.backing.dupe(value.SymbolProperty, pr.symbol_props.items);
        defer self.backing.free(symbols);
        next_symbol: for (symbols) |p| {
            const key = Value{ .symbol = p.sym };
            try self.chargeSearch(excluded.len, 0);
            for (excluded) |ex| if (ex.strictEquals(key)) continue :next_symbol;
            if (p.enumerable) try self.defineData(.{ .object = dst }, key, try self.getProperty(src, key));
        }
    }

    /// ECMA-262 `CreateDataPropertyOrThrow`.
    pub fn defineData(self: *Vm, obj: Value, key: Value, val: Value) Error!void {
        var desc = value.PropDescriptorInput.hidden(val);
        desc.has_enumerable = true;
        desc.enumerable = true;
        if (!try objects.defineOwnProperty(self, obj, key, desc)) return self.throwJsError("TypeError", "Cannot define property");
    }

    fn makeIterResult(self: *Vm, val: Value, done: bool) Error!Value {
        const obj = try self.heap.newObject(self.object_proto);
        try obj.set(self.heap.alloc(), "value", val);
        try obj.set(self.heap.alloc(), "done", .{ .bool_val = done });
        return .{ .object = obj };
    }

    /// Replace the iterable on top of the stack by the two slots of an iterator.
    fn openIterator(self: *Vm) Error!void {
        const iterable = try self.pop();
        if (iterable.isNullish()) return self.throwJsError("TypeError", "Value is not iterable");
        try self.pushIterator(iterable, try self.getProperty(iterable, .{ .symbol = self.sym_iterator }));
    }

    fn pushIterator(self: *Vm, iterable: Value, method: Value) Error!void {
        if (isUserIterator(iterable, method)) {
            const iter = try self.callValue(method, iterable, &.{});
            if (!iter.isObjectLike()) return self.throwJsError("TypeError", "Iterator is not an object");
            const next_fn = try self.getNamed(iter, "next");
            if (!next_fn.isCallable()) return self.throwJsError("TypeError", "Iterator next is not a function");
            try self.push(iter);
            return try self.push(next_fn);
        }
        if (iterable == .typed_array) _ = try typed_arrays.validate(self, iterable);
        // Arrays are read in place, so that the loop sees changes.
        try self.push(if (iterable == .array or iterable == .typed_array) iterable else .{ .array = try self.collectWith(iterable, method) });
        try self.push(.{ .number = 0 });
    }

    /// The next value of the iterator whose second slot is `slot`, or null at its
    /// end. While its `next` runs it counts as finished: it is not closed when
    /// that throws.
    fn stepIterator(self: *Vm, slot: usize) Error!?Value {
        const iter = self.stack.items[slot - 1];
        const next = self.stack.items[slot];
        self.stack.items[slot] = .undefined;
        switch (next) {
            .undefined => return null,
            .number => |n| {
                const idx: usize = @intFromFloat(n);
                const elem = if (iter == .typed_array) elem: {
                    const ta = try typed_arrays.validate(self, iter);
                    if (idx >= ta.len()) return null;
                    break :elem try typed_arrays.get(self, ta, idx);
                } else elem: {
                    if (idx >= iter.array.items.items.len) return null;
                    break :elem try self.elementAt(iter.array, idx);
                };
                self.stack.items[slot] = .{ .number = n + 1 };
                return elem;
            },
            else => {},
        }
        const step = try self.callValue(next, iter, &.{});
        if (!step.isObjectLike()) return self.throwJsError("TypeError", "Iterator result is not an object");
        if ((try self.getNamed(step, "done")).isTruthy()) return null;
        const val = try self.getNamed(step, "value");
        self.stack.items[slot] = next;
        return val;
    }

    /// ECMA-262 `IteratorClose`, unless the iterator is finished.
    fn closeIterator(self: *Vm, slot: usize) Error!void {
        const iter = self.stack.items[slot - 1];
        const next = self.stack.items[slot];
        self.stack.items[slot] = .undefined;
        if (next == .undefined or next == .number) return;
        const ret = try self.getNamed(iter, "return");
        if (ret.isNullish()) return;
        const res = try self.callValue(ret, iter, &.{});
        if (!res.isObjectLike()) return self.throwJsError("TypeError", "Iterator result is not an object");
    }

    pub fn collectIterable(self: *Vm, iterable: Value) Error!*value.JsArray {
        if (iterable.isNullish()) {
            return self.throwJsError("TypeError", "Value is not iterable");
        }
        return try self.collectWith(iterable, try self.getProperty(iterable, .{ .symbol = self.sym_iterator }));
    }

    /// `collectIterable` with the `@@iterator` method the caller read from it.
    pub fn collectWith(self: *Vm, iterable: Value, method: Value) Error!*value.JsArray {
        if (isUserIterator(iterable, method)) {
            const iter_obj = try self.callValue(method, iterable, &.{});
            if (iter_obj.isNullish()) {
                return self.throwJsError("TypeError", "Iterator result is not an object");
            }
            const next_fn = try self.getNamed(iter_obj, "next");
            if (next_fn != .function and next_fn != .native_fn) {
                return self.throwJsError("TypeError", "Iterator next is not a function");
            }
            const out = try self.heap.newArray();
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
                const done_v = try self.getNamed(step, "done");
                if (done_v.isTruthy()) break;
                const elem_v = try self.getNamed(step, "value");
                try out.items.append(self.heap.alloc(), elem_v);
            }
            return out;
        }

        const arr = try self.heap.newArray();
        switch (iterable) {
            .array => |a| {
                var i: usize = 0;
                while (i < a.items.items.len) : (i += 1) {
                    if (self.instruction_count >= self.limits.max_instructions) return error.InstructionLimitExceeded;
                    self.instruction_count += 1;
                    try arr.items.append(self.heap.alloc(), try self.elementAt(a, i));
                }
            },
            .typed_array => |ta| {
                for (0..(try typed_arrays.validate(self, iterable)).len()) |i| {
                    if (self.instruction_count >= self.limits.max_instructions) return error.InstructionLimitExceeded;
                    self.instruction_count += 1;
                    try arr.items.append(self.heap.alloc(), try typed_arrays.get(self, ta, i));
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

    /// The prototype of errors with this name. Names of no standard class, such as
    /// those of DOM exceptions, belong to plain errors.
    pub fn errorProtoForName(self: *const Vm, name: []const u8) *value.JsObject {
        const named = [_]struct { []const u8, *value.JsObject }{
            .{ "TypeError", self.type_error_proto },
            .{ "RangeError", self.range_error_proto },
            .{ "ReferenceError", self.reference_error_proto },
            .{ "SyntaxError", self.syntax_error_proto },
            .{ "AggregateError", self.aggregate_error_proto },
            .{ "EvalError", self.eval_error_proto },
            .{ "URIError", self.uri_error_proto },
        };
        for (named) |class| {
            if (std.mem.eql(u8, name, class[0])) return class[1];
        }
        return self.error_proto;
    }

    /// Whether errors with this name need a `name` property of their own.
    pub fn isUnlistedErrorName(self: *const Vm, name: []const u8) bool {
        return self.errorProtoForName(name) == self.error_proto and !std.mem.eql(u8, name, "Error");
    }

    /// ECMA-262 `InstanceofOperator`.
    fn instanceOf(self: *Vm, obj: Value, target: Value) Error!bool {
        if (!target.isObjectLike()) return self.throwJsError("TypeError", "Right-hand side of 'instanceof' is not an object");
        const method = try self.getProperty(target, .{ .symbol = self.sym_has_instance });
        if (!method.isNullish() and !(method == .native_fn and method.native_fn.func == &builtins.functionHasInstance)) {
            if (!method.isCallable()) return self.throwJsError("TypeError", "Symbol.hasInstance is not a function");
            return (try self.callValue(method, target, &.{obj})).isTruthy();
        }
        if (!target.isCallable()) return self.throwJsError("TypeError", "Right-hand side of 'instanceof' is not callable");
        return try self.ordinaryHasInstance(target, obj);
    }

    /// ECMA-262 `OrdinaryHasInstance`.
    pub fn ordinaryHasInstance(self: *Vm, ctor: Value, obj: Value) Error!bool {
        if (!ctor.isCallable()) return false;
        if (builtins.boundTarget(ctor)) |target| {
            if (self.call_depth >= self.limits.max_call_depth) return error.CallDepthExceeded;
            self.call_depth += 1;
            defer self.call_depth -= 1;
            return try self.instanceOf(obj, target);
        }
        if (!obj.isObjectLike()) return false;
        const target = try self.getNamed(ctor, "prototype");
        const proto = try objects.ensureProps(self, target) orelse
            return self.throwJsError("TypeError", "Function has a prototype that is not an object");
        return protoChainContains(objects.protoOf(self, obj), proto);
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

    /// The handler for `thrown`, taking those inside it off the stack.
    fn takeHandler(self: *const Vm, try_stack: *std.ArrayListUnmanaged(TryHandler)) ?TryHandler {
        while (try_stack.pop()) |handler| {
            if (handler.is_finally or !self.isReturning()) return handler;
        }
        return null;
    }

    fn handlerFor(self: *const Vm, err: Error, try_stack: *std.ArrayListUnmanaged(TryHandler)) ?TryHandler {
        return if (err == error.JsException) self.takeHandler(try_stack) else null;
    }

    fn isReturning(self: *const Vm) bool {
        const thrown = self.thrown orelse return false;
        return thrown == .symbol and thrown.symbol == self.return_marker;
    }

    fn readProp(self: *Vm, prop: anytype, receiver: Value) Error!Value {
        if (prop.getter) |getter| return try self.callValue(getter, receiver, &.{});
        return prop.val;
    }

    pub fn getSymbolProperty(self: *Vm, obj: Value, sym: *value.JsSymbol) Error!Value {
        return try self.getSymbolWithReceiver(obj, sym, obj);
    }

    fn getSymbolWithReceiver(self: *Vm, obj: Value, sym: *value.JsSymbol, receiver: Value) Error!Value {
        if (obj.isNullish()) return self.throwJsError("TypeError", "Cannot read properties of null or undefined");
        if (sym.is_private) return try classes.privateGet(self, obj, sym);
        if (obj == .proxy) return try self.proxyGet(obj.proxy, .{ .symbol = sym }, receiver);
        if (objects.props(obj)) |pr| {
            if (try self.findOwnSymbol(pr, sym)) |p| return try self.readProp(p, receiver);
        }
        if (objects.protoOf(self, obj)) |proto| {
            if (try self.findSymbol(proto, sym)) |p| return try self.readProp(p, receiver);
        }
        return .undefined;
    }

    pub fn getProperty(self: *Vm, obj: Value, key_val: Value) Error!Value {
        return try self.getPropertyWithReceiver(obj, key_val, obj);
    }

    /// `getProperty` for a name that the engine knows.
    pub fn getNamed(self: *Vm, obj: Value, name: []const u8) Error!Value {
        // The trap of a proxy can keep the key.
        if (obj.isNullish() or obj == .proxy) return try self.getProperty(obj, .{ .string = try self.heap.newString(name) });
        return try self.getText(obj, name, obj);
    }

    /// Room for the text of an index.
    pub const KeyBuffer = [20]u8;

    /// The text of a property key that is not a symbol. That of an index is written
    /// to `buf`, as a string object for each would soon use up the heap. Converting
    /// other values can run script.
    pub fn keyText(self: *Vm, val: Value, buf: *KeyBuffer) Error![]const u8 {
        if (val == .number and val.number >= 0 and val.number < 9007199254740992 and @trunc(val.number) == val.number) {
            return std.fmt.bufPrint(buf, "{d}", .{@as(u64, @intFromFloat(val.number))}) catch unreachable;
        }
        return (try self.valueToString(val)).bytes;
    }

    /// The index that an element is read or written with, if `val` is one.
    fn elementIndex(val: Value) ?usize {
        if (val != .number) return null;
        const n = val.number;
        return if (n >= 0 and n < std.math.maxInt(u32) and @trunc(n) == n) @intFromFloat(n) else null;
    }

    pub fn getPropertyWithReceiver(self: *Vm, obj: Value, key_val: Value, receiver: Value) Error!Value {
        if (obj.isNullish()) return self.throwJsError("TypeError", "Cannot read properties of null or undefined");
        if (key_val == .symbol) return try self.getSymbolWithReceiver(obj, key_val.symbol, receiver);
        if (obj == .proxy) return try self.proxyGet(obj.proxy, key_val, receiver);
        if (elementIndex(key_val)) |i| switch (obj) {
            .array => |a| if (a.at(i)) |item| return item,
            .typed_array => |ta| return try typed_arrays.get(self, ta, i),
            else => {},
        };
        var buf: KeyBuffer = undefined;
        return try self.getText(obj, try self.keyText(key_val, &buf), receiver);
    }

    /// The property `key` of anything but a proxy.
    fn getText(self: *Vm, obj: Value, key: []const u8, receiver: Value) Error!Value {
        switch (obj) {
            .object => |o| {
                const p = try self.find(o, key) orelse return .undefined;
                return try self.readProp(p, receiver);
            },
            .array, .string, .regexp => {
                if (try objects.ownProperty(self, obj, key)) |p| return try self.readProp(p, receiver);
            },
            .typed_array => |ta| if (try objects.elementKey(self, key)) |i| return try typed_arrays.get(self, ta, i),
            .function => |f| {
                if (!f.fields_in_props and (f.props == null or try self.findOwn(f.props.?, key) == null)) {
                    if (std.mem.eql(u8, key, "name")) return .{ .string = try self.heap.newString(f.name) };
                    if (std.mem.eql(u8, key, "length")) return .{ .number = @floatFromInt(f.param_count) };
                }
                if (std.mem.eql(u8, key, "prototype")) {
                    if (f.prototype) |proto| return proto.asValue();
                }
            },
            .native_fn => |nf| if (!nf.fields_in_props and (nf.props == null or try self.findOwn(nf.props.?, key) == null)) {
                if (std.mem.eql(u8, key, "name")) return .{ .string = try self.heap.newString(nf.name) };
                if (std.mem.eql(u8, key, "length")) return .{ .number = @floatFromInt(nf.length) };
            },
            .err => |e| if (e.props == null) {
                if (std.mem.eql(u8, key, "name") and self.isUnlistedErrorName(e.name)) return .{ .string = try self.heap.newString(e.name) };
                if (std.mem.eql(u8, key, "message")) return .{ .string = try self.heap.newString(e.message) };
                if (std.mem.eql(u8, key, "cause")) if (e.cause) |cause| return cause;
                if (std.mem.eql(u8, key, "errors")) if (e.errors) |errors| return .{ .array = errors };
            },
            else => {},
        }
        if (try objects.slotValue(self, obj, key)) |v| return v;
        if (objects.props(obj)) |pr| {
            if (try self.findOwn(pr, key)) |p| return try self.readProp(p, receiver);
        }
        if (objects.protoOf(self, obj)) |proto| {
            if (try self.find(proto, key)) |p| return try self.readProp(p, receiver);
        }
        return .undefined;
    }

    fn setSymbolPropertyChecked(self: *Vm, obj: Value, sym: *value.JsSymbol, val: Value, receiver: Value) Error!bool {
        if (obj.isNullish()) return self.throwJsError("TypeError", "Cannot set properties of null or undefined");
        if (obj == .proxy) return try self.proxySet(obj.proxy, .{ .symbol = sym }, val, receiver);
        const own = if (objects.props(obj)) |pr| try self.findOwnSymbol(pr, sym) else null;
        const found = own orelse if (objects.protoOf(self, obj)) |proto| try self.findSymbol(proto, sym) else null;
        if (found) |p| {
            if (p.setter) |setter| {
                _ = try self.callValue(setter, receiver, &.{val});
                return true;
            }
            if (p.getter != null or !p.writable) return false;
        }
        if (obj == .array and obj.array.frozen) return false;
        const pr = try objects.ensureProps(self, obj) orelse return false;
        try self.chargeSearch(pr.symbol_props.items.len, 0);
        return try pr.setSymbolChecked(self.heap.alloc(), sym, val);
    }

    fn setSymbolProperty(self: *Vm, obj: Value, sym: *value.JsSymbol, val: Value) Error!void {
        _ = try self.setSymbolPropertyChecked(obj, sym, val, obj);
    }

    pub fn setProperty(self: *Vm, obj: Value, key_val: Value, val: Value) Error!void {
        _ = try self.setPropertyChecked(obj, key_val, val, obj);
    }

    pub fn setPropertyChecked(self: *Vm, obj: Value, key_val: Value, val: Value, receiver: Value) Error!bool {
        if (key_val == .symbol and key_val.symbol.is_private) {
            if (obj.isNullish()) return self.throwJsError("TypeError", "Cannot set properties of null or undefined");
            try classes.privateSet(self, obj, key_val.symbol, val);
            return true;
        }
        if (obj == .proxy) {
            return try self.proxySet(obj.proxy, key_val, val, receiver);
        }
        if (obj.isNullish()) return self.throwJsError("TypeError", "Cannot set properties of null or undefined");
        if (key_val == .symbol) return try self.setSymbolPropertyChecked(obj, key_val.symbol, val, receiver);
        var buf: KeyBuffer = undefined;
        const key = try self.keyText(key_val, &buf);

        switch (obj) {
            .object => |o| {
                var compared: usize = 0;
                const replaced = o.replaceOwn(key, val, &compared);
                try self.chargeSearch(compared, key.len);
                if (replaced) return true;
            },
            .array => |arr| {
                if (arr.frozen) return false;
                if (std.mem.eql(u8, key, "length")) {
                    if (arr.length_fixed) return false;
                    const len = try arrays.toLength(self, val);
                    if (arr.length_fixed or arr.frozen) return false;
                    return try arrays.setLengthTo(self, arr, len);
                }
                if (objects.arrayIndex(key)) |idx| {
                    if (arr.specialAt(idx)) |p| {
                        if (p.isAccessor()) {
                            const setter = p.setter orelse return false;
                            _ = try self.callValue(setter, receiver, &.{val});
                            return true;
                        }
                        if (!p.writable) return false;
                        p.val = val;
                        arr.items.items[idx] = val;
                        return true;
                    }
                    if (idx >= self.limits.heap.max_heap_objects) return error.HeapLimitExceeded;
                    const len = arr.items.items.len;
                    if (idx >= len or arr.isHole(idx)) {
                        var compared: usize = 0;
                        const inherited = if (objects.protoOf(self, obj)) |proto| proto.getIndexProp(key, &compared) else null;
                        try self.chargeSearch(compared, key.len);
                        if (inherited) |p| {
                            if (p.isAccessor()) {
                                const setter = p.setter orelse return false;
                                _ = try self.callValue(setter, receiver, &.{val});
                                return true;
                            }
                            if (!p.writable) return false;
                        }
                        if (!arr.extensible or arr.sealed or (idx >= len and arr.length_fixed)) return false;
                    }
                    if (idx == len) {
                        try arr.items.append(self.heap.alloc(), val);
                        return true;
                    }
                    if (idx > len) try arr.grow(self.heap.alloc(), idx + 1);
                    arr.put(idx, val);
                    return true;
                }
                if (!arr.extensible or arr.sealed) {
                    if (arr.props == null or try self.findOwn(arr.props.?, key) == null) return false;
                }
            },
            .regexp => |r| {
                if (std.mem.eql(u8, key, "lastIndex")) {
                    if (val == .string) try self.chargeText(val.string.bytes.len);
                    const n = val.toNumber();
                    if (std.math.isNan(n) or n < 0) {
                        r.last_index = 0;
                    } else {
                        r.last_index = value.saturatingInt(usize, n);
                    }
                    return true;
                }
            },
            .url => |u| {
                const s = (try self.valueToString(val)).bytes;
                try self.chargeElements(s.len);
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
            },
            .function => |f| if (std.mem.eql(u8, key, "prototype") and f.prototype != null) {
                if (f.is_class) return false;
                f.prototype = try objects.ensureProps(self, val) orelse return try objects.dropPrototype(self, f, val);
                return true;
            },
            .typed_array => |ta| if (try objects.elementKey(self, key)) |idx| {
                if (obj.strictEquals(receiver)) {
                    // The conversion can run script that shortens the array.
                    ta.put(idx, try typed_arrays.toBits(self, ta.kind, val));
                    return true;
                }
                if (idx >= ta.len()) return true;
                if (!receiver.isObjectLike()) return false;
                var desc = value.PropDescriptorInput.hidden(val);
                desc.has_enumerable = true;
                desc.enumerable = true;
                return try objects.defineOwnProperty(self, receiver, key_val, desc);
            },
            else => {},
        }
        const own = if (obj == .function or obj == .native_fn or obj == .err)
            try objects.ownProperty(self, obj, key)
        else if (objects.props(obj)) |pr| try self.findOwn(pr, key) else null;
        const found = own orelse if (objects.protoOf(self, obj)) |proto| try self.find(proto, key) else null;
        if (found) |p| {
            if (p.setter) |setter| {
                _ = try self.callValue(setter, receiver, &.{val});
                return true;
            }
            if (p.getter != null or !p.writable) return false;
        }
        if (found == null and try objects.slotValue(self, obj, key) != null) return false;
        // Primitives have no properties to change.
        const pr = try objects.ensureProps(self, obj) orelse return false;
        try self.chargeSearch(pr.props.items.len, key.len);
        return try pr.setChecked(self.heap.alloc(), key, val);
    }

    pub fn hasProperty(self: *Vm, obj: Value, key_val: Value) Error!bool {
        if (key_val == .symbol and key_val.symbol.is_private) return try classes.privateHas(self, obj, key_val.symbol);
        if (obj == .proxy) return try self.proxyHas(obj.proxy, key_val);
        const proto = objects.protoOf(self, obj);
        if (key_val == .symbol) {
            if (objects.props(obj)) |pr| if (try self.findOwnSymbol(pr, key_val.symbol) != null) return true;
            return if (proto) |p| try self.findSymbol(p, key_val.symbol) != null else false;
        }
        var buf: KeyBuffer = undefined;
        const key = try self.keyText(key_val, &buf);
        if (obj == .object) return try self.find(obj.object, key) != null;
        if (obj == .typed_array) if (try objects.elementKey(self, key)) |i| return i < obj.typed_array.len();
        if (try objects.ownProperty(self, obj, key) != null) return true;
        if (try objects.slotValue(self, obj, key) != null) return true;
        return if (proto) |p| try self.find(p, key) != null else false;
    }

    pub fn deleteProperty(self: *Vm, obj: Value, key_val: Value) Error!bool {
        if (obj == .proxy) return try self.proxyDeleteProperty(obj.proxy, key_val);
        if (key_val == .symbol) {
            const pr = objects.props(obj) orelse return true;
            try self.chargeSearch(pr.symbol_props.items.len, 0);
            return pr.deleteSymbol(key_val.symbol);
        }
        var buf: KeyBuffer = undefined;
        return try objects.deleteOwn(self, obj, try self.keyText(key_val, &buf));
    }

    pub fn ownKeys(self: *Vm, obj: Value) Error!*value.JsArray {
        if (obj == .proxy) return try self.proxyOwnKeys(obj.proxy);
        const out = try self.heap.newArray();
        try objects.ownKeys(self, obj, out);
        return out;
    }

    /// What an operation on a proxy works with, read once: the script it runs can
    /// revoke the proxy.
    const ProxyOperation = struct { target: Value, handler: Value, trap: ?Value };

    fn proxyOperation(self: *Vm, pr: *value.JsProxy, trap_name: []const u8) Error!ProxyOperation {
        const handler = pr.handler orelse {
            return self.throwJsError("TypeError", "Cannot perform operation on a proxy that has been revoked");
        };
        const target = pr.target;
        const trap = try self.getNamed(handler, trap_name);
        if (trap.isNullish()) return .{ .target = target, .handler = handler, .trap = null };
        if (!trap.isCallable()) {
            return self.throwJsError("TypeError", "Proxy trap is not a function");
        }
        return .{ .target = target, .handler = handler, .trap = trap };
    }

    fn enterProxy(self: *Vm) Error!void {
        if (self.call_depth >= self.limits.max_call_depth) return error.CallDepthExceeded;
        self.call_depth += 1;
    }

    /// The property key `val` stands for. Converting it can run script.
    fn propertyKey(self: *Vm, val: Value) Error!Value {
        // A number becomes a string when a trap gets it.
        return if (val == .symbol or val == .number) val else .{ .string = try self.valueToString(val) };
    }

    fn trapKey(self: *Vm, key: Value) Error!Value {
        return if (key == .symbol) key else .{ .string = try self.valueToString(key) };
    }

    fn proxyGet(self: *Vm, pr: *value.JsProxy, key_val: Value, receiver: Value) Error!Value {
        try self.enterProxy();
        defer self.call_depth -= 1;
        const key = try self.propertyKey(key_val);
        const op = try self.proxyOperation(pr, "get");
        const trap = op.trap orelse return try self.getPropertyWithReceiver(op.target, key, receiver);
        return try self.callValue(trap, op.handler, &.{ op.target, try self.trapKey(key), receiver });
    }

    fn proxySet(self: *Vm, pr: *value.JsProxy, key_val: Value, val: Value, receiver: Value) Error!bool {
        try self.enterProxy();
        defer self.call_depth -= 1;
        const key = try self.propertyKey(key_val);
        const op = try self.proxyOperation(pr, "set");
        const trap = op.trap orelse return try self.setPropertyChecked(op.target, key, val, receiver);
        return (try self.callValue(trap, op.handler, &.{ op.target, try self.trapKey(key), val, receiver })).isTruthy();
    }

    fn proxyHas(self: *Vm, pr: *value.JsProxy, key_val: Value) Error!bool {
        try self.enterProxy();
        defer self.call_depth -= 1;
        const key = try self.propertyKey(key_val);
        const op = try self.proxyOperation(pr, "has");
        const trap = op.trap orelse return try self.hasProperty(op.target, key);
        return (try self.callValue(trap, op.handler, &.{ op.target, try self.trapKey(key) })).isTruthy();
    }

    pub fn proxySetProto(self: *Vm, pr: *value.JsProxy, proto: ?*value.JsObject) Error!bool {
        try self.enterProxy();
        defer self.call_depth -= 1;
        const op = try self.proxyOperation(pr, "setPrototypeOf");
        const trap = op.trap orelse return try objects.setProto(self, op.target, proto);
        return (try self.callValue(trap, op.handler, &.{ op.target, if (proto) |p| p.asValue() else .null_val })).isTruthy();
    }

    fn proxyDeleteProperty(self: *Vm, pr: *value.JsProxy, key_val: Value) Error!bool {
        try self.enterProxy();
        defer self.call_depth -= 1;
        const key = try self.propertyKey(key_val);
        const op = try self.proxyOperation(pr, "deleteProperty");
        const trap = op.trap orelse return try self.deleteProperty(op.target, key);
        return (try self.callValue(trap, op.handler, &.{ op.target, try self.trapKey(key) })).isTruthy();
    }

    fn proxyOwnKeys(self: *Vm, pr: *value.JsProxy) Error!*value.JsArray {
        try self.enterProxy();
        defer self.call_depth -= 1;
        const op = try self.proxyOperation(pr, "ownKeys");
        const trap = op.trap orelse return try self.ownKeys(op.target);
        const res = try self.callValue(trap, op.handler, &.{op.target});
        if (!res.isObjectLike()) {
            return self.throwJsError("TypeError", "Proxy ownKeys trap must return an object");
        }
        const out = try self.heap.newArray();
        const len = if (res == .array) res.array.items.items.len else len: {
            const length = try self.getNamed(res, "length");
            if (length == .string) try self.chargeText(length.string.bytes.len);
            const n = length.toNumber();
            break :len if (std.math.isNan(n) or n <= 0) 0 else @as(usize, @intFromFloat(@min(@trunc(n), 10_000.0)));
        };
        for (0..len) |i| {
            const k = if (res == .array) try self.elementAt(res.array, i) else try self.getProperty(res, .{ .number = @floatFromInt(i) });
            if (k != .string and k != .symbol) {
                return self.throwJsError("TypeError", "Proxy ownKeys trap must return strings or symbols");
            }
            try out.items.append(self.heap.alloc(), k);
        }
        return out;
    }

    pub fn callValue(self: *Vm, callee: Value, this_val: Value, args: []const Value) Error!Value {
        if (self.raised_by != 0) {
            @branchHint(.unlikely);
            return try self.callWithin(callee, this_val, args);
        }
        if (self.call_depth >= self.limits.max_call_depth) return error.CallDepthExceeded;
        self.call_depth += 1;
        defer self.call_depth -= 1;

        switch (callee) {
            .function => |f| {
                if (f.is_class) return self.throwJsError("TypeError", "Class constructor cannot be invoked without 'new'");
                return try self.callFunction(f, this_val, args, .undefined);
            },
            .native_fn => |nf| {
                try self.chargeElements(native_call_cost);
                // A plain call made while a native constructor is running is not `new`.
                const prev_construct = self.in_construct_call;
                self.in_construct_call = false;
                defer self.in_construct_call = prev_construct;
                return nf.func(@ptrCast(self), nf.ctx, this_val, args) catch |err| {
                    return self.mapNativeError(err);
                };
            },
            .proxy => |pr| {
                const op = try self.proxyOperation(pr, "apply");
                if (!op.target.isCallable()) {
                    return self.throwJsError("TypeError", "Proxy target is not a function");
                }
                if (op.trap) |t| {
                    const args_arr = try self.heap.newArray();
                    try self.chargeElements(args.len);
                    try args_arr.items.appendSlice(self.heap.alloc(), args);
                    return try self.callValue(t, op.handler, &.{ op.target, this_val, .{ .array = args_arr } });
                }
                return try self.callValue(op.target, this_val, args);
            },
            else => return self.throwJsError("TypeError", "Value is not a function"),
        }
    }

    fn callFunction(self: *Vm, f: *value.JsFunction, this_val: Value, args: []const Value, new_target: Value) Error!Value {
        // Nothing but the call itself can hold on to the variables of a function
        // that makes no closures and is not suspended.
        const is_leaf = self.chunks.items[f.chunk_index].is_leaf and !f.is_generator and !f.is_async;
        const spare = if (is_leaf) self.spare_frames.pop() else null;
        const call = spare orelse CallFrame{ .env = try self.heap.newEnv(null), .args = try self.heap.newArray() };
        defer if (is_leaf) self.keepFrame(call);
        const call_env = call.env;
        const args_arr = call.args;
        call_env.parent = f.env;
        try self.chargeBytes(args.len * @sizeOf(Value));
        try args_arr.items.appendSlice(self.heap.alloc(), args);
        try call_env.defineKept(self.heap.alloc(), compiler.args_name, .{ .array = args_arr }, true);
        // Arrow functions share `this` and `new.target` with what they are in.
        const bound_this = if (!f.is_arrow) this_val else if (f.uses_this) f.env.get(compiler.this_name) orelse .undefined else .undefined;
        if (!f.is_arrow) try call_env.defineKept(self.heap.alloc(), compiler.this_name, bound_this, true);
        if (f.uses_new_target or f.is_derived) try call_env.defineKept(self.heap.alloc(), compiler.new_target_name, new_target, true);
        if (f.uses_arguments) try call_env.defineKept(self.heap.alloc(), "arguments", try self.makeArguments(f, args), false);
        const body_ip = self.chunks.items[f.chunk_index].body_ip;
        if (f.is_generator) {
            // The parameters are bound at once; the body waits for `next`.
            _ = try self.runCode(f.chunk_index, body_ip, call_env, bound_this, f);
        }
        const own_proto = if (f.is_generator) try classes.instanceProto(self, .{ .function = f }) else null;
        const gen_proto = own_proto orelse if (f.is_async) self.async_generator_proto else self.generator_proto;
        if (f.is_async and f.is_generator) {
            const gen = try self.heap.newAsyncGenerator(.{
                .state = .suspended_start,
                .proto = gen_proto,
                .chunk_index = f.chunk_index,
                .ip = body_ip,
                .env = call_env,
                .this_val = bound_this,
                .current_fn = f,
            });
            return .{ .async_generator = gen };
        }
        if (f.is_generator) {
            const gen = try self.heap.newGenerator(.{
                .state = .suspended_start,
                .proto = gen_proto,
                .chunk_index = f.chunk_index,
                .ip = body_ip,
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
    }

    /// Keep the variables of a finished call for the next one.
    fn keepFrame(self: *Vm, frame: CallFrame) void {
        frame.env.bindings.clearRetainingCapacity();
        frame.args.items.clearRetainingCapacity();
        self.spare_frames.append(self.backing, frame) catch {};
    }

    fn makeArguments(self: *Vm, f: *value.JsFunction, args: []const Value) Error!Value {
        const alloc = self.heap.alloc();
        const obj = try self.heap.newObject(self.object_proto);
        obj.is_arguments = true;
        try self.chargeElements(property_cost * args.len);
        for (args, 0..) |arg, i| {
            try obj.append(alloc, .{ .key = try std.fmt.allocPrint(alloc, "{d}", .{i}), .val = arg });
        }
        try obj.defineHidden(alloc, "length", .{ .number = @floatFromInt(args.len) });
        if (f.is_strict) {
            const thrower = Value{ .native_fn = self.throw_type_error };
            _ = try obj.defineProperty(alloc, "callee", .{ .has_get = true, .getter = thrower, .has_set = true, .setter = thrower });
        } else {
            try obj.defineHidden(alloc, "callee", .{ .function = f });
        }
        if (try self.findOwnSymbol(self.array_proto, self.sym_iterator)) |p| {
            _ = try obj.defineSymbolProperty(alloc, self.sym_iterator, .hidden(p.val));
        }
        return .{ .object = obj };
    }

    pub fn throwRestricted(vm_opaque: *anyopaque, _: ?*anyopaque, _: Value, _: []const Value) anyerror!Value {
        const vm: *Vm = @ptrCast(@alignCast(vm_opaque));
        return vm.throwJsError("TypeError", "This property cannot be accessed in strict mode");
    }

    pub fn constructValue(self: *Vm, callee: Value, args: []const Value) Error!Value {
        return try self.constructValueWithNewTarget(callee, args, callee);
    }

    pub fn constructValueWithNewTarget(self: *Vm, callee: Value, args: []const Value, new_target: Value) Error!Value {
        if (self.call_depth >= self.limits.max_call_depth) return error.CallDepthExceeded;
        self.call_depth += 1;
        defer self.call_depth -= 1;

        switch (callee) {
            .function => |f| {
                if (!callee.isConstructor()) return self.throwJsError("TypeError", "Value is not a constructor");
                // The constructor of a derived class gets its instance from `super()`.
                if (f.is_derived) return try self.callFunction(f, .undefined, args, new_target);
                const proto = try classes.instanceProto(self, new_target) orelse self.object_proto;
                const instance = Value{ .object = try self.heap.newObject(proto) };
                try classes.initFields(self, f, instance);
                const res = try self.callFunction(f, instance, args, new_target);
                return if (res.isObjectLike()) res else instance;
            },
            .native_fn => |nf| {
                if (!nf.is_constructor or std.mem.eql(u8, nf.name, "Symbol")) {
                    return self.throwJsError("TypeError", "Value is not a constructor");
                }
                try self.chargeElements(native_call_cost);
                const is_subclass = !callee.strictEquals(new_target);
                if (is_subclass and std.mem.eql(u8, nf.name, "Object")) {
                    return .{ .object = try self.heap.newObject(try classes.instanceProto(self, new_target) orelse self.object_proto) };
                }
                const prev_construct = self.in_construct_call;
                self.in_construct_call = true;
                defer self.in_construct_call = prev_construct;
                const res = nf.func(@ptrCast(self), nf.ctx, .undefined, args) catch |err| {
                    return self.mapNativeError(err);
                };
                if (!is_subclass) return res;
                const proto = try classes.instanceProto(self, new_target);
                // A host constructor may return nothing.
                if (!res.isObjectLike()) return .{ .object = try self.heap.newObject(proto orelse self.object_proto) };
                if (proto) |p| _ = try objects.setProto(self, res, p);
                return res;
            },
            .proxy => |pr| {
                const op = try self.proxyOperation(pr, "construct");
                if (!op.target.isConstructor()) {
                    return self.throwJsError("TypeError", "Proxy target is not a constructor");
                }
                if (op.trap) |t| {
                    const args_arr = try self.heap.newArray();
                    try self.chargeElements(args.len);
                    try args_arr.items.appendSlice(self.heap.alloc(), args);
                    const res = try self.callValue(t, op.handler, &.{ op.target, .{ .array = args_arr }, new_target });
                    if (!res.isObjectLike()) {
                        return self.throwJsError("TypeError", "Proxy construct trap must return an object");
                    }
                    return res;
                }
                const same = new_target == .proxy and new_target.proxy == pr;
                return try self.constructValueWithNewTarget(op.target, args, if (same) op.target else new_target);
            },
            else => return self.throwJsError("TypeError", "Value is not a constructor"),
        }
    }

    fn mapNativeError(self: *Vm, err: anyerror) Error {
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
            // An error of the host, for script to catch.
            else => self.throwJsError("Error", @errorName(err)),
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
        return try self.runCode(chunk_idx, self.chunks.items[chunk_idx].code.len, start_env, this_val, current_fn);
    }

    /// Run a chunk from its start until it returns or reaches `end`.
    fn runCode(
        self: *Vm,
        chunk_idx: u32,
        end: usize,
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

        while (ip < end) {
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
                if (self.handlerFor(err, &try_stack)) |handler| {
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

    pub fn stepGenerator(self: *Vm, gen: *value.JsGenerator, mode: GeneratorResumeMode, arg: Value) Error!Value {
        return self.resumeGenerator(gen, mode, arg) catch |err| {
            if (err != error.JsException or !self.isReturning()) return err;
            self.thrown = null;
            return try self.makeIterResult(gen.return_value, true);
        };
    }

    fn resumeGenerator(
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
            switch (mode) {
                .next => {
                    const next_fn = try self.getNamed(inner_iter, "next");
                    if (!next_fn.isCallable()) {
                        return self.throwJsError("TypeError", "Delegated iterator next is not a function");
                    }
                    if (self.callValue(next_fn, inner_iter, &.{arg})) |step| {
                        if (!step.isObjectLike()) {
                            return self.throwJsError("TypeError", "Iterator result is not an object");
                        }
                        const done_v = try self.getNamed(step, "done");
                        const val_v = try self.getNamed(step, "value");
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
                    const ret_fn = try self.getNamed(inner_iter, "return");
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
                    const done_v = try self.getNamed(step, "done");
                    const val_v = try self.getNamed(step, "value");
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
                    const throw_fn = try self.getNamed(inner_iter, "throw");
                    if (throw_fn.isNullish()) {
                        const ret_fn = try self.getNamed(inner_iter, "return");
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
                            const done_v = try self.getNamed(step, "done");
                            const val_v = try self.getNamed(step, "value");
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
                .is_finally = sh.is_finally,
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
                    gen.return_value = arg;
                    self.thrown = .{ .symbol = self.return_marker };
                    if (self.takeHandler(&try_stack)) |handler| {
                        self.stack.items.len = handler.stack_height;
                        env = handler.env;
                        ip = handler.catch_ip;
                    } else {
                        self.stack.items.len = base_stack;
                        return error.JsException;
                    }
                },
                .throw_err => {
                    self.thrown = arg;
                    if (self.takeHandler(&try_stack)) |handler| {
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
                        .is_finally = h.is_finally,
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
                    const next_fn = try self.getNamed(inner_iter, "next");
                    if (!next_fn.isCallable()) {
                        self.stack.items.len = base_stack;
                        return self.throwJsError("TypeError", "Delegated iterator next is not a function");
                    }
                    if (self.callValue(next_fn, inner_iter, &.{})) |step| {
                        if (!step.isObjectLike()) {
                            self.stack.items.len = base_stack;
                            return self.throwJsError("TypeError", "Iterator result is not an object");
                        }
                        const done_v = try self.getNamed(step, "done");
                        const val_v = try self.getNamed(step, "value");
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
                                .is_finally = h.is_finally,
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
                        if (self.handlerFor(err, &try_stack)) |handler| {
                            self.stack.items.len = handler.stack_height;
                            env = handler.env;
                            ip = handler.catch_ip;
                            continue;
                        }
                        self.stack.items.len = base_stack;
                        return err;
                    }
                } else |err| {
                    if (self.handlerFor(err, &try_stack)) |handler| {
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
                if (self.handlerFor(err, &try_stack)) |handler| {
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
                .is_finally = sh.is_finally,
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
                self.thrown = resume_val;
                if (self.takeHandler(&try_stack)) |handler| {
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
                        .is_finally = h.is_finally,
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
                        const next_fn = self.getNamed(inner_iter, "next") catch |err| {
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
                        const ret_fn = self.getNamed(inner_iter, "return") catch |err| {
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
                        const thr_fn = self.getNamed(inner_iter, "throw") catch |err| {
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
                    const done_v = self.getNamed(arg, "done") catch |err| {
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
                    const val_v = self.getNamed(arg, "value") catch |err| {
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
                .is_finally = sh.is_finally,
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
                self.thrown = resume_val;
                if (self.takeHandler(&try_stack)) |handler| {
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
                        .is_finally = h.is_finally,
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
                    if (self.handlerFor(err, &try_stack)) |handler| {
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
                const next_fn = self.getNamed(inner_iter, "next") catch |err| {
                    if (self.handlerFor(err, &try_stack)) |handler| {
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
                    if (self.handlerFor(err, &try_stack)) |handler| {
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
                        .is_finally = h.is_finally,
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
    /// ECMA-262 `ToNumeric`: a Number or a BigInt.
    pub fn toNumeric(self: *Vm, val: Value) Error!Value {
        if (val == .number) return val;
        const prim = try self.toPrimitive(val, .number);
        if (prim == .string) try self.chargeText(prim.string.bytes.len);
        if (prim == .symbol) return self.throwJsError("TypeError", "Cannot convert a Symbol value to a number");
        return if (prim == .bigint) prim else .{ .number = prim.toNumber() };
    }

    /// ECMA-262 `ToNumber`.
    pub fn toNumber(self: *Vm, val: Value) Error!f64 {
        const numeric = try self.toNumeric(val);
        if (numeric == .bigint) return self.throwJsError("TypeError", "Cannot convert a BigInt value to a number");
        return numeric.number;
    }

    /// ECMA-262 `ToIntegerOrInfinity`.
    pub fn toIntegerOrInfinity(self: *Vm, val: Value) Error!f64 {
        const n = try self.toNumber(val);
        // The sum turns -0 into 0.
        return if (std.math.isNan(n)) 0 else @trunc(n) + 0;
    }

    /// ECMA-262 `ToObject`: primitives get a wrapper object.
    pub fn toObject(self: *Vm, val: Value) Error!Value {
        if (val.isObjectLike()) return val;
        const proto = objects.protoOf(self, val) orelse {
            return self.throwJsError("TypeError", "Cannot convert undefined or null to object");
        };
        const obj = try self.heap.newObject(proto);
        (try obj.ensureRare(self.heap.alloc())).primitive = val;
        if (val == .string) {
            const alloc = self.heap.alloc();
            const bytes = val.string.bytes;
            try self.chargeElements(property_cost * bytes.len);
            try obj.props.ensureTotalCapacityPrecise(alloc, bytes.len + 1);
            for (0..bytes.len) |i| {
                const char = try self.heap.newString(bytes[i..][0..1]);
                const key = try std.fmt.allocPrint(alloc, "{d}", .{i});
                try obj.append(alloc, .{ .key = key, .val = .{ .string = char }, .writable = false, .configurable = false });
            }
            try obj.append(alloc, .{ .key = "length", .val = .{ .number = @floatFromInt(bytes.len) }, .writable = false, .enumerable = false, .configurable = false });
        }
        return .{ .object = obj };
    }

    /// The operators that work on two Numbers or two BigInts.
    fn arithmetic(self: *Vm, op: compiler.OpCode, a_val: Value, b_val: Value) Error!Value {
        const a_num = try self.toNumeric(a_val);
        const b_num = try self.toNumeric(b_val);
        if (a_num == .bigint or b_num == .bigint) {
            if (op == .ushr and a_num == .bigint and b_num == .bigint) {
                return self.throwJsError("TypeError", "BigInts have no unsigned right shift, use >> instead");
            }
            return try self.bigIntBinary(op, a_num, b_num);
        }
        const a = a_num.number;
        const b = b_num.number;
        const shift: u5 = @truncate(@as(u32, @bitCast(b_num.toInt32())));
        return .{ .number = switch (op) {
            .add => a + b,
            .sub => a - b,
            .mul => a * b,
            .div => a / b,
            .mod => numbers.remainder(a, b),
            .pow => numbers.power(a, b),
            .bit_and => @floatFromInt(a_num.toInt32() & b_num.toInt32()),
            .bit_or => @floatFromInt(a_num.toInt32() | b_num.toInt32()),
            .bit_xor => @floatFromInt(a_num.toInt32() ^ b_num.toInt32()),
            .shl => @floatFromInt(a_num.toInt32() << shift),
            .shr => @floatFromInt(a_num.toInt32() >> shift),
            .ushr => @floatFromInt(@as(u32, @bitCast(a_num.toInt32())) >> shift),
            else => unreachable,
        } };
    }

    /// `a < b` and the other relational operators.
    fn compareRelational(self: *Vm, op: compiler.OpCode, a_val: Value, b_val: Value) Error!bool {
        var a = try self.toPrimitive(a_val, .number);
        var b = try self.toPrimitive(b_val, .number);
        const order: ?std.math.Order = if (a == .string and b == .string)
            try self.orderText(a.string.bytes, b.string.bytes)
        else if (a == .bigint or b == .bigint)
            try self.compareBigIntRelational(a, b)
        else blk: {
            a = try self.toNumeric(a);
            b = try self.toNumeric(b);
            if (std.math.isNan(a.number) or std.math.isNan(b.number)) break :blk null;
            break :blk std.math.order(a.number, b.number);
        };
        const ord = order orelse return false;
        return switch (op) {
            .lt => ord == .lt,
            .lte => ord != .gt,
            .gt => ord == .gt,
            .gte => ord != .lt,
            else => unreachable,
        };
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

    pub fn orderText(self: *Vm, a: []const u8, b: []const u8) Error!std.math.Order {
        try self.chargeScan(@min(a.len, b.len));
        return std.mem.order(u8, a, b);
    }

    pub fn strictEqualsCharged(self: *Vm, a: Value, b: Value) Error!bool {
        if (a == .bigint and b == .bigint) {
            try self.chargeBigInt(bigint.linearCost(a.bigint.limbs.len, b.bigint.limbs.len));
        }
        // Only strings of the same length are compared.
        if (a == .string and b == .string and a.string.bytes.len == b.string.bytes.len) {
            try self.chargeBytes(a.string.bytes.len);
        }
        return a.strictEquals(b);
    }

    fn looseEqualsCharged(self: *Vm, a_in: Value, b_in: Value) Error!bool {
        var a = a_in;
        var b = b_in;
        // Two objects compare by identity, and null/undefined never coerce.
        if (a.isObjectLike() != b.isObjectLike() and !a.isNullish() and !b.isNullish()) {
            a = try self.toPrimitive(a, .default);
            b = try self.toPrimitive(b, .default);
        }
        if (a == .bigint) {
            if (b.isNullish() or b == .symbol or b.isObjectLike()) return false;
            return (try self.compareBigInt(a.bigint, b)) == .eq;
        }
        if (b == .bigint) return try self.looseEqualsCharged(b, a);
        if (std.meta.activeTag(a) == std.meta.activeTag(b)) return try self.strictEqualsCharged(a, b);
        // A string is converted to compare it with a number or a boolean.
        for ([_]Value{ a, b }, [_]Value{ b, a }) |text, other| {
            if (text == .string and (other == .number or other == .bool_val)) try self.chargeText(text.string.bytes.len);
        }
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
                    .regex, .template, .names => return self.throwJsError("TypeError", "Unexpected constant"),
                    .func_proto => return self.throwJsError("TypeError", "Unexpected func_proto constant"),
                }
            },
            .push_undef => try self.push(.undefined),
            .push_null => try self.push(.null_val),
            .push_true => try self.push(.{ .bool_val = true }),
            .push_false => try self.push(.{ .bool_val = false }),
            .push_this => try self.push(this_val),
            .get_this => {
                const this = if (try self.findVar(env.*, compiler.this_name)) |b| b.val else .undefined;
                if (this == .undefined) return self.throwJsError("ReferenceError", "Must call super constructor before accessing 'this'");
                try self.push(this);
            },
            .pop => _ = try self.pop(),
            .tuck3 => {
                const c = try self.pop();
                const b = try self.pop();
                const a = try self.pop();
                for ([_]Value{ c, a, b, c }) |v| try self.push(v);
            },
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
                if (inst.operand > 0) try self.declareLets(env.*, chunk.consts[inst.operand - 1].names);
            },
            .pop_env => {
                if (env.*.parent) |p| env.* = p;
            },
            .declare_lets => {
                try self.declareLets(env.*, chunk.consts[inst.operand].names);
            },
            .clone_env => {
                try self.chargeBytes(env.*.bindings.items.len * @sizeOf(value.Binding));
                const copy = try self.heap.newEnv(env.*.parent);
                try copy.bindings.appendSlice(self.heap.alloc(), env.*.bindings.items);
                env.* = copy;
            },
            .declare_var => {
                const name = chunk.consts[inst.operand].string;
                try self.chargeSearch(2 * env.*.bindings.items.len, name.len);
                if (env.*.findOwn(name) == null) try env.*.defineKept(self.heap.alloc(), name, .undefined, false);
                self.noteScope(env.*, name);
            },
            .define_fname => {
                const name = chunk.consts[inst.operand].string;
                try env.*.defineKept(self.heap.alloc(), name, try self.pop(), true);
                env.*.findOwn(name).?.is_silent = true;
            },
            .define_let, .define_const, .define_var => {
                const name = chunk.consts[inst.operand].string;
                const val = try self.pop();
                try self.chargeSearch(env.*.bindings.items.len, name.len);
                // `var undefined` leaves the property of the global object alone.
                if (inst.op == .define_var) if (env.*.findOwn(name)) |b| if (b.is_const and b.is_silent) return null;
                try env.*.defineKept(self.heap.alloc(), name, val, inst.op == .define_const);
                self.noteScope(env.*, name);
            },
            .get_var => {
                const name = chunk.consts[inst.operand].string;
                const b = try self.findVar(env.*, name) orelse return self.throwJsError("ReferenceError", "Variable is not defined");
                if (b.is_uninit) return self.throwUninit();
                try self.push(b.val);
            },
            .delete_var => {
                const name = chunk.consts[inst.operand].string;
                // Only what is on the global object can be deleted.
                const local = try self.findVar(env.*, name);
                try self.chargeSearch(self.global_env.bindings.items.len, name.len);
                const global = self.global_env.findOwn(name);
                const deletable = local == null or (local == global and local.?.is_deletable);
                if (deletable and global != null) self.global_env.remove(name);
                try self.push(.{ .bool_val = deletable });
            },
            .import_call => {
                _ = try self.pop();
                const specifier = try self.pop();
                const p = try self.heap.newPromise();
                // There are no modules: every import fails, in the order of the standard.
                const failed = if (self.valueToString(specifier)) |_|
                    self.throwJsError("TypeError", "Module loading is not supported")
                else |err|
                    err;
                if (failed != error.JsException) return failed;
                const reason = self.thrown orelse .undefined;
                self.thrown = null;
                try self.settlePromise(p, false, reason);
                try self.push(.{ .promise = p });
            },
            .set_var, .set_var_strict => {
                const name = chunk.consts[inst.operand].string;
                const val = try self.peek();
                try self.chargeVarSearch(env.*, name);
                switch (env.*.set(name, val)) {
                    .ok => {},
                    .is_uninit => return self.throwUninit(),
                    .is_const_err => return self.throwJsError("TypeError", "Assignment to constant variable"),
                    .is_silent_const => if (inst.op == .set_var_strict) return self.throwJsError("TypeError", "Assignment to constant variable"),
                    .not_found => if (inst.op == .set_var_strict)
                        return self.throwJsError("ReferenceError", "Variable is not defined")
                    else
                        try self.setGlobal(name, val),
                }
            },
            .make_array => {
                const arr = try self.heap.newArray();
                try self.push(.{ .array = arr });
            },
            .array_hole => {
                const arr = (try self.peek()).array;
                try arr.grow(self.heap.alloc(), arr.items.items.len + 1);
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
                        try self.chargeElements(src.array.items.items.len - start);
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
                const re_obj = try self.newRegExp(rx.pattern, rx.flags);
                try self.push(.{ .regexp = re_obj });
            },
            .object_set => {
                const val = try self.pop();
                const key = try self.pop();
                const obj = (try self.peek()).object;
                const flags: compiler.SetFlags = @bitCast(inst.operand);
                if (flags.names and val == .function and val.function.name.len == 0) try classes.setFunctionName(self, val, key, "");
                if (flags.is_method) val.function.home = obj;
                try self.defineData(.{ .object = obj }, key, val);
            },
            .object_accessor => {
                const fn_val = try self.pop();
                const key = try self.pop();
                const obj = (try self.peek()).object;
                try classes.defineMember(self, obj, key, fn_val, if (inst.operand == 0) .getter else .setter, true);
            },
            .object_proto => {
                const proto = try self.pop();
                const obj = (try self.peek()).object;
                if (proto == .null_val) obj.proto = null;
                if (try objects.ensureProps(self, proto)) |p| obj.proto = p;
            },
            .to_prop_key => {
                const key = try self.toPrimitive(try self.pop(), .string);
                try self.push(if (key == .symbol) key else .{ .string = try self.valueToString(key) });
            },
            .object_spread => {
                const src = try self.pop();
                const dst = try self.peek();
                if (src == .object) {
                    try self.copyOwnProps(dst.object, src.object);
                } else {
                    const wrapped = if (src == .string) try self.toObject(src) else src;
                    if (wrapped.isObjectLike()) try self.copyOther(dst.object, wrapped, &.{});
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
                    var props = try OwnProps.init(self, src.object);
                    defer props.deinit();
                    next_prop: while (try props.next()) |p| {
                        try self.chargeSearch(excl_items.len, p.key.len);
                        for (excl_items) |ek| {
                            if (p.sym) |sym| {
                                if (ek == .symbol and ek.symbol.id == sym.id) continue :next_prop;
                            } else if (ek != .symbol) {
                                const ks = try self.valueToString(ek);
                                if (std.mem.eql(u8, ks.bytes, p.key)) continue :next_prop;
                            }
                        }
                        const v = try props.read(p);
                        if (p.sym) |sym| {
                            try self.chargeSearch(out.symbol_props.items.len, 0);
                            try out.setSymbol(self.heap.alloc(), sym, v);
                        } else {
                            try self.storeProp(out, p.key, v);
                        }
                    }
                } else if (src.isObjectLike() or src == .string) {
                    try self.copyOther(out, try self.toObject(src), excl_items);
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
                if (!try self.setPropertyChecked(obj, key, val, obj) and inst.operand == 1) {
                    return self.throwJsError("TypeError", "Cannot assign to a read-only property");
                }
                try self.push(val);
            },
            .delete_prop => {
                const key_val = try self.pop();
                const obj = try self.pop();
                const deleted = try self.deleteProperty(obj, key_val);
                if (!deleted and inst.operand == 1) return self.throwJsError("TypeError", "Cannot delete property");
                try self.push(.{ .bool_val = deleted });
            },
            .make_closure => {
                const fp = chunk.consts[inst.operand].func_proto;
                const has_proto = fp.is_generator or !(fp.is_arrow or fp.is_async or fp.is_method);
                const parent = if (!fp.is_generator) self.object_proto else if (fp.is_async) self.async_generator_proto else self.generator_proto;
                const proto = if (has_proto) try self.heap.newObject(parent) else null;
                const links_back = has_proto and !fp.is_generator;
                if (links_back) try proto.?.props.ensureTotalCapacityPrecise(self.heap.alloc(), 1);
                const func = try self.heap.newFunction(.{
                    .name = fp.name,
                    .chunk_index = fp.chunk_index,
                    .param_count = fp.param_count,
                    .is_arrow = fp.is_arrow,
                    .is_async = fp.is_async,
                    .is_generator = fp.is_generator,
                    .is_method = fp.is_method,
                    .is_class = fp.is_class,
                    .is_derived = fp.is_derived,
                    .is_strict = fp.is_strict,
                    .uses_arguments = fp.uses_arguments,
                    .uses_new_target = fp.uses_new_target,
                    .uses_this = fp.uses_this,
                    .env = env.*,
                    .prototype = proto,
                });
                if (fp.is_arrow) if (current_fn) |cf| {
                    func.home = cf.home;
                    func.class_fn = if (cf.is_class) cf else cf.class_fn;
                };
                if (links_back) proto.?.props.appendAssumeCapacity(.{ .key = "constructor", .val = .{ .function = func }, .enumerable = false });
                try self.push(.{ .function = func });
            },
            .make_class => {
                const ctor = try self.pop();
                ctor.function.home = ctor.function.prototype.?;
                if (inst.operand == 1) try classes.setSuperclass(self, ctor, try self.pop());
                try self.push(ctor);
            },
            .set_home => {
                const fn_val = try self.pop();
                fn_val.function.home = try classes.homeOf(self, try self.peek(), inst.operand == 1);
                try self.push(fn_val);
            },
            .set_fields_init => {
                const init_fn = (try self.pop()).function;
                const ctor = (try self.peek()).function;
                init_fn.home = ctor.prototype.?;
                (try ctor.ensureClass(self.heap.alloc())).fields_init = init_fn;
            },
            .run_static_init => {
                const init_fn = try self.pop();
                const ctor = try self.peek();
                init_fn.function.home = try classes.homeOf(self, ctor, true);
                _ = try self.callValue(init_fn, ctor, &.{});
            },
            .make_private => {
                const name = chunk.consts[inst.operand].string;
                const sym = try self.heap.newSymbol(name);
                sym.is_private = true;
                // Its environment is new, and the compiler emits each name once.
                try env.*.bindings.append(self.heap.alloc(), .{ .name = name, .val = .{ .symbol = sym }, .is_const = true });
                self.noteScope(env.*, name);
            },
            .define_field => {
                const val = try self.pop();
                const key = try self.pop();
                const obj = try self.pop();
                const flags: compiler.SetFlags = @bitCast(inst.operand);
                if (flags.names) try classes.setFunctionName(self, val, key, "");
                try self.defineData(obj, key, val);
            },
            .add_private => {
                const val = try self.pop();
                const name = try self.pop();
                try classes.addPrivate(self, try self.pop(), name.symbol, val, @fromBackingInt(@intCast(inst.operand)));
            },
            .get_template => {
                const constant = &chunk.consts[inst.operand];
                if (self.template_cache.get(constant)) |arr| {
                    try self.push(.{ .array = arr });
                } else {
                    const strings = try self.heap.newArray();
                    const raws = try self.heap.newArray();
                    for (constant.template.cooked, constant.template.raw) |cooked, raw| {
                        try strings.items.append(self.heap.alloc(), if (cooked) |text| .{ .string = try self.heap.newString(text) } else .undefined);
                        try raws.items.append(self.heap.alloc(), .{ .string = try self.heap.newString(raw) });
                    }
                    const raw_key = Value{ .string = try self.heap.newString("raw") };
                    _ = try objects.defineOwnProperty(self, .{ .array = strings }, raw_key, .constant(.{ .array = raws }));
                    for ([_]*value.JsArray{ strings, raws }) |arr| {
                        arr.frozen = true;
                        arr.sealed = true;
                        arr.extensible = false;
                        if (arr.props) |pr| pr.freeze();
                    }
                    try self.template_cache.put(self.backing, constant, strings);
                    try self.push(.{ .array = strings });
                }
            },
            .set_method, .set_static_method, .set_getter, .set_setter, .set_static_getter, .set_static_setter => {
                const fn_val = try self.pop();
                try classes.defineClassMember(self, try self.peek(), .{ .string = try self.heap.newString(chunk.consts[inst.operand].string) }, fn_val, switch (inst.op) {
                    .set_method, .set_static_method => .method,
                    .set_getter, .set_static_getter => .getter,
                    else => .setter,
                }, inst.op == .set_static_method or inst.op == .set_static_getter or inst.op == .set_static_setter);
            },
            .set_computed_method, .set_computed_static_method, .set_computed_getter, .set_computed_setter, .set_computed_static_getter, .set_computed_static_setter => {
                const fn_val = try self.pop();
                const key_val = try self.pop();
                try classes.defineClassMember(self, try self.peek(), key_val, fn_val, switch (inst.op) {
                    .set_computed_method, .set_computed_static_method => .method,
                    .set_computed_getter, .set_computed_static_getter => .getter,
                    else => .setter,
                }, inst.op == .set_computed_static_method or inst.op == .set_computed_static_getter or inst.op == .set_computed_static_setter);
            },
            .await_op => {
                // Handled directly in stepAsyncFrame; outside async functions, await is invalid.
                return self.throwJsError("SyntaxError", "await is only valid in async functions");
            },
            .yield_op, .yield_star_op => {
                return self.throwJsError("SyntaxError", "yield is only valid in generator functions");
            },
            .get_arg => {
                const args = env.*.findOwn(compiler.args_name).?.val.array.items.items;
                try self.push(if (inst.operand < args.len) args[inst.operand] else .undefined);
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
                try self.chargeBytes(slice.len * @sizeOf(Value));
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
                const res = try classes.callSuper(self, current_fn, env.*, args);
                try self.push(res);
            },
            .call_super_spread => {
                const args_arr = try self.pop();
                const slice = if (args_arr == .array) args_arr.array.items.items else &[_]Value{};
                try self.chargeBytes(slice.len * @sizeOf(Value));
                const args = try self.backing.dupe(Value, slice);
                defer self.backing.free(args);
                const res = try classes.callSuper(self, current_fn, env.*, args);
                try self.push(res);
            },
            .get_super_prop => {
                const key = Value{ .string = try self.heap.newString(chunk.consts[inst.operand].string) };
                const val = try classes.superProperty(self, current_fn, env.*.get(compiler.this_name) orelse this_val, key);
                try self.push(val);
            },
            .get_super_prop_dyn => {
                const key_val = try self.pop();
                const val = try classes.superProperty(self, current_fn, env.*.get(compiler.this_name) orelse this_val, key_val);
                try self.push(val);
            },
            .ret => {
                return try self.pop();
            },
            .ret_derived => {
                const res = try self.pop();
                if (res.isObjectLike()) return res;
                if (res != .undefined) return self.throwJsError("TypeError", "Derived constructors may only return an object or undefined");
                const this = if (try self.findVar(env.*, compiler.this_name)) |b| b.val else .undefined;
                if (this == .undefined) return self.throwJsError("ReferenceError", "Must call super constructor before returning");
                return this;
            },
            .add => {
                const b_val = try self.pop();
                const a = try self.toPrimitive(try self.pop(), .default);
                const b = try self.toPrimitive(b_val, .default);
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
                } else {
                    try self.push(try self.arithmetic(.add, a, b));
                }
            },
            .sub, .mul, .div, .mod, .pow, .bit_and, .bit_or, .bit_xor, .shl, .shr, .ushr => {
                const b = try self.pop();
                const a = try self.pop();
                try self.push(try self.arithmetic(inst.op, a, b));
            },
            .neg => {
                const a = try self.toNumeric(try self.pop());
                if (a == .bigint) {
                    try self.push(try self.bigIntUnary(.neg, a.bigint));
                } else {
                    try self.push(.{ .number = -a.toNumber() });
                }
            },
            .pos => {
                try self.push(.{ .number = try self.toNumber(try self.pop()) });
            },
            .to_numeric => {
                try self.push(try self.toNumeric(try self.pop()));
            },
            .inc => {
                const a = try self.toNumeric(try self.pop());
                if (a == .bigint) {
                    try self.push(try self.bigIntUnary(.inc, a.bigint));
                } else {
                    try self.push(.{ .number = a.toNumber() + 1.0 });
                }
            },
            .dec => {
                const a = try self.toNumeric(try self.pop());
                if (a == .bigint) {
                    try self.push(try self.bigIntUnary(.dec, a.bigint));
                } else {
                    try self.push(.{ .number = a.toNumber() - 1.0 });
                }
            },
            .bit_not => {
                const a = try self.toNumeric(try self.pop());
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
                    const b = try self.findVar(env.*, name);
                    if (b != null and b.?.is_uninit) return self.throwUninit();
                    const v: Value = if (b) |found| found.val else .undefined;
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
                const b = try self.pop();
                const a = try self.pop();
                try self.push(.{ .bool_val = try self.compareRelational(inst.op, a, b) });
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
                try self.push(.{ .bool_val = try self.instanceOf(obj, ctor) });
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
            .iter_open => try self.openIterator(),
            .iter_step => {
                try self.push(try self.stepIterator(self.stack.items.len - 1) orelse .undefined);
            },
            .iter_rest => {
                const slot = self.stack.items.len - 1;
                const out = try self.heap.newArray();
                while (try self.stepIterator(slot)) |val| {
                    if (self.instruction_count >= self.limits.max_instructions) return error.InstructionLimitExceeded;
                    self.instruction_count += 1;
                    if (out.items.items.len >= self.limits.max_collection_entries) return error.HeapLimitExceeded;
                    try out.items.append(self.heap.alloc(), val);
                }
                try self.push(.{ .array = out });
            },
            .iter_close => {
                try self.closeIterator(self.stack.items.len - 1);
                self.stack.items.len -= 2;
            },
            .iter_close_at => try self.closeIterator(self.stack.items.len - 1 - inst.operand),
            .iter_abort => {
                const exception = try self.pop();
                const is_return = exception == .symbol and exception.symbol == self.return_marker;
                self.closeIterator(self.stack.items.len - 1) catch |err| {
                    // The first exception wins over one from closing.
                    if (err != error.JsException or is_return) return err;
                    self.thrown = null;
                };
                self.stack.items.len -= 2;
                try self.push(exception);
            },
            .iter_keys => {
                const obj = try self.pop();
                const arr = try self.heap.newArray();
                try objects.enumerableKeys(self, obj, arr);
                var cur = objects.protoOf(self, obj);
                var depth: usize = 0;
                while (cur) |co| : (depth += 1) {
                    if (depth >= 64) break;
                    for (co.props.items) |p| {
                        try self.chargeSearch(arr.items.items.len, p.key.len);
                        if (!p.enumerable) continue;
                        const dup = for (arr.items.items) |existing| {
                            if (std.mem.eql(u8, existing.string.bytes, p.key)) break true;
                        } else false;
                        if (!dup) try arr.items.append(self.heap.alloc(), .{ .string = try self.heap.newString(p.key) });
                    }
                    cur = co.proto;
                }
                try self.push(.{ .array = arr });
                try self.push(.{ .number = 0 });
            },
            .iter_next => {
                if (try self.stepIterator(self.stack.items.len - 1)) |val| {
                    try self.push(val);
                } else {
                    ip.* = inst.operand;
                }
            },
            .iter_async_init => {
                const iterable = try self.pop();
                const iter_obj = try self.getAsyncIterator(iterable);
                try self.push(iter_obj);
            },
            .iter_async_next => {
                const iter_obj = try self.peek();
                const next_fn = try self.getNamed(iter_obj, "next");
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
                const done_v = try self.getNamed(step_obj, "done");
                if (done_v.isTruthy()) {
                    ip.* = inst.operand;
                } else {
                    const val_v = try self.getNamed(step_obj, "value");
                    try self.push(val_v);
                }
            },
            .push_try, .push_finally => {
                try try_stack.append(self.backing, .{
                    .is_finally = inst.op == .push_finally,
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
