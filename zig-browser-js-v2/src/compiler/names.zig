const std = @import("std");
const ast = @import("../ast.zig");
const compiler = @import("../compiler.zig");

const Compiler = compiler.Compiler;
const Error = compiler.Error;

pub const destructure_name = "%destructure";
pub const rest_keys_name = "%rest_keys";

pub fn declareVars(self: *Compiler, cidx: u32, names: []const []const u8) Error!void {
    for (names) |name| try self.emit(cidx, .declare_var, try self.addStringConst(cidx, name));
}

pub const Names = std.ArrayListUnmanaged([]const u8);

/// Create variables that cannot be used until they are defined.
pub fn declareLets(self: *Compiler, cidx: u32, names: Names) Error!void {
    if (names.items.len == 0) return;
    const owned = try self.alloc.alloc([]const u8, names.items.len);
    for (owned, names.items) |*to, name| to.* = try self.alloc.dupe(u8, name);
    const operand = try self.addConst(cidx, .{ .names = owned });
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
        .class_decl => |class| try names.append(self.alloc, class.name.?),
        else => {},
    }
}

/// An internal variable that no other code uses.
pub fn tempName(self: *Compiler, prefix: []const u8) Error![]const u8 {
    self.temp_counter += 1;
    return try std.fmt.allocPrint(self.alloc, "{s}{d}", .{ prefix, self.temp_counter });
}
