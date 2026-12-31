const std = @import("std");
const ast = @import("../ast.zig");
const parser = @import("../parser.zig");
const scopes = @import("scopes.zig");

const Error = parser.Error;
const Expr = ast.Expr;
const Parser = parser.Parser;
const Pattern = ast.Pattern;
const Scope = scopes.Scope;
const Stmt = ast.Stmt;
const SwitchCase = ast.SwitchCase;
const VarDecl = ast.VarDecl;
const VarKind = ast.VarKind;

pub fn canEndStmt(self: *const Parser) bool {
    const t = self.peek();
    return t.kind == .semicolon or t.kind == .r_brace or t.kind == .eof or t.had_newline_before;
}

pub fn parseProgram(self: *Parser) Error![]*Stmt {
    var list: std.ArrayListUnmanaged(*Stmt) = .empty;
    try self.parseDirectives(true);
    while (self.peek().kind != .eof) {
        const st = try parseStmt(self);
        try list.append(self.alloc, st);
    }
    return try list.toOwnedSlice(self.alloc);
}

/// Look for `"use strict"` among the leading string statements.
pub fn parseDirectives(self: *Parser, simple_params: bool) Error!void {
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
    const body = try parseSubStmt(self, allow_function);
    var inner: *const Stmt = body;
    while (inner.* == .labeled) inner = inner.labeled.body;
    if (inner != body and inner.* == .func_decl) return error.InvalidSyntax;
    return body;
}

fn parseSubStmt(self: *Parser, allow_function: bool) Error!*Stmt {
    switch (self.peek().kind) {
        .kw_const, .kw_class => return error.InvalidSyntax,
        .kw_function => if (!allow_function or self.strict or self.peekAt(1).kind == .star) return error.InvalidSyntax,
        .kw_let => if (startsLetDecl(self)) {
            if (self.strict or self.peekAt(1).kind == .l_bracket or !self.peekAt(1).had_newline_before) return error.InvalidSyntax;
            // A variable of that name, and a line end in place of a semicolon.
            return try parseExprStmt(self);
        },
        .ident => if (self.atAsyncFunction() or usingKind(self) != null) return error.InvalidSyntax,
        else => {},
    }
    return try parseStmt(self);
}

pub fn atAsyncFunction(self: *const Parser) bool {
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

/// The kind of declaration that begins with `using` or `await using`, if one does. Both are
/// only that before a name on the same line.
fn usingKind(self: *Parser) ?VarKind {
    const is_await = self.in_async and self.atWord("await");
    const word = self.peekAt(@intFromBool(is_await));
    if (word.kind != .ident or word.escaped or !std.mem.eql(u8, word.lexeme, "using")) return null;
    if (is_await and word.had_newline_before) return null;
    const name = self.peekAt(@as(usize, 1) + @intFromBool(is_await));
    if (name.had_newline_before or !self.isBindingName(name)) return null;
    return if (is_await) .await_using_kind else .using_kind;
}

/// Skip the words before the names of a declaration.
fn skipKind(self: *Parser, kind: VarKind) void {
    _ = self.advance();
    if (kind != .await_using_kind) return;
    _ = self.advance();
    self.suspend_count += 1;
}

pub fn parseStmt(self: *Parser) Error!*Stmt {
    try self.enter();
    defer self.leave();

    if (self.peekAt(1).kind == .colon and self.isBindingName(self.peek())) {
        const label = self.advance().lexeme;
        _ = self.advance(); // :
        const body = try parseSubStmt(self, true);
        return try self.newStmt(.{ .labeled = .{ .label = label, .body = body } });
    }
    return switch (self.peek().kind) {
        .semicolon => blk: {
            _ = self.advance();
            break :blk try self.newStmt(.empty);
        },
        .l_brace => try parseBlockStmt(self),
        .kw_let => if (startsLetDecl(self))
            try parseVarDeclStmt(self, .let_kind)
        else
            try parseExprStmt(self),
        .kw_const => try parseVarDeclStmt(self, .const_kind),
        .kw_var => try parseVarDeclStmt(self, .var_kind),
        .kw_if => try parseIfStmt(self),
        .kw_while => try parseWhileStmt(self),
        .kw_do => try parseDoWhileStmt(self),
        .kw_for => try parseForStmt(self),
        .kw_switch => try parseSwitchStmt(self),
        .kw_break => blk: {
            _ = self.advance();
            const label = parseJumpLabel(self);
            try self.consumeSemicolon();
            break :blk try self.newStmt(.{ .break_stmt = label });
        },
        .kw_continue => blk: {
            _ = self.advance();
            const label = parseJumpLabel(self);
            try self.consumeSemicolon();
            break :blk try self.newStmt(.{ .continue_stmt = label });
        },
        .kw_return => blk: {
            if (!self.ctx.is_function or self.inStaticBlock()) return self.refuse("Illegal return statement{s}", "");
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
            if (self.peek().had_newline_before) return self.refuse("Illegal newline after throw{s}", "");
            const val = try self.parseExpr();
            try self.consumeSemicolon();
            break :blk try self.newStmt(.{ .throw_stmt = val });
        },
        .kw_try => try parseTryStmt(self),
        .kw_function => try self.parseFuncDecl(false),
        .kw_class => try self.parseClassDecl(),
        else => if (self.atWord("with")) try parseWithStmt(self) else if (self.atWord("debugger")) blk: {
            _ = self.advance();
            try self.consumeSemicolon();
            break :blk try self.newStmt(.empty);
        } else if (self.atAsyncFunction()) blk: {
            _ = self.advance();
            break :blk try self.parseFuncDecl(true);
        } else if (usingKind(self)) |kind| blk: {
            if (!self.scope.allows_using) return self.refuse("A using declaration must be in a block, a function or a module{s}", "");
            break :blk try parseVarDeclStmt(self, kind);
        } else try parseExprStmt(self),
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
    return try parseCatchBlock(self, null);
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

pub fn parseBraced(self: *Parser) Error![]*Stmt {
    const saved_in = self.no_in;
    self.no_in = false;
    defer self.no_in = saved_in;
    _ = try self.expect(.l_brace);
    var list: std.ArrayListUnmanaged(*Stmt) = .empty;
    while (self.peek().kind != .r_brace and self.peek().kind != .eof) {
        try list.append(self.alloc, try parseStmt(self));
    }
    _ = try self.expect(.r_brace);
    return try list.toOwnedSlice(self.alloc);
}

fn parseBlockStmt(self: *Parser) Error!*Stmt {
    const stmts = try parseBlockStmts(self);
    return try self.newStmt(.{ .block = stmts });
}

fn parseVarDeclStmt(self: *Parser, kind: VarKind) Error!*Stmt {
    skipKind(self, kind);
    const stmt = try parseVarDecls(self, kind, try parseDeclared(self, kind));
    try self.consumeSemicolon();
    return stmt;
}

fn parseDeclared(self: *Parser, kind: VarKind) Error!*Pattern {
    return if (kind.isUsing()) try self.newPattern(.{ .ident = try self.expectBindingName() }) else try self.parsePattern();
}

/// The declarations after `first`, the pattern of the first one, and its value.
fn parseVarDecls(self: *Parser, kind: VarKind, first: *Pattern) Error!*Stmt {
    var decls: std.ArrayListUnmanaged(VarDecl) = .empty;
    var next: ?*Pattern = first;
    while (true) {
        const pat = next orelse try parseDeclared(self, kind);
        next = null;
        var init_expr: ?*Expr = null;
        if (self.match(.eq)) {
            init_expr = try self.parseAssignExpr();
        } else if (pat.* != .ident) {
            return self.refuse("Missing initializer in destructuring declaration{s}", "");
        } else if (kind == .const_kind) {
            return self.refuse("Missing initializer in const declaration{s}", "");
        } else if (kind.isUsing()) {
            return self.refuse("Missing initializer in using declaration{s}", "");
        }
        try self.declarePattern(pat, kind);
        try decls.append(self.alloc, .{ .pattern = pat, .init = init_expr });
        if (!self.match(.comma)) break;
    }
    return try self.newStmt(.{
        .var_decl = .{ .kind = kind, .decls = try decls.toOwnedSlice(self.alloc) },
    });
}

/// A chain of `else if` is no nesting, however long it is. Minified code has some of hundreds.
fn parseIfStmt(self: *Parser) Error!*Stmt {
    var first: ?*Stmt = null;
    var place: *?*Stmt = &first;
    while (true) {
        _ = self.advance(); // if
        _ = try self.expect(.l_paren);
        const cond = try self.parseExpr();
        _ = try self.expect(.r_paren);
        const then_b = try parseBody(self, true);
        const stmt = try self.newStmt(.{ .if_stmt = .{ .cond = cond, .then_branch = then_b, .else_branch = null } });
        place.* = stmt;
        if (!self.match(.kw_else)) break;
        place = &stmt.if_stmt.else_branch;
        if (self.peek().kind != .kw_if) {
            place.* = try parseBody(self, true);
            break;
        }
    }
    return first.?;
}

fn parseWhileStmt(self: *Parser) Error!*Stmt {
    _ = self.advance(); // while
    _ = try self.expect(.l_paren);
    const cond = try self.parseExpr();
    _ = try self.expect(.r_paren);
    const body = try parseBody(self, false);
    return try self.newStmt(.{ .while_stmt = .{ .cond = cond, .body = body } });
}

fn parseWithStmt(self: *Parser) Error!*Stmt {
    if (self.strict) return error.InvalidSyntax;
    _ = self.advance(); // with
    _ = try self.expect(.l_paren);
    const object = try self.parseExpr();
    _ = try self.expect(.r_paren);
    const body = try parseBody(self, false);
    return try self.newStmt(.{ .with_stmt = .{ .object = object, .body = body } });
}

fn parseDoWhileStmt(self: *Parser) Error!*Stmt {
    _ = self.advance(); // do
    const body = try parseBody(self, false);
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
    if (self.in_async and self.atWord("await")) {
        _ = self.advance();
        is_await = true;
        self.suspend_count += 1;
    }
    _ = try self.expect(.l_paren);

    // The head has names of its own, seen by the whole statement.
    var scope = Scope{ .parent = self.scope };
    self.scope = &scope;
    defer self.scope = scope.parent.?;
    const closures_before = self.closure_count;

    const decl_kind: ?VarKind = switch (self.peek().kind) {
        .kw_let => if (startsLetDecl(self) and !(self.peekAt(1).kind == .kw_of and self.peekAt(2).kind != .kw_of and self.peekAt(2).kind != .eq and self.peekAt(2).kind != .semicolon and self.peekAt(2).kind != .kw_in)) .let_kind else null,
        .kw_const => .const_kind,
        .kw_var => .var_kind,
        // In `for (using of` it is a variable, unless `of` gets a value.
        else => if (usingKind(self)) |kind| if (kind == .using_kind and self.peekAt(1).kind == .kw_of and self.peekAt(2).kind != .eq) null else kind else null,
    };
    var init_stmt: ?*Stmt = null;
    if (decl_kind) |kind| {
        skipKind(self, kind);
        const pat = try parseDeclared(self, kind);
        if (self.peek().kind == .kw_of or (!is_await and !kind.isUsing() and self.peek().kind == .kw_in)) {
            try self.declarePattern(pat, kind);
            return try parseForEach(self, .{ .kind = kind, .pattern = pat, .iter = undefined, .body = undefined, .is_in = false, .is_await = is_await });
        }
        if (is_await) return error.InvalidSyntax;
        self.no_in = true;
        defer self.no_in = false;
        init_stmt = try parseVarDecls(self, kind, pat);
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
            return try parseForEach(self, .{ .kind = null, .pattern = undefined, .target = e, .iter = undefined, .body = undefined, .is_in = false, .is_await = is_await });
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
    const body = try parseBody(self, false);
    return try self.newStmt(.{
        .for_stmt = .{ .init = init_stmt, .cond = cond, .update = update, .body = body, .has_closures = self.closure_count != closures_before },
    });
}

/// The rest of a `for` statement over `of` or `in`.
fn parseForEach(self: *Parser, head: @FieldType(Stmt, "for_of_stmt")) Error!*Stmt {
    var loop = head;
    loop.is_in = self.advance().kind == .kw_in;
    loop.iter = if (loop.is_in) try self.parseExpr() else try self.parseAssignExpr();
    _ = try self.expect(.r_paren);
    loop.body = try parseBody(self, false);
    return try self.newStmt(.{ .for_of_stmt = loop });
}

fn parseSwitchStmt(self: *Parser) Error!*Stmt {
    _ = self.advance(); // switch
    _ = try self.expect(.l_paren);
    const disc = try self.parseExpr();
    _ = try self.expect(.r_paren);
    _ = try self.expect(.l_brace);
    var scope = Scope{ .parent = self.scope, .allows_using = false };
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
            if (has_default) return self.refuse("More than one default clause in switch statement{s}", "");
            has_default = true;
            _ = try self.expect(.colon);
        } else {
            return self.unexpected();
        }
        var body: std.ArrayListUnmanaged(*Stmt) = .empty;
        while (self.peek().kind != .kw_case and
            self.peek().kind != .kw_default and
            self.peek().kind != .r_brace and
            self.peek().kind != .eof)
        {
            try body.append(self.alloc, try parseStmt(self));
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
    const try_block = try parseBlockStmts(self);
    var catch_param: ?*Pattern = null;
    var catch_block: ?[]*Stmt = null;
    var finally_block: ?[]*Stmt = null;

    if (self.match(.kw_catch)) {
        if (self.match(.l_paren)) {
            catch_param = try self.parsePattern();
            _ = try self.expect(.r_paren);
        }
        catch_block = try parseCatchBlock(self, catch_param);
    }
    if (self.match(.kw_finally)) {
        finally_block = try parseBlockStmts(self);
    }
    if (catch_block == null and finally_block == null) return self.refuse("Missing catch or finally after try{s}", "");
    return try self.newStmt(.{
        .try_stmt = .{
            .block = try_block,
            .catch_param = catch_param,
            .catch_block = catch_block,
            .finally_block = finally_block,
        },
    });
}
