const std = @import("std");
const ast = @import("../ast.zig");
const compiler = @import("../compiler.zig");

const Compiler = compiler.Compiler;
const Error = compiler.Error;

pub fn hasOptionalInChain(expr: *const ast.Expr) bool {
    return switch (expr.*) {
        .member => |m| m.optional or hasOptionalInChain(m.object),
        .call => |c| !c.is_new and (c.optional or hasOptionalInChain(c.callee)),
        else => false,
    };
}

/// A jump taken when an optional link finds null or undefined, with the
/// number of operands the chain has on the stack at that point.
const ChainExit = struct { pos: usize, slots: usize };

pub fn compileOptionalChainRoot(self: *Compiler, cidx: u32, expr: *const ast.Expr) Error!void {
    var exits: std.ArrayListUnmanaged(ChainExit) = .empty;
    try compileOptionalChainStep(self, cidx, expr, &exits, 0);
    const done_jmp = try self.emitJump(cidx, .jump);
    var slots: usize = 0;
    for (exits.items) |exit| slots = @max(slots, exit.slots);
    while (slots > 0) : (slots -= 1) {
        for (exits.items) |exit| if (exit.slots == slots) self.patchJump(cidx, exit.pos);
        try self.emit(cidx, .pop, 0);
    }
    try self.emit(cidx, .push_undef, 0);
    self.patchJump(cidx, done_jmp);
}

/// Leave the chain if the value on top, one of `slots` operands, is nullish.
fn emitChainExit(self: *Compiler, cidx: u32, exits: *std.ArrayListUnmanaged(ChainExit), slots: usize) Error!void {
    try self.emit(cidx, .dup, 0);
    const pos = try self.emitJump(cidx, .jump_if_nullish);
    try exits.append(self.alloc, .{ .pos = pos, .slots = slots });
}

/// Compile one link. `below` operands of the chain are already on the stack.
fn compileOptionalChainStep(
    self: *Compiler,
    cidx: u32,
    expr: *const ast.Expr,
    exits: *std.ArrayListUnmanaged(ChainExit),
    below: usize,
) Error!void {
    if (!hasOptionalInChain(expr)) return try self.compileExpr(cidx, expr);
    switch (expr.*) {
        .member => |m| {
            try compileOptionalChainStep(self, cidx, m.object, exits, below);
            if (m.optional) try emitChainExit(self, cidx, exits, below + 1);
            try self.compileExpr(cidx, m.property);
            try self.emitGetMember(cidx, m.object);
        },
        .call => |c| {
            const has_spread = for (c.args) |arg| {
                if (arg.is_spread) break true;
            } else false;
            const in_with = c.callee.* == .ident and self.chunks.items[cidx].in_with;
            const has_receiver = c.callee.* == .member or in_with;
            if (in_with) {
                try self.loadReceiver(cidx, c.callee.ident);
            } else if (has_receiver and c.callee.member.object.* == .super_expr) {
                try self.loadMethod(cidx, c.callee.member.object, c.callee.member.property);
            } else if (has_receiver) {
                const m = c.callee.member;
                try compileOptionalChainStep(self, cidx, m.object, exits, below);
                if (m.optional) try emitChainExit(self, cidx, exits, below + 1);
                try self.emit(cidx, .dup, 0); // preserve receiver `this`
                try self.compileExpr(cidx, m.property);
                try self.emit(cidx, .get_prop, 0);
            } else if (has_spread) {
                try self.emit(cidx, .push_undef, 0);
                try compileOptionalChainStep(self, cidx, c.callee, exits, below + 1);
            } else {
                try compileOptionalChainStep(self, cidx, c.callee, exits, below);
            }
            if (c.optional) {
                const slots: usize = if (has_receiver or has_spread) 2 else 1;
                try emitChainExit(self, cidx, exits, below + slots);
            }
            if (has_spread) {
                try self.emit(cidx, .make_array, 0);
                for (c.args) |arg| {
                    try self.compileExpr(cidx, arg.expr);
                    try self.emit(cidx, if (arg.is_spread) .array_spread else .array_push, 0);
                }
                try self.emit(cidx, .call_spread, 0);
            } else {
                for (c.args) |arg| try self.compileExpr(cidx, arg.expr);
                try self.emit(cidx, if (has_receiver) .call_method else .call, @intCast(c.args.len));
            }
        },
        else => unreachable, // hasOptionalInChain
    }
}
