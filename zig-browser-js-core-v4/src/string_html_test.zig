//! Ordinary VM entry point, separate from the standards harness.
const std = @import("std");
const vm = @import("vm.zig");

fn fixture() !*vm.State {
    const state = try std.testing.allocator.create(vm.State);
    state.* = .{};
    return state;
}

fn expectTrue(source: []const u8) !void {
    const state = try fixture();
    defer std.testing.allocator.destroy(state);
    const value = try state.run(source, null);
    try std.testing.expect(value == .boolean and value.boolean);
}

test "CreateHTML maps all thirteen methods, with and without attributes" {
    try expectTrue(
        \\'x'.anchor('a') === '<a name="a">x</a>' &&
        \\'x'.link('b') === '<a href="b">x</a>' &&
        \\'x'.fontcolor('blue') === '<font color="blue">x</font>' &&
        \\'x'.fontsize('3') === '<font size="3">x</font>' &&
        \\'x'.big() === '<big>x</big>' && 'x'.blink() === '<blink>x</blink>' &&
        \\'x'.bold() === '<b>x</b>' && 'x'.fixed() === '<tt>x</tt>' &&
        \\'x'.italics() === '<i>x</i>' && 'x'.small() === '<small>x</small>' &&
        \\'x'.strike() === '<strike>x</strike>' &&
        \\'x'.sub() === '<sub>x</sub>' && 'x'.sup() === '<sup>x</sup>';
    );
}

test "CreateHTML preserves text, lone code units and all non-quote attribute characters" {
    try expectTrue(
        \\'<b>"&🐝'.link('"<&">"') === '<a href="&quot;<&&quot;>&quot;"><b>"&🐝</a>' &&
        \\'\ud800'.anchor('\udfff') === '<a name="\udfff">\ud800</a>' &&
        \\'\x00'.fontcolor('') === '<font color="">\x00</font>' &&
        \\''.fontsize() === '<font size="undefined"></font>';
    );
}

test "CreateHTML computed string calls respect the live prototype and evaluate each key once" {
    try expectTrue(
        \\let hits = 0;
        \\function key(){ hits++; return 'link'; }
        \\const before = 'x'[key()](null);
        \\const alias = ' x'['trimLeft']();
        \\String.prototype.link = String.prototype.big;
        \\const after = 'x'[key()]('irrelevant');
        \\hits === 2 && before === '<a href="null">x</a>' && alias === 'x' && after === '<big>x</big>';
    );
}

test "CreateHTML coerces receiver before the attribute and ignores unused arguments" {
    try expectTrue(
        \\let order = '';
        \\const content = { toString(){ order += 'c'; return 'A'; } };
        \\const value = { toString(){ order += 'v'; return 'B'; } };
        \\const join = String.prototype.anchor;
        \\const tag = join.call(content, value, value);
        \\const raw = 'x'.big(value);
        \\order === 'cv' && tag === '<a name="B">A</a>' && raw === '<big>x</big>';
    );
}

test "CreateHTML propagates the original throw and stops before later conversions" {
    try expectTrue(
        \\let order = '';
        \\const content = { toString(){ order += 'c'; throw 'body'; } };
        \\const value = { toString(){ order += 'v'; throw 'attr'; } };
        \\try { String.prototype.link.call(content, value); } catch(e) { order += e; }
        \\try { 'x'.anchor(value); } catch(e) { order += e; }
        \\try { String.prototype.bold.call(null); } catch(e) { if(e instanceof TypeError) order += '!'; }
        \\order === 'cbodyvattr!';
    );
}

test "CreateHTML shares ordinary metadata, method identity, aliases and live prototype properties" {
    try expectTrue(
        \\const method = 'x'.italics;
        \\const desc = Object.getOwnPropertyDescriptor(String.prototype, 'italics');
        \\const same = method === desc.value && desc.writable && !desc.enumerable && desc.configurable;
        \\String.prototype.italics = String.prototype.bold;
        \\same && 'x'.italics() === '<b>x</b>' && method.name === 'italics' && method.length === 0 &&
        \\String.prototype.anchor.length === 1 && String.prototype.trimLeft === String.prototype.trimStart;
    );
}

test "CreateHTML expansion and work limits discard earlier writes" {
    const state = try fixture();
    defer std.testing.allocator.destroy(state);
    _ = try state.run("let kept = 'before';", null);
    try std.testing.expectError(error.StringLimit, state.run("kept='after'; 'a'.link('\"'.repeat(170));", null));
    try std.testing.expectError(error.WorkLimit, state.runBudget("kept='after'; 'a'.link('\"'.repeat(60));", null, 160));
    try std.testing.expectEqualStrings("before", (try state.run("kept;", null)).string.slice());
    const ok = try state.run("'a'.repeat(1017).bold();", null);
    try std.testing.expectEqual(vm.max_string, ok.string.len);
}

test "CreateHTML observing String.prototype does not displace ordinary user properties" {
    const state = try fixture();
    defer std.testing.allocator.destroy(state);
    _ = try state.run("let p = String.prototype;", null);
    const metadata_size = state.objects.property_count;
    try std.testing.expect(metadata_size <= 4);
    const result = try state.run(
        \\let data = {};
        \\for(let i=0; i<90; i++){ data[i] = i; }
        \\data[89] === 89 && 'a'.bold() === '<b>a</b>' && p.bold === 'b'.bold;
    , null);
    try std.testing.expect(result == .boolean and result.boolean);
    try std.testing.expectEqual(metadata_size + 90, state.objects.property_count);
    try std.testing.expectError(error.StringLimit, state.run("p.bold=p.big; 'a'.link('\"'.repeat(170));", null));
    try std.testing.expectEqual(metadata_size + 90, state.objects.property_count);
    try std.testing.expectEqualStrings("<b>x</b>", (try state.run("'x'.bold();", null)).string.slice());
}

test "CreateHTML prototype reflection observes descriptor order, deletion, re-add, seal and freeze" {
    try expectTrue(
        \\const p=String.prototype;
        \\p.extra='x';
        \\Object.defineProperty(p,'big',{enumerable:true});
        \\const first=Object.keys(p).join();
        \\delete p.big;
        \\const missing = !('big' in p);
        \\p.big=p.bold;
        \\const second=Object.keys(p).join();
        \\Object.seal(p);
        \\p.small=p.bold;
        \\const changed = 'x'.small();
        \\Object.freeze(p);
        \\const desc = Object.getOwnPropertyDescriptor(p, 'link');
        \\first==='big,extra' && missing && second==='extra,big' && changed==='<b>x</b>' &&
        \\Object.isFrozen(p) && !desc.writable && !desc.configurable && !desc.enumerable;
    );
}
