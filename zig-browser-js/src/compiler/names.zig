const std = @import("std");
const ast = @import("../ast.zig");
const bytecode = @import("../bytecode.zig");
const compiler = @import("../compiler.zig");
const entries = @import("../modules/entries.zig");

const Compiler = compiler.Compiler;
const Error = compiler.Error;

pub const rest_keys_name = "%rest_keys";

pub fn declareVars(self: *Compiler, cidx: u32, names: []const []const u8) Error!void {
    for (names) |name| try self.emit(cidx, .declare_var, try self.addStringConst(cidx, name));
}

/// Declare everything that a script declares, and give the functions their values.
pub fn declareScript(self: *Compiler, cidx: u32, prog: *const ast.Program) Error!void {
    var lexical: Names = .empty;
    var functions: Names = .empty;
    for (prog.stmts) |st| {
        try self.addLexicalNames(&lexical, st);
        if (st.* != .func_decl) continue;
        // They are made first: without memory for one of them nothing is declared.
        if (functions.items.len == 0) try self.emit(cidx, .make_array, 0);
        try functions.append(self.alloc, st.func_decl.name);
        try self.compileClosure(cidx, st.func_decl, st.func_decl.name);
        try self.emit(cidx, .array_push, 0);
    }
    if (lexical.items.len + prog.var_names.len == 0) return;
    const first = try self.addConst(cidx, .{ .names = try copyNames(self, lexical.items) });
    _ = try self.addConst(cidx, .{ .names = try copyNames(self, functions.items) });
    _ = try self.addConst(cidx, .{ .names = try copyNames(self, prog.var_names) });
    try self.emit(cidx, .declare_script, first);
}

fn copyNames(self: *Compiler, names: []const []const u8) Error![]const []const u8 {
    const owned = try self.alloc.alloc([]const u8, names.len);
    for (owned, names) |*to, name| to.* = try self.alloc.dupe(u8, name);
    return owned;
}

/// Create the variables of a function body apart from its parameters.
pub fn pushVars(self: *Compiler, cidx: u32, names: []const []const u8) Error!void {
    try self.emit(cidx, .push_vars_env, try self.addConst(cidx, .{ .names = try copyNames(self, names) }));
}

pub const Names = std.ArrayListUnmanaged([]const u8);

/// Create variables that cannot be used until they are defined.
pub fn declareLets(self: *Compiler, cidx: u32, names: Names) Error!void {
    if (names.items.len == 0) return;
    const operand = try self.addConst(cidx, .{ .names = try copyNames(self, names.items) });
    const code = self.chunks.items[cidx].code.items;
    // The two always go together at the start of a block: no jump leads between.
    if (code.len > 0 and code[code.len - 1].op == .push_env and code[code.len - 1].operand == 0) {
        code[code.len - 1].operand = operand + 1;
    } else {
        try self.emit(cidx, .declare_lets, operand);
    }
}

pub fn addPatternNames(self: *Compiler, names: *Names, pat: *const ast.Pattern) Error!void {
    switch (pat.*) {
        .ident => |name| try names.append(self.alloc, name),
        .array => |a| for (a.elems) |elem| if (elem.pattern) |p| try self.addPatternNames(names, p),
        .object => |o| for (o.props) |prop| try self.addPatternNames(names, prop.pattern),
    }
}

/// The names that `let`, `const` and `class` declare directly in `st`.
pub fn addLexicalNames(self: *Compiler, names: *Names, st: *const ast.Stmt) Error!void {
    switch (st.*) {
        .var_decl => |vd| if (vd.kind != .var_kind) {
            for (vd.decls) |d| try self.addPatternNames(names, d.pattern);
        },
        .export_default => try names.append(self.alloc, entries.default_name),
        .class_decl => |class| try names.append(self.alloc, class.name.?),
        else => {},
    }
}

// Inside `with`, a name is looked up in two steps: which object has it, if any,
// and then the access. The first result stays on the stack in between, as
// evaluating the right side of an assignment can change what the object has.

fn withGetOp(self: *const Compiler, cidx: u32) bytecode.OpCode {
    return if (self.chunks.items[cidx].is_strict) .with_get_strict else .with_get;
}

/// Push the value of the variable `name`. No object has the internal ones.
pub fn loadName(self: *Compiler, cidx: u32, name: []const u8) Error!void {
    const ni = try self.addStringConst(cidx, name);
    if (self.chunks.items[cidx].in_with and name[0] != '%') {
        try self.emit(cidx, .with_find, ni);
        try self.emit(cidx, withGetOp(self, cidx), ni);
    } else {
        try self.emit(cidx, .get_var, ni);
    }
}

/// Push the `this` that a call of `name` passes, and its value.
pub fn loadReceiver(self: *Compiler, cidx: u32, name: []const u8) Error!void {
    const ni = try self.addStringConst(cidx, name);
    try self.emit(cidx, .with_find, ni);
    try self.emit(cidx, .dup, 0);
    try self.emit(cidx, withGetOp(self, cidx), ni);
}

/// Whether evaluating a value can change which variable `name` means.
pub fn findsFirst(self: *const Compiler, cidx: u32) bool {
    const cb = &self.chunks.items[cidx];
    return cb.in_with or cb.has_eval;
}

/// Find the variable that `endStore` will change. With `reads`, also push its value.
pub fn beginStore(self: *Compiler, cidx: u32, name: []const u8, reads: bool) Error!u32 {
    const ni = try self.addStringConst(cidx, name);
    if (self.findsFirst(cidx)) {
        try self.emit(cidx, .ref_find, ni);
        if (reads) {
            try self.emit(cidx, .dup, 0);
            try self.emit(cidx, withGetOp(self, cidx), ni);
        }
    } else if (reads) {
        try self.emit(cidx, .get_var, ni);
    }
    return ni;
}

/// Store the value on top of the stack, and leave it there.
pub fn endStore(self: *Compiler, cidx: u32, ni: u32) Error!void {
    const cb = &self.chunks.items[cidx];
    const op: bytecode.OpCode = if (self.findsFirst(cidx))
        (if (cb.is_strict) .ref_set_strict else .ref_set)
    else if (cb.is_strict) .set_var_strict else .set_var;
    try self.emit(cidx, op, ni);
}

/// Pop a value into the variable `name`.
pub fn storeTop(self: *Compiler, cidx: u32, name: []const u8) Error!void {
    const ni = try self.beginStore(cidx, name, false);
    if (self.findsFirst(cidx)) try self.emit(cidx, .swap, 0);
    try storeFound(self, cidx, ni);
}

/// Pop a value into the variable that `beginStore` found.
pub fn storeFound(self: *Compiler, cidx: u32, ni: u32) Error!void {
    try self.endStore(cidx, ni);
    try self.emit(cidx, .pop, 0);
}

/// An internal variable that no other code uses.
pub fn tempName(self: *Compiler, prefix: []const u8) Error![]const u8 {
    self.temp_counter += 1;
    return try std.fmt.allocPrint(self.alloc, "{s}{d}", .{ prefix, self.temp_counter });
}
