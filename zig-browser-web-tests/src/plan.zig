//! Which files are tests, and of what kind, by the rules of upstream's
//! `tools/manifest/sourcefile.py`.

const std = @import("std");
const checkout = @import("checkout.zig");
const markup = @import("markup.zig");
const meta = @import("meta.zig");
const reference = @import("reference.zig");
const urls = @import("urls.zig");
const Files = @import("files.zig").Files;

const Reference = reference.Reference;

pub const Kind = enum {
    testharness,
    reftest,
    crashtest,
    print,
    manual,

    /// Classes of the root element that say that the page is not finished.
    /// Some crash tests use the one of reference tests.
    pub fn waitClasses(self: Kind) []const []const u8 {
        return switch (self) {
            .reftest => &.{"reftest-wait"},
            .crashtest => &.{ "test-wait", "reftest-wait" },
            .testharness, .print, .manual => &.{},
        };
    }
};

pub const Test = struct {
    /// Without scheme and host, with the variant's query or fragment.
    url: []const u8,
    kind: Kind,
    /// The page asks for more time than usual.
    long: bool = false,
    /// The page expects errors that nobody catches.
    allows_uncaught: bool = false,
    references: []const Reference = &.{},
    /// Why this runner cannot run it, in any browser.
    unsupported: ?[]const u8 = null,

    pub fn lessThan(_: void, a: Test, b: Test) bool {
        return std.mem.lessThan(u8, a.url, b.url);
    }
};

pub const Classified = union(enum) {
    support,
    tests: []const Test,
};

pub const Reason = struct {
    pub const person = "a person";
    pub const testdriver = "testdriver";
    pub const handler = "Python handler";
    pub const tls = "HTTPS or HTTP/2";
    pub const print = "printing";
    pub const shadow_realm = "ShadowRealm wrapper";
    pub const viewport = "another viewport or pixel ratio";
    pub const socket = "WebSocket server";
};

const Name = struct {
    /// Without the last extension.
    stem: []const u8,
    extension: []const u8,
    /// What follows the last hyphen, up to a dot.
    flag: []const u8,
    /// Dot-separated words after that.
    words: []const u8,

    fn of(path: []const u8) Name {
        const base = std.fs.path.basenamePosix(path);
        const extension = std.fs.path.extension(base);
        const stem = base[0 .. base.len - extension.len];
        const tail = if (std.mem.lastIndexOfScalar(u8, stem, '-')) |at| stem[at + 1 ..] else stem;
        const dot = std.mem.indexOfScalar(u8, tail, '.') orelse tail.len;
        return .{
            .stem = stem,
            .extension = extension,
            .flag = if (tail.len == stem.len) "" else tail[0..dot],
            .words = tail[@min(dot + 1, tail.len)..],
        };
    }

    fn has(self: Name, word: []const u8) bool {
        var words = std.mem.splitScalar(u8, self.words, '.');
        while (words.next()) |w| if (std.mem.eql(u8, w, word)) return true;
        return false;
    }

    /// `(^|[-_])(not)?ref[0-9]*([-_]|$)`
    fn isReference(self: Name) bool {
        var parts = std.mem.splitAny(u8, self.stem, "-_");
        while (parts.next()) |part| {
            const digits = std.mem.cutPrefix(u8, std.mem.cutPrefix(u8, part, "not") orelse part, "ref") orelse continue;
            for (digits) |c| {
                if (!std.ascii.isDigit(c)) break;
            } else return true;
        }
        return false;
    }
};

fn hasDirectory(path: []const u8, name: []const u8) bool {
    var parts = std.mem.splitScalar(u8, std.fs.path.dirnamePosix(path) orelse "", '/');
    while (parts.next()) |part| if (std.mem.eql(u8, part, name)) return true;
    return false;
}

fn isAny(text: []const u8, options: []const []const u8) bool {
    for (options) |option| if (std.mem.eql(u8, text, option)) return true;
    return false;
}

/// Whether a file with this name can only support tests, so that it need not be read.
pub fn isSupport(path: []const u8) bool {
    const name: Name = .of(path);
    const base = std.fs.path.basenamePosix(path);
    if (base[0] == '.' or std.mem.startsWith(u8, base, "MANIFEST") or isAny(base, &.{ "META.yml", "WEB_FEATURES.yml" })) return true;
    if (isAny(name.extension, &.{ ".headers", ".ini" })) return true;
    if (hasDirectory(path, "resources") or hasDirectory(path, "support") or hasDirectory(path, "tools")) return true;
    if (std.mem.startsWith(u8, path, "css/CSS2/archive/")) return true;
    if (std.mem.eql(u8, name.extension, ".js")) return !(name.has("any") or name.has("worker") or name.has("window"));
    return !isMarkup(name.extension);
}

fn isMarkup(extension: []const u8) bool {
    return isAny(extension, &.{ ".html", ".htm" }) or isXml(extension);
}

fn isXml(extension: []const u8) bool {
    return isAny(extension, &.{ ".xhtml", ".xht", ".xml", ".svg" });
}

pub fn classify(arena: std.mem.Allocator, files: Files, path: []const u8, text: []const u8) !Classified {
    if (isSupport(path)) return .support;
    const name: Name = .of(path);
    if (isAny(name.flag, &.{ "manual", "visual" })) return manual(arena, path);
    if (std.mem.eql(u8, name.extension, ".js")) return .{ .tests = try scriptTests(arena, files, path, text, name) };

    const page = try Page.read(arena, path, text);
    const url = try std.mem.concat(arena, u8, &.{ "/", path });
    if (std.mem.eql(u8, name.flag, "crash") or hasDirectory(path, "crashtests")) {
        return one(arena, .{ .url = url, .kind = .crashtest, .long = page.long, .unsupported = try obstacle(arena, files, url, text, page.scripts) });
    }
    if (std.mem.eql(u8, name.flag, "print") or hasDirectory(path, "print")) {
        return one(arena, .{ .url = url, .kind = .print, .unsupported = Reason.print });
    }
    const may_be_manual = !std.mem.eql(u8, name.stem, "") and !name.isReference() and std.mem.indexOf(u8, url, "/reference/") == null;
    if (may_be_manual and page.needs_person) return manual(arena, path);
    if (page.has_harness) {
        const tests = try arena.alloc(Test, @max(page.variants.len, 1));
        for (tests, 0..) |*t, i| t.* = .{
            .url = if (page.variants.len == 0) url else try std.mem.concat(arena, u8, &.{ url, page.variants[i] }),
            .kind = .testharness,
            .long = page.long,
            .allows_uncaught = try allowsUncaught(arena, files, url, text, page.scripts),
            .unsupported = try obstacle(arena, files, url, text, page.scripts),
        };
        return .{ .tests = tests };
    }
    if (page.references.len > 0) {
        var visited: std.ArrayList([]const u8) = .empty;
        try visited.append(arena, url);
        return one(arena, .{
            .url = url,
            .kind = .reftest,
            .long = page.long,
            .references = try followReferences(arena, files, page.references, &visited),
            .unsupported = if (page.other_viewport) Reason.viewport else try obstacle(arena, files, url, text, page.scripts),
        });
    }
    return if (may_be_manual and page.has_spec_link) manual(arena, path) else .support;
}

/// A test that a person has to do or judge.
fn manual(arena: std.mem.Allocator, path: []const u8) !Classified {
    return one(arena, .{ .url = try std.mem.concat(arena, u8, &.{ "/", path }), .kind = .manual, .unsupported = Reason.person });
}

fn one(arena: std.mem.Allocator, t: Test) !Classified {
    return .{ .tests = try arena.dupe(Test, &.{t}) };
}

fn scriptTests(arena: std.mem.Allocator, files: Files, path: []const u8, text: []const u8, name: Name) ![]const Test {
    var global_names: []const u8 = "";
    var variants: std.ArrayList([]const u8) = .empty;
    var scripts: std.ArrayList([]const u8) = .empty;
    var long = false;
    var entries = meta.entries(text);
    while (entries.next()) |entry| {
        if (std.mem.eql(u8, entry.key, "global") and global_names.len == 0) global_names = entry.value;
        if (std.mem.eql(u8, entry.key, "variant")) try variants.append(arena, entry.value);
        if (std.mem.eql(u8, entry.key, "script")) try scripts.append(arena, entry.value);
        if (std.mem.eql(u8, entry.key, "timeout")) long = long or std.mem.eql(u8, entry.value, "long");
    }
    if (variants.items.len == 0) try variants.append(arena, "");

    var out: std.ArrayList(Test) = .empty;
    const url = try std.mem.concat(arena, u8, &.{ "/", path });
    const blocked = try obstacle(arena, files, url, text, scripts.items);
    const base: Test = .{ .url = "", .kind = .testharness, .long = long, .allows_uncaught = try allowsUncaught(arena, files, url, text, scripts.items), .unsupported = blocked };
    if (name.has("any")) {
        // Upstream drops `.any` wherever it is and adds it again at the end.
        const plain = try std.mem.replaceOwned(u8, arena, url, ".any.", ".");
        const start = plain[0 .. plain.len - ".js".len];
        const globals = meta.globals(global_names);
        for (std.enums.values(meta.Global)) |global| if (globals.contains(global)) for (variants.items) |variant| {
            var t = base;
            t.url = try std.mem.concat(arena, u8, &.{ start, global.suffix(), variant });
            switch (global) {
                .serviceworker, .@"serviceworker-module" => t.unsupported = Reason.tls,
                .shadowrealm => t.unsupported = Reason.shadow_realm,
                else => {},
            }
            try out.append(arena, t);
        };
    } else {
        const ending = if (name.has("worker")) ".worker.js" else ".window.js";
        const start = std.mem.cutSuffix(u8, url, ending) orelse return &.{};
        for (variants.items) |variant| {
            var t = base;
            t.url = try std.mem.concat(arena, u8, &.{ start, ending[0 .. ending.len - ".js".len], ".html", variant });
            try out.append(arena, t);
        }
    }
    return out.items;
}

const RawReference = struct { url: []const u8, relation: reference.Relation, fuzzy: reference.Fuzzy };

/// What the markup of a file says about it.
const Page = struct {
    scripts: []const []const u8,
    variants: []const []const u8,
    references: []const RawReference,
    has_harness: bool,
    has_spec_link: bool,
    needs_person: bool,
    long: bool,
    other_viewport: bool,

    fn read(arena: std.mem.Allocator, path: []const u8, text: []const u8) !Page {
        const url = try std.mem.concat(arena, u8, &.{ "/", path });
        var scripts: std.ArrayList([]const u8) = .empty;
        var variants: std.ArrayList([]const u8) = .empty;
        var links: std.ArrayList(RawReference) = .empty;
        var fuzzies: std.ArrayList([]const u8) = .empty;
        var out: Page = .{ .scripts = &.{}, .variants = &.{}, .references = &.{}, .has_harness = false, .has_spec_link = false, .needs_person = false, .long = false, .other_viewport = false };
        var scanner: markup.Scanner = .{ .arena = arena, .text = text, .xml = isXml(std.fs.path.extension(path)) };
        while (try scanner.next()) |tag| {
            const local = if (std.mem.lastIndexOfScalar(u8, tag.name, ':')) |colon| tag.name[colon + 1 ..] else tag.name;
            if (std.mem.eql(u8, local, "script")) {
                const src = tag.get("src") orelse tag.get("href") orelse tag.get("xlink:href") orelse continue;
                if (std.mem.eql(u8, src, "/resources/testharness.js")) out.has_harness = true;
                try scripts.append(arena, src);
            } else if (std.mem.eql(u8, local, "link")) {
                const rel = tag.get("rel") orelse continue;
                const href = tag.get("href") orelse continue;
                if (std.mem.eql(u8, rel, "help")) out.has_spec_link = true;
                const relation = std.meta.stringToEnum(reference.Relation, rel) orelse continue;
                try links.append(arena, .{ .url = try urls.resolve(arena, url, href), .relation = relation, .fuzzy = .{} });
            } else if (std.mem.eql(u8, local, "meta")) {
                const name = tag.get("name") orelse continue;
                const content = tag.get("content") orelse "";
                if (std.mem.eql(u8, name, "timeout")) out.long = std.ascii.eqlIgnoreCase(content, "long");
                if (std.mem.eql(u8, name, "variant")) try variants.append(arena, content);
                if (std.mem.eql(u8, name, "fuzzy")) try fuzzies.append(arena, content);
                if (isAny(name, &.{ "viewport-size", "device-pixel-ratio" })) out.other_viewport = true;
                if (std.mem.eql(u8, name, "flags")) {
                    var flags = std.mem.tokenizeAny(u8, content, " \t\r\n");
                    while (flags.next()) |flag| {
                        if (isAny(flag, &.{ "animated", "font", "history", "interact", "paged", "speech", "userstyle" })) out.needs_person = true;
                    }
                }
            }
        }
        for (fuzzies.items) |content| {
            const colon = std.mem.lastIndexOfScalar(u8, content, ':');
            const fuzzy = try reference.parseFuzzy(content[if (colon) |c| c + 1 else 0..]);
            const target = if (colon) |c| try urls.resolve(arena, url, content[0..c]) else null;
            for (links.items) |*link| if (target == null or std.mem.eql(u8, target.?, link.url)) {
                link.fuzzy = fuzzy;
            };
        }
        // A value for one reference wins, wherever it stands.
        for (fuzzies.items) |content| if (std.mem.lastIndexOfScalar(u8, content, ':')) |c| {
            const target = try urls.resolve(arena, url, content[0..c]);
            for (links.items) |*link| if (std.mem.eql(u8, target, link.url)) {
                link.fuzzy = try reference.parseFuzzy(content[c + 1 ..]);
            };
        };
        out.scripts = scripts.items;
        out.variants = variants.items;
        out.references = links.items;
        return out;
    }
};

const max_reference_depth = 8;

fn followReferences(arena: std.mem.Allocator, files: Files, raw: []const RawReference, visited: *std.ArrayList([]const u8)) ![]const Reference {
    const out = try arena.alloc(Reference, raw.len);
    for (raw, out) |link, *entry| {
        entry.* = .{ .url = link.url, .relation = link.relation, .fuzzy = link.fuzzy };
        if (link.url[0] != '/' or visited.items.len >= max_reference_depth or isAny(link.url, visited.items)) continue;
        const path = urls.split(link.url).path[1..];
        if (!isMarkup(std.fs.path.extension(path))) continue;
        const text = try files.read(arena, path) orelse continue;
        const page = try Page.read(arena, path, text);
        if (page.references.len == 0) continue;
        try visited.append(arena, link.url);
        entry.references = try followReferences(arena, files, page.references, visited);
        _ = visited.pop();
    }
    return out;
}

/// What the page or a script that it names needs and this runner lacks. Later
/// requests of the page are not known here; the server notes those.
fn obstacle(arena: std.mem.Allocator, files: Files, url: []const u8, text: []const u8, scripts: []const []const u8) !?[]const u8 {
    if (std.mem.indexOf(u8, url, ".https.") != null or std.mem.indexOf(u8, url, ".h2.") != null) return Reason.tls;
    if (std.mem.indexOf(u8, url, ".websocket.") != null) return Reason.socket;
    var found = needs(text);
    for (scripts) |src| {
        const target = try urls.resolve(arena, url, src);
        if (std.mem.startsWith(u8, target, "/resources/testdriver")) return Reason.testdriver;
        const script = try readScript(arena, files, target) orelse continue;
        found = found orelse needs(script);
    }
    return found;
}

/// Whether the page or a script that it names says that errors nobody catches are part of the test.
fn allowsUncaught(arena: std.mem.Allocator, files: Files, url: []const u8, text: []const u8, scripts: []const []const u8) !bool {
    const setting = "allow_uncaught_exception";
    if (std.mem.indexOf(u8, text, setting) != null) return true;
    for (scripts) |src| {
        const script = try readScript(arena, files, try urls.resolve(arena, url, src)) orelse continue;
        if (std.mem.indexOf(u8, script, setting) != null) return true;
    }
    return false;
}

/// Null for the harness itself and for what is not in the checkout.
fn readScript(arena: std.mem.Allocator, files: Files, target: []const u8) !?[]const u8 {
    if (target[0] != '/' or isAny(target, &.{ "/resources/testharness.js", "/resources/testharnessreport.js" })) return null;
    return files.read(arena, urls.split(target).path[1..]);
}

fn needs(text: []const u8) ?[]const u8 {
    if (std.mem.indexOf(u8, text, "/resources/testdriver.js") != null) return Reason.testdriver;
    var from: usize = 0;
    while (std.mem.indexOfPos(u8, text, from, ".py")) |at| {
        from = at + 3;
        const before = at > 0 and (std.ascii.isAlphanumeric(text[at - 1]) or text[at - 1] == '_' or text[at - 1] == '-');
        const after = from < text.len and (std.ascii.isAlphanumeric(text[from]) or text[from] == '_');
        if (before and !after) return Reason.handler;
    }
    if (std.mem.indexOf(u8, text, "{{ports[ws]") != null or std.mem.indexOf(u8, text, "{{ports[wss]") != null) return Reason.socket;
    return null;
}
