const std = @import("std");
const ast = @import("../ast.zig");
const bigint = @import("../bigint.zig");
const lexer = @import("../lexer.zig");
const parser = @import("../parser.zig");
const scopes = @import("scopes.zig");
const value = @import("../value.zig");

const Class = ast.Class;
const ClassElem = ast.ClassElem;
const Error = parser.Error;
const Expr = ast.Expr;
const Func = ast.Func;
const FuncCtx = scopes.FuncCtx;
const Parser = parser.Parser;
const PrivateName = scopes.PrivateName;
const PrivateScope = scopes.PrivateScope;
const PropKey = ast.PropKey;
const Scope = scopes.Scope;
const Stmt = ast.Stmt;

/// What comes before the parameters or value of a member of a class or object.
const MemberHead = struct {
    key: PropKey,
    is_async: bool = false,
    is_generator: bool = false,
    kind: enum { plain, getter, setter } = .plain,
    source_start: u32,
};

pub fn parseMemberHead(self: *Parser) Error!MemberHead {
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
    head.key = try parsePropKey(self);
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

pub fn parseMethod(self: *Parser, head: MemberHead, ctx: FuncCtx) Error!*Func {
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
        const elem = try parseClassElem(self, class, &privates);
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
        return .{ .kind = .static_block, .is_static = true, .func = try parseStaticBlock(self) };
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
    self.closure_count += 1;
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
pub fn parseClass(self: *Parser, needs_name: bool) Error!*Class {
    const outer_strict = self.strict;
    self.strict = true;
    defer self.strict = outer_strict;
    self.closure_count += 1;
    const class = try self.alloc.create(Class);
    class.* = .{ .name = null, .super_expr = null, .elems = &.{}, .source_start = self.startBefore(1) };
    if (needs_name or (self.peek().kind != .l_brace and self.peek().kind != .kw_extends)) {
        class.name = try self.expectBindingName();
    }
    if (self.match(.kw_extends)) class.super_expr = try self.parseLeftHandSideExpr();
    try parseClassBody(self, class);
    class.source_end = self.tokens[self.pos - 1].end;
    return class;
}

pub fn parseClassDecl(self: *Parser) Error!*Stmt {
    _ = self.advance(); // class
    const class = try self.parseClass(true);
    try self.declareLexical(class.name.?, false);
    return try self.newStmt(.{ .class_decl = class });
}

/// The name of a property that is written out.
pub fn parsePropName(self: *Parser) Error![]const u8 {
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
        else => return try parseIdentName(self),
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
pub fn parseMemberKey(self: *Parser) Error!*Expr {
    if (self.peek().kind == .private_name) return try self.parsePrivateName();
    return try self.newExpr(.{ .string = try parseIdentName(self) });
}

pub fn parsePrivateName(self: *Parser) Error!*Expr {
    const name = self.advance().lexeme;
    const scope = self.private_scope orelse return error.InvalidSyntax;
    try scope.uses.put(self.alloc, name, {});
    return try self.newExpr(.{ .private_name = name });
}
