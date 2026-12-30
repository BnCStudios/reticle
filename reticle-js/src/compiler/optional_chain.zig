//! Compile member and call chains in two linear walks, including the
//! receivers and spread arguments that must survive an optional exit.
const std = @import("std");
const ast = @import("../ast.zig");
const bytecode = @import("../bytecode.zig");
const compiler = @import("../compiler.zig");

const Compiler = compiler.Compiler;
const Error = compiler.Error;
const Expr = ast.Expr;

const ChainExit = struct { pos: usize, slots: usize };

fn previous(expr: *const Expr) ?*const Expr {
    return switch (expr.*) {
        .member => |m| m.object,
        // These start their own expression, even under an optional link.
        .call => |c| if (c.is_new or c.eval_site != null or c.callee.* == .super_expr) null else c.callee,
        else => null,
    };
}

fn spread(expr: *const Expr) bool {
    for (expr.call.args) |arg| if (arg.is_spread) return true;
    return false;
}

pub fn compileOptionalChainRoot(self: *Compiler, cidx: u32, expr: *const Expr) Error!void {
    var count: usize = 0;
    var base = expr;
    while (previous(base)) |inner| : (base = inner) count += 1;
    std.debug.assert(count != 0);
    var small: [8]*const Expr = undefined;
    const allocated = count > small.len;
    const links = if (allocated) try self.scratch.alloc(*const Expr, count) else small[0..count];
    defer if (allocated) self.scratch.free(links);

    // A spread call without a receiver puts undefined below its callee.
    const in_with = base.* == .ident and self.chunks.items[cidx].in_with;
    var below: usize = 0;
    var at = expr;
    for (links) |*link| {
        link.* = at;
        if (at.* == .call and at.call.callee.* != .member and !(in_with and at.call.callee == base) and spread(at)) {
            try self.emit(cidx, .push_undef, 0);
            below += 1;
        }
        at = previous(at).?;
    }
    if (in_with and links[count - 1].* == .call) {
        try self.loadReceiver(cidx, base.ident);
    } else try self.compileExpr(cidx, base);

    var exits: std.ArrayListUnmanaged(ChainExit) = .empty;
    defer exits.deinit(self.scratch);
    while (count != 0) {
        count -= 1;
        const link = links[count];
        switch (link.*) {
            .member => |m| {
                if (m.optional) try emitChainExit(self, cidx, &exits, below + 1);
                const method = count > 0 and links[count - 1].* == .call;
                if (method) try self.emit(cidx, .dup, 0);
                try self.compileExpr(cidx, m.property);
                if (method and m.object.* != .super_expr) {
                    try self.emit(cidx, .get_prop, if (links[count - 1].call.optional) 0 else bytecode.for_call);
                } else try self.emitGetMember(cidx, m.object);
            },
            .call => |c| {
                const receiver = c.callee.* == .member or (in_with and c.callee == base);
                const has_spread = spread(link);
                if (has_spread and !receiver) below -= 1;
                if (c.optional) try emitChainExit(self, cidx, &exits, below + @as(usize, if (receiver or has_spread) 2 else 1));
                if (has_spread) try self.emit(cidx, .make_array, 0);
                for (c.args) |arg| {
                    try self.compileExpr(cidx, arg.expr);
                    if (has_spread) try self.emit(cidx, if (arg.is_spread) .array_spread else .array_push, 0);
                }
                if (has_spread) try self.emit(cidx, .call_spread, 0) else try self.emit(cidx, if (receiver) .call_method else .call, @intCast(c.args.len));
            },
            else => unreachable,
        }
    }
    if (exits.items.len == 0) return;
    const done = try self.emitJump(cidx, .jump);
    var slots: usize = 0;
    for (exits.items) |exit| slots = @max(slots, exit.slots);
    for (0..slots) |_| try self.emit(cidx, .pop, 0);
    const end = self.currentIp(cidx);
    for (exits.items) |exit| self.chunks.items[cidx].code.items[exit.pos].operand = end - @as(u32, @intCast(exit.slots));
    try self.emit(cidx, .push_undef, 0);
    self.patchJump(cidx, done);
}

fn emitChainExit(self: *Compiler, cidx: u32, exits: *std.ArrayListUnmanaged(ChainExit), slots: usize) Error!void {
    try self.emit(cidx, .dup, 0);
    const pos = try self.emitJump(cidx, .jump_if_nullish);
    try exits.append(self.scratch, .{ .pos = pos, .slots = slots });
}
