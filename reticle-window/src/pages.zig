//! The pages that the browser makes itself.
const std = @import("std");

const head =
    \\<!doctype html><html lang="en"><head><meta charset="utf-8"><title>
;
const style =
    \\</title><style>
    \\body { margin: 0; background: #fff; color: #202124; font: 16px/1.5 system-ui, sans-serif; }
    \\main { max-width: 560px; margin: 18vh auto 0; padding: 0 24px; }
    \\h1 { font-size: 26px; font-weight: 600; margin: 0 0 12px; }
    \\p { margin: 0 0 12px; color: #5f6368; overflow-wrap: anywhere; }
    \\b, kbd { color: #202124; font-weight: 600; font-family: inherit; }
    \\small { font-size: 13px; color: #80868b; }
    \\table { border-spacing: 0; margin-top: 24px; font-size: 14px; color: #5f6368; }
    \\td { padding: 4px 28px 4px 0; }
    \\</style></head><body><main>
;

/// Of a new tab. Free.
pub fn start(gpa: std.mem.Allocator, is_mac: bool) error{OutOfMemory}![]u8 {
    const primary = if (is_mac) "⌘" else "Ctrl+";
    return std.fmt.allocPrint(gpa, head ++ "New tab{2s}" ++
        \\<h1>Reticle</h1><p>Type an address or what to search for into the bar above.</p>
        \\<table><tr><td><kbd>{0s}L</kbd><td>Address<td><kbd>{0s}F</kbd><td>Find in the page
        \\<tr><td><kbd>{0s}T</kbd><td>New tab<td><kbd>{0s}W</kbd><td>Close the tab
        \\<tr><td><kbd>{1s}</kbd><td>Open it again<td><kbd>{0s}+ {0s}&minus;</kbd><td>Zoom</table></main></body></html>
    , .{ primary, if (is_mac) "⇧⌘T" else "Ctrl+Shift+T", style });
}

/// Why `url` did not come. It is shown at that address, so that a reload asks for it again. Free.
pub fn failure(gpa: std.mem.Allocator, url: []const u8, err: anyerror) error{OutOfMemory}![]u8 {
    return std.fmt.allocPrint(gpa, head ++ "{f}{s}<h1>{s}</h1><p>{s}</p><p><b>{f}</b></p><small>{t}</small></main></body></html>", .{
        text(serverOf(url)), style, titleOf(err), adviceOf(err), text(url), err,
    });
}

fn serverOf(url: []const u8) []const u8 {
    const after = if (std.mem.indexOf(u8, url, "://")) |at| url[at + 3 ..] else return url;
    const server = after[0 .. std.mem.indexOfAny(u8, after, "/?#") orelse after.len];
    return if (server.len == 0) url else server;
}

fn has(err: anyerror, comptime part: []const u8) bool {
    return std.mem.indexOf(u8, @errorName(err), part) != null;
}

fn titleOf(err: anyerror) []const u8 {
    if (has(err, "Certificate") or has(err, "Tls")) return "This connection is not private";
    if (has(err, "Timeout") or has(err, "TimedOut")) return "The server took too long";
    return switch (err) {
        error.UnknownHostName => "This server was not found",
        error.ConnectionRefused => "The server refused the connection",
        error.FileNotFound => "This file was not found",
        error.AccessDenied => "This file may not be read",
        error.TooManyRedirects => "This page sends its visitors in circles",
        error.InternetDisconnected, error.NetworkUnreachable => "There is no connection to the network",
        error.UnsupportedScheme, error.InvalidUrl => "This is no address that Reticle can open",
        else => "This page did not load",
    };
}

fn adviceOf(err: anyerror) []const u8 {
    if (has(err, "Certificate") or has(err, "Tls")) return "The server could not prove that it is the one with this name, so nothing was sent to it.";
    return switch (err) {
        error.UnknownHostName => "Check the address for typing errors, and the connection to the network.",
        error.FileNotFound => "It may have been moved or deleted.",
        else => "Reload the page to try again.",
    };
}

/// For the places of a document where text or a quoted value can be. Bytes that are no UTF-8 are replaced.
pub fn text(bytes: []const u8) std.fmt.Alt([]const u8, writeText) {
    return .{ .data = bytes };
}

fn writeText(bytes: []const u8, writer: *std.Io.Writer) std.Io.Writer.Error!void {
    var rest = bytes;
    while (std.mem.indexOfAny(u8, rest, "&<>\"'")) |at| {
        try writer.print("{f}", .{std.unicode.fmtUtf8(rest[0..at])});
        try writer.writeAll(switch (rest[at]) {
            '&' => "&amp;",
            '<' => "&lt;",
            '>' => "&gt;",
            '"' => "&quot;",
            else => "&#39;",
        });
        rest = rest[at + 1 ..];
    }
    try writer.print("{f}", .{std.unicode.fmtUtf8(rest)});
}
