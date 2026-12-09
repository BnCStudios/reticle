const std = @import("std");
const client = @import("client");
const wire = @import("http_wire");

const fixture_path = "/fixture";
const body_cap: usize = 16 * 1024;
const total_ms: u32 = 900;
const idle_ms: u32 = 600;
const operation_ms: u32 = 600;

pub fn main(init: std.process.Init) u8 {
    run(init) catch |err| {
        var buffer: [256]u8 = undefined;
        var stderr = std.Io.File.stderr().writer(init.io, &buffer);
        if (err == error.InvalidPort) {
            stderr.interface.writeAll("usage: sluice-loopback PORT (IPv4 loopback, /fixture only)\n") catch {};
        } else {
            stderr.interface.print("sluice-loopback: {s}\n", .{@errorName(err)}) catch {};
        }
        stderr.interface.flush() catch {};
        return if (err == error.InvalidPort) 2 else 1;
    };
    return 0;
}

fn run(init: std.process.Init) !void {
    const args = try init.minimal.args.toSlice(init.arena.allocator());
    if (args.len != 2) return error.InvalidPort;
    for (args[1]) |byte| if (byte < '0' or byte > '9') return error.InvalidPort;
    const port = std.fmt.parseInt(u16, args[1], 10) catch return error.InvalidPort;
    if (port < 1024) return error.InvalidPort;
    var host_buf: [21]u8 = undefined;
    const host = try std.fmt.bufPrint(&host_buf, "127.0.0.1:{d}", .{port});
    var request_scratch: [1024]u8 = undefined;
    var response_scratch: [wire.header_bytes_max + body_cap]u8 = undefined;
    const response = try client.requestHttp1(
        init.io,
        .{ .ip_v4 = .{ 127, 0, 0, 1 }, .port = port },
        .{
            .method = .GET,
            .path = fixture_path,
            .host = host,
            .headers = &.{.{ .name = "Accept", .value = "text/html" }},
            .ssrf_policy = .{ .allow_loopback = true },
            .enforce_ssrf = true,
            .read_timeout_ms = operation_ms,
            .write_timeout_ms = operation_ms,
            .total_timeout_ms = total_ms,
            .idle_timeout_ms = idle_ms,
            .max_body_bytes = body_cap,
            .keep_alive = false,
        },
        &request_scratch,
        &response_scratch,
    );
    if (response.status >= 300 and response.status < 400) return error.RedirectNotAllowed;
    if (response.status != 200) return error.UnexpectedStatus;
    const content_type = response.getHeader("Content-Type") orelse return error.NotHtml;
    const end = std.mem.indexOfScalar(u8, content_type, ';') orelse content_type.len;
    if (!std.ascii.eqlIgnoreCase(std.mem.trim(u8, content_type[0..end], " \t"), "text/html")) return error.NotHtml;
    if (response.getHeader("Content-Encoding")) |encoding| {
        if (!std.ascii.eqlIgnoreCase(encoding, "identity")) return error.ContentEncodingNotAllowed;
    }
    var output: [4096]u8 = undefined;
    var stdout = std.Io.File.stdout().writer(init.io, &output);
    try stdout.interface.writeAll(response.body);
    try stdout.interface.flush();
}
