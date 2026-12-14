//! Exercise the production parser DOM adapter with actual linked documents.
const std = @import("std");
const tree = @import("browser_tree");
const vm = @import("vm");
const Adapter = tree.parser_dom_host.Adapter(tree, vm);

const html =
    "<!doctype html><form id=a><input id=first name=dup><input id=second name=dup>" ++
    "<input id=upper-first name=Dup><input id=upper-second name=Dup></form>" ++
    "<form id=b><input id=b-first name=dup><input id=b-second name=dup></form><p id=proof></p>";

fn inspect(a: std.mem.Allocator, input: []const u8, adapter: *Adapter) !tree.DocumentObservation {
    return tree.observeDocumentWithParserTree(a, input, .{ .nodes = 128, .depth = 32 }, .{
        .ctx = adapter,
        .run = Adapter.run,
    });
}

fn proof(result: tree.DocumentObservation) ![]const u8 {
    for (result.rows) |row| {
        if (row.kind != .element) continue;
        var target = false;
        var value: ?[]const u8 = null;
        for (row.attributes) |attr| {
            if (attr.namespace != null) continue;
            if (std.mem.eql(u8, attr.name, "id") and std.mem.eql(u8, attr.value, "proof")) target = true;
            if (std.mem.eql(u8, attr.name, "data-proof")) value = attr.value;
        }
        if (target) return value orelse error.MissingProof;
    }
    return error.MissingProof;
}

test "live form realm caches duplicate view by exact owner and name, never by current members" {
    const script =
        \\const a = document.getElementById("a");
        \\const b = document.getElementById("b");
        \\const second = document.getElementById("second");
        \\const first = document.getElementById("first");
        \\const ca = a.elements;
        \\const cb = b.elements;
        \\const low = ca.namedItem("dup");
        \\const upper = ca.namedItem("Dup");
        \\const other = cb.namedItem("dup");
        \\let ok = low === ca.namedItem("dup") && low === ca["dup"] &&
        \\  low !== upper && low !== other && upper[0].id === "upper-first" && other[0].id === "b-first" &&
        \\  low[0] === first && low.item(1) === second;
        \\second.setAttribute("name", "new-name");
        \\ok = ok && low.length === 1 && low[0] === first && ca.namedItem("dup") === first &&
        \\  low.item(1) === null && upper.length === 2 && other.length === 2;
        \\second.setAttribute("name", "dup");
        \\ok = ok && ca.namedItem("dup") === low && low.length === 2 && low[1] === second;
        \\a.setAttribute("id", "renamed");
        \\a.remove();
        \\ok = ok && ca === a.elements && low === ca.namedItem("dup") &&
        \\  low[0].form === a && cb.namedItem("dup") === other && other[1].form === b &&
        \\  low.item(1) === second && low[1].form === a && low !== other;
        \\document.getElementById("proof").setAttribute("data-proof", ok ? "complete" : "failed");
    ;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const adapter = try a.create(Adapter);
    adapter.* = .{ .observe_forms = true };
    const observed = try inspect(a, html ++ "<script>" ++ script ++ "</script>", adapter);
    try std.testing.expectEqualStrings("complete", try proof(observed));
}

test "live form realm ends at diagnostic boundary and old handles cannot enter a second document" {
    const script =
        \\var held = document.getElementById("a").elements.namedItem("dup");
        \\document.getElementById("proof").setAttribute("data-proof", held.length === 2 ? "observed" : "failed");
    ;
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const adapter = try a.create(Adapter);
    adapter.* = .{ .observe_forms = true };
    const observed = try inspect(a, html ++ "<script>" ++ script ++ "</script>", adapter);
    try std.testing.expectEqualStrings("observed", try proof(observed));
    try std.testing.expect(adapter.state.get("held") == null);
    try std.testing.expect(adapter.state.get("document") == null);
    try std.testing.expectError(error.UnsupportedCrossScriptDomRealm, inspect(a,
        "<!doctype html><script>held.length;</script>", adapter));
}

test "live form realm refuses disabled profiles, unbranded receiver, and script submission" {
    var arena = std.heap.ArenaAllocator.init(std.testing.allocator);
    defer arena.deinit();
    const a = arena.allocator();
    const adapter = try a.create(Adapter);
    for ([_]Adapter{ .{}, .{ .observe_forms = true, .mutation_policy = .local_styled } }) |profile| {
        adapter.* = profile;
        try std.testing.expectError(error.HostRejected, inspect(a,
            html ++ "<script>document.getElementById('a').elements.length;</script>", adapter));
        try std.testing.expect(adapter.state.get("document") == null);
    }
    adapter.* = .{ .observe_forms = true };
    try std.testing.expectError(error.ScriptThrow, inspect(a,
        html ++ "<script>var get = document.getElementById('a').elements.namedItem; get('dup');</script>", adapter));
    try std.testing.expect(adapter.state.get("get") == null);
    inline for (.{ "submit", "requestSubmit" }) |method| {
        adapter.* = .{ .observe_forms = true };
        try std.testing.expectError(error.HostRejected, inspect(a,
            html ++ "<script>document.getElementById('a')." ++ method ++ "();</script>", adapter));
        try std.testing.expect(adapter.state.get("document") == null);
    }
}
