const std = @import("std");
const engine_mod = @import("engine");
const support = @import("input_support.zig");

const BrowserEngine = engine_mod.BrowserEngine;
const Dialogs = engine_mod.dialogs;
const testing = std.testing;
const expectJs = support.expectJs;

/// Answers every dialog, and notes what came.
const Person = struct {
    accepts: bool = true,
    text: ?[]const u8 = null,
    asked: usize = 0,
    last: Dialogs.Kind = .alert,

    fn wait(ctx: *anyopaque, kind: Dialogs.Kind) anyerror!Dialogs.Answer {
        const self: *Person = @ptrCast(@alignCast(ctx));
        self.asked += 1;
        self.last = kind;
        return .{ .is_accepted = self.accepts, .text = if (self.text) |text| try testing.allocator.dupe(u8, text) else null };
    }
};

fn open(person: *Person) !BrowserEngine {
    var engine: BrowserEngine = try .init(testing.allocator, .{ .dialogs = .{ .ctx = person, .wait = Person.wait } });
    errdefer engine.deinit();
    try support.cdpOk(&engine, "{{\"id\":1,\"method\":\"Page.enable\"}}", .{});
    return engine;
}

const page = "<!doctype html><title>one</title><iframe srcdoc='<p>in</p>'></iframe>";

test "without anybody to ask dialogs return at once" {
    var engine = try support.initEngine();
    defer engine.deinit();
    try engine.navigateHtml(support.page_url, page);
    try expectJs(&engine, "JSON.stringify([alert('x'), confirm('x'), prompt('x', 'y'), alert.length, typeof frames[0].confirm])", "[null,false,null,0,\"function\"]");
    try expectJs(&engine, "try { confirm(Symbol()) } catch (e) { e.name }", "TypeError");
}

test "a dialog cannot be shown from a sandbox, nor a longer text than a client is to get" {
    var person: Person = .{ .text = "t" };
    var engine = try open(&person);
    defer engine.deinit();
    try engine.navigateHtmlWithHeaders(support.page_url, page, .{ .content_security_policy = "sandbox allow-scripts" });
    try expectJs(&engine, "String([confirm('x'), prompt('x')])", "false,");
    try testing.expectEqual(0, person.asked);
    try engine.navigateHtml(support.page_url, page);
    while (engine.popDevToolsEvent()) |text| testing.allocator.free(text);
    try expectJs(&engine, "prompt('\u{e4}'.repeat(200000), 'z'.repeat(300000))", "t");
    try testing.expectEqual(1, person.asked);
    const text = engine.popDevToolsEvent().?;
    defer testing.allocator.free(text);
    try testing.expect(std.mem.startsWith(u8, text, "{\"method\":\"Page.javascriptDialogOpening\""));
    try testing.expect(text.len > (512 << 10) and text.len < (513 << 10));
    try testing.expect(std.unicode.utf8ValidateSlice(text));
}

test "a page that was used can keep the user, also with a frame" {
    var person: Person = .{ .accepts = false };
    var engine = try open(&person);
    defer engine.deinit();
    try engine.navigateHtml(support.page_url, "<!doctype html><title>zero</title>");
    try engine.navigateHtml(support.page_url, page);
    try expectJs(&engine, "var told = 0; frames[0].onbeforeunload = e => { told++; e.preventDefault(); location = '#x'; alert(1) }; 1", "1");
    // Nobody has used it.
    try testing.expect(try engine.mayLeave());
    try testing.expectEqual(0, person.asked);
    try support.cdpOk(&engine, "{{\"id\":1,\"method\":\"Runtime.evaluate\",\"params\":{{\"expression\":\"1\",\"userGesture\":true}}}}", .{});
    // Only the frame is against it, and in that nothing was done.
    try testing.expect(try engine.mayLeave());
    try expectJs(&engine, "onbeforeunload = e => { e.returnValue = 'x' }; told", "2");
    try testing.expect(!try engine.mayLeave());
    try testing.expectEqual(1, person.asked);
    try testing.expectEqual(.beforeunload, person.last);
    try testing.expect(!try engine.go(-1));
    try testing.expect(!try engine.reload());
    try expectJs(&engine, "document.title + told + location.hash", "one5");
    person.accepts = true;
    try testing.expect(try engine.go(-1));
    try expectJs(&engine, "document.title", "zero");
    try testing.expectEqual(4, person.asked);
}

test "the listeners that let the user go do not hear of it again" {
    var person: Person = .{};
    var engine = try open(&person);
    defer engine.deinit();
    try engine.navigateHtml(support.page_url, page);
    try expectJs(&engine, "onbeforeunload = () => { localStorage.setItem('n', Number(localStorage.getItem('n')) + 1) }; 1", "1");
    try testing.expect(try engine.mayLeave());
    try engine.navigateHtml(support.page_url, page);
    try expectJs(&engine, "localStorage.getItem('n')", "1");
}
