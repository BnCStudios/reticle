const std = @import("std");
const storage_mod = @import("storage");
const dom_runtime_mod = @import("dom_runtime");
const js_mod = @import("js");
const computed_style = @import("../computed_style.zig");
const engine_mod = @import("../engine.zig");
const loads_mod = @import("loads.zig");
const state_mod = @import("state.zig");

const Dom = dom_runtime_mod.Dom;
const NodeId = dom_runtime_mod.NodeId;
const none = dom_runtime_mod.none;
const BrowserEngine = engine_mod.BrowserEngine;
const EngineState = state_mod.EngineState;

pub fn setCspHeader(self: *BrowserEngine, header_value: ?[]const u8) !void {
    const st = self.state;
    const csp = if (st.devtools.overrides.bypasses_csp) null else try collectCsp(st.allocator, header_value, &st.dom);
    if (st.csp) |*old| old.deinit();
    st.csp = csp;
}

pub fn cspPolicies(self: *const BrowserEngine) ?*const storage_mod.policy.CspList {
    if (self.state.csp) |*c| return c;
    return null;
}

pub fn cspViolations(self: *const BrowserEngine) []const storage_mod.policy.CspViolation {
    if (self.state.csp) |*c| return c.violations.items;
    return &.{};
}

pub fn checkCsp(
    self: *BrowserEngine,
    directive: storage_mod.policy.Directive,
    target_url: ?[]const u8,
    nonce: ?[]const u8,
    inline_text: ?[]const u8,
) !bool {
    const st = self.state;
    if (st.csp) |*csp| {
        const allowed = try csp.enforce(directive, &st.current_origin, target_url, nonce, inline_text);
        if (!allowed) {
            try st.devtools.noteCspViolation(
                st.epoch_s,
                st.timers.now_ms,
                directive,
                target_url orelse "inline",
            );
        }
        return allowed;
    }
    return true;
}

/// What the policies of the page judge a request by. Kept with it, for its redirects.
pub const Rules = struct {
    directive: storage_mod.policy.Directive,
    nonce: ?[]const u8 = null,
    /// Whether nothing in the page uses the file yet, as with `rel=prefetch`.
    is_hint: bool = false,
    /// Whether a script asks and not the parser.
    is_by_script: bool = false,
    /// As in `CspList` when the request was made.
    position: u32 = std.math.maxInt(u32),

    pub fn copy(self: Rules, allocator: std.mem.Allocator) !Rules {
        var own = self;
        if (self.nonce) |nonce| own.nonce = try allocator.dupe(u8, nonce);
        return own;
    }

    /// Only for a copy.
    pub fn deinit(self: *Rules, allocator: std.mem.Allocator) void {
        if (self.nonce) |nonce| allocator.free(nonce);
        self.* = undefined;
    }
};

/// The rules for a request at this moment. They have `nonce` only until they are copied.
pub fn rulesFor(self: *const BrowserEngine, directive: storage_mod.policy.Directive, nonce: ?[]const u8) Rules {
    var rules: Rules = .{ .directive = directive, .nonce = nonce };
    if (self.state.csp) |*csp| rules.position = csp.position;
    return rules;
}

/// Asks the policies about a file at `url`, to which redirects led from `first_url` if that is given.
pub fn allowsRequest(self: *BrowserEngine, rules: Rules, url: []const u8, first_url: ?[]const u8) !bool {
    const st = self.state;
    const csp = if (st.csp) |*list| list else return true;
    const before = csp.position;
    defer csp.position = before;
    csp.position = rules.position;
    const allowed = try csp.enforceRequest(&st.current_origin, .{
        .directive = rules.directive,
        .url = url,
        .first_url = first_url,
        .nonce = rules.nonce,
        .is_hint = rules.is_hint,
        .is_by_script = rules.is_by_script,
    });
    if (!allowed) try st.devtools.noteCspViolation(st.epoch_s, st.timers.now_ms, rules.directive, first_url orelse url);
    return allowed;
}

/// Asks the policies about the text of a `<script>` element.
pub fn allowsInlineScript(self: *BrowserEngine, rules: Rules, text: []const u8) !bool {
    const st = self.state;
    const csp = if (st.csp) |*list| list else return true;
    if (try csp.enforceInline(rules.directive, rules.nonce, text, rules.is_by_script)) return true;
    try st.devtools.noteCspViolation(st.epoch_s, st.timers.now_ms, rules.directive, "inline");
    return false;
}

/// Whether a request that began at `first_url` may go on to `next`: Fetch, "HTTP-redirect fetch".
pub fn allowsHop(self: *BrowserEngine, rules: ?Rules, first_url: []const u8, next: []const u8) !bool {
    const url = loads_mod.withoutFragment(next);
    const is_allowed = allowed: {
        if (!std.ascii.startsWithIgnoreCase(url, "https://") and !std.ascii.startsWithIgnoreCase(url, "http://")) break :allowed false;
        self.checkUrlAllowed(url) catch |err| if (err == error.OutOfMemory) return err else break :allowed false;
        break :allowed if (rules) |known| try allowsRequest(self, known, url, first_url) else true;
    };
    if (!is_allowed) self.state.console.push(.err, "redirect blocked") catch {};
    return is_allowed;
}

/// Lets the policies of the page decide about `eval` and functions made from text.
pub fn codePolicy(st: *EngineState) js_mod.CodePolicy {
    return .{ .ctx = st, .allows = allowsCode };
}

fn allowsCode(ctx: ?*anyopaque, _: js_mod.CodePolicy.Kind, _: []const u8) anyerror!bool {
    const st: *EngineState = @ptrCast(@alignCast(ctx.?));
    const csp = if (st.csp) |*c| c else return true;
    if (try csp.enforceEval()) return true;
    try st.devtools.noteCspViolation(st.epoch_s, st.timers.now_ms, .script_src, "eval");
    return false;
}

/// What `<img>` and `<link>` elements load is asked about when they load it.
pub fn auditSubresourceCsp(self: *BrowserEngine) !void {
    if (self.state.csp == null) return;
    try self.decideAllStyles(.by_place);
}

/// The decisions about `<style>` elements, or null when the page has no policy.
pub fn styleDecisions(self: *BrowserEngine) !?*const computed_style.StyleDecisions {
    if (self.state.csp == null) return null;
    try self.decideStyles();
    return &self.state.style_decisions;
}

/// Asks the policies about each `<style>` and style attribute that was inserted or changed since the
/// last call. As in Chrome, a later policy or nonce does not change what was decided.
pub fn decideStyles(self: *BrowserEngine) !void {
    const dom_ = &self.state.dom;
    while (dom_.firstChangedStyle()) |id| : (dom_.dropChangedStyle()) {
        if (self.state.csp == null) continue;
        const changed = dom_.get(id).?.style_changed;
        if (changed.sheet) try decideStyle(self, id);
        if (changed.attribute) try decideStyleAttribute(self, id);
    }
}

/// Asks the policies about every `<style>` and style attribute. `.by_place` applies only the policies
/// that come before the element.
pub fn decideAllStyles(self: *BrowserEngine, order: enum { by_place, now }) !void {
    const st = self.state;
    defer if (st.csp) |*csp| if (order == .by_place) {
        csp.position = std.math.maxInt(u32);
    };
    var nodes = st.dom.nodes.iterator();
    while (nodes.next()) |entry| {
        const id, const n = .{ entry.id, entry.node };
        if (n.kind != .element or st.dom.otherView(id) != null) continue;
        if (st.csp) |*csp| if (order == .by_place) {
            csp.position = id;
        };
        if (std.mem.eql(u8, n.tag, "style")) try decideStyle(self, id);
        if (n.attrs.items.len > 0 and st.dom.hasAttribute(id, "style")) try decideStyleAttribute(self, id);
    }
}

/// Without a policy against it, what script made of the attribute stays.
fn decideStyleAttribute(self: *BrowserEngine, id: NodeId) !void {
    const st = self.state;
    if (st.csp == null) return;
    const text = st.dom.getAttribute(id, "style") orelse return;
    if (try self.checkCsp(.style_src_attr, null, null, text)) return;
    st.console.push(.err, "csp blocked style attribute") catch {};
    try st.dom.setStyleText(id, "");
}

fn decideStyle(self: *BrowserEngine, id: NodeId) !void {
    const st = self.state;
    if (!st.dom.isConnected(id)) return;
    const text = try st.dom.getChildText(st.allocator, id);
    defer st.allocator.free(text);
    try st.style_decisions.ensureUnusedCapacity(st.allocator, 1);
    // An empty one breaks no policy, but script could put rules into its sheet.
    if (text.len == 0) {
        const allowed = if (st.csp) |*csp| csp.allows(.style_src_elem, &st.current_origin, null, st.dom.getNonce(id)) else true;
        return st.style_decisions.putAssumeCapacity(id, allowed);
    }
    const allowed = try self.checkCsp(.style_src_elem, null, st.dom.getNonce(id), text);
    if (!allowed) st.console.push(.err, "csp blocked inline style") catch {};
    st.style_decisions.putAssumeCapacity(id, allowed);
}

/// The policies of the response header and of each `<meta>` in the head, or null without any. The
/// parser numbers nodes in document order, so an element's id says which `<meta>` came before it.
pub fn collectCsp(allocator: std.mem.Allocator, header: ?[]const u8, doc: *const Dom) !?storage_mod.policy.CspList {
    var list = storage_mod.policy.CspList.init(allocator);
    errdefer list.deinit();
    if (header) |value| try list.addHeader(value);

    try addMetaPolicies(&list, doc, false);
    return if (list.entries.items.len > 0) list else null;
}

/// Adds those that the parser found in the head of a document to the ones that its window has.
pub fn takeMetaPolicies(st: *EngineState) !void {
    if (st.devtools.overrides.bypasses_csp or newMetaPolicy(null, &st.dom, headStart(&st.dom)) == null) return;
    if (st.csp == null) st.csp = .init(st.allocator);
    try addMetaPolicies(&st.csp.?, &st.dom, false);
}

/// The next `<meta>` with a policy that `list` does not have, from `start` on among its siblings.
pub fn newMetaPolicy(list: ?*const storage_mod.policy.CspList, doc: *const Dom, start: NodeId) ?NodeId {
    var id = start;
    while (doc.get(id)) |n| : (id = n.next_sibling) {
        if (n.kind != .element or !std.mem.eql(u8, n.tag, "meta") or !doc.hasAttribute(id, "content")) continue;
        if (list) |known| if (known.hasMeta(id)) continue;
        const equiv = doc.getAttribute(id, "http-equiv") orelse continue;
        if (std.ascii.eqlIgnoreCase(equiv, "content-security-policy")) return id;
    }
    return null;
}

pub fn headStart(doc: *const Dom) NodeId {
    return if (doc.get(doc.head_id)) |head| head.first_child else none;
}

/// Adds the policies of the `<meta>` elements in the head that `list` does not have yet.
pub fn addMetaPolicies(list: *storage_mod.policy.CspList, doc: *const Dom, by_script: bool) !void {
    var start = headStart(doc);
    while (newMetaPolicy(list, doc, start)) |id| : (start = doc.get(id).?.next_sibling) {
        try list.addMeta(doc.getAttribute(id, "content").?, id, by_script);
    }
}
