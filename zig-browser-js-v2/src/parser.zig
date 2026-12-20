//! Bounded ES2020+ recursive-descent / Pratt parser producing an arena-backed AST.

const std = @import("std");
const lexer = @import("lexer.zig");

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

pub const ClassMethodKind = enum {
    method,
    getter,
    setter,
};

pub const ClassMethod = struct {
    name: []const u8,
    key_expr: ?*Expr = null,
    params: []Param,
    body: []*Stmt,
    is_static: bool = false,
    is_constructor: bool = false,
    is_async: bool = false,
    is_generator: bool = false,
    kind: ClassMethodKind = .method,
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
    },
    for_of_stmt: struct {
        kind: ?VarKind,
        pattern: *Pattern,
        iter: *Expr,
        body: *Stmt,
        is_in: bool,
        is_await: bool = false,
    },
    switch_stmt: struct {
        discriminant: *Expr,
        cases: []SwitchCase,
    },
    break_stmt,
    continue_stmt,
    return_stmt: ?*Expr,
    throw_stmt: *Expr,
    try_stmt: struct {
        block: []*Stmt,
        catch_param: ?[]const u8,
        catch_block: ?[]*Stmt,
        finally_block: ?[]*Stmt,
    },
    func_decl: struct {
        name: []const u8,
        params: []Param,
        body: []*Stmt,
        is_async: bool = false,
        is_generator: bool = false,
    },
    class_decl: struct {
        name: []const u8,
        super_expr: ?*Expr,
        methods: []ClassMethod,
    },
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
    func_expr: struct {
        name: ?[]const u8,
        params: []Param,
        body: []*Stmt,
        is_arrow: bool,
        is_async: bool = false,
        is_generator: bool = false,
    },
    yield_expr: struct {
        value: ?*Expr,
        is_delegate: bool,
    },
    await_expr: *Expr,
    elision,
    class_expr: struct {
        name: ?[]const u8,
        super_expr: ?*Expr,
        methods: []ClassMethod,
    },
    sequence: []*Expr,
};

pub const Program = struct {
    arena: std.heap.ArenaAllocator,
    stmts: []*Stmt,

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
    const stmts = try p.parseProgram();
    return .{ .arena = arena, .stmts = stmts };
}

const Parser = struct {
    alloc: std.mem.Allocator,
    tokens: []const lexer.Token,
    pos: usize = 0,
    limits: Limits,
    node_count: usize = 0,
    depth: usize = 0,
    in_async: bool = false,
    in_generator: bool = false,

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

    fn consumeSemicolon(self: *Parser) void {
        if (self.peek().kind == .semicolon) {
            _ = self.advance();
        }
    }

    fn canEndStmt(self: *const Parser) bool {
        const t = self.peek();
        return t.kind == .semicolon or t.kind == .r_brace or t.kind == .eof or t.had_newline_before;
    }

    fn parseProgram(self: *Parser) Error![]*Stmt {
        var list: std.ArrayListUnmanaged(*Stmt) = .empty;
        while (self.peek().kind != .eof) {
            const st = try self.parseStmt();
            try list.append(self.alloc, st);
        }
        return try list.toOwnedSlice(self.alloc);
    }

    fn parseStmt(self: *Parser) Error!*Stmt {
        try self.enter();
        defer self.leave();

        return switch (self.peek().kind) {
            .semicolon => blk: {
                _ = self.advance();
                break :blk try self.newStmt(.empty);
            },
            .l_brace => try self.parseBlockStmt(),
            .kw_let => try self.parseVarDeclStmt(.let_kind, true),
            .kw_const => try self.parseVarDeclStmt(.const_kind, true),
            .kw_var => try self.parseVarDeclStmt(.var_kind, true),
            .kw_if => try self.parseIfStmt(),
            .kw_while => try self.parseWhileStmt(),
            .kw_do => try self.parseDoWhileStmt(),
            .kw_for => try self.parseForStmt(),
            .kw_switch => try self.parseSwitchStmt(),
            .kw_break => blk: {
                _ = self.advance();
                self.consumeSemicolon();
                break :blk try self.newStmt(.break_stmt);
            },
            .kw_continue => blk: {
                _ = self.advance();
                self.consumeSemicolon();
                break :blk try self.newStmt(.continue_stmt);
            },
            .kw_return => blk: {
                _ = self.advance();
                var val: ?*Expr = null;
                if (!self.canEndStmt()) {
                    val = try self.parseExpr();
                }
                self.consumeSemicolon();
                break :blk try self.newStmt(.{ .return_stmt = val });
            },
            .kw_throw => blk: {
                _ = self.advance();
                if (self.peek().had_newline_before) return error.InvalidSyntax;
                const val = try self.parseExpr();
                self.consumeSemicolon();
                break :blk try self.newStmt(.{ .throw_stmt = val });
            },
            .kw_try => try self.parseTryStmt(),
            .kw_function => try self.parseFuncDecl(false),
            .kw_class => try self.parseClassDecl(),
            .ident => blk: {
                if (std.mem.eql(u8, self.peek().lexeme, "async") and
                    self.peekAt(1).kind == .kw_function and
                    !self.peekAt(1).had_newline_before)
                {
                    _ = self.advance();
                    break :blk try self.parseFuncDecl(true);
                }
                const e = try self.parseExpr();
                self.consumeSemicolon();
                break :blk try self.newStmt(.{ .expr_stmt = e });
            },
            else => blk: {
                const e = try self.parseExpr();
                self.consumeSemicolon();
                break :blk try self.newStmt(.{ .expr_stmt = e });
            },
        };
    }

    fn parseBlockStmts(self: *Parser) Error![]*Stmt {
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
            .ident => {
                const tok = self.advance();
                return try self.newPattern(.{ .ident = tok.lexeme });
            },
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
                    const key_tok = try self.parsePropNameIdent();
                    var pat: *Pattern = undefined;
                    if (self.match(.colon)) {
                        pat = try self.parsePattern();
                    } else {
                        pat = try self.newPattern(.{ .ident = key_tok });
                    }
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
            else => return error.InvalidSyntax,
        }
    }

    fn parseVarDeclStmt(self: *Parser, kind: VarKind, eat_semi: bool) Error!*Stmt {
        _ = self.advance(); // let/const/var
        var decls: std.ArrayListUnmanaged(VarDecl) = .empty;
        while (true) {
            const pat = try self.parsePattern();
            var init_expr: ?*Expr = null;
            if (self.match(.eq)) {
                init_expr = try self.parseAssignExpr();
            }
            try decls.append(self.alloc, .{ .pattern = pat, .init = init_expr });
            if (!self.match(.comma)) break;
        }
        if (eat_semi) self.consumeSemicolon();
        return try self.newStmt(.{
            .var_decl = .{ .kind = kind, .decls = try decls.toOwnedSlice(self.alloc) },
        });
    }

    fn parseIfStmt(self: *Parser) Error!*Stmt {
        _ = self.advance(); // if
        _ = try self.expect(.l_paren);
        const cond = try self.parseExpr();
        _ = try self.expect(.r_paren);
        const then_b = try self.parseStmt();
        var else_b: ?*Stmt = null;
        if (self.match(.kw_else)) {
            else_b = try self.parseStmt();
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
        const body = try self.parseStmt();
        return try self.newStmt(.{ .while_stmt = .{ .cond = cond, .body = body } });
    }

    fn parseDoWhileStmt(self: *Parser) Error!*Stmt {
        _ = self.advance(); // do
        const body = try self.parseStmt();
        _ = try self.expect(.kw_while);
        _ = try self.expect(.l_paren);
        const cond = try self.parseExpr();
        _ = try self.expect(.r_paren);
        self.consumeSemicolon();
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

        // Check `for [await] (let/const/var <pat> of/in <expr>)`
        if (self.peek().kind == .kw_let or self.peek().kind == .kw_const or self.peek().kind == .kw_var) {
            const saved = self.pos;
            const vk: VarKind = switch (self.advance().kind) {
                .kw_let => .let_kind,
                .kw_const => .const_kind,
                else => .var_kind,
            };
            const pat = try self.parsePattern();
            if (self.peek().kind == .kw_of or (!is_await and self.peek().kind == .kw_in)) {
                const is_in = self.advance().kind == .kw_in;
                const iter = try self.parseExpr();
                _ = try self.expect(.r_paren);
                const body = try self.parseStmt();
                return try self.newStmt(.{
                    .for_of_stmt = .{ .kind = vk, .pattern = pat, .iter = iter, .body = body, .is_in = is_in, .is_await = is_await },
                });
            }
            if (is_await) return error.InvalidSyntax;
            self.pos = saved;
        }

        // Check `for [await] (<pat> of/in <expr>)` without var/let/const.
        if (self.peek().kind == .ident or self.peek().kind == .l_bracket or self.peek().kind == .l_brace) {
            const saved = self.pos;
            const saved_nodes = self.node_count;
            if (self.parsePattern()) |pat| {
                if (self.peek().kind == .kw_of or (!is_await and self.peek().kind == .kw_in)) {
                    const is_in = self.advance().kind == .kw_in;
                    const iter = try self.parseExpr();
                    _ = try self.expect(.r_paren);
                    const body = try self.parseStmt();
                    return try self.newStmt(.{
                        .for_of_stmt = .{ .kind = null, .pattern = pat, .iter = iter, .body = body, .is_in = is_in, .is_await = is_await },
                    });
                }
            } else |_| {}
            if (is_await) return error.InvalidSyntax;
            self.pos = saved;
            self.node_count = saved_nodes;
        }
        if (is_await) return error.InvalidSyntax;

        // Standard C-style `for (init; cond; update)`.
        var init_stmt: ?*Stmt = null;
        if (!self.match(.semicolon)) {
            if (self.peek().kind == .kw_let) {
                init_stmt = try self.parseVarDeclStmt(.let_kind, false);
            } else if (self.peek().kind == .kw_const) {
                init_stmt = try self.parseVarDeclStmt(.const_kind, false);
            } else if (self.peek().kind == .kw_var) {
                init_stmt = try self.parseVarDeclStmt(.var_kind, false);
            } else {
                const e = try self.parseExpr();
                init_stmt = try self.newStmt(.{ .expr_stmt = e });
            }
            _ = try self.expect(.semicolon);
        }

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
        const body = try self.parseStmt();
        return try self.newStmt(.{
            .for_stmt = .{ .init = init_stmt, .cond = cond, .update = update, .body = body },
        });
    }

    fn parseSwitchStmt(self: *Parser) Error!*Stmt {
        _ = self.advance(); // switch
        _ = try self.expect(.l_paren);
        const disc = try self.parseExpr();
        _ = try self.expect(.r_paren);
        _ = try self.expect(.l_brace);
        var cases: std.ArrayListUnmanaged(SwitchCase) = .empty;
        while (self.peek().kind != .r_brace and self.peek().kind != .eof) {
            var test_expr: ?*Expr = null;
            if (self.match(.kw_case)) {
                test_expr = try self.parseExpr();
                _ = try self.expect(.colon);
            } else if (self.match(.kw_default)) {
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
        var catch_param: ?[]const u8 = null;
        var catch_block: ?[]*Stmt = null;
        var finally_block: ?[]*Stmt = null;

        if (self.match(.kw_catch)) {
            if (self.match(.l_paren)) {
                const tok = try self.expect(.ident);
                catch_param = tok.lexeme;
                _ = try self.expect(.r_paren);
            }
            catch_block = try self.parseBlockStmts();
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

    fn parseFuncDecl(self: *Parser, is_async: bool) Error!*Stmt {
        _ = self.advance(); // function
        const is_generator = self.match(.star);
        const name_tok = try self.expect(.ident);
        const params = try self.parseParamList();
        const prev_async = self.in_async;
        const prev_gen = self.in_generator;
        self.in_async = is_async;
        self.in_generator = is_generator;
        defer {
            self.in_async = prev_async;
            self.in_generator = prev_gen;
        }
        const body = try self.parseBlockStmts();
        return try self.newStmt(.{
            .func_decl = .{ .name = name_tok.lexeme, .params = params, .body = body, .is_async = is_async, .is_generator = is_generator },
        });
    }

    fn parseClassMethods(self: *Parser) Error![]ClassMethod {
        _ = try self.expect(.l_brace);
        var methods: std.ArrayListUnmanaged(ClassMethod) = .empty;
        while (self.peek().kind != .r_brace and self.peek().kind != .eof) {
            if (self.match(.semicolon)) continue;
            const is_static = self.match(.kw_static);
            var is_async = false;
            var kind: ClassMethodKind = .method;
            if (self.peek().kind == .ident and self.peekAt(1).kind != .l_paren and !self.peekAt(1).had_newline_before) {
                if (std.mem.eql(u8, self.peek().lexeme, "async")) {
                    _ = self.advance();
                    is_async = true;
                } else if (std.mem.eql(u8, self.peek().lexeme, "get")) {
                    _ = self.advance();
                    kind = .getter;
                } else if (std.mem.eql(u8, self.peek().lexeme, "set")) {
                    _ = self.advance();
                    kind = .setter;
                }
            }
            const is_generator = self.match(.star);
            var mname: []const u8 = "";
            var key_expr: ?*Expr = null;
            if (self.match(.l_bracket)) {
                key_expr = try self.parseAssignExpr();
                _ = try self.expect(.r_bracket);
            } else {
                mname = try self.parsePropNameIdent();
            }
            const params = try self.parseParamList();
            const prev_async = self.in_async;
            const prev_gen = self.in_generator;
            self.in_async = is_async;
            self.in_generator = is_generator;
            defer {
                self.in_async = prev_async;
                self.in_generator = prev_gen;
            }
            const body = try self.parseBlockStmts();
            try methods.append(self.alloc, .{
                .name = mname,
                .key_expr = key_expr,
                .params = params,
                .body = body,
                .is_static = is_static,
                .is_constructor = key_expr == null and !is_static and !is_async and !is_generator and kind == .method and std.mem.eql(u8, mname, "constructor"),
                .is_async = is_async,
                .is_generator = is_generator,
                .kind = kind,
            });
        }
        _ = try self.expect(.r_brace);
        return try methods.toOwnedSlice(self.alloc);
    }

    fn parseClassDecl(self: *Parser) Error!*Stmt {
        _ = self.advance(); // class
        const name_tok = try self.expect(.ident);
        var super_expr: ?*Expr = null;
        if (self.match(.kw_extends)) {
            super_expr = try self.parseLeftHandSideExpr();
        }
        const methods = try self.parseClassMethods();
        return try self.newStmt(.{
            .class_decl = .{
                .name = name_tok.lexeme,
                .super_expr = super_expr,
                .methods = methods,
            },
        });
    }

    fn parsePropNameIdent(self: *Parser) Error![]const u8 {
        const t = self.advance();
        return switch (t.kind) {
            .ident, .string => t.lexeme,
            // Allow keywords as property/method names (e.g. `obj.catch`, `obj.default`, `obj.in`).
            .kw_let, .kw_const, .kw_var, .kw_function, .kw_return, .kw_if, .kw_else, .kw_while, .kw_do, .kw_for, .kw_of, .kw_in, .kw_switch, .kw_case, .kw_default, .kw_break, .kw_continue, .kw_try, .kw_catch, .kw_finally, .kw_throw, .kw_new, .kw_class, .kw_extends, .kw_super, .kw_this, .kw_true, .kw_false, .kw_null, .kw_typeof, .kw_void, .kw_delete, .kw_instanceof, .kw_static => t.lexeme,
            .number => t.lexeme,
            else => error.InvalidSyntax,
        };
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

        // Check async arrow function: `async x => ...` or `async (...) => ...`
        if (self.peek().kind == .ident and std.mem.eql(u8, self.peek().lexeme, "async") and !self.peekAt(1).had_newline_before) {
            if (self.peekAt(1).kind == .ident and self.peekAt(2).kind == .arrow) {
                _ = self.advance(); // async
                const id_tok = self.advance();
                _ = self.advance(); // =>
                const pat = try self.newPattern(.{ .ident = id_tok.lexeme });
                const params = try self.alloc.alloc(Param, 1);
                params[0] = .{ .pattern = pat };
                return try self.parseArrowBody(params, true);
            }
            if (self.peekAt(1).kind == .l_paren) {
                const saved_pos = self.pos;
                const saved_nodes = self.node_count;
                _ = self.advance(); // async
                if (try self.tryParseParenArrow(true)) |arrow_expr| {
                    return arrow_expr;
                }
                self.pos = saved_pos;
                self.node_count = saved_nodes;
            }
        }

        // Check `yield` / `yield*` expression inside generator functions.
        if (self.in_generator and self.peek().kind == .ident and std.mem.eql(u8, self.peek().lexeme, "yield")) {
            _ = self.advance(); // yield
            if (!self.peek().had_newline_before and self.match(.star)) {
                const delegate_e = try self.parseAssignExpr();
                return try self.newExpr(.{ .yield_expr = .{ .value = delegate_e, .is_delegate = true } });
            }
            const nk = self.peek().kind;
            const no_arg = self.peek().had_newline_before or
                nk == .eof or nk == .semicolon or nk == .r_brace or nk == .r_paren or
                nk == .r_bracket or nk == .comma or nk == .colon;
            const val_e: ?*Expr = if (no_arg) null else try self.parseAssignExpr();
            return try self.newExpr(.{ .yield_expr = .{ .value = val_e, .is_delegate = false } });
        }

        // Check single-ident arrow function: `x => ...`
        if (self.peek().kind == .ident and self.peekAt(1).kind == .arrow) {
            const id_tok = self.advance();
            _ = self.advance(); // =>
            const pat = try self.newPattern(.{ .ident = id_tok.lexeme });
            const params = try self.alloc.alloc(Param, 1);
            params[0] = .{ .pattern = pat };
            return try self.parseArrowBody(params, false);
        }

        // Check parenthesized arrow function: `(...) => ...`
        if (self.peek().kind == .l_paren) {
            if (try self.tryParseParenArrow(false)) |arrow_expr| {
                return arrow_expr;
            }
        }

        const left = try self.parseTernary();
        if (assignOpFromToken(self.peek().kind)) |aop| {
            _ = self.advance();
            const right = try self.parseAssignExpr();
            return try self.newExpr(.{ .assign = .{ .op = aop, .left = left, .right = right } });
        }
        return left;
    }

    fn tryParseParenArrow(self: *Parser, is_async: bool) Error!?*Expr {
        const saved_pos = self.pos;
        const saved_nodes = self.node_count;

        // Scan balanced parens to check if `=>` immediately follows `)`.
        var i = self.pos + 1;
        var paren_depth: usize = 1;
        while (i < self.tokens.len and paren_depth > 0) : (i += 1) {
            switch (self.tokens[i].kind) {
                .l_paren => paren_depth += 1,
                .r_paren => paren_depth -= 1,
                .eof => return null,
                else => {},
            }
        }
        if (paren_depth != 0 or i >= self.tokens.len or self.tokens[i].kind != .arrow) {
            return null;
        }

        const params = self.parseParamList() catch {
            self.pos = saved_pos;
            self.node_count = saved_nodes;
            return null;
        };
        if (!self.match(.arrow)) {
            self.pos = saved_pos;
            self.node_count = saved_nodes;
            return null;
        }
        return try self.parseArrowBody(params, is_async);
    }

    fn parseArrowBody(self: *Parser, params: []Param, is_async: bool) Error!*Expr {
        const prev_async = self.in_async;
        const prev_gen = self.in_generator;
        self.in_async = is_async;
        self.in_generator = false;
        defer {
            self.in_async = prev_async;
            self.in_generator = prev_gen;
        }
        var body: []*Stmt = undefined;
        if (self.peek().kind == .l_brace) {
            body = try self.parseBlockStmts();
        } else {
            const expr = try self.parseAssignExpr();
            const ret = try self.newStmt(.{ .return_stmt = expr });
            body = try self.alloc.alloc(*Stmt, 1);
            body[0] = ret;
        }
        return try self.newExpr(.{
            .func_expr = .{ .name = null, .params = params, .body = body, .is_arrow = true, .is_async = is_async },
        });
    }

    fn parseTernary(self: *Parser) Error!*Expr {
        const cond = try self.parseBinary(1);
        if (!self.match(.question)) return cond;
        const then_e = try self.parseAssignExpr();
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
            _ = self.advance();
            const next_min = if (info.right_assoc) info.prec else info.prec + 1;
            const right = try self.parseBinary(next_min);
            left = try self.newExpr(.{ .binary = .{ .op = info.op, .left = left, .right = right } });
        }
        return left;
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
                return try self.newExpr(.{ .unary = .{ .op = .delete_op, .operand = try self.parseUnary() } });
            },
            .plus_plus => {
                _ = self.advance();
                return try self.newExpr(.{
                    .update = .{ .is_inc = true, .is_prefix = true, .target = try self.parseUnary() },
                });
            },
            .minus_minus => {
                _ = self.advance();
                return try self.newExpr(.{
                    .update = .{ .is_inc = false, .is_prefix = true, .target = try self.parseUnary() },
                });
            },
            .ident => {
                if (self.in_async and std.mem.eql(u8, self.peek().lexeme, "await")) {
                    _ = self.advance();
                    return try self.newExpr(.{ .await_expr = try self.parseUnary() });
                }
            },
            else => {},
        }

        const expr = try self.parseLeftHandSideExpr();
        if (!self.peek().had_newline_before) {
            if (self.match(.plus_plus)) {
                return try self.newExpr(.{ .update = .{ .is_inc = true, .is_prefix = false, .target = expr } });
            }
            if (self.match(.minus_minus)) {
                return try self.newExpr(.{ .update = .{ .is_inc = false, .is_prefix = false, .target = expr } });
            }
        }
        return expr;
    }

    fn parseArgs(self: *Parser) Error![]ArrayElem {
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
        if (self.match(.kw_new)) {
            var callee = try self.parsePrimary();
            while (true) {
                if (self.match(.dot)) {
                    const name = try self.parsePropNameIdent();
                    const prop = try self.newExpr(.{ .string = name });
                    callee = try self.newExpr(.{
                        .member = .{ .object = callee, .property = prop, .computed = false, .optional = false },
                    });
                } else if (self.match(.l_bracket)) {
                    const prop = try self.parseExpr();
                    _ = try self.expect(.r_bracket);
                    callee = try self.newExpr(.{
                        .member = .{ .object = callee, .property = prop, .computed = true, .optional = false },
                    });
                } else break;
            }
            const args: []ArrayElem = if (self.peek().kind == .l_paren) try self.parseArgs() else &.{};
            const expr = try self.newExpr(.{
                .call = .{ .callee = callee, .args = args, .optional = false, .is_new = true },
            });
            return try self.parsePostfixChain(expr);
        }

        const base = try self.parsePrimary();
        return try self.parsePostfixChain(base);
    }

    fn parsePostfixChain(self: *Parser, start_expr: *Expr) Error!*Expr {
        var expr = start_expr;
        while (true) {
            if (self.match(.dot)) {
                const name = try self.parsePropNameIdent();
                const prop = try self.newExpr(.{ .string = name });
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
                    const prop = try self.parseExpr();
                    _ = try self.expect(.r_bracket);
                    expr = try self.newExpr(.{
                        .member = .{ .object = expr, .property = prop, .computed = true, .optional = true },
                    });
                } else {
                    const name = try self.parsePropNameIdent();
                    const prop = try self.newExpr(.{ .string = name });
                    expr = try self.newExpr(.{
                        .member = .{ .object = expr, .property = prop, .computed = false, .optional = true },
                    });
                }
            } else if (self.match(.l_bracket)) {
                const prop = try self.parseExpr();
                _ = try self.expect(.r_bracket);
                expr = try self.newExpr(.{
                    .member = .{ .object = expr, .property = prop, .computed = true, .optional = false },
                });
            } else if (self.peek().kind == .l_paren) {
                const args = try self.parseArgs();
                expr = try self.newExpr(.{
                    .call = .{ .callee = expr, .args = args, .optional = false, .is_new = false },
                });
            } else {
                break;
            }
        }
        return expr;
    }

    fn parsePrimary(self: *Parser) Error!*Expr {
        const tok = self.peek();
        return switch (tok.kind) {
            .number => blk: {
                _ = self.advance();
                break :blk try self.newExpr(.{ .number = tok.number_val });
            },
            .bigint => blk: {
                _ = self.advance();
                break :blk try self.newExpr(.{ .bigint = tok.lexeme });
            },
            .string => blk: {
                _ = self.advance();
                break :blk try self.newExpr(.{ .string = tok.lexeme });
            },
            .regex => blk: {
                _ = self.advance();
                break :blk try self.newExpr(.{ .regex_lit = .{ .pattern = tok.lexeme, .flags = tok.regex_flags } });
            },
            .template_no_sub => blk: {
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
                _ = self.advance();
                break :blk try self.newExpr(.this_expr);
            },
            .kw_super => blk: {
                _ = self.advance();
                break :blk try self.newExpr(.super_expr);
            },
            .ident => blk: {
                if (std.mem.eql(u8, tok.lexeme, "async") and
                    self.peekAt(1).kind == .kw_function and
                    !self.peekAt(1).had_newline_before)
                {
                    _ = self.advance(); // async
                    _ = self.advance(); // function
                    const is_generator = self.match(.star);
                    var fname: ?[]const u8 = null;
                    if (self.peek().kind == .ident) {
                        fname = self.advance().lexeme;
                    }
                    const params = try self.parseParamList();
                    const prev_async = self.in_async;
                    const prev_gen = self.in_generator;
                    self.in_async = true;
                    self.in_generator = is_generator;
                    defer {
                        self.in_async = prev_async;
                        self.in_generator = prev_gen;
                    }
                    const body = try self.parseBlockStmts();
                    break :blk try self.newExpr(.{
                        .func_expr = .{ .name = fname, .params = params, .body = body, .is_arrow = false, .is_async = true, .is_generator = is_generator },
                    });
                }
                _ = self.advance();
                break :blk try self.newExpr(.{ .ident = tok.lexeme });
            },
            .l_paren => blk: {
                _ = self.advance();
                const e = try self.parseExpr();
                _ = try self.expect(.r_paren);
                break :blk e;
            },
            .l_bracket => try self.parseArrayLiteral(),
            .l_brace => try self.parseObjectLiteral(),
            .kw_function => blk: {
                _ = self.advance();
                const is_generator = self.match(.star);
                var fname: ?[]const u8 = null;
                if (self.peek().kind == .ident) {
                    fname = self.advance().lexeme;
                }
                const params = try self.parseParamList();
                const prev_async = self.in_async;
                const prev_gen = self.in_generator;
                self.in_async = false;
                self.in_generator = is_generator;
                defer {
                    self.in_async = prev_async;
                    self.in_generator = prev_gen;
                }
                const body = try self.parseBlockStmts();
                break :blk try self.newExpr(.{
                    .func_expr = .{ .name = fname, .params = params, .body = body, .is_arrow = false, .is_async = false, .is_generator = is_generator },
                });
            },
            .kw_class => blk: {
                _ = self.advance();
                var cname: ?[]const u8 = null;
                if (self.peek().kind == .ident) {
                    cname = self.advance().lexeme;
                }
                var super_expr: ?*Expr = null;
                if (self.match(.kw_extends)) {
                    super_expr = try self.parseLeftHandSideExpr();
                }
                const methods = try self.parseClassMethods();
                break :blk try self.newExpr(.{
                    .class_expr = .{
                        .name = cname,
                        .super_expr = super_expr,
                        .methods = methods,
                    },
                });
            },
            else => error.InvalidSyntax,
        };
    }

    fn parseTemplateLiteral(self: *Parser) Error!*Expr {
        var quasis: std.ArrayListUnmanaged([]const u8) = .empty;
        var exprs: std.ArrayListUnmanaged(*Expr) = .empty;

        const head = self.advance();
        try quasis.append(self.alloc, head.lexeme);

        while (true) {
            try exprs.append(self.alloc, try self.parseExpr());
            const next_tok = self.advance();
            if (next_tok.kind == .template_middle) {
                try quasis.append(self.alloc, next_tok.lexeme);
            } else if (next_tok.kind == .template_tail) {
                try quasis.append(self.alloc, next_tok.lexeme);
                break;
            } else {
                return error.InvalidSyntax;
            }
        }
        return try self.newExpr(.{
            .template = .{
                .quasis = try quasis.toOwnedSlice(self.alloc),
                .exprs = try exprs.toOwnedSlice(self.alloc),
            },
        });
    }

    fn parseArrayLiteral(self: *Parser) Error!*Expr {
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
            try elems.append(self.alloc, .{ .expr = e, .is_spread = is_spread });
            if (!self.match(.comma)) break;
        }
        _ = try self.expect(.r_bracket);
        return try self.newExpr(.{ .array_lit = try elems.toOwnedSlice(self.alloc) });
    }

    fn parseObjectLiteral(self: *Parser) Error!*Expr {
        _ = self.advance(); // {
        var props: std.ArrayListUnmanaged(ObjectProp) = .empty;
        while (self.peek().kind != .r_brace and self.peek().kind != .eof) {
            if (self.match(.ellipsis)) {
                const spread_e = try self.parseAssignExpr();
                try props.append(self.alloc, .{ .spread = spread_e });
            } else if (self.match(.star)) {
                var key_e: *Expr = undefined;
                var mname: ?[]const u8 = null;
                if (self.match(.l_bracket)) {
                    key_e = try self.parseAssignExpr();
                    _ = try self.expect(.r_bracket);
                } else {
                    const kn = try self.parsePropNameIdent();
                    mname = kn;
                    key_e = try self.newExpr(.{ .string = kn });
                }
                const params = try self.parseParamList();
                const prev_async = self.in_async;
                const prev_gen = self.in_generator;
                self.in_async = false;
                self.in_generator = true;
                defer {
                    self.in_async = prev_async;
                    self.in_generator = prev_gen;
                }
                const body = try self.parseBlockStmts();
                const fn_e = try self.newExpr(.{
                    .func_expr = .{ .name = mname, .params = params, .body = body, .is_arrow = false, .is_async = false, .is_generator = true },
                });
                try props.append(self.alloc, .{ .key_val = .{ .key_expr = key_e, .val = fn_e } });
            } else if (self.peek().kind == .ident and
                std.mem.eql(u8, self.peek().lexeme, "async") and
                !self.peekAt(1).had_newline_before and
                self.peekAt(1).kind != .colon and
                self.peekAt(1).kind != .comma and
                self.peekAt(1).kind != .r_brace and
                self.peekAt(1).kind != .l_paren and
                self.peekAt(1).kind != .eq)
            {
                _ = self.advance(); // async
                const is_generator = self.match(.star);
                var key_e: *Expr = undefined;
                var mname: ?[]const u8 = null;
                if (self.match(.l_bracket)) {
                    key_e = try self.parseAssignExpr();
                    _ = try self.expect(.r_bracket);
                } else {
                    const kn = try self.parsePropNameIdent();
                    mname = kn;
                    key_e = try self.newExpr(.{ .string = kn });
                }
                const params = try self.parseParamList();
                const prev_async = self.in_async;
                const prev_gen = self.in_generator;
                self.in_async = true;
                self.in_generator = is_generator;
                defer {
                    self.in_async = prev_async;
                    self.in_generator = prev_gen;
                }
                const body = try self.parseBlockStmts();
                const fn_e = try self.newExpr(.{
                    .func_expr = .{ .name = mname, .params = params, .body = body, .is_arrow = false, .is_async = true, .is_generator = is_generator },
                });
                try props.append(self.alloc, .{ .key_val = .{ .key_expr = key_e, .val = fn_e } });
            } else if (self.match(.l_bracket)) {
                const key_e = try self.parseAssignExpr();
                _ = try self.expect(.r_bracket);
                if (self.peek().kind == .l_paren) {
                    const params = try self.parseParamList();
                    const prev_async = self.in_async;
                    self.in_async = false;
                    defer self.in_async = prev_async;
                    const body = try self.parseBlockStmts();
                    const fn_e = try self.newExpr(.{
                        .func_expr = .{ .name = null, .params = params, .body = body, .is_arrow = false, .is_async = false },
                    });
                    try props.append(self.alloc, .{ .key_val = .{ .key_expr = key_e, .val = fn_e } });
                } else {
                    _ = try self.expect(.colon);
                    const val_e = try self.parseAssignExpr();
                    try props.append(self.alloc, .{ .key_val = .{ .key_expr = key_e, .val = val_e } });
                }
            } else {
                const key_name = try self.parsePropNameIdent();
                const key_e = try self.newExpr(.{ .string = key_name });
                if (self.match(.colon)) {
                    const val_e = try self.parseAssignExpr();
                    try props.append(self.alloc, .{ .key_val = .{ .key_expr = key_e, .val = val_e } });
                } else if (self.peek().kind == .l_paren) {
                    const params = try self.parseParamList();
                    const prev_async = self.in_async;
                    self.in_async = false;
                    defer self.in_async = prev_async;
                    const body = try self.parseBlockStmts();
                    const fn_e = try self.newExpr(.{
                        .func_expr = .{ .name = key_name, .params = params, .body = body, .is_arrow = false, .is_async = false },
                    });
                    try props.append(self.alloc, .{ .key_val = .{ .key_expr = key_e, .val = fn_e } });
                } else if (self.match(.eq)) {
                    // Shorthand default `{ x = defaultExpr }` (valid in destructuring assignment LHS).
                    const def_e = try self.parseAssignExpr();
                    try props.append(self.alloc, .{ .shorthand_default = .{ .name = key_name, .default_val = def_e } });
                } else {
                    // Shorthand `{ x }`.
                    const val_e = try self.newExpr(.{ .ident = key_name });
                    try props.append(self.alloc, .{ .key_val = .{ .key_expr = key_e, .val = val_e } });
                }
            }
            if (!self.match(.comma)) break;
        }
        _ = try self.expect(.r_brace);
        return try self.newExpr(.{ .object_lit = try props.toOwnedSlice(self.alloc) });
    }
};
