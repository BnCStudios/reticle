const std = @import("std");
const ast = @import("../ast.zig");
const lexer = @import("../lexer.zig");
const parser = @import("../parser.zig");

const Error = parser.Error;
const Parser = parser.Parser;
const Pattern = ast.Pattern;
const VarKind = ast.VarKind;

/// What the function being parsed allows and turned out to use.
pub const FuncCtx = struct {
    parent: ?*FuncCtx = null,
    is_function: bool = false,
    is_arrow: bool = false,
    super_property: bool = false,
    super_call: bool = false,
    new_target: bool = false,
    /// Field initializers and static blocks have no `arguments`.
    no_arguments: bool = false,
    uses_this: bool = false,
    uses_arguments: bool = false,
    uses_new_target: bool = false,
    in_params: bool = false,
    has_eval: bool = false,
};

/// The names declared in a block or function body.
pub const Scope = struct {
    parent: ?*Scope = null,
    is_function: bool = false,
    /// Not directly in a script or in the cases of a `switch`, which have no end of their own.
    allows_using: bool = true,
    /// Names of `let`, `const`, `class` and of functions in blocks.
    lexical: std.StringHashMapUnmanaged(enum { binding, function, catch_param }) = .empty,
    /// Names declared by `var` here or in an inner block, and by functions.
    vars: std.StringArrayHashMapUnmanaged(void) = .empty,
    params: std.StringHashMapUnmanaged(void) = .empty,
};

pub const PrivateName = struct { kind: enum { other, getter, setter, accessor_pair }, is_static: bool };

/// The private names a class body declares, and the ones it uses.
pub const PrivateScope = struct {
    parent: ?*PrivateScope,
    names: std.StringHashMapUnmanaged(PrivateName) = .empty,
    uses: std.StringArrayHashMapUnmanaged(void) = .empty,
};

/// Whether `tok` can name a variable here.
pub fn isBindingName(self: *Parser, tok: lexer.Token) bool {
    const eql = std.mem.eql;
    switch (tok.kind) {
        .kw_of => return true,
        .kw_let, .kw_static => return !self.strict,
        .ident => {},
        else => return false,
    }
    const name = tok.lexeme;
    for ([_][]const u8{ "debugger", "enum", "export", "import", "with" }) |word| {
        if (eql(u8, name, word)) return false;
    }
    if (eql(u8, name, "await")) return !self.in_async and self.module == null and !staticBlockReservesAwait(self);
    if (eql(u8, name, "yield")) return !self.in_generator and !self.strict;
    if (!self.strict) return true;
    for ([_][]const u8{ "implements", "interface", "let", "package", "private", "protected", "public", "static" }) |word| {
        if (eql(u8, name, word)) return false;
    }
    return true;
}

pub fn inStaticBlock(self: *const Parser) bool {
    return self.ctx.no_arguments and !self.ctx.is_arrow and self.ctx.is_function;
}

/// Whether `await` is reserved by a static block, also in parameters of arrow functions.
fn staticBlockReservesAwait(self: *Parser) bool {
    var ctx = self.ctx;
    while (ctx.is_arrow and ctx.in_params) ctx = ctx.parent orelse break;
    return ctx.no_arguments and ctx.is_function;
}

pub fn expectBindingName(self: *Parser) Error![]const u8 {
    const tok = self.peek();
    if (!self.isBindingName(tok)) return self.unexpected();
    if (self.strict and isRestricted(tok.lexeme)) return self.refuse(strict_name, "");
    return self.advance().lexeme;
}

const strict_name = "Unexpected eval or arguments in strict mode{s}";

/// Strict code cannot bind or assign these.
pub fn isRestricted(name: []const u8) bool {
    return std.mem.eql(u8, name, "eval") or std.mem.eql(u8, name, "arguments");
}

pub fn noteReference(self: *Parser, name: []const u8) Error!void {
    if (!std.mem.eql(u8, name, "arguments")) return;
    var ctx = self.ctx;
    while (true) {
        if (ctx.no_arguments) return error.InvalidSyntax;
        ctx.uses_arguments = true;
        if (!ctx.is_arrow) return;
        ctx = ctx.parent orelse return;
    }
}

/// Arrow functions use the `this` of the function around them.
pub fn noteThis(self: *Parser) void {
    var ctx = self.ctx;
    while (true) {
        ctx.uses_this = true;
        if (!ctx.is_arrow) return;
        ctx = ctx.parent orelse return;
    }
}

/// Called at `eval(`. The evaluated code can use whatever this function can.
pub fn noteDirectEval(self: *Parser) ast.EvalSite {
    self.closure_count += 1;
    self.eval_count += 1;
    self.ctx.has_eval = true;
    var ctx = self.ctx;
    while (true) {
        ctx.uses_this = true;
        ctx.uses_arguments = true;
        ctx.uses_new_target = true;
        if (!ctx.is_arrow) break;
        ctx = ctx.parent orelse break;
    }
    return .{
        .new_target = ctx.new_target,
        .super_property = self.ctx.super_property,
        .super_call = self.ctx.super_call,
        .no_arguments = ctx.no_arguments,
    };
}

/// The function `this` belongs to: arrow functions share that of their parent.
pub fn thisCtx(self: *Parser) *FuncCtx {
    var ctx = self.ctx;
    while (ctx.is_arrow) ctx = ctx.parent orelse break;
    return ctx;
}

/// `is_function`: of a kind that code which is not strict can repeat in a block.
pub fn declareLexical(self: *Parser, name: []const u8, is_function: bool) Error!void {
    const scope = self.scope;
    if (scope.vars.contains(name) or scope.params.contains(name)) return self.refuse("Identifier '{s}' has already been declared", name);
    const slot = try scope.lexical.getOrPut(self.alloc, name);
    if (slot.found_existing) {
        const both_functions = is_function and slot.value_ptr.* == .function;
        if (!both_functions or self.strict) return self.refuse("Identifier '{s}' has already been declared", name);
    }
    slot.value_ptr.* = if (is_function) .function else .binding;
}

pub fn declareVar(self: *Parser, name: []const u8) Error!void {
    var scope = self.scope;
    while (true) {
        if (scope.lexical.get(name)) |kind| if (kind != .catch_param) return self.refuse("Identifier '{s}' has already been declared", name);
        try scope.vars.put(self.alloc, name, {});
        if (scope.is_function) return;
        scope = scope.parent orelse return;
    }
}

pub fn declarePattern(self: *Parser, pat: *const Pattern, kind: VarKind) Error!void {
    switch (pat.*) {
        .ident => |name| if (kind == .var_kind) {
            try self.declareVar(name);
        } else {
            if (std.mem.eql(u8, name, "let")) return self.refuse("{s} is disallowed as a lexically bound name", name);
            try self.declareLexical(name, false);
        },
        .array => |a| for (a.elems) |elem| {
            if (elem.pattern) |p| try self.declarePattern(p, kind);
        },
        .object => |o| for (o.props) |prop| try self.declarePattern(prop.pattern, kind),
    }
}

pub fn declareParam(self: *Parser, scope: *Scope, pat: *const Pattern, unique: bool) Error!void {
    switch (pat.*) {
        .ident => |name| {
            if (self.strict and isRestricted(name)) return self.refuse(strict_name, "");
            const slot = try scope.params.getOrPut(self.alloc, name);
            if (slot.found_existing and unique) return self.refuse("Duplicate parameter name not allowed in this context{s}", "");
        },
        .array => |a| for (a.elems) |elem| {
            if (elem.pattern) |p| try self.declareParam(scope, p, unique);
        },
        .object => |o| for (o.props) |prop| try self.declareParam(scope, prop.pattern, unique),
    }
}
