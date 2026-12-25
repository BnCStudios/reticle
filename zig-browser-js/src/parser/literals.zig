const std = @import("std");
const ast = @import("../ast.zig");
const modules = @import("modules.zig");
const parser = @import("../parser.zig");
const regexp = @import("../regexp.zig");

const ArrayElem = ast.ArrayElem;
const Error = parser.Error;
const Expr = ast.Expr;
const ObjectProp = ast.ObjectProp;
const Parser = parser.Parser;

pub fn parsePrimary(self: *Parser) Error!*Expr {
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
                // One that is too large throws when it is reached.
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
        .template_head => try parseTemplateLiteral(self),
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
            self.noteThis();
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
            self.noteThis();
            break :blk try self.newExpr(.super_expr);
        },
        .ident, .kw_of, .kw_let, .kw_static => blk: {
            if (modules.atImportMeta(self)) break :blk try modules.parseImportMeta(self);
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
        .l_bracket => try parseArrayLiteral(self),
        .l_brace => try parseObjectLiteral(self),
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
pub fn parseTemplateParts(self: *Parser, tagged: bool) Error!TemplateParts {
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
        var prop = try parseObjectProp(self);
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
