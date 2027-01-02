//! `getComputedStyle`. The expected values come from Chrome in a 320 x 240 viewport.

const std = @import("std");
const engine_mod = @import("engine");
const render_mod = @import("render");

const testing = std.testing;
const BrowserEngine = engine_mod.BrowserEngine;

fn open(html: []const u8) !BrowserEngine {
    var engine = try BrowserEngine.init(testing.allocator, .{ .viewport_width = 320, .viewport_height = 240 });
    errdefer engine.deinit();
    try engine.navigateHtml("https://site.example/", html);
    _ = try engine.evalJs(
        \\function read(id, names) { var s = getComputedStyle(document.getElementById(id)), out = [], list = names.split(" ");
        \\  for (var i = 0; i < list.length; i++) out.push(s.getPropertyValue(list[i])); return out.join("|"); }
    );
    return engine;
}

fn expect(engine: *BrowserEngine, expression: []const u8, expected: []const u8) !void {
    const value = try engine.evalJs(expression);
    try testing.expectEqualStrings(expected, value.string.bytes);
}

test "sizes, margins and tracks are the used ones while there is a box" {
    var engine = try open(
        \\<body style="margin:0"><div id="box" style="width:160px;height:100px">
        \\<div id="a" style="width:25%;height:50%;margin:0 auto;padding-left:5%"></div>
        \\<div id="gone" style="display:none;width:25%;margin:10%;padding-left:5%"></div>
        \\<span id="inline" style="width:25%;margin-left:auto"></span></div>
        \\<div id="grid" style="display:grid;width:300px;grid-template-columns:1fr 2fr 60px;column-gap:15px"><div style="height:7px"></div></div>
        \\<div id="border" style="box-sizing:border-box;width:10px;height:5px;padding:10px;border:1px solid"></div>
    );
    defer engine.deinit();
    try expect(&engine, "read('a', 'width height margin-left margin-right padding-left')", "40px|50px|56px|56px|8px");
    try expect(&engine, "read('gone', 'width height margin-left padding-left')", "25%|auto|10%|5%");
    try expect(&engine, "read('inline', 'width margin-left display')", "25%|auto|inline");
    try expect(&engine, "read('grid', 'grid-template-columns grid-template-rows')", "70px 140px 60px|7px");
    try expect(&engine, "read('border', 'width height')", "22px|22px");
}

test "insets of positioned boxes are measured from the containing block" {
    var engine = try open(
        \\<body style="margin:0"><div style="position:relative;width:200px;height:100px">
        \\<div id="r" style="position:relative;left:10%;top:5%"></div><div id="a" style="position:absolute;left:10%;width:20px;height:30px"></div>
        \\<div id="s" style="left:10%"></div></div>
    );
    defer engine.deinit();
    try expect(&engine, "read('r', 'left right top bottom inset')", "20px|-20px|5px|-5px|5px -20px -5px 20px");
    try expect(&engine, "read('a', 'left right top bottom')", "20px|160px|0px|70px");
    try expect(&engine, "read('s', 'left right top')", "10%|auto|auto");
}

test "insets of a relative box that give way keep their size" {
    var engine = try open(
        \\<body style="margin:0"><div style="width:200px;height:100px;direction:rtl"><div id="r" style="position:relative;left:10%;right:30%"></div></div>
        \\<div style="width:200px;height:100px"><div id="l" style="position:relative;left:10%;right:30%;top:5%;bottom:7%"></div></div>
    );
    defer engine.deinit();
    try expect(&engine, "read('r', 'left right')", "20px|60px");
    try expect(&engine, "read('l', 'left right top bottom')", "20px|60px|5px|7px");
}

test "dir=auto follows what is in the document and in fields" {
    var engine = try open("<div id=d dir=auto>1<b id=b>\u{5d0}</b></div><input id=i dir=auto value=a><textarea id=t dir=auto>\u{5d0}</textarea>");
    defer engine.deinit();
    const all = "['d', 'b', 'i', 't'].map(id => read(id, 'direction')).join()";
    try expect(&engine, all, "rtl,rtl,ltr,rtl");
    try expect(&engine, "b.textContent = 'a'; i.value = '\u{5d0}'; t.value = 'a'; " ++ all, "ltr,ltr,rtl,ltr");
}

test "insets of an absolute child of a grid are measured from its area" {
    var engine = try open(
        \\<body style="margin:0"><div style="display:grid;position:relative;width:100px;height:60px;padding:4px;grid-template-columns:20px 30px">
        \\<div id="a" style="position:absolute;grid-column:2;width:5px;height:6px;right:25%"></div>
        \\<div id="b" style="position:absolute;grid-column:1 / 2;width:5px;height:6px;left:50%"></div></div>
    );
    defer engine.deinit();
    try expect(&engine, "read('a', 'left right')", "58px|21px");
    try expect(&engine, "read('b', 'left right')", "10px|5px");
}

test "an inset that gives way to the opposite one keeps its own value" {
    var engine = try open(
        \\<body style="margin:0"><div style="position:relative;width:200px;height:100px">
        \\<div id="r" style="position:relative;left:10px;right:20px"></div><div id="p" style="position:relative;left:10%;right:20%;top:10%;bottom:20%"></div>
        \\<div id="a" style="position:absolute;left:10px;right:20px;width:50px"></div>
        \\<div id="q" style="position:absolute;left:10%;right:20%;width:50px;top:10%;bottom:20%;height:5px"></div></div>
    );
    defer engine.deinit();
    try expect(&engine, "read('r', 'left right')", "10px|20px");
    try expect(&engine, "read('p', 'left right top bottom')", "20px|40px|10px|20px");
    try expect(&engine, "read('a', 'left right')", "10px|20px");
    try expect(&engine, "read('q', 'left right top bottom')", "20px|40px|10px|20px");
}

test "the tracks of a grid come with the names of the lines between them" {
    var engine = try open(
        \\<body><div id="g" style="display:grid;width:100px;grid-template-columns:[a] 10px [b c] repeat(auto-fill,[d] 30px [e]) [f]"></div>
        \\<div id="h" style="display:grid;width:100px;grid-template-columns:[a] 10px [b];grid-auto-columns:5px"><div style="grid-column:-3"></div></div>
        \\<table id="t" style="border-collapse:collapse"><tr><td>a</td></tr></table>
    );
    defer engine.deinit();
    try expect(&engine, "read('g', 'grid-template-columns')", "[a] 10px [b c d] 30px [e d] 30px [e d] 30px [e f]");
    try expect(&engine, "read('h', 'grid-template-columns')", "5px [a] 10px [b]");
    try expect(&engine, "read('t', 'grid-template-columns grid-template-rows')", "none|none");
}

test "used values do not depend on the case of keywords" {
    var engine = try open(
        \\<body><div id="g" style="display:GRID;width:200px;grid-template-columns:1fr 1fr"></div>
        \\<span id="i" style="display:INLINE;width:10%">x</span><div id="n" style="display:NONE;width:10%"></div>
        \\<div id="s" style="position:STATIC;left:10%"></div>
    );
    defer engine.deinit();
    try expect(&engine, "read('g', 'grid-template-columns')", "100px 100px");
    try expect(&engine, "read('i', 'width')", "10%");
    try expect(&engine, "read('n', 'width')", "10%");
    try expect(&engine, "read('s', 'left')", "10%");
}

test "scripts read shorthands whose longhands have no common value" {
    var engine = try open("<body><a id='y' href='/' style='outline:1px solid red'>x</a>");
    defer engine.deinit();
    try expect(&engine, "read('y', 'text-decoration outline border-radius')", "underline|rgb(255, 0, 0) solid 1px|0px");
    try expect(&engine, "getComputedStyle(document.getElementById('y')).font", "16px \"Times New Roman\"");
}

test "images of a computed style have absolute addresses" {
    var engine = try open("<body><div id='d'></div>");
    defer engine.deinit();
    try engine.navigateHtml("https://b.example/dir/page.html?q=1",
        \\<body><div id="d" style="background:url(../x.png), url('a b.png'); list-style-image:url(//c.example/x)"></div>
        \\<div id="e" style="background-image:url(#f), url(), url(data:image/png;base64,AAAA), url(?r), url(HTTP://D.example)"></div>
    );
    _ = try engine.evalJs("function read(id, name) { return getComputedStyle(document.getElementById(id)).getPropertyValue(name); }");
    try expect(&engine, "read('d', 'background-image')", "url(\"https://b.example/x.png\"), url(\"https://b.example/dir/a%20b.png\")");
    try expect(&engine, "read('d', 'list-style')", "outside url(\"https://c.example/x\") disc");
    try expect(&engine, "read('e', 'background-image')", "url(\"#f\"), url(\"\"), url(\"data:image/png;base64,AAAA\"), url(\"https://b.example/dir/page.html?r\"), url(\"http://d.example/\")");
    try engine.navigateHtml("https://b.example/dir/page.html", "<base href='//c.example/e/'><style>:root { --i: url(x.png) } #d { background-image: url(x.png), var(--i) }</style><div id='d'></div>");
    try expect(&engine, "getComputedStyle(document.getElementById('d')).backgroundImage", "url(\"https://c.example/e/x.png\"), url(\"https://c.example/e/x.png\")");
}

test "a transform is read as one matrix" {
    var engine = try open("<div id='d' style='width: 50px; height: 20px'></div>");
    defer engine.deinit();
    const cases = [_][2][]const u8{
        .{ "translate(10%, 1em) scale(calc(1 + 1), 3)", "matrix(2, 0, 0, 3, 5, 16)" },
        .{ "rotate(90deg)", "matrix(0, 1, -1, 0, 0, 0)" },
        .{ "translateX(calc(50% - 5px))", "matrix(1, 0, 0, 1, 20, 0)" },
        .{ "none", "none" },
    };
    for (cases) |case| {
        const script = try std.fmt.allocPrint(testing.allocator, "document.getElementById('d').style.transform = '{s}'; getComputedStyle(document.getElementById('d')).transform", .{case[0]});
        defer testing.allocator.free(script);
        try expect(&engine, script, case[1]);
    }
}

test "ex and ch follow the fonts in the layout and for scripts" {
    // Without a face every character is as wide as the letters that are built in.
    var fonts: render_mod.FontLibrary = .init(testing.allocator, .{});
    defer fonts.deinit();
    var engine = try BrowserEngine.init(testing.allocator, .{ .viewport_width = 320, .viewport_height = 240, .fonts = &fonts });
    defer engine.deinit();
    try engine.navigateHtml("https://site.example/", "<div id='d' style='font-size: 20px; width: 4ch; max-width: 5ch; height: 2ex'></div>");
    try expect(&engine, "var d = document.getElementById('d'), s = getComputedStyle(d); d.offsetWidth + ' ' + d.offsetHeight + ' ' + s.maxWidth", "48 20 60px");
}

test "rules stay until the style sheets change" {
    var engine = try open("<style id='s'>#d { color: red }</style><body><div id='d'></div>");
    defer engine.deinit();
    const styles = &engine.state.bridge.styles;
    try expect(&engine, "read('d', 'color')", "rgb(255, 0, 0)");
    const rules = styles.rules.items[0];
    try expect(&engine, "document.getElementById('d').setAttribute('class', 'x'); read('d', 'color')", "rgb(255, 0, 0)");
    try testing.expectEqual(1, styles.rules.items.len);
    try testing.expectEqual(rules, styles.rules.items[0]);
    try expect(&engine, "document.getElementById('s').textContent = '#d { color: blue }'; read('d', 'color')", "rgb(0, 0, 255)");
    try expect(&engine, "document.getElementById('s').textContent = '.x { color: lime }'; read('d', 'color')", "rgb(0, 255, 0)");
    // The rules of the document before the last one are gone.
    try testing.expectEqual(2, styles.rules.items.len);
}

test "a computed style is live, read-only and lists its properties" {
    var engine = try open("<body><div id='d' style='--x: a b ;float:left'>t</div>");
    defer engine.deinit();
    try expect(&engine,
        \\var d = document.getElementById("d"), s = getComputedStyle(d), before = s.width === s.getPropertyValue("width") && s.color;
        \\d.setAttribute("style", "width: 77px; color: red; float: left"); [before, s.width, s.color, s.cssFloat, s.float, s.display].join("|")
    , "rgb(0, 0, 0)|77px|rgb(255, 0, 0)|left|left|block");
    try expect(&engine, "read('d', '--y nonsense COLOR background-color')", "||rgb(255, 0, 0)|rgba(0, 0, 0, 0)");
    try expect(&engine, "s.backgroundColor + s['background-color'] + s.getPropertyPriority('width') + '[' + s.cssText + ']'", "rgba(0, 0, 0, 0)rgba(0, 0, 0, 0)[]");
    try expect(&engine,
        \\var names = []; for (var i = 0; i < s.length; i++) names.push(s[i]);
        \\[names.length > 100, names.indexOf("border-top-width") > 0, names.indexOf("border"), s.item(1) === s[1], names.slice().sort().join() === names.join(), "width" in s].join("|")
    , "true|true|-1|true|true|true");
    try expect(&engine, "var e = ''; try { s.width = '3px'; } catch (x) { e = x.name; } e + s.width", "NoModificationAllowedError77px");
    try expect(&engine, "e = ''; try { getComputedStyle(null) } catch (x) { e = x.name; } e", "TypeError");
    try expect(&engine, "var x = document.createElement('div'), n = getComputedStyle(x); n.length + '[' + n.display + ']'", "0[]");
}

test "scripts see the style sheet of the browser" {
    var engine = try open("<body><h1 id='h'>x</h1><p id='p'><b id='b'>x</b></p><ul><li id='l'>x</ul><a id='n'>x</a><a id='y' href='/'>x</a><table><tr><td id='t'>x</table>");
    defer engine.deinit();
    try expect(&engine, "read('h', 'display font-size font-weight margin-top margin-left')", "block|32px|700|21.44px|0px");
    try expect(&engine, "read('p', 'margin')", "16px 0px");
    try expect(&engine, "read('b', 'display font-weight font-size')", "inline|700|16px");
    try expect(&engine, "read('l', 'display list-style-type')", "list-item|disc");
    try expect(&engine, "read('n', 'color text-decoration-line cursor')", "rgb(0, 0, 0)|none|auto");
    try expect(&engine, "read('y', 'color text-decoration-line cursor')", "rgb(0, 0, 238)|underline|pointer");
    try expect(&engine, "read('t', 'display padding vertical-align border-spacing')", "table-cell|1px|middle|2px");
    try expect(&engine, "getComputedStyle(document.body).margin", "8px");
}

test "limits for the style sheets of a page leave the one of the browser as it is" {
    var engine = try open("<style>p { display: inline }</style><body><p id='p' style='display: revert'>x</p><h1 id='h'>x</h1>");
    defer engine.deinit();
    const state = engine.state;
    for ([_]struct { []const u8, []const u8 }{ .{ "p", "block" }, .{ "h", "block" } }) |case| {
        const node = state.dom.getElementById(case[0]).?;
        const style = try state.bridge.styles.styleOf(node, .{ .dom = &state.dom, .bases = &state.bridge.sheet_bases, .media = .{}, .limits = .{ .max_rules = 1 } });
        try testing.expectEqualStrings(case[1], style.get("display").?);
    }
}

fn readStyles(allocator: std.mem.Allocator) !void {
    var engine = try BrowserEngine.init(allocator, .{ .viewport_width = 320, .viewport_height = 240 });
    defer engine.deinit();
    try engine.navigateHtml("https://site.example/", "<style>div { width: 50%; }</style><body><div id='d'>x</div>");
    _ = try engine.evalJs("var s = getComputedStyle(document.getElementById('d')); s.width + s.border; document.body.setAttribute('class', 'c'); s.margin");
}

test "a style that runs out of memory leaves the engine whole" {
    try testing.checkAllAllocationFailures(testing.allocator, readStyles, .{});
}

test "names by the direction of the text are the physical ones that Chrome makes of them" {
    var engine = try open("<body><div id=a></div>");
    defer engine.deinit();
    _ = try engine.evalJs(
        \\function sides(style, expected) { var a = document.getElementById('a'); a.style.cssText = style; var s = getComputedStyle(a);
        \\  return expected.split('|').map(function (e) { var name = e.split('=')[0]; return name + '=' + s.getPropertyValue(name) }).join('|') }
    );
    var arena: std.heap.ArenaAllocator = .init(testing.allocator);
    defer arena.deinit();
    var wrong: usize = 0;
    var lines = std.mem.tokenizeScalar(u8, @embedFile("testdata/sides.txt"), '\n');
    while (lines.next()) |line| {
        const tab = std.mem.findScalar(u8, line, '\t').?;
        const got = try engine.evalJs(try std.fmt.allocPrint(arena.allocator(), "sides('{s}', '{s}')", .{ line[0..tab], line[tab + 1 ..] }));
        if (std.mem.eql(u8, line[tab + 1 ..], got.string.bytes)) continue;
        std.debug.print("{s}\n  Chrome: {s}\n  here:   {s}\n", .{ line[0..tab], line[tab + 1 ..], got.string.bytes });
        wrong += 1;
    }
    try testing.expectEqual(0, wrong);
}

test "insets of sticky boxes are measured from the content of what scrolls" {
    var engine = try open(
        \\<style>body{margin:0}</style>
        \\<div style="width:260px;height:120px;overflow:hidden;padding:10px 20px;border:3px solid"><div style="width:180px;height:60px"><div id="a" style="position:sticky;top:10%;left:25%;right:calc(10% + 1px);height:5px"></div><div id="b" style="position:sticky;bottom:5%;height:5px"></div></div></div>
        \\<div id="c" style="position:sticky;top:10%;left:5%;height:5px"></div>
    );
    defer engine.deinit();
    try expect(&engine, "read('a', 'top right bottom left')", "12px|27px|auto|65px");
    try expect(&engine, "read('b', 'top right bottom left')", "auto|auto|6px|auto");
    try expect(&engine, "read('c', 'top right bottom left')", "24px|auto|auto|16px");
}

test "a box with a transform, a filter or containment holds what is fixed in it" {
    var engine = try open(
        \\<style>body{margin:0} .box{width:110px;height:50px} .box div, span div{position:fixed;right:10%;width:20px;height:10px}</style>
        \\<div style="transform:scale(1);width:150px;height:80px;padding:5px;border:2px solid;margin-left:30px"><div id="a" style="position:fixed;top:10%;left:25%;width:20px;height:10px"></div>
        \\<div style="position:relative;width:50px;height:20px"><div id="b" style="position:fixed;right:20%;bottom:10px;width:20px;height:10px"></div><div id="c" style="position:absolute;right:20%;top:50%;width:20px;height:10px"></div></div></div>
        \\<div class="box" style="will-change:transform"><div id="d"></div></div><div class="box" style="filter:blur(0px)"><div id="e"></div></div>
        \\<div class="box" style="contain:layout"><div id="f"></div></div><div class="box" style="perspective:100px"><div id="g"></div></div>
        \\<div class="box" style="will-change:opacity, rotate"><div id="h" style="position:absolute"></div></div>
        \\<div class="box" style="contain:size"><div id="i"></div></div><div style="width:110px"><span style="transform:scale(1)"><div id="j"></div></span></div>
    );
    defer engine.deinit();
    try expect(&engine, "read('a', 'top right bottom left')", "9px|100px|71px|40px");
    try expect(&engine, "read('b', 'top right bottom left')", "70px|32px|10px|108px");
    try expect(&engine, "read('c', 'top right bottom left')", "10px|10px|0px|20px");
    try expect(&engine, "['d', 'e', 'f', 'g', 'h'].map(function (id) { return read(id, 'top right bottom left'); }).join()", "0px|11px|40px|79px,0px|11px|40px|79px,0px|11px|40px|79px,0px|11px|40px|79px,0px|11px|40px|79px");
    try expect(&engine, "['i', 'j'].map(function (id) { return read(id, 'right left'); }).join()", "32px|268px,32px|268px");
}

test "what is fixed in a box with a transform scrolls with it" {
    var engine = try open(
        \\<html style="filter:opacity(0.9)"><style>body{margin:0;height:2000px}</style>
        \\<div id="T" style="transform:translate(10px,20px);width:200px;height:400px"><div id="S" style="width:100px;height:150px;overflow:scroll;scrollbar-width:none"><div style="height:600px"></div><div id="F" style="position:fixed;left:20px;top:100px;width:30px;height:20px"></div></div></div>
        \\<div id="V" style="position:fixed;left:250px;top:200px;width:30px;height:20px"></div>
    );
    defer engine.deinit();
    _ = try engine.evalJs(
        \\function box(id) { var r = document.getElementById(id).getBoundingClientRect(); return [r.x, r.y, r.width, r.height].join(" "); }
        \\function at(x, y) { var e = document.elementFromPoint(x, y); return e.id || e.tagName; }
        \\document.getElementById("S").scrollTop = 40;
    );
    try expect(&engine, "[box('F'), at(35, 125), at(35, 65)].join('|')", "30 120 30 20|F|DIV");
    _ = try engine.evalJs("scrollTo(0, 60)");
    try expect(&engine, "[box('F'), box('V'), at(35, 65), at(35, 95), at(35, 125), at(255, 205), document.getElementById('F').offsetParent.id].join('|')", "30 60 30 20|250 200 30 20|F|DIV|T|V|T");
}

test "the style of a pseudo-element" {
    var engine = try open(
        \\<style>#a{color:red;font-size:10px}#a::before{content:"x" attr(title);margin-left:2em;display:block}#a::after{color:blue}</style><p id="a">b</p>
    );
    defer engine.deinit();
    const of = "((which, name) => getComputedStyle(document.getElementById('a'), which)[name])";
    try expect(&engine, of ++ "('::before', 'content')", "\"x\" attr(title)");
    try expect(&engine, of ++ "(':before', 'marginLeft')", "20px");
    try expect(&engine, of ++ "('::before', 'color')", "rgb(255, 0, 0)");
    try expect(&engine, of ++ "('::after', 'color') + " ++ of ++ "('::after', 'content')", "rgb(0, 0, 255)none");
    try expect(&engine, of ++ "('before', 'color') + " ++ of ++ "(null, 'marginLeft')", "rgb(255, 0, 0)0px");
    try expect(&engine, of ++ "('::nothing', 'color') + getComputedStyle(document.body, '::nothing').length", "0");
}

test "attributes that say something of the style count until script changes them" {
    var engine = try open(
        \\<body bgcolor="teal"><table id="t" cellpadding="4" width="100" align="right"><tr><td id="c" align="center">x</td></tr></table>
        \\<div id="d" style="width:100px"><span style="display:table-cell;width:20px;height:10px"></span></div>
    );
    defer engine.deinit();
    try expect(&engine, "read('t', 'width float')", "100px|right");
    try expect(&engine, "read('c', 'padding-left text-align')", "4px|-webkit-center");
    try expect(&engine, "getComputedStyle(document.body).backgroundColor", "rgb(0, 128, 128)");
    _ = try engine.evalJs("t.setAttribute('cellpadding', '9'); t.removeAttribute('align'); t.style.width = '70px'");
    try expect(&engine, "read('t', 'width float')", "70px|none");
    try expect(&engine, "read('c', 'padding-left')", "9px");
    // Rows that script puts right into a table are as those of a group.
    try expect(&engine, "read(d.appendChild(document.createElement('table')).appendChild(Object.assign(document.createElement('tr'), { id: 'r' })).id, 'vertical-align')", "middle");
    _ = try engine.evalJs("d.lastChild.remove()");
    // A box that no element has is not in the way of the one that it is in.
    try expect(&engine, "String(d.getBoundingClientRect().width)", "100");
}
