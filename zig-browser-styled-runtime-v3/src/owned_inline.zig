//! Single-script, explicitly owned local navigation document.
//! The trusted caller supplies separate pins and fetched response bodies
//! after authenticating loopback transport, MIME, response and byte limits.
const std = @import("std");
const html = @import("browser_tree");
const vm = @import("vm");
const journey = @import("journey_http.zig");
const Allocator = std.mem.Allocator;
const max_nodes = 128;
const max_document = 1024 * 1024;
const Digest = [32]u8;

/// The owner installs one exact script resource for the authenticated
/// initial document only. A script tag is never itself authority to load.
pub const Classic = struct {
    path: []const u8,
    digest: Digest,
    size: usize,

    pub fn validate(self: Classic) !void {
        _ = try journey.Path.absolute(self.path);
        if (self.size == 0 or self.size > vm.max_source or self.path[self.path.len - 1] == '/' or
            std.mem.startsWith(u8, self.path, "/.captured-foreign-css/"))
            return error.InvalidOwnedScriptRoute;
    }
};
pub const Resource = struct {
    pin: Classic,
    ctx: *anyopaque,
    load: *const fn (*anyopaque, u16, []const u8, []u8) anyerror![]const u8,
};
pub const Authority = struct {
    port: u16,
    path: []const u8,
    document: Digest,
    stylesheet_path: []const u8,
    stylesheet: Digest,
    external: ?Resource = null,
    click_events: bool = false,
};
pub const Responses = struct {
    port: u16,
    path: []const u8,
    document: []const u8,
    stylesheet_path: []const u8,
    stylesheet: []const u8,
};

const Leaf = struct {
    anchor: u16,
    id: []const u8,
    href: vm.String,
    text: vm.String,
};

/// The owner can pass this typed mutation to projection. Never splice the
/// script source or substitute a different HTML document. Element order
/// includes authored start tags only; text node indices are not identities.
pub const Revision = struct {
    document: Digest,
    anchor_tag: html.Span,
    id: []const u8,
    text: []const u8,
    href: []const u8,
    generation: u32,
    canceled: bool = false,
};

pub const Document = struct {
    allocator: Allocator,
    arena: std.heap.ArenaAllocator,
    digest: Digest,
    source: []const u8,
    stylesheet_href: []const u8,
    stylesheet: []const u8,
    path: journey.Path,
    rows: []const html.DomRow,
    leaf: Leaf,
    realm: *vm.OwnedDomRealm,
    generation: u32 = 1,
    ready: bool = false,

    /// Complete admission precedes all script effects. No stylesheet or
    /// document redirects. External code needs an independent resource pin.
    pub fn create(a: Allocator, pins: Authority, response: Responses) !*Document {
        if (pins.port == 0 or pins.port != response.port or
            !equal(pins.path, response.path) or !equal(pins.stylesheet_path, response.stylesheet_path) or
            equal(pins.path, pins.stylesheet_path) or response.document.len > max_document or
            response.stylesheet.len == 0 or response.stylesheet.len > max_document or
            !equal(&pins.document, &sha(response.document)) or !equal(&pins.stylesheet, &sha(response.stylesheet)))
            return error.InvalidInlineAuthority;
        const path = try journey.Path.absolute(pins.path);
        const self = try a.create(Document);
        errdefer a.destroy(self);
        var arena: std.heap.ArenaAllocator = .init(a);
        errdefer arena.deinit();
        const aa = arena.allocator();
        const source = try aa.dupe(u8, response.document);
        const parsed = try html.parseDomWithMode(aa, source, .{ .bytes = max_document, .nodes = max_nodes, .depth = 64 });
        if (parsed.mode != .standards) return error.InlineMarkup;
        const rows = parsed.rows;
        var leaf: ?Leaf = null;
        const Script = union(enum) { text: []const u8, external: Resource };
        var script: ?Script = null;
        var stylesheet: ?[]const u8 = null;
        for (rows, 0..) |row, i| {
            if (row.kind == .text) {
                const parent = rows[row.parent orelse return error.InlineMarkup];
                if (!is(parent, "a") and !is(parent, "script") and std.mem.trim(u8, row.value, " \r\n\t\x0c").len > 0)
                    return error.InlineMarkup;
                continue;
            }
            if (script != null or row.origin != .authored or row.start_tag == null or
                !equal(row.namespace orelse "", "http://www.w3.org/1999/xhtml")) return error.InlineMarkup;
            if (is(row, "html") or is(row, "head") or is(row, "body")) {
                if (row.attributes.len != 0) return error.InlineMarkup;
                continue;
            }
            const parent = rows[row.parent orelse return error.InlineMarkup];
            if (is(row, "link")) {
                if (!is(parent, "head") or stylesheet != null or row.attributes.len != 2 or
                    !std.ascii.eqlIgnoreCase(attr(row, "rel") orelse "", "stylesheet")) return error.InlineMarkup;
                const resolved = try path.resolve(attr(row, "href") orelse return error.InlineMarkup);
                if (!equal(resolved.slice(), pins.stylesheet_path)) return error.InvalidInlineAuthority;
                stylesheet = attr(row, "href").?;
            } else if (is(row, "a")) {
                if (!is(parent, "body") or leaf != null or row.attributes.len != 2) return error.InlineMarkup;
                const id = attr(row, "id") orelse return error.InlineMarkup;
                if (id.len == 0 or id.len > 64) return error.InlineMarkup;
                const href = attr(row, "href") orelse return error.InlineMarkup;
                _ = try path.resolve(href);
                const text = try leafText(rows, i);
                leaf = .{ .anchor = @intCast(i), .id = id, .href = try vm.String.init(href), .text = try vm.String.init(text) };
            } else if (is(row, "script")) {
                if (!is(parent, "body") or leaf == null or stylesheet == null) return error.InlineMarkup;
                if (pins.external) |resource| {
                    try resource.pin.validate();
                    const raw = attr(row, "src") orelse return error.InlineMarkup;
                    const route = try path.resolve(raw);
                    if (!equal(route.slice(), resource.pin.path) or equal(resource.pin.path, pins.path) or equal(resource.pin.path, pins.stylesheet_path))
                        return error.InvalidOwnedScriptRoute;
                    // Require the literal attribute spelling in this profile.
                    // A normalized DOM alone cannot prove no duplicates,
                    // character references, extra flags or script body.
                    const span = row.start_tag.?;
                    const prefix = "<script src=\"";
                    const tag = source[span.start..span.end];
                    if (row.attributes.len != 1 or tag.len != prefix.len + raw.len + 2 or
                        !std.mem.startsWith(u8, tag, prefix) or !equal(tag[prefix.len..][0..raw.len], raw) or
                        !std.mem.endsWith(u8, tag, "\">") or !std.mem.startsWith(u8, source[span.end..], "</script>"))
                        return error.InlineMarkup;
                    script = .{ .external = resource };
                    continue;
                }
                if (row.attributes.len != 0) return error.InlineMarkup;
                const text = try leafText(rows, i);
                const after = row.start_tag.?.end;
                if (text.len == 0 or text.len > vm.max_source or !std.mem.startsWith(u8, source[after..], text) or
                    !std.ascii.startsWithIgnoreCase(source[after + text.len ..], "</script>")) return error.InlineMarkup;
                script = .{ .text = text };
            } else return error.InlineMarkup;
        }
        // No script request until all markup and route checks succeeded.
        const admitted = script orelse return error.InlineMarkup;
        const code = switch (admitted) {
            .text => |text| text,
            .external => |resource| bytes: {
                const storage = try aa.alloc(u8, resource.pin.size);
                const loaded = try resource.load(resource.ctx, pins.port, resource.pin.path, storage);
                if (loaded.len != storage.len or loaded.ptr != storage.ptr or !std.unicode.utf8ValidateSlice(loaded) or
                    std.mem.startsWith(u8, loaded, "\xef\xbb\xbf")) return error.InvalidOwnedScriptResponse;
                break :bytes loaded;
            },
        };
        const code_digest = if (pins.external) |resource| resource.pin.digest else sha(code);
        const held_sheet = try aa.dupe(u8, response.stylesheet);
        self.* = .{ .allocator = a, .arena = arena, .digest = pins.document, .source = source, .stylesheet = held_sheet, .stylesheet_href = stylesheet.?, .path = path, .rows = rows, .leaf = leaf.?, .realm = undefined };
        self.realm = try vm.OwnedDomRealm.create(a, code, code_digest, .{
            .ctx = self,
            .root = root,
            .by_id = byId,
            .by_tag = byTag,
            .count = count,
            .attribute = attribute,
            .set_attribute = setAttribute,
            .remove = refuse,
            .append_to_document = refuse,
        }, .{ .text = read, .set_text = setText, .set_href = setHref, .click_events = pins.click_events });
        self.ready = true;
        return self;
    }

    pub fn copyText(_: *Document, value: []const u8) !vm.String {
        return vm.String.init(value);
    }

    pub fn deinit(self: *Document) void {
        self.realm.deinit();
        self.arena.deinit();
        self.allocator.destroy(self);
    }

    /// A borrowed view valid only until another turn. The renderer must
    /// verify the document digest and exact anchor span before applying it.
    pub fn revision(self: *const Document) !Revision {
        if (!self.ready) return error.InvalidInlineState;
        return .{ .document = self.digest, .anchor_tag = self.rows[self.leaf.anchor].start_tag.?, .id = self.leaf.id, .text = self.leaf.text.slice(), .href = self.leaf.href.slice(), .generation = self.generation };
    }

    /// Host resolves human or agent activation against the published frame
    /// first. A stale handle never runs JS; failed turns cannot be published.
    pub fn click(self: *Document, expected: u32, anchor_tag: html.Span) !Revision {
        if (!self.ready) return error.InvalidInlineState;
        if (expected != self.generation) return error.StaleGeneration;
        if (!std.meta.eql(anchor_tag, self.rows[self.leaf.anchor].start_tag.?)) return error.UnknownElement;
        const next = try std.math.add(u32, self.generation, 1);
        var route: vm.OwnedClickRoute = .{};
        var current: ?u16 = self.leaf.anchor;
        while (current) |node| {
            if (node >= self.rows.len or self.rows[node].kind != .element) return error.InvalidEventRoute;
            try route.add(.{ .element = node });
            current = self.rows[node].parent;
        }
        try route.add(.document);
        self.ready = false;
        const result = try self.realm.dispatchClickRoute(&route);
        self.generation = next;
        self.ready = true;
        var after = try self.revision();
        after.canceled = result.canceled;
        return after;
    }

    fn from(ctx: *anyopaque) *Document {
        return @ptrCast(@alignCast(ctx));
    }
    fn root(_: *anyopaque) ?u16 {
        return 0;
    }
    fn byId(ctx: *anyopaque, id: []const u8) ?u16 {
        const leaf = &from(ctx).leaf;
        return if (equal(id, leaf.id)) leaf.anchor else null;
    }
    fn byTag(ctx: *anyopaque, name: []const u8, index: u32) ?u16 {
        var seen: u32 = 0;
        for (from(ctx).rows, 0..) |row, i| {
            if (row.kind != .element or (!equal(name, "*") and !std.ascii.eqlIgnoreCase(row.value, name))) continue;
            if (seen == index) return @intCast(i);
            seen += 1;
        }
        return null;
    }
    fn count(ctx: *anyopaque, name: []const u8) usize {
        var seen: usize = 0;
        for (from(ctx).rows) |row| {
            if (row.kind == .element and (equal(name, "*") or std.ascii.eqlIgnoreCase(row.value, name))) seen += 1;
        }
        return seen;
    }
    fn attribute(ctx: *anyopaque, node: u16, key: []const u8) !?[]const u8 {
        const self = from(ctx);
        if (node >= self.rows.len) return error.UnknownElement;
        if (self.leaf.anchor == node and std.ascii.eqlIgnoreCase(key, "href")) return self.leaf.href.slice();
        return attr(self.rows[node], key);
    }
    fn setAttribute(ctx: *anyopaque, node: u16, key: []const u8, value: []const u8) !void {
        if (!std.ascii.eqlIgnoreCase(key, "href")) return error.UnsupportedEdit;
        return setHref(ctx, node, value);
    }
    fn refuse(_: *anyopaque, _: u16) !void {
        return error.UnsupportedEdit;
    }
    fn read(ctx: *anyopaque, node: u16) ![]const u8 {
        const leaf = &from(ctx).leaf;
        if (node != leaf.anchor) return error.UnsupportedEdit;
        return leaf.text.slice();
    }
    fn setText(ctx: *anyopaque, node: u16, value: []const u8) !void {
        const leaf = &from(ctx).leaf;
        if (node != leaf.anchor) return error.UnsupportedEdit;
        leaf.text = try vm.String.init(value);
    }
    fn setHref(ctx: *anyopaque, node: u16, value: []const u8) !void {
        const self = from(ctx);
        if (node != self.leaf.anchor) return error.UnsupportedEdit;
        _ = try self.path.resolve(value);
        self.leaf.href = try vm.String.init(value);
    }
};

fn leafText(rows: []const html.DomRow, i: usize) ![]const u8 {
    if (i + 1 >= rows.len or rows[i + 1].kind != .text or rows[i + 1].parent != @as(u16, @intCast(i)) or
        (i + 2 < rows.len and rows[i + 2].parent == @as(u16, @intCast(i)))) return error.InlineMarkup;
    return rows[i + 1].value;
}
fn equal(x: []const u8, y: []const u8) bool {
    return std.mem.eql(u8, x, y);
}
fn is(row: html.DomRow, name: []const u8) bool {
    return row.kind == .element and equal(row.value, name);
}
fn attr(row: html.DomRow, name: []const u8) ?[]const u8 {
    for (row.attributes) |a| if (std.ascii.eqlIgnoreCase(a.name, name)) return a.value;
    return null;
}
fn sha(bytes: []const u8) Digest {
    var result: Digest = undefined;
    std.crypto.hash.sha2.Sha256.hash(bytes, &result, .{});
    return result;
}

const Fixture = struct {
    const head = "<!doctype html><html><head><link rel=\"stylesheet\" href=\"theme.css\"></head>" ++
        "<body><a id=\"target\" href=\"next.html\">Next</a>";
    const tail = "</body></html>";
    const css = "a{display:block;width:120px;height:28px;color:#112233;text-decoration:none}";
    const listener =
        \\const target = document.getElementById("target");
        \\target.addEventListener("click", () => { target.href = "alternate.html"; });
    ;
    const source = head ++ "<script>" ++ listener ++ "\ntarget.textContent = \"Ready\";</script>" ++ tail;
    fn pins(doc: []const u8) Authority {
        return .{ .port = 8401, .path = "/docs/index.html", .document = sha(doc), .stylesheet_path = "/docs/theme.css", .stylesheet = sha(css) };
    }
    fn response(doc: []const u8) Responses {
        return .{ .port = 8401, .path = "/docs/index.html", .document = doc, .stylesheet_path = "/docs/theme.css", .stylesheet = css };
    }
    fn open(doc: []const u8) !*Document {
        return Document.create(std.testing.allocator, pins(doc), response(doc));
    }
};

test "sealed inline page retains the actual script, DOM target and click through a changed href" {
    const pins = Fixture.pins(Fixture.source);
    try std.testing.expectEqualStrings("2f0ddfb8c4d18cd717d3a3a908386821d1481ab3036d9fcc7f98951dcc5b3177", &std.fmt.bytesToHex(pins.document, .lower));
    try std.testing.expectEqualStrings("6e8b74c715afe6af1fa7bddcac3576bc7a8f554c1fe69e35958455c75d20b62a", &std.fmt.bytesToHex(pins.stylesheet, .lower));
    var buffer: [Fixture.source.len]u8 = undefined;
    @memcpy(&buffer, Fixture.source);
    const page = try Document.create(std.testing.allocator, pins, Fixture.response(&buffer));
    defer page.deinit();
    @memset(&buffer, ' ');
    const old = try page.revision();
    try std.testing.expectEqualStrings(Fixture.source, page.source);
    try std.testing.expectEqualStrings(Fixture.css, page.stylesheet);
    try std.testing.expectEqualStrings("theme.css", page.stylesheet_href);
    try std.testing.expectEqualStrings("Ready", old.text);
    try std.testing.expectEqualStrings("next.html", old.href);
    try std.testing.expectEqualStrings("<a id=\"target\" href=\"next.html\">", Fixture.source[old.anchor_tag.start..old.anchor_tag.end]);
    try std.testing.expectError(error.UnknownElement, page.click(1, .{ .start = 0, .end = 1 }));
    try std.testing.expectError(error.StaleGeneration, page.click(2, old.anchor_tag));
    const fresh = try page.click(1, old.anchor_tag);
    try std.testing.expectEqualStrings("Ready", fresh.text);
    try std.testing.expectEqualStrings("alternate.html", fresh.href);
    try std.testing.expectError(error.StaleGeneration, page.click(1, old.anchor_tag));
}

test "sealed inline rejects foreign resources, external scripts, nested leaves and invalid turns" {
    const pins = Fixture.pins(Fixture.source);
    var response = Fixture.response(Fixture.source);
    response.port += 1;
    try std.testing.expectError(error.InvalidInlineAuthority, Document.create(std.testing.allocator, pins, response));
    response = Fixture.response(Fixture.source);
    response.stylesheet = "a{}";
    try std.testing.expectError(error.InvalidInlineAuthority, Document.create(std.testing.allocator, pins, response));
    response = Fixture.response(Fixture.source);
    response.document = Fixture.source ++ " ";
    try std.testing.expectError(error.InvalidInlineAuthority, Document.create(std.testing.allocator, pins, response));
    for ([_][]const u8{
        Fixture.head ++ "<script src=\"app.js\"></script>" ++ Fixture.tail,
        Fixture.head ++ "<script>1</script><script>1</script>" ++ Fixture.tail,
        Fixture.head ++ "<script>1</script><div></div>" ++ Fixture.tail,
        Fixture.head ++ "<template><script>1</script></template>" ++ Fixture.tail,
        Fixture.head ++ "<script type=module>1</script>" ++ Fixture.tail,
        Fixture.head ++ "<a id='two' href='x'><b>B</b></a><script>1</script>" ++ Fixture.tail,
    }) |bad| try std.testing.expectError(error.InlineMarkup, Fixture.open(bad));
    const page = try Fixture.open(Fixture.head ++ "<script>const a=document.getElementById('target');a.addEventListener('click',()=>{a.textContent='changed';a.href='http://example.org';});</script>" ++ Fixture.tail);
    defer page.deinit();
    const rev = try page.revision();
    try std.testing.expectError(error.HostRejected, page.click(1, rev.anchor_tag));
    try std.testing.expectError(error.InvalidInlineState, page.revision());
}

test "sealed inline and listener-only retain schema 2 Chrome labels and resolve nested targets" {
    const code =
        \\const target = document.getElementById("target");
        \\target.addEventListener("click", () => { target.href = "nested/alternate.html"; });
    ;
    const cases = [_]struct { source: []const u8, hash: []const u8, label: []const u8 }{
        .{ .source = Fixture.head ++ "<script>" ++ code ++ "\ntarget.textContent = \"Ready\";</script>" ++ Fixture.tail, .hash = "546e4827ce51bea8965d19e8838b7f249585666ba862c55a114084126841bb6e", .label = "Ready" },
        .{ .source = Fixture.head ++ "<script>" ++ code ++ "</script>" ++ Fixture.tail, .hash = "184de4dceb520cc26075a72d4f48cb552ee5ecb1f3ecb8de150a197be4be628a", .label = "Next" },
    };
    for (cases) |case| {
        try std.testing.expectEqualStrings(case.hash, &std.fmt.bytesToHex(sha(case.source), .lower));
        const page = try Fixture.open(case.source);
        defer page.deinit();
        const old = try page.revision();
        try std.testing.expectEqualStrings(case.label, old.text);
        try std.testing.expectEqualStrings("next.html", old.href);
        const clicked = try page.click(old.generation, old.anchor_tag);
        const route = try page.path.resolve(clicked.href);
        try std.testing.expectEqualStrings("/docs/nested/alternate.html", route.slice());

        // The pinned browser actually reacquired the source on Back.
        // Reopen independently to prove those bytes start a new realm.
        // This is not a host navigation, network or history assertion.
        const reopened = try Fixture.open(case.source);
        defer reopened.deinit();
        const restored = try reopened.revision();
        try std.testing.expectEqualStrings(case.label, restored.text);
        try std.testing.expectEqualStrings("next.html", restored.href);
        try std.testing.expectEqualStrings("nested/alternate.html", (try page.revision()).href);
    }
}

test "sealed inline takes authored names, text calculations and href from current DOM values" {
    const source = "<!doctype html><html><head><link href=\"theme.css\" rel=\"stylesheet\"></head><body>" ++
        "<a href='intro.html' id='different'>Stage</a><script>" ++
        "const link=document.querySelector('#different');link.textContent += ' ' + (2+5);" ++
        "link.addEventListener('click',()=>{link.setAttribute('href','/later/'+link.getAttribute('href'));});" ++
        "</script></body></html>";
    const page = try Fixture.open(source);
    defer page.deinit();
    const view = try page.revision();
    try std.testing.expectEqualStrings("Stage 7", view.text);
    try std.testing.expectEqualStrings("intro.html", view.href);
    const clicked = try page.click(view.generation, view.anchor_tag);
    const route = try page.path.resolve(clicked.href);
    try std.testing.expectEqualStrings("/later/intro.html", route.slice());
}
