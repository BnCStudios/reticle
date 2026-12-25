const std = @import("std");
const ast = @import("../ast.zig");
const bytecode = @import("../bytecode.zig");
const compiler = @import("../compiler.zig");
const functions = @import("functions.zig");
const optional_chain = @import("optional_chain.zig");

const Compiler = compiler.Compiler;
const Error = compiler.Error;
const OpCode = bytecode.OpCode;
const SetFlags = bytecode.SetFlags;
const args_name = bytecode.args_name;
const new_target_name = bytecode.new_target_name;

pub fn compileExpr(self: *Compiler, cidx: u32, expr: *const ast.Expr) Error!void {
    switch (expr.*) {
        .number => |n| {
            const ci = try self.addConst(cidx, .{ .number = n });
            try self.emit(cidx, .push_const, ci);
        },
        .bigint => |raw| {
            const ci = try self.addBigIntConst(cidx, raw);
            try self.emit(cidx, .push_const, ci);
        },
        .string => |s| {
            const ci = try self.addStringConst(cidx, s);
            try self.emit(cidx, .push_const, ci);
        },
        .regex_lit => |rx| {
            const pat = try self.alloc.dupe(u8, rx.pattern);
            const flg = try self.alloc.dupe(u8, rx.flags);
            const ci = try self.addConst(cidx, .{ .regex = .{ .pattern = pat, .flags = flg } });
            try self.emit(cidx, .make_regex, ci);
        },
        .bool_lit => |b| try self.emit(cidx, if (b) .push_true else .push_false, 0),
        .null_lit => try self.emit(cidx, .push_null, 0),
        .this_expr => try self.emit(cidx, thisOp(self, cidx), 0),
        .private_name => |name| try self.emit(cidx, .get_var, try self.privateConst(cidx, "#", name)),
        .new_target => try self.emit(cidx, .get_var, try self.addStringConst(cidx, new_target_name)),
        .tagged => |t| try compileTagged(self, cidx, t.tag, t.cooked, t.raw, t.exprs),
        .super_expr => try self.emit(cidx, thisOp(self, cidx), 0),
        .ident => |name| try self.loadName(cidx, name),
        .template => |tpl| {
            const c0 = try self.addStringConst(cidx, tpl.quasis[0]);
            try self.emit(cidx, .push_const, c0);
            for (tpl.exprs, 0..) |e, i| {
                try self.compileExpr(cidx, e);
                try self.emit(cidx, .to_string, 0);
                try self.emit(cidx, .add, 0);
                if (tpl.quasis[i + 1].len > 0) {
                    const cq = try self.addStringConst(cidx, tpl.quasis[i + 1]);
                    try self.emit(cidx, .push_const, cq);
                    try self.emit(cidx, .add, 0);
                }
            }
        },
        .array_lit => |elems| {
            try self.emit(cidx, .make_array, 0);
            for (elems) |el| {
                if (el.expr.* == .elision) {
                    try self.emit(cidx, .array_hole, 0);
                    continue;
                }
                try self.compileExpr(cidx, el.expr);
                try self.emit(cidx, if (el.is_spread) .array_spread else .array_push, 0);
            }
        },
        .object_lit => |props| {
            try self.emit(cidx, .make_object, 0);
            for (props) |p| {
                switch (p) {
                    .key_val => |kv| {
                        try self.compileExpr(cidx, kv.key_expr);
                        const literal: ?[]const u8 = if (kv.key_expr.* == .string) kv.key_expr.string else null;
                        if (literal == null) try self.emit(cidx, .to_prop_key, 0);
                        try self.compileNamed(cidx, kv.val, literal);
                        try self.emit(cidx, .object_set, @bitCast(SetFlags{ .names = functions.isAnonymousFunction(kv.val) }));
                    },
                    .method => |m| {
                        try self.compileExpr(cidx, m.key_expr);
                        if (m.key_expr.* != .string) try self.emit(cidx, .to_prop_key, 0);
                        try self.compileClosure(cidx, m.func, m.func.name);
                        switch (m.kind) {
                            .method => try self.emit(cidx, .object_set, @bitCast(SetFlags{ .names = true, .is_method = true })),
                            .getter => try self.emit(cidx, .object_accessor, 0),
                            .setter => try self.emit(cidx, .object_accessor, 1),
                        }
                    },
                    .proto_again => return error.CompileError,
                    .proto => |val| {
                        try self.compileExpr(cidx, val);
                        try self.emit(cidx, .object_proto, 0);
                    },
                    .shorthand_default => return error.CompileError,
                    .spread => |se| {
                        try self.compileExpr(cidx, se);
                        try self.emit(cidx, .object_spread, 0);
                    },
                }
            }
        },
        .unary => |u| {
            if (u.op == .delete_op and u.operand.* == .member) {
                const m = u.operand.member;
                try self.compileExpr(cidx, m.object);
                try self.compileExpr(cidx, m.property);
                try self.emit(cidx, .delete_prop, self.strictFlag(cidx));
                return;
            }
            if (u.op == .typeof_op and u.operand.* == .ident) {
                // `typeof undeclaredVar` returns "undefined" without throwing.
                const ni = try self.addStringConst(cidx, u.operand.ident);
                if (self.chunks.items[cidx].in_with) {
                    try self.emit(cidx, .with_find, ni);
                    try self.emit(cidx, if (self.chunks.items[cidx].is_strict) .with_typeof_strict else .with_typeof, ni);
                } else {
                    try self.emit(cidx, .typeof_op, ni + 1); // operand > 0 signals safe ident typeof
                }
                return;
            }
            if (u.op == .delete_op and u.operand.* == .ident) {
                const ni = try self.addStringConst(cidx, u.operand.ident);
                if (self.chunks.items[cidx].in_with) try self.emit(cidx, .with_find, ni);
                try self.emit(cidx, if (self.chunks.items[cidx].in_with) .with_delete else .delete_var, ni);
                return;
            }
            try self.compileExpr(cidx, u.operand);
            switch (u.op) {
                .neg => try self.emit(cidx, .neg, 0),
                .pos => try self.emit(cidx, .pos, 0),
                .log_not => try self.emit(cidx, .log_not, 0),
                .bit_not => try self.emit(cidx, .bit_not, 0),
                .typeof_op => try self.emit(cidx, .typeof_op, 0),
                .void_op => {
                    try self.emit(cidx, .pop, 0);
                    try self.emit(cidx, .push_undef, 0);
                },
                .delete_op => {
                    try self.emit(cidx, .pop, 0);
                    // This is not a reference.
                    try self.emit(cidx, .push_true, 0);
                },
            }
        },
        .update => |upd| {
            const op: OpCode = if (upd.is_inc) .inc else .dec;
            switch (upd.target.*) {
                .ident => |name| {
                    const ni = try self.beginStore(cidx, name, true);
                    if (!upd.is_prefix) {
                        // The expression yields the old value after conversion.
                        try self.emit(cidx, .to_numeric, 0);
                        if (self.chunks.items[cidx].in_with) {
                            // stack: [object, val] -> [val, object, val]
                            try self.emit(cidx, .swap, 0);
                            try self.emit(cidx, .dup2, 0);
                            try self.emit(cidx, .pop, 0);
                        } else {
                            try self.emit(cidx, .dup, 0);
                        }
                    }
                    try self.emit(cidx, op, 0);
                    try self.endStore(cidx, ni);
                    if (!upd.is_prefix) try self.emit(cidx, .pop, 0);
                },
                .member => |m| {
                    try self.compileExpr(cidx, m.object);
                    try self.compileExpr(cidx, m.property);
                    if (m.computed) try self.emit(cidx, .to_prop_key, 0);
                    try self.emit(cidx, .dup2, 0);
                    try self.emit(cidx, .get_prop, 0);
                    if (!upd.is_prefix) {
                        // The expression yields the old value after conversion.
                        try self.emit(cidx, .to_numeric, 0);
                        try self.emit(cidx, .tuck3, 0);
                    }
                    try self.emit(cidx, op, 0);
                    try self.emit(cidx, .set_prop, self.strictFlag(cidx));
                    if (!upd.is_prefix) try self.emit(cidx, .pop, 0);
                },
                else => return error.CompileError,
            }
        },
        .binary => |b| {
            if (b.op == .log_and) {
                try self.compileExpr(cidx, b.left);
                try self.emit(cidx, .dup, 0);
                const end_jmp = try self.emitJump(cidx, .jump_if_false);
                try self.emit(cidx, .pop, 0);
                try self.compileExpr(cidx, b.right);
                self.patchJump(cidx, end_jmp);
                return;
            }
            if (b.op == .log_or) {
                try self.compileExpr(cidx, b.left);
                try self.emit(cidx, .dup, 0);
                const end_jmp = try self.emitJump(cidx, .jump_if_true);
                try self.emit(cidx, .pop, 0);
                try self.compileExpr(cidx, b.right);
                self.patchJump(cidx, end_jmp);
                return;
            }
            if (b.op == .nullish) {
                try self.compileExpr(cidx, b.left);
                try self.emit(cidx, .dup, 0);
                const end_jmp = try self.emitJump(cidx, .jump_if_not_nullish);
                try self.emit(cidx, .pop, 0);
                try self.compileExpr(cidx, b.right);
                self.patchJump(cidx, end_jmp);
                return;
            }
            try self.compileExpr(cidx, b.left);
            try self.compileExpr(cidx, b.right);
            const op: OpCode = switch (b.op) {
                .add => .add,
                .sub => .sub,
                .mul => .mul,
                .div => .div,
                .mod => .mod,
                .pow => .pow,
                .eq => .eq,
                .neq => .neq,
                .strict_eq => .strict_eq,
                .strict_neq => .strict_neq,
                .lt => .lt,
                .lte => .lte,
                .gt => .gt,
                .gte => .gte,
                .bit_and => .bit_and,
                .bit_or => .bit_or,
                .bit_xor => .bit_xor,
                .shl => .shl,
                .shr => .shr,
                .ushr => .ushr,
                .in_op => .in_op,
                .instanceof_op => .instanceof_op,
                .log_and, .log_or, .nullish => unreachable,
            };
            try self.emit(cidx, op, 0);
        },
        .assign => |a| {
            try compileAssign(self, cidx, a.op, a.left, a.right);
        },
        .ternary => |t| {
            try self.compileExpr(cidx, t.cond);
            const else_jmp = try self.emitJump(cidx, .jump_if_false);
            try self.compileExpr(cidx, t.then_expr);
            const end_jmp = try self.emitJump(cidx, .jump);
            self.patchJump(cidx, else_jmp);
            try self.compileExpr(cidx, t.else_expr);
            self.patchJump(cidx, end_jmp);
        },
        .import_meta => try self.emit(cidx, .import_meta, 0),
        .import_call => |call| {
            for (call.args) |arg| try self.compileExpr(cidx, arg.expr);
            if (call.args.len == 1) try self.emit(cidx, .push_undef, 0);
            try self.emit(cidx, .import_call, @intFromBool(call.has_phase));
        },
        .member => |m| {
            if (optional_chain.hasOptionalInChain(expr)) {
                try self.compileOptionalChainRoot(cidx, expr);
                return;
            }
            if (m.object.* == .super_expr) {
                if (!m.computed and m.property.* == .string) {
                    const ni = try self.addStringConst(cidx, m.property.string);
                    try self.emit(cidx, .get_super_prop, ni);
                } else {
                    try self.compileExpr(cidx, m.property);
                    try self.emit(cidx, .get_super_prop_dyn, 0);
                }
                return;
            }
            try self.compileExpr(cidx, m.object);
            try self.compileExpr(cidx, m.property);
            try self.emit(cidx, .get_prop, 0);
        },
        .call => |c| {
            if (!c.is_new and optional_chain.hasOptionalInChain(expr)) {
                try self.compileOptionalChainRoot(cidx, expr);
                return;
            }
            var has_spread = false;
            for (c.args) |arg| {
                if (arg.is_spread) {
                    has_spread = true;
                    break;
                }
            }

            // A class without a constructor passes on its arguments as they are.
            if (c.callee.* == .super_expr and c.args.len == 1 and c.args[0].is_spread and
                c.args[0].expr.* == .ident and std.mem.eql(u8, c.args[0].expr.ident, args_name))
            {
                try self.compileExpr(cidx, c.args[0].expr);
                try self.emit(cidx, .call_super_spread, 0);
                return;
            }

            // `super(args...)` call inside derived class constructor.
            if (c.callee.* == .super_expr) {
                if (has_spread) {
                    try self.emit(cidx, .make_array, 0);
                    for (c.args) |arg| {
                        try self.compileExpr(cidx, arg.expr);
                        try self.emit(cidx, if (arg.is_spread) .array_spread else .array_push, 0);
                    }
                    try self.emit(cidx, .call_super_spread, 0);
                } else {
                    for (c.args) |arg| try self.compileExpr(cidx, arg.expr);
                    try self.emit(cidx, .call_super, @intCast(c.args.len));
                }
                return;
            }

            if (c.eval_site) |allowed| {
                if (self.chunks.items[cidx].in_with) try self.loadReceiver(cidx, c.callee.ident) else try self.compileExpr(cidx, c.callee);
                if (has_spread) try self.emit(cidx, .make_array, 0);
                for (c.args) |arg| {
                    try self.compileExpr(cidx, arg.expr);
                    if (has_spread) try self.emit(cidx, if (arg.is_spread) .array_spread else .array_push, 0);
                }
                var site = allowed;
                site.arg_count = std.math.cast(u24, c.args.len) orelse return error.TooManyInstructions;
                site.has_spread = has_spread;
                site.is_strict = self.chunks.items[cidx].is_strict;
                site.is_derived = self.chunks.items[cidx].is_derived;
                site.in_with = self.chunks.items[cidx].in_with;
                try self.emit(cidx, .call_eval, @bitCast(site));
                return;
            }

            if (has_spread) {
                if (!c.is_new and c.callee.* == .member) {
                    const m = c.callee.member;
                    if (m.object.* == .super_expr) {
                        try self.emit(cidx, thisOp(self, cidx), 0);
                        if (!m.computed and m.property.* == .string) {
                            const ni = try self.addStringConst(cidx, m.property.string);
                            try self.emit(cidx, .get_super_prop, ni);
                        } else {
                            try self.compileExpr(cidx, m.property);
                            try self.emit(cidx, .get_super_prop_dyn, 0);
                        }
                    } else {
                        try self.compileExpr(cidx, m.object);
                        try self.emit(cidx, .dup, 0);
                        try self.compileExpr(cidx, m.property);
                        try self.emit(cidx, .get_prop, 0);
                    }
                } else {
                    if (!c.is_new and c.callee.* == .ident and self.chunks.items[cidx].in_with) {
                        try self.loadReceiver(cidx, c.callee.ident);
                    } else {
                        try self.emit(cidx, .push_undef, 0);
                        try self.compileExpr(cidx, c.callee);
                    }
                }
                try self.emit(cidx, .make_array, 0);
                for (c.args) |arg| {
                    try self.compileExpr(cidx, arg.expr);
                    try self.emit(cidx, if (arg.is_spread) .array_spread else .array_push, 0);
                }
                try self.emit(cidx, .call_spread, if (c.is_new) 1 else 0);
                return;
            }

            if (!c.is_new and c.callee.* == .member) {
                const m = c.callee.member;
                if (m.object.* == .super_expr) {
                    try self.emit(cidx, thisOp(self, cidx), 0);
                    if (!m.computed and m.property.* == .string) {
                        const ni = try self.addStringConst(cidx, m.property.string);
                        try self.emit(cidx, .get_super_prop, ni);
                    } else {
                        try self.compileExpr(cidx, m.property);
                        try self.emit(cidx, .get_super_prop_dyn, 0);
                    }
                } else {
                    try self.compileExpr(cidx, m.object);
                    try self.emit(cidx, .dup, 0);
                    try self.compileExpr(cidx, m.property);
                    try self.emit(cidx, .get_prop, bytecode.for_call);
                }
                for (c.args) |arg| try self.compileExpr(cidx, arg.expr);
                try self.emit(cidx, .call_method, @intCast(c.args.len));
                return;
            }

            const has_receiver = !c.is_new and c.callee.* == .ident and self.chunks.items[cidx].in_with;
            if (has_receiver) try self.loadReceiver(cidx, c.callee.ident) else try self.compileExpr(cidx, c.callee);
            for (c.args) |arg| try self.compileExpr(cidx, arg.expr);
            try self.emit(cidx, if (c.is_new) .call_new else if (has_receiver) .call_method else .call, @intCast(c.args.len));
        },
        .func_expr => |func| {
            if (func.name.len == 0) return try self.compileClosure(cidx, func, "");
            try self.emitPushEnv(cidx);
            try self.compileClosure(cidx, func, func.name);
            try self.emit(cidx, .dup, 0);
            try self.emit(cidx, .define_fname, try self.addStringConst(cidx, func.name));
            try self.emitPopEnv(cidx);
        },
        .await_expr => |ae| {
            try self.compileExpr(cidx, ae);
            try self.emit(cidx, .await_op, 0);
        },
        .yield_expr => |ye| {
            if (ye.value) |v| {
                try self.compileExpr(cidx, v);
            } else {
                try self.emit(cidx, .push_undef, 0);
            }
            try self.emit(cidx, if (ye.is_delegate) .yield_star_op else .yield_op, 0);
        },
        .elision => {
            try self.emit(cidx, .push_undef, 0);
        },
        .class_expr => |class| try self.compileClassDef(cidx, class, class.name orelse ""),
        .sequence => |seq| {
            for (seq, 0..) |e, i| {
                try self.compileExpr(cidx, e);
                if (i + 1 < seq.len) try self.emit(cidx, .pop, 0);
            }
        },
    }
}

fn thisOp(self: *const Compiler, cidx: u32) OpCode {
    return if (self.chunks.items[cidx].is_derived) .get_this else .push_this;
}

fn compileTagged(
    self: *Compiler,
    cidx: u32,
    tag: *const ast.Expr,
    cooked: []const ?[]const u8,
    raw: []const []const u8,
    exprs: []const *ast.Expr,
) Error!void {
    const in_with = tag.* == .ident and self.chunks.items[cidx].in_with;
    const has_receiver = in_with or (tag.* == .member and tag.member.object.* != .super_expr);
    if (in_with) {
        try self.loadReceiver(cidx, tag.ident);
    } else if (has_receiver) {
        try self.compileExpr(cidx, tag.member.object);
        try self.emit(cidx, .dup, 0);
        try self.compileExpr(cidx, tag.member.property);
        try self.emit(cidx, .get_prop, 0);
    } else {
        try self.compileExpr(cidx, tag);
    }
    const own_cooked = try self.alloc.alloc(?[]const u8, cooked.len);
    for (own_cooked, cooked) |*dst, src| dst.* = if (src) |s| try self.alloc.dupe(u8, s) else null;
    const own_raw = try self.alloc.alloc([]const u8, raw.len);
    for (own_raw, raw) |*dst, src| dst.* = try self.alloc.dupe(u8, src);
    try self.emit(cidx, .get_template, try self.addConst(cidx, .{ .template = .{ .cooked = own_cooked, .raw = own_raw } }));
    for (exprs) |e| try self.compileExpr(cidx, e);
    try self.emit(cidx, if (has_receiver) .call_method else .call, @intCast(exprs.len + 1));
}

fn compoundBinaryOp(op: ast.AssignOp) ?OpCode {
    return switch (op) {
        .add_assign => .add,
        .sub_assign => .sub,
        .mul_assign => .mul,
        .div_assign => .div,
        .mod_assign => .mod,
        .pow_assign => .pow,
        .bit_and_assign => .bit_and,
        .bit_or_assign => .bit_or,
        .bit_xor_assign => .bit_xor,
        .shl_assign => .shl,
        .shr_assign => .shr,
        .ushr_assign => .ushr,
        else => null,
    };
}

fn compileAssign(
    self: *Compiler,
    cidx: u32,
    op: ast.AssignOp,
    left: *const ast.Expr,
    right: *const ast.Expr,
) Error!void {
    switch (left.*) {
        .ident => |name| {
            const ni = try self.beginStore(cidx, name, op != .assign);
            if (op == .assign) {
                try self.compileNamed(cidx, right, name);
                try self.endStore(cidx, ni);
            } else if (op == .nullish_assign or op == .and_assign or op == .or_assign) {
                try self.emit(cidx, .dup, 0);
                const skip = try self.emitJump(cidx, switch (op) {
                    .nullish_assign => .jump_if_not_nullish,
                    .and_assign => .jump_if_false,
                    .or_assign => .jump_if_true,
                    else => unreachable,
                });
                try self.emit(cidx, .pop, 0);
                try self.compileNamed(cidx, right, name);
                try self.endStore(cidx, ni);
                if (self.chunks.items[cidx].in_with) {
                    const done = try self.emitJump(cidx, .jump);
                    self.patchJump(cidx, skip);
                    try self.emit(cidx, .swap, 0);
                    try self.emit(cidx, .pop, 0);
                    self.patchJump(cidx, done);
                } else {
                    self.patchJump(cidx, skip);
                }
            } else if (compoundBinaryOp(op)) |bop| {
                try self.compileExpr(cidx, right);
                try self.emit(cidx, bop, 0);
                try self.endStore(cidx, ni);
            }
        },
        .member => |m| {
            if (op == .assign) {
                try self.compileExpr(cidx, m.object);
                try self.compileExpr(cidx, m.property);
                try self.compileExpr(cidx, right);
                try self.emit(cidx, .set_prop, self.strictFlag(cidx));
            } else if (op == .nullish_assign or op == .and_assign or op == .or_assign) {
                try self.compileExpr(cidx, m.object);
                try self.compileExpr(cidx, m.property);
                if (m.computed) try self.emit(cidx, .to_prop_key, 0);
                try self.emit(cidx, .dup2, 0);
                try self.emit(cidx, .get_prop, 0);
                try self.emit(cidx, .dup, 0);
                const skip = try self.emitJump(cidx, switch (op) {
                    .nullish_assign => .jump_if_not_nullish,
                    .and_assign => .jump_if_false,
                    .or_assign => .jump_if_true,
                    else => unreachable,
                });
                try self.emit(cidx, .pop, 0);
                try self.compileExpr(cidx, right);
                try self.emit(cidx, .set_prop, self.strictFlag(cidx));
                const done = try self.emitJump(cidx, .jump);
                self.patchJump(cidx, skip);
                try self.emit(cidx, .nip2, 0);
                self.patchJump(cidx, done);
            } else if (compoundBinaryOp(op)) |bop| {
                try self.compileExpr(cidx, m.object);
                try self.compileExpr(cidx, m.property);
                if (m.computed) try self.emit(cidx, .to_prop_key, 0);
                try self.emit(cidx, .dup2, 0);
                try self.emit(cidx, .get_prop, 0);
                try self.compileExpr(cidx, right);
                try self.emit(cidx, bop, 0);
                try self.emit(cidx, .set_prop, self.strictFlag(cidx));
            } else {
                return error.CompileError;
            }
        },
        .array_lit, .object_lit => {
            if (op != .assign) return error.CompileError;
            try self.compileExpr(cidx, right);
            try self.emit(cidx, .dup, 0);
            try self.compileExprDestructureAssign(cidx, left);
        },
        else => return error.CompileError,
    }
}
