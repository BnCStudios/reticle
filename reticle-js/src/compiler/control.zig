const std = @import("std");
const ast = @import("../ast.zig");
const compiler = @import("../compiler.zig");
const using = @import("using.zig");

const Compiler = compiler.Compiler;
const Error = compiler.Error;

pub const LoopCtx = struct {
    breaks: std.ArrayListUnmanaged(usize) = .empty,
    continues: std.ArrayListUnmanaged(usize) = .empty,
    /// What `break` and `continue` without a label refer to.
    kind: enum { loop, switch_stmt, block } = .loop,
    labels: []const []const u8 = &.{},
    depths: Depths,
    finally_count: usize,
};

/// What the code at the current position has open at run time, besides the
/// operands of the expression being evaluated.
pub const Depths = struct {
    /// Block environments.
    env: usize = 0,
    /// Exception handlers.
    handlers: usize = 0,
    /// Operand stack slots held by enclosing statements: loop iterators, switch
    /// values, and the pending value or exception while a `finally` block runs.
    slots: usize = 0,
};

pub const FinallyEntry = struct {
    /// Null for a loop that closes the iterator in the last two slots of `depths`.
    stmts: ?[]*ast.Stmt,
    /// The position of the whole `try` statement.
    depths: Depths,
    loop_count: usize,
    /// Whether that is an async iterator.
    is_async: bool = false,
    /// The variable with the resources, for a block with `using` in the place of a loop.
    resources: ?[]const u8 = null,
};

pub fn emitPushEnv(self: *Compiler, cidx: u32) Error!void {
    self.chunks.items[cidx].depths.env += 1;
    try self.emit(cidx, .push_env, 0);
}

pub fn emitPopEnv(self: *Compiler, cidx: u32) Error!void {
    self.chunks.items[cidx].depths.env -= 1;
    try self.emit(cidx, .pop_env, 0);
}

pub fn emitPushTry(self: *Compiler, cidx: u32) Error!usize {
    self.chunks.items[cidx].depths.handlers += 1;
    return try self.emitJump(cidx, .push_try);
}

pub fn emitPopTry(self: *Compiler, cidx: u32) Error!void {
    self.chunks.items[cidx].depths.handlers -= 1;
    try self.emit(cidx, .pop_try, 0);
}

/// Emit a jump out of enclosing statements to the end or the next round of
/// `loops[loop_index]`. The code that follows is compiled as if it was not there.
pub fn emitLoopJump(self: *Compiler, cidx: u32, loop_index: usize) Error!usize {
    const cb = &self.chunks.items[cidx];
    const saved = cb.depths;
    const target = cb.loops.items[loop_index].depths;
    try self.emitFinallyBlocks(cidx, cb.loops.items[loop_index].finally_count);
    try emitLeave(self, cidx, target);
    var slots = saved.slots;
    while (slots > target.slots) : (slots -= 1) try self.emit(cidx, .pop, 0);
    const pos = try self.emitJump(cidx, .jump);
    self.chunks.items[cidx].depths = saved;
    return pos;
}

/// Close environments and exception handlers down to `target`.
fn emitLeave(self: *Compiler, cidx: u32, target: Depths) Error!void {
    while (self.chunks.items[cidx].depths.env > target.env) try self.emitPopEnv(cidx);
    while (self.chunks.items[cidx].depths.handlers > target.handlers) try self.emitPopTry(cidx);
}

/// Emit the `finally` blocks of the enclosing `try` statements, innermost
/// first, until `keep` of them are left. Each block is compiled at the
/// position of its own `try`. The caller restores `depths`.
pub fn emitFinallyBlocks(self: *Compiler, cidx: u32, keep: usize) Error!void {
    const pending = try self.alloc.dupe(FinallyEntry, self.chunks.items[cidx].finally_stack.items[keep..]);
    var i = pending.len;
    while (i > 0) {
        i -= 1;
        const entry = pending[i];
        try emitLeave(self, cidx, entry.depths);
        const cb = &self.chunks.items[cidx];
        cb.finally_stack.items.len = keep + i;
        const inner_loops = try self.alloc.dupe(LoopCtx, cb.loops.items[entry.loop_count..]);
        cb.loops.items.len = entry.loop_count;
        if (entry.stmts) |stmts| {
            try self.compileFinallyBlock(cidx, stmts);
        } else if (entry.resources) |name| {
            try using.dispose(self, cidx, name, entry.is_async);
        } else {
            const above: u32 = @intCast(cb.depths.slots - entry.depths.slots);
            if (entry.is_async) try self.closeAsyncIterator(cidx, above) else try self.emit(cidx, .iter_close_at, above);
        }
        try self.chunks.items[cidx].loops.appendSlice(self.alloc, inner_loops);
    }
    try self.chunks.items[cidx].finally_stack.appendSlice(self.alloc, pending);
}

pub fn compileFinallyBlock(self: *Compiler, cidx: u32, stmts: []*ast.Stmt) Error!void {
    const keeps_value = self.chunks.items[cidx].keeps_value;
    if (keeps_value) {
        // Its own value only counts when it jumps away.
        try self.emit(cidx, .get_completion, 0);
        self.chunks.items[cidx].depths.slots += 1;
        try self.clearCompletion(cidx);
    }
    try self.emitPushEnv(cidx);
    try self.compileStmts(cidx, stmts);
    try self.emitPopEnv(cidx);
    if (keeps_value) {
        try self.emit(cidx, .set_completion, 0);
        self.chunks.items[cidx].depths.slots -= 1;
    }
}

/// Begin a statement whose value is undefined unless one in it has a value.
pub fn clearCompletion(self: *Compiler, cidx: u32) Error!void {
    if (self.chunks.items[cidx].keeps_value) try self.emit(cidx, .clear_completion, 0);
}

pub fn pushLoop(self: *Compiler, cidx: u32, kind: @FieldType(LoopCtx, "kind"), labels: []const []const u8) Error!void {
    const cb = &self.chunks.items[cidx];
    try cb.loops.append(self.alloc, .{
        .kind = kind,
        .labels = labels,
        .depths = cb.depths,
        .finally_count = cb.finally_stack.items.len,
    });
}

pub fn popLoop(self: *Compiler, cidx: u32, break_target: u32, continue_target: u32) void {
    const cb = &self.chunks.items[cidx];
    var ctx = cb.loops.pop().?;
    for (ctx.breaks.items) |pos| cb.code.items[pos].operand = break_target;
    for (ctx.continues.items) |pos| cb.code.items[pos].operand = continue_target;
    ctx.breaks.deinit(self.alloc);
    ctx.continues.deinit(self.alloc);
}

pub fn takeLabels(self: *Compiler) Error![]const []const u8 {
    const labels = try self.alloc.dupe([]const u8, self.pending_labels.items);
    self.pending_labels.clearRetainingCapacity();
    return labels;
}

/// The statement a `break` or `continue` refers to.
pub fn findJumpTarget(self: *Compiler, cidx: u32, label: ?[]const u8, is_continue: bool) Error!usize {
    const loops = self.chunks.items[cidx].loops.items;
    var i = loops.len;
    while (i > 0) {
        i -= 1;
        if (label) |name| {
            const found = for (loops[i].labels) |l| {
                if (std.mem.eql(u8, l, name)) break true;
            } else false;
            if (!found) continue;
            if (is_continue and loops[i].kind != .loop) return error.CompileError;
            return i;
        }
        if (loops[i].kind == .loop or (loops[i].kind == .switch_stmt and !is_continue)) return i;
    }
    return error.CompileError;
}
