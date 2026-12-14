const std = @import("std");
const literal = @import("regexp_literal.zig");

fn part(source: []const u8, span: literal.Span) []const u8 {
    return source[span.start..span.end];
}

test "RegExpLiteralBoundary platform discriminator retains pattern flags and following property" {
    const source = "if (/(Mac|iPhone|iPod|iPad)/i.test(platform)) {}";
    const got = (try literal.scan(source, 4, .input_element_reg_exp, literal.asciiIdentifierPart)).?;
    try std.testing.expectEqualStrings("/(Mac|iPhone|iPod|iPad)/i", part(source, got.token));
    try std.testing.expectEqualStrings("(Mac|iPhone|iPod|iPad)", part(source, got.body));
    try std.testing.expectEqualStrings("i", part(source, got.flags));
    try std.testing.expectEqualStrings(".test(platform)) {}", source[got.token.end..]);
}

test "RegExpLiteralBoundary slash belongs to the caller's goal rather than string heuristics" {
    const div = "x /= 2;";
    try std.testing.expect((try literal.scan(div, 2, .input_element_div, literal.asciiIdentifierPart)) == null);
    const regexp = "/=/;";
    const got = (try literal.scan(regexp, 0, .input_element_reg_exp, literal.asciiIdentifierPart)).?;
    try std.testing.expectEqualStrings("=", part(regexp, got.body));
    try std.testing.expectEqualStrings("", part(regexp, got.flags));
    try std.testing.expectEqualStrings(";", regexp[got.token.end..]);
}

test "RegExpLiteralBoundary comments continue to belong to the existing source lexer" {
    for ([_][]const u8{ "// human comment", "/* human comment */" }) |source| {
        try std.testing.expect((try literal.scan(source, 0, .input_element_hashbang_or_reg_exp, literal.asciiIdentifierPart)) == null);
    }
}

test "RegExpLiteralBoundary slashes in character classes and escapes do not terminate the token" {
    const source = "/[a/\\]]\\//gi;next";
    const got = (try literal.scan(source, 0, .input_element_reg_exp, literal.asciiIdentifierPart)).?;
    try std.testing.expectEqualStrings("[a/\\]]\\/", part(source, got.body));
    try std.testing.expectEqualStrings("gi", part(source, got.flags));
    try std.testing.expectEqualStrings(";next", source[got.token.end..]);
}

test "RegExpLiteralBoundary handles full UTF8 source code points and a JS line separator after flags" {
    const source = "/é🐝/iu\u{2028}let tail=1;";
    const got = (try literal.scan(source, 0, .input_element_reg_exp, literal.asciiIdentifierPart)).?;
    try std.testing.expectEqualStrings("é🐝", part(source, got.body));
    try std.testing.expectEqualStrings("iu", part(source, got.flags));
    try std.testing.expectEqualStrings("\u{2028}let tail=1;", source[got.token.end..]);
}

test "RegExpLiteralBoundary template substitution goal does not consume the template tail" {
    const source = "`header: ${/x/}`";
    const at = std.mem.indexOfScalar(u8, source, '/').?;
    const got = (try literal.scan(source, at, .input_element_reg_exp_or_template_tail, literal.asciiIdentifierPart)).?;
    try std.testing.expectEqualStrings("/x/", part(source, got.token));
    try std.testing.expectEqualStrings("}`", source[got.token.end..]);
    try std.testing.expect((try literal.scan(source, at, .input_element_template_tail, literal.asciiIdentifierPart)) == null);
}
