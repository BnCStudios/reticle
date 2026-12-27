const std = @import("std");
const env_mod = @import("env.zig");
const function_mod = @import("function.zig");
const object_mod = @import("object.zig");
const value = @import("../value.zig");

const Env = env_mod.Env;
const JsFunction = function_mod.JsFunction;
const JsObject = object_mod.JsObject;
const Value = value.Value;

pub const GeneratorState = enum {
    suspended_start,
    suspended_yield,
    executing,
    completed,
};

pub const JsGenerator = struct {
    /// What `return()` was given, while `finally` blocks run.
    return_value: Value = .undefined,
    state: GeneratorState = .suspended_start,
    chunk_index: u32,
    ip: usize = 0,
    env: *Env,
    this_val: Value,
    current_fn: ?*JsFunction,
    /// What the generator inherits from.
    proto: *JsObject,
    saved_stack: std.ArrayListUnmanaged(Value) = .empty,
    saved_try_stack: std.ArrayListUnmanaged(SavedTryHandler) = .empty,
    delegated_iter: ?Value = null,
    props: ?*JsObject = null,
};

/// What an async generator waits for.
pub const AsyncGenAwaitPhase = enum {
    none,
    /// The operand of an `await` in the body.
    body,
    /// The operand of a `yield`.
    yielded,
    /// What `return()` was given at a `yield`.
    returned,
    /// What `return()` was given before the start or after the end of the body.
    last_return,
    /// What `next` or `throw` of the iterator of a `yield*` gave.
    inner_step,
    /// What its `return` gave.
    inner_return,
    /// What its `return` gave because it has no `throw`.
    inner_close,
};

pub const AsyncGenRequestKind = enum {
    next,
    return_val,
    throw_err,
};

pub const AsyncGenRequest = struct {
    kind: AsyncGenRequestKind,
    arg: Value,
    promise: *JsPromise,
};

pub const JsAsyncGenerator = struct {
    state: GeneratorState = .suspended_start,
    chunk_index: u32,
    ip: usize = 0,
    env: *Env,
    this_val: Value,
    current_fn: ?*JsFunction,
    saved_stack: std.ArrayListUnmanaged(Value) = .empty,
    saved_try_stack: std.ArrayListUnmanaged(SavedTryHandler) = .empty,
    /// What the generator inherits from.
    proto: *JsObject,
    queue: std.ArrayListUnmanaged(AsyncGenRequest) = .empty,
    /// What `return()` was given, while `finally` blocks run.
    return_value: Value = .undefined,
    delegated_iter: ?Value = null,
    delegated_next: Value = .undefined,
    await_phase: AsyncGenAwaitPhase = .none,
    props: ?*JsObject = null,
};

pub const PromiseState = enum {
    pending,
    fulfilled,
    rejected,
};

pub const PromiseReactionKind = enum {
    then,
    /// Call `on_fulfilled`, the `then` of the value, to decide `next_promise`.
    thenable,
    async_resume,
    async_gen_resume,
};

pub const SavedTryHandler = struct {
    is_finally: bool,
    catch_ip: u32,
    rel_stack_height: usize,
    env: *Env,
};

pub const AsyncFrame = struct {
    chunk_index: u32,
    ip: usize,
    env: *Env,
    this_val: Value,
    current_fn: ?*JsFunction,
    saved_stack: std.ArrayListUnmanaged(Value) = .empty,
    saved_try_stack: std.ArrayListUnmanaged(SavedTryHandler) = .empty,
    result_promise: *JsPromise,
};

pub const PromiseReaction = struct {
    kind: PromiseReactionKind = .then,
    on_fulfilled: Value = .undefined,
    on_rejected: Value = .undefined,
    /// What the outcome decides. Null for a promise of another constructor, which
    /// gave `resolve` and `reject`.
    next_promise: ?*JsPromise = null,
    resolve: Value = .undefined,
    reject: Value = .undefined,
    async_frame: ?*AsyncFrame = null,
    async_gen: ?*JsAsyncGenerator = null,
};

pub const JsPromise = struct {
    state: PromiseState = .pending,
    result: Value = .undefined,
    handled: bool = false,
    /// The host told the page that nothing handles its rejection.
    is_reported: bool = false,
    resolving: bool = false,
    reactions: std.ArrayListUnmanaged(PromiseReaction) = .empty,
    props: ?*JsObject = null,
    realm: u16 = 0,
};
