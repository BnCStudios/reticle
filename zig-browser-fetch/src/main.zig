const std = @import("std");
const net = @import("net");
const storage = @import("storage");
const fetch = @import("fetch");

pub fn main(init: std.process.Init) !void {
    const gpa = init.gpa;
    const io = init.io;

    var url_arg: ?[]const u8 = null;
    var net_policy: net.policy.Policy = .loopback_only;
    var max_bytes: usize = fetch.max_response_bytes_default;
    var user_agent: []const u8 = "Mozilla/5.0";

    var args = try init.minimal.args.iterateAllocator(gpa);
    defer args.deinit();
    _ = args.next();

    while (args.next()) |arg| {
        if (std.mem.eql(u8, arg, "--url")) {
            url_arg = args.next() orelse return error.MissingArgument;
        } else if (std.mem.eql(u8, arg, "--public-web")) {
            net_policy = .public_web;
        } else if (std.mem.eql(u8, arg, "--user-agent")) {
            user_agent = args.next() orelse return error.MissingArgument;
        } else if (std.mem.eql(u8, arg, "--max-bytes")) {
            max_bytes = try std.fmt.parseInt(usize, args.next() orelse return error.MissingArgument, 10);
            if (max_bytes == 0) return error.InvalidArgument;
        }
    }

    var out_buf: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(io, &out_buf);
    const w = &stdout.interface;

    const target = url_arg orelse {
        try w.writeAll("usage: zig-browser-fetch --url <http(s)://...> [--public-web] [--max-bytes N] [--user-agent NAME]\n");
        try w.flush();
        return;
    };

    var jar: storage.CookieJar = .init(gpa, .{});
    defer jar.deinit();
    var resp = try fetch.fetch(gpa, io, target, .{
        .policy = net_policy,
        .max_response_bytes = max_bytes,
        .cookies = &jar,
        .user_agent = user_agent,
    });
    defer resp.deinit();

    try w.print(
        "status={d} redirects={d} chunked={} encoding={s} mime={s} charset={s} bytes={d}\n",
        .{
            resp.status,
            resp.redirects_followed,
            resp.was_chunked,
            @tagName(resp.content_encoding),
            resp.content_type.mime(),
            resp.content_type.charset(),
            resp.body.len,
        },
    );
    try w.flush();
}
