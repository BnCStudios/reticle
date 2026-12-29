//! The pages and worker scripts that upstream's server makes for tests that
//! consist of a script only. They are those of upstream's `serve.py`, which gives
//! `GLOBAL` to no window module, and to a worker module only after its imports ran.

const std = @import("std");
const markup = @import("markup.zig");
const meta = @import("meta.zig");
const Files = @import("files.zig").Files;

pub const Made = struct {
    content_type: []const u8,
    body: []const u8,
    /// The file that the page was made for; its `.headers` count.
    path: []const u8,
};

const Form = struct {
    /// The end of the requested path.
    ending: []const u8,
    /// The end of the file's path in its place.
    file: []const u8,
    /// The end of the path that the page loads.
    loads: []const u8,
    kind: enum { window, window_module, worker, worker_module, shared_worker, shared_worker_module, classic_script, module_script },
    any: bool = false,
};

// The longer endings come first.
const forms = [_]Form{
    .{ .ending = ".any.worker.html", .file = ".any.js", .loads = ".any.worker.js", .kind = .worker, .any = true },
    .{ .ending = ".any.worker-module.html", .file = ".any.js", .loads = ".any.worker-module.js", .kind = .worker_module, .any = true },
    .{ .ending = ".any.sharedworker.html", .file = ".any.js", .loads = ".any.worker.js", .kind = .shared_worker, .any = true },
    .{ .ending = ".any.sharedworker-module.html", .file = ".any.js", .loads = ".any.worker-module.js", .kind = .shared_worker_module, .any = true },
    .{ .ending = ".any.window-module.html", .file = ".any.js", .loads = ".any.js", .kind = .window_module, .any = true },
    .{ .ending = ".any.html", .file = ".any.js", .loads = ".any.js", .kind = .window, .any = true },
    .{ .ending = ".any.worker.js", .file = ".any.js", .loads = ".any.js", .kind = .classic_script, .any = true },
    .{ .ending = ".any.worker-module.js", .file = ".any.js", .loads = ".any.js", .kind = .module_script, .any = true },
    .{ .ending = ".worker.html", .file = ".worker.js", .loads = ".worker.js", .kind = .worker },
    .{ .ending = ".window.html", .file = ".window.js", .loads = ".window.js", .kind = .window },
};

/// Null if the path is not one of a made page, or its script does not exist.
pub fn make(arena: std.mem.Allocator, files: Files, path: []const u8, query: ?[]const u8) !?Made {
    const form = for (forms) |form| {
        if (std.mem.endsWith(u8, path, form.ending)) break form;
    } else return null;
    const start = path[0 .. path.len - form.ending.len];
    const file = try std.mem.concat(arena, u8, &.{ start, form.file });
    const text = try files.read(arena, file) orelse return null;
    const target = try std.mem.concat(arena, u8, &.{ "/", start, form.loads });
    const is_script = form.kind == .classic_script or form.kind == .module_script;

    var head: std.ArrayList(u8) = .empty;
    var scripts: std.ArrayList(u8) = .empty;
    var entries = meta.entries(text);
    while (entries.next()) |entry| {
        if (std.mem.eql(u8, entry.key, "script")) {
            switch (form.kind) {
                .classic_script => try scripts.print(arena, "importScripts(\"{s}\")\n", .{try quoted(arena, entry.value)}),
                .module_script => try scripts.print(arena, "import \"{s}\";\n", .{try quoted(arena, entry.value)}),
                else => try scripts.print(arena, "<script src=\"{s}\"></script>\n", .{try markup.escape(arena, entry.value)}),
            }
        } else if (std.mem.eql(u8, entry.key, "title")) {
            if (is_script)
                try head.print(arena, "self.META_TITLE = \"{s}\";\n", .{try quoted(arena, entry.value)})
            else
                try head.print(arena, "<title>{s}</title>\n", .{try markup.escape(arena, entry.value)});
        } else if (!is_script and std.mem.eql(u8, entry.key, "timeout") and std.mem.eql(u8, entry.value, "long")) {
            try head.appendSlice(arena, "<meta name=\"timeout\" content=\"long\">\n");
        }
    }

    var out: std.ArrayList(u8) = .empty;
    if (is_script) {
        try out.print(arena, "{s}\n" ++ worker_global, .{head.items});
        switch (form.kind) {
            .classic_script => try out.print(arena, "importScripts(\"/resources/testharness.js\");\n{s}" ++ "importScripts(\"{s}\");\n", .{ scripts.items, target }),
            else => try out.print(arena, "import \"/resources/testharness.js\";\n{s}" ++ "import \"{s}\";\n", .{ scripts.items, target }),
        }
        try out.appendSlice(arena, "done();\n");
        return .{ .content_type = "text/javascript", .body = out.items, .path = file };
    }
    try out.print(arena, "<!doctype html>\n<meta charset=utf-8>\n{s}", .{head.items});
    if (form.any and form.kind == .window) try out.appendSlice(arena, window_global);
    try out.appendSlice(arena, "<script src=\"/resources/testharness.js\"></script>\n<script src=\"/resources/testharnessreport.js\"></script>\n");
    const search = if (query) |q| try std.mem.concat(arena, u8, &.{ "?", q }) else "";
    switch (form.kind) {
        .window => try out.print(arena, "{s}<div id=log></div>\n<script src=\"{s}\"></script>\n", .{ scripts.items, target }),
        .window_module => try out.print(arena, "{s}<div id=log></div>\n<script type=module src=\"{s}\"></script>\n", .{ scripts.items, target }),
        .worker => try worker(arena, &out, "Worker", target, search, ""),
        .worker_module => try worker(arena, &out, "Worker", target, search, ", { type: \"module\" }"),
        .shared_worker => try worker(arena, &out, "SharedWorker", target, search, ""),
        .shared_worker_module => try worker(arena, &out, "SharedWorker", target, search, ", { type: \"module\" }"),
        .classic_script, .module_script => unreachable,
    }
    return .{ .content_type = "text/html", .body = out.items, .path = file };
}

fn worker(arena: std.mem.Allocator, out: *std.ArrayList(u8), kind: []const u8, target: []const u8, search: []const u8, options: []const u8) !void {
    try out.print(arena, "<div id=log></div>\n<script>\nfetch_tests_from_worker(new {s}(\"{s}{s}\"{s}));\n</script>\n", .{ kind, target, search, options });
}

fn quoted(arena: std.mem.Allocator, text: []const u8) ![]const u8 {
    return std.mem.replaceOwned(u8, arena, try std.mem.replaceOwned(u8, arena, text, "\\", "\\\\"), "\"", "\\\"");
}

const window_global =
    \\<script>
    \\self.GLOBAL = {
    \\  isWindow: function() { return true; },
    \\  isWorker: function() { return false; },
    \\  isShadowRealm: function() { return false; },
    \\};
    \\</script>
    \\
;

const worker_global =
    \\self.GLOBAL = {{
    \\  isWindow: function() {{ return false; }},
    \\  isWorker: function() {{ return true; }},
    \\  isShadowRealm: function() {{ return false; }},
    \\}};
    \\
;
