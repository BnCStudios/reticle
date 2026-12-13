//! Source binding for one literal, single-line value on the ordinary HTML
//! form surface. Call with the strict source-backed DOM and its own indexed
//! attributes. No DOM mutation, layout, events, or transport authority.
const std = @import("std");

pub const max_value_bytes = 256;
const max_token_bytes = 64;

pub const Proof = struct {
    document_sha256: [32]u8,
    input_id: []const u8,
    value: []const u8,
};

/// Returns the original parser node index, not an action capability.
pub fn bind(proof: Proof, source: []const u8, doc: anytype, indexes: anytype) !u16 {
    if (!token(proof.input_id)) return error.InvalidOwnedFormValueId;
    if (!literalValue(proof.value)) return error.InvalidOwnedFormValue;
    var digest: [32]u8 = undefined;
    std.crypto.hash.sha2.Sha256.hash(source, &digest, .{});
    if (!std.mem.eql(u8, &digest, &proof.document_sha256)) return error.OwnedFormValueDocumentMismatch;
    if (doc.nodes.len != indexes.len) return error.UnsupportedOwnedFormValueBinding;

    var input_index: ?u16 = null;
    var label_index: ?u16 = null;
    for (doc.nodes, indexes, 0..) |node, row, i| {
        if (node.kind != .element) continue;
        const element = row.element orelse return error.UnsupportedOwnedFormValueBinding;
        if (attr(element.attributes, "id")) |id| {
            if (std.mem.eql(u8, id, proof.input_id)) {
                if (input_index != null or !std.mem.eql(u8, row.attrs.id orelse "", proof.input_id) or
                    !sourceElement(source, node, element, "input") or !plainTextInput(element))
                    return error.UnsupportedOwnedFormValueBinding;
                input_index = std.math.cast(u16, i) orelse return error.UnsupportedOwnedFormValueBinding;
            }
        }
        if (eq(node.value, "label")) {
            if (attr(element.attributes, "for")) |target| {
                if (!std.mem.eql(u8, target, proof.input_id)) continue;
                if (label_index != null or !sourceElement(source, node, element, "label"))
                    return error.UnsupportedOwnedFormValueBinding;
                label_index = std.math.cast(u16, i) orelse return error.UnsupportedOwnedFormValueBinding;
            }
        }
    }

    const input = input_index orelse return error.UnsupportedOwnedFormValueBinding;
    const label = label_index orelse return error.UnsupportedOwnedFormValueBinding;
    const form = try parent(doc, input);
    if (try parent(doc, label) != form) return error.UnsupportedOwnedFormValueBinding;
    if (!sourceElement(source, doc.nodes[form], indexes[form].element orelse return error.UnsupportedOwnedFormValueBinding, "form"))
        return error.UnsupportedOwnedFormValueBinding;
    const body = try parent(doc, form);
    if (!sourceElement(source, doc.nodes[body], indexes[body].element orelse return error.UnsupportedOwnedFormValueBinding, "body"))
        return error.UnsupportedOwnedFormValueBinding;
    const html = try parent(doc, body);
    if (doc.nodes[html].parent != null or
        !sourceElement(source, doc.nodes[html], indexes[html].element orelse return error.UnsupportedOwnedFormValueBinding, "html"))
        return error.UnsupportedOwnedFormValueBinding;

    try verifySurface(source, doc, indexes, .{
        .input = input,
        .label = label,
        .form = form,
        .body = body,
        .html = html,
    });
    return input;
}

const Surface = struct { input: u16, label: u16, form: u16, body: u16, html: u16 };

fn verifySurface(source: []const u8, doc: anytype, indexes: anytype, scope: Surface) !void {
    var head: ?u16 = null;
    var submit: ?u16 = null;
    var title: ?u16 = null;
    for (doc.nodes, indexes, 0..) |node, row, i| {
        if (i == scope.input or i == scope.label or i == scope.form or i == scope.body or i == scope.html)
            continue;
        if (node.kind == .text) {
            if (node.parent == scope.label or (submit != null and node.parent == submit) or
                (title != null and node.parent == title))
                continue;
            if (std.mem.trim(u8, node.value, " \t\r\n\x0c").len == 0) continue;
            return error.UnsupportedOwnedFormValueBinding;
        }
        const element = row.element orelse return error.UnsupportedOwnedFormValueBinding;
        if (head == null and node.parent == scope.html and sourceElement(source, node, element, "head")) {
            head = std.math.cast(u16, i) orelse return error.UnsupportedOwnedFormValueBinding;
            continue;
        }
        if (head != null and node.parent == head) {
            if (sourceElement(source, node, element, "link") and
                eq(attr(element.attributes, "rel") orelse "", "stylesheet") and attr(element.attributes, "href") != null)
                continue;
            if (sourceElement(source, node, element, "meta") and element.attributes.len == 1 and
                eq(attr(element.attributes, "charset") orelse "", "utf-8"))
                continue;
            if (title == null and sourceElement(source, node, element, "title")) {
                title = std.math.cast(u16, i) orelse return error.UnsupportedOwnedFormValueBinding;
                continue;
            }
        }
        if (submit == null and node.parent == scope.form and sourceElement(source, node, element, "button") and
            plainSubmit(element))
        {
            submit = std.math.cast(u16, i) orelse return error.UnsupportedOwnedFormValueBinding;
            continue;
        }
        return error.UnsupportedOwnedFormValueBinding;
    }
    if (submit == null) return error.UnsupportedOwnedFormValueBinding;
}

fn plainSubmit(element: anytype) bool {
    if (element.html_type_values != .folded or !eq(attr(element.attributes, "type") orelse "", "submit"))
        return false;
    for (element.attributes) |item| {
        const key = item.name;
        if (eq(key, "id") or eq(key, "type") or eq(key, "name") or eq(key, "class") or eq(key, "value"))
            continue;
        return false;
    }
    return true;
}

fn eq(left: []const u8, right: []const u8) bool {
    return std.ascii.eqlIgnoreCase(left, right);
}

fn attr(attributes: anytype, key: []const u8) ?[]const u8 {
    for (attributes) |item| {
        if (eq(item.name, key)) return item.value;
    }
    return null;
}

fn token(value: []const u8) bool {
    if (value.len == 0 or value.len > max_token_bytes) return false;
    for (value) |byte| {
        if (!std.ascii.isAlphanumeric(byte) and byte != '-' and byte != '_') return false;
    }
    return true;
}

fn literalValue(value: []const u8) bool {
    if (value.len > max_value_bytes or !std.unicode.utf8ValidateSlice(value)) return false;
    var offset: usize = 0;
    while (offset < value.len) {
        const len = std.unicode.utf8ByteSequenceLength(value[offset]) catch return false;
        if (len > value.len - offset) return false;
        const scalar = std.unicode.utf8Decode(value[offset..][0..len]) catch return false;
        switch (scalar) {
            // C0 and C1 controls, Unicode line/paragraph separators, and
            // directional embedding, override, and isolation controls.
            0...0x1f, 0x7f...0x9f, 0x061c, 0x200e...0x200f, 0x2028...0x202e, 0x2066...0x2069 => return false,
            else => {},
        }
        offset += len;
    }
    return true;
}

fn plainTextInput(element: anytype) bool {
    if (element.html_type_values != .folded or !eq(attr(element.attributes, "type") orelse "", "text") or
        !token(attr(element.attributes, "name") orelse ""))
        return false;
    for (element.attributes) |item| {
        const key = item.name;
        if (eq(key, "id") or eq(key, "type") or eq(key, "name") or eq(key, "class") or eq(key, "required")) continue;
        if (eq(key, "value") and item.value.len == 0) continue;
        // No disabled/readonly, external form owner, or overrides of the
        // source or live value. This is an explicit attribute profile.
        return false;
    }
    return true;
}

fn parent(doc: anytype, child: u16) !u16 {
    const index = doc.nodes[child].parent orelse return error.UnsupportedOwnedFormValueBinding;
    if (index >= child) return error.UnsupportedOwnedFormValueBinding;
    return index;
}

fn sourceElement(source: []const u8, node: anytype, element: anytype, tag: []const u8) bool {
    if (node.kind != .element or !eq(node.value, tag) or !eq(element.tag, tag) or element.xml_names or
        !element.relational_tree_complete or attr(element.attributes, "hidden") != null or
        attr(element.attributes, "inert") != null or attr(element.attributes, "aria-hidden") != null)
        return false;
    const base = @intFromPtr(source.ptr);
    const address = @intFromPtr(node.value.ptr);
    if (address <= base) return false;
    const start = address - base;
    if (start >= source.len or node.value.len >= source.len - start or source[start - 1] != '<')
        return false;
    return switch (source[start + node.value.len]) {
        ' ', '\t', '\r', '\n', '\x0c', '/', '>' => true,
        else => false,
    };
}

test "live value keeps literal UTF-8 bytes, rejects controls, breaks and excess" {
    const too_long: [max_value_bytes + 1]u8 = @splat('a');
    try std.testing.expect(literalValue(""));
    try std.testing.expect(literalValue("  café &amp; tea+?  "));
    for ([_][]const u8{ "\x00", "\x7f", "\xc2\x85", "\xe2\x80\xa8", "\xe2\x80\xae", "\xff", "\r", "\n", "\t", &too_long }) |value| {
        try std.testing.expect(!literalValue(value));
    }
    try std.testing.expect(token("query_1-A"));
    try std.testing.expect(!token("query 1"));
}

test "only the authenticated direct input and its matching label bind" {
    const A = struct { name: []const u8, value: []const u8 };
    const E = struct {
        tag: []const u8,
        attributes: []const A = &.{},
        xml_names: bool = false,
        relational_tree_complete: bool = true,
        html_type_values: enum { folded, unknown } = .folded,
    };
    const Row = struct {
        element: ?E,
        attrs: struct { id: ?[]const u8 = null } = .{},
    };
    const N = struct { kind: enum { element, text }, parent: ?u16, value: []const u8 };
    const source = "<html><body><form><label for='query'></label><input id='query' type='text' name='q'><button type='submit'></button></form></body></html>";
    const names = [_][]const u8{ "html", "body", "form", "label", "input", "button" };
    var nodes: [names.len]N = undefined;
    for (names, 0..) |name, i| {
        const start = std.mem.indexOf(u8, source, name).?;
        nodes[i] = .{ .kind = .element, .parent = if (i == 0) null else @intCast(@min(i - 1, 2)), .value = source[start..][0..name.len] };
    }
    const input = [_]A{ .{ .name = "id", .value = "query" }, .{ .name = "type", .value = "text" }, .{ .name = "name", .value = "q" } };
    var rows = [_]Row{
        .{ .element = .{ .tag = "html" } },
        .{ .element = .{ .tag = "body" } },
        .{ .element = .{ .tag = "form" } },
        .{ .element = .{ .tag = "label", .attributes = &.{.{ .name = "for", .value = "query" }} } },
        .{ .element = .{ .tag = "input", .attributes = &input }, .attrs = .{ .id = "query" } },
        .{ .element = .{ .tag = "button", .attributes = &.{.{ .name = "type", .value = "submit" }} } },
    };
    var proof: Proof = .{ .document_sha256 = undefined, .input_id = "query", .value = "café & Zig" };
    std.crypto.hash.sha2.Sha256.hash(source, &proof.document_sha256, .{});
    const doc = .{ .nodes = &nodes };
    try std.testing.expectEqual(@as(u16, 4), try bind(proof, source, doc, &rows));
    nodes[5].parent = 1;
    try std.testing.expectError(error.UnsupportedOwnedFormValueBinding, bind(proof, source, doc, &rows));
    nodes[5].parent = 2;
    rows[3].element.?.attributes = &.{.{ .name = "for", .value = "other" }};
    try std.testing.expectError(error.UnsupportedOwnedFormValueBinding, bind(proof, source, doc, &rows));
    rows[3].element.?.attributes = &.{.{ .name = "for", .value = "query" }};
    nodes[4].parent = 1;
    try std.testing.expectError(error.UnsupportedOwnedFormValueBinding, bind(proof, source, doc, &rows));
    nodes[4].parent = 2;
    const override = input ++ [_]A{.{ .name = "form", .value = "elsewhere" }};
    rows[4].element.?.attributes = &override;
    try std.testing.expectError(error.UnsupportedOwnedFormValueBinding, bind(proof, source, doc, &rows));
    rows[4].element.?.attributes = &input;
    rows[3].element.?.attributes = &.{
        .{ .name = "for", .value = "query" },
        .{ .name = "id", .value = "query" },
    };
    try std.testing.expectError(error.UnsupportedOwnedFormValueBinding, bind(proof, source, doc, &rows));
    proof.document_sha256[0] ^= 1;
    try std.testing.expectError(error.OwnedFormValueDocumentMismatch, bind(proof, source, doc, &rows));
}
