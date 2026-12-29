const std = @import("std");
const ast = @import("../ast.zig");
const lexer = @import("../lexer.zig");
const parser = @import("../parser.zig");
const scopes = @import("scopes.zig");

const Error = parser.Error;
const Expr = ast.Expr;
const Func = ast.Func;
const FuncCtx = scopes.FuncCtx;
const Param = ast.Param;
const Parser = parser.Parser;
const Scope = scopes.Scope;
const Stmt = ast.Stmt;

fn parseParamList(self: *Parser) Error![]Param {
    const at = self.pos;
    const params = try parseParams(self);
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
    return try parseParamsUntil(self, .r_paren);
}

/// Reject text that is not a list of parameters by itself.
pub fn checkParams(self: *Parser) Error!void {
    _ = try parseParamsUntil(self, .eof);
}

fn parseParamsUntil(self: *Parser, end: lexer.TokenKind) Error![]Param {
    var params: std.ArrayListUnmanaged(Param) = .empty;
    while (self.peek().kind != end and self.peek().kind != .eof) {
        const is_rest = self.match(.ellipsis);
        const pat = try self.parsePattern();
        var def: ?*Expr = null;
        if (!is_rest and self.match(.eq)) {
            def = try self.parseAssignExpr();
        }
        try params.append(self.alloc, .{ .pattern = pat, .default_val = def, .is_rest = is_rest });
        if (is_rest or !self.match(.comma)) break;
    }
    _ = try self.expect(end);
    return try params.toOwnedSlice(self.alloc);
}

/// Parse the parameters and body of `func`, whose name and form are set.
pub fn parseFuncRest(self: *Parser, func: Func, ctx_in: FuncCtx) Error!*Func {
    return try parseFuncFrom(self, func, ctx_in, null);
}

fn isSimple(params: []const Param) bool {
    for (params) |p| if (p.is_rest or p.default_val != null or p.pattern.* != .ident) return false;
    return true;
}

/// `single_param` is the name before `=>` of an arrow function without parentheses.
fn parseFuncFrom(self: *Parser, func: Func, ctx_in: FuncCtx, single_param: ?[]const u8) Error!*Func {
    self.closure_count += 1;
    const outer_counts = .{ self.closure_count, self.eval_count };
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
        ctx.in_params = true;
        out.params = try parseParamList(self);
        ctx.in_params = false;
    }
    if (self.suspend_count != outer_suspends) return error.InvalidSyntax;
    out.params_have_closures = self.closure_count != outer_counts[0];
    out.params_have_eval = self.eval_count != outer_counts[1];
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
    if (self.strict and func.name.len > 0 and !func.is_method and !func.is_class and scopes.isRestricted(func.name)) return error.InvalidSyntax;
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
    out.has_eval = ctx.has_eval;
    out.var_names = scope.vars.keys();
    const ptr = try self.alloc.create(Func);
    ptr.* = out;
    return ptr;
}

/// The start of the token `back` places ago.
pub fn startBefore(self: *const Parser, back: usize) u32 {
    return self.tokens[self.pos - back].start;
}

pub fn parseFuncDecl(self: *Parser, is_async: bool) Error!*Stmt {
    const start = self.startBefore(@intFromBool(is_async));
    _ = self.advance(); // function
    const is_generator = self.match(.star);
    const name = try self.expectBindingName();
    // At the top of a module they are like `let`.
    const is_var = self.scope.is_function and (self.module == null or self.scope.parent != null);
    if (is_var) try self.declareVar(name) else try self.declareLexical(name, !is_async and !is_generator);
    const func = try self.parseFuncRest(.{ .name = name, .is_async = is_async, .is_generator = is_generator, .source_start = start }, .{});
    return try self.newStmt(.{ .func_decl = func });
}

pub fn parseFuncExpr(self: *Parser, is_async: bool) Error!*Expr {
    const start = self.startBefore(@intFromBool(is_async));
    _ = try self.expect(.kw_function);
    const is_generator = self.match(.star);
    var name: []const u8 = "";
    if (self.peek().kind != .l_paren) {
        // The name belongs to the function itself.
        const saved = .{ self.in_async, self.in_generator, self.ctx };
        defer self.in_async, self.in_generator, self.ctx = saved;
        var own = FuncCtx{ .parent = self.ctx };
        self.ctx = &own;
        self.in_async = is_async;
        self.in_generator = is_generator;
        name = try self.expectBindingName();
    }
    const func = try self.parseFuncRest(.{ .name = name, .is_async = is_async, .is_generator = is_generator, .source_start = start }, .{});
    return try self.newExpr(.{ .func_expr = func });
}

pub fn parseArrow(self: *Parser, is_async: bool, single_param: ?[]const u8) Error!*Expr {
    const outer = self.ctx;
    const start = self.startBefore(@as(usize, @intFromBool(is_async)) + @intFromBool(single_param != null));
    const func = try parseFuncFrom(self, .{ .is_arrow = true, .is_async = is_async, .source_start = start }, .{
        .super_property = outer.super_property,
        .super_call = outer.super_call,
        .new_target = outer.new_target,
    }, single_param);
    return try self.newExpr(.{ .func_expr = func });
}

/// Whether the parentheses at token `at` are the parameters of an arrow function.
pub fn isArrowAt(self: *const Parser, at: usize) bool {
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
