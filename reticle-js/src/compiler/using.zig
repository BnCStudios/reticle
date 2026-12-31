//! `using` and `await using`: a block that has them disposes of the values however it ends.

const ast = @import("../ast.zig");
const compiler = @import("../compiler.zig");

const Compiler = compiler.Compiler;
const Error = compiler.Error;

/// Code between `begin` and `end` that declares something with `using`.
pub const Region = struct {
    /// An internal variable of the innermost environment.
    resources: []const u8,
    is_async: bool,
    handler: usize,
    outer: ?[]const u8,
};

/// Open a region if `stmts` need one.
pub fn beginFor(self: *Compiler, cidx: u32, stmts: []const *ast.Stmt) Error!?Region {
    var found = false;
    var is_async = false;
    for (stmts) |st| if (st.* == .var_decl and st.var_decl.kind.isUsing()) {
        found = true;
        is_async = is_async or st.var_decl.kind == .await_using_kind;
    };
    return if (found) try begin(self, cidx, is_async) else null;
}

/// Open a region where the stack is as high as at its end.
pub fn begin(self: *Compiler, cidx: u32, is_async: bool) Error!Region {
    const name = try self.tempName("%resources");
    try self.emit(cidx, .dispose_start, 0);
    try self.emit(cidx, .define_const, try self.addStringConst(cidx, name));
    const cb = &self.chunks.items[cidx];
    // A `return` or a jump further out also disposes of them.
    try cb.finally_stack.append(self.alloc, .{
        .stmts = null,
        .depths = cb.depths,
        .loop_count = cb.loops.items.len,
        .is_async = is_async,
        .resources = name,
    });
    cb.depths.handlers += 1;
    const outer = cb.resources;
    cb.resources = name;
    return .{ .resources = name, .is_async = is_async, .handler = try self.emitJump(cidx, .push_finally), .outer = outer };
}

/// Open a region for the value on top of the stack, which a variable of `kind` gets next.
pub fn beginWith(self: *Compiler, cidx: u32, kind: ast.VarKind) Error!Region {
    // The handler notes the height of the stack, to which the value does not belong: it is
    // gone once the variable has it.
    const name = try self.tempName("%resource");
    try self.emit(cidx, .define_const, try self.addStringConst(cidx, name));
    const region = try begin(self, cidx, kind == .await_using_kind);
    try load(self, cidx, name);
    try add(self, cidx, kind);
    return region;
}

pub fn end(self: *Compiler, cidx: u32, region: Region) Error!void {
    self.chunks.items[cidx].resources = region.outer;
    _ = self.chunks.items[cidx].finally_stack.pop();
    try self.emitPopTry(cidx);
    try dispose(self, cidx, region.resources, region.is_async);
    const done = try self.emitJump(cidx, .jump);

    self.patchJump(cidx, region.handler);
    try fail(self, cidx, region.resources);
    // This throws again at its end.
    try dispose(self, cidx, region.resources, region.is_async);
    self.patchJump(cidx, done);
}

/// Note the value on top of the stack, which a variable of `kind` gets next.
pub fn add(self: *Compiler, cidx: u32, kind: ast.VarKind) Error!void {
    try load(self, cidx, self.chunks.items[cidx].resources.?);
    try self.emit(cidx, .dispose_add, @intFromBool(kind == .await_using_kind));
}

pub fn dispose(self: *Compiler, cidx: u32, resources: []const u8, is_async: bool) Error!void {
    if (is_async) {
        const next = self.currentIp(cidx);
        const handler = try self.emitJump(cidx, .push_try);
        try load(self, cidx, resources);
        try self.emit(cidx, .dispose_next, 0);
        const done = try self.emitJump(cidx, .jump_if_false);
        try self.emit(cidx, .await_op, 0);
        try self.emit(cidx, .pop, 0);
        try self.emit(cidx, .pop_try, 0);
        try self.emit(cidx, .jump, next);
        self.patchJump(cidx, handler);
        try fail(self, cidx, resources);
        try self.emit(cidx, .jump, next);
        self.patchJump(cidx, done);
        try self.emit(cidx, .pop, 0);
        try self.emit(cidx, .pop_try, 0);
    }
    try load(self, cidx, resources);
    try self.emit(cidx, .dispose_end, 0);
}

fn fail(self: *Compiler, cidx: u32, resources: []const u8) Error!void {
    try self.emit(cidx, .get_caught, 0);
    try load(self, cidx, resources);
    try self.emit(cidx, .dispose_fail, 0);
}

fn load(self: *Compiler, cidx: u32, resources: []const u8) Error!void {
    try self.emit(cidx, .get_var, try self.addStringConst(cidx, resources));
}
