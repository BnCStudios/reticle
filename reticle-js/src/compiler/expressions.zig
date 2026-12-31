const std = @import("std");
const ast = @import("../ast.zig");
const bytecode = @import("../bytecode.zig");
const compiler = @import("../compiler.zig");
const functions = @import("functions.zig");
const names_mod = @import("names.zig");
const string = @import("../value/string.zig");

const Compiler = compiler.Compiler;
const Error = compiler.Error;
const OpCode = bytecode.OpCode;
const PieceKind = bytecode.PieceKind;
const Record = bytecode.Record;
const SetFlags = bytecode.SetFlags;
const args_name = bytecode.args_name;
const new_target_name = bytecode.new_target_name;

/// Longer literals grow while they are made.
const max_reserved = 1024;

pub fn compileExpr(self: *Compiler, cidx: u32, expr: *const ast.Expr) Error!void {
    // Eval maps compiler depth limits to RangeError. Leave room for the VM
    // which may itself be running on a stack of nested native calls.
    if (self.stack_base -| @frameAddress() > 1 << 20) return error.MaxDepthExceeded;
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
            if (tpl.exprs.len == 0) return try self.emit(cidx, .push_const, try self.addStringConst(cidx, tpl.quasis[0]));
            var pieces: Pieces = .{ .compiler = self, .cidx = cidx };
            for (tpl.quasis, 0..) |quasi, i| {
                if (quasi.len > 0) {
                    try pieces.makeRoom();
                    try self.emit(cidx, .push_const, try self.addStringConst(cidx, quasi));
                    pieces.count += 1;
                }
                if (i < tpl.exprs.len) try pieces.add(tpl.exprs[i], .template);
            }
            try self.emit(cidx, .concat, pieces.count);
        },
        .array_lit => |elems| {
            try self.emit(cidx, .make_array, @intCast(@min(elems.len, max_reserved)));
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
            const room: u32 = @intCast(@min(props.len, max_reserved));
            const known = recordLen(props);
            if (known > 0) try compileRecord(self, cidx, props[0..known], room) else try self.emit(cidx, .make_object, room);
            for (props[known..]) |p| {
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
                try self.emit(cidx, if (m.object.* == .super_expr) .delete_super else .delete_prop, self.strictFlag(cidx));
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
                        if (self.findsFirst(cidx)) {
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
                    try self.beginUpdate(cidx, m.object, m.property, m.computed);
                    if (!upd.is_prefix) {
                        // The expression yields the old value after conversion.
                        try self.emit(cidx, .to_numeric, 0);
                        try self.emit(cidx, .tuck3, 0);
                    }
                    try self.emit(cidx, op, 0);
                    try self.emitSetMember(cidx, m.object);
                    if (!upd.is_prefix) try self.emit(cidx, .pop, 0);
                },
                else => return error.CompileError,
            }
        },
        .binary => try compileBinary(self, cidx, expr),
        .assign => |a| {
            try compileAssign(self, cidx, a.op, a.left, a.right, a.in_parens);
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
        .member => try self.compileOptionalChainRoot(cidx, expr),
        .call => |c| {
            if (!c.is_new and c.eval_site == null and c.callee.* != .super_expr)
                return self.compileOptionalChainRoot(cidx, expr);
            var has_spread = false;
            for (c.args) |arg| {
                if (arg.is_spread) {
                    has_spread = true;
                    break;
                }
            }

            // Script in the arguments can change which class it is.
            if (c.callee.* == .super_expr) try self.emit(cidx, .super_ctor, 0);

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

            std.debug.assert(c.is_new);
            if (has_spread) try self.emit(cidx, .push_undef, 0);
            try self.compileExpr(cidx, c.callee);
            if (has_spread) try self.emit(cidx, .make_array, 0);
            for (c.args) |arg| {
                try self.compileExpr(cidx, arg.expr);
                if (has_spread) try self.emit(cidx, if (arg.is_spread) .array_spread else .array_push, 0);
            }
            if (has_spread) try self.emit(cidx, .call_spread, 1) else try self.emit(cidx, .call_new, @intCast(c.args.len));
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

/// How many properties at the start of a literal only take a value under a name that is known.
fn recordLen(props: []const ast.ObjectProp) usize {
    const most = @min(props.len, Record.max_len);
    for (props[0..most], 0..) |p, i| {
        const name = recordName(p) orelse return i;
        // As a key it has other bytes, which can be those of another name here.
        if (string.shapeOf(name).changed) return i;
        for (props[0..i]) |other| if (std.mem.eql(u8, recordName(other).?, name)) return i;
    }
    return most;
}

fn recordName(prop: ast.ObjectProp) ?[]const u8 {
    if (prop != .key_val or prop.key_val.key_expr.* != .string) return null;
    const name = prop.key_val.key_expr.string;
    return if (name.len == 0 or name.len > Record.max_name or std.ascii.isDigit(name[0])) null else name;
}

/// Push an object with these properties, for which `recordName` gives a name. Nothing can tell that
/// it is made after the values.
fn compileRecord(self: *Compiler, cidx: u32, props: []const ast.ObjectProp, room: u32) Error!void {
    var names: [Record.max_len][]const u8 = undefined;
    for (props, names[0..props.len]) |p, *name| {
        name.* = recordName(p).?;
        try self.compileNamed(cidx, p.key_val.val, name.*);
    }
    try self.emit(cidx, .new_record, try self.addConst(cidx, .{ .record = .{
        .names = try names_mod.copyNames(self, names[0..props.len]),
        .keys = try self.alloc.alloc([]const u8, props.len),
        .room = room,
    } }));
}

/// Push what `emitSetMember` changes. For `super`, the prototype of the home object
/// takes the place of `this`, as it can be another one by then.
pub fn pushMember(self: *Compiler, cidx: u32, object: *const ast.Expr, key: *const ast.Expr) Error!void {
    try self.compileExpr(cidx, object);
    try self.compileExpr(cidx, key);
    if (object.* == .super_expr) try self.emit(cidx, .super_base, 0);
}

/// `pushMember` with a key that is converted, and the value there.
pub fn beginUpdate(self: *Compiler, cidx: u32, object: *const ast.Expr, key: *const ast.Expr, is_computed: bool) Error!void {
    try self.pushMember(cidx, object, key);
    if (is_computed) try self.emit(cidx, .ref_key, 0);
    try self.emit(cidx, .dup2, 0);
    if (object.* != .super_expr) return try self.emit(cidx, .get_prop, 0);
    try self.emit(cidx, thisOp(self, cidx), 0);
    try self.emit(cidx, .get_super_ref, 0);
}

/// stack: [object, key] -> [val]
pub fn emitGetMember(self: *Compiler, cidx: u32, object: *const ast.Expr) Error!void {
    try self.emit(cidx, if (object.* == .super_expr) .get_super_prop else .get_prop, 0);
}

/// Push the `this` that a call of the method passes, and the method.
pub fn loadMethod(self: *Compiler, cidx: u32, object: *const ast.Expr, key: *const ast.Expr) Error!void {
    try self.compileExpr(cidx, object);
    try self.emit(cidx, .dup, 0);
    try self.compileExpr(cidx, key);
    if (object.* == .super_expr) return try self.emitGetMember(cidx, object);
    try self.emit(cidx, .get_prop, bytecode.for_call);
}

/// stack: [what `pushMember` pushed, val] -> [val]
pub fn emitSetMember(self: *Compiler, cidx: u32, object: *const ast.Expr) Error!void {
    const is_super = object.* == .super_expr;
    if (is_super) try self.emit(cidx, thisOp(self, cidx), 0);
    try self.emit(cidx, if (is_super) .set_super_ref else .set_prop, self.strictFlag(cidx));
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
    const has_receiver = in_with or tag.* == .member;
    if (in_with) {
        try self.loadReceiver(cidx, tag.ident);
    } else if (has_receiver) {
        try self.loadMethod(cidx, tag.member.object, tag.member.property);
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
    in_parens: bool,
) Error!void {
    switch (left.*) {
        .ident => |name| {
            const given: ?[]const u8 = if (in_parens) null else name;
            const ni = try self.beginStore(cidx, name, op != .assign);
            if (op == .assign) {
                try self.compileNamed(cidx, right, given);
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
                try self.compileNamed(cidx, right, given);
                try self.endStore(cidx, ni);
                if (self.findsFirst(cidx)) {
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
                try self.pushMember(cidx, m.object, m.property);
                try self.compileExpr(cidx, right);
                try self.emitSetMember(cidx, m.object);
            } else if (op == .nullish_assign or op == .and_assign or op == .or_assign) {
                try self.beginUpdate(cidx, m.object, m.property, m.computed);
                try self.emit(cidx, .dup, 0);
                const skip = try self.emitJump(cidx, switch (op) {
                    .nullish_assign => .jump_if_not_nullish,
                    .and_assign => .jump_if_false,
                    .or_assign => .jump_if_true,
                    else => unreachable,
                });
                try self.emit(cidx, .pop, 0);
                try self.compileExpr(cidx, right);
                try self.emitSetMember(cidx, m.object);
                const done = try self.emitJump(cidx, .jump);
                self.patchJump(cidx, skip);
                try self.emit(cidx, .nip2, 0);
                self.patchJump(cidx, done);
            } else if (compoundBinaryOp(op)) |bop| {
                try self.beginUpdate(cidx, m.object, m.property, m.computed);
                try self.compileExpr(cidx, right);
                try self.emit(cidx, bop, 0);
                try self.emitSetMember(cidx, m.object);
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

/// The parser builds left-associated trees in a loop. Emit their operators
/// inside out without using one native frame per operand.
fn compileBinary(self: *Compiler, cidx: u32, expr: *const ast.Expr) Error!void {
    var at = expr;
    var count: usize = 0;
    while (at.* == .binary) : (at = at.binary.left) count += 1;
    var small: [8]*const ast.Expr = undefined;
    const spine = if (count <= small.len) small[0..count] else try self.scratch.alloc(*const ast.Expr, count);
    const allocated = count > small.len;
    defer if (allocated) self.scratch.free(spine);
    at = expr;
    for (spine) |*link| {
        link.* = at;
        at = at.binary.left;
    }
    try self.compileExpr(cidx, at);
    // What is on the stack: pieces of a text, or without any a value that may be something else.
    var pieces: Pieces = .{ .compiler = self, .cidx = cidx, .count = @intFromBool(isText(at)) };
    while (count > 0) {
        count -= 1;
        const link = spine[count].binary;
        if (link.op == .add) {
            // Evaluating a literal does nothing, so the conversion can come before it.
            if (pieces.count == 0 and isLiteralText(link.right)) try pieces.convert(.operand_of_add);
            if (pieces.count > 0) {
                try pieces.add(link.right, .operand_of_add);
                continue;
            }
        }
        try pieces.join();
        try emitBinary(self, cidx, spine[count]);
        pieces.count = 0;
    }
    try pieces.join();
}

/// Pieces of a text on top of the stack. Each is converted before the next one is evaluated, as
/// when they are added one by one.
const Pieces = struct {
    compiler: *Compiler,
    cidx: u32,
    count: u32 = 0,

    fn add(self: *Pieces, expr: *const ast.Expr, kind: PieceKind) Error!void {
        try self.makeRoom();
        try self.compiler.compileExpr(self.cidx, expr);
        if (isText(expr)) self.count += 1 else try self.convert(kind);
    }

    /// Make the value on top of the stack a piece.
    fn convert(self: *Pieces, kind: PieceKind) Error!void {
        try self.compiler.emit(self.cidx, .to_piece, @backingInt(kind));
        self.count += 1;
    }

    fn makeRoom(self: *Pieces) Error!void {
        if (self.count == bytecode.max_pieces) try self.join();
    }

    /// Several become one, which is a string.
    fn join(self: *Pieces) Error!void {
        if (self.count < 2) return;
        try self.compiler.emit(self.cidx, .concat, self.count);
        self.count = 1;
    }
};

/// Whether `expr` is always a string.
fn isText(expr: *const ast.Expr) bool {
    return switch (expr.*) {
        .string, .template => true,
        .unary => |u| u.op == .typeof_op,
        else => false,
    };
}

fn isLiteralText(expr: *const ast.Expr) bool {
    return expr.* == .string or (expr.* == .template and expr.template.exprs.len == 0);
}

fn emitBinary(self: *Compiler, cidx: u32, expr: *const ast.Expr) Error!void {
    const b = expr.binary;
    const jump: ?OpCode = switch (b.op) {
        .log_and => .jump_if_false,
        .log_or => .jump_if_true,
        .nullish => .jump_if_not_nullish,
        else => null,
    };
    if (jump) |branch| {
        try self.emit(cidx, .dup, 0);
        const end = try self.emitJump(cidx, branch);
        try self.emit(cidx, .pop, 0);
        try self.compileExpr(cidx, b.right);
        self.patchJump(cidx, end);
        return;
    }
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
}
