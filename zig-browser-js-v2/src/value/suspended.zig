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

pub const AsyncGenAwaitPhase = enum {
    none,
    expr_await,
    yield_await,
    return_await,
    yield_star_next,
    yield_star_return,
    yield_star_throw,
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
    delegated_iter: ?Value = null,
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
    finally,
    pass_through,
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
    on_fulfilled: Value,
    on_rejected: Value,
    next_promise: *JsPromise,
    pass_fulfilled: bool = false,
    pass_arg: Value = .undefined,
    async_frame: ?*AsyncFrame = null,
    async_gen: ?*JsAsyncGenerator = null,
};

pub const JsPromise = struct {
    state: PromiseState = .pending,
    result: Value = .undefined,
    handled: bool = false,
    resolving: bool = false,
    reactions: std.ArrayListUnmanaged(PromiseReaction) = .empty,
    props: ?*JsObject = null,
};
