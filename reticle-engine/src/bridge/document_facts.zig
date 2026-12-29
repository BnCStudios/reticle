//! What `document` says of its page beside its nodes: the script that runs, its lists, its address
//! and whether it is shown.

const std = @import("std");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const documents = @import("documents.zig");
const font_set = @import("font_set.zig");
const members_mod = @import("members.zig");
const node_lists = @import("node_lists.zig");

const Call = members_mod.Call;
const Value = js_mod.Value;
const accessor = members_mod.accessor;
const boolean = members_mod.boolean;
const getter = members_mod.getter;
const method = members_mod.method;
const none = dom_runtime_mod.none;

pub const members: []const members_mod.Member = &.{
    getter("currentScript", currentScript),
    getter("scripts", node_lists.ofDocument(.scripts)),
    getter("forms", node_lists.ofDocument(.forms)),
    getter("images", node_lists.ofDocument(.images)),
    getter("links", node_lists.ofDocument(.links)),
    getter("anchors", node_lists.ofDocument(.anchors)),
    getter("embeds", node_lists.ofDocument(.embeds)),
    getter("plugins", node_lists.ofDocument(.embeds)),
    getter("applets", node_lists.ofDocument(.applets)),
    getter("fonts", font_set.ofDocument),
    accessor("domain", domain, setDomain),
    getter("referrer", referrer),
    getter("lastModified", lastModified),
    accessor("dir", dir, setDir),
    getter("hidden", hidden),
    getter("visibilityState", visibilityState),
    method("hasFocus", 0, hasFocus),
};

fn currentScript(it: *Call) !Value {
    return if (documents.isPage(it) and it.bridge.world == 0) try it.wrap(it.bridge.current_script) else .null_val;
}

fn domainOf(it: *Call) []const u8 {
    if (it.bridge.interfaces.domain) |chosen| return chosen.bytes;
    const origin = it.bridge.current_origin;
    return if (origin.is_opaque) "" else origin.host;
}

fn domain(it: *Call) !Value {
    return try it.string(domainOf(it));
}

/// Pages of one site are still kept apart.
fn setDomain(it: *Call) !Value {
    const wanted = try it.text(0);
    if (!documents.isPage(it)) return it.fail("SecurityError", "A browsing context is required to set a domain.", .{});
    const host = domainOf(it);
    if (host.len == 0) return it.fail("SecurityError", "Assignment is forbidden for sandboxed iframes.", .{});
    if (wanted.len == 0) return it.fail("SecurityError", "'{s}' is an empty domain.", .{wanted});
    if (std.ascii.eqlIgnoreCase(wanted, host)) return .undefined;
    const is_above = std.ascii.endsWithIgnoreCase(host, wanted) and host[host.len - wanted.len - 1] == '.';
    const is_address = std.mem.indexOfNone(u8, host, "0123456789.") == null;
    if (!is_above or is_address) return it.fail("SecurityError", "'{s}' is not a suffix of '{s}'.", .{ wanted, host });
    if (std.mem.indexOfScalar(u8, wanted, '.') == null) return it.fail("SecurityError", "'{s}' is a top-level domain.", .{wanted});
    it.bridge.interfaces.domain = (try it.string(host[host.len - wanted.len ..])).string;
    return .undefined;
}

/// Nothing tells another page from where the user comes.
fn referrer(it: *Call) !Value {
    return try it.shared("");
}

/// The engine does not learn when its page was changed, and then this is the time now.
fn lastModified(it: *Call) !Value {
    var buf: [32]u8 = undefined;
    return try it.string(js_mod.date_format.numeric(&buf, @floatFromInt(it.vm.nowMs()), it.vm.limits.time_zone));
}

fn dir(it: *Call) !Value {
    const own = it.dom().getAttribute(documents.htmlOf(it.dom(), it.id), "dir") orelse "";
    for ([_][]const u8{ "ltr", "rtl", "auto" }) |known| if (std.ascii.eqlIgnoreCase(own, known)) return try it.shared(known);
    return try it.shared("");
}

fn setDir(it: *Call) !Value {
    const text = try it.text(0);
    const html = documents.htmlOf(it.dom(), it.id);
    if (html != none) try it.dom().setAttribute(html, "dir", text);
    return .undefined;
}

fn hidden(it: *Call) !Value {
    return boolean(!documents.isPage(it));
}

fn visibilityState(it: *Call) !Value {
    return try it.shared(if (documents.isPage(it)) "visible" else "hidden");
}

fn hasFocus(it: *Call) !Value {
    return boolean(documents.isPage(it));
}
