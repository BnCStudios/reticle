const std = @import("std");
const ast = @import("../ast.zig");
const bytecode = @import("../bytecode.zig");
const compiler = @import("../compiler.zig");
const functions = @import("functions.zig");
const names_mod = @import("names.zig");

const Compiler = compiler.Compiler;
const Error = compiler.Error;
const Names = names_mod.Names;
const PrivateKind = bytecode.PrivateKind;
const SetFlags = bytecode.SetFlags;
const args_name = bytecode.args_name;

/// Push the constructor of `class`, whose `name` property is `name`.
pub fn compileClassDef(self: *Compiler, cidx: u32, class: *const ast.Class, name: []const u8) Error!void {
    // One environment holds the private names, the computed keys of fields and
    // the class itself, for use by its members.
    try self.emitPushEnv(cidx);
    const was_strict = self.chunks.items[cidx].is_strict;
    self.chunks.items[cidx].is_strict = true;
    defer self.chunks.items[cidx].is_strict = was_strict;
    var declared: std.StringHashMapUnmanaged(void) = .empty;
    for (class.elems) |elem| {
        if (elem.key != .private) continue;
        // A getter and a setter share their name.
        if (!(try declared.getOrPut(self.alloc, elem.key.private)).found_existing) try self.emit(cidx, .make_private, try self.privateConst(cidx, "#", elem.key.private));
    }

    const uses_name_early = class.super_expr != null or for (class.elems) |elem| {
        if (elem.key == .computed) break true;
    } else false;
    if (uses_name_early) if (class.name) |own_name| {
        var names: Names = .empty;
        try names.append(self.alloc, own_name);
        try self.declareLets(cidx, names);
    };
    if (class.super_expr) |se| try self.compileExpr(cidx, se);
    const ctor = for (class.elems) |elem| {
        if (elem.kind == .constructor) break elem.func.?;
    } else try defaultConstructor(self, class.super_expr != null);
    var whole = ctor.*;
    whole.source_start = class.source_start;
    whole.source_end = class.source_end;
    try self.compileClosure(cidx, &whole, name);
    try self.emit(cidx, .make_class, if (class.super_expr != null) 1 else 0);

    const key_names = try self.alloc.alloc([]const u8, class.elems.len);
    for (class.elems, key_names) |elem, *key_name| switch (elem.kind) {
        .constructor, .static_block => {},
        .field => if (elem.key == .computed) {
            key_name.* = try self.tempName("%key");
            try self.compileExpr(cidx, elem.key.computed);
            try self.emit(cidx, .to_prop_key, 0);
            try self.emit(cidx, .define_const, try self.addStringConst(cidx, key_name.*));
        },
        .method, .getter, .setter => try compileClassMethod(self, cidx, elem),
    };
    if (class.name) |own_name| {
        try self.emit(cidx, .dup, 0);
        try self.emit(cidx, .define_const, try self.addStringConst(cidx, own_name));
    }
    if (try compileInitializer(self, cidx, class, key_names, false)) {
        try self.emit(cidx, .set_fields_init, 0);
    }
    if (try compileInitializer(self, cidx, class, key_names, true)) {
        try self.emit(cidx, .run_static_init, 0);
    }
    try self.emitPopEnv(cidx);
}

/// The variable of a private name (`#`), or of its method or accessor.
pub fn privateConst(self: *Compiler, cidx: u32, comptime prefix: []const u8, name: []const u8) Error!u32 {
    return try self.addConst(cidx, .{ .string = try std.mem.concat(self.alloc, u8, &.{ prefix, name }) });
}

fn defaultConstructor(self: *Compiler, is_derived: bool) Error!*const ast.Func {
    const func = try self.alloc.create(ast.Func);
    func.* = .{ .is_class = true, .is_derived = is_derived, .is_strict = true };
    if (is_derived) {
        // Pass on all arguments: `super(...args)`.
        const Expr = ast.Expr;
        const exprs = try self.alloc.alloc(Expr, 3);
        exprs[0] = .super_expr;
        exprs[1] = .{ .ident = args_name };
        const args = try self.alloc.alloc(ast.ArrayElem, 1);
        args[0] = .{ .expr = &exprs[1], .is_spread = true };
        exprs[2] = .{ .call = .{ .callee = &exprs[0], .args = args, .optional = false, .is_new = false } };
        const stmt = try self.alloc.create(ast.Stmt);
        stmt.* = .{ .expr_stmt = &exprs[2] };
        func.body = try self.alloc.alloc(*ast.Stmt, 1);
        func.body[0] = stmt;
    }
    return func;
}

/// The constructor is on top of the stack and stays there.
fn compileClassMethod(self: *Compiler, cidx: u32, elem: ast.ClassElem) Error!void {
    const func = elem.func.?;
    switch (elem.key) {
        .private => |name| {
            // Kept in a variable until an instance is made.
            try self.compileClosure(cidx, func, switch (elem.kind) {
                .getter => try std.mem.concat(self.alloc, u8, &.{ "get ", func.name }),
                .setter => try std.mem.concat(self.alloc, u8, &.{ "set ", func.name }),
                else => func.name,
            });
            try self.emit(cidx, .set_home, @intFromBool(elem.is_static));
            try self.emit(cidx, .define_const, switch (elem.kind) {
                .getter => try self.privateConst(cidx, "%get#", name),
                .setter => try self.privateConst(cidx, "%set#", name),
                else => try self.privateConst(cidx, "%method#", name),
            });
        },
        .computed => |key| {
            try self.compileExpr(cidx, key);
            try self.emit(cidx, .to_prop_key, 0);
            try self.compileClosure(cidx, func, "");
            try self.emit(cidx, switch (elem.kind) {
                .getter => if (elem.is_static) .set_computed_static_getter else .set_computed_getter,
                .setter => if (elem.is_static) .set_computed_static_setter else .set_computed_setter,
                else => if (elem.is_static) .set_computed_static_method else .set_computed_method,
            }, 0);
        },
        .name => |name| {
            try self.compileClosure(cidx, func, name);
            try self.emit(cidx, switch (elem.kind) {
                .getter => if (elem.is_static) .set_static_getter else .set_getter,
                .setter => if (elem.is_static) .set_static_setter else .set_setter,
                else => if (elem.is_static) .set_static_method else .set_method,
            }, try self.addStringConst(cidx, name));
        },
    }
}

/// Push a function that adds the private methods and fields of an instance, or
/// of the class itself, to its `this`. Returns false if there is nothing to add.
fn compileInitializer(self: *Compiler, cidx: u32, class: *const ast.Class, key_names: []const []const u8, is_static: bool) Error!bool {
    const needed = for (class.elems) |elem| {
        if (elem.is_static != is_static) continue;
        if (elem.kind == .field or elem.kind == .static_block) break true;
        if (elem.key == .private) break true;
    } else false;
    if (!needed) return false;

    const chunk = try self.newChunk();
    self.chunks.items[chunk].is_strict = true;
    self.chunks.items[chunk].is_plain = true;
    self.chunks.items[chunk].in_with = self.chunks.items[cidx].in_with;
    for (class.elems) |elem| {
        if (elem.is_static != is_static or elem.key != .private) continue;
        const kind: PrivateKind, const source = switch (elem.kind) {
            .method => .{ .method, try self.privateConst(chunk, "%method#", elem.key.private) },
            .getter => .{ .getter, try self.privateConst(chunk, "%get#", elem.key.private) },
            .setter => .{ .setter, try self.privateConst(chunk, "%set#", elem.key.private) },
            else => continue,
        };
        try self.emit(chunk, .push_this, 0);
        try self.emit(chunk, .get_var, try self.privateConst(chunk, "#", elem.key.private));
        try self.emit(chunk, .get_var, source);
        try self.emit(chunk, .add_private, @backingInt(kind));
    }
    for (class.elems, key_names) |elem, key_name| {
        if (elem.is_static != is_static) continue;
        if (elem.kind == .static_block) {
            try self.emit(chunk, .push_this, 0);
            try self.compileClosure(chunk, elem.func.?, "");
            try self.emit(chunk, .set_home, 1);
            try self.emit(chunk, .call_method, 0);
            try self.emit(chunk, .pop, 0);
            continue;
        }
        if (elem.kind != .field) continue;
        try self.emit(chunk, .push_this, 0);
        const name: []const u8 = switch (elem.key) {
            .name => |name| name,
            .private => |name| try std.mem.concat(self.alloc, u8, &.{ "#", name }),
            .computed => "",
        };
        switch (elem.key) {
            .name => try self.emit(chunk, .push_const, try self.addStringConst(chunk, name)),
            .private => try self.emit(chunk, .get_var, try self.addStringConst(chunk, name)),
            .computed => try self.emit(chunk, .get_var, try self.addStringConst(chunk, key_name)),
        }
        if (elem.init) |init_e| {
            try self.compileNamed(chunk, init_e, name);
        } else {
            try self.emit(chunk, .push_undef, 0);
        }
        if (elem.key == .private) {
            try self.emit(chunk, .add_private, @backingInt(PrivateKind.field));
        } else {
            const names = elem.key == .computed and elem.init != null and functions.isAnonymousFunction(elem.init.?);
            try self.emit(chunk, .define_field, @bitCast(SetFlags{ .names = names }));
        }
    }
    try self.emit(chunk, .push_undef, 0);
    try self.emit(chunk, .ret, 0);
    try self.emit(cidx, .make_closure, try self.addConst(cidx, .{ .func_proto = .{
        .name = "",
        .chunk_index = chunk,
        .param_count = 0,
        .is_method = true,
        .is_strict = true,
        .uses_new_target = class.uses_new_target,
    } }));
    return true;
}
