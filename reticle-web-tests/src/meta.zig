//! `// META:` lines at the top of a `.any.js`, `.window.js` or `.worker.js` file.

const std = @import("std");

pub const Entry = struct { key: []const u8, value: []const u8 };

pub const Iterator = struct {
    lines: std.mem.SplitIterator(u8, .scalar),

    pub fn next(self: *Iterator) ?Entry {
        const line = std.mem.trimEnd(u8, self.lines.next() orelse return null, "\r");
        const entry = parse(line);
        // The first line that is not one ends them.
        if (entry == null) self.lines.index = null;
        return entry;
    }

    fn parse(line: []const u8) ?Entry {
        const comment = std.mem.cutPrefix(u8, line, "//") orelse return null;
        const rest = std.mem.trimStart(u8, std.mem.cutPrefix(u8, std.mem.trimStart(u8, comment, " \t"), "META:") orelse return null, " \t");
        const mark = std.mem.indexOfScalar(u8, rest, '=') orelse return null;
        for (rest[0..mark]) |c| if (!std.ascii.isAlphanumeric(c) and c != '_') return null;
        return .{ .key = rest[0..mark], .value = rest[mark + 1 ..] };
    }
};

pub fn entries(text: []const u8) Iterator {
    return .{ .lines = std.mem.splitScalar(u8, text, '\n') };
}

/// Where a `.any.js` test runs.
pub const Global = enum {
    window,
    @"window-module",
    dedicatedworker,
    @"dedicatedworker-module",
    sharedworker,
    @"sharedworker-module",
    serviceworker,
    @"serviceworker-module",
    shadowrealm,

    /// The end of the page's URL, in the place of `.any.js`.
    pub fn suffix(self: Global) []const u8 {
        return switch (self) {
            .window => ".any.html",
            .@"window-module" => ".any.window-module.html",
            .dedicatedworker => ".any.worker.html",
            .@"dedicatedworker-module" => ".any.worker-module.html",
            .sharedworker => ".any.sharedworker.html",
            .@"sharedworker-module" => ".any.sharedworker-module.html",
            .serviceworker => ".any.serviceworker.html",
            .@"serviceworker-module" => ".any.serviceworker-module.html",
            .shadowrealm => ".any.shadowrealm.html",
        };
    }
};

pub const Globals = std.enums.EnumSet(Global);

/// `value` is that of `// META: global=`, empty without one.
pub fn globals(value: []const u8) Globals {
    if (value.len == 0) return .initMany(&.{ .window, .dedicatedworker });
    var out: Globals = .empty;
    var names = std.mem.splitScalar(u8, value, ',');
    while (names.next()) |raw| {
        const name = std.mem.trim(u8, raw, " \t");
        if (std.mem.eql(u8, name, "worker")) {
            out.setUnion(.initMany(&.{ .dedicatedworker, .sharedworker, .serviceworker }));
        } else if (std.mem.startsWith(u8, name, "shadowrealm")) {
            out.insert(.shadowrealm);
        } else if (std.meta.stringToEnum(Global, name)) |global| {
            out.insert(global);
        }
    }
    return out;
}
