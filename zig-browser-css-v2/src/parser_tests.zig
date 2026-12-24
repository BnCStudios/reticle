const std = @import("std");
const css = @import("css_v2");

const testing = std.testing;

test "tokenizer: comments, strings, url escaping, dimensions, at-keywords" {
    const src =
        \\/* leading comment */
        \\@media screen and (min-width: 600px) {
        \\  .hero { background-image: url("img/a\)b.png"); content: "hi \"world\"\n"; width: 12.5rem; opacity: 50%; }
        \\}
    ;
    var tok = try css.Tokenizer.init(src, .{});
    var saw_comment = false;
    var saw_at = false;
    var saw_url = false;
    var saw_str = false;
    var saw_dim = false;
    var saw_pct = false;

    while (true) {
        const t = try tok.next();
        if (t.kind == .eof) break;
        switch (t.kind) {
            .comment => saw_comment = true,
            .at_keyword => {
                if (std.mem.eql(u8, t.text, "@media")) saw_at = true;
            },
            .url => saw_url = true,
            .string => saw_str = true,
            .dimension => {
                if (std.mem.eql(u8, t.text, "12.5rem")) saw_dim = true;
            },
            .percentage => {
                if (std.mem.eql(u8, t.text, "50%")) saw_pct = true;
            },
            else => {},
        }
    }

    try testing.expect(saw_comment);
    try testing.expect(saw_at);
    try testing.expect(saw_url);
    try testing.expect(saw_str);
    try testing.expect(saw_dim);
    try testing.expect(saw_pct);

    const unescaped = try css.parser.unescapeString(testing.allocator, "\"hi \\\"world\\\"\\n\\41 \"");
    defer testing.allocator.free(unescaped);
    try testing.expectEqualStrings("hi \"world\"\nA", unescaped);
}

test "parser: error recovery skips unknown rules and malformed declarations" {
    const src =
        \\@keyframes spin { from { transform: rotate(0deg); } to { transform: rotate(360deg); } }
        \\@import "other.css";
        \\h1, h2 { broken_decl; : no_prop; color: red; margin:; font-size: 20px !IMPORTANT; }
        \\.after { display: block; }
    ;
    var sheet = try css.parser.parseStylesheet(testing.allocator, src, .{});
    defer sheet.deinit();

    try testing.expectEqual(@as(usize, 2), sheet.rules.len);
    try testing.expectEqual(@as(usize, 2), sheet.rules[0].selectors.len);
    try testing.expectEqualStrings("h1", sheet.rules[0].selectors[0]);
    try testing.expectEqualStrings("h2", sheet.rules[0].selectors[1]);
    try testing.expectEqual(@as(usize, 2), sheet.rules[0].declarations.len);
    try testing.expectEqualStrings("color", sheet.rules[0].declarations[0].property);
    try testing.expect(!sheet.rules[0].declarations[0].important);
    try testing.expectEqualStrings("font-size", sheet.rules[0].declarations[1].property);
    try testing.expect(sheet.rules[0].declarations[1].important);
    try testing.expectEqualStrings(".after", sheet.rules[1].selectors[0]);
}

test "parser: @supports conditional rules, boolean combinators, and @media nesting" {
    const src =
        \\@supports (display: grid) {
        \\  .g { display: grid; }
        \\}
        \\@supports (display: bogus-layout) {
        \\  .skip1 { display: block; }
        \\}
        \\@supports (nonexistent-prop: 123) {
        \\  .skip2 { color: red; }
        \\}
        \\@supports not (display: bogus-layout) {
        \\  .ok-not { color: green; }
        \\}
        \\@supports (display: flex) and (color: #112233) {
        \\  .ok-and { display: flex; }
        \\}
        \\@supports (display: bogus) or (width: calc(100px + 20px)) {
        \\  .ok-or { width: calc(100px + 20px); }
        \\}
        \\@supports ((display: grid) and (not (fake-prop: 1))) {
        \\  .ok-nested { opacity: 0.9; }
        \\}
        \\@supports (display: grid) and (display: flex) or (color: red) {
        \\  .skip-mixed { color: orange; }
        \\}
        \\@supports (--theme-gap: 8px) {
        \\  .ok-var { gap: 8px; }
        \\}
        \\@media (min-width: 800px) {
        \\  @supports (display: grid) {
        \\    .media-supports { display: grid; }
        \\  }
        \\}
    ;

    var sheet = try css.parser.parseStylesheet(testing.allocator, src, .{});
    defer sheet.deinit();

    try testing.expectEqual(@as(usize, 7), sheet.rules.len);
    try testing.expectEqualStrings(".g", sheet.rules[0].selectors[0]);
    try testing.expectEqualStrings(".ok-not", sheet.rules[1].selectors[0]);
    try testing.expectEqualStrings(".ok-and", sheet.rules[2].selectors[0]);
    try testing.expectEqualStrings(".ok-or", sheet.rules[3].selectors[0]);
    try testing.expectEqualStrings(".ok-nested", sheet.rules[4].selectors[0]);
    try testing.expectEqualStrings(".ok-var", sheet.rules[5].selectors[0]);
    try testing.expectEqualStrings(".media-supports", sheet.rules[6].selectors[0]);
    try testing.expect(sheet.rules[6].matchesMedia(.{ .viewport_width = 1000 }));
    try testing.expect(!sheet.rules[6].matchesMedia(.{ .viewport_width = 500 }));
}
