//! Bounded ES2020+ recursive-descent / Pratt parser producing an arena-backed AST.

const std = @import("std");
const bigint = @import("bigint.zig");
const lexer = @import("lexer.zig");
const regexp = @import("regexp.zig");
const value = @import("value.zig");

pub const Limits = struct {
    max_ast_nodes: usize = 50_000,
    max_depth: usize = 128,
    lexer: lexer.Limits = .{},
};

pub const Error = lexer.Error || error{
    TooManyAstNodes,
    MaxDepthExceeded,
};

pub const VarKind = enum {
    let_kind,
    const_kind,
    var_kind,
};

pub const Pattern = union(enum) {
    ident: []const u8,
    array: ArrayPattern,
    object: ObjectPattern,
};

pub const ArrayPatternElem = struct {
    pattern: ?*Pattern,
    default_val: ?*Expr = null,
    is_rest: bool = false,
};

pub const ArrayPattern = struct {
    elems: []ArrayPatternElem,
};

pub const ObjectPatternProp = struct {
    key: []const u8,
    key_expr: ?*Expr = null,
    pattern: *Pattern,
    default_val: ?*Expr = null,
    is_rest: bool = false,
};

pub const ObjectPattern = struct {
    props: []ObjectPatternProp,
};

pub const Param = struct {
    pattern: *Pattern,
    default_val: ?*Expr = null,
    is_rest: bool = false,
};

pub const VarDecl = struct {
    pattern: *Pattern,
    init: ?*Expr,
};

pub const SwitchCase = struct {
    test_expr: ?*Expr, // null for `default`
    body: []*Stmt,
};

/// A function of any form. `name` is empty when it has none of its own.
pub const Func = struct {
    name: []const u8 = "",
    params: []Param = &.{},
    body: []*Stmt = &.{},
    is_arrow: bool = false,
    is_async: bool = false,
    is_generator: bool = false,
    is_method: bool = false,
    /// A class constructor, and whether its class extends another.
    is_class: bool = false,
    is_derived: bool = false,
    is_strict: bool = false,
    /// It, or an arrow function in it, mentions `arguments` or `new.target`.
    uses_arguments: bool = false,
    uses_new_target: bool = false,
    /// It mentions `this` or `super` itself.
    uses_this: bool = false,
    /// Names declared with `var` anywhere inside.
    var_names: []const []const u8 = &.{},
    /// Where it is in the source.
    source_start: u32 = 0,
    source_end: u32 = 0,
};

pub const PropKey = union(enum) {
    name: []const u8,
    computed: *Expr,
    private: []const u8,
};

pub const ClassElem = struct {
    kind: enum { constructor, method, getter, setter, field, static_block },
    key: PropKey = .{ .name = "" },
    is_static: bool = false,
    /// Methods, accessors and static blocks.
    func: ?*Func = null,
    /// Fields.
    init: ?*Expr = null,
};

pub const Class = struct {
    name: ?[]const u8,
    super_expr: ?*Expr,
    elems: []ClassElem,
    /// Fields and static blocks use what the class surrounds them with.
    uses_new_target: bool = false,
    source_start: u32 = 0,
    source_end: u32 = 0,
};

pub const Stmt = union(enum) {
    empty,
    expr_stmt: *Expr,
    block: []*Stmt,
    var_decl: struct {
        kind: VarKind,
        decls: []VarDecl,
    },
    if_stmt: struct {
        cond: *Expr,
        then_branch: *Stmt,
        else_branch: ?*Stmt,
    },
    while_stmt: struct {
        cond: *Expr,
        body: *Stmt,
    },
    do_while_stmt: struct {
        body: *Stmt,
        cond: *Expr,
    },
    for_stmt: struct {
        init: ?*Stmt,
        cond: ?*Expr,
        update: ?*Expr,
        body: *Stmt,
        /// Contains functions, which must see the variables of their own round.
        has_closures: bool = false,
    },
    for_of_stmt: struct {
        kind: ?VarKind,
        pattern: *Pattern,
        iter: *Expr,
        body: *Stmt,
        is_in: bool,
        is_await: bool = false,
        /// The assignment target when nothing is declared; `pattern` is unused then.
        target: ?*Expr = null,
    },
    switch_stmt: struct {
        discriminant: *Expr,
        cases: []SwitchCase,
    },
    break_stmt: ?[]const u8,
    continue_stmt: ?[]const u8,
    labeled: struct {
        label: []const u8,
        body: *Stmt,
    },
    return_stmt: ?*Expr,
    throw_stmt: *Expr,
    try_stmt: struct {
        block: []*Stmt,
        catch_param: ?*Pattern,
        catch_block: ?[]*Stmt,
        finally_block: ?[]*Stmt,
    },
    func_decl: *Func,
    class_decl: *Class,
};

pub const UnaryOp = enum {
    neg,
    pos,
    log_not,
    bit_not,
    typeof_op,
    void_op,
    delete_op,
};

pub const BinaryOp = enum {
    add,
    sub,
    mul,
    div,
    mod,
    pow,
    eq,
    neq,
    strict_eq,
    strict_neq,
    lt,
    lte,
    gt,
    gte,
    bit_and,
    bit_or,
    bit_xor,
    shl,
    shr,
    ushr,
    log_and,
    log_or,
    nullish,
    in_op,
    instanceof_op,
};

pub const AssignOp = enum {
    assign,
    add_assign,
    sub_assign,
    mul_assign,
    div_assign,
    mod_assign,
    pow_assign,
    bit_and_assign,
    bit_or_assign,
    bit_xor_assign,
    shl_assign,
    shr_assign,
    ushr_assign,
    and_assign,
    or_assign,
    nullish_assign,
};

pub const ArrayElem = struct {
    expr: *Expr,
    is_spread: bool = false,
};

pub const ObjectProp = union(enum) {
    key_val: struct {
        key_expr: *Expr,
        val: *Expr,
    },
    method: struct {
        key_expr: *Expr,
        func: *Func,
        kind: enum { method, getter, setter },
    },
    /// `__proto__: value`
    proto: *Expr,
    /// Another one, which only a destructuring pattern can have.
    proto_again: *Expr,
    shorthand_default: struct {
        name: []const u8,
        default_val: *Expr,
    },
    spread: *Expr,
};

pub const Expr = union(enum) {
    number: f64,
    bigint: []const u8,
    string: []const u8,
    /// One or two arguments.
    import_call: []ArrayElem,
    regex_lit: struct {
        pattern: []const u8,
        flags: []const u8,
    },
    bool_lit: bool,
    null_lit,
    this_expr,
    super_expr,
    ident: []const u8,
    template: struct {
        quasis: [][]const u8,
        exprs: []*Expr,
    },
    array_lit: []ArrayElem,
    object_lit: []ObjectProp,
    unary: struct {
        op: UnaryOp,
        operand: *Expr,
    },
    update: struct {
        is_inc: bool,
        is_prefix: bool,
        target: *Expr,
    },
    binary: struct {
        op: BinaryOp,
        left: *Expr,
        right: *Expr,
    },
    assign: struct {
        op: AssignOp,
        left: *Expr,
        right: *Expr,
    },
    ternary: struct {
        cond: *Expr,
        then_expr: *Expr,
        else_expr: *Expr,
    },
    member: struct {
        object: *Expr,
        property: *Expr,
        computed: bool,
        optional: bool,
    },
    call: struct {
        callee: *Expr,
        args: []ArrayElem,
        optional: bool,
        is_new: bool,
    },
    func_expr: *Func,
    /// `#name`, as the key of a member or on the left of `in`.
    private_name: []const u8,
    new_target,
    tagged: struct {
        tag: *Expr,
        cooked: []?[]const u8,
        raw: [][]const u8,
        exprs: []*Expr,
    },
    yield_expr: struct {
        value: ?*Expr,
        is_delegate: bool,
    },
    await_expr: *Expr,
    elision,
    class_expr: *Class,
    sequence: []*Expr,
};

pub const Program = struct {
    arena: std.heap.ArenaAllocator,
    stmts: []*Stmt,
    is_strict: bool = false,
    var_names: []const []const u8 = &.{},
    /// Belongs to the caller of `parse`.
    source: []const u8,

    pub fn deinit(self: *Program) void {
        self.arena.deinit();
        self.* = undefined;
    }
};

pub fn parse(allocator: std.mem.Allocator, src: []const u8, limits: Limits) Error!Program {
    var arena = std.heap.ArenaAllocator.init(allocator);
    errdefer arena.deinit();
    const a = arena.allocator();

    var lex = try lexer.Lexer.init(a, src, limits.lexer);
    const tokens = try lex.tokenizeAll();

    var p = Parser{
        .alloc = a,
        .tokens = tokens,
        .limits = limits,
    };
    var ctx = FuncCtx{};
    p.ctx = &ctx;
    var scope = Scope{ .is_function = true };
    p.scope = &scope;
    const stmts = try p.parseProgram();
    return .{ .arena = arena, .stmts = stmts, .is_strict = p.strict, .var_names = scope.vars.keys(), .source = src };
}

/// What the function being parsed allows and turned out to use.
const FuncCtx = struct {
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
};

/// The names declared in a block or function body.
const Scope = struct {
    parent: ?*Scope = null,
    is_function: bool = false,
    /// Names of `let`, `const`, `class` and of functions in blocks.
    lexical: std.StringHashMapUnmanaged(enum { binding, function, catch_param }) = .empty,
    /// Names declared by `var` here or in an inner block, and by functions.
    vars: std.StringArrayHashMapUnmanaged(void) = .empty,
    params: std.StringHashMapUnmanaged(void) = .empty,
};

const PrivateName = struct { kind: enum { other, getter, setter, accessor_pair }, is_static: bool };

/// The private names a class body declares, and the ones it uses.
const PrivateScope = struct {
    parent: ?*PrivateScope,
    names: std.StringHashMapUnmanaged(PrivateName) = .empty,
    uses: std.StringArrayHashMapUnmanaged(void) = .empty,
};

const Parser = struct {
    alloc: std.mem.Allocator,
    tokens: []const lexer.Token,
    pos: usize = 0,
    limits: Limits,
    node_count: usize = 0,
    depth: usize = 0,
    in_async: bool = false,
    in_generator: bool = false,
    /// How many `await` and `yield` expressions this function has so far.
    suspend_count: usize = 0,
    strict: bool = false,
    /// `in` belongs to the enclosing `for` head.
    no_in: bool = false,
    ctx: *FuncCtx = undefined,
    scope: *Scope = undefined,
    private_scope: ?*PrivateScope = null,
    /// The expression most recently put in parentheses.
    last_paren: ?*const Expr = null,
    /// What came after a `...` and had a comma after it.
    rest_commas: std.AutoHashMapUnmanaged(*const Expr, void) = .empty,
    func_count: usize = 0,

    fn enter(self: *Parser) Error!void {
        if (self.depth >= self.limits.max_depth) return error.MaxDepthExceeded;
        self.depth += 1;
    }

    fn leave(self: *Parser) void {
        self.depth -= 1;
    }

    fn countNode(self: *Parser) Error!void {
        if (self.node_count >= self.limits.max_ast_nodes) return error.TooManyAstNodes;
        self.node_count += 1;
    }

    fn newExpr(self: *Parser, e: Expr) Error!*Expr {
        try self.countNode();
        const ptr = try self.alloc.create(Expr);
        ptr.* = e;
        return ptr;
    }

    fn newStmt(self: *Parser, s: Stmt) Error!*Stmt {
        try self.countNode();
        const ptr = try self.alloc.create(Stmt);
        ptr.* = s;
        return ptr;
    }

    fn newPattern(self: *Parser, pat: Pattern) Error!*Pattern {
        try self.countNode();
        const ptr = try self.alloc.create(Pattern);
        ptr.* = pat;
        return ptr;
    }

    fn peek(self: *const Parser) lexer.Token {
        return self.tokens[self.pos];
    }

    fn peekAt(self: *const Parser, offset: usize) lexer.Token {
        if (self.pos + offset >= self.tokens.len) return self.tokens[self.tokens.len - 1];
        return self.tokens[self.pos + offset];
    }

    fn advance(self: *Parser) lexer.Token {
        const t = self.tokens[self.pos];
        if (t.kind != .eof) self.pos += 1;
        return t;
    }

    fn match(self: *Parser, kind: lexer.TokenKind) bool {
        if (self.peek().kind == kind) {
            _ = self.advance();
            return true;
        }
        return false;
    }

    fn expect(self: *Parser, kind: lexer.TokenKind) Error!lexer.Token {
        if (self.peek().kind != kind) return error.InvalidSyntax;
        return self.advance();
    }

    fn consumeSemicolon(self: *Parser) Error!void {
        if (!self.match(.semicolon) and !self.canEndStmt()) return error.InvalidSyntax;
    }

    // ---- Names and scopes ----

    /// Whether `tok` can name a variable here.
    fn isBindingName(self: *Parser, tok: lexer.Token) bool {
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
        if (eql(u8, name, "await")) return !self.in_async and !self.staticBlockReservesAwait();
        if (eql(u8, name, "yield")) return !self.in_generator and !self.strict;
        if (!self.strict) return true;
        for ([_][]const u8{ "implements", "interface", "let", "package", "private", "protected", "public", "static" }) |word| {
            if (eql(u8, name, word)) return false;
        }
        return true;
    }

    fn inStaticBlock(self: *const Parser) bool {
        return self.ctx.no_arguments and !self.ctx.is_arrow and self.ctx.is_function;
    }

    /// Whether `await` is reserved by a static block, also one around arrow functions.
    fn staticBlockReservesAwait(self: *Parser) bool {
        const ctx = self.thisCtx();
        return ctx.no_arguments and ctx.is_function;
    }

    fn expectBindingName(self: *Parser) Error![]const u8 {
        const tok = self.peek();
        if (!self.isBindingName(tok)) return error.InvalidSyntax;
        if (self.strict and isRestricted(tok.lexeme)) return error.InvalidSyntax;
        return self.advance().lexeme;
    }

    /// Strict code cannot bind or assign these.
    fn isRestricted(name: []const u8) bool {
        return std.mem.eql(u8, name, "eval") or std.mem.eql(u8, name, "arguments");
    }

    fn atWord(self: *const Parser, word: []const u8) bool {
        const tok = self.peek();
        return tok.kind == .ident and !tok.escaped and std.mem.eql(u8, tok.lexeme, word);
    }

    fn noteReference(self: *Parser, name: []const u8) Error!void {
        if (!std.mem.eql(u8, name, "arguments")) return;
        var ctx = self.ctx;
        while (true) {
            if (ctx.no_arguments) return error.InvalidSyntax;
            ctx.uses_arguments = true;
            if (!ctx.is_arrow) return;
            ctx = ctx.parent orelse return;
        }
    }

    /// The function `this` belongs to: arrow functions share that of their parent.
    fn thisCtx(self: *Parser) *FuncCtx {
        var ctx = self.ctx;
        while (ctx.is_arrow) ctx = ctx.parent orelse break;
        return ctx;
    }

    fn declareLexical(self: *Parser, name: []const u8, is_function: bool) Error!void {
        const scope = self.scope;
        if (scope.vars.contains(name) or scope.params.contains(name)) return error.InvalidSyntax;
        const slot = try scope.lexical.getOrPut(self.alloc, name);
        if (slot.found_existing) {
            const both_functions = is_function and slot.value_ptr.* == .function;
            if (!both_functions or self.strict) return error.InvalidSyntax;
        }
        slot.value_ptr.* = if (is_function) .function else .binding;
    }

    fn declareVar(self: *Parser, name: []const u8) Error!void {
        var scope = self.scope;
        while (true) {
            if (scope.lexical.get(name)) |kind| if (kind != .catch_param) return error.InvalidSyntax;
            try scope.vars.put(self.alloc, name, {});
            if (scope.is_function) return;
            scope = scope.parent orelse return;
        }
    }

    fn declarePattern(self: *Parser, pat: *const Pattern, kind: VarKind) Error!void {
        switch (pat.*) {
            .ident => |name| if (kind == .var_kind) {
                try self.declareVar(name);
            } else {
                if (std.mem.eql(u8, name, "let")) return error.InvalidSyntax;
                try self.declareLexical(name, false);
            },
            .array => |a| for (a.elems) |elem| {
                if (elem.pattern) |p| try self.declarePattern(p, kind);
            },
            .object => |o| for (o.props) |prop| try self.declarePattern(prop.pattern, kind),
        }
    }

    fn declareParam(self: *Parser, scope: *Scope, pat: *const Pattern, unique: bool) Error!void {
        switch (pat.*) {
            .ident => |name| {
                if (self.strict and isRestricted(name)) return error.InvalidSyntax;
                const slot = try scope.params.getOrPut(self.alloc, name);
                if (slot.found_existing and unique) return error.InvalidSyntax;
            },
            .array => |a| for (a.elems) |elem| {
                if (elem.pattern) |p| try self.declareParam(scope, p, unique);
            },
            .object => |o| for (o.props) |prop| try self.declareParam(scope, prop.pattern, unique),
        }
    }

    /// Reject assignment to something that is not a target.
    fn checkTarget(self: *const Parser, expr: *const Expr) Error!void {
        switch (expr.*) {
            .ident => |name| if (self.strict and isRestricted(name)) return error.InvalidSyntax,
            .member => if (hasOptional(expr)) return error.InvalidSyntax,
            .array_lit => |elems| {
                if (self.last_paren == expr) return error.InvalidSyntax;
                for (elems, 0..) |el, i| {
                    if (el.is_spread and (i + 1 != elems.len or el.expr.* == .assign)) return error.InvalidSyntax;
                    if (el.is_spread and self.rest_commas.contains(el.expr)) return error.InvalidSyntax;
                    if (el.expr.* != .elision) try self.checkElement(el.expr);
                }
            },
            .object_lit => |props| {
                if (self.last_paren == expr) return error.InvalidSyntax;
                for (props, 0..) |prop, i| switch (prop) {
                    .key_val => |kv| try self.checkElement(kv.val),
                    .shorthand_default => |sd| if (self.strict and isRestricted(sd.name)) return error.InvalidSyntax,
                    .proto, .proto_again => |val| try self.checkElement(val),
                    .spread => |target| {
                        if (i + 1 != props.len or self.rest_commas.contains(target)) return error.InvalidSyntax;
                        if (target.* != .ident and target.* != .member) return error.InvalidSyntax;
                        try self.checkTarget(target);
                    },
                    .method => return error.InvalidSyntax,
                };
            },
            else => return error.InvalidSyntax,
        }
    }

    fn checkElement(self: *const Parser, expr: *const Expr) Error!void {
        if (expr.* == .assign) {
            if (expr.assign.op != .assign or self.last_paren == expr) return error.InvalidSyntax;
            return; // Checked when it was parsed.
        }
        try self.checkTarget(expr);
    }

    fn hasOptional(expr: *const Expr) bool {
        return switch (expr.*) {
            .member => |m| m.optional or hasOptional(m.object),
            .call => |c| !c.is_new and (c.optional or hasOptional(c.callee)),
            else => false,
        };
    }

    /// Whether `target`, after `...`, had a comma after it. A pattern ends there.
    fn noteRestComma(self: *Parser, target: *const Expr) Error!void {
        if (self.peek().kind == .comma) try self.rest_commas.put(self.alloc, target, {});
    }

    fn canEndStmt(self: *const Parser) bool {
        const t = self.peek();
        return t.kind == .semicolon or t.kind == .r_brace or t.kind == .eof or t.had_newline_before;
    }

    fn parseProgram(self: *Parser) Error![]*Stmt {
        var list: std.ArrayListUnmanaged(*Stmt) = .empty;
        try self.parseDirectives(true);
        while (self.peek().kind != .eof) {
            const st = try self.parseStmt();
            try list.append(self.alloc, st);
        }
        return try list.toOwnedSlice(self.alloc);
    }

    /// Look for `"use strict"` among the leading string statements.
    fn parseDirectives(self: *Parser, simple_params: bool) Error!void {
        var i: usize = 0;
        var octal = false;
        while (self.peekAt(i).kind == .string) {
            const tok = self.peekAt(i);
            const next = self.peekAt(i + 1);
            const ends = next.kind == .semicolon or next.kind == .r_brace or next.kind == .eof;
            if (!ends and !next.had_newline_before) break;
            octal = octal or tok.legacy_octal;
            // Escapes do not count, so compare the source text.
            if (std.mem.eql(u8, tok.raw, "use strict")) {
                if (!simple_params or octal) return error.InvalidSyntax;
                self.strict = true;
            }
            if (self.strict and octal) return error.InvalidSyntax;
            i += if (next.kind == .semicolon) 2 else 1;
        }
    }

    /// The body of a loop or condition, where nothing can be declared.
    fn parseBody(self: *Parser, allow_function: bool) Error!*Stmt {
        const body = try self.parseSubStmt(allow_function);
        var inner: *const Stmt = body;
        while (inner.* == .labeled) inner = inner.labeled.body;
        if (inner != body and inner.* == .func_decl) return error.InvalidSyntax;
        return body;
    }

    fn parseSubStmt(self: *Parser, allow_function: bool) Error!*Stmt {
        switch (self.peek().kind) {
            .kw_const, .kw_class => return error.InvalidSyntax,
            .kw_function => if (!allow_function or self.strict or self.peekAt(1).kind == .star) return error.InvalidSyntax,
            .kw_let => if (self.startsLetDecl()) {
                if (self.strict or self.peekAt(1).kind == .l_bracket or !self.peekAt(1).had_newline_before) return error.InvalidSyntax;
                // A variable of that name, and a line end in place of a semicolon.
                return try self.parseExprStmt();
            },
            .ident => if (self.atAsyncFunction()) return error.InvalidSyntax,
            else => {},
        }
        return try self.parseStmt();
    }

    fn atAsyncFunction(self: *const Parser) bool {
        return self.atWord("async") and self.peekAt(1).kind == .kw_function and !self.peekAt(1).had_newline_before;
    }

    /// `let` begins a declaration unless it is a variable of that name.
    fn startsLetDecl(self: *const Parser) bool {
        if (self.strict) return true;
        return switch (self.peekAt(1).kind) {
            .ident, .l_bracket, .l_brace, .kw_of, .kw_static, .kw_let, .escaped_keyword => true,
            else => false,
        };
    }

    fn parseStmt(self: *Parser) Error!*Stmt {
        try self.enter();
        defer self.leave();

        if (self.peekAt(1).kind == .colon and self.isBindingName(self.peek())) {
            const label = self.advance().lexeme;
            _ = self.advance(); // :
            const body = try self.parseSubStmt(true);
            return try self.newStmt(.{ .labeled = .{ .label = label, .body = body } });
        }
        return switch (self.peek().kind) {
            .semicolon => blk: {
                _ = self.advance();
                break :blk try self.newStmt(.empty);
            },
            .l_brace => try self.parseBlockStmt(),
            .kw_let => if (self.startsLetDecl())
                try self.parseVarDeclStmt(.let_kind)
            else
                try self.parseExprStmt(),
            .kw_const => try self.parseVarDeclStmt(.const_kind),
            .kw_var => try self.parseVarDeclStmt(.var_kind),
            .kw_if => try self.parseIfStmt(),
            .kw_while => try self.parseWhileStmt(),
            .kw_do => try self.parseDoWhileStmt(),
            .kw_for => try self.parseForStmt(),
            .kw_switch => try self.parseSwitchStmt(),
            .kw_break => blk: {
                _ = self.advance();
                const label = self.parseJumpLabel();
                try self.consumeSemicolon();
                break :blk try self.newStmt(.{ .break_stmt = label });
            },
            .kw_continue => blk: {
                _ = self.advance();
                const label = self.parseJumpLabel();
                try self.consumeSemicolon();
                break :blk try self.newStmt(.{ .continue_stmt = label });
            },
            .kw_return => blk: {
                if (!self.ctx.is_function or self.inStaticBlock()) return error.InvalidSyntax;
                _ = self.advance();
                var val: ?*Expr = null;
                if (!self.canEndStmt()) {
                    val = try self.parseExpr();
                }
                try self.consumeSemicolon();
                break :blk try self.newStmt(.{ .return_stmt = val });
            },
            .kw_throw => blk: {
                _ = self.advance();
                if (self.peek().had_newline_before) return error.InvalidSyntax;
                const val = try self.parseExpr();
                try self.consumeSemicolon();
                break :blk try self.newStmt(.{ .throw_stmt = val });
            },
            .kw_try => try self.parseTryStmt(),
            .kw_function => try self.parseFuncDecl(false),
            .kw_class => try self.parseClassDecl(),
            else => if (self.atWord("debugger")) blk: {
                _ = self.advance();
                try self.consumeSemicolon();
                break :blk try self.newStmt(.empty);
            } else if (self.atAsyncFunction()) blk: {
                _ = self.advance();
                break :blk try self.parseFuncDecl(true);
            } else try self.parseExprStmt(),
        };
    }

    fn parseExprStmt(self: *Parser) Error!*Stmt {
        const e = try self.parseExpr();
        try self.consumeSemicolon();
        return try self.newStmt(.{ .expr_stmt = e });
    }

    fn parseJumpLabel(self: *Parser) ?[]const u8 {
        if (self.canEndStmt() or !self.isBindingName(self.peek())) return null;
        return self.advance().lexeme;
    }

    /// A block with names of its own. `catch_param` is bound outside it.
    fn parseBlockStmts(self: *Parser) Error![]*Stmt {
        return try self.parseCatchBlock(null);
    }

    fn parseCatchBlock(self: *Parser, catch_param: ?*const Pattern) Error![]*Stmt {
        var scope = Scope{ .parent = self.scope };
        self.scope = &scope;
        defer self.scope = scope.parent.?;
        if (catch_param) |pat| {
            try self.declarePattern(pat, .let_kind);
            // `var` may repeat a plain parameter, `let` may not.
            if (pat.* == .ident) scope.lexical.getPtr(pat.ident).?.* = .catch_param;
        }
        return try self.parseBraced();
    }

    fn parseBraced(self: *Parser) Error![]*Stmt {
        const saved_in = self.no_in;
        self.no_in = false;
        defer self.no_in = saved_in;
        _ = try self.expect(.l_brace);
        var list: std.ArrayListUnmanaged(*Stmt) = .empty;
        while (self.peek().kind != .r_brace and self.peek().kind != .eof) {
            try list.append(self.alloc, try self.parseStmt());
        }
        _ = try self.expect(.r_brace);
        return try list.toOwnedSlice(self.alloc);
    }

    fn parseBlockStmt(self: *Parser) Error!*Stmt {
        const stmts = try self.parseBlockStmts();
        return try self.newStmt(.{ .block = stmts });
    }

    fn parsePattern(self: *Parser) Error!*Pattern {
        try self.enter();
        defer self.leave();

        switch (self.peek().kind) {
            .l_bracket => {
                _ = self.advance();
                var elems: std.ArrayListUnmanaged(ArrayPatternElem) = .empty;
                while (self.peek().kind != .r_bracket and self.peek().kind != .eof) {
                    if (self.match(.comma)) {
                        try elems.append(self.alloc, .{ .pattern = null });
                        continue;
                    }
                    const is_rest = self.match(.ellipsis);
                    const pat = try self.parsePattern();
                    var def: ?*Expr = null;
                    if (!is_rest and self.match(.eq)) {
                        def = try self.parseAssignExpr();
                    }
                    try elems.append(self.alloc, .{ .pattern = pat, .default_val = def, .is_rest = is_rest });
                    if (is_rest or !self.match(.comma)) break;
                }
                _ = try self.expect(.r_bracket);
                return try self.newPattern(.{ .array = .{ .elems = try elems.toOwnedSlice(self.alloc) } });
            },
            .l_brace => {
                _ = self.advance();
                var props: std.ArrayListUnmanaged(ObjectPatternProp) = .empty;
                while (self.peek().kind != .r_brace and self.peek().kind != .eof) {
                    if (self.match(.ellipsis)) {
                        const rest_pat = try self.parsePattern();
                        try props.append(self.alloc, .{ .key = "", .pattern = rest_pat, .is_rest = true });
                        break;
                    }
                    if (self.match(.l_bracket)) {
                        const key_e = try self.parseAssignExpr();
                        _ = try self.expect(.r_bracket);
                        _ = try self.expect(.colon);
                        const pat = try self.parsePattern();
                        var def: ?*Expr = null;
                        if (self.match(.eq)) {
                            def = try self.parseAssignExpr();
                        }
                        try props.append(self.alloc, .{ .key = "", .key_expr = key_e, .pattern = pat, .default_val = def });
                        if (!self.match(.comma)) break;
                        continue;
                    }
                    const next = self.peekAt(1).kind;
                    if (next != .colon) {
                        // Shorthand: the key is also the variable.
                        const saved = self.pos;
                        _ = try self.expectBindingName();
                        self.pos = saved;
                    }
                    const key_tok = try self.parsePropName();
                    const pat = if (self.match(.colon))
                        try self.parsePattern()
                    else
                        try self.newPattern(.{ .ident = key_tok });
                    var def: ?*Expr = null;
                    if (self.match(.eq)) {
                        def = try self.parseAssignExpr();
                    }
                    try props.append(self.alloc, .{ .key = key_tok, .pattern = pat, .default_val = def });
                    if (!self.match(.comma)) break;
                }
                _ = try self.expect(.r_brace);
                return try self.newPattern(.{ .object = .{ .props = try props.toOwnedSlice(self.alloc) } });
            },
            else => return try self.newPattern(.{ .ident = try self.expectBindingName() }),
        }
    }

    fn parseVarDeclStmt(self: *Parser, kind: VarKind) Error!*Stmt {
        _ = self.advance(); // let/const/var
        const stmt = try self.parseVarDecls(kind, try self.parsePattern());
        try self.consumeSemicolon();
        return stmt;
    }

    /// The declarations after `first`, the pattern of the first one, and its value.
    fn parseVarDecls(self: *Parser, kind: VarKind, first: *Pattern) Error!*Stmt {
        var decls: std.ArrayListUnmanaged(VarDecl) = .empty;
        var next: ?*Pattern = first;
        while (true) {
            const pat = next orelse try self.parsePattern();
            next = null;
            var init_expr: ?*Expr = null;
            if (self.match(.eq)) {
                init_expr = try self.parseAssignExpr();
            } else if (kind == .const_kind or pat.* != .ident) {
                return error.InvalidSyntax;
            }
            try self.declarePattern(pat, kind);
            try decls.append(self.alloc, .{ .pattern = pat, .init = init_expr });
            if (!self.match(.comma)) break;
        }
        return try self.newStmt(.{
            .var_decl = .{ .kind = kind, .decls = try decls.toOwnedSlice(self.alloc) },
        });
    }

    fn parseIfStmt(self: *Parser) Error!*Stmt {
        _ = self.advance(); // if
        _ = try self.expect(.l_paren);
        const cond = try self.parseExpr();
        _ = try self.expect(.r_paren);
        const then_b = try self.parseBody(true);
        var else_b: ?*Stmt = null;
        if (self.match(.kw_else)) {
            else_b = try self.parseBody(true);
        }
        return try self.newStmt(.{
            .if_stmt = .{ .cond = cond, .then_branch = then_b, .else_branch = else_b },
        });
    }

    fn parseWhileStmt(self: *Parser) Error!*Stmt {
        _ = self.advance(); // while
        _ = try self.expect(.l_paren);
        const cond = try self.parseExpr();
        _ = try self.expect(.r_paren);
        const body = try self.parseBody(false);
        return try self.newStmt(.{ .while_stmt = .{ .cond = cond, .body = body } });
    }

    fn parseDoWhileStmt(self: *Parser) Error!*Stmt {
        _ = self.advance(); // do
        const body = try self.parseBody(false);
        _ = try self.expect(.kw_while);
        _ = try self.expect(.l_paren);
        const cond = try self.parseExpr();
        _ = try self.expect(.r_paren);
        _ = self.match(.semicolon);
        return try self.newStmt(.{ .do_while_stmt = .{ .body = body, .cond = cond } });
    }

    fn parseForStmt(self: *Parser) Error!*Stmt {
        _ = self.advance(); // for
        var is_await = false;
        if (self.in_async and self.peek().kind == .ident and std.mem.eql(u8, self.peek().lexeme, "await")) {
            _ = self.advance();
            is_await = true;
        }
        _ = try self.expect(.l_paren);

        // The head has names of its own, seen by the whole statement.
        var scope = Scope{ .parent = self.scope };
        self.scope = &scope;
        defer self.scope = scope.parent.?;
        const funcs_before = self.func_count;

        const decl_kind: ?VarKind = switch (self.peek().kind) {
            .kw_let => if (self.startsLetDecl() and !(self.peekAt(1).kind == .kw_of and self.peekAt(2).kind != .kw_of and self.peekAt(2).kind != .eq and self.peekAt(2).kind != .semicolon and self.peekAt(2).kind != .kw_in)) .let_kind else null,
            .kw_const => .const_kind,
            .kw_var => .var_kind,
            else => null,
        };
        var init_stmt: ?*Stmt = null;
        if (decl_kind) |kind| {
            _ = self.advance();
            const pat = try self.parsePattern();
            if (self.peek().kind == .kw_of or (!is_await and self.peek().kind == .kw_in)) {
                try self.declarePattern(pat, kind);
                return try self.parseForEach(.{ .kind = kind, .pattern = pat, .iter = undefined, .body = undefined, .is_in = false, .is_await = is_await });
            }
            if (is_await) return error.InvalidSyntax;
            self.no_in = true;
            defer self.no_in = false;
            init_stmt = try self.parseVarDecls(kind, pat);
        } else if (self.peek().kind != .semicolon) {
            const starts_async_of = self.atWord("async") and self.peekAt(1).kind == .kw_of;
            const starts_let = self.peek().kind == .kw_let;
            const e = blk: {
                self.no_in = true;
                defer self.no_in = false;
                break :blk try self.parseExpr();
            };
            if (self.peek().kind == .kw_of or (!is_await and self.peek().kind == .kw_in)) {
                if (self.peek().kind == .kw_of and (starts_let or (starts_async_of and !is_await))) return error.InvalidSyntax;
                try self.checkTarget(e);
                return try self.parseForEach(.{ .kind = null, .pattern = undefined, .target = e, .iter = undefined, .body = undefined, .is_in = false, .is_await = is_await });
            }
            init_stmt = try self.newStmt(.{ .expr_stmt = e });
        }
        if (is_await) return error.InvalidSyntax;
        _ = try self.expect(.semicolon);

        var cond: ?*Expr = null;
        if (self.peek().kind != .semicolon) {
            cond = try self.parseExpr();
        }
        _ = try self.expect(.semicolon);

        var update: ?*Expr = null;
        if (self.peek().kind != .r_paren) {
            update = try self.parseExpr();
        }
        _ = try self.expect(.r_paren);
        const body = try self.parseBody(false);
        return try self.newStmt(.{
            .for_stmt = .{ .init = init_stmt, .cond = cond, .update = update, .body = body, .has_closures = self.func_count != funcs_before },
        });
    }

    /// The rest of a `for` statement over `of` or `in`.
    fn parseForEach(self: *Parser, head: @FieldType(Stmt, "for_of_stmt")) Error!*Stmt {
        var loop = head;
        loop.is_in = self.advance().kind == .kw_in;
        loop.iter = if (loop.is_in) try self.parseExpr() else try self.parseAssignExpr();
        _ = try self.expect(.r_paren);
        loop.body = try self.parseBody(false);
        return try self.newStmt(.{ .for_of_stmt = loop });
    }

    fn parseSwitchStmt(self: *Parser) Error!*Stmt {
        _ = self.advance(); // switch
        _ = try self.expect(.l_paren);
        const disc = try self.parseExpr();
        _ = try self.expect(.r_paren);
        _ = try self.expect(.l_brace);
        var scope = Scope{ .parent = self.scope };
        self.scope = &scope;
        defer self.scope = scope.parent.?;
        var has_default = false;
        var cases: std.ArrayListUnmanaged(SwitchCase) = .empty;
        while (self.peek().kind != .r_brace and self.peek().kind != .eof) {
            var test_expr: ?*Expr = null;
            if (self.match(.kw_case)) {
                test_expr = try self.parseExpr();
                _ = try self.expect(.colon);
            } else if (self.match(.kw_default)) {
                if (has_default) return error.InvalidSyntax;
                has_default = true;
                _ = try self.expect(.colon);
            } else {
                return error.InvalidSyntax;
            }
            var body: std.ArrayListUnmanaged(*Stmt) = .empty;
            while (self.peek().kind != .kw_case and
                self.peek().kind != .kw_default and
                self.peek().kind != .r_brace and
                self.peek().kind != .eof)
            {
                try body.append(self.alloc, try self.parseStmt());
            }
            try cases.append(self.alloc, .{
                .test_expr = test_expr,
                .body = try body.toOwnedSlice(self.alloc),
            });
        }
        _ = try self.expect(.r_brace);
        return try self.newStmt(.{
            .switch_stmt = .{ .discriminant = disc, .cases = try cases.toOwnedSlice(self.alloc) },
        });
    }

    fn parseTryStmt(self: *Parser) Error!*Stmt {
        _ = self.advance(); // try
        const try_block = try self.parseBlockStmts();
        var catch_param: ?*Pattern = null;
        var catch_block: ?[]*Stmt = null;
        var finally_block: ?[]*Stmt = null;

        if (self.match(.kw_catch)) {
            if (self.match(.l_paren)) {
                catch_param = try self.parsePattern();
                _ = try self.expect(.r_paren);
            }
            catch_block = try self.parseCatchBlock(catch_param);
        }
        if (self.match(.kw_finally)) {
            finally_block = try self.parseBlockStmts();
        }
        if (catch_block == null and finally_block == null) return error.InvalidSyntax;
        return try self.newStmt(.{
            .try_stmt = .{
                .block = try_block,
                .catch_param = catch_param,
                .catch_block = catch_block,
                .finally_block = finally_block,
            },
        });
    }

    fn parseParamList(self: *Parser) Error![]Param {
        const at = self.pos;
        const params = try self.parseParams();
        // Parameters cannot wait or yield.
        if (!self.in_async and !self.in_generator) return params;
        for (self.tokens[at..self.pos]) |tok| {
            if (tok.kind != .ident) continue;
            if (self.in_async and std.mem.eql(u8, tok.lexeme, "await")) return error.InvalidSyntax;
            if (self.in_generator and std.mem.eql(u8, tok.lexeme, "yield")) return error.InvalidSyntax;
        }
        return params;
    }

    fn parseParams(self: *Parser) Error![]Param {
        _ = try self.expect(.l_paren);
        var params: std.ArrayListUnmanaged(Param) = .empty;
        while (self.peek().kind != .r_paren and self.peek().kind != .eof) {
            const is_rest = self.match(.ellipsis);
            const pat = try self.parsePattern();
            var def: ?*Expr = null;
            if (!is_rest and self.match(.eq)) {
                def = try self.parseAssignExpr();
            }
            try params.append(self.alloc, .{ .pattern = pat, .default_val = def, .is_rest = is_rest });
            if (is_rest or !self.match(.comma)) break;
        }
        _ = try self.expect(.r_paren);
        return try params.toOwnedSlice(self.alloc);
    }

    /// Parse the parameters and body of `func`, whose name and form are set.
    fn parseFuncRest(self: *Parser, func: Func, ctx_in: FuncCtx) Error!*Func {
        return try self.parseFuncFrom(func, ctx_in, null);
    }

    fn isSimple(params: []const Param) bool {
        for (params) |p| if (p.is_rest or p.default_val != null or p.pattern.* != .ident) return false;
        return true;
    }

    /// `single_param` is the name before `=>` of an arrow function without parentheses.
    fn parseFuncFrom(self: *Parser, func: Func, ctx_in: FuncCtx, single_param: ?[]const u8) Error!*Func {
        self.func_count += 1;
        var ctx = ctx_in;
        ctx.parent = self.ctx;
        ctx.is_function = true;
        ctx.is_arrow = func.is_arrow;
        if (!func.is_arrow) ctx.new_target = true;
        var scope = Scope{ .parent = self.scope, .is_function = true };
        const saved = .{ self.in_async, self.in_generator, self.strict, self.no_in };
        const outer_suspends = self.suspend_count;
        // The parameters of an arrow function reserve what the code around it does.
        self.in_async = func.is_async or (func.is_arrow and saved[0]);
        self.in_generator = func.is_generator or (func.is_arrow and saved[1]);
        self.ctx = &ctx;
        self.scope = &scope;
        defer {
            self.in_async, self.in_generator, self.strict, self.no_in = saved;
            self.suspend_count = outer_suspends;
            self.ctx = ctx.parent.?;
            self.scope = scope.parent.?;
        }

        var out = func;
        if (single_param) |name| {
            out.params = try self.alloc.alloc(Param, 1);
            out.params[0] = .{ .pattern = try self.newPattern(.{ .ident = name }) };
        } else {
            self.no_in = false;
            out.params = try self.parseParamList();
        }
        if (self.suspend_count != outer_suspends) return error.InvalidSyntax;
        self.in_async = func.is_async;
        self.in_generator = func.is_generator;
        const simple = isSimple(out.params);
        if (func.is_arrow) {
            const arrow = try self.expect(.arrow);
            if (arrow.had_newline_before) return error.InvalidSyntax;
        }
        const body_start = self.pos;
        if (self.peek().kind == .l_brace) {
            _ = self.advance();
            try self.parseDirectives(simple);
            self.pos = body_start;
        }
        // The body can turn out to be strict, which also concerns the parameters.
        if (self.strict and func.name.len > 0 and !func.is_method and !func.is_class and isRestricted(func.name)) return error.InvalidSyntax;
        for (out.params) |p| try self.declareParam(&scope, p.pattern, self.strict or func.is_arrow or func.is_method or !simple);
        if (self.peek().kind == .l_brace) {
            // `var` can repeat a parameter; the other declarations cannot.
            out.body = try self.parseBraced();
        } else if (func.is_arrow) {
            self.no_in = saved[3];
            const expr = try self.parseAssignExpr();
            out.body = try self.alloc.alloc(*Stmt, 1);
            out.body[0] = try self.newStmt(.{ .return_stmt = expr });
        } else return error.InvalidSyntax;

        out.source_end = self.tokens[self.pos - 1].end;
        out.is_strict = self.strict;
        out.uses_arguments = ctx.uses_arguments;
        out.uses_new_target = ctx.uses_new_target;
        out.uses_this = ctx.uses_this;
        out.var_names = scope.vars.keys();
        const ptr = try self.alloc.create(Func);
        ptr.* = out;
        return ptr;
    }

    /// The start of the token `back` places ago.
    fn startBefore(self: *const Parser, back: usize) u32 {
        return self.tokens[self.pos - back].start;
    }

    fn parseFuncDecl(self: *Parser, is_async: bool) Error!*Stmt {
        const start = self.startBefore(@intFromBool(is_async));
        _ = self.advance(); // function
        const is_generator = self.match(.star);
        const name = try self.expectBindingName();
        if (self.scope.is_function) try self.declareVar(name) else try self.declareLexical(name, true);
        const func = try self.parseFuncRest(.{ .name = name, .is_async = is_async, .is_generator = is_generator, .source_start = start }, .{});
        return try self.newStmt(.{ .func_decl = func });
    }

    fn parseFuncExpr(self: *Parser, is_async: bool) Error!*Expr {
        const start = self.startBefore(@intFromBool(is_async));
        _ = try self.expect(.kw_function);
        const is_generator = self.match(.star);
        var name: []const u8 = "";
        if (self.peek().kind != .l_paren) {
            // The name belongs to the function itself.
            const saved = .{ self.in_async, self.in_generator };
            defer self.in_async, self.in_generator = saved;
            self.in_async = is_async;
            self.in_generator = is_generator;
            name = try self.expectBindingName();
        }
        const func = try self.parseFuncRest(.{ .name = name, .is_async = is_async, .is_generator = is_generator, .source_start = start }, .{});
        return try self.newExpr(.{ .func_expr = func });
    }

    fn parseArrow(self: *Parser, is_async: bool, single_param: ?[]const u8) Error!*Expr {
        const outer = self.ctx;
        const start = self.startBefore(@as(usize, @intFromBool(is_async)) + @intFromBool(single_param != null));
        const func = try self.parseFuncFrom(.{ .is_arrow = true, .is_async = is_async, .source_start = start }, .{
            .super_property = outer.super_property,
            .super_call = outer.super_call,
            .new_target = outer.new_target,
        }, single_param);
        return try self.newExpr(.{ .func_expr = func });
    }

    /// What comes before the parameters or value of a member of a class or object.
    const MemberHead = struct {
        key: PropKey,
        is_async: bool = false,
        is_generator: bool = false,
        kind: enum { plain, getter, setter } = .plain,
        source_start: u32,
    };

    fn parseMemberHead(self: *Parser) Error!MemberHead {
        var head = MemberHead{ .key = undefined, .source_start = self.startBefore(0) };
        if (self.peek().kind == .ident) {
            const next = self.peekAt(1);
            const is_key = switch (next.kind) {
                .l_paren, .comma, .r_brace, .colon, .eq, .semicolon, .eof => true,
                else => false,
            };
            if (!is_key) {
                if (self.atWord("async") and !next.had_newline_before) {
                    _ = self.advance();
                    head.is_async = true;
                } else if ((self.atWord("get") or self.atWord("set")) and next.kind != .star) {
                    head.kind = if (self.atWord("get")) .getter else .setter;
                    _ = self.advance();
                }
            }
        }
        if (head.kind == .plain) head.is_generator = self.match(.star);
        head.key = try self.parsePropKey();
        return head;
    }

    fn parsePropKey(self: *Parser) Error!PropKey {
        if (self.match(.l_bracket)) {
            const saved_in = self.no_in;
            self.no_in = false;
            defer self.no_in = saved_in;
            const key = try self.parseAssignExpr();
            _ = try self.expect(.r_bracket);
            return .{ .computed = key };
        }
        if (self.peek().kind == .private_name) return .{ .private = self.advance().lexeme };
        return .{ .name = try self.parsePropName() };
    }

    fn parseMethod(self: *Parser, head: MemberHead, ctx: FuncCtx) Error!*Func {
        var method_ctx = ctx;
        method_ctx.super_property = true;
        const func = try self.parseFuncRest(.{
            .name = switch (head.key) {
                .name => |name| name,
                .private => |name| try std.mem.concat(self.alloc, u8, &.{ "#", name }),
                .computed => "",
            },
            .is_method = true,
            .is_async = head.is_async,
            .is_generator = head.is_generator,
            .source_start = head.source_start,
        }, method_ctx);
        switch (head.kind) {
            .plain => {},
            .getter => if (func.params.len != 0) return error.InvalidSyntax,
            .setter => if (func.params.len != 1 or func.params[0].is_rest) return error.InvalidSyntax,
        }
        return func;
    }

    fn parseClassBody(self: *Parser, class: *Class) Error!void {
        var privates = PrivateScope{ .parent = self.private_scope };
        self.private_scope = &privates;
        defer self.private_scope = privates.parent;
        _ = try self.expect(.l_brace);
        var elems: std.ArrayListUnmanaged(ClassElem) = .empty;
        var has_ctor = false;
        while (self.peek().kind != .r_brace and self.peek().kind != .eof) {
            if (self.match(.semicolon)) continue;
            const elem = try self.parseClassElem(class, &privates);
            if (elem.kind == .constructor) {
                if (has_ctor) return error.InvalidSyntax;
                has_ctor = true;
            }
            try elems.append(self.alloc, elem);
        }
        _ = try self.expect(.r_brace);
        for (privates.uses.keys()) |name| {
            if (privates.names.contains(name)) continue;
            const outer = privates.parent orelse return error.InvalidSyntax;
            try outer.uses.put(self.alloc, name, {});
        }
        class.elems = try elems.toOwnedSlice(self.alloc);
    }

    fn parseClassElem(self: *Parser, class: *Class, privates: *PrivateScope) Error!ClassElem {
        const eql = std.mem.eql;
        var is_static = false;
        if (self.peek().kind == .kw_static) switch (self.peekAt(1).kind) {
            .l_paren, .eq, .semicolon, .r_brace => {},
            else => {
                _ = self.advance();
                is_static = true;
            },
        };
        if (is_static and self.peek().kind == .l_brace) {
            return .{ .kind = .static_block, .is_static = true, .func = try self.parseStaticBlock() };
        }
        const head = try self.parseMemberHead();
        const name: []const u8 = if (head.key == .name) head.key.name else "";
        if (head.key == .private) {
            const kind: @FieldType(PrivateName, "kind") = switch (head.kind) {
                .plain => .other,
                .getter => .getter,
                .setter => .setter,
            };
            if (eql(u8, head.key.private, "constructor")) return error.InvalidSyntax;
            const slot = try privates.names.getOrPut(self.alloc, head.key.private);
            if (slot.found_existing) {
                // Only a getter and a setter can share a name.
                const other: @TypeOf(kind) = switch (kind) {
                    .getter => .setter,
                    .setter => .getter,
                    else => return error.InvalidSyntax,
                };
                if (slot.value_ptr.kind != other or slot.value_ptr.is_static != is_static) return error.InvalidSyntax;
                slot.value_ptr.kind = .accessor_pair;
            } else {
                slot.value_ptr.* = .{ .kind = kind, .is_static = is_static };
            }
        }
        if (self.peek().kind == .l_paren) {
            const is_ctor = !is_static and eql(u8, name, "constructor");
            if (is_ctor and (head.is_async or head.is_generator or head.kind != .plain)) return error.InvalidSyntax;
            if (is_static and eql(u8, name, "prototype")) return error.InvalidSyntax;
            const func = try self.parseMethod(head, .{ .super_call = is_ctor and class.super_expr != null });
            if (is_ctor) {
                func.is_method = false;
                func.is_class = true;
                func.is_derived = class.super_expr != null;
                func.name = class.name orelse "";
            }
            return .{
                .kind = if (is_ctor) .constructor else switch (head.kind) {
                    .plain => .method,
                    .getter => .getter,
                    .setter => .setter,
                },
                .key = head.key,
                .is_static = is_static,
                .func = func,
            };
        }
        if (head.is_async or head.is_generator or head.kind != .plain) return error.InvalidSyntax;
        if (eql(u8, name, "constructor") or (is_static and eql(u8, name, "prototype"))) return error.InvalidSyntax;
        var elem = ClassElem{ .kind = .field, .key = head.key, .is_static = is_static };
        if (self.match(.eq)) {
            var ctx = FuncCtx{ .parent = self.ctx, .super_property = true, .new_target = true, .no_arguments = true };
            const saved = .{ self.in_async, self.in_generator, self.no_in };
            self.ctx = &ctx;
            self.in_async = false;
            self.in_generator = false;
            self.no_in = false;
            defer {
                self.ctx = ctx.parent.?;
                self.in_async, self.in_generator, self.no_in = saved;
            }
            elem.init = try self.parseAssignExpr();
            if (ctx.uses_new_target) class.uses_new_target = true;
        }
        try self.consumeSemicolon();
        return elem;
    }

    fn parseStaticBlock(self: *Parser) Error!*Func {
        self.func_count += 1;
        var ctx = FuncCtx{ .parent = self.ctx, .is_function = true, .super_property = true, .new_target = true, .no_arguments = true };
        var scope = Scope{ .parent = self.scope, .is_function = true };
        const saved = .{ self.in_async, self.in_generator };
        self.ctx = &ctx;
        self.scope = &scope;
        self.in_async = false;
        self.in_generator = false;
        defer {
            self.ctx = ctx.parent.?;
            self.scope = scope.parent.?;
            self.in_async, self.in_generator = saved;
        }
        const func = try self.alloc.create(Func);
        func.* = .{ .is_method = true, .is_strict = true, .body = try self.parseBraced() };
        func.uses_new_target = ctx.uses_new_target;
        func.var_names = scope.vars.keys();
        return func;
    }

    /// A class from after the keyword.
    fn parseClass(self: *Parser, needs_name: bool) Error!*Class {
        const outer_strict = self.strict;
        self.strict = true;
        defer self.strict = outer_strict;
        const class = try self.alloc.create(Class);
        class.* = .{ .name = null, .super_expr = null, .elems = &.{}, .source_start = self.startBefore(1) };
        if (needs_name or (self.peek().kind != .l_brace and self.peek().kind != .kw_extends)) {
            class.name = try self.expectBindingName();
        }
        if (self.match(.kw_extends)) class.super_expr = try self.parseLeftHandSideExpr();
        try self.parseClassBody(class);
        class.source_end = self.tokens[self.pos - 1].end;
        return class;
    }

    fn parseClassDecl(self: *Parser) Error!*Stmt {
        _ = self.advance(); // class
        const class = try self.parseClass(true);
        try self.declareLexical(class.name.?, false);
        return try self.newStmt(.{ .class_decl = class });
    }

    /// The name of a property that is written out.
    fn parsePropName(self: *Parser) Error![]const u8 {
        const tok = self.peek();
        switch (tok.kind) {
            .string => {},
            .number => {
                _ = self.advance();
                return try value.formatNumberAlloc(self.alloc, tok.number_val);
            },
            .bigint => {
                _ = self.advance();
                const max_limbs = bigint.default_max_limbs;
                const parsed = bigint.parseLiteral(self.alloc, self.alloc, tok.lexeme, max_limbs) catch return error.InvalidSyntax;
                return bigint.toString(self.alloc, self.alloc, parsed, 10) catch return error.InvalidSyntax;
            },
            else => return try self.parseIdentName(),
        }
        if (self.strict and tok.legacy_octal) return error.InvalidSyntax;
        return self.advance().lexeme;
    }

    /// Any word, also a reserved one, as after a dot.
    fn parseIdentName(self: *Parser) Error![]const u8 {
        const kind = @backingInt(self.peek().kind);
        const is_keyword = kind >= @backingInt(lexer.TokenKind.kw_let) and kind <= @backingInt(lexer.TokenKind.kw_static);
        if (!is_keyword and self.peek().kind != .ident and self.peek().kind != .escaped_keyword) return error.InvalidSyntax;
        return self.advance().lexeme;
    }

    /// The key of `object.key`.
    fn parseMemberKey(self: *Parser) Error!*Expr {
        if (self.peek().kind == .private_name) return try self.parsePrivateName();
        return try self.newExpr(.{ .string = try self.parseIdentName() });
    }

    fn parsePrivateName(self: *Parser) Error!*Expr {
        const name = self.advance().lexeme;
        const scope = self.private_scope orelse return error.InvalidSyntax;
        try scope.uses.put(self.alloc, name, {});
        return try self.newExpr(.{ .private_name = name });
    }

    // ---- Expressions ----

    fn parseExpr(self: *Parser) Error!*Expr {
        const first = try self.parseAssignExpr();
        if (self.peek().kind != .comma) return first;
        var seq: std.ArrayListUnmanaged(*Expr) = .empty;
        try seq.append(self.alloc, first);
        while (self.match(.comma)) {
            try seq.append(self.alloc, try self.parseAssignExpr());
        }
        return try self.newExpr(.{ .sequence = try seq.toOwnedSlice(self.alloc) });
    }

    fn assignOpFromToken(kind: lexer.TokenKind) ?AssignOp {
        return switch (kind) {
            .eq => .assign,
            .plus_eq => .add_assign,
            .minus_eq => .sub_assign,
            .star_eq => .mul_assign,
            .slash_eq => .div_assign,
            .percent_eq => .mod_assign,
            .star_star_eq => .pow_assign,
            .amp_eq => .bit_and_assign,
            .pipe_eq => .bit_or_assign,
            .caret_eq => .bit_xor_assign,
            .lt_lt_eq => .shl_assign,
            .gt_gt_eq => .shr_assign,
            .gt_gt_gt_eq => .ushr_assign,
            .amp_amp_eq => .and_assign,
            .pipe_pipe_eq => .or_assign,
            .question_question_eq => .nullish_assign,
            else => null,
        };
    }

    fn parseAssignExpr(self: *Parser) Error!*Expr {
        try self.enter();
        defer self.leave();

        // Async arrow functions: `async x => ...` or `async (...) => ...`
        if (self.atWord("async") and !self.peekAt(1).had_newline_before) {
            if (self.peekAt(2).kind == .arrow and self.isBindingName(self.peekAt(1))) {
                _ = self.advance(); // async
                if (self.atWord("await")) return error.InvalidSyntax;
                return try self.parseArrow(true, try self.expectBindingName());
            }
            if (self.peekAt(1).kind == .l_paren and self.isArrowAt(self.pos + 1)) {
                _ = self.advance(); // async
                return try self.parseArrow(true, null);
            }
        }

        // Check `yield` / `yield*` expression inside generator functions.
        if (self.in_generator and self.peek().kind == .ident and std.mem.eql(u8, self.peek().lexeme, "yield")) {
            _ = self.advance(); // yield
            self.suspend_count += 1;
            if (!self.peek().had_newline_before and self.match(.star)) {
                const delegate_e = try self.parseAssignExpr();
                return try self.newExpr(.{ .yield_expr = .{ .value = delegate_e, .is_delegate = true } });
            }
            const nk = self.peek().kind;
            const no_arg = self.peek().had_newline_before or
                nk == .eof or nk == .semicolon or nk == .r_brace or nk == .r_paren or
                nk == .r_bracket or nk == .comma or nk == .colon or nk == .kw_in or nk == .kw_of or
                nk == .template_middle or nk == .template_tail;
            const val_e: ?*Expr = if (no_arg) null else try self.parseAssignExpr();
            return try self.newExpr(.{ .yield_expr = .{ .value = val_e, .is_delegate = false } });
        }

        if (self.peekAt(1).kind == .arrow and self.isBindingName(self.peek())) {
            return try self.parseArrow(false, try self.expectBindingName());
        }
        if (self.peek().kind == .l_paren and self.isArrowAt(self.pos)) return try self.parseArrow(false, null);

        const left = try self.parseTernary();
        if (assignOpFromToken(self.peek().kind)) |aop| {
            if (aop == .assign) {
                try self.checkTarget(left);
            } else {
                if (left.* != .ident and left.* != .member) return error.InvalidSyntax;
                try self.checkTarget(left);
            }
            _ = self.advance();
            const right = try self.parseAssignExpr();
            return try self.newExpr(.{ .assign = .{ .op = aop, .left = left, .right = right } });
        }
        return left;
    }

    /// Whether the parentheses at token `at` are the parameters of an arrow function.
    fn isArrowAt(self: *const Parser, at: usize) bool {
        var i = at + 1;
        var depth: usize = 1;
        while (i < self.tokens.len and depth > 0) : (i += 1) {
            switch (self.tokens[i].kind) {
                .l_paren => depth += 1,
                .r_paren => depth -= 1,
                .eof => return false,
                else => {},
            }
        }
        return i < self.tokens.len and self.tokens[i].kind == .arrow;
    }

    fn parseTernary(self: *Parser) Error!*Expr {
        const cond = try self.parseBinary(1);
        if (!self.match(.question)) return cond;
        const saved_in = self.no_in;
        self.no_in = false;
        const then_e = try self.parseAssignExpr();
        self.no_in = saved_in;
        _ = try self.expect(.colon);
        const else_e = try self.parseAssignExpr();
        return try self.newExpr(.{
            .ternary = .{ .cond = cond, .then_expr = then_e, .else_expr = else_e },
        });
    }

    fn binaryInfo(kind: lexer.TokenKind) ?struct { prec: u8, op: BinaryOp, right_assoc: bool } {
        return switch (kind) {
            .question_question => .{ .prec = 1, .op = .nullish, .right_assoc = false },
            .pipe_pipe => .{ .prec = 2, .op = .log_or, .right_assoc = false },
            .amp_amp => .{ .prec = 3, .op = .log_and, .right_assoc = false },
            .pipe => .{ .prec = 4, .op = .bit_or, .right_assoc = false },
            .caret => .{ .prec = 5, .op = .bit_xor, .right_assoc = false },
            .amp => .{ .prec = 6, .op = .bit_and, .right_assoc = false },
            .eq_eq => .{ .prec = 7, .op = .eq, .right_assoc = false },
            .bang_eq => .{ .prec = 7, .op = .neq, .right_assoc = false },
            .eq_eq_eq => .{ .prec = 7, .op = .strict_eq, .right_assoc = false },
            .bang_eq_eq => .{ .prec = 7, .op = .strict_neq, .right_assoc = false },
            .lt => .{ .prec = 8, .op = .lt, .right_assoc = false },
            .lt_eq => .{ .prec = 8, .op = .lte, .right_assoc = false },
            .gt => .{ .prec = 8, .op = .gt, .right_assoc = false },
            .gt_eq => .{ .prec = 8, .op = .gte, .right_assoc = false },
            .kw_in => .{ .prec = 8, .op = .in_op, .right_assoc = false },
            .kw_instanceof => .{ .prec = 8, .op = .instanceof_op, .right_assoc = false },
            .lt_lt => .{ .prec = 9, .op = .shl, .right_assoc = false },
            .gt_gt => .{ .prec = 9, .op = .shr, .right_assoc = false },
            .gt_gt_gt => .{ .prec = 9, .op = .ushr, .right_assoc = false },
            .plus => .{ .prec = 10, .op = .add, .right_assoc = false },
            .minus => .{ .prec = 10, .op = .sub, .right_assoc = false },
            .star => .{ .prec = 11, .op = .mul, .right_assoc = false },
            .slash => .{ .prec = 11, .op = .div, .right_assoc = false },
            .percent => .{ .prec = 11, .op = .mod, .right_assoc = false },
            .star_star => .{ .prec = 12, .op = .pow, .right_assoc = true },
            else => null,
        };
    }

    fn parseBinary(self: *Parser, min_prec: u8) Error!*Expr {
        var left = try self.parseUnary();
        while (binaryInfo(self.peek().kind)) |info| {
            if (info.prec < min_prec) break;
            if (info.op == .in_op and self.no_in) break;
            if (left.* == .private_name and (info.op != .in_op or min_prec > info.prec)) return error.InvalidSyntax;
            if (info.op == .pow and (left.* == .unary or left.* == .await_expr) and self.last_paren != left) return error.InvalidSyntax;
            if (try self.mixesNullish(info.op, left)) return error.InvalidSyntax;
            _ = self.advance();
            const next_min = if (info.right_assoc) info.prec else info.prec + 1;
            const right = try self.parseBinary(next_min);
            if (right.* == .private_name) return error.InvalidSyntax;
            if (try self.mixesNullish(info.op, right)) return error.InvalidSyntax;
            left = try self.newExpr(.{ .binary = .{ .op = info.op, .left = left, .right = right } });
        }
        if (left.* == .private_name) return error.InvalidSyntax;
        return left;
    }

    /// `??` cannot be combined with `||` and `&&` without parentheses.
    fn mixesNullish(self: *const Parser, op: BinaryOp, operand: *const Expr) Error!bool {
        if (operand.* != .binary or self.last_paren == operand) return false;
        const inner = operand.binary.op;
        return switch (op) {
            .nullish => inner == .log_and or inner == .log_or,
            .log_and, .log_or => inner == .nullish,
            else => false,
        };
    }

    fn parseUnary(self: *Parser) Error!*Expr {
        try self.enter();
        defer self.leave();

        switch (self.peek().kind) {
            .minus => {
                _ = self.advance();
                return try self.newExpr(.{ .unary = .{ .op = .neg, .operand = try self.parseUnary() } });
            },
            .plus => {
                _ = self.advance();
                return try self.newExpr(.{ .unary = .{ .op = .pos, .operand = try self.parseUnary() } });
            },
            .bang => {
                _ = self.advance();
                return try self.newExpr(.{ .unary = .{ .op = .log_not, .operand = try self.parseUnary() } });
            },
            .tilde => {
                _ = self.advance();
                return try self.newExpr(.{ .unary = .{ .op = .bit_not, .operand = try self.parseUnary() } });
            },
            .kw_typeof => {
                _ = self.advance();
                return try self.newExpr(.{ .unary = .{ .op = .typeof_op, .operand = try self.parseUnary() } });
            },
            .kw_void => {
                _ = self.advance();
                return try self.newExpr(.{ .unary = .{ .op = .void_op, .operand = try self.parseUnary() } });
            },
            .kw_delete => {
                _ = self.advance();
                const operand = try self.parseUnary();
                if (self.strict and operand.* == .ident) return error.InvalidSyntax;
                if (operand.* == .member and operand.member.property.* == .private_name) return error.InvalidSyntax;
                return try self.newExpr(.{ .unary = .{ .op = .delete_op, .operand = operand } });
            },
            .plus_plus, .minus_minus => |kind| {
                _ = self.advance();
                const target = try self.parseUnary();
                try self.checkUpdateTarget(target);
                return try self.newExpr(.{
                    .update = .{ .is_inc = kind == .plus_plus, .is_prefix = true, .target = target },
                });
            },
            .ident => {
                if (self.in_async and std.mem.eql(u8, self.peek().lexeme, "await")) {
                    _ = self.advance();
                    self.suspend_count += 1;
                    return try self.newExpr(.{ .await_expr = try self.parseUnary() });
                }
            },
            else => {},
        }

        const expr = try self.parseLeftHandSideExpr();
        if (!self.peek().had_newline_before) {
            if (self.peek().kind == .plus_plus or self.peek().kind == .minus_minus) try self.checkUpdateTarget(expr);
            if (self.match(.plus_plus)) {
                return try self.newExpr(.{ .update = .{ .is_inc = true, .is_prefix = false, .target = expr } });
            }
            if (self.match(.minus_minus)) {
                return try self.newExpr(.{ .update = .{ .is_inc = false, .is_prefix = false, .target = expr } });
            }
        }
        return expr;
    }

    fn checkUpdateTarget(self: *const Parser, target: *const Expr) Error!void {
        if (target.* != .ident and target.* != .member) return error.InvalidSyntax;
        try self.checkTarget(target);
    }

    fn parseArgs(self: *Parser) Error![]ArrayElem {
        const saved_in = self.no_in;
        self.no_in = false;
        defer self.no_in = saved_in;
        _ = try self.expect(.l_paren);
        var args: std.ArrayListUnmanaged(ArrayElem) = .empty;
        while (self.peek().kind != .r_paren and self.peek().kind != .eof) {
            const is_spread = self.match(.ellipsis);
            const arg = try self.parseAssignExpr();
            try args.append(self.alloc, .{ .expr = arg, .is_spread = is_spread });
            if (!self.match(.comma)) break;
        }
        _ = try self.expect(.r_paren);
        return try args.toOwnedSlice(self.alloc);
    }

    fn parseLeftHandSideExpr(self: *Parser) Error!*Expr {
        const base = if (self.peek().kind == .kw_new) try self.parseNew() else try self.parsePrimary();
        return try self.parsePostfixChain(base);
    }

    /// `[expr]` after an object.
    fn parseBracketKey(self: *Parser) Error!*Expr {
        const saved_in = self.no_in;
        self.no_in = false;
        defer self.no_in = saved_in;
        const key = try self.parseExpr();
        _ = try self.expect(.r_bracket);
        return key;
    }

    fn parseNew(self: *Parser) Error!*Expr {
        try self.enter();
        defer self.leave();
        _ = self.advance(); // new
        if (self.match(.dot)) {
            if (!self.atWord("target") or !self.thisCtx().new_target) return error.InvalidSyntax;
            _ = self.advance();
            self.noteNewTarget();
            return try self.newExpr(.new_target);
        }
        if (self.atWord("import")) return error.InvalidSyntax;
        var callee = if (self.peek().kind == .kw_new) try self.parseNew() else try self.parsePrimary();
        while (true) {
            if (self.match(.dot)) {
                callee = try self.newExpr(.{
                    .member = .{ .object = callee, .property = try self.parseMemberKey(), .computed = false, .optional = false },
                });
            } else if (self.match(.l_bracket)) {
                callee = try self.newExpr(.{
                    .member = .{ .object = callee, .property = try self.parseBracketKey(), .computed = true, .optional = false },
                });
            } else if (self.atTemplate()) {
                callee = try self.parseTagged(callee);
            } else break;
        }
        if (self.peek().kind == .question_dot or callee.* == .super_expr) return error.InvalidSyntax;
        const args: []ArrayElem = if (self.peek().kind == .l_paren) try self.parseArgs() else &.{};
        return try self.newExpr(.{ .call = .{ .callee = callee, .args = args, .optional = false, .is_new = true } });
    }

    /// `import(specifier, options)`, also as `import.source` and `import.defer`.
    fn parseImportCall(self: *Parser) Error!*Expr {
        _ = self.advance(); // import
        if (self.match(.dot)) {
            if (!self.atWord("source") and !self.atWord("defer")) return error.InvalidSyntax;
            _ = self.advance();
        }
        const args = try self.parseArgs();
        if (args.len == 0 or args.len > 2) return error.InvalidSyntax;
        for (args) |arg| if (arg.is_spread) return error.InvalidSyntax;
        return try self.newExpr(.{ .import_call = args });
    }

    fn noteNewTarget(self: *Parser) void {
        var ctx = self.ctx;
        while (true) {
            ctx.uses_new_target = true;
            if (!ctx.is_arrow) return;
            ctx = ctx.parent orelse return;
        }
    }

    fn atTemplate(self: *const Parser) bool {
        return self.peek().kind == .template_no_sub or self.peek().kind == .template_head;
    }

    fn parseTagged(self: *Parser, tag: *Expr) Error!*Expr {
        if (hasOptional(tag)) return error.InvalidSyntax;
        const parts = try self.parseTemplateParts(true);
        return try self.newExpr(.{ .tagged = .{ .tag = tag, .cooked = parts.cooked, .raw = parts.raw, .exprs = parts.exprs } });
    }

    fn parsePostfixChain(self: *Parser, start_expr: *Expr) Error!*Expr {
        var expr = start_expr;
        while (true) {
            if (self.match(.dot)) {
                if (expr.* == .super_expr and self.peek().kind == .private_name) return error.InvalidSyntax;
                const prop = try self.parseMemberKey();
                expr = try self.newExpr(.{
                    .member = .{ .object = expr, .property = prop, .computed = false, .optional = false },
                });
            } else if (self.match(.question_dot)) {
                if (self.peek().kind == .l_paren) {
                    const args = try self.parseArgs();
                    expr = try self.newExpr(.{
                        .call = .{ .callee = expr, .args = args, .optional = true, .is_new = false },
                    });
                } else if (self.match(.l_bracket)) {
                    const prop = try self.parseBracketKey();
                    expr = try self.newExpr(.{
                        .member = .{ .object = expr, .property = prop, .computed = true, .optional = true },
                    });
                } else {
                    const prop = try self.parseMemberKey();
                    expr = try self.newExpr(.{
                        .member = .{ .object = expr, .property = prop, .computed = false, .optional = true },
                    });
                }
            } else if (self.match(.l_bracket)) {
                const prop = try self.parseBracketKey();
                expr = try self.newExpr(.{
                    .member = .{ .object = expr, .property = prop, .computed = true, .optional = false },
                });
            } else if (self.peek().kind == .l_paren) {
                const args = try self.parseArgs();
                expr = try self.newExpr(.{
                    .call = .{ .callee = expr, .args = args, .optional = false, .is_new = false },
                });
            } else if (self.atTemplate()) {
                expr = try self.parseTagged(expr);
            } else {
                break;
            }
        }
        if (expr.* == .super_expr) return error.InvalidSyntax;
        return expr;
    }

    fn parsePrimary(self: *Parser) Error!*Expr {
        const tok = self.peek();
        return switch (tok.kind) {
            .number => blk: {
                if (self.strict and tok.legacy_octal) return error.InvalidSyntax;
                _ = self.advance();
                break :blk try self.newExpr(.{ .number = tok.number_val });
            },
            .bigint => blk: {
                _ = self.advance();
                break :blk try self.newExpr(.{ .bigint = tok.lexeme });
            },
            .string => blk: {
                if (self.strict and tok.legacy_octal) return error.InvalidSyntax;
                _ = self.advance();
                break :blk try self.newExpr(.{ .string = tok.lexeme });
            },
            .regex => blk: {
                _ = self.advance();
                // A pattern that does not compile is an early error.
                var scratch = std.heap.ArenaAllocator.init(self.alloc);
                defer scratch.deinit();
                _ = regexp.compile(scratch.allocator(), tok.lexeme, tok.regex_flags) catch |err| switch (err) {
                    error.OutOfMemory => return error.OutOfMemory,
                    error.InvalidPattern, error.InvalidFlags => return error.InvalidSyntax,
                    // One that this engine cannot do throws when it is reached.
                    else => {},
                };
                break :blk try self.newExpr(.{ .regex_lit = .{ .pattern = tok.lexeme, .flags = tok.regex_flags } });
            },
            .private_name => blk: {
                if (self.peekAt(1).kind != .kw_in or self.no_in) return error.InvalidSyntax;
                break :blk try self.parsePrivateName();
            },
            .template_no_sub => blk: {
                if (tok.bad_escape) return error.InvalidSyntax;
                _ = self.advance();
                break :blk try self.newExpr(.{ .string = tok.lexeme });
            },
            .template_head => try self.parseTemplateLiteral(),
            .kw_true => blk: {
                _ = self.advance();
                break :blk try self.newExpr(.{ .bool_lit = true });
            },
            .kw_false => blk: {
                _ = self.advance();
                break :blk try self.newExpr(.{ .bool_lit = false });
            },
            .kw_null => blk: {
                _ = self.advance();
                break :blk try self.newExpr(.null_lit);
            },
            .kw_this => blk: {
                self.ctx.uses_this = true;
                _ = self.advance();
                break :blk try self.newExpr(.this_expr);
            },
            .kw_super => blk: {
                _ = self.advance();
                const allowed = switch (self.peek().kind) {
                    .l_paren => self.ctx.super_call,
                    .dot, .l_bracket => self.ctx.super_property,
                    else => false,
                };
                if (!allowed) return error.InvalidSyntax;
                if (self.peek().kind == .l_paren) self.noteNewTarget();
                self.ctx.uses_this = true;
                break :blk try self.newExpr(.super_expr);
            },
            .ident, .kw_of, .kw_let, .kw_static => blk: {
                if (self.atWord("import")) break :blk try self.parseImportCall();
                if (self.atAsyncFunction()) {
                    _ = self.advance(); // async
                    break :blk try self.parseFuncExpr(true);
                }
                if (!self.isBindingName(tok)) return error.InvalidSyntax;
                try self.noteReference(tok.lexeme);
                _ = self.advance();
                break :blk try self.newExpr(.{ .ident = tok.lexeme });
            },
            .l_paren => blk: {
                _ = self.advance();
                const saved_in = self.no_in;
                self.no_in = false;
                defer self.no_in = saved_in;
                const e = try self.parseExpr();
                _ = try self.expect(.r_paren);
                self.last_paren = e;
                break :blk e;
            },
            .l_bracket => try self.parseArrayLiteral(),
            .l_brace => try self.parseObjectLiteral(),
            .kw_function => try self.parseFuncExpr(false),
            .kw_class => blk: {
                _ = self.advance();
                break :blk try self.newExpr(.{ .class_expr = try self.parseClass(false) });
            },
            else => error.InvalidSyntax,
        };
    }

    const TemplateParts = struct { cooked: []?[]const u8, raw: [][]const u8, exprs: []*Expr };

    /// Only a tagged template can have escapes without a meaning.
    fn parseTemplateParts(self: *Parser, tagged: bool) Error!TemplateParts {
        const saved_in = self.no_in;
        self.no_in = false;
        defer self.no_in = saved_in;
        var cooked: std.ArrayListUnmanaged(?[]const u8) = .empty;
        var raw: std.ArrayListUnmanaged([]const u8) = .empty;
        var exprs: std.ArrayListUnmanaged(*Expr) = .empty;
        while (true) {
            const tok = self.advance();
            const is_first = cooked.items.len == 0;
            const valid = switch (tok.kind) {
                .template_no_sub, .template_head => is_first,
                .template_middle, .template_tail => !is_first,
                else => false,
            };
            if (!valid or (tok.bad_escape and !tagged)) return error.InvalidSyntax;
            try cooked.append(self.alloc, if (tok.bad_escape) null else tok.lexeme);
            try raw.append(self.alloc, tok.raw);
            if (tok.kind == .template_no_sub or tok.kind == .template_tail) break;
            try exprs.append(self.alloc, try self.parseExpr());
        }
        return .{
            .cooked = try cooked.toOwnedSlice(self.alloc),
            .raw = try raw.toOwnedSlice(self.alloc),
            .exprs = try exprs.toOwnedSlice(self.alloc),
        };
    }

    fn parseTemplateLiteral(self: *Parser) Error!*Expr {
        const parts = try self.parseTemplateParts(false);
        const quasis = try self.alloc.alloc([]const u8, parts.cooked.len);
        for (quasis, parts.cooked) |*q, text| q.* = text.?;
        return try self.newExpr(.{ .template = .{ .quasis = quasis, .exprs = parts.exprs } });
    }

    fn parseArrayLiteral(self: *Parser) Error!*Expr {
        const saved_in = self.no_in;
        self.no_in = false;
        defer self.no_in = saved_in;
        _ = self.advance(); // [
        var elems: std.ArrayListUnmanaged(ArrayElem) = .empty;
        while (self.peek().kind != .r_bracket and self.peek().kind != .eof) {
            if (self.match(.comma)) {
                const hole = try self.newExpr(.elision);
                try elems.append(self.alloc, .{ .expr = hole, .is_spread = false });
                continue;
            }
            const is_spread = self.match(.ellipsis);
            const e = try self.parseAssignExpr();
            if (is_spread) try self.noteRestComma(e);
            try elems.append(self.alloc, .{ .expr = e, .is_spread = is_spread });
            if (!self.match(.comma)) break;
        }
        _ = try self.expect(.r_bracket);
        return try self.newExpr(.{ .array_lit = try elems.toOwnedSlice(self.alloc) });
    }

    fn parseObjectLiteral(self: *Parser) Error!*Expr {
        const saved_in = self.no_in;
        self.no_in = false;
        defer self.no_in = saved_in;
        _ = self.advance(); // {
        var props: std.ArrayListUnmanaged(ObjectProp) = .empty;
        var has_proto = false;
        while (self.peek().kind != .r_brace and self.peek().kind != .eof) {
            var prop = try self.parseObjectProp();
            if (prop == .proto) {
                const again = prop.proto;
                if (has_proto) prop = .{ .proto_again = again };
                has_proto = true;
            }
            try props.append(self.alloc, prop);
            if (!self.match(.comma)) break;
        }
        _ = try self.expect(.r_brace);
        return try self.newExpr(.{ .object_lit = try props.toOwnedSlice(self.alloc) });
    }

    fn parseObjectProp(self: *Parser) Error!ObjectProp {
        if (self.match(.ellipsis)) {
            const source = try self.parseAssignExpr();
            try self.noteRestComma(source);
            return .{ .spread = source };
        }
        const first = self.peek();
        const head = try self.parseMemberHead();
        const key_expr = switch (head.key) {
            .name => |name| try self.newExpr(.{ .string = name }),
            .computed => |expr| expr,
            .private => return error.InvalidSyntax,
        };
        if (self.peek().kind == .l_paren) {
            return .{ .method = .{
                .key_expr = key_expr,
                .func = try self.parseMethod(head, .{}),
                .kind = switch (head.kind) {
                    .plain => .method,
                    .getter => .getter,
                    .setter => .setter,
                },
            } };
        }
        if (head.is_async or head.is_generator or head.kind != .plain) return error.InvalidSyntax;
        if (self.match(.colon)) {
            const val = try self.parseAssignExpr();
            if (head.key == .name and std.mem.eql(u8, head.key.name, "__proto__")) return .{ .proto = val };
            return .{ .key_val = .{ .key_expr = key_expr, .val = val } };
        }
        // Shorthand `{ x }`, or `{ x = 1 }` in a destructuring assignment.
        if (!self.isBindingName(first) or head.key != .name) return error.InvalidSyntax;
        try self.noteReference(head.key.name);
        if (self.match(.eq)) {
            return .{ .shorthand_default = .{ .name = head.key.name, .default_val = try self.parseAssignExpr() } };
        }
        return .{ .key_val = .{ .key_expr = key_expr, .val = try self.newExpr(.{ .ident = head.key.name }) } };
    }
};
