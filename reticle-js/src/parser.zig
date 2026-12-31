//! Bounded ES2020+ recursive-descent / Pratt parser producing an arena-backed AST.

const std = @import("std");
const ast = @import("ast.zig");
const classes = @import("parser/classes.zig");
const expressions = @import("parser/expressions.zig");
const functions = @import("parser/functions.zig");
const lexer = @import("lexer.zig");
const literals = @import("parser/literals.zig");
const modules = @import("parser/modules.zig");
const patterns = @import("parser/patterns.zig");
const scopes = @import("parser/scopes.zig");
const statements = @import("parser/statements.zig");

const Expr = ast.Expr;
const FuncCtx = scopes.FuncCtx;
const Pattern = ast.Pattern;
pub const Problem = @import("problem.zig").Problem;
const PrivateScope = scopes.PrivateScope;
const Program = ast.Program;
const Scope = scopes.Scope;
const Stmt = ast.Stmt;

pub const Limits = struct {
    max_ast_nodes: usize = 1_000_000,
    /// Every statement, operand and pair of parentheses counts, so code needs several for what looks like one.
    max_depth: usize = 1024,
    /// Of the native stack, in bytes. The caller may itself be called by nested native code.
    max_stack: usize = 1 << 20,
    lexer: lexer.Limits = .{},
    /// Where to say what is wrong with code that is refused.
    problem: ?*Problem = null,
};

pub const Error = lexer.Error || error{
    TooManyAstNodes,
    MaxDepthExceeded,
};

pub const parseModule = modules.parse;

/// What a script can use because of where it is evaluated.
pub const Context = struct {
    is_strict: bool = false,
    new_target: bool = false,
    super_property: bool = false,
    super_call: bool = false,
    /// In the initializer of a field.
    no_arguments: bool = false,
    /// Undeclared private names are listed in the result, not rejected.
    lists_private_names: bool = false,
};

pub fn parse(allocator: std.mem.Allocator, src: []const u8, limits: Limits) Error!Program {
    return try parseIn(allocator, src, limits, .{});
}

/// Parse a script that is evaluated in the given context.
pub fn parseIn(allocator: std.mem.Allocator, src: []const u8, limits: Limits, context: Context) Error!Program {
    var arena = std.heap.ArenaAllocator.init(allocator);
    errdefer arena.deinit();
    const a = arena.allocator();

    var p = try startParser(a, src, limits);
    p.strict = context.is_strict;
    var ctx = FuncCtx{
        .new_target = context.new_target,
        .super_property = context.super_property,
        .super_call = context.super_call,
        .no_arguments = context.no_arguments,
    };
    p.ctx = &ctx;
    var privates = PrivateScope{ .parent = null };
    if (context.lists_private_names) p.private_scope = &privates;
    var scope = Scope{ .is_function = true, .allows_using = false };
    p.scope = &scope;
    const stmts = try p.parseProgram();
    return .{
        .arena = arena,
        .stmts = stmts,
        .is_strict = p.strict,
        .var_names = scope.vars.keys(),
        .private_uses = privates.uses.keys(),
        .source = src,
    };
}

fn startParser(a: std.mem.Allocator, src: []const u8, limits: Limits) Error!Parser {
    if (limits.problem) |problem| problem.* = .{};
    var lex = try lexer.Lexer.init(a, src, limits.lexer);
    return .{ .alloc = a, .tokens = try lex.tokenizeAll(), .limits = limits, .stack_base = @frameAddress() };
}

/// The text of a function made by `Function` or one of its relatives.
pub const FunctionText = struct {
    params: []const u8,
    body: []const u8,
    /// Both of them in a function expression.
    whole: []const u8,
    is_async: bool,
    is_generator: bool,
};

/// Parse a function given as text. The result has it as its only statement.
pub fn parseFunction(allocator: std.mem.Allocator, text: FunctionText, limits: Limits) Error!Program {
    var arena = std.heap.ArenaAllocator.init(allocator);
    errdefer arena.deinit();
    const a = arena.allocator();
    // Each part has to be complete by itself: neither can close what surrounds it.
    for ([_][]const u8{ text.params, text.body }, 0..) |part, i| {
        var p = try startParser(a, part, limits);
        p.in_async = text.is_async;
        p.in_generator = text.is_generator;
        var root = FuncCtx{};
        var ctx = FuncCtx{ .parent = &root, .is_function = true, .new_target = true };
        p.ctx = &ctx;
        var scope = Scope{ .is_function = true };
        p.scope = &scope;
        if (i == 0) try p.checkParams() else _ = try p.parseProgram();
    }
    var p = try startParser(a, text.whole, limits);
    var ctx = FuncCtx{};
    p.ctx = &ctx;
    var scope = Scope{ .is_function = true };
    p.scope = &scope;
    if (text.is_async) _ = p.advance();
    const func = try p.parseFuncExpr(text.is_async);
    _ = try p.expect(.eof);
    const stmts = try a.alloc(*Stmt, 1);
    stmts[0] = try p.newStmt(.{ .func_decl = func.func_expr });
    return .{ .arena = arena, .stmts = stmts, .source = text.whole };
}

pub const Parser = struct {
    alloc: std.mem.Allocator,
    tokens: []const lexer.Token,
    pos: usize = 0,
    limits: Limits,
    stack_base: usize,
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
    /// Functions and calls of `eval` so far: what can hold on to variables.
    closure_count: usize = 0,
    eval_count: usize = 0,
    /// Set for the code of a module.
    module: ?*modules.Collector = null,

    pub const isBindingName = scopes.isBindingName;
    pub const inStaticBlock = scopes.inStaticBlock;
    pub const expectBindingName = scopes.expectBindingName;
    pub const noteReference = scopes.noteReference;
    pub const thisCtx = scopes.thisCtx;
    pub const noteDirectEval = scopes.noteDirectEval;
    pub const noteThis = scopes.noteThis;
    pub const declareLexical = scopes.declareLexical;
    pub const declareVar = scopes.declareVar;
    pub const declarePattern = scopes.declarePattern;
    pub const declareParam = scopes.declareParam;

    pub const checkTarget = patterns.checkTarget;
    pub const noteRestComma = patterns.noteRestComma;
    pub const parsePattern = patterns.parsePattern;

    pub const canEndStmt = statements.canEndStmt;
    pub const parseProgram = statements.parseProgram;
    pub const parseDirectives = statements.parseDirectives;
    pub const atAsyncFunction = statements.atAsyncFunction;
    pub const parseBraced = statements.parseBraced;

    pub const checkParams = functions.checkParams;
    pub const parseFuncRest = functions.parseFuncRest;
    pub const startBefore = functions.startBefore;
    pub const parseFuncDecl = functions.parseFuncDecl;
    pub const parseFuncExpr = functions.parseFuncExpr;
    pub const parseArrow = functions.parseArrow;
    pub const isArrowAt = functions.isArrowAt;

    pub const parseMemberHead = classes.parseMemberHead;
    pub const parseMethod = classes.parseMethod;
    pub const parseClass = classes.parseClass;
    pub const parseClassDecl = classes.parseClassDecl;
    pub const parsePropName = classes.parsePropName;
    pub const parseMemberKey = classes.parseMemberKey;
    pub const parsePrivateName = classes.parsePrivateName;

    pub const parseExpr = expressions.parseExpr;
    pub const parseAssignExpr = expressions.parseAssignExpr;
    pub const parseLeftHandSideExpr = expressions.parseLeftHandSideExpr;
    pub const parseImportCall = expressions.parseImportCall;
    pub const noteNewTarget = expressions.noteNewTarget;

    pub const parsePrimary = literals.parsePrimary;
    pub const parseTemplateParts = literals.parseTemplateParts;

    pub fn enter(self: *Parser) Error!void {
        if (self.depth >= self.limits.max_depth or self.stack_base -| @frameAddress() > self.limits.max_stack) return error.MaxDepthExceeded;
        self.depth += 1;
    }

    pub fn leave(self: *Parser) void {
        self.depth -= 1;
    }

    fn countNode(self: *Parser) Error!void {
        if (self.node_count >= self.limits.max_ast_nodes) return error.TooManyAstNodes;
        self.node_count += 1;
    }

    pub fn newExpr(self: *Parser, e: Expr) Error!*Expr {
        try self.countNode();
        const ptr = try self.alloc.create(Expr);
        ptr.* = e;
        return ptr;
    }

    pub fn newStmt(self: *Parser, s: Stmt) Error!*Stmt {
        try self.countNode();
        const ptr = try self.alloc.create(Stmt);
        ptr.* = s;
        return ptr;
    }

    pub fn newPattern(self: *Parser, pat: Pattern) Error!*Pattern {
        try self.countNode();
        const ptr = try self.alloc.create(Pattern);
        ptr.* = pat;
        return ptr;
    }

    pub fn peek(self: *const Parser) lexer.Token {
        return self.tokens[self.pos];
    }

    pub fn peekAt(self: *const Parser, offset: usize) lexer.Token {
        if (self.pos + offset >= self.tokens.len) return self.tokens[self.tokens.len - 1];
        return self.tokens[self.pos + offset];
    }

    pub fn advance(self: *Parser) lexer.Token {
        const t = self.tokens[self.pos];
        if (t.kind != .eof) self.pos += 1;
        return t;
    }

    pub fn match(self: *Parser, kind: lexer.TokenKind) bool {
        if (self.peek().kind == kind) {
            _ = self.advance();
            return true;
        }
        return false;
    }

    pub fn expect(self: *Parser, kind: lexer.TokenKind) Error!lexer.Token {
        if (self.peek().kind != kind) return self.unexpected();
        return self.advance();
    }

    /// Refuses the code because of the next token.
    pub fn unexpected(self: *const Parser) Error {
        const tok = self.peek();
        return switch (tok.kind) {
            .eof => self.refuse("Unexpected end of input{s}", ""),
            .number, .bigint => self.refuse("Unexpected number{s}", ""),
            .string => self.refuse("Unexpected string{s}", ""),
            .template_no_sub, .template_head => self.refuse("Unexpected template string{s}", ""),
            .ident => self.refuse("Unexpected identifier '{s}'", tok.lexeme),
            .escaped_keyword => self.refuse("Keyword must not contain escaped characters{s}", ""),
            else => self.refuse("Unexpected token '{s}'", tok.lexeme),
        };
    }

    /// Refuses the code with a message that has one place for `name`.
    pub fn refuse(self: *const Parser, comptime format: []const u8, name: []const u8) Error {
        if (self.limits.problem) |problem| problem.say(format, name);
        return error.InvalidSyntax;
    }

    pub fn consumeSemicolon(self: *Parser) Error!void {
        if (!self.match(.semicolon) and !self.canEndStmt()) return self.unexpected();
    }

    pub fn atWord(self: *const Parser, word: []const u8) bool {
        const tok = self.peek();
        return tok.kind == .ident and !tok.escaped and std.mem.eql(u8, tok.lexeme, word);
    }
};
