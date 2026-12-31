//! What `reticle` is asked to do. `--help` shows the comments of the fields.

const std = @import("std");
const mcp = @import("mcp");
const punch = @import("punch");

pub const Profile = @import("host").Profile;

pub const Command = union(enum) {
    /// Print the HTML of a page as it is after its scripts
    html: Reading,
    /// Print what a page says, as Markdown
    markdown: Reading,
    /// Take a picture of a page, as PNG
    screenshot: Picture,
    /// Print a page to a PDF, with text that can be selected and links
    pdf: Paper,
    /// Read many pages, and those of the same site that they link to
    crawl: Crawling,
    /// Let Puppeteer, Playwright and other clients of the DevTools protocol use the browser
    serve: Serving,
    /// Let an agent use the browser, with the Model Context Protocol on standard input and output
    mcp: Agents,
    /// Print the version
    version: void,

    pub const descriptions = punch.docs(@embedFile("command.zig"), "Command");
};

pub const Reading = struct {
    /// An address or a file. `reticle html ADDRESS` is enough
    url: []const u8,
    /// The file to write, also -o. Without it the text goes to standard output
    out: ?[]const u8 = null,
    /// Write JSON with `url`, `title`, `status`, `settled` and the text
    json: bool = false,
    /// The size of the window
    width: u32 = 1280,
    height: u32 = 720,
    /// After so long the page counts as it is
    @"timeout-ms": u32 = 30_000,
    /// privacy: other sites inside a page get no cookies, no storage and no Referer, and requests say Sec-GPC. compat: these as in Chrome
    profile: Profile = .compat,

    pub const descriptions = punch.docs(@embedFile("command.zig"), "Reading");
};

pub const Picture = struct {
    /// An address or a file. `reticle screenshot ADDRESS` is enough
    url: []const u8,
    /// The file to write, also -o. Without it the picture goes to standard output
    out: ?[]const u8 = null,
    /// Show the whole page and not only what fits into the window
    @"full-page": bool = false,
    /// Write JSON with `url`, `title`, `status`, `settled`, `width` and `height` to standard output. This needs --out
    json: bool = false,
    /// The size of the window
    width: u32 = 1280,
    height: u32 = 720,
    /// After so long the page counts as it is
    @"timeout-ms": u32 = 30_000,
    /// privacy: other sites inside a page get no cookies, no storage and no Referer, and requests say Sec-GPC. compat: these as in Chrome
    profile: Profile = .compat,

    pub const descriptions = punch.docs(@embedFile("command.zig"), "Picture");
};

pub const Paper = struct {
    /// An address or a file. `reticle pdf ADDRESS` is enough
    url: []const u8,
    /// The file to write, also -o. Without it the PDF goes to standard output
    out: ?[]const u8 = null,
    /// The size of the paper
    format: Format = .a4,
    /// Turn the paper
    landscape: bool = false,
    /// The size of what is printed, 1 for the size that the page gives itself
    scale: f32 = 1,
    /// How much stays free at each side of the paper, in millimetres
    margin: f32 = 10,
    @"margin-top": ?f32 = null,
    @"margin-right": ?f32 = null,
    @"margin-bottom": ?f32 = null,
    @"margin-left": ?f32 = null,
    /// Leave out what lies behind text, as colours of boxes. Bright text becomes dark
    @"no-background": bool = false,
    /// Write JSON with `url`, `title`, `status`, `settled`, `pages` and `complete` to standard output. This needs --out
    json: bool = false,
    /// After so long the page counts as it is
    @"timeout-ms": u32 = 30_000,
    /// privacy: other sites inside a page get no cookies, no storage and no Referer, and requests say Sec-GPC. compat: these as in Chrome
    profile: Profile = .compat,

    pub const Format = enum { a4, letter };

    pub const descriptions = punch.docs(@embedFile("command.zig"), "Paper");
};

pub const Crawling = struct {
    /// An address to start at, or - for one in each line of standard input. `reticle crawl ADDRESS ADDRESS` is enough
    url: []const []const u8 = &.{},
    /// How many pages are open at a time, also -j
    jobs: u32 = 4,
    /// The directory for the pages, also -o. Without it their text is in the lines on standard output
    out: ?[]const u8 = null,
    /// What to keep of a page
    format: Format = .markdown,
    /// How many links away from where it started. Without it all, and 0 for no links
    depth: ?u32 = null,
    /// How many pages in all
    @"max-pages": u32 = 1000,
    /// How many requests a server gets at a time
    @"per-host": u32 = 6,
    /// Read also what robots.txt does not want to be read
    @"ignore-robots": bool = false,
    /// The size of the window
    width: u32 = 1280,
    height: u32 = 720,
    /// After so long a page counts as it is
    @"timeout-ms": u32 = 30_000,
    /// privacy: other sites inside a page get no cookies, no storage and no Referer, and requests say Sec-GPC. compat: these as in Chrome
    profile: Profile = .compat,

    pub const Format = enum { markdown, html, both };
    pub const descriptions = punch.docs(@embedFile("command.zig"), "Crawling");
};

pub const Serving = struct {
    /// The address to listen on. Whoever can reach it can read every file and server that this computer can
    host: []const u8 = "127.0.0.1",
    /// 0 for any free one. The address is in the first line on standard error
    port: u16 = 9222,
    /// Read CDP from descriptor 3 and write to 4 instead of listening on a port
    @"remote-debugging-pipe": bool = false,
    /// Inherited input and output handles on Windows
    @"remote-debugging-io-pipes": ?[]const u8 = null,
    /// Write DevToolsActivePort in this directory while listening
    @"user-data-dir": ?[]const u8 = null,
    /// Let pages of this origin use the server, * for all pages
    @"allow-origin": []const []const u8 = &.{},
    /// privacy: other sites inside a page get no cookies, no storage and no Referer, and requests say Sec-GPC. compat: these as in Chrome
    profile: Profile = .compat,
    /// The size of a new page
    width: u32 = 1280,
    height: u32 = 720,
    /// Answer agents at /mcp, with the Model Context Protocol over HTTP. They share their tabs
    mcp: bool = false,
    /// Let agents open servers of this computer and of the local network
    @"mcp-private": bool = false,
    /// Let agents open files
    @"mcp-files": bool = false,
    /// Let scripts call only this tool, such as read.text, or read.* for all of a namespace
    @"allow-tool": []const []const u8 = &.{},
    /// Let no script call this tool
    @"deny-tool": []const []const u8 = &.{},
    /// How many pages the agents may load
    @"max-page-loads": u64 = 100_000,
    /// How many tools scripts may call in a minute
    @"calls-per-minute": u64 = 3_000,
    /// How deep the JSON of a message may be nested, at most 512
    @"max-json-depth": u32 = 32,

    pub const descriptions = punch.docs(@embedFile("command.zig"), "Serving");
};

pub const Agents = struct {
    /// Let the agent open servers of this computer and of the local network
    private: bool = false,
    /// Let the agent open files
    files: bool = false,
    /// Let scripts call only this tool, such as read.text, or read.* for all of a namespace
    @"allow-tool": []const []const u8 = &.{},
    /// Let no script call this tool
    @"deny-tool": []const []const u8 = &.{},
    /// How many pages the agent may load
    @"max-page-loads": u64 = 100_000,
    /// How many tools scripts may call in a minute
    @"calls-per-minute": u64 = 3_000,
    /// How deep the JSON of a message may be nested, at most 512
    @"max-json-depth": u32 = 32,
    /// privacy: other sites inside a page get no cookies, no storage and no Referer, and requests say Sec-GPC. compat: these as in Chrome
    profile: Profile = .compat,
    /// The size of a new page
    width: u32 = 1280,
    height: u32 = 720,
    /// Do not start, but print the settings with which this program starts it, with the other flags given here
    @"print-config": ?Client = null,

    pub const descriptions = punch.docs(@embedFile("command.zig"), "Agents");
};

/// What `mcp` and `serve --mcp` have in common. punch has no way to share the fields themselves.
pub fn limitsOf(options: anytype) mcp.Limits {
    comptime {
        // Classify every server option. Shared options must start with the
        // same value in the two commands, including the renamed permissions.
        const Field = std.meta.FieldEnum(Serving);
        for (@typeInfo(Serving).@"struct".field_names) |name| {
            const agent_name = switch (@field(Field, name)) {
                .host, .port, .@"allow-origin", .mcp, .@"remote-debugging-pipe", .@"remote-debugging-io-pipes", .@"user-data-dir" => continue,
                .@"mcp-private" => "private",
                .@"mcp-files" => "files",
                .width, .height, .profile, .@"allow-tool", .@"deny-tool", .@"max-page-loads", .@"calls-per-minute", .@"max-json-depth" => name,
            };
            if (!std.meta.eql(@field(@as(Serving, .{}), name), @field(@as(Agents, .{}), agent_name)))
                @compileError("--" ++ name ++ " differs between the commands");
        }
    }
    var limits: mcp.Limits = .{
        .deny = options.@"deny-tool",
        .page_loads = options.@"max-page-loads",
        .calls_per_minute = options.@"calls-per-minute",
        .json_depth = options.@"max-json-depth",
    };
    if (options.@"allow-tool".len != 0) limits.allow = options.@"allow-tool";
    return limits;
}

pub const Client = enum { cursor, vscode, @"claude-code" };

/// punch knows only flags with two dashes and their values. This turns `-o FILE`, `-j N` and an address without a
/// flag into that.
pub fn plain(arena: std.mem.Allocator, args: []const [:0]const u8) ![]const [:0]const u8 {
    // A process-wide switch, including for Chromium launchers and MCP. Only
    // the headless CLI handles it. Builds without exec omit the OS call.
    for (args) |arg| {
        if (!std.mem.eql(u8, arg, "--no-jit")) continue;
        @import("host").Host.disableJit();
        const root = @import("root");
        if (@hasDecl(root, "reticle_exec")) _ = root.reticle_exec.prohibitDynamicCode();
        var rest: std.ArrayList([:0]const u8) = .empty;
        for (args) |item| {
            if (!std.mem.eql(u8, item, "--no-jit")) try rest.append(arena, item);
        }
        return normalize(arena, rest.items);
    }
    return normalize(arena, args);
}

fn normalize(arena: std.mem.Allocator, args: []const [:0]const u8) ![]const [:0]const u8 {
    if (args.len == 0) return args;
    if (std.mem.eql(u8, args[0], "--version")) return std.mem.concat(arena, [:0]const u8, &.{ &.{"version"}, args[1..] });
    if (std.mem.startsWith(u8, args[0], "--")) {
        for (args) |arg| if (std.mem.eql(u8, arg, "--remote-debugging-pipe") or std.mem.startsWith(u8, arg, "--remote-debugging-port="))
            return browserArgs(arena, args);
    }
    const switches = inline for (@typeInfo(Command).@"union".field_names, @typeInfo(Command).@"union".field_types) |name, Payload| {
        if (std.mem.eql(u8, name, args[0])) break if (Payload != void and @hasField(Payload, "url")) comptime switchesOf(Payload) else return args;
    } else return args;
    var out: std.ArrayList([:0]const u8) = .empty;
    try out.append(arena, args[0]);
    var i: usize = 1;
    while (i < args.len) : (i += 1) {
        const arg = args[i];
        if (std.mem.eql(u8, arg, "-h")) {
            try out.append(arena, arg);
        } else if (std.mem.eql(u8, arg, "-o")) {
            try out.append(arena, "--out");
            if (i + 1 < args.len) {
                i += 1;
                try out.append(arena, args[i]);
            }
        } else if (std.mem.startsWith(u8, arg, "-j")) {
            try out.append(arena, "--jobs");
            if (arg.len > 2) try out.append(arena, arg[2..]);
            if (arg.len == 2 and i + 1 < args.len) {
                i += 1;
                try out.append(arena, args[i]);
            }
        } else if (std.mem.startsWith(u8, arg, "--") and arg.len > 2) {
            try out.append(arena, arg);
            const has_value = std.mem.indexOfScalar(u8, arg, '=') != null or for (switches) |name| {
                if (std.mem.eql(u8, name, arg[2..])) break true;
            } else false;
            if (!has_value and i + 1 < args.len) {
                i += 1;
                try out.append(arena, args[i]);
            }
        } else try out.append(arena, try std.mem.concatWithSentinel(arena, u8, &.{ "--url=", arg }, 0));
    }
    return out.items;
}

/// A Chromium launcher supplies switches for its own browser. Only translate
/// the transport and profile, never arbitrary switches into server permissions.
fn browserArgs(arena: std.mem.Allocator, args: []const [:0]const u8) ![]const [:0]const u8 {
    var result: std.ArrayList([:0]const u8) = .empty;
    try result.append(arena, "serve");
    for (args) |arg| {
        if (std.mem.cutPrefix(u8, arg, "--remote-debugging-port=")) |port| {
            try result.append(arena, try std.mem.concatWithSentinel(arena, u8, &.{ "--port=", port }, 0));
        } else if (std.mem.eql(u8, arg, "--remote-debugging-pipe") or
            std.mem.startsWith(u8, arg, "--remote-debugging-io-pipes=") or
            std.mem.startsWith(u8, arg, "--user-data-dir=")) try result.append(arena, arg);
    }
    return result.items;
}

/// The flags without a value.
fn switchesOf(comptime T: type) []const []const u8 {
    comptime {
        var out: []const []const u8 = &.{"help"};
        for (@typeInfo(T).@"struct".field_names, @typeInfo(T).@"struct".field_types) |name, Field| {
            if (Field == bool) out = out ++ [_][]const u8{name};
        }
        const all = out[0..out.len].*;
        return &all;
    }
}

test plain {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    for ([_][2][]const [:0]const u8{
        .{ &.{ "html", "a.example" }, &.{ "html", "--url=a.example" } },
        .{ &.{ "screenshot", "--full-page", "a.html", "-o", "b.png" }, &.{ "screenshot", "--full-page", "--url=a.html", "--out", "b.png" } },
        .{ &.{ "markdown", "--width", "500", "--json", "x" }, &.{ "markdown", "--width", "500", "--json", "--url=x" } },
        .{ &.{ "markdown", "--width=500", "x", "y" }, &.{ "markdown", "--width=500", "--url=x", "--url=y" } },
        .{ &.{ "pdf", "--landscape", "x", "--margin", "5" }, &.{ "pdf", "--landscape", "--url=x", "--margin", "5" } },
        .{ &.{ "crawl", "-j", "8", "x", "-", "-j4", "-j" }, &.{ "crawl", "--jobs", "8", "--url=x", "--url=-", "--jobs", "4", "--jobs" } },
        .{ &.{ "html", "-o" }, &.{ "html", "--out" } },
        .{ &.{ "html", "-h" }, &.{ "html", "-h" } },
        .{ &.{ "--headless", "--remote-debugging-port=0", "--user-data-dir=dir", "--mcp", "about:blank" }, &.{ "serve", "--port=0", "--user-data-dir=dir" } },
        .{ &.{ "--remote-debugging-pipe", "--no-sandbox" }, &.{ "serve", "--remote-debugging-pipe" } },
        .{ &.{ "serve", "x" }, &.{ "serve", "x" } },
        .{ &.{"--version"}, &.{"version"} },
        .{ &.{ "mcp", "--files" }, &.{ "mcp", "--files" } },
        .{ &.{}, &.{} },
    }) |case| try std.testing.expectEqualDeep(case[1], try plain(arena.allocator(), case[0]));
}

test "no-jit applies to every headless command and overrides explicit opt-in" {
    var arena: std.heap.ArenaAllocator = .init(std.testing.allocator);
    defer arena.deinit();
    const Host = @import("host").Host;
    defer Host.resetJitForTest();
    try std.testing.expect(!Host.jitAllowed(.{}));
    try std.testing.expect(!Host.jitAllowed(.{ .allow_jit = true, .profile = .privacy }));
    try std.testing.expect(Host.jitAllowed(.{ .allow_jit = true }));
    for ([_][2][]const [:0]const u8{
        .{ &.{ "html", "--no-jit", "x" }, &.{ "html", "--url=x" } },
        .{ &.{ "--no-jit", "mcp" }, &.{"mcp"} },
        .{ &.{ "--remote-debugging-pipe", "--no-jit" }, &.{ "serve", "--remote-debugging-pipe" } },
    }) |case| try std.testing.expectEqualDeep(case[1], try plain(arena.allocator(), case[0]));
    try std.testing.expect(!Host.jitAllowed(.{ .allow_jit = true }));
}

test "JIT policy applies to new pages of an opted-in host after disableJit" {
    const host_mod = @import("host");
    const jit = @import("engine").jit;
    const Counter = struct {
        fn leaf(ctx: *anyopaque, _: jit.Op) ?jit.Leaf {
            const calls: *usize = @ptrCast(@alignCast(ctx));
            calls.* += 1;
            return null;
        }
    };
    const allocator = std.testing.allocator;
    var host = try host_mod.Host.init(allocator, std.testing.io, .{ .allow_jit = true });
    defer host.deinit();
    var context = host_mod.Context.init(allocator);
    defer context.deinit();
    defer host_mod.Host.resetJitForTest();

    for ([_]bool{ false, true }) |disabled| {
        if (disabled) host_mod.Host.disableJit();
        var calls: usize = 0;
        const page = try host_mod.Page.create(&host, &context, .{
            .limits = .{ .js = .{ .code_memory = .{ .ctx = &calls, .leaf = Counter.leaf } } },
        });
        defer page.destroy();
        const result = try page.engine.evalJs("(function(){let x=0;for(let i=0;i<9000;i++)x+=i;return x;})()");
        try std.testing.expectEqual(40_495_500, result.number);
        if (disabled) try std.testing.expectEqual(0, calls) else try std.testing.expect(calls > 0);
    }
}
