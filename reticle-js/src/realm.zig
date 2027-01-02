//! ECMA-262, section 9.3: a global object with built-ins of its own. A page has one for its window
//! and one for each frame. All of them share the heap, the budget, the jobs and the symbols.
//!
//! `Vm.realm` is that of the code that runs: a chunk and a native function each have one, and a
//! call goes over to it. Every object has the number of the realm it was made in, which says what
//! its prototype is unless that was changed. A realm goes when neither its embedder nor an object
//! has it any more.

const std = @import("std");
const builtins = @import("builtins.zig");
const bytecode = @import("bytecode.zig");
const errors_mod = @import("vm/errors.zig");
const eval_mod = @import("vm/eval.zig");
const globals = @import("vm/globals.zig");
const lazy = @import("builtins/lazy.zig");
const modules_mod = @import("modules.zig");
const muting = @import("vm/muting.zig");
const regexp_statics = @import("builtins/regexp_statics.zig");
const trace = @import("heap/trace.zig");
const value = @import("value.zig");
const vm_mod = @import("vm.zig");

const Error = vm_mod.Error;
const Value = value.Value;
const Vm = vm_mod.Vm;

/// More than this at once fail.
const max_realms = 4096;

/// The place of a realm in `Vm.realms`, which is free again when nothing has it any more.
pub const Id = u16;

/// What an embedder does for the scripts of one realm.
pub const Host = struct {
    ctx: *anyopaque,
    /// Makes the value of a place that holds `lazy.Id.host`. Runs no script and adds no globals.
    make: ?*const fn (ctx: *anyopaque, name: []const u8) Error!Value = null,
    /// Makes the getter and the setter of a place of `holder` with `lazy.Id.host_accessor`, as `make` does.
    make_accessor: ?*const fn (ctx: *anyopaque, holder: *const value.JsObject, name: []const u8) Error![2]Value = null,
    /// Completes an error whose name is that of no standard class.
    dress_error: ?*const fn (ctx: *anyopaque, err: *value.JsError) Error!void = null,
    /// Takes the rejected promises of the realm that nothing handles once the jobs are done, and how
    /// many more there were. Runs no script. Without it `Vm.unhandledRejections` has their reasons.
    rejected: ?*const fn (ctx: *anyopaque, promises: []const *value.JsPromise, lost: usize) Error!void = null,
    /// Something now handles a promise with `is_reported`. Runs no script.
    handled_late: ?*const fn (ctx: *anyopaque, promise: *value.JsPromise) Error!void = null,
};

pub const Realm = struct {
    id: Id,
    /// Whether the embedder still needs it, whatever script has.
    is_held: bool = true,
    /// How many calls of `enter` left it and have yet to go back. Only the native stack has it then,
    /// where a collection does not look.
    waiting: u32 = 0,
    /// Whether the current collection came to it.
    is_used: bool = false,
    host: ?Host = null,
    /// The `let`, `const` and classes of scripts. The end of every chain of scopes.
    global_env: *value.Env,
    /// `globalThis`, whose properties are the other global variables; `vm/globals.zig`.
    global_object: *value.JsObject,
    global_hints: globals.Hints = .{},
    modules: modules_mod.State = .{},
    module_loader: ?modules_mod.Loader = null,
    /// Whether script can turn text into code. Not unless the embedder says so.
    code_policy: ?eval_mod.Policy = null,
    /// `%eval%`
    eval_fn: ?*value.JsNativeFn = null,
    /// `%ThrowTypeError%`
    throw_type_error: *value.JsNativeFn,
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
    regexp_ctor: *value.JsNativeFn = undefined,
    last_match: regexp_statics.LastMatch = .{},
    regexp_string_iterator_proto: *value.JsObject = undefined,
    url_proto: *value.JsObject,
    url_search_params_proto: *value.JsObject,
    object_proto: *value.JsObject,
    function_proto: *value.JsObject,
    async_function_proto: *value.JsObject,
    generator_function_proto: *value.JsObject,
    async_generator_function_proto: *value.JsObject,
    symbol_proto: *value.JsObject,
    boolean_proto: *value.JsObject,
    number_proto: *value.JsObject,
    date_time_format_proto: *value.JsObject = undefined,
    number_format_proto: *value.JsObject = undefined,
    collator_proto: *value.JsObject = undefined,
    plural_rules_proto: *value.JsObject = undefined,
    array_buffer_proto: *value.JsObject,
    data_view_proto: *value.JsObject,
    typed_array_proto: *value.JsObject,
    /// What `builtins/lazy.zig` made, and the prototypes it sets.
    lazy_made: lazy.Made = .initFill(null),
    async_disposable_stack_proto: ?*value.JsObject = null,
    date_proto: ?*value.JsObject = null,
    disposable_stack_proto: ?*value.JsObject = null,
    finalization_registry_proto: ?*value.JsObject = null,
    shared_array_buffer_proto: ?*value.JsObject = null,
    temporal_duration_proto: ?*value.JsObject = null,
    temporal_instant_proto: ?*value.JsObject = null,
    temporal_plain_date_proto: ?*value.JsObject = null,
    temporal_plain_date_time_proto: ?*value.JsObject = null,
    temporal_plain_month_day_proto: ?*value.JsObject = null,
    temporal_plain_time_proto: ?*value.JsObject = null,
    temporal_plain_year_month_proto: ?*value.JsObject = null,
    temporal_zoned_date_time_proto: ?*value.JsObject = null,
    weak_ref_proto: ?*value.JsObject = null,
    object_ctor: *value.JsNativeFn = undefined,
    array_ctor: *value.JsNativeFn = undefined,
    promise_ctor: *value.JsNativeFn = undefined,
    array_buffer_ctor: *value.JsNativeFn = undefined,
    typed_array_protos: std.EnumArray(value.TypedArrayKind, *value.JsObject),
    typed_array_ctors: std.EnumArray(value.TypedArrayKind, *value.JsNativeFn) = undefined,
    array_iterator_proto: *value.JsObject,
    string_iterator_proto: *value.JsObject,
    /// `%Iterator.prototype%`
    iterator_proto: *value.JsObject = undefined,
    iterator_ctor: *value.JsNativeFn = undefined,
    iterator_helper_proto: *value.JsObject = undefined,
    wrapped_iterator_proto: *value.JsObject = undefined,
    map_iterator_proto: *value.JsObject = undefined,
    set_iterator_proto: *value.JsObject = undefined,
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
    suppressed_error_proto: *value.JsObject,

    fn init(heap: *value.Heap, id: Id) Error!Realm {
        const global_env = try heap.newEnv(null);
        const object_proto = try heap.newObject(null);
        const global_object = try heap.newObject(object_proto);
        const function_proto = try heap.newObject(object_proto);
        const async_function_proto = try heap.newObject(function_proto);
        const generator_function_proto = try heap.newObject(function_proto);
        const async_generator_function_proto = try heap.newObject(function_proto);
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
        const string_iterator_proto = try heap.newObject(array_iterator_proto.proto);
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
        const suppressed_error_proto = try heap.newObject(error_proto);
        const throw_type_error = try heap.newBuiltin("", errors_mod.throwRestricted, null, 0);
        return .{
            .id = id,
            .global_env = global_env,
            .object_proto = object_proto,
            .global_object = global_object,
            .function_proto = function_proto,
            .async_function_proto = async_function_proto,
            .generator_function_proto = generator_function_proto,
            .async_generator_function_proto = async_generator_function_proto,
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
            .symbol_proto = symbol_proto,
            .boolean_proto = boolean_proto,
            .number_proto = number_proto,
            .array_buffer_proto = array_buffer_proto,
            .data_view_proto = data_view_proto,
            .typed_array_proto = typed_array_proto,
            .typed_array_protos = typed_array_protos,
            .array_iterator_proto = array_iterator_proto,
            .string_iterator_proto = string_iterator_proto,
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
            .suppressed_error_proto = suppressed_error_proto,
            .throw_type_error = throw_type_error,
        };
    }

    /// Fields that lead to no value of the heap.
    const special_fields = .{ "id", "is_held", "waiting", "is_used", "host", "global_hints", "module_loader", "code_policy" };

    fn visit(self: *const Realm, tracer: *trace.Tracer) void {
        @setEvalBranchQuota(100_000);
        inline for (comptime std.meta.fieldNames(Realm)) |name| {
            const is_special = comptime for (special_fields) |special| {
                if (std.mem.eql(u8, name, special)) break true;
            } else false;
            if (!is_special) tracer.visit(@field(self, name));
        }
    }
};

/// Every realm at the place of its number.
pub const List = std.ArrayListUnmanaged(?*Realm);

/// Makes a realm, which stays until `is_held` is false, nothing leads to it and nobody goes back to it. It runs no script.
pub fn create(vm: *Vm) Error!*Realm {
    const place = std.mem.indexOfScalar(?*Realm, vm.realms.items, null) orelse vm.realms.items.len;
    if (place >= max_realms) return error.HeapLimitExceeded;
    if (place == vm.realms.items.len) try vm.realms.append(vm.backing, null);
    const made = try vm.backing.create(Realm);
    {
        errdefer vm.backing.destroy(made);
        const before = vm.heap.realm;
        vm.heap.realm = @intCast(place);
        defer vm.heap.realm = before;
        made.* = try .init(&vm.heap, @intCast(place));
    }
    vm.realms.items[place] = made;
    // The first one is the realm to begin in.
    if (place == 0) vm.realm = made;
    // What it has so far goes with the next collection.
    errdefer made.is_held = false;
    vm.blind += 1;
    defer vm.blind -= 1;
    const before = enter(vm, made);
    defer goBack(vm, before);
    try globals.install(vm);
    try builtins.install(vm);
    return made;
}

/// Goes over to `realm` and returns the one to go back to, which stays until `goBack` has it.
pub inline fn enter(vm: *Vm, realm: *Realm) *Realm {
    const before = vm.realm;
    if (before != realm) {
        @branchHint(.unlikely);
        before.waiting += 1;
        vm.realm = realm;
        vm.heap.realm = realm.id;
    }
    return before;
}

/// Ends what the last `enter` began, which returned `before`.
pub inline fn goBack(vm: *Vm, before: *Realm) void {
    if (before != vm.realm) {
        @branchHint(.unlikely);
        before.waiting -= 1;
        vm.realm = before;
        vm.heap.realm = before.id;
    }
}

/// Lets each of two objects have all that the other has, and be the global object of the realm that the
/// other was one of. So whoever holds the window of a frame sees the document that is there now.
pub fn exchangeGlobals(vm: *Vm, one: *value.JsObject, other: *value.JsObject) Error!void {
    if (one == other) return;
    std.mem.swap(value.JsObject, one, other);
    for (vm.realms.items) |known| if (known) |realm| {
        const now = if (realm.global_object == one) other else if (realm.global_object == other) one else continue;
        try setGlobal(vm, realm, now);
    };
}

fn setGlobal(vm: *Vm, realm: *Realm, object: *value.JsObject) Error!void {
    const val: Value = .{ .object = object };
    try realm.global_env.define(vm.heap.alloc(), bytecode.this_name, val, true);
    if (object.getOwnProp("globalThis")) |p| if (p.val == .object and p.val.object == realm.global_object) {
        try object.set(vm.heap.alloc(), "globalThis", val);
    };
    realm.global_object = object;
}

/// The realm with this number, which something of it still has.
pub inline fn at(vm: *const Vm, id: Id) *Realm {
    return if (id == vm.heap.realm) vm.realm else vm.realms.items[id].?;
}

/// The realm that `val` was made in; the current one for a primitive.
pub fn of(vm: *const Vm, val: Value) *Realm {
    return switch (val) {
        inline else => |held| switch (@typeInfo(@TypeOf(held))) {
            .pointer => |p| if (@hasField(p.child, "realm")) at(vm, held.realm) else vm.realm,
            else => vm.realm,
        },
    };
}

/// ECMA-262 `GetFunctionRealm`.
pub fn ofFunction(vm: *const Vm, callee: Value) *Realm {
    var func = callee;
    while (func == .proxy) func = func.proxy.target;
    return of(vm, func);
}

/// Called for the realm of everything that a collection reaches.
pub fn use(tracer: *trace.Tracer, id: Id) void {
    const realm = tracer.realms[id].?;
    if (realm.is_used) return;
    realm.is_used = true;
    realm.visit(tracer);
}

pub fn visitRoots(vm: *Vm, tracer: *trace.Tracer) void {
    for (vm.realms.items) |known| if (known) |realm| {
        realm.is_used = false;
    };
    use(tracer, vm.realm.id);
    for (vm.realms.items) |known| if (known) |realm| {
        if (realm.is_held or realm.waiting > 0) use(tracer, realm.id);
    };
}

/// Frees those that a finished collection did not come to.
pub fn sweep(vm: *Vm) void {
    for (vm.realms.items) |*known| if (known.*) |realm| {
        if (realm.is_used) continue;
        muting.forgetRealm(vm, realm.id);
        vm.backing.destroy(realm);
        known.* = null;
    };
}

pub fn deinit(vm: *Vm) void {
    for (vm.realms.items) |known| if (known) |realm| vm.backing.destroy(realm);
    vm.realms.deinit(vm.backing);
}
