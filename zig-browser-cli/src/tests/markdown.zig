//! Pages and what they are as Markdown.

const std = @import("std");
const engine_mod = @import("engine");
const markdown = @import("../markdown.zig");

const testing = std.testing;

fn expectMarkdown(html: []const u8, expected: []const u8) !void {
    var engine: engine_mod.BrowserEngine = try .init(testing.allocator, .{ .viewport_width = 600, .viewport_height = 400 });
    defer engine.deinit();
    try engine.navigateHtml("https://site.example/dir/page?q", html);
    const text = try markdown.of(testing.allocator, &engine);
    defer testing.allocator.free(text);
    errdefer std.debug.print("{s}\n", .{html});
    try testing.expectEqualStrings(expected, text);
}

test "headings, paragraphs and marks" {
    try expectMarkdown("", "");
    try expectMarkdown("<title>T</title><h1> Big <b>news</b> </h1><p>One\n <b>two </b>three<i> four</i>.</p>five<br>six<hr><div><div>seven</div></div>",
        \\# Big news
        \\
        \\One **two** three *four*.
        \\
        \\five  
        \\six
        \\
        \\---
        \\
        \\seven
        \\
    );
    // Marks that touch, that hold nothing and that hold blocks.
    try expectMarkdown("<p><b>a</b><b>b</b><b> </b><strong><b>c</b></strong> <b><i>d</i></b> <s>e</s></p><b><p>f</p><p>g</p></b><h2></h2>",
        \\**ab** **c** ***d*** ~~e~~
        \\
        \\f
        \\
        \\g
        \\
    );
}

test "what nobody sees" {
    try expectMarkdown(
        \\<style>.x { display: none }</style><body><script>document.body.append('written')</script><p class=x>no <b>no</b></p><p hidden>no</p>
        \\<p style="visibility: hidden">no <span style="visibility: visible">yes <i style="visibility: hidden">no</i></span></p><noscript>no</noscript><template>no</template>
        \\<p id=late></p><script>document.getElementById('late').textContent = 'later'</script><details><summary>more</summary></details>
    ,
        \\yes
        \\
        \\later
        \\
        \\more
        \\
        \\written
        \\
    );
}

test "links and images" {
    try expectMarkdown(
        \\<p><a href="/a b">Up</a>, <a href="?x=1#y">query</a>, <a href="//other.example/(1)">other</a>, <a href="javascript:go()">script</a>, <a>none</a>
        \\<a href=mailto:a@site.example>mail</a> <a href=z><img src=i.png alt="An [icon]"></a><a href=y aria-label=Menu></a><a href=w></a></p>
        \\<a href=card><h3>Title</h3><p>Text <b>bold</b></p></a><img src=x.png alt=""><img src=/x.png><img alt=inline src="data:image/png;base64,AAAA">
    ,
        \\[Up](https://site.example/a%20b), [query](https://site.example/dir/page?x=1#y), [other](https://other.example/%281%29), script, none [mail](mailto:a@site.example) [![An \[icon\]](https://site.example/dir/i.png)](https://site.example/dir/z) [Menu](https://site.example/dir/y)
        \\
        \\[Title Text **bold**](https://site.example/dir/card) ![](https://site.example/x.png) inline
        \\
    );
    try expectMarkdown("<base href='https://base.example/b/'><a href=c>c</a>", "[c](https://base.example/b/c)\n");
}

test "lists and quotes" {
    try expectMarkdown(
        \\<p>Before</p><ul><li>one<li><p>two</p><p>more</p><li><div>three</div><ul><li>in <b>it</b><li></li></ul><li><li></ul>
        \\<ol start=9><li>nine<li>ten<ol><li>a</ol><li value=20>twenty</ol>
        \\<blockquote><p>said</p><p>twice</p><blockquote>deep</blockquote><ul><li>item</ul></blockquote>after<ul><li><ul><li>x</ul></ul>
    ,
        \\Before
        \\
        \\- one
        \\- two
        \\
        \\  more
        \\- three
        \\  - in **it**
        \\
        \\9. nine
        \\10. ten
        \\    1. a
        \\20. twenty
        \\
        \\> said
        \\>
        \\> twice
        \\>
        \\> > deep
        \\>
        \\> - item
        \\
        \\after
        \\
        \\- - x
        \\
    );
}

test "code" {
    try expectMarkdown(
        "<p>Call <code>f(*x)</code>, <code>a`b</code> or <code> </code><kbd>`</kbd></p><pre><code class='hl language-zig'>const a = 1;\n\n  a_b[0] = `x`;\n</code></pre>" ++
            "<ul><li>so:<pre>1\n```\n2</pre></ul><pre><div>x</div><div>y</div></pre>",
        "Call `f(*x)`, ``a`b`` or `` ` ``\n\n```zig\nconst a = 1;\n\n  a_b[0] = `x`;\n```\n\n- so:\n\n  ````\n  1\n  ```\n  2\n  ````\n\n```\nx\ny\n```\n",
    );
}

test "tables" {
    try expectMarkdown(
        \\<table><caption>Sizes</caption><thead><tr><th>Name<th colspan=2>Size</thead><tr><td rowspan=2>a|b<td><b>1</b><td><p>x</p><p>y</p><tr><td>2<tr style="display: none"><td>no</table>
        \\<table><tr><td>1<td>2</table>
    ,
        \\Sizes
        \\
        \\| Name | Size |  |
        \\| --- | --- | --- |
        \\| a\|b | **1** | x y |
        \\|  | 2 |  |
        \\
        \\|  |  |
        \\| --- | --- |
        \\| 1 | 2 |
        \\
    );
    // For the look only, or with more columns than anybody has. The layout gives up as well then.
    try expectMarkdown("<table><tr><td><h2>Left</h2><td>right</table><table role=presentation><tr><td>a<td>b</table><table><tr><td colspan=65000>wide<td>c</table>",
        \\## Left
        \\
        \\right
        \\
        \\a b
        \\
        \\wide c
        \\
    );
}

test "a shadow tree shows its slots" {
    try expectMarkdown("<div id=h>light <b slot=s>slotted</b></div><script>document.getElementById('h').attachShadow({mode:'open'}).innerHTML = '<style>no</style><h2>Shadow</h2><p>With <slot name=s></slot>, <slot></slot></p><p hidden>no</p>'</script>",
        \\## Shadow
        \\
        \\With **slotted**, light
        \\
    );
}

test "a hostile page costs no more than a large one" {
    const deep = "<body><script>let e = document.body; for (let i = 0; i < 40; i++) e = e.appendChild(document.createElement(['b', 'blockquote', 'a', 'li'][i % 4])); e.textContent = 'x'</script>";
    const marks: [10][4]u8 = comptime @splat("> - ".*);
    try expectMarkdown(deep, @as(*const [40]u8, @ptrCast(&marks)) ++ "x\n");
    // Each row would shift the cells of all rows below.
    try expectMarkdown("<body><script>document.body.innerHTML = '<table>' + '<tr><td colspan=50 rowspan=60000>'.repeat(300) + '</table>end'</script>", "end\n");
}
