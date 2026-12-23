//! Bounded, pure-Zig ES2020+ JavaScript engine.
//!
//! Provides a standalone lexer, arena-backed AST parser, bytecode compiler,
//! budgeted stack VM with lexical closures and prototype chains, microtask
//! queue, standard library builtins, and host binding API.

const std = @import("std");

pub const lexer = @import("lexer.zig");
pub const parser = @import("parser.zig");
pub const compiler = @import("compiler.zig");
pub const value = @import("value.zig");
pub const vm = @import("vm.zig");
pub const builtins = @import("builtins.zig");
pub const regexp = @import("regexp.zig");
pub const url = @import("url.zig");
pub const binary = @import("binary.zig");
pub const bigint = @import("bigint.zig");

pub const Value = value.Value;
pub const Limits = vm.Limits;
pub const Error = vm.Error;
pub const NativeFnPtr = value.NativeFnPtr;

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

    pub fn getGlobal(self: *const Engine, name: []const u8) ?Value {
        return self.inner.getGlobal(name);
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
        return .{ .object = try self.inner.heap.newObject(self.inner.object_proto) };
    }
};

test {
    _ = @import("tests_track_ay.zig");
    _ = @import("tests.zig");
    _ = @import("tests_track_au.zig");
    _ = @import("tests_bigint.zig");
    _ = @import("tests_reentrancy.zig");
    _ = @import("tests_test262.zig");
    _ = @import("tests_safety.zig");
    _ = @import("url.zig");
}
