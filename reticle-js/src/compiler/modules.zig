//! The code of a module: a first part that makes its variables and functions, which
//! runs when the module is linked, and its statements from `body_ip` on.

const std = @import("std");
const ast = @import("../ast.zig");
const compiler = @import("../compiler.zig");
const entries = @import("../modules/entries.zig");
const names_mod = @import("names.zig");
const statements = @import("statements.zig");
const using = @import("using.zig");

const Compiler = compiler.Compiler;
const Error = compiler.Error;
const default_name = entries.default_name;

pub fn compileBody(self: *Compiler, cidx: u32, prog: *const ast.Program) Error!void {
    try self.declareVars(cidx, prog.var_names);
    var names: names_mod.Names = .empty;
    for (prog.stmts) |st| try self.addLexicalNames(&names, st);
    try self.declareLets(cidx, names);
    for (prog.stmts) |st| {
        if (st.* != .func_decl) continue;
        const name = st.func_decl.name;
        try self.compileClosure(cidx, st.func_decl, if (std.mem.eql(u8, name, default_name)) "default" else name);
        try self.emit(cidx, .define_var, try self.addStringConst(cidx, name));
    }
    self.chunks.items[cidx].body_ip = self.currentIp(cidx);
    const region = try using.beginFor(self, cidx, prog.stmts);
    for (prog.stmts) |st| {
        if (st.* != .func_decl) try statements.compileStmt(self, cidx, st);
    }
    if (region) |r| try using.end(self, cidx, r);
    try self.emit(cidx, .push_undef, 0);
}

pub fn compileDefault(self: *Compiler, cidx: u32, expr: *const ast.Expr) Error!void {
    try self.compileNamed(cidx, expr, "default");
    try self.emit(cidx, .define_let, try self.addStringConst(cidx, default_name));
}
