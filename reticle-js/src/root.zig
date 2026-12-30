//! Bounded, pure-Zig ES2020+ JavaScript engine. `Engine` is the interface for other packages.
//!
//! - lexer.zig, ast.zig, parser.zig, parser/: source to syntax tree
//! - bytecode.zig, compiler.zig, compiler/: syntax tree to bytecode
//! - vm.zig, vm/, realm.zig, modules.zig: running it with a budget, calls, collection, modules
//! - value.zig, value/, heap.zig, heap/: values and the memory of script
//! - jit/: numeric loops without a `Vm`; what an embedder with memory for machine code has to provide
//! - builtins/: the standard library, one file per built-in; builtins/lazy.zig makes them when needed
//! - bigint, dates/, numbers, regexp, unicode, random, url: libraries without a `Vm`
//! - tests.zig: list of the test files in tests/; freestanding.zig: root of the freestanding check

const std = @import("std");

pub const parser = @import("parser.zig");
pub const compiler = @import("compiler.zig");
pub const value = @import("value.zig");
pub const vm = @import("vm.zig");
pub const modules = @import("modules.zig");
pub const regexp = @import("regexp.zig");
pub const bigint = @import("bigint.zig");
pub const json = @import("builtins/json.zig");
pub const structured_clone = @import("builtins/structured_clone.zig");
pub const letter_case = @import("builtins/unicode_text.zig");
pub const unicode = @import("unicode.zig");
pub const url = @import("url.zig");

/// For an embedder that adds objects of its own.
pub const internal = @import("value/internal.zig");
pub const instances = @import("vm/instances.zig");
pub const install = @import("builtins/install.zig");
pub const objects = @import("vm/objects.zig");
pub const keyed = @import("builtins/keyed.zig");
pub const lazy = @import("builtins/lazy.zig");
pub const DateSlot = @import("builtins/date.zig").DateSlot;
pub const integrity = @import("vm/integrity.zig");

pub const Value = value.Value;
pub const Realm = @import("realm.zig").Realm;
/// Visits what an embedder keeps; `vm.Host`.
pub const Tracer = @import("heap/trace.zig").Tracer;
pub const Limits = vm.Limits;
pub const Zone = @import("dates/time_value.zig").Zone;
pub const date_format = @import("dates/date_format.zig");
pub const Clock = @import("dates/clock.zig").Clock;
pub const Stop = vm.Stop;
pub const Since = @import("dates/clock.zig").Since;
pub const Entropy = @import("random.zig").Entropy;
pub const TextCodec = @import("text_codec.zig").TextCodec;
/// For an embedder that brings machine code for numeric loops.
pub const jit = @import("jit/contract.zig");
pub const CodeMemory = jit.CodeMemory;
pub const Slot = internal.Slot;
pub const Error = vm.Error;
pub const NativeFnPtr = value.NativeFnPtr;
pub const Thrower = @import("vm/muting.zig").Thrower;
pub const ScriptOrigin = @import("bytecode.zig").Origin;
pub const CodePolicy = vm.CodePolicy;

pub const Engine = struct {
    inner: vm.Vm,

    pub fn init(allocator: std.mem.Allocator, limits: Limits) Error!Engine {
        return .{ .inner = try vm.Vm.init(allocator, limits) };
    }

    pub fn deinit(self: *Engine) void {
        self.inner.deinit();
        self.* = undefined;
    }

    pub fn eval(self: *Engine, source: []const u8) Error!Value {
        return try self.inner.eval(source);
    }

    /// Run a script that the embedder knows more of. `Vm.isMuted` tells the errors that the page may not see.
    pub fn evalFrom(self: *Engine, source: []const u8, origin: ScriptOrigin) Error!Value {
        return try self.inner.evalFrom(source, origin);
    }

    /// How modules are found. Without a loader there is no `import`.
    pub fn setModuleLoader(self: *Engine, loader: modules.Loader) void {
        self.inner.realm.module_loader = loader;
    }

    /// `modules.fromSource`; a syntax error is thrown. `host` is a number for the embedder's own use.
    pub fn makeModule(self: *Engine, source: []const u8, host: usize) Error!*modules.Module {
        return try modules.fromSource(&self.inner, source, host);
    }

    /// A module whose default export is the parsed `text`. An error in it is thrown.
    pub fn makeJsonModule(self: *Engine, text: []const u8, host: usize) Error!*modules.Module {
        return try modules.fromJson(&self.inner, text, host);
    }

    /// A module whose default export is `text`.
    pub fn makeTextModule(self: *Engine, text: []const u8, host: usize) Error!*modules.Module {
        return try modules.fromValue(&self.inner, try self.makeString(text), host);
    }

    /// Get everything that `module` imports. The promise is settled when it is there.
    pub fn loadRequested(self: *Engine, module: *modules.Module) Error!*value.JsPromise {
        return try modules.loadRequested(&self.inner, module);
    }

    /// The answer to a request of the loader.
    pub fn finishLoad(self: *Engine, load: *modules.Load, result: modules.Loaded) Error!void {
        try modules.finishLoad(&self.inner, load, result);
    }

    /// Connect `module` with the modules that it imports, which must be loaded.
    pub fn linkModule(self: *Engine, module: *modules.Module) Error!void {
        try modules.link(&self.inner, module);
    }

    /// Run a linked module, once. The promise is settled when it has finished.
    pub fn evaluateModule(self: *Engine, module: *modules.Module) Error!*value.JsPromise {
        return try modules.evaluate(&self.inner, module);
    }

    /// Decide whether `eval` and `Function` may turn text into code. They throw until this is called.
    pub fn setCodePolicy(self: *Engine, policy: ?CodePolicy) void {
        self.inner.realm.code_policy = policy;
    }

    pub fn drainMicrotasks(self: *Engine) Error!void {
        try self.inner.drainMicrotasks();
    }

    pub fn defineHostFn(
        self: *Engine,
        name: []const u8,
        ctx: ?*anyopaque,
        func: NativeFnPtr,
    ) Error!void {
        try self.inner.defineHostFn(name, ctx, func);
    }

    pub fn setGlobal(self: *Engine, name: []const u8, val: Value) Error!void {
        try self.inner.setGlobal(name, val);
    }

    pub fn getGlobal(self: *Engine, name: []const u8) Error!?Value {
        return try self.inner.getGlobal(name);
    }

    pub fn consoleOutput(self: *const Engine) []const u8 {
        return self.inner.consoleOutput();
    }

    pub fn resetInstructionCount(self: *Engine) void {
        self.inner.resetInstructionCount();
    }

    pub fn setNowMs(self: *Engine, ms: i64) void {
        self.inner.setNowMs(ms);
    }

    pub fn advanceNowMs(self: *Engine, delta_ms: i64) void {
        self.inner.advanceNowMs(delta_ms);
    }

    pub fn nowMs(self: *const Engine) i64 {
        return self.inner.nowMs();
    }

    pub fn lastException(self: *const Engine) ?Value {
        return self.inner.thrown;
    }

    pub fn unhandledRejections(self: *const Engine) []const Value {
        return self.inner.unhandledRejections();
    }

    pub fn clearUnhandledRejections(self: *Engine) void {
        self.inner.clearUnhandledRejections();
    }

    pub fn makeString(self: *Engine, bytes: []const u8) Error!Value {
        return .{ .string = try self.inner.heap.newString(bytes) };
    }

    pub fn makeObject(self: *Engine) Error!Value {
        return .{ .object = try self.inner.heap.newObject(self.inner.realm.object_proto) };
    }
};

test {
    _ = @import("tests.zig");
    _ = @import("unicode.zig");
    _ = @import("url.zig");
    _ = @import("value/key_index.zig");
    _ = @import("value/keyed_list.zig");
}
